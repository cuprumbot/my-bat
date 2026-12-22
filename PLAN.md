# MyBat — Battery Tracker for MacBook Air M4: Feasibility & Implementation Plan

> Status: **Phases 1–5 implemented** — local release bundle built at `build/MyBat.app` (ready to move to `/Applications` after final user testing).

---

## 1. Feasibility Verdict

**Fully feasible — natively, with zero root/sudo privileges and zero Xcode.app installation.**

All three critical requirements were empirically verified on this exact MacBook Air M4 (`arm64`, macOS `27.2.1`, Swift `6.4.2`, Command Line Tools only):

| Capability | Verified? | How |
| --- | :---: | --- |
| Live battery %, capacity, voltage, charging/bypass state | Yes | `AppleSmartBattery` via `IOKit` (public API, no root) — exposes `ExternalConnected` and `IsCharging` separately so `BAT`, `CHG`, and `PLG` are all exact |
| Per-app energy **with GPU, ANE, helper grouping & system daemons** | Yes | Read-only SQLite access to `/var/db/powerlog/Library/BatteryLife/CurrentPowerlog.PLSQL` (`PLCoalitionAgent_EventInterval_CoalitionInterval`), world-readable (`-rw-r--r--`) without root |
| Public-API fallback for user-owned apps | Yes | `proc_pid_rusage(pid, RUSAGE_INFO_V6, &info)` in `<libproc.h>` / `<sys/resource.h>` exposes `ri_energy_nj`, `ri_penergy_nj`, `ri_cycles`, wakeups (547/547 user PIDs readable; 326 root/other-UID PIDs return `EPERM`) |
| Native SwiftUI/AppKit menu bar app build without Xcode | Yes | `swift build` (SwiftPM) + build script assembling `MyBat.app` with `Info.plist` (`LSUIElement = true`) and ad-hoc `codesign` |
| Start at login without helper daemons | Yes | `SMAppService.mainApp` (verified available in CLT SDK `ServiceManagement.framework`) |

---

## 2. Empirical Validation on This Mac

A live read-only probe over the most recent unplugged window (`13:38 → 14:01`, `0.40 hr`, battery `57% → 54%`) produced:

- **Actual battery drain:** `212 mAh` (`~2.55 Wh` / `9,166 J`, full pack `~54.6 Wh`, average total draw `~6.39 W`).
- **System-wide coalition rows captured (`260` intervals, flushed every ~10–300 s):**
  - `org.mozilla.firefox` — `176.8 J` (`171.3 J` CPU, `5.5 J` GPU) — `~0.09%` of full battery
  - `com.apple.WindowServer` — `84.5 J` (`46.8 J` CPU, `37.7 J` GPU) — `~0.04%` of full battery
  - `com.google.antigravity-ide` — `83.6 J` (`82.7 J` CPU, `0.9 J` GPU) — `~0.04%` of full battery
  - `com.microsoft.Excel` — `51.3 J` (`50.3 J` CPU, `1.0 J` GPU) — `~0.03%` of full battery
  - `com.spotify.client` — `17.8 J` (`17.2 J` CPU, `0.6 J` GPU) — `~0.01%` of full battery
  - Plus Spotlight, `coreaudiod`, `kernel_task`, etc.
- **Confirmed Powerlog units:** `energy`, `gpu_energy_nj`, and `ane_energy_nj` are in **nanojoules (nJ)** (sanity-checked against `cpu_time` and `cpu_ptime`: `~0.26 W/core` on E-core-heavy slices vs `~3.61 W/core` on P-core-heavy slices).
- **Why `Screen and Hardware` exists:** In that light-workload window, dynamic CPU+GPU+ANE energy across all apps summed to `516.1 J` (**5.6%** of the `9,166 J` battery drain). The remaining ~94% goes to hardware/baseline power macOS does **not** attribute per-app in coalition counters:
  - Display backlight & display engine
  - SoC uncore / memory / fabric / idle leakage
  - SSD, Wi-Fi, Bluetooth, audio hardware
  - External bus-powered accessories (e.g., USB hubs / Ethernet adapters)

