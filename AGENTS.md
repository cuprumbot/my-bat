# AGENTS.md — Repository Guide for Coding Agents

This file gives coding agents everything needed to navigate, build, test, and safely modify **MyBat** without introducing regressions. See [SPEC.md](SPEC.md) for the full product and technical specification.

---

## Project Layout

```text
Package.swift                         # SwiftPM (macOS 14+, zero external deps)
SPEC.md                               # Product, telemetry, math, and UI specification
Resources/
  Info.plist                          # LSUIElement=true, CFBundleIconFile=AppIcon
  AppIcon.icns                        # Generated macOS Dock icon
Scripts/
  build-app.sh                        # Builds SwiftPM binary -> build/MyBat.app + ad-hoc codesign
  generate-icon.swift                 # Procedurally generates Resources/AppIcon.icns via iconutil
Sources/
  MyBatCore/                          # Core library (SQLite3, IOKit, AppKit)
    Models.swift                      # Data models, Formatting helpers, SystemBootID, Session decoding
    PowerDataProvider.swift           # Protocol abstracting coalition + hardware rail providers
    PowerlogProvider.swift            # Read-only incremental Powerlog SQLite queries + timebase fix
    BatteryMonitor.swift              # IOKit AppleSmartBattery reader + power-source notifications
    AppMetadataCache.swift            # NSWorkspace app/system classification + cached names/icons
    UsageCalculator.swift             # Pure calculation engine (direct share, %/hr, hardware rails)
    SessionStore.swift                # Atomic JSON persistence in ~/Library/Application Support/MyBat/
    SessionCoordinator.swift          # Orchestrates refreshes, resets, reboot checks, migrations
  MyBat/                              # App executable (AppKit, SwiftUI, ServiceManagement)
    App/main.swift                    # MainActor-isolated NSApplication entry (.accessory)
    App/AppDelegate.swift             # NSStatusItem, NSPopover, NSWindow, Dock toggle, timers, sleep
    App/MyBatViewModel.swift          # ObservableObject bridging SessionCoordinator to SwiftUI
    System/LoginItemManager.swift     # SMAppService.mainApp wrapper
    UI/StatusBarView.swift            # Dual-bitmap wallpaper-aware [icon] [14pt %] renderer
    UI/PopoverView.swift              # Left-click popover (0-5 real apps + macOS System + Screen & HW)
    UI/MainWindowView.swift           # Full window, sorting, watchlist, small spenders, HW dropdown
    UI/SettingsView.swift             # Watchlist editor, hide threshold picker, Launch at Login
  MyBatVerify/
    main.swift                        # Zero-dependency unit checks + live Powerlog probe CLI
```

`build/` and `.build/` are gitignored. Keep `MyBat.app` in `build/MyBat.app` during local testing until explicitly asked to install into `/Applications`.

---

## Essential Commands

```bash
# Run deterministic unit checks + live read-only Powerlog probe
swift run MyBatVerify

# Build release app bundle (ad-hoc signed + verified)
./Scripts/build-app.sh release

# Restart running app after rebuilding
pkill -f "MyBat.app/Contents/MacOS/MyBat" || true
open build/MyBat.app

# Verify bundle signature
codesign --verify --deep --strict build/MyBat.app

# Regenerate AppIcon.icns after modifying Scripts/generate-icon.swift
swift Scripts/generate-icon.swift .

# Check idle CPU / wakeups / memory footprint (must settle to 0.0% CPU / 0.0 POWER)
top -pid "$(pgrep -f 'MyBat.app/Contents/MacOS/MyBat' | head -n 1)" -l 4 -s 1 -stats pid,command,cpu,csw,power,idlew,mem
```

---

## Critical Constraints & Gotchas (Do Not Regress)

1. **Do NOT use SwiftUI `@State` macros.**
   - Command Line Tools-only macOS environments lack Xcode's `SwiftUIMacros` plugin, causing compilation failures on `@State`.
   - Keep view state in `@Published` properties on `@MainActor ObservableObject` classes (e.g., `MainWindowUIState`, `SettingsUIState`).
