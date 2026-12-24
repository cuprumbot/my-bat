import Foundation

public enum UsageCalculator {
    public static let macOSSystemId = "__macos_system__"
    public static let macOSSystemName = "macOS System"
    public static let screenAndHardwareId = "__screen_and_hardware__"
    public static let screenAndHardwareName = "Screen and Hardware"

    public static let defaultChargeGainResetThreshold = 5.0
    public static let defaultChargeLimitResetThreshold = 80.0
    public static let popoverMaxRealApps = 5
    public static let maxSystemBreakdownDaemons = 5

    /// Returns true if unplugging after this plug session should start a fresh tracking session.
    public static func shouldResetOnUnplug(
        plugStartPercent: Double,
        plugPeakPercent: Double,
        chargeGainThreshold: Double = defaultChargeGainResetThreshold,
        chargeLimitThreshold: Double = defaultChargeLimitResetThreshold
    ) -> Bool {
        let gained = plugPeakPercent - plugStartPercent
        return gained > chargeGainThreshold || plugPeakPercent >= chargeLimitThreshold
    }

    /// Finds the most recent battery history point that starts the current session
    /// (walking backward from newest, stopping at the latest unplug after a qualifying charge).
    /// Expects `historyNewestFirst` sorted descending by timestamp.
    public static func findCurrentSessionBaseline(
        from historyNewestFirst: [BatteryHistoryPoint],
        chargeGainThreshold: Double = defaultChargeGainResetThreshold,
        chargeLimitThreshold: Double = defaultChargeLimitResetThreshold
    ) -> SessionBaseline? {
        guard let newest = historyNewestFirst.first else { return nil }

        // Walk chronologically (oldest -> newest) so plug-in/peak/unplug state matches runtime behavior.
        let chronological = historyNewestFirst.reversed()
        var sessionStart: BatteryHistoryPoint = newest
        var inPlug = false
        var plugStartPct = 0.0
        var plugPeakPct = 0.0
        var hasFoundAnyStart = false

        for point in chronological {
            let pct = rawOrDisplayPercent(point)
            if !hasFoundAnyStart {
                sessionStart = point
                hasFoundAnyStart = true
                if point.externalConnected {
                    inPlug = true
                    plugStartPct = pct
                    plugPeakPct = pct
                }
                continue
            }

            if point.externalConnected {
                if !inPlug {
                    inPlug = true
                    plugStartPct = pct
                    plugPeakPct = pct
                } else {
                    plugPeakPct = max(plugPeakPct, pct)
                }
            } else if inPlug {
                inPlug = false
                if shouldResetOnUnplug(
                    plugStartPercent: plugStartPct,
                    plugPeakPercent: plugPeakPct,
                    chargeGainThreshold: chargeGainThreshold,
                    chargeLimitThreshold: chargeLimitThreshold
                ) {
                    sessionStart = point
                }
            }
        }

        return SessionBaseline(
            timestamp: sessionStart.timestamp,
            rawMah: sessionStart.rawCurrentMah,
            rawMaxMah: sessionStart.rawMaxMah,
            voltageMv: sessionStart.voltageMv,
            displayPercent: sessionStart.displayPercent
        )
    }

    /// Computes total awake seconds across battery history points since `startTimestamp`,
    /// ignoring sleep gaps larger than `maxSampleGapSeconds`.
    public static func estimateAwakeSeconds(
        historyNewestFirst: [BatteryHistoryPoint],
        sinceTimestamp: TimeInterval,
        untilTimestamp: TimeInterval,
        maxSampleGapSeconds: TimeInterval = 900
    ) -> Double {
        let relevant = historyNewestFirst
            .filter { $0.timestamp >= sinceTimestamp && $0.timestamp <= untilTimestamp }
            .sorted { $0.timestamp < $1.timestamp }

        guard relevant.count >= 2 else {
            let raw = max(0, untilTimestamp - sinceTimestamp)
            return min(raw, maxSampleGapSeconds)
        }

        var awake = 0.0
        for i in 1..<relevant.count {
            let dt = relevant[i].timestamp - relevant[i - 1].timestamp
            if dt > 0 && dt <= maxSampleGapSeconds {
                awake += dt
            }
        }

        let tail = untilTimestamp - (relevant.last?.timestamp ?? untilTimestamp)
        if tail > 0 && tail <= maxSampleGapSeconds {
            awake += tail
        }
        return awake
    }