---

## 3. Data Sources & Trade-offs

| Source | Root Needed? | App Sandbox? | Covers Root Daemons (`WindowServer`, `coreaudiod`)? | Covers GPU / ANE? | Notes |
| --- | :---: | :---: | :---: | :---: | --- |
| **Powerlog SQLite** (`CurrentPowerlog.PLSQL`, read-only) | No | No | Yes | Yes | Best accuracy and automatic Bundle ID coalition grouping (collapses browser tabs, Electron/GPU helpers). **Caveat:** undocumented Apple internal DB; schema or permissions could change in a future macOS release. |
| **`proc_pid_rusage` v6** (public SDK) | No | No | No (`EPERM`) | No | Public-API fallback if Powerlog is ever unavailable/unreadable. Requires manual process-tree / Bundle ID grouping. |
| **`AppleSmartBattery` (IOKit)** (public SDK) | No | Yes | N/A | N/A | Real-time battery %, mAh capacity, voltage, `ExternalConnected`, `IsCharging`, `AvgTimeToEmpty`. |
| **`powermetrics`** | **Yes** | No | Yes | Yes | Rejected: requires persistent sudo / privileged helper daemon, heavy overhead, contradicts minimal-energy & zero-friction goals. |

**Strategy:**
- **Primary backend:** `Powerlog` read-only (`file:...?mode=ro`, reading only rows with `ID > lastSeenID`).
- **Battery state:** `AppleSmartBattery` via `IOKit` notifications + low-frequency refresh.
- **Fallback backend:** Abstracted behind a `PowerDataProvider` protocol so `proc_pid_rusage` v6 can be plugged in cleanly if Powerlog ever fails to open or changes schema.

*(Intended for local non-App-Store use, since both Powerlog and cross-process `proc_pid_rusage` require running outside the Mac App Sandbox.)*

---

## 4. Agreed Decisions & Energy-to-Percentage Math

| # | Area | Decision |
| --- | --- | --- |
| 1 | **Percentage model** | **Actual battery drop ("Direct Share")**: each app shows only the real battery % its own CPU/GPU/ANE consumed, with **`Screen and Hardware`** holding the unattributed remainder so everything sums to total battery drop. |
| 2 | **System entries** | **`macOS System`** (measured OS software/daemons) and **`Screen and Hardware`** (unattributed display, idle SoC, Wi-Fi/BT/SSD, peripherals). No repeated "system" label. |
| 3 | **Auto-reset trigger** | Reset on unplug **only if** the computer charged **> 10%** while plugged in **OR** reached **≥ 80%** (current charge limit). |
| 4 | **`%/hr` formula** | **Confirmed: Option B — Per-app active time** with a **5-minute minimum floor** (displays `—` until ≥ 5 min running). |
| 5 | **Filtering & watchlist** | Full view hides spenders **`< 0.5%`** by default (expandable disclosure row). **Exception (full view only):** user-configurable **always-show-if-used list** (shown whenever real usage > 0 in the current session, even at `0.1%`). It is fine to show fewer than 3–5 entries in short sessions. |
| 6 | **Popover size & order** | Up to **7 rows**: **0–5 real apps** (strictly top 5 by `%`, no watchlist bypass), hairline divider, then **`macOS System`** and **`Screen and Hardware`** at the bottom. |
| 7 | **Menu bar labels** | **`BAT`** (on battery), **`CHG`** (plugged in & actively charging), **`PLG`** (plugged in & bypass/idle at limit), large `%` below. |
| 8 | **App name & path** | **`MyBat`**, built and kept inside `/Users/luiscu/my-bat/build/MyBat.app` during testing (moved to `/Applications` only after user testing). |
| 9 | **Reset button** | Shows a native macOS **confirmation prompt** before resetting. |

