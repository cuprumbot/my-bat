# MyBat — Product & Technical Specification

A native, minimal-energy macOS menu bar battery tracker for Apple Silicon Macs, modeled after Android's battery usage screen. Shows **battery percentage (`%`)** and **hourly drain rate (`%/hr`)** per app without root privileges, without watts/joules/Activity Monitor jargon in the UI, and without requiring Xcode.app to build.

---

## 1. Goals & Constraints

- **User-facing metrics only:** Display battery `%` consumed and `%/hr` rate. Never display watts, milliwatts, joules, mAh, or opaque "Energy Impact" scores in the UI.
- **No root/sudo or privileged helper daemon:** Run strictly in user space without `powermetrics`.
- **Minimal own energy:** Idle footprint targets `0.0%` CPU, `0.0` power impact, and `< 20 MB` private memory footprint.
- **Native macOS UI/UX:** Follow Apple HIG using AppKit + SwiftUI, semantic colors, native icons, tabular monospaced digits, no emojis, and no redundant chips or badges.
- **Command Line Tools compatible:** Build and sign cleanly via Swift Package Manager (`swift build`) and macOS built-in tools (`codesign`, `iconutil`) without requiring Xcode.app.
- **Non-sandboxed local app:** Reading system Powerlog data and querying other processes requires running outside the Mac App Sandbox.

---

## 2. Feasibility & Data Source Findings

### Comparison of macOS Energy Sources

| Source | Root Required? | App Sandbox? | Covers System Daemons? | Covers GPU / ANE? | Role |
| --- | :---: | :---: | :---: | :---: | --- |
| **Powerlog SQLite** (`/var/db/powerlog/Library/BatteryLife/CurrentPowerlog.PLSQL`, read-only) | No | No | Yes | Yes | **Primary source.** Already groups helper/XPC/GPU/renderer processes into app coalitions by `BundleId`, and logs SoC hardware rail energy. *Caveat:* undocumented internal Apple database; schema or permissions may change in future macOS versions. |
| **`AppleSmartBattery` (IOKit)** | No | Yes | N/A | N/A | **Live battery state & discharge odometer.** Public API providing `CurrentCapacity`, `ExternalConnected`, `IsCharging`, `Voltage`, `BatteryData.{AppleRawCurrentCapacity, AppleRawMaxCapacity}`, and `PowerTelemetryData.{AccumulatedBatteryDischarge, BatteryDischargeAccumulatorCount}` (exact mJ odometer). Event-driven via `IOPSNotificationCreateRunLoopSource`. |
| **`proc_pid_rusage` (`RUSAGE_INFO_V6`)** | No | No | No (`EPERM`) | No | **Fallback candidate.** Public SDK API exposing `ri_energy_nj`, `ri_penergy_nj`, wakeups, and cycles for processes owned by the current UID only. Abstracted via `PowerDataProvider`. |
| **`powermetrics`** | **Yes** | No | Yes | Yes | **Rejected.** Requires persistent sudo / privileged helper daemon and adds unnecessary overhead. |

### Key Powerlog Tables Used (Opened Strictly Read-Only)

Open with `SQLITE_OPEN_READONLY | SQLITE_OPEN_URI`, URI `file:<encodedPath>?mode=ro`, and `sqlite3_busy_timeout(db, 200)`.

1. **`PLCoalitionAgent_EventInterval_CoalitionInterval`**
   - Per-coalition intervals flushed irregularly (typically tens of seconds to a few minutes).
   - Columns used: `ID`, `timestamp`, `timestampEnd`, `BundleId`, `LaunchdName`, `energy` (CPU, **nanojoules**), `gpu_energy_nj` (**nanojoules**), `ane_energy_nj` (**nanojoules**), `time_nonempty`.
2. **`PLIOReportAgent_EventBackward_EnergyModel`**
   - SoC hardware rail energy intervals flushed every ~5–6 minutes; `SampleTime` matches the interval duration in seconds.
   - Columns used (**millijoules**, divide by `1000.0` for joules):
     - Memory & Fabric: `DRAM + AMCC + DCS`
     - Unattributed GPU Overhead: `max(0, GPU - "GPU Energy")`
     - Display Engines (SoC controllers only, **not** LCD backlight): `DISP + DISPEXT`
     - Media, Camera & Neural Engines: `AVE + ISP + ANE`