2. **Keep `main.swift` wrapped in `MainActor.assumeIsolated { ... }`.**
   - Avoids Swift actor-isolation errors when constructing `@MainActor final class AppDelegate` synchronously.
3. **Never mutate `statusItem.button.image` from `viewDidChangeEffectiveAppearance()`.**
   - AppKit temporarily calls `setAppearance:` on the status item view while snapshotting unfocused-display replicants. Mutating `button.image` there triggers an infinite ~90% CPU feedback loop.
4. **Never determine menu bar text color from `UserDefaults("AppleInterfaceStyle")`.**
   - macOS selects the menu bar appearance from the **desktop wallpaper**, so Light Mode over a dark wallpaper still renders a dark menu bar.
   - Keep `StatusBarImageRenderer`'s dual pre-rasterized 2× bitmaps (white & black) selected via `NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua` inside `NSImage(size:flipped:drawingHandler:)`.
5. **Keep `image.isTemplate = false` on the status bar image.**
   - macOS double-dims `isTemplate = true` status bar images on unfocused displays.
6. **Always normalize Powerlog `time_nonempty` via `mach_timebase_info`.**
   - On Apple Silicon, raw `time_nonempty` is scaled by `numer / denom` (`125 / 3`). Multiply by `Double(info.denom) / Double(info.numer)` and clamp to `[0, timestampEnd - timestamp]`.
7. **Always open Powerlog strictly read-only.**
   - Use `SQLITE_OPEN_READONLY | SQLITE_OPEN_URI`, `file:<encodedPath>?mode=ro`, and `sqlite3_busy_timeout(db, 200)`.
   - Never rely on root/`sudo` or `powermetrics`.
8. **Use `kern.bootsessionuuid` for reboot detection, not `kern.boottime`.**
   - `kern.bootsessionuuid` changes on every shutdown/restart and stays identical across sleep/wake.
9. **Keep `TrackingSession` JSON decoding backwards-compatible.**
   - Always use `decodeIfPresent` with defaults when adding persisted fields, and migrate existing `session.json` in place inside `SessionCoordinator.init`.
10. **Keep `LSUIElement = true` in `Info.plist`.**
    - Toggle `NSApp.setActivationPolicy(.regular)` when opening the main window and back to `.accessory` in `windowWillClose(_:)` so the app appears in the Dock only while the window is open.
11. **Keep `MyBat.app` classified as a user app even outside `/Applications/`.**
    - Handled in `AppMetadataCache.isUserApplicationPath(_:)`.
12. **Do not add `XCTest` targets.**
    - Command Line Tools-only setups do not include `XCTest.framework`. Add new deterministic unit checks directly to `Sources/MyBatVerify/main.swift`.

---

## Coding & UI Conventions

- **Zero external dependencies.** Use only standard Apple frameworks (`Foundation`, `AppKit`, `SwiftUI`, `IOKit`, `ServiceManagement`, `UniformTypeIdentifiers`, `sqlite3`, `Darwin`).
- **Keep pure math in `UsageCalculator`** (no SQLite/IOKit calls) so `MyBatVerify` can test it deterministically with stubs.
- **Anti-vibecode UI standards:** No emojis, no redundant chips/pills/badges, no watts/joules/mAh in UI copy, use `.monospacedDigit()` for all numeric columns, and use semantic SwiftUI/AppKit colors so Light and Dark Mode stay native.
- **Never commit user screenshots or local build artifacts** (`.build/`, `build/`).

---

## Verification Checklist Before Committing

1. `swift run MyBatVerify` passes all unit checks with zero failures.
2. `./Scripts/build-app.sh release` succeeds and `codesign --verify --deep --strict build/MyBat.app` prints OK.
3. Live `MyBat.app` process stays at `0.0%` CPU, `0.0` power impact, and low memory (`< 20 MB` private footprint) once idle.
4. For any `StatusBarView` change, verify readability in Dark Mode, Light Mode over a dark wallpaper, and Light Mode over a light wallpaper, as well as on an unfocused secondary display.