### What "Direct Share" Means (Plain Language)
It is simply the name for the percentage model you chose:
- **Direct Share (chosen):** Every app shows **only the real battery % it actually consumed** from your battery pack (e.g., Firefox = `0.1%`, Screen and Hardware = `2.7%` on a `3%` drop). Nothing is inflated or guessed.
- **Proportional Share (rejected):** Would stretch app percentages upward so the apps alone add up to the full `3%` drop (turning Firefox into `~1.0%`), hiding screen and hardware drain inside the apps.

### Exact Formulas

Let:
- $E_{\text{pack}}$ = current full battery pack energy in joules, derived from `AppleRawMaxCapacity (mAh) × Voltage (V) × 3.6` (using average session voltage).
- $B_{\text{drop}}$ = actual battery percentage dropped since session start, using raw capacity (`(rawStart − rawCurrent) / rawMax × 100`) for smooth precision instead of coarse 1% integer steps.
- $E_i$ = app $i$'s coalition energy (`energy + gpu_energy_nj + ane_energy_nj`) in nJ, converted to joules ($E_i / 10^9$).
  *(We will verify `energy_billed_to_me` during implementation so XPC work isn't double-counted against `macOS System`.)*

Then:
- **App battery %:** $\text{Pct}_i = (E_i / E_{\text{pack}}) \times 100$
- **`macOS System` %:** sum of all non-user-app coalition energy $/ E_{\text{pack}} \times 100$
- **`Screen and Hardware` %:** $\text{Pct}_{\text{hw}} = \max\!\left(0,\; B_{\text{drop}} - \sum_i \text{Pct}_i - \text{Pct}_{\text{sys}}\right)$
- **Exact sum:** `Apps + macOS System + Screen and Hardware = B_drop`

### `%/hr` — Option B (Per-App Active Time): Verified Mechanics & Red-Button Behavior

Since `%` is your primary metric for full-day battery reality and `%/hr` is for spotting **bursty heavy tasks**, **Option B** is confirmed:
$$\text{PctPerHr}_i = \frac{\text{Pct}_i}{H_i}$$
where $H_i$ is the awake time that app's **coalition** existed (had ≥ 1 running process) during the session, sourced from Powerlog's `time_nonempty`.

**Critical empirical finding — `time_nonempty` unit scaling:**
- Verified directly against Firefox's live Powerlog rows on this M4 Mac: for a 378.0 s interval, `time_nonempty` was `15,749.6` (`ratio = 41.6667 = 125 / 3`, Apple Silicon's `mach_timebase_info` factor).
- Therefore, **real running seconds** = `time_nonempty × timebase.denom / timebase.numer` (i.e., `÷ 41.6667` on Apple Silicon). Failing to normalize this would under-report `%/hr` by ~41.7×.
- Example: a Spotlight coalition running briefly inside a 378 s interval logged `time_nonempty = 3,918.5` → `3,918.5 / 41.6667 ≈ 94 s` (`~25%` of the interval).

**What happens with the macOS red close button (×) vs `⌘Q`:**
- **`time_nonempty` literally means "at least one process in this app's group is alive."**
- Clicking the **red close button (×)** closes the window, **not the app** (Dot remains in the Dock), so `time_nonempty` **keeps ticking**.
  - If the app is still working in the background (e.g., Spotify streaming, a VM in VMware Fusion, browser tabs), that's accurate — it *is* still running and drawing power.
  - If the app sits genuinely idle with no windows open for hours, its average `%/hr` gradually **dilutes downward** (looks gentler than the burst while you used it).
- Pressing **`⌘Q` (Quit)** exits the app and its helpers, making the coalition empty so `time_nonempty` **stops ticking** until relaunch.
- *(Note: Powerlog also has `PLApplicationAgent_EventForward_FrontmostApp` if we ever want an optional "on-screen/foreground `%/hr`" mode later.)*