3. **`PLBatteryAgent_EventBackward_PowerOut<N>`**
   - Per-port USB-C external power output tables (`PowerOut0`, `PowerOut1`, `PowerOut2`, ...; discovered dynamically via `sqlite_master`).
   - Columns used (**millijoules**, i.e., `mW·s`; divide by `1000.0` for joules): `AccumulatedPower`, `AccumulatorCount`, `VConnAccumulatedPower`, `VConnAccumulatorCount`.
   - Tracked via per-port deltas; resets cleanly when an accumulator drops (unplug/replug, sleep, or reboot) and pro-rates the first sample against `session.startTimestamp`.
4. **`PLBatteryAgent_EventBackward_Battery`**
   - Historical battery points used only on first launch (when no saved session exists) to bootstrap from the most recent qualifying unplug event.

### Critical Verified Telemetry Quirks

1. **`time_nonempty` Mach timebase scaling:**
   - On Apple Silicon, `time_nonempty` in `PLCoalitionAgent_EventInterval_CoalitionInterval` is scaled by `mach_timebase_info`'s `numer / denom` factor (`125 / 3 ≈ 41.6667` on a 24 MHz timebase).
   - Converting to real seconds requires: `seconds = rawTimeNonempty * Double(info.denom) / Double(info.numer)`, clamped to `[0, max(0, timestampEnd - timestamp)]`.
   - Omitting this normalization under-reports `%/hr` by ~41.7×.
2. **macOS red close button (×) vs `⌘Q`:**
   - `time_nonempty` measures time the coalition had at least one live process.
   - Clicking the red close button closes only the window while keeping the process alive, so `time_nonempty` continues ticking. That accurately tracks background work (e.g., audio playback, open VMs, browser tabs) and dilutes average `%/hr` for apps left idle in the background.
   - Pressing `⌘Q` terminates the app and helpers, emptying the coalition so `time_nonempty` stops advancing until relaunch.
3. **Database rotation:**
   - Powerlog archives and rotates periodically, which can reset `MAX(ID)`.
   - Detect rotation via `currentMaxID > 0 && currentMaxID < lastSeenRowID` (separately for `CoalitionInterval`, `EnergyModel`, and each `PowerOut<N>` table), reset the cursor to `0`, and catch up using `timestamp` filtering.
4. **Measured vs. unmeasured hardware rails:**
   - Dynamic per-app CPU+GPU+ANE often represents only a fraction of total battery drain during light-to-medium workloads (larger shares appear under heavy CPU/GPU load).
   - `EnergyModel` provides **real measured** energy for Memory & Fabric, Unattributed GPU Overhead, Display Engines, and Media/Neural Engines.
   - `PowerOut<N>` provides **real measured** energy for bus-powered USB-C external devices (main bus + VConn) on active ports.
   - It does **not** provide joules/mW for the **LCD backlight**, **audio speakers**, **Wi-Fi/Bluetooth/SSD**, or **DC-DC conversion losses** (`WLANPowerPhyActivity` durations may be `NULL`). Always group those honestly into a single unmeasured remainder row rather than inventing estimates.
5. **Reboot vs. sleep detection:**
   - Use `sysctlbyname("kern.bootsessionuuid", ...)`. macOS generates a new UUID on every boot/shutdown/restart and preserves it unchanged across sleep/wake.

---

## 3. Energy-to-Percentage Math & Attribution Model

### Single-Source-of-Truth Battery % & Discharge Odometer (Option B)

- **Displayed remaining `%` (menu bar, popover, main window):** `actualPercent = round(AppleRawCurrentCapacity / AppleRawMaxCapacity * 100)`, clamped to `0...100` (falling back to `CurrentCapacity` if raw max is unavailable). Avoids macOS's 80% display freeze (where the pack can hold ~83% and drain ~8% before the system icon leaves 80%) while converging to within ~0.2% of macOS near 15–20%.
- **Full pack energy (joules):**
  $$E_{\text{pack}} = \text{rawMaxMah} \times \frac{\text{avgVoltageMv}}{1000} \times 3.6$$
  using `session.fullPackJoules` whenever available (falling back to `currentBattery.fullPackJoules` only if `session.fullPackJoules == 0`). Voltage samples are recorded **only while discharging on battery** (`externalConnected == false`), preventing charging voltage spikes (`~+700–850 mV`) from inflating $E_{\text{pack}}$ and artificially shrinking **Screen and Hardware** during brief plug-ins.
- **Cumulative discharged percentage:**
  $$B_{\text{drop}} = \max\!\left(0,\; \frac{\text{cumulativeDischargedJoules}}{E_{\text{pack}}} \times 100\right)$$
  where `cumulativeDischargedJoules` accumulates monotonic deltas from `PowerTelemetryData.AccumulatedBatteryDischarge` (mJ → J, falling back to `cumulativeDischargedMah` if unavailable).