    /// Estimates cumulative discharged mAh across battery history points since `startTimestamp`,
    /// ignoring upward bumps from small top-ups (<5% below 80%) and gauge noise.
    public static func estimateCumulativeDischargedMah(
        historyNewestFirst: [BatteryHistoryPoint],
        sinceTimestamp: TimeInterval
    ) -> Double {
        let chronological = historyNewestFirst
            .filter { $0.timestamp >= sinceTimestamp }
            .sorted { $0.timestamp < $1.timestamp }
        guard let first = chronological.first else { return 0 }

        var discharged = 0.0
        var anchorMah = first.rawCurrentMah
        var wasExternal = first.externalConnected

        for point in chronological.dropFirst() {
            if point.externalConnected {
                anchorMah = point.rawCurrentMah
                wasExternal = true
            } else if wasExternal {
                anchorMah = point.rawCurrentMah
                wasExternal = false
            } else if point.rawCurrentMah < anchorMah {
                discharged += Double(anchorMah - point.rawCurrentMah)
                anchorMah = point.rawCurrentMah
            }
        }
        return discharged
    }

    public static func computeSummary(
        session: TrackingSession,
        currentBattery: BatterySnapshot,
        classifier: AppClassifying,
        settings: AppSettings,
        dataSourceName: String
    ) -> UsageSummary {
        let packJoules = session.fullPackJoules > 0 ? session.fullPackJoules : currentBattery.fullPackJoules
        let maxMah = Double(max(session.startRawMaxMah, currentBattery.rawMaxMah))
        let rawDropPercent: Double
        if session.hasHardwareDischargeCounter, packJoules > 0 {
            rawDropPercent = max(0, session.cumulativeDischargedJoules / packJoules * 100.0)
        } else if maxMah > 0 {
            if session.lastRawMah != nil {
                rawDropPercent = max(0, session.cumulativeDischargedMah / maxMah * 100.0)
            } else {
                rawDropPercent = max(0, Double(session.startRawMah - currentBattery.rawCurrentMah) / maxMah * 100.0)
            }
        } else {
            rawDropPercent = max(0, Double(session.startDisplayPercent - currentBattery.displayPercent))
        }

        let minRateSeconds = max(0, settings.minRateMinutes * 60.0)
        let sessionAwakeSeconds = max(0, session.awakeSeconds)
        let sessionAwakeHours = sessionAwakeSeconds / 3600.0

        var appEntries: [AppUsage] = []
        var systemEnergyJoules = 0.0
        var systemCoalitions: [(id: String, name: String, joules: Double)] = []

        for (key, item) in session.accumulatedByKey {
            guard item.energyJoules > 0 else { continue }
            if classifier.isUserFacingApp(bundleId: item.bundleId, launchdName: item.launchdName) {
                let pct = packJoules > 0 ? (item.energyJoules / packJoules * 100.0) : 0
                let effectiveActive = sessionAwakeSeconds > 0
                    ? min(item.activeSeconds, sessionAwakeSeconds)
                    : item.activeSeconds
                let rate: Double? = (effectiveActive >= minRateSeconds && effectiveActive > 0)
                    ? (pct / (effectiveActive / 3600.0))
                    : nil

                appEntries.append(AppUsage(
                    id: key,
                    displayName: classifier.displayName(bundleId: item.bundleId, launchdName: item.launchdName),
                    bundleId: item.bundleId.isEmpty ? nil : item.bundleId,
                    kind: .app,
                    energyJoules: item.energyJoules,
                    percentOfBattery: pct,
                    activeSeconds: effectiveActive,
                    percentPerHour: rate
                ))
            } else {
                systemEnergyJoules += item.energyJoules
                let label = cleanSystemDaemonName(bundleId: item.bundleId, launchdName: item.launchdName, fallback: key)
                systemCoalitions.append((id: key, name: label, joules: item.energyJoules))
            }
        }

        appEntries.sort {
            if $0.percentOfBattery != $1.percentOfBattery {
                return $0.percentOfBattery > $1.percentOfBattery
            }
            return $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }

        let topApps = Array(appEntries.prefix(popoverMaxRealApps))
        let totalAppsPct = appEntries.reduce(0) { $0 + $1.percentOfBattery }

        let systemPct = packJoules > 0 ? (systemEnergyJoules / packJoules * 100.0) : 0
        let systemRate: Double? = (sessionAwakeSeconds >= minRateSeconds && sessionAwakeHours > 0)
            ? (systemPct / sessionAwakeHours)
            : nil
        let macOSSystem: AppUsage? = systemEnergyJoules > 0 ? AppUsage(
            id: macOSSystemId,
            displayName: macOSSystemName,
            bundleId: nil,
            kind: .macOSSystem,
            energyJoules: systemEnergyJoules,
            percentOfBattery: systemPct,
            activeSeconds: sessionAwakeSeconds,
            percentPerHour: systemRate
        ) : nil

        let residualPct = max(0, rawDropPercent - totalAppsPct - systemPct)
        let residualJoules = packJoules > 0 ? (residualPct / 100.0 * packJoules) : 0
        let residualRate: Double? = (sessionAwakeSeconds >= minRateSeconds && sessionAwakeHours > 0)
            ? (residualPct / sessionAwakeHours)
            : nil
        let screenAndHardware: AppUsage? = residualPct > 0.0001 ? AppUsage(
            id: screenAndHardwareId,
            displayName: screenAndHardwareName,
            bundleId: nil,
            kind: .screenAndHardware,
            energyJoules: residualJoules,
            percentOfBattery: residualPct,
            activeSeconds: sessionAwakeSeconds,
            percentPerHour: residualRate
        ) : nil

        let systemBreakdown = buildSystemBreakdown(
            coalitions: systemCoalitions,
            systemPct: systemPct,
            packJoules: packJoules,
            awakeSeconds: sessionAwakeSeconds,
            minRateSeconds: minRateSeconds
        )

        let hardwareBreakdown = buildHardwareBreakdown(
            hardware: session.hardwareEnergy,
            residualPct: residualPct,
            packJoules: packJoules,
            awakeSeconds: sessionAwakeSeconds,
            minRateSeconds: minRateSeconds
        )

        return UsageSummary(
            sessionStart: Date(timeIntervalSince1970: session.startTimestamp),
            elapsedSessionSeconds: sessionAwakeSeconds,
            batteryDropPercent: rawDropPercent,
            currentBattery: currentBattery,
            topApps: topApps,
            allApps: appEntries,
            macOSSystem: macOSSystem,
            systemBreakdown: systemBreakdown,
            screenAndHardware: screenAndHardware,
            hardwareBreakdown: hardwareBreakdown,
            dataSourceName: dataSourceName
        )
    }

