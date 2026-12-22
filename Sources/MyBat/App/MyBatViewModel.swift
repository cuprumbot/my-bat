import AppKit
import MyBatCore

struct InstalledAppOption: Identifiable, Hashable {
    let bundleId: String
    let name: String
    let url: URL

    var id: String { bundleId }
}

@MainActor
final class MyBatViewModel: ObservableObject {
    @Published private(set) var summary: UsageSummary
    @Published private(set) var settings: AppSettings

    private let coordinator: SessionCoordinator
    var onSummaryChange: (() -> Void)?

    init(coordinator: SessionCoordinator) {
        self.coordinator = coordinator
        self.summary = coordinator.latestSummary
        self.settings = coordinator.settings
    }

    var currentBattery: BatterySnapshot {
        summary.currentBattery
    }

    func icon(for usage: AppUsage) -> NSImage? {
        guard let bundleId = usage.bundleId else { return nil }
        return coordinator.metadataCache.icon(bundleId: bundleId, launchdName: "")
    }

    func icon(forBundleId bundleId: String) -> NSImage? {
        coordinator.metadataCache.icon(bundleId: bundleId, launchdName: "")
    }

    func displayName(forBundleId bundleId: String) -> String {
        coordinator.metadataCache.displayName(bundleId: bundleId, launchdName: bundleId)
    }

    func fullViewPartition() -> (visible: [AppUsage], hidden: [AppUsage]) {
        UsageCalculator.partitionForFullView(apps: summary.allApps, settings: settings)
    }

    func refresh(trackPowerlog: Bool = true) {
        summary = coordinator.refresh(trackPowerlog: trackPowerlog)
        onSummaryChange?()
    }

    func refresh(with snapshot: BatterySnapshot) {
        summary = coordinator.refresh(
            batteryOverride: snapshot,
            trackPowerlog: !snapshot.externalConnected
        )
        onSummaryChange?()
    }

    func resetNow() {
        coordinator.resetNow()
        summary = coordinator.latestSummary
        onSummaryChange?()
    }

    func addWatchlistBundleId(_ bundleId: String) {
        let trimmed = bundleId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !settings.watchlistBundleIds.contains(trimmed) else { return }
        var updated = settings
        updated.watchlistBundleIds.append(trimmed)
        applySettings(updated)
    }

    func removeWatchlistBundleId(_ bundleId: String) {
        var updated = settings
        updated.watchlistBundleIds.removeAll { $0 == bundleId }
        applySettings(updated)
    }

    func setHideThreshold(_ threshold: Double) {
        var updated = settings
        updated.hideThresholdPercent = threshold
        applySettings(updated)
    }

    func availableAppsToAdd() -> [InstalledAppOption] {
        let existing = Set(settings.watchlistBundleIds)
        var byBundleId: [String: InstalledAppOption] = [:]

        let fm = FileManager.default
        let searchRoots: [URL] = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]

        for root in searchRoots {
            guard let items = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }
            for url in items where url.pathExtension == "app" {
                guard let bundle = Bundle(url: url),
                      let bundleId = bundle.bundleIdentifier,
                      !existing.contains(bundleId),
                      byBundleId[bundleId] == nil else { continue }
                let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                byBundleId[bundleId] = InstalledAppOption(bundleId: bundleId, name: name, url: url)
            }
        }

        // Include any currently seen session apps not in those top-level dirs (e.g., Antigravity).
        for app in summary.allApps {
            guard let bundleId = app.bundleId,
                  !existing.contains(bundleId),
                  byBundleId[bundleId] == nil,
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { continue }
            byBundleId[bundleId] = InstalledAppOption(bundleId: bundleId, name: app.displayName, url: url)
        }

        return byBundleId.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private func applySettings(_ newSettings: AppSettings) {
        coordinator.updateSettings(newSettings)
        settings = coordinator.settings
        summary = coordinator.latestSummary
    }
}
