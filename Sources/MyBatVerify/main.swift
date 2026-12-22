import Foundation
import MyBatCore

private final class StubClassifier: AppClassifying {
    private let userApps: Set<String>
    init(userApps: Set<String>) { self.userApps = userApps }
    func isUserFacingApp(bundleId: String, launchdName: String) -> Bool {
        userApps.contains(bundleId)
    }
    func displayName(bundleId: String, launchdName: String) -> String {
        bundleId.split(separator: ".").last.map(String.init) ?? launchdName
    }
}

private var failures = 0
private var checks = 0

private func check(_ condition: Bool, _ message: String) {
    checks += 1
    if !condition {
        failures += 1
        print("FAIL: \(message)")
    }
}

private func checkApprox(_ actual: Double, _ expected: Double, tolerance: Double = 0.01, _ message: String) {
    checks += 1
    if abs(actual - expected) > tolerance {
        failures += 1
        print("FAIL: \(message) — expected \(expected), got \(actual)")
    }
}

@main
struct MyBatVerifyMain {
    static func main() {
        runUnitChecks()
        if failures > 0 {
            print("\n\(failures) of \(checks) unit checks FAILED.")
            exit(1)
        }
        print("PASS: All \(checks) unit checks passed.\n")
        runLiveProbe()
    }