- **App battery percentage:**
  $$\text{Pct}_i = \frac{E_i}{E_{\text{pack}}} \times 100$$
- **`macOS System` percentage:** sum of non-user-app coalition joules divided by $E_{\text{pack}} \times 100$.
- **`Screen and Hardware` percentage:**
  $$\text{Pct}_{\text{hw}} = \max\!\left(0,\; B_{\text{drop}} - \sum_i \text{Pct}_i - \text{Pct}_{\text{sys}}\right)$$
- **Exact sum guarantee:** `Apps + macOS System + Screen and Hardware = B_drop`.

### `macOS System` Sub-Breakdown

Groups the top 5 non-user-app coalitions by `%` (stripping a leading `com.apple.` prefix for readability) plus an `Other System` remainder row so the sub-rows sum exactly to `macOS System`.

### `Screen and Hardware` Sub-Breakdown

Each `EnergyModel` row is pro-rated across `session.startTimestamp` by `overlap / SampleTime` so pre-reset energy never leaks into a fresh session:

- `External USB Devices` (`PowerOut<N>`: `AccumulatedPower + VConnAccumulatedPower` deltas) — measured when `> 0`
- `Memory & Fabric` (`DRAM + AMCC + DCS`) — measured
- `Unattributed GPU Overhead` (`max(0, GPU - "GPU Energy")`) — measured
- `Display Engines` (`DISP + DISPEXT`) — measured
- `Media & Neural Engines` (`AVE + ISP + ANE`) — measured
- `Backlight & Other` (or `Backlight, USB & Other` when no USB draw is measured) — remainder: `max(0, residualPct - measuredPctTotal)`

If `EnergyModel` temporarily flushes ahead of a battery gauge tick (`measuredPctTotal > residualPct`), scale measured sub-rows proportionally down to `residualPct` until the next gauge tick.

### Hourly Drain Rate (`%/hr`)

- **Apps:** Per-app coalition running time (`time_nonempty`, normalized and capped to session awake seconds):
  $$\text{PctPerHr}_i = \frac{\text{Pct}_i}{H_i}$$
- **`macOS System`, `Screen and Hardware`, and hardware sub-rows:** Denominator is total session awake hours ($H_{\text{session}}$, excluding sleep gaps `> 15 min`).
- **Minimum floor:** Display `—` until an entry has accumulated at least **5 minutes** (`300 s`) to prevent noisy spikes from brief launches.

### Cumulative Discharge (Hardware Odometer Surviving Top-Ups & Gauge Jitter)

- Primary source: `PowerTelemetryData.AccumulatedBatteryDischarge` (decoded from macOS's two's-complement negative 64-bit integer to non-negative mJ) paired with `BatteryDischargeAccumulatorCount`.
- While **plugged in** (`externalConnected == true`) or on **unplug without auto-reset**: do not add to `cumulativeDischargedJoules`; re-anchor the last odometer reading cleanly.
- While **continuously discharging**: add `(curMj - prevMj) / 1000.0` only when both `curMj >= prevMj` and `curCnt >= prevCnt`. If the counter ever resets or `PowerTelemetryData` is unavailable, re-anchor cleanly / fall back to `cumulativeDischargedMah` (which ignores upward fuel-gauge bounces).

### App Classification Rule

- **User-facing app:** Coalition has a non-empty `BundleId` resolving via `NSWorkspace.urlForApplication(withBundleIdentifier:)` to a `.app` bundle under `/Applications/`, `/System/Applications/`, `/System/Volumes/Preboot/Cryptexes/App/System/Applications/`, `/Library/Application Support/`, `~/Applications/`, `/System/Library/CoreServices/Finder.app`, or the running `MyBat.app` bundle itself (even inside a local `build/` folder). Nested bundles under `/Contents/Helpers/`, `/Contents/Library/`, `/Contents/XPCServices/`, `/Contents/PlugIns/`, `/Contents/Frameworks/`, `/System/Library/PrivateFrameworks/`, and `/System/Library/Frameworks/` are excluded.
- **`macOS System`:** Everything else (non-bundle launchd coalitions such as `WindowServer`, `coreaudiod`, `kernel_task`, `corespotlightd`, and headless background daemons). Separate naming (`macOS System` vs `Screen and Hardware`) avoids repeating "system".

---

## 4. Session Lifecycle, Auto-Reset & Persistence