    private static func cleanSystemDaemonName(bundleId: String, launchdName: String, fallback: String) -> String {
        let raw = !bundleId.isEmpty ? bundleId : (!launchdName.isEmpty ? launchdName : fallback)
        if raw.hasPrefix("com.apple.") {
            let trimmed = String(raw.dropFirst("com.apple.".count))
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return raw
    }

    private static func buildSystemBreakdown(
        coalitions: [(id: String, name: String, joules: Double)],
        systemPct: Double,
        packJoules: Double,
        awakeSeconds: Double,
        minRateSeconds: Double
    ) -> [SystemSubItem] {
        guard systemPct > 0.0001, packJoules > 0, !coalitions.isEmpty else { return [] }
        let awakeHours = awakeSeconds / 3600.0
        func makeRate(_ pct: Double) -> Double? {
            guard awakeSeconds >= minRateSeconds, awakeHours > 0 else { return nil }
            return pct / awakeHours
        }

        let sorted = coalitions
            .map { (id: $0.id, name: $0.name, pct: $0.joules / packJoules * 100.0) }
            .filter { $0.pct > 0.0001 }
            .sorted {
                if $0.pct != $1.pct {
                    return $0.pct > $1.pct
                }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }

        let top = Array(sorted.prefix(maxSystemBreakdownDaemons))
        var items: [SystemSubItem] = top.map {
            SystemSubItem(
                id: "__sys_\($0.id)",
                displayName: $0.name,
                percentOfBattery: $0.pct,
                percentPerHour: makeRate($0.pct),
                isRemainder: false
            )
        }

        let topSum = top.reduce(0) { $0 + $1.pct }
        let otherPct = max(0, systemPct - topSum)
        if otherPct > 0.0001 {
            items.append(SystemSubItem(
                id: "__sys_other__",
                displayName: "Other System",
                percentOfBattery: otherPct,
                percentPerHour: makeRate(otherPct),
                isRemainder: true
            ))
        }
        return items
    }

    private static func buildHardwareBreakdown(
        hardware: HardwareEnergyTotals,
        residualPct: Double,
        packJoules: Double,
        awakeSeconds: Double,
        minRateSeconds: Double
    ) -> [HardwareSubItem] {
        guard residualPct > 0.0001, packJoules > 0 else { return [] }
        let awakeHours = awakeSeconds / 3600.0
        func makeRate(_ pct: Double) -> Double? {
            guard awakeSeconds >= minRateSeconds, awakeHours > 0 else { return nil }
            return pct / awakeHours
        }

        let measuredDefs: [(id: String, name: String, symbol: String, joules: Double)] = [
            ("__hw_usb_external__", "External USB Devices", "cable.connector", hardware.usbExternalJoules),
            ("__hw_memory_fabric__", "Memory & Fabric", "memorychip", hardware.memoryFabricJoules),
            ("__hw_gpu_overhead__", "Unattributed GPU Overhead", "cube", hardware.gpuOverheadJoules),
            ("__hw_display_engines__", "Display Engines", "display.2", hardware.displayEnginesJoules),
            ("__hw_media_neural__", "Media & Neural Engines", "film", hardware.mediaNeuralJoules)
        ]

        var items: [HardwareSubItem] = []
        var measuredPctTotal = 0.0

        for def in measuredDefs where def.joules > 0 {
            let pct = def.joules / packJoules * 100.0
            if pct > 0.0001 {
                measuredPctTotal += pct
                items.append(HardwareSubItem(
                    id: def.id,
                    displayName: def.name,
                    symbolName: def.symbol,
                    percentOfBattery: pct,
                    percentPerHour: makeRate(pct),
                    isMeasured: true
                ))
            }
        }

        // Clamp measured items proportionally only if EnergyModel flushed before the battery gauge ticked.
        if measuredPctTotal > residualPct && measuredPctTotal > 0 {
            let scale = residualPct / measuredPctTotal
            items = items.map { item in
                let scaled = item.percentOfBattery * scale
                return HardwareSubItem(
                    id: item.id,
                    displayName: item.displayName,
                    symbolName: item.symbolName,
                    percentOfBattery: scaled,
                    percentPerHour: makeRate(scaled),
                    isMeasured: item.isMeasured
                )
            }
            measuredPctTotal = residualPct
        }

        let remainderPct = max(0, residualPct - measuredPctTotal)
        if remainderPct > 0.0001 {
            let remainderName = hardware.usbExternalJoules > 0 ? "Backlight & Other" : "Backlight, USB & Other"
            items.append(HardwareSubItem(
                id: "__hw_other__",
                displayName: remainderName,
                symbolName: "sun.max",
                percentOfBattery: remainderPct,
                percentPerHour: makeRate(remainderPct),
                isMeasured: false
            ))
        }

        return items
    }

    /// Splits real apps for the full view: visible apps meet the hide threshold OR are watchlisted with > 0 energy.
    public static func partitionForFullView(
        apps: [AppUsage],
        settings: AppSettings
    ) -> (visible: [AppUsage], hidden: [AppUsage]) {
        let watchlist = Set(settings.watchlistBundleIds)
        var visible: [AppUsage] = []
        var hidden: [AppUsage] = []

        for app in apps {
            let isWatchlisted = app.bundleId.map { watchlist.contains($0) } ?? false
            if app.percentOfBattery >= settings.hideThresholdPercent || (isWatchlisted && app.energyJoules > 0) {
                visible.append(app)
            } else {
                hidden.append(app)
            }
        }
        return (visible, hidden)
    }

    private static func rawOrDisplayPercent(_ point: BatteryHistoryPoint) -> Double {
        if point.rawMaxMah > 0 {
            return Double(point.rawCurrentMah) / Double(point.rawMaxMah) * 100.0
        }
        return Double(point.displayPercent)
    }
}
