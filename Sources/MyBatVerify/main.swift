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
        // 1. Auto-reset trigger: > 5% gain OR >= 80% peak
        check(!UsageCalculator.shouldResetOnUnplug(plugStartPercent: 40, plugPeakPercent: 44.5), "4.5% gain below 80% should NOT reset")
        check(!UsageCalculator.shouldResetOnUnplug(plugStartPercent: 40, plugPeakPercent: 45.0), "exactly 5% gain below 80% should NOT reset")
        check(UsageCalculator.shouldResetOnUnplug(plugStartPercent: 40, plugPeakPercent: 45.1), ">5% gain should reset")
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

        // 6. Baseline lookup skips small <=5% plug-in below 80%
        let history: [BatteryHistoryPoint] = [
            BatteryHistoryPoint(timestamp: 500, displayPercent: 48, rawCurrentMah: 1920, rawMaxMah: 4000, voltageMv: 11800, externalConnected: false, isCharging: false),
            BatteryHistoryPoint(timestamp: 400, displayPercent: 50, rawCurrentMah: 2000, rawMaxMah: 4000, voltageMv: 11800, externalConnected: false, isCharging: false), // unplug after only +3%
            BatteryHistoryPoint(timestamp: 300, displayPercent: 47, rawCurrentMah: 1880, rawMaxMah: 4000, voltageMv: 11800, externalConnected: true, isCharging: true),
            BatteryHistoryPoint(timestamp: 200, displayPercent: 75, rawCurrentMah: 3000, rawMaxMah: 4000, voltageMv: 12000, externalConnected: false, isCharging: false), // real reset start
            BatteryHistoryPoint(timestamp: 100, displayPercent: 80, rawCurrentMah: 3200, rawMaxMah: 4000, voltageMv: 12100, externalConnected: true, isCharging: false)
        ]
        let baseline = UsageCalculator.findCurrentSessionBaseline(from: history)
        check(baseline?.timestamp == 200, "baseline should skip small +3% plug-in below 80%")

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
        check(decodedLegacy != nil && decodedLegacy?.cumulativeDischargedMah == 0 && decodedLegacy?.lastRawMah == nil && decodedLegacy?.lastSeenEnergyModelRowID == 0 && decodedLegacy?.hasSeededPowerOut == false && decodedLegacy?.hardwareEnergy.usbExternalJoules == 0 && decodedLegacy?.hasHardwareDischargeCounter == false && decodedLegacy?.cumulativeDischargedJoules == 0, "legacy session.json decodes cleanly")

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

        // 11. PowerOut USB-C external draw: pro-rating, deltas, duplicate ID guard, reset, anchor, and breakdown label
        var usbSession = TrackingSession(
            startTimestamp: 1000,
            startRawMah: 4000,
            startRawMaxMah: 4000,
            startVoltageMv: 10000, // fullPack = 144,000 J (1% = 1,440 J)
            startDisplayPercent: 100,
            awakeSeconds: 3600
        )
        // First row spans 970..1030 (60s), session started at 1000 -> 50% overlap!
        // Main = 2,700,000 mJ -> 50% = 1,350 J; VConn = 180,000 mJ -> 50% = 90 J; total = 1,440 J (1.0%)
        usbSession.addPowerOutSample(PowerOutSample(
            portIndex: 2, id: 1, timestamp: 1030,
            accumulatedPowerMj: 2_700_000, accumulatorCount: 60,
            vconnAccumulatedPowerMj: 180_000, vconnAccumulatorCount: 60
        ))
        checkApprox(usbSession.hardwareEnergy.usbExternalJoules, 1440.0, tolerance: 0.01, "PowerOut first row pro-rated to 1440 J")

        // Duplicate row ID must be ignored
        usbSession.addPowerOutSample(PowerOutSample(
            portIndex: 2, id: 1, timestamp: 1030,
            accumulatedPowerMj: 2_700_000, accumulatorCount: 60,
            vconnAccumulatedPowerMj: 180_000, vconnAccumulatorCount: 60
        ))
        checkApprox(usbSession.hardwareEnergy.usbExternalJoules, 1440.0, tolerance: 0.01, "PowerOut duplicate ID ignored")

        // Normal monotonic increment: +1,350,000 mJ main + +90,000 mJ vconn = +1,440 J (total = 2,880 J = 2.0%)
        usbSession.addPowerOutSample(PowerOutSample(
            portIndex: 2, id: 2, timestamp: 1090,
            accumulatedPowerMj: 4_050_000, accumulatorCount: 120,
            vconnAccumulatedPowerMj: 270_000, vconnAccumulatorCount: 120
        ))
        checkApprox(usbSession.hardwareEnergy.usbExternalJoules, 2880.0, tolerance: 0.01, "PowerOut monotonic delta adds 1440 J")

        // Accumulator reset (unplug/replug after 1090): +680,000 mJ main + +40,000 mJ vconn = +720 J (total = 3,600 J = 2.5%)
        usbSession.addPowerOutSample(PowerOutSample(
            portIndex: 2, id: 3, timestamp: 1150,
            accumulatedPowerMj: 680_000, accumulatorCount: 40,
            vconnAccumulatedPowerMj: 40_000, vconnAccumulatorCount: 40
        ))
        checkApprox(usbSession.hardwareEnergy.usbExternalJoules, 3600.0, tolerance: 0.01, "PowerOut accumulator reset counts fresh energy")

        // Re-anchoring must not add energy
        usbSession.anchorPowerOutSnapshots([PowerOutSample(
            portIndex: 2, id: 10, timestamp: 1500,
            accumulatedPowerMj: 10_000_000, accumulatorCount: 500,
            vconnAccumulatedPowerMj: 500_000, vconnAccumulatorCount: 500
        )])
        checkApprox(usbSession.hardwareEnergy.usbExternalJoules, 3600.0, tolerance: 0.01, "PowerOut anchor does not add AC-period energy")

        // Verify summary includes External USB Devices (2.5%) and renames remainder to Backlight & Other (2.5%)
        usbSession.recordBatteryLevel(rawCurrentMah: 3800, isExternalConnected: false, wasExternalConnected: false) // 5.0% drop
        let usbSummary = UsageCalculator.computeSummary(
            session: usbSession,
            currentBattery: hwBat,
            classifier: classifier,
            settings: settings,
            dataSourceName: "Stub"
        )
        let usbItem = usbSummary.hardwareBreakdown.first { $0.id == "__hw_usb_external__" }
        let otherItem = usbSummary.hardwareBreakdown.first { $0.id == "__hw_other__" }
        check(usbItem != nil && usbItem?.isMeasured == true && usbItem?.displayName == "External USB Devices", "External USB Devices measured sub-row present")
        checkApprox(usbItem?.percentOfBattery ?? 0, 2.5, tolerance: 0.01, "External USB Devices = 2.5%")
        check(otherItem?.displayName == "Backlight & Other", "remainder renamed to Backlight & Other when USB is measured")
        checkApprox(otherItem?.percentOfBattery ?? 0, 2.5, tolerance: 0.01, "Backlight & Other = 2.5%")
        let usbBreakdownSum = usbSummary.hardwareBreakdown.reduce(0) { $0 + $1.percentOfBattery }
        checkApprox(usbBreakdownSum, usbSummary.screenAndHardware?.percentOfBattery ?? 0, tolerance: 0.001, "USB hardware breakdown sums exactly to Screen and Hardware")

        // 12. Option B: actualPercent, two's-complement odometer decoding, top-up stability, and migration
        let decodedNeg = BatteryMonitor.decodeDischargeMagnitudeMj(NSNumber(value: UInt64(18446744073633922579)))
        checkApprox(decodedNeg ?? 0, 75_629_037.0, tolerance: 0.1, "two's-complement negative AccumulatedBatteryDischarge decoded")
        let decodedPos = BatteryMonitor.decodeDischargeMagnitudeMj(NSNumber(value: Int64(12_345_678)))
        checkApprox(decodedPos ?? 0, 12_345_678.0, tolerance: 0.1, "positive AccumulatedBatteryDischarge decoded")
        check(BatteryMonitor.decodeDischargeMagnitudeMj(nil) == nil, "nil telemetry returns nil")

        let cappedTop = BatterySnapshot(displayPercent: 80, rawCurrentMah: 3852, rawMaxMah: 4616, voltageMv: 12694, externalConnected: false, isCharging: false)
        let midDrop = BatterySnapshot(displayPercent: 69, rawCurrentMah: 3021, rawMaxMah: 4581, voltageMv: 11888, externalConnected: false, isCharging: false)
        let noRaw = BatterySnapshot(displayPercent: 55, rawCurrentMah: 0, rawMaxMah: 0, voltageMv: 0, externalConnected: false, isCharging: false)
        check(cappedTop.actualPercent == 83, "actualPercent reports real 83% when macOS caps display at 80%")
        check(midDrop.actualPercent == 66, "actualPercent rounds 65.95% to 66%")
        check(noRaw.actualPercent == 55, "actualPercent falls back to displayPercent when rawMaxMah == 0")

        // Hardware odometer tracking: unaffected by rawMaxMah sag or small AC top-ups
        var odoSession = TrackingSession(
            startTimestamp: 1000,
            startRawMah: 4000,
            startRawMaxMah: 4000,
            startVoltageMv: 10000, // fullPack = 144,000 J (1% = 1,440 J)
            startDisplayPercent: 100,
            awakeSeconds: 3600,
            cumulativeDischargedJoules: 0,
            lastDischargeAccumulatorMj: 10_000_000,
            lastDischargeAccumulatorCount: 100,
            hasHardwareDischargeCounter: true
        )
        // Discharge +2,880,000 mJ (+2,880 J = 2.0%) while rawMaxMah sags slightly (4000 -> 3950)
        let odoTick1 = BatterySnapshot(
            timestamp: Date(timeIntervalSince1970: 1600),
            displayPercent: 98, rawCurrentMah: 3870, rawMaxMah: 3950, voltageMv: 10000,
            externalConnected: false, isCharging: false,
            accumulatedDischargeMj: 12_880_000, dischargeAccumulatorCount: 700
        )
        odoSession.recordBatteryState(snapshot: odoTick1, isExternalConnected: false, wasExternalConnected: false)
        // Brief AC top-up: odometer jumps slightly on plug-in; must NOT be counted
        let odoPlug = BatterySnapshot(
            timestamp: Date(timeIntervalSince1970: 1700),
            displayPercent: 99, rawCurrentMah: 3920, rawMaxMah: 4000, voltageMv: 10000,
            externalConnected: true, isCharging: true,
            accumulatedDischargeMj: 13_000_000, dischargeAccumulatorCount: 720
        )
        odoSession.recordBatteryState(snapshot: odoPlug, isExternalConnected: true, wasExternalConnected: false)
        // Unplug: re-anchor only
        let odoUnplug = BatterySnapshot(
            timestamp: Date(timeIntervalSince1970: 1800),
            displayPercent: 99, rawCurrentMah: 3920, rawMaxMah: 4000, voltageMv: 10000,
            externalConnected: false, isCharging: false,
            accumulatedDischargeMj: 13_000_000, dischargeAccumulatorCount: 720
        )
        odoSession.recordBatteryState(snapshot: odoUnplug, isExternalConnected: false, wasExternalConnected: true)
        // Resume discharge: +1,440,000 mJ (+1,440 J = 1.0%; total = 4,320 J = 3.0%)
        let odoTick2 = BatterySnapshot(
            timestamp: Date(timeIntervalSince1970: 2100),
            displayPercent: 98, rawCurrentMah: 3880, rawMaxMah: 4000, voltageMv: 10000,
            externalConnected: false, isCharging: false,
            accumulatedDischargeMj: 14_440_000, dischargeAccumulatorCount: 1020
        )
        odoSession.recordBatteryState(snapshot: odoTick2, isExternalConnected: false, wasExternalConnected: false)
        // Backwards counter reset must re-anchor without jumping
        let odoReset = BatterySnapshot(
            timestamp: Date(timeIntervalSince1970: 2200),
            displayPercent: 98, rawCurrentMah: 3880, rawMaxMah: 4000, voltageMv: 10000,
            externalConnected: false, isCharging: false,
            accumulatedDischargeMj: 500_000, dischargeAccumulatorCount: 10
        )
        odoSession.recordBatteryState(snapshot: odoReset, isExternalConnected: false, wasExternalConnected: false)
        checkApprox(odoSession.cumulativeDischargedJoules, 4320.0, tolerance: 0.01, "hardware odometer counts 4320 J across top-up and ignores reset jump")

        let odoSummary = UsageCalculator.computeSummary(
            session: odoSession,
            currentBattery: odoReset,
            classifier: classifier,
            settings: settings,
            dataSourceName: "Stub"
        )
        checkApprox(odoSummary.batteryDropPercent, 3.0, tolerance: 0.01, "Option B summary uses hardware odometer (3.0%)")

        // Migrating a legacy mAh-only session preserves prior progress as joules
        var migrating = TrackingSession(
            startTimestamp: 1000, startRawMah: 4000, startRawMaxMah: 4000, startVoltageMv: 10000, startDisplayPercent: 100,
            cumulativeDischargedMah: 200, lastRawMah: 3800 // 200 * 10 * 3.6 = 7,200 J (5.0%)
        )
        migrating.recordBatteryState(snapshot: odoTick1, isExternalConnected: false, wasExternalConnected: false)
        check(migrating.hasHardwareDischargeCounter, "migration enables hardware discharge counter")
        checkApprox(migrating.cumulativeDischargedJoules, 7200.0, tolerance: 0.01, "migration preserves 200 mAh as 7200 J")

        // 13. Charging voltage spike must NOT shrink batteryDropPercent or Screen and Hardware
        let chargingSpike = BatterySnapshot(
            timestamp: Date(timeIntervalSince1970: 2300),
            displayPercent: 99, rawCurrentMah: 3960, rawMaxMah: 4100, voltageMv: 12_250,
            externalConnected: true, isCharging: true,
            accumulatedDischargeMj: 14_500_000, dischargeAccumulatorCount: 1040
        )
        let spikeSummary = UsageCalculator.computeSummary(
            session: odoSession,
            currentBattery: chargingSpike,
            classifier: classifier,
            settings: settings,
            dataSourceName: "Stub"
        )
        checkApprox(spikeSummary.batteryDropPercent, 3.0, tolerance: 0.001, "charging voltage spike does not shrink batteryDropPercent")
        checkApprox(spikeSummary.screenAndHardware?.percentOfBattery ?? 0, 3.0, tolerance: 0.001, "charging voltage spike does not shrink Screen and Hardware")

        // 14. macOS System breakdown: top 5 daemons + Other System remainder summing exactly to macOS System
        var sysSession = TrackingSession(
            startTimestamp: 1000,
            startRawMah: 4000,
            startRawMaxMah: 4000,
            startVoltageMv: 10000, // fullPack = 144,000 J (1% = 1,440 J)
            startDisplayPercent: 100,
            awakeSeconds: 3600
        )
        let sysSamples: [CoalitionSample] = [
            CoalitionSample(id: 1, startTimestamp: 1000, endTimestamp: 4600, bundleId: "", launchdName: "com.apple.campo", cpuEnergyNj: 2_880e9, gpuEnergyNj: 0, aneEnergyNj: 0, timeNonemptySeconds: 3600), // 2.0%
            CoalitionSample(id: 2, startTimestamp: 1000, endTimestamp: 4600, bundleId: "", launchdName: "com.apple.WindowServer", cpuEnergyNj: 1_440e9, gpuEnergyNj: 0, aneEnergyNj: 0, timeNonemptySeconds: 3600), // 1.0%
            CoalitionSample(id: 3, startTimestamp: 1000, endTimestamp: 4600, bundleId: "", launchdName: "com.apple.corespotlightd", cpuEnergyNj: 720e9, gpuEnergyNj: 0, aneEnergyNj: 0, timeNonemptySeconds: 3600), // 0.5%
            CoalitionSample(id: 4, startTimestamp: 1000, endTimestamp: 4600, bundleId: "", launchdName: "com.apple.systemsettingsagent", cpuEnergyNj: 432e9, gpuEnergyNj: 0, aneEnergyNj: 0, timeNonemptySeconds: 3600), // 0.3%
            CoalitionSample(id: 5, startTimestamp: 1000, endTimestamp: 4600, bundleId: "", launchdName: "com.apple.kernel_task", cpuEnergyNj: 288e9, gpuEnergyNj: 0, aneEnergyNj: 0, timeNonemptySeconds: 3600), // 0.2%
            CoalitionSample(id: 6, startTimestamp: 1000, endTimestamp: 4600, bundleId: "", launchdName: "com.apple.notifyd", cpuEnergyNj: 144e9, gpuEnergyNj: 0, aneEnergyNj: 0, timeNonemptySeconds: 3600), // 0.1%
            CoalitionSample(id: 7, startTimestamp: 1000, endTimestamp: 4600, bundleId: "", launchdName: "com.apple.logd", cpuEnergyNj: 144e9, gpuEnergyNj: 0, aneEnergyNj: 0, timeNonemptySeconds: 3600) // 0.1%
        ]
        sysSamples.forEach { sysSession.addSample($0) }
        sysSession.recordBatteryLevel(rawCurrentMah: 3600, isExternalConnected: false, wasExternalConnected: false) // 10% drop
        let sysSummary = UsageCalculator.computeSummary(
            session: sysSession,
            currentBattery: endBat,
            classifier: classifier,
            settings: settings,
            dataSourceName: "Stub"
        )
        check(sysSummary.systemBreakdown.count == 6, "system breakdown has top 5 daemons + Other System")
        check(sysSummary.systemBreakdown.first?.displayName == "campo", "leading com.apple. prefix stripped cleanly")
        check(sysSummary.systemBreakdown.last?.displayName == "Other System" && sysSummary.systemBreakdown.last?.isRemainder == true, "Other System remainder row present")
        checkApprox(sysSummary.systemBreakdown.last?.percentOfBattery ?? 0, 0.2, tolerance: 0.001, "Other System = 0.2%")
        let sysBreakdownSum = sysSummary.systemBreakdown.reduce(0) { $0 + $1.percentOfBattery }
        checkApprox(sysBreakdownSum, sysSummary.macOSSystem?.percentOfBattery ?? 0, tolerance: 0.001, "system breakdown sums exactly to macOS System")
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
        let powerOutSamples = provider.fetchPowerOutSamples(afterRowIDByPort: [:], sinceTimestamp: baseline.timestamp)
        powerOutSamples.forEach { session.addPowerOutSample($0) }
        session.hasSeededPowerOut = true

        let summary = UsageCalculator.computeSummary(
            session: session,
            currentBattery: currentBattery,
            classifier: metadata,
            settings: AppSettings(),
            dataSourceName: provider.name
        )

        print("Live probe (\(currentBattery.stateLabel.rawValue) \(currentBattery.actualPercent)% [macOS \(currentBattery.displayPercent)%]):")
        print("  Since \(UsageFormatting.sessionStartTime(summary.sessionStart)) · \(UsageFormatting.duration(summary.elapsedSessionSeconds)) awake · \(UsageFormatting.dropPercent(summary.batteryDropPercent))")
        print("  Samples loaded: \(samples.count) coalition, \(hwSamples.count) hardware, \(powerOutSamples.count) powerOut")
        for app in summary.topApps {
            print("  - \(app.displayName): \(UsageFormatting.percent(app.percentOfBattery))  \(UsageFormatting.rate(app.percentPerHour))  (\(UsageFormatting.duration(app.activeSeconds)))")
        }
        if let sys = summary.macOSSystem {
            print("  - \(sys.displayName): \(UsageFormatting.percent(sys.percentOfBattery))  \(UsageFormatting.rate(sys.percentPerHour))")
            for sub in summary.systemBreakdown {
                let tag = sub.isRemainder ? "remainder" : "daemon"
                print("      · \(sub.displayName): \(UsageFormatting.percent(sub.percentOfBattery))  \(UsageFormatting.rate(sub.percentPerHour))  [\(tag)]")
            }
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
