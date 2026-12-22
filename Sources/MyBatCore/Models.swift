import Foundation

public enum BatteryStateLabel: String, Codable, Equatable, Sendable {
    case battery = "BAT"
    case charging = "CHG"
    case plugged = "PLG"

    public var statusDescription: String {
        switch self {
        case .battery: return "Discharging"
        case .charging: return "Charging"
        case .plugged: return "Plugged in"
        }
    }
}

public struct BatterySnapshot: Codable, Equatable, Sendable {
    public let timestamp: Date
    public let displayPercent: Int
    public let rawCurrentMah: Int
    public let rawMaxMah: Int
    public let voltageMv: Int
    public let externalConnected: Bool
    public let isCharging: Bool

    public init(
        timestamp: Date = Date(),
        displayPercent: Int,
        rawCurrentMah: Int,
        rawMaxMah: Int,
        voltageMv: Int,
        externalConnected: Bool,
        isCharging: Bool
    ) {
        self.timestamp = timestamp
        self.displayPercent = displayPercent
        self.rawCurrentMah = rawCurrentMah
        self.rawMaxMah = rawMaxMah
        self.voltageMv = voltageMv
        self.externalConnected = externalConnected
        self.isCharging = isCharging
    }

    public var stateLabel: BatteryStateLabel {
        if !externalConnected {
            return .battery
        }
        return isCharging ? .charging : .plugged
    }

    public var rawPercent: Double {
        guard rawMaxMah > 0 else { return Double(displayPercent) }
        return Double(rawCurrentMah) / Double(rawMaxMah) * 100.0
    }

    public var fullPackJoules: Double {
        guard rawMaxMah > 0, voltageMv > 0 else { return 0 }
        return Double(rawMaxMah) * (Double(voltageMv) / 1000.0) * 3.6
    }
}

public struct CoalitionSample: Equatable, Sendable {
    public let id: Int64
    public let startTimestamp: TimeInterval
    public let endTimestamp: TimeInterval
    public let bundleId: String
    public let launchdName: String
    public let cpuEnergyNj: Double
    public let gpuEnergyNj: Double
    public let aneEnergyNj: Double
    public let timeNonemptySeconds: Double

    public init(
        id: Int64,
        startTimestamp: TimeInterval,
        endTimestamp: TimeInterval,
        bundleId: String,
        launchdName: String,
        cpuEnergyNj: Double,
        gpuEnergyNj: Double,
        aneEnergyNj: Double,
        timeNonemptySeconds: Double
    ) {
        self.id = id
        self.startTimestamp = startTimestamp
        self.endTimestamp = endTimestamp
        self.bundleId = bundleId
        self.launchdName = launchdName
        self.cpuEnergyNj = cpuEnergyNj
        self.gpuEnergyNj = gpuEnergyNj
        self.aneEnergyNj = aneEnergyNj
        self.timeNonemptySeconds = timeNonemptySeconds
    }

    public var totalEnergyJoules: Double {
        max(0, (cpuEnergyNj + gpuEnergyNj + aneEnergyNj) / 1_000_000_000.0)
    }

    public var intervalDurationSeconds: Double {
        max(0, endTimestamp - startTimestamp)
    }
}

public struct BatteryHistoryPoint: Equatable, Sendable {
    public let timestamp: TimeInterval
    public let displayPercent: Int
    public let rawCurrentMah: Int
    public let rawMaxMah: Int
    public let voltageMv: Int
    public let externalConnected: Bool
    public let isCharging: Bool

    public init(
        timestamp: TimeInterval,
        displayPercent: Int,
        rawCurrentMah: Int,
        rawMaxMah: Int,
        voltageMv: Int,
        externalConnected: Bool,
        isCharging: Bool
    ) {
        self.timestamp = timestamp
        self.displayPercent = displayPercent
        self.rawCurrentMah = rawCurrentMah
        self.rawMaxMah = rawMaxMah
        self.voltageMv = voltageMv
        self.externalConnected = externalConnected
        self.isCharging = isCharging
    }
}

public struct AccumulatedCoalition: Codable, Equatable, Sendable {
    public var bundleId: String
    public var launchdName: String
    public var energyJoules: Double
    public var activeSeconds: Double

    public init(bundleId: String, launchdName: String, energyJoules: Double = 0, activeSeconds: Double = 0) {
        self.bundleId = bundleId
        self.launchdName = launchdName
        self.energyJoules = energyJoules
        self.activeSeconds = activeSeconds
    }
}

public struct HardwareEnergySample: Equatable, Sendable {
    public let id: Int64
    public let endTimestamp: TimeInterval
    public let sampleTimeSeconds: Double
    public let memoryFabricJoules: Double
    public let gpuOverheadJoules: Double
    public let displayEnginesJoules: Double
    public let mediaNeuralJoules: Double

