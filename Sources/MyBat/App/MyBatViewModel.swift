import AppKit
import MyBatCore

@MainActor
final class MyBatViewModel: ObservableObject {
    @Published private(set) var summary: UsageSummary
    private let coordinator: SessionCoordinator

    init(coordinator: SessionCoordinator) {
        self.coordinator = coordinator
        self.summary = coordinator.latestSummary
    }

    func icon(for usage: AppUsage) -> NSImage? {
        guard let bundleId = usage.bundleId else { return nil }
        return coordinator.metadataCache.icon(bundleId: bundleId, launchdName: "")
    }

    func refresh(trackPowerlog: Bool = true) {
        summary = coordinator.refresh(trackPowerlog: trackPowerlog)
    }

    func refresh(with snapshot: BatterySnapshot) {
        summary = coordinator.refresh(
            batteryOverride: snapshot,
            trackPowerlog: !snapshot.externalConnected
        )
    }

    var currentBattery: BatterySnapshot {
        summary.currentBattery
    }
}