- **Storage:** Atomically persisted JSON under `~/Library/Application Support/MyBat/`:
  - `session.json` (`TrackingSession`) — baseline, cursors (`lastSeenPowerlogRowID`, `lastSeenEnergyModelRowID`, `powerOutStateByPort`, `hasSeededPowerOut`), `awakeSeconds`, voltage running average, accumulated coalitions, hardware energy totals (including `usbExternalJoules`), discharge odometer (`cumulativeDischargedJoules`, `lastDischargeAccumulatorMj`, `lastDischargeAccumulatorCount`, `hasHardwareDischargeCounter`), mAh fallback (`cumulativeDischargedMah`, `lastRawMah`), `plugTracking`, `bootSessionID`.
  - `settings.json` (`AppSettings`) — `watchlistBundleIds`, `hideThresholdPercent` (default `0.5`), `minRateMinutes` (default `5.0`).
- **Backwards-compatible decoding:** Use `decodeIfPresent` with sensible defaults for evolving fields and migrate legacy sessions in place on launch.
- **Reset triggers:**
  1. **Unplug after qualifying charge:** On `externalConnected` transitioning `true -> false`, reset **only if** `(plugPeakPercent - plugStartPercent) > 5` **OR** `plugPeakPercent >= 80`. Ignore brief sub-5% top-ups below 80%.
  2. **Shutdown or restart:** On launch, if saved `bootSessionID` is non-empty and differs from `kern.bootsessionuuid`, reset immediately.
  3. **Manual reset:** Clicking **Reset** in the main window presents a confirmation dialog before resetting both coalition and hardware cursors.
- **Sleep preservation:** Sleep/wake never changes `kern.bootsessionuuid` and pauses refresh timers; wake triggers one catch-up query.

---

## 5. UI/UX Specification

### Anti-Vibecode Principles
- Zero emojis anywhere in the UI; SF Symbols only where functionally meaningful.
- Zero redundant chips, pills, or badges repeating column data.
- Tabular monospaced numerals (`.monospacedDigit()`) for jitter-free alignment.
- Native semantic colors and materials adapting automatically to Light and Dark Mode.
- Tiny value formatting: `0.0%` only for exact zero, `<0.1%` for `0 < value < 0.1`, one decimal otherwise; `—` when rate is below the 5-minute floor.

### Menu Bar Widget (`NSStatusItem` — AppKit, not SwiftUI `MenuBarExtra`)
Using AppKit `NSStatusItem` with `sendAction(on: [.leftMouseUp, .rightMouseUp])` provides reliable left- vs. right-click separation:
- **Layout:** Horizontal `[small state icon] [14.0 pt medium monospaced %]` inside a `22 pt` tall status item:
  - On battery: dynamic SF Symbol (`battery.0percent`, `25`, `50`, `75`, `100percent`)
  - Actively charging (`externalConnected && isCharging`): `bolt.fill`
  - Plugged in / bypass (`externalConnected && !isCharging`): `powerplug.fill`
- **Wallpaper-aware Light/Dark rendering (critical):**
  - Do **not** rely on `UserDefaults("AppleInterfaceStyle")` — macOS determines menu bar appearance from the **desktop wallpaper**, so Light Mode over a dark wallpaper still uses a dark menu bar.
  - Pre-rasterize two crisp `2×` `NSBitmapImageRep` bitmaps (pure white and pure black) **only when `(stateLabel, percent)` changes**.
  - Return them inside an `NSImage(size:flipped:drawingHandler:)` with `isTemplate = false`, selecting `whiteRep` or `blackRep` using `NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua`.
  - Setting `isTemplate = false` also prevents macOS from double-dimming the icon on unfocused secondary displays.
  - **Do not** add a subview calling `button.image = ...` from `viewDidChangeEffectiveAppearance()` — AppKit mutates appearance during replicant snapshots, creating a ~90% CPU feedback loop.
- **Clicks:**
  - **Left-click:** Toggle transient `NSPopover`.
  - **Right-click:** Close popover and open the main window.

### Left-Click Popover (`316 pt` wide)
- Header: `Battery`, subtitle (`Since <time> · <duration>`, `Charging · since <time>`, or `Plugged in · since <time>`), large `%`, session drop (`-X%`).
- Body: **0–5 real apps** strictly sorted by `%` (watchlist does **not** override the popover), hairline divider, then `macOS System` and `Screen and Hardware` (when `> 0%`).
- Footer: `Open Full View…` and `Quit`.