    public init(
        id: Int64,
        endTimestamp: TimeInterval,
        sampleTimeSeconds: Double,
        memoryFabricJoules: Double,
        gpuOverheadJoules: Double,
        displayEnginesJoules: Double,
        mediaNeuralJoules: Double
    ) {
        self.id = id
        self.endTimestamp = endTimestamp
        self.sampleTimeSeconds = sampleTimeSeconds
        self.memoryFabricJoules = memoryFabricJoules
        self.gpuOverheadJoules = gpuOverheadJoules
        self.displayEnginesJoules = displayEnginesJoules
        self.mediaNeuralJoules = mediaNeuralJoules
    }
}

public struct HardwareEnergyTotals: Codable, Equatable, Sendable {
    public var memoryFabricJoules: Double
    public var gpuOverheadJoules: Double
    public var displayEnginesJoules: Double
    public var mediaNeuralJoules: Double

    public init(
        memoryFabricJoules: Double = 0,
        gpuOverheadJoules: Double = 0,
        displayEnginesJoules: Double = 0,
        mediaNeuralJoules: Double = 0
    ) {
        self.memoryFabricJoules = memoryFabricJoules
        self.gpuOverheadJoules = gpuOverheadJoules
        self.displayEnginesJoules = displayEnginesJoules
        self.mediaNeuralJoules = mediaNeuralJoules
    }

    public mutating func add(_ sample: HardwareEnergySample, sessionStart: TimeInterval) {
        let intervalStart = sample.endTimestamp - sample.sampleTimeSeconds
        guard sample.endTimestamp > sessionStart, sample.sampleTimeSeconds > 0 else { return }
        let overlap = max(0, sample.endTimestamp - max(intervalStart, sessionStart))
        let ratio = min(1.0, overlap / sample.sampleTimeSeconds)
        guard ratio > 0 else { return }

        memoryFabricJoules += max(0, sample.memoryFabricJoules) * ratio
        gpuOverheadJoules += max(0, sample.gpuOverheadJoules) * ratio
        displayEnginesJoules += max(0, sample.displayEnginesJoules) * ratio
        mediaNeuralJoules += max(0, sample.mediaNeuralJoules) * ratio
    }
}

public struct HardwareSubItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let symbolName: String
    public let percentOfBattery: Double
    public let percentPerHour: Double?
    public let isMeasured: Bool

    public init(
        id: String,
        displayName: String,
        symbolName: String,
        percentOfBattery: Double,
        percentPerHour: Double?,
        isMeasured: Bool
    ) {
        self.id = id
        self.displayName = displayName
        self.symbolName = symbolName
        self.percentOfBattery = percentOfBattery
        self.percentPerHour = percentPerHour
        self.isMeasured = isMeasured
    }
}

public struct PlugTrackingState: Codable, Equatable, Sendable {
    public var plugStartPercent: Double
    public var plugPeakPercent: Double

    public init(plugStartPercent: Double, plugPeakPercent: Double) {
        self.plugStartPercent = plugStartPercent
        self.plugPeakPercent = plugPeakPercent
    }
}

public struct TrackingSession: Codable, Equatable, Sendable {
    public var startTimestamp: TimeInterval
    public var startRawMah: Int
    public var startRawMaxMah: Int
    public var startVoltageMv: Int
    public var startDisplayPercent: Int
    public var lastSeenPowerlogRowID: Int64
    public var lastSeenTimestamp: TimeInterval
    public var lastBatteryTimestamp: TimeInterval
    public var awakeSeconds: Double
    public var voltageSumMv: Double
    public var voltageSampleCount: Int
    public var accumulatedByKey: [String: AccumulatedCoalition]
    public var plugTracking: PlugTrackingState?
    public var cumulativeDischargedMah: Double
    public var lastRawMah: Int?
    public var lastSeenEnergyModelRowID: Int64
    public var hardwareEnergy: HardwareEnergyTotals

