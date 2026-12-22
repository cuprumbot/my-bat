import AppKit
import MyBatCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var mainWindow: NSWindow?
    private let mainWindowUIState = MainWindowUIState()
    private let settingsUIState = SettingsUIState()
    private var batteryMonitor: BatteryMonitor!
    private var viewModel: MyBatViewModel!

    private var lastRenderedState: BatteryStateLabel?
    private var lastRenderedPercent: Int?
    private var lastRenderedDarkMode: Bool?
    private var refreshTimer: Timer?
    private var isSleeping = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        batteryMonitor = BatteryMonitor()
        let coordinator = SessionCoordinator(batteryMonitor: batteryMonitor)
        viewModel = MyBatViewModel(coordinator: coordinator)
        viewModel.onSummaryChange = { [weak self] in
            self?.updateStatusItemAppearance()
        }

        configurePopover()
        configureStatusItem()
        updateStatusItemAppearance()

        batteryMonitor.onPowerSourceChange = { [weak self] snapshot in
            Task { @MainActor in
                self?.handleBatteryChange(snapshot)
            }
        }
        batteryMonitor.startMonitoring()

        registerThemeObserver()
        registerSleepObservers()
        scheduleRefreshTimer()
    }

    func applicationWillTerminate(_ notification: Notification) {
        refreshTimer?.invalidate()
        batteryMonitor?.stopMonitoring()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
    }

    private func configureStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(handleStatusBarClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .imageOnly
        button.setAccessibilityLabel("MyBat battery usage")
    }

    private func configurePopover() {
        let hostingController = NSHostingController(
            rootView: PopoverView(
                viewModel: viewModel,
                onOpenFullView: { [weak self] in
                    self?.popover.performClose(nil)
                    self?.openMainWindow()
                },
                onQuit: {
                    NSApp.terminate(nil)
                }
            )
        )
        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = hostingController
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(from: sender)
            return
        }
        if event.type == .rightMouseUp {
            popover.performClose(sender)
            openMainWindow()
        } else {
            togglePopover(from: sender)
        }
    }

    private func togglePopover(from button: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(button)
        } else {
            viewModel.refresh(trackPowerlog: !viewModel.currentBattery.externalConnected)
            updateStatusItemAppearance()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            scheduleRefreshTimer()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        scheduleRefreshTimer()
    }

    private func handleBatteryChange(_ snapshot: BatterySnapshot) {
        viewModel.refresh(with: snapshot)
        updateStatusItemAppearance()
        scheduleRefreshTimer()
    }

    private func isSystemDarkMode() -> Bool {
        UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }

    private func registerThemeObserver() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleThemeChanged),
            name: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil
        )
    }

    @objc private func handleThemeChanged() {
        DispatchQueue.main.async { [weak self] in
            self?.updateStatusItemAppearance()
        }
    }

    private func updateStatusItemAppearance() {
        guard let button = statusItem?.button else { return }
        let label = viewModel.currentBattery.stateLabel
        let percent = viewModel.currentBattery.displayPercent
        let isDarkMenuBar = isSystemDarkMode()

        if label == lastRenderedState,
           percent == lastRenderedPercent,
           isDarkMenuBar == lastRenderedDarkMode {
            return
        }

        lastRenderedState = label
        lastRenderedPercent = percent
        lastRenderedDarkMode = isDarkMenuBar
        button.image = StatusBarImageRenderer.render(
            label: label,
            percent: percent,
            isDarkMenuBar: isDarkMenuBar
        )
        button.toolTip = "MyBat: \(percent)% (\(label.statusDescription))"
    }

    private func scheduleRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = nil

        guard !isSleeping else { return }

        // Pause Powerlog polling on AC power; IOKit notifications still update BAT/CHG/PLG and peak charge.
        guard !viewModel.currentBattery.externalConnected else { return }

        let isAnyUIOpen = popover.isShown || (mainWindow?.isVisible == true)
        let interval: TimeInterval = isAnyUIOpen ? 15.0 : 60.0
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isSleeping else { return }
                self.viewModel.refresh(trackPowerlog: !self.viewModel.currentBattery.externalConnected)
                self.updateStatusItemAppearance()
            }
        }
        timer.tolerance = interval * 0.15
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func registerSleepObservers() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(
            self,
            selector: #selector(handleWillSleep),
            name: NSWorkspace.willSleepNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(handleWillSleep),
            name: NSWorkspace.screensDidSleepNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(handleDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(handleDidWake),
            name: NSWorkspace.screensDidWakeNotification,
            object: nil
        )
    }

    @objc private func handleWillSleep() {
        isSleeping = true
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    @objc private func handleDidWake() {
        isSleeping = false
        viewModel.refresh(trackPowerlog: !viewModel.currentBattery.externalConnected)
        updateStatusItemAppearance()
        scheduleRefreshTimer()
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === mainWindow {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.mainWindow?.isVisible != true {
                    NSApp.setActivationPolicy(.accessory)
                }
                self.scheduleRefreshTimer()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openMainWindow()
        return true
    }

    private func openMainWindow() {
        if mainWindow == nil {
            let hosting = NSHostingController(
                rootView: MainWindowView(
                    viewModel: viewModel,
                    uiState: mainWindowUIState,
                    settingsState: settingsUIState
                )
            )
            let window = NSWindow(contentViewController: hosting)
            window.title = "MyBat"
            window.setContentSize(NSSize(width: 760, height: 660))
            window.minSize = NSSize(width: 620, height: 480)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setFrameAutosaveName("MyBatMainWindow")
            window.center()
            mainWindow = window
        }

        viewModel.refresh(trackPowerlog: !viewModel.currentBattery.externalConnected)
        updateStatusItemAppearance()

        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        mainWindow?.makeKeyAndOrderFront(nil)
        scheduleRefreshTimer()
    }
}