    private static func runUnitChecks() {
        // 1. Auto-reset trigger: > 10% gain OR >= 80% peak
        check(!UsageCalculator.shouldResetOnUnplug(plugStartPercent: 40, plugPeakPercent: 49.5), "9.5% gain below 80% should NOT reset")
        check(!UsageCalculator.shouldResetOnUnplug(plugStartPercent: 40, plugPeakPercent: 50.0), "exactly 10% gain below 80% should NOT reset")
        check(UsageCalculator.shouldResetOnUnplug(plugStartPercent: 40, plugPeakPercent: 50.1), ">10% gain should reset")
        check(UsageCalculator.shouldResetOnUnplug(plugStartPercent: 78, plugPeakPercent: 80.0), "reaching 80% should reset")
        check(UsageCalculator.shouldResetOnUnplug(plugStartPercent: 80, plugPeakPercent: 80.0), "holding at 80% should reset")

        // 2. Battery state labels (BAT / CHG / PLG)
        let bat = BatterySnapshot(displayPercent: 55, rawCurrentMah: 2500, rawMaxMah: 4550, voltageMv: 12000, externalConnected: false, isCharging: false)
        let chg = BatterySnapshot(displayPercent: 55, rawCurrentMah: 2500, rawMaxMah: 4550, voltageMv: 12000, externalConnected: true, isCharging: true)
        let plg = BatterySnapshot(displayPercent: 80, rawCurrentMah: 3640, rawMaxMah: 4550, voltageMv: 12000, externalConnected: true, isCharging: false)
        check(bat.stateLabel == .battery && bat.stateLabel.rawValue == "BAT", "BAT label")
        check(chg.stateLabel == .charging && chg.stateLabel.rawValue == "CHG", "CHG label")
        check(plg.stateLabel == .plugged && plg.stateLabel.rawValue == "PLG", "PLG label")

        // 3. Powerlog time_nonempty normalization (Apple Silicon 125/3 factor)
        let normalized = PowerlogProvider.normalizeTimeNonempty(
            rawValue: 15_750.0,
            intervalDurationSeconds: 378.0,
            denomOverNumer: 3.0 / 125.0
        )
        checkApprox(normalized, 378.0, tolerance: 0.1, "time_nonempty normalized to 378s")

        let partial = PowerlogProvider.normalizeTimeNonempty(
            rawValue: 3_918.5,
            intervalDurationSeconds: 378.0,
            denomOverNumer: 3.0 / 125.0
        )
        checkApprox(partial, 94.04, tolerance: 0.1, "partial interval normalized to ~94s")

        // 4. Direct share math, macOS System grouping, Screen and Hardware residual, 5-min floor, top-5 popover cap
        let startTs: TimeInterval = 1_000_000
        var session = TrackingSession(
            startTimestamp: startTs,
            startRawMah: 4000,
            startRawMaxMah: 4000,
            startVoltageMv: 10000, // fullPack = 4000 * 10 * 3.6 = 144,000 J (1% = 1,440 J)
            startDisplayPercent: 100,
            awakeSeconds: 3600 // 1 hour awake
        )
        let classifier = StubClassifier(userApps: ["a.1", "a.2", "a.3", "a.4", "a.5", "a.6", "org.mozilla.firefox"])
        let samples: [CoalitionSample] = [
            // Firefox: 1,440 J = 1.0%, 30m active -> 2.0%/hr
            CoalitionSample(id: 1, startTimestamp: startTs, endTimestamp: startTs + 1800, bundleId: "org.mozilla.firefox", launchdName: "", cpuEnergyNj: 1_440e9, gpuEnergyNj: 0, aneEnergyNj: 0, timeNonemptySeconds: 1800),
            // a.1..a.6: test top-5 truncation and <5m floor on a.6
            CoalitionSample(id: 2, startTimestamp: startTs, endTimestamp: startTs + 1800, bundleId: "a.1", launchdName: "", cpuEnergyNj: 720e9, gpuEnergyNj: 0, aneEnergyNj: 0, timeNonemptySeconds: 1800),
            CoalitionSample(id: 3, startTimestamp: startTs, endTimestamp: startTs + 1800, bundleId: "a.2", launchdName: "", cpuEnergyNj: 576e9, gpuEnergyNj: 0, aneEnergyNj: 0, timeNonemptySeconds: 1800),
            CoalitionSample(id: 4, startTimestamp: startTs, endTimestamp: startTs + 1800, bundleId: "a.3", launchdName: "", cpuEnergyNj: 432e9, gpuEnergyNj: 0, aneEnergyNj: 0, timeNonemptySeconds: 1800),
            CoalitionSample(id: 5, startTimestamp: startTs, endTimestamp: startTs + 1800, bundleId: "a.4", launchdName: "", cpuEnergyNj: 288e9, gpuEnergyNj: 0, aneEnergyNj: 0, timeNonemptySeconds: 1800),
            CoalitionSample(id: 6, startTimestamp: startTs, endTimestamp: startTs + 1800, bundleId: "a.5", launchdName: "", cpuEnergyNj: 144e9, gpuEnergyNj: 0, aneEnergyNj: 0, timeNonemptySeconds: 1800),
            CoalitionSample(id: 7, startTimestamp: startTs, endTimestamp: startTs + 120, bundleId: "a.6", launchdName: "", cpuEnergyNj: 72e9, gpuEnergyNj: 0, aneEnergyNj: 0, timeNonemptySeconds: 120),
            // System daemon (WindowServer)
            CoalitionSample(id: 8, startTimestamp: startTs, endTimestamp: startTs + 3600, bundleId: "", launchdName: "com.apple.WindowServer", cpuEnergyNj: 1_440e9, gpuEnergyNj: 0, aneEnergyNj: 0, timeNonemptySeconds: 3600)
        ]
        samples.forEach { session.addSample($0) }

        // 4000 -> 3600 mAh = 10% drop
        let endBat = BatterySnapshot(
            timestamp: Date(timeIntervalSince1970: startTs + 3600),
            displayPercent: 90,
            rawCurrentMah: 3600,
            rawMaxMah: 4000,
            voltageMv: 10000,
            externalConnected: false,
            isCharging: false
        )
        let settings = AppSettings(watchlistBundleIds: ["a.6"], hideThresholdPercent: 0.5, minRateMinutes: 5.0)
        session.recordBatteryLevel(
            rawCurrentMah: endBat.rawCurrentMah,
            isExternalConnected: endBat.externalConnected,
            wasExternalConnected: false
        )
        let summary = UsageCalculator.computeSummary(
            session: session,
            currentBattery: endBat,
            classifier: classifier,
            settings: settings,
            dataSourceName: "Stub"
        )

        check(summary.topApps.count == 5, "popover capped at 5 real apps")
        check(summary.topApps.first?.bundleId == "org.mozilla.firefox", "Firefox is #1")
        checkApprox(summary.topApps.first?.percentOfBattery ?? 0, 1.0, "Firefox = 1.0%")
        checkApprox(summary.topApps.first?.percentPerHour ?? 0, 2.0, "Firefox = 2.0%/hr (30m active)")
        checkApprox(summary.macOSSystem?.percentOfBattery ?? 0, 1.0, "macOS System = 1.0%")

        let sumApps = summary.allApps.reduce(0) { $0 + $1.percentOfBattery }
        let sumAll = sumApps + (summary.macOSSystem?.percentOfBattery ?? 0) + (summary.screenAndHardware?.percentOfBattery ?? 0)
        checkApprox(sumAll, 10.0, tolerance: 0.001, "Apps + macOS System + Screen and Hardware == total drop (10%)")

        let a6 = summary.allApps.first { $0.bundleId == "a.6" }
        check(a6?.percentPerHour == nil, "a.6 active <5m should show nil rate")

        // Watchlist exemption in full view: a.6 is 0.05% (<0.5%) but watchlisted with >0 energy -> visible!
        let partition = UsageCalculator.partitionForFullView(apps: summary.allApps, settings: settings)
        check(partition.visible.contains { $0.bundleId == "a.6" }, "watchlisted a.6 visible even under 0.5%")
        check(!partition.visible.contains { $0.bundleId == "a.5" }, "non-watchlisted a.5 (0.1%) hidden under 0.5%")

        // 5. Formatting helpers
        check(UsageFormatting.percent(0.04) == "<0.1%", "tiny percent format")
        check(UsageFormatting.percent(1.24) == "1.2%", "normal percent format")
        check(UsageFormatting.rate(nil) == "—", "nil rate format")
        check(UsageFormatting.duration(90 * 60) == "1h 30m", "duration format")

        // 6. Baseline lookup skips small <10% plug-in below 80%
        let history: [BatteryHistoryPoint] = [
            BatteryHistoryPoint(timestamp: 500, displayPercent: 48, rawCurrentMah: 1920, rawMaxMah: 4000, voltageMv: 11800, externalConnected: false, isCharging: false),
            BatteryHistoryPoint(timestamp: 400, displayPercent: 52, rawCurrentMah: 2080, rawMaxMah: 4000, voltageMv: 11800, externalConnected: false, isCharging: false), // unplug after only +5%
            BatteryHistoryPoint(timestamp: 300, displayPercent: 47, rawCurrentMah: 1880, rawMaxMah: 4000, voltageMv: 11800, externalConnected: true, isCharging: true),
            BatteryHistoryPoint(timestamp: 200, displayPercent: 75, rawCurrentMah: 3000, rawMaxMah: 4000, voltageMv: 12000, externalConnected: false, isCharging: false), // real reset start
            BatteryHistoryPoint(timestamp: 100, displayPercent: 80, rawCurrentMah: 3200, rawMaxMah: 4000, voltageMv: 12100, externalConnected: true, isCharging: false)
        ]
        let baseline = UsageCalculator.findCurrentSessionBaseline(from: history)
        check(baseline?.timestamp == 200, "baseline should skip small +5% plug-in below 80%")

        // 7. Cumulative discharge survives small top-up and ignores upward gauge jitter
        var cumSession = TrackingSession(
            startTimestamp: 1000,
            startRawMah: 1000,
            startRawMaxMah: 4000,
            startVoltageMv: 10000,
            startDisplayPercent: 25,
            awakeSeconds: 600
        )
        // Small +5% top-up (1000 -> 1200 mAh)
        cumSession.recordBatteryLevel(rawCurrentMah: 1200, isExternalConnected: true, wasExternalConnected: false)
        // Unplug at 1200 mAh
        cumSession.recordBatteryLevel(rawCurrentMah: 1200, isExternalConnected: false, wasExternalConnected: true)
        // Discharge 1200 -> 1080 mAh (= 120 mAh = 3.0% of 4000 mAh!)
        cumSession.recordBatteryLevel(rawCurrentMah: 1080, isExternalConnected: false, wasExternalConnected: false)
        // Upward jitter bounce 1080 -> 1085 -> 1080 must NOT double-count
        cumSession.recordBatteryLevel(rawCurrentMah: 1085, isExternalConnected: false, wasExternalConnected: false)
        cumSession.recordBatteryLevel(rawCurrentMah: 1080, isExternalConnected: false, wasExternalConnected: false)
        checkApprox(cumSession.cumulativeDischargedMah, 120.0, tolerance: 0.01, "cumulative discharge counts 120mAh after +5% top-up without jitter double-count")

        // Verify summary uses cumulativeDischargedMah even though endRaw (1080) > startRaw (1000)
        let afterTopUpBat = BatterySnapshot(
            timestamp: Date(timeIntervalSince1970: 1600),
            displayPercent: 27,
            rawCurrentMah: 1080,
            rawMaxMah: 4000,
            voltageMv: 10000,
            externalConnected: false,
            isCharging: false
        )
        let cumSummary = UsageCalculator.computeSummary(
            session: cumSession,
            currentBattery: afterTopUpBat,
            classifier: classifier,
            settings: settings,
            dataSourceName: "Stub"
        )
        checkApprox(cumSummary.batteryDropPercent, 3.0, tolerance: 0.01, "summary drop reflects cumulative 3.0% even above startRawMah")
        checkApprox(cumSummary.screenAndHardware?.percentOfBattery ?? 0, 3.0, tolerance: 0.01, "Screen and Hardware appears immediately after discharge post-top-up")

        // 8. Legacy session.json without cumulativeDischargedMah/lastRawMah decodes cleanly
        let legacyJSON = """
        {
          "accumulatedByKey": {},
          "awakeSeconds": 120,
          "lastBatteryTimestamp": 1000,
          "lastSeenPowerlogRowID": 10,
          "lastSeenTimestamp": 1000,
          "startDisplayPercent": 50,
          "startRawMah": 2000,
          "startRawMaxMah": 4000,
          "startTimestamp": 900,
          "startVoltageMv": 11500,
          "voltageSampleCount": 1,
          "voltageSumMv": 11500
        }
        """.data(using: .utf8)!
        let decodedLegacy = try? JSONDecoder().decode(TrackingSession.self, from: legacyJSON)
        check(decodedLegacy != nil && decodedLegacy?.cumulativeDischargedMah == 0 && decodedLegacy?.lastRawMah == nil && decodedLegacy?.lastSeenEnergyModelRowID == 0, "legacy session.json decodes cleanly")

        // 9. EnergyModel pro-rating and Screen and Hardware breakdown sum guarantee
        var hwSession = TrackingSession(
            startTimestamp: 1000,
            startRawMah: 4000,
            startRawMaxMah: 4000,
            startVoltageMv: 10000, // fullPack = 144,000 J (1% = 1,440 J)
            startDisplayPercent: 100,
            awakeSeconds: 3600
        )
        // Interval 800..1200 (400s), session started at 1000 -> 50% overlap!
        hwSession.addHardwareSample(HardwareEnergySample(
            id: 10,
            endTimestamp: 1200,
            sampleTimeSeconds: 400,
            memoryFabricJoules: 2880,   // 50% = 1440 J = 1.0%
            gpuOverheadJoules: 1440,    // 50% = 720 J = 0.5%
            displayEnginesJoules: 288,  // 50% = 144 J = 0.1%
            mediaNeuralJoules: 0
        ))
        hwSession.recordBatteryLevel(rawCurrentMah: 3800, isExternalConnected: false, wasExternalConnected: false) // 5.0% drop
        let hwBat = BatterySnapshot(
            timestamp: Date(timeIntervalSince1970: 1600),
            displayPercent: 95,
            rawCurrentMah: 3800,
            rawMaxMah: 4000,
            voltageMv: 10000,
            externalConnected: false,
            isCharging: false
        )
        let hwSummary = UsageCalculator.computeSummary(
            session: hwSession,
            currentBattery: hwBat,
            classifier: classifier,
            settings: settings,
            dataSourceName: "Stub"
        )
        let breakdownSum = hwSummary.hardwareBreakdown.reduce(0) { $0 + $1.percentOfBattery }
        checkApprox(breakdownSum, hwSummary.screenAndHardware?.percentOfBattery ?? 0, tolerance: 0.001, "hardware breakdown sums exactly to Screen and Hardware")
        checkApprox(hwSummary.hardwareBreakdown.first { $0.id == "__hw_memory_fabric__" }?.percentOfBattery ?? 0, 1.0, tolerance: 0.01, "pro-rated Memory & Fabric = 1.0%")
        checkApprox(hwSummary.hardwareBreakdown.first { $0.id == "__hw_other__" }?.percentOfBattery ?? 0, 3.4, tolerance: 0.01, "Backlight, USB & Other remainder = 3.4%")

        // 10. Reboot detection resets only when boot session UUID changes (never on sleep)
        check(!TrackingSession.shouldResetForBoot(savedBootID: "BOOT-1", currentBootID: "BOOT-1"), "same boot ID keeps session across sleep")
        check(TrackingSession.shouldResetForBoot(savedBootID: "BOOT-1", currentBootID: "BOOT-2"), "different boot ID resets session after restart/shutdown")
        check(!TrackingSession.shouldResetForBoot(savedBootID: nil, currentBootID: "BOOT-1"), "legacy nil boot ID migrates without wiping session")
        check(SystemBootID.current() != nil, "kern.bootsessionuuid readable on this Mac")
    }