    public init(
        startTimestamp: TimeInterval,
        startRawMah: Int,
        startRawMaxMah: Int,
        startVoltageMv: Int,
        startDisplayPercent: Int,
        lastSeenPowerlogRowID: Int64 = 0,
        lastSeenTimestamp: TimeInterval? = nil,
        awakeSeconds: Double = 0,
        plugTracking: PlugTrackingState? = nil,
        cumulativeDischargedMah: Double = 0,
        lastRawMah: Int? = nil,
        lastSeenEnergyModelRowID: Int64 = 0,
        hardwareEnergy: HardwareEnergyTotals = HardwareEnergyTotals()
    ) {
        self.startTimestamp = startTimestamp
        self.startRawMah = startRawMah
        self.startRawMaxMah = startRawMaxMah
        self.startVoltageMv = startVoltageMv
        self.startDisplayPercent = startDisplayPercent
        self.lastSeenPowerlogRowID = lastSeenPowerlogRowID
        self.lastSeenTimestamp = lastSeenTimestamp ?? startTimestamp
        self.lastBatteryTimestamp = startTimestamp
        self.awakeSeconds = awakeSeconds
        self.voltageSumMv = Double(startVoltageMv)
        self.voltageSampleCount = 1
        self.accumulatedByKey = [:]
        self.plugTracking = plugTracking
        self.cumulativeDischargedMah = cumulativeDischargedMah
        self.lastRawMah = lastRawMah ?? startRawMah
        self.lastSeenEnergyModelRowID = lastSeenEnergyModelRowID
        self.hardwareEnergy = hardwareEnergy
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        startTimestamp = try container.decode(TimeInterval.self, forKey: .startTimestamp)
        startRawMah = try container.decode(Int.self, forKey: .startRawMah)
        startRawMaxMah = try container.decode(Int.self, forKey: .startRawMaxMah)
        startVoltageMv = try container.decode(Int.self, forKey: .startVoltageMv)
        startDisplayPercent = try container.decode(Int.self, forKey: .startDisplayPercent)
        lastSeenPowerlogRowID = try container.decode(Int64.self, forKey: .lastSeenPowerlogRowID)
        lastSeenTimestamp = try container.decode(TimeInterval.self, forKey: .lastSeenTimestamp)
        lastBatteryTimestamp = try container.decode(TimeInterval.self, forKey: .lastBatteryTimestamp)
        awakeSeconds = try container.decode(Double.self, forKey: .awakeSeconds)
        voltageSumMv = try container.decode(Double.self, forKey: .voltageSumMv)
        voltageSampleCount = try container.decode(Int.self, forKey: .voltageSampleCount)
        accumulatedByKey = try container.decode([String: AccumulatedCoalition].self, forKey: .accumulatedByKey)
        plugTracking = try container.decodeIfPresent(PlugTrackingState.self, forKey: .plugTracking)
        cumulativeDischargedMah = try container.decodeIfPresent(Double.self, forKey: .cumulativeDischargedMah) ?? 0
        lastRawMah = try container.decodeIfPresent(Int.self, forKey: .lastRawMah)
        lastSeenEnergyModelRowID = try container.decodeIfPresent(Int64.self, forKey: .lastSeenEnergyModelRowID) ?? 0
        hardwareEnergy = try container.decodeIfPresent(HardwareEnergyTotals.self, forKey: .hardwareEnergy) ?? HardwareEnergyTotals()
    }

    public mutating func addHardwareSample(_ sample: HardwareEnergySample) {
        hardwareEnergy.add(sample, sessionStart: startTimestamp)
        if sample.id > lastSeenEnergyModelRowID {
            lastSeenEnergyModelRowID = sample.id
        }
    }

    /// Updates cumulative discharge safely across small top-ups and fuel-gauge jitter.
    public mutating func recordBatteryLevel(rawCurrentMah: Int, isExternalConnected: Bool, wasExternalConnected: Bool) {
        if isExternalConnected {
            lastRawMah = rawCurrentMah
            return
        }

        if wasExternalConnected || lastRawMah == nil {
            // Resuming discharge after unplugging (without auto-reset): re-anchor at the new higher level.
            lastRawMah = rawCurrentMah
            return
        }

        if let prevMah = lastRawMah, rawCurrentMah < prevMah {
            cumulativeDischargedMah += Double(prevMah - rawCurrentMah)
            lastRawMah = rawCurrentMah
        }
        // Ignore small upward gauge bounces while continuously discharging to avoid double-counting.
    }

    public var averageVoltageMv: Double {
        guard voltageSampleCount > 0 else { return Double(startVoltageMv) }
        return voltageSumMv / Double(voltageSampleCount)
    }

    public var fullPackJoules: Double {
        guard startRawMaxMah > 0 else { return 0 }
        return Double(startRawMaxMah) * (averageVoltageMv / 1000.0) * 3.6
    }

    public mutating func recordVoltageSample(_ voltageMv: Int) {
        guard voltageMv > 0 else { return }
        voltageSumMv += Double(voltageMv)
        voltageSampleCount += 1
    }

