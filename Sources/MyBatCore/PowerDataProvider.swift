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
}