    private static func runLiveProbe() {
        let monitor = BatteryMonitor()
        let provider = PowerlogProvider()
        let metadata = AppMetadataCache()
        guard let currentBattery = monitor.currentSnapshot() else {
            print("Live probe: AppleSmartBattery unavailable.")
            return
        }

        let history = provider.fetchBatteryHistory(limit: 500)
        guard let baseline = UsageCalculator.findCurrentSessionBaseline(from: history) else {
            print("Live probe: No Powerlog battery history available.")
            return
        }

        let nowTs = currentBattery.timestamp.timeIntervalSince1970
        var session = TrackingSession(
            startTimestamp: baseline.timestamp,
            startRawMah: baseline.rawMah,
            startRawMaxMah: baseline.rawMaxMah,
            startVoltageMv: baseline.voltageMv,
            startDisplayPercent: baseline.displayPercent,
            awakeSeconds: UsageCalculator.estimateAwakeSeconds(
                historyNewestFirst: history,
                sinceTimestamp: baseline.timestamp,
                untilTimestamp: nowTs
            ),
            cumulativeDischargedMah: UsageCalculator.estimateCumulativeDischargedMah(
                historyNewestFirst: history,
                sinceTimestamp: baseline.timestamp
            ),
            lastRawMah: currentBattery.rawCurrentMah
        )
        let samples = provider.fetchSamples(afterRowID: 0, sinceTimestamp: baseline.timestamp)
        samples.forEach { session.addSample($0) }
        let hwSamples = provider.fetchHardwareSamples(afterRowID: 0, sinceTimestamp: baseline.timestamp)
        hwSamples.forEach { session.addHardwareSample($0) }

        let summary = UsageCalculator.computeSummary(
            session: session,
            currentBattery: currentBattery,
            classifier: metadata,
            settings: AppSettings(),
            dataSourceName: provider.name
        )

        print("Live probe (\(currentBattery.stateLabel.rawValue) \(currentBattery.displayPercent)%):")
        print("  Since \(UsageFormatting.sessionStartTime(summary.sessionStart)) · \(UsageFormatting.duration(summary.elapsedSessionSeconds)) awake · \(UsageFormatting.dropPercent(summary.batteryDropPercent))")
        print("  Samples loaded: \(samples.count) coalition, \(hwSamples.count) hardware")
        for app in summary.topApps {
            print("  - \(app.displayName): \(UsageFormatting.percent(app.percentOfBattery))  \(UsageFormatting.rate(app.percentPerHour))  (\(UsageFormatting.duration(app.activeSeconds)))")
        }
        if let sys = summary.macOSSystem {
            print("  - \(sys.displayName): \(UsageFormatting.percent(sys.percentOfBattery))  \(UsageFormatting.rate(sys.percentPerHour))")
        }
        if let hw = summary.screenAndHardware {
            print("  - \(hw.displayName): \(UsageFormatting.percent(hw.percentOfBattery))  \(UsageFormatting.rate(hw.percentPerHour))")
            for sub in summary.hardwareBreakdown {
                let tag = sub.isMeasured ? "measured" : "remainder"
                print("      · \(sub.displayName): \(UsageFormatting.percent(sub.percentOfBattery))  \(UsageFormatting.rate(sub.percentPerHour))  [\(tag)]")
            }
        }
    }
}