    public mutating func addSample(_ sample: CoalitionSample) {
        let key = sample.bundleId.isEmpty ? sample.launchdName : sample.bundleId
        guard !key.isEmpty else { return }
        var entry = accumulatedByKey[key] ?? AccumulatedCoalition(
            bundleId: sample.bundleId,
            launchdName: sample.launchdName
        )
        entry.energyJoules += sample.totalEnergyJoules
        entry.activeSeconds += sample.timeNonemptySeconds
        accumulatedByKey[key] = entry
        if sample.id > lastSeenPowerlogRowID {
            lastSeenPowerlogRowID = sample.id
        }
        if sample.endTimestamp > lastSeenTimestamp {
            lastSeenTimestamp = sample.endTimestamp
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var watchlistBundleIds: [String]
    public var hideThresholdPercent: Double
    public var minRateMinutes: Double

    public static let defaultWatchlistBundleIds: [String] = [
        "org.mozilla.firefox",
        "com.microsoft.Excel",
        "com.microsoft.Powerpoint",
        "com.spotify.client",
        "com.google.antigravity-ide",
        "com.anthropic.claudefordesktop",
        "com.microsoft.VSCode",
        "com.vmware.fusion"
    ]

    public init(
        watchlistBundleIds: [String] = AppSettings.defaultWatchlistBundleIds,
        hideThresholdPercent: Double = 0.5,
        minRateMinutes: Double = 5.0
    ) {
        self.watchlistBundleIds = watchlistBundleIds
        self.hideThresholdPercent = hideThresholdPercent
        self.minRateMinutes = minRateMinutes
    }
}

public enum AppUsageKind: String, Equatable, Sendable {
    case app
    case macOSSystem
    case screenAndHardware
}

public struct AppUsage: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let bundleId: String?
    public let kind: AppUsageKind
    public let energyJoules: Double
    public let percentOfBattery: Double
    public let activeSeconds: Double
    public let percentPerHour: Double?

    public init(
        id: String,
        displayName: String,
        bundleId: String?,
        kind: AppUsageKind,
        energyJoules: Double,
        percentOfBattery: Double,
        activeSeconds: Double,
        percentPerHour: Double?
    ) {
        self.id = id
        self.displayName = displayName
        self.bundleId = bundleId
        self.kind = kind
        self.energyJoules = energyJoules
        self.percentOfBattery = percentOfBattery
        self.activeSeconds = activeSeconds
        self.percentPerHour = percentPerHour
    }
}

public struct UsageSummary: Equatable, Sendable {
    public let sessionStart: Date
    public let elapsedSessionSeconds: Double
    public let batteryDropPercent: Double
    public let currentBattery: BatterySnapshot
    public let topApps: [AppUsage]
    public let allApps: [AppUsage]
    public let macOSSystem: AppUsage?
    public let screenAndHardware: AppUsage?
    public let hardwareBreakdown: [HardwareSubItem]
    public let dataSourceName: String

    public init(
        sessionStart: Date,
        elapsedSessionSeconds: Double,
        batteryDropPercent: Double,
        currentBattery: BatterySnapshot,
        topApps: [AppUsage],
        allApps: [AppUsage],
        macOSSystem: AppUsage?,
        screenAndHardware: AppUsage?,
        hardwareBreakdown: [HardwareSubItem] = [],
        dataSourceName: String
    ) {
        self.sessionStart = sessionStart
        self.elapsedSessionSeconds = elapsedSessionSeconds
        self.batteryDropPercent = batteryDropPercent
        self.currentBattery = currentBattery
        self.topApps = topApps
        self.allApps = allApps
        self.macOSSystem = macOSSystem
        self.screenAndHardware = screenAndHardware
        self.hardwareBreakdown = hardwareBreakdown
        self.dataSourceName = dataSourceName
    }
}

public enum UsageFormatting {
    public static func percent(_ value: Double) -> String {
        if value <= 0 {
            return "0.0%"
        }
        if value < 0.1 {
            return "<0.1%"
        }
        return String(format: "%.1f%%", value)
    }

    public static func dropPercent(_ value: Double) -> String {
        if value <= 0.05 {
            return "0%"
        }
        return String(format: "-%.1f%%", value)
            .replacingOccurrences(of: ".0%", with: "%")
    }

    public static func rate(_ value: Double?) -> String {
        guard let value = value else {
            return "—"
        }
        if value <= 0 {
            return "0.0%/hr"
        }
        if value < 0.1 {
            return "<0.1%/hr"
        }
        return String(format: "%.1f%%/hr", value)
    }

    public static func duration(_ seconds: Double) -> String {
        let totalMinutes = max(0, Int(seconds / 60))
        if totalMinutes < 1 {
            return "<1m"
        }
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours == 0 {
            return "\(minutes)m"
        }
        if minutes == 0 {
            return "\(hours)h"
        }
        return "\(hours)h \(minutes)m"
    }

    public static func sessionStartTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        if Calendar.current.isDateInToday(date) {
            formatter.dateFormat = "h:mm a"
        } else {
            formatter.dateFormat = "MMM d, h:mm a"
        }
        return formatter.string(from: date)
    }
}