**Other practical details:**
1. **5-minute minimum floor:** Show `—` until an app accumulates `≥ 5 minutes` of running time so quick launches don't spike to noisy numbers.
2. **For `Screen and Hardware`:** Denominator is the **total session awake time** ($H_{\text{session}}$), since the display and hardware are active whenever the Mac is awake.

### Always-Show-If-Used List (Watchlist)

- **Behavior:**
  - In the full view, apps normally hide behind the disclosure row if their session usage is `< 0.5%`.
  - Any app on this list is **exempt from the `< 0.5%` threshold** and stays visible **as long as it has real measured usage in the current session** (`energy > 0`, even `0.1%` or `<0.1%`).
  - If a watchlisted app was **not used at all** in the current session (`0 J`), it is **not** shown.
- **Default pre-configured apps** (exact Bundle IDs resolved at build/runtime via `NSWorkspace`):
  1. Firefox
  2. Microsoft Excel
  3. Microsoft PowerPoint
  4. Spotify
  5. Antigravity
  6. Claude
  7. Visual Studio Code
  8. VMware Fusion
- **In-app configuration:** Editable inside the Settings popover/sheet (add via app picker from installed/running apps, remove/toggle with one click). Saved to `~/Library/Application Support/MyBat/settings.json`.

### Menu Bar 3-Letter State Labels

| Condition (`AppleSmartBattery`) | Top Label | Bottom |
| --- | :---: | :---: |
| `ExternalConnected == false` (on battery) | **`BAT`** | `54%` |
| `ExternalConnected == true && IsCharging == true` | **`CHG`** | `54%` |
| `ExternalConnected == true && IsCharging == false` (bypass / holding at 80% limit) | **`PLG`** | `80%` |

