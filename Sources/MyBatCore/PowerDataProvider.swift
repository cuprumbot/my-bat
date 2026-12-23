import Foundation

public struct SessionBaseline: Equatable, Sendable {
    public let timestamp: TimeInterval
    public let rawMah: Int
    public let rawMaxMah: Int
    public let voltageMv: Int
    public let displayPercent: Int

    public init(
        timestamp: TimeInterval,
        rawMah: Int,
        rawMaxMah: Int,
        voltageMv: Int,
        displayPercent: Int
    ) {
        self.timestamp = timestamp
        self.rawMah = rawMah
        self.rawMaxMah = rawMaxMah
        self.voltageMv = voltageMv
        self.displayPercent = displayPercent
    }
}

public protocol PowerDataProvider: AnyObject {
    var name: String { get }

    /// Fetch coalition energy intervals strictly after `afterRowID` (or ending >= `sinceTimestamp` if `afterRowID == 0`).
    func fetchSamples(afterRowID: Int64, sinceTimestamp: TimeInterval) -> [CoalitionSample]

    /// Returns the maximum row ID currently present in the underlying store (used to detect DB rotation).
    func latestRowID() -> Int64

    /// Returns recent battery history points ordered newest-first.
    func fetchBatteryHistory(limit: Int) -> [BatteryHistoryPoint]

    /// Fetch measured SoC hardware rail energy samples strictly after `afterRowID`.
    func fetchHardwareSamples(afterRowID: Int64, sinceTimestamp: TimeInterval) -> [HardwareEnergySample]

    /// Returns the maximum row ID currently present in the hardware energy table.
    func latestHardwareRowID() -> Int64

    /// Returns the latest PowerOut snapshot for each active external USB-C port.
    func latestPowerOutSnapshots() -> [PowerOutSample]

    /// Fetch external USB-C PowerOut samples across all active ports after per-port row ID cursors.
    func fetchPowerOutSamples(afterRowIDByPort: [String: Int64], sinceTimestamp: TimeInterval) -> [PowerOutSample]
}

public extension PowerDataProvider {
    func fetchHardwareSamples(afterRowID: Int64, sinceTimestamp: TimeInterval) -> [HardwareEnergySample] { [] }
    func latestHardwareRowID() -> Int64 { 0 }
    func latestPowerOutSnapshots() -> [PowerOutSample] { [] }
    func fetchPowerOutSamples(afterRowIDByPort: [String: Int64], sinceTimestamp: TimeInterval) -> [PowerOutSample] { [] }
}