### Full Window (Right-Click / `Open Full View…`)
- Default size `760 × 660 pt` (min `620 × 480 pt`), frame autosaved (`MyBatMainWindow`).
- Generous readable typography (`42 pt` battery `%`, `19 pt` app names/`%`, `17 pt` rate, `30 × 30` native app icons, `5.5 pt` inline bars, `.large` controls).
- Header summary + **Reset** (confirmation dialog) + **Settings** gear sheet.
- Sortable **Used** / **Rate** column headers (`nil` rates sorted last).
- Full-view filtering: shows real apps where `percentOfBattery >= hideThresholdPercent` **OR** app is in the user's watchlist with `energyJoules > 0`. Everything else collapses behind `▸ Show N small spenders (< X.X%)`.
- Expandable **`macOS System`** row disclosing the top 5 system daemons plus `Other System`.
- Expandable **`Screen and Hardware`** row disclosing real `EnergyModel` and `PowerOut<N>` sub-rows (`External USB Devices` when `> 0`) plus `Backlight & Other` (or `Backlight, USB & Other` when no USB draw is measured).
- **Dock & app switcher behavior:** Launch with `LSUIElement = true` / `.accessory`. Switch to `.regular` when opening the main window (shows in Dock & `⌘Tab`), handle `applicationShouldHandleReopen`, and switch back to `.accessory` on red-button window close (stays running in menu bar without requiring `⌘Q`).

### Settings Sheet (`560 × 600 pt`)
- **Always Show If Used (Watchlist):** Add via menu of installed/seen apps or `NSOpenPanel`, remove with one click. Default seeded bundle IDs: Firefox, Microsoft Excel, Microsoft PowerPoint, Spotify, Antigravity, Claude, Visual Studio Code, VMware Fusion.
- **Hide Small Spenders:** Picker for `0.1%`, `0.5%`, `1.0%`.
- **Launch at Login:** `SMAppService.mainApp` wrapper; automatically disabled with guidance text when not running from `/Applications/`.

### App Icon (`Resources/AppIcon.icns`)
- Generated procedurally with `Scripts/generate-icon.swift` + `iconutil -c icns` (16–1024 px iconset).
- Standard macOS squircle on transparent canvas: graphite gradient tile, soft outer shadow (separates on Light Mode Dock), subtle light inner rim (separates on Dark Mode Dock), rounded white battery shell with muted green charge fill.

---

## 6. Minimal-Energy Runtime Strategy

- **Adaptive polling:**
  - On battery, UI closed: refresh every **`60 s`** (Powerlog flushes irregularly in tens to hundreds of seconds anyway).
  - On battery, popover or main window visible: refresh every **`15 s`**.
  - On AC power (`CHG` / `PLG`): pause Powerlog polling; rely solely on `IOKit` callbacks for `%`, state icon, and peak-charge tracking.
  - Display or system asleep (`NSWorkspace` sleep/wake notifications): invalidate timers completely; perform one catch-up query on wake.
- **Incremental SQLite queries:** Always query by primary key (`WHERE ID > ?`) and keep timer tolerance at `15%` to allow coalescing.
- **Cached metadata:** Cache resolved display names and `NSImage` icons once per `BundleId`.

---

## 7. Build, Packaging & Verification

- **SwiftPM package (`Package.swift`, macOS 14+):**
  - `MyBatCore` (library linked to `sqlite3`, `IOKit`, `AppKit`)
  - `MyBat` (executable linked to `AppKit`, `SwiftUI`, `ServiceManagement`)
  - `MyBatVerify` (zero-dependency unit-check and live-probe CLI — avoids `XCTest`, which is absent in Command Line Tools-only environments)
- **App bundle script (`Scripts/build-app.sh`):** Runs `swift build -c <config>`, assembles `build/MyBat.app/Contents/{MacOS,Resources}`, copies `Info.plist` and `AppIcon.icns`, applies ad-hoc `codesign --force --sign - --deep`, and verifies with `codesign --verify --deep --strict`.
- **Verification criteria:**
  - All deterministic unit checks in `MyBatVerify` pass (`shouldResetOnUnplug` at `> 5%` or `>= 80%`, `BAT`/`CHG`/`PLG` labels, `time_nonempty` scaling, direct-share sum guarantee, 5-min rate floor, popover cap, watchlist exemption, cumulative discharge + jitter resistance, legacy JSON decoding, `EnergyModel` overlap pro-rating, `PowerOut<N>` deltas/resets/pro-rating/re-anchoring, Option B hardware odometer + two's-complement decoding + `actualPercent`, charging-voltage spike invariance, `macOS System` breakdown sum guarantee, reboot UUID detection).
  - Live `top` check confirms `0.0%` idle CPU, `0.0` power impact, minimal idle wakeups, and `< 20 MB` private memory footprint.
  - Light/Dark Mode menu bar visibility verified on both dark and light wallpapers.