*(Evaluation of alternatives for charging: **`CHG`** is the best 3-letter choice — universally recognized across macOS utilities, aviation, and hardware indicators; `PWR` is ambiguous and `ADP`/`AC` don't distinguish charging from bypass.)*

### App Classification Rule (`macOS System` vs Normal Apps)

- **Normal app row:** Coalition has a non-empty `BundleId` resolving via `NSWorkspace` to a user-facing `.app` (e.g., `/Applications/...`, `/System/Applications/...`, `~/Applications/...`). All helper/XPC/GPU/renderer processes inside the coalition collapse into that single app row.
- **`macOS System`:** Non-bundle launchd coalitions (`WindowServer`, `coreaudiod`, `kernel_task`, `corespotlightd`, `launchd`) and headless background daemons not backed by a user-facing `.app`.

### Auto-Reset Trigger & Persistence

- On plug-in (`ExternalConnected`: `false → true`), record `plugStartPercent` and `plugPeakPercent`.
- Update `plugPeakPercent = max(plugPeakPercent, currentPercent)` while plugged in (via IOKit notification).
- On unplug (`ExternalConnected`: `true → false`):
  - **Reset session** if `(plugPeakPercent − plugStartPercent) > 10` **OR** `plugPeakPercent >= 80`.
  - Otherwise **continue accumulating** the current session (ignoring brief top-ups under 10% below 80%).
- **Manual reset:** Clicking **Reset** opens a confirmation prompt (`"Reset battery usage?"` → `Cancel` / `Reset`). On confirm, saves a fresh baseline at current timestamp and Powerlog row ID.
- **Persistence:** Baseline stored in `~/Library/Application Support/MyBat/session.json` so restarts/reboots/sleep don't lose history.

---

## 5. Architecture & Minimal-Energy Design

```text
my-bat/
├── Package.swift                  # SwiftPM macOS 14+ target (no external deps)
├── Scripts/
│   └── build-app.sh               # swift build -c release → build/MyBat.app + codesign
├── Resources/
│   └── Info.plist                 # LSUIElement = true, bundle id local.mybat.app
├── build/
│   └── MyBat.app                  # Local test bundle (kept in repo until user testing finishes)
└── Sources/
    └── MyBat/
        ├── App/
        │   ├── main.swift         # AppKit NSApplication entry (accessory policy)
        │   └── AppDelegate.swift  # Owns NSStatusItem, NSPopover, MainWindowController
        ├── Core/
        │   ├── Models.swift           # AppUsage, BatterySnapshot, TrackingSession, AppSettings
        │   ├── BatteryMonitor.swift   # IOKit AppleSmartBattery + plug/charge/unplug events
        │   ├── PowerDataProvider.swift
        │   ├── PowerlogProvider.swift # Read-only SQLite incremental query engine
        │   ├── UsageCalculator.swift  # Direct-share math, %/hr, macOS System, Screen and Hardware
        │   ├── SessionStore.swift     # Persist baseline & watchlist in Application Support/MyBat/
        │   └── AppMetadataCache.swift # Cached names & NSImage icons (lazy, bounded)
        ├── System/
        │   └── LoginItemManager.swift # SMAppService.mainApp wrapper (active after /Applications move)
        └── UI/
            ├── StatusBarView.swift    # Stats-style tiny "BAT"/"CHG"/"PLG" + large "54%" renderer
            ├── PopoverView.swift      # Up to 7 rows: top 5 apps + macOS System + Screen and Hardware
            ├── MainWindowView.swift   # Full SwiftUI window (right-click)
            └── SettingsView.swift     # Watchlist editor & Launch at Login toggle
```

### Why AppKit `NSStatusItem` + SwiftUI Views (instead of `MenuBarExtra`)
SwiftUI's `MenuBarExtra` makes differentiating **left-click (popover)** vs **right-click (open main window)** awkward and fragile. Using AppKit `NSStatusItem` with `sendAction(on: [.leftMouseUp, .rightMouseUp])` provides native, reliable behavior:
- **Left-click** → toggles transient `NSPopover` hosting `PopoverView`.
- **Right-click** → opens and brings to front the full app window hosting `MainWindowView`.

### Keeping Own Energy Near Zero
- **On battery & awake, UI closed:** query Powerlog once every **60 s** (Powerlog itself flushes in ~10–300 s batches).
- **Popover or main window open:** refresh every **10–15 s**.
- **Display asleep / system sleeping:** pause timers via `NSWorkspace` notifications; run one catch-up query on wake.
- **On AC power (`CHG` / `PLG`):** pause Powerlog querying until unplugged; keep status bar `%`, state label, and peak-charge tracking updated via `IOPSNotificationCreateRunLoopSource` callbacks.
- **Incremental SQLite:** `WHERE ID > :lastID` in `mode=ro` using the primary key index — sub-millisecond per wake-up.
- **Target footprint:** `< 0.1%` CPU average, `< 30 MB` RAM, effectively `0.0%` battery impact.

---

## 6. UI/UX Design Spec (Native macOS, Anti-Vibecode)

- Follow Apple HIG for macOS menu bar utilities and standard content windows.
- **No emojis** anywhere; SF Symbols only where functionally necessary (e.g., reset arrow, gear).
- **No redundant chips/pills/badges** repeating row/column values.
- **Tabular monospaced numerals** (`.monospacedDigit()`) so columns align without jitter.
- **Native colors & materials** (`.popover` vibrancy, semantic primary/secondary/tertiary labels, hairline dividers) adapting cleanly to Light and Dark Mode.
- **No watts, joules, mAh, or Energy Impact scores** in the UI.

### A. Menu Bar Widget (Stats-inspired)
- Stacked monochrome template rendering (`~28–32 px` wide):
  - On battery: **`BAT`** above **`54%`**
  - Charging: **`CHG`** above **`54%`**
  - Plugged in (bypass / at limit): **`PLG`** above **`80%`**

### B. Left-Click Popover (`~310 pt` wide)
Up to 7 rows — top 5 real apps, separated by a quiet hairline from `macOS System` and `Screen and Hardware`:
```text
Battery                              54%
Since 1:38 PM · 24m on battery       -3%
────────────────────────────────────────
[icon] Firefox                0.1%   0.2%/hr
[icon] Antigravity           <0.1%   0.1%/hr
[icon] Microsoft Excel       <0.1%   0.1%/hr
[icon] Spotify               <0.1%    —
[icon] VS Code               <0.1%    —
────────────────────────────────────────
       macOS System           0.1%   0.3%/hr
       Screen and Hardware    2.7%   6.8%/hr
────────────────────────────────────────
Open Full View…                     Quit
```
*(Illustrative formatting using values from our Section 2 probe. `—` shown until an app meets the minimum active-time floor.)*

### C. Right-Click Full Window (`~560 × 540 pt`, resizable)
- **Toolbar:**
  - Current `%`, state (`Discharging` / `Charging` / `Plugged in`), drop & duration (`-3% since 1:38 PM · 24m`)
  - **Reset** button → confirmation prompt
  - **Settings** gear button → opens `SettingsView` (Watchlist editor + Launch at Login toggle, with a quiet note if running outside `/Applications`)
- **Main Table:**
  - Columns: **App** (20×20 icon + name), **Used** (`%` + restrained inline bar), **Rate** (`%/hr`)
  - Clickable sort by **Used %** (default) or **%/hr**
  - Shows:
    - Any app with `≥ 0.5%`
    - Any **watchlisted** app with real usage (`> 0%`, even `< 0.1%` / `0.1%`)
    - `macOS System` and `Screen and Hardware` (always shown when `> 0%`)
  - Everything else collapsed by default under a quiet disclosure row: `▸ Show 14 small spenders (< 0.5%)`
- **Formatting for tiny values:** show `<0.1%` when `0 < pct < 0.1%` rather than a misleading `0.0%`.

---

## 7. Implementation Phases

1. **Phase 1 — Project Scaffold & Build Script**
   - `Package.swift`, `Resources/Info.plist`, `Scripts/build-app.sh` producing `build/MyBat.app` via `swift build`.
2. **Phase 2 — Core Telemetry & Session Engine**
   - `BatteryMonitor` (`BAT`/`CHG`/`PLG`), `PowerlogProvider`, `SessionStore` (session + watchlist settings), `UsageCalculator`, `AppMetadataCache`, plus unit tests (`swift test`) covering auto-reset (`> 10%` or `≥ 80%`), direct-share residual math, `macOS System` grouping, watchlist exception (`> 0%`), and Option B `%/hr`.
3. **Phase 3 — Menu Bar Widget & Popover**
   - `StatusBarView` (`BAT`/`CHG`/`PLG` + `%`), `NSStatusItem` left/right click handling, `PopoverView` (up to 7 rows).
4. **Phase 4 — Full App Window, Settings & Lifecycle**
   - `MainWindowView` (sortable list, `< 0.5%` disclosure, confirmation-prompt Reset), `SettingsView` (configurable watchlist + Launch at Login via `SMAppService.mainApp`), sleep/wake & AC/battery throttling.
5. **Phase 5 — Polish & Verification**
   - Verify Light/Dark mode, Retina crispness, restart persistence, sleep/wake recovery, manual reset, `> 10%` / `≥ 80%` plug-in reset edge cases, and measure `MyBat`'s own CPU/energy usage in `proc_pid_rusage` / Powerlog.

---

## 8. Final Sign-off

All design decisions are confirmed and locked in:
1. **`%/hr`:** Option B (per-app coalition running time via normalized `time_nonempty`) with a 5-minute minimum floor (`—` below 5 min).
2. **Watchlist scope:** Full view only (bypasses `< 0.5%` hide filter when energy > 0); popover strictly shows top 0–5 real apps by `%` plus `macOS System` and `Screen and Hardware`.
3. **Popover order:** Top 0–5 real apps on top, hairline divider, then `macOS System` and `Screen and Hardware` at the bottom.

**Ready to start Phase 1 (project scaffold) whenever you give the go-ahead.**
