import Foundation

public final class SessionCoordinator {
    private let batteryMonitor: BatteryMonitor
    private let powerProvider: PowerDataProvider
    private let sessionStore: SessionStore
    private let currentBootID: String?
    public let metadataCache: AppMetadataCache

    public private(set) var session: TrackingSession
    public private(set) var settings: AppSettings
    public private(set) var latestBattery: BatterySnapshot
    public private(set) var latestSummary: UsageSummary

    public init(
        batteryMonitor: BatteryMonitor = BatteryMonitor(),
        powerProvider: PowerDataProvider = PowerlogProvider(),
        sessionStore: SessionStore = SessionStore(),
        metadataCache: AppMetadataCache = AppMetadataCache(),
        currentBootID: String? = SystemBootID.current()
    ) {
        self.batteryMonitor = batteryMonitor
        self.powerProvider = powerProvider
        self.sessionStore = sessionStore
        self.metadataCache = metadataCache
        self.currentBootID = currentBootID

        let loadedSettings = sessionStore.loadSettings()
        self.settings = loadedSettings

        let snapshot = batteryMonitor.currentSnapshot() ?? BatterySnapshot(
            displayPercent: 0,
            rawCurrentMah: 0,
            rawMaxMah: 0,
            voltageMv: 0,
            externalConnected: false,
            isCharging: false
        )
        self.latestBattery = snapshot

        if var existing = sessionStore.loadSession() {
            if TrackingSession.shouldResetForBoot(savedBootID: existing.bootSessionID, currentBootID: currentBootID) {
                // Computer was restarted or shut down since last session — start fresh.
                self.session = Self.freshSession(
                    at: snapshot,
                    powerProvider: powerProvider,
                    bootSessionID: currentBootID
                )
                sessionStore.saveSession(self.session)
            } else {
                var migrated = false
                // Migrate legacy session.json that predates bootSessionID without clearing usage.
                if existing.bootSessionID == nil, let currentBootID {
                    existing.bootSessionID = currentBootID
                    migrated = true
                }
                // Migrate legacy session.json that predates cumulativeDischargedMah / lastRawMah.
                if existing.lastRawMah == nil {
                    if !snapshot.externalConnected && existing.startRawMah > snapshot.rawCurrentMah {
                        existing.cumulativeDischargedMah = Double(existing.startRawMah - snapshot.rawCurrentMah)
                    }
                    existing.lastRawMah = snapshot.rawCurrentMah
                    migrated = true
                }
                // Backfill real EnergyModel rails once if upgrading from a pre-Phase-5 session.json.
                if existing.lastSeenEnergyModelRowID == 0 {
                    let hwSamples = powerProvider.fetchHardwareSamples(
                        afterRowID: 0,
                        sinceTimestamp: existing.startTimestamp
                    )
                    for sample in hwSamples {
                        existing.addHardwareSample(sample)
                    }
                    migrated = true
                }
                // Backfill USB-C PowerOut energy once if upgrading from a session without PowerOut tracking.
                if !existing.hasSeededPowerOut {
                    let powerOutSamples = powerProvider.fetchPowerOutSamples(
                        afterRowIDByPort: [:],
                        sinceTimestamp: existing.startTimestamp
                    )
                    for sample in powerOutSamples {
                        existing.addPowerOutSample(sample)
                    }
                    existing.hasSeededPowerOut = true
                    migrated = true
                }
                // Migrate legacy session.json to the hardware discharge odometer without losing progress.
                if !existing.hasHardwareDischargeCounter, snapshot.accumulatedDischargeMj != nil {
                    existing.recordBatteryState(
                        snapshot: snapshot,
                        isExternalConnected: snapshot.externalConnected,
                        wasExternalConnected: existing.plugTracking != nil
                    )
                    migrated = true
                }
                if migrated {
                    sessionStore.saveSession(existing)
                }
                self.session = existing
            }
        } else {
            self.session = Self.bootstrapSession(
                currentBattery: snapshot,
                powerProvider: powerProvider,
                bootSessionID: currentBootID
            )
            sessionStore.saveSession(self.session)
        }

        self.latestSummary = UsageCalculator.computeSummary(
            session: self.session,
            currentBattery: snapshot,
            classifier: metadataCache,
            settings: loadedSettings,
            dataSourceName: powerProvider.name
        )
    }

    @discardableResult
    public func refresh(batteryOverride: BatterySnapshot? = nil, trackPowerlog: Bool = true) -> UsageSummary {
        let nowSnapshot = batteryOverride ?? batteryMonitor.currentSnapshot() ?? latestBattery
        let nowTs = nowSnapshot.timestamp.timeIntervalSince1970
        let wasExternal = session.plugTracking != nil
        latestBattery = nowSnapshot

        var didReset = false
        if nowSnapshot.externalConnected {
            if !wasExternal {
                session.plugTracking = PlugTrackingState(
                    plugStartPercent: nowSnapshot.rawPercent,
                    plugPeakPercent: nowSnapshot.rawPercent
                )
            } else if var tracking = session.plugTracking {
                tracking.plugPeakPercent = max(tracking.plugPeakPercent, nowSnapshot.rawPercent)
                session.plugTracking = tracking
            }
        } else if wasExternal, let tracking = session.plugTracking {
            session.plugTracking = nil
            if UsageCalculator.shouldResetOnUnplug(
                plugStartPercent: tracking.plugStartPercent,
                plugPeakPercent: tracking.plugPeakPercent
            ) {
                resetSession(at: nowSnapshot)
                didReset = true
            }
        }

        if wasExternal && !nowSnapshot.externalConnected && !didReset {
            // Re-anchor USB PowerOut cursors so AC-period external draw is not attributed to battery.
            session.anchorPowerOutSnapshots(powerProvider.latestPowerOutSnapshots())
        }

        session.recordBatteryState(
            snapshot: nowSnapshot,
            isExternalConnected: nowSnapshot.externalConnected,
            wasExternalConnected: wasExternal
        )
        if !nowSnapshot.externalConnected {
            // Only sample voltage while discharging so charging voltage spikes never inflate fullPackJoules.
            session.recordVoltageSample(nowSnapshot.voltageMv)
        }

        // Advance awake seconds (ignoring long sleep gaps > 15 min).
        let delta = nowTs - session.lastBatteryTimestamp
        if delta > 0 && delta <= 900 && !nowSnapshot.externalConnected {
            session.awakeSeconds += delta
        }
        session.lastBatteryTimestamp = max(session.lastBatteryTimestamp, nowTs)

        if trackPowerlog {
            ingestPowerlogSamples()
        }

        sessionStore.saveSession(session)

        let summary = UsageCalculator.computeSummary(
            session: session,
            currentBattery: nowSnapshot,
            classifier: metadataCache,
            settings: settings,
            dataSourceName: powerProvider.name
        )
        latestSummary = summary
        return summary
    }

    public func resetNow() {
        let snapshot = batteryMonitor.currentSnapshot() ?? latestBattery
        resetSession(at: snapshot)
        sessionStore.saveSession(session)
        latestSummary = UsageCalculator.computeSummary(
            session: session,
            currentBattery: snapshot,
            classifier: metadataCache,
            settings: settings,
            dataSourceName: powerProvider.name
        )
    }

    public func updateSettings(_ newSettings: AppSettings) {
        settings = newSettings
        sessionStore.saveSettings(newSettings)
        latestSummary = UsageCalculator.computeSummary(
            session: session,
            currentBattery: latestBattery,
            classifier: metadataCache,
            settings: newSettings,
            dataSourceName: powerProvider.name
        )
    }

    private func resetSession(at snapshot: BatterySnapshot) {
        session = Self.freshSession(
            at: snapshot,
            powerProvider: powerProvider,
            bootSessionID: currentBootID
        )
    }

    private static func freshSession(
        at snapshot: BatterySnapshot,
        powerProvider: PowerDataProvider,
        bootSessionID: String?
    ) -> TrackingSession {
        let nowTs = snapshot.timestamp.timeIntervalSince1970
        let currentMaxID = powerProvider.latestRowID()
        let currentMaxHwID = powerProvider.latestHardwareRowID()
        var seededPowerOut: [String: PowerOutPortState] = [:]
        for snap in powerProvider.latestPowerOutSnapshots() {
            seededPowerOut[String(snap.portIndex)] = PowerOutPortState(sample: snap)
        }
        return TrackingSession(
            startTimestamp: nowTs,
            startRawMah: snapshot.rawCurrentMah,
            startRawMaxMah: snapshot.rawMaxMah,
            startVoltageMv: snapshot.voltageMv,
            startDisplayPercent: snapshot.displayPercent,
            lastSeenPowerlogRowID: currentMaxID,
            lastSeenTimestamp: nowTs,
            awakeSeconds: 0,
            plugTracking: snapshot.externalConnected
                ? PlugTrackingState(plugStartPercent: snapshot.rawPercent, plugPeakPercent: snapshot.rawPercent)
                : nil,
            lastRawMah: snapshot.rawCurrentMah,
            cumulativeDischargedJoules: 0,
            lastDischargeAccumulatorMj: snapshot.accumulatedDischargeMj,
            lastDischargeAccumulatorCount: snapshot.dischargeAccumulatorCount,
            hasHardwareDischargeCounter: snapshot.accumulatedDischargeMj != nil && snapshot.dischargeAccumulatorCount != nil,
            lastSeenEnergyModelRowID: currentMaxHwID,
            hardwareEnergy: HardwareEnergyTotals(),
            powerOutStateByPort: seededPowerOut,
            hasSeededPowerOut: true,
            bootSessionID: bootSessionID
        )
    }

    private func ingestPowerlogSamples() {
        let currentMaxID = powerProvider.latestRowID()
        // Detect Powerlog database rotation (MAX(ID) shrank below our stored cursor).
        if currentMaxID > 0 && currentMaxID < session.lastSeenPowerlogRowID {
            let samples = powerProvider.fetchSamples(
                afterRowID: 0,
                sinceTimestamp: session.lastSeenTimestamp
            )
            session.lastSeenPowerlogRowID = 0
            for sample in samples where sample.endTimestamp > session.startTimestamp {
                session.addSample(sample)
            }
        } else {
            let samples = powerProvider.fetchSamples(
                afterRowID: session.lastSeenPowerlogRowID,
                sinceTimestamp: session.startTimestamp
            )
            for sample in samples where sample.endTimestamp > session.startTimestamp {
                session.addSample(sample)
            }
        }

        let currentMaxHwID = powerProvider.latestHardwareRowID()
        if currentMaxHwID > 0 && currentMaxHwID < session.lastSeenEnergyModelRowID {
            session.lastSeenEnergyModelRowID = 0
            let hwSamples = powerProvider.fetchHardwareSamples(
                afterRowID: 0,
                sinceTimestamp: session.lastSeenTimestamp
            )
            for sample in hwSamples {
                session.addHardwareSample(sample)
            }
        } else {
            let hwSamples = powerProvider.fetchHardwareSamples(
                afterRowID: session.lastSeenEnergyModelRowID,
                sinceTimestamp: session.startTimestamp
            )
            for sample in hwSamples {
                session.addHardwareSample(sample)
            }
        }

        ingestPowerOutSamples()
    }

    private func ingestPowerOutSamples() {
        let latestSnapshots = powerProvider.latestPowerOutSnapshots()
        guard !latestSnapshots.isEmpty else { return }

        let hasNewOrChanged = latestSnapshots.contains { snap in
            guard let prev = session.powerOutStateByPort[String(snap.portIndex)] else {
                return true
            }
            return snap.id != prev.lastRowID
        }
        guard hasNewOrChanged else { return }

        var cursors: [String: Int64] = [:]
        var rotatedMinTimestamps: [String: TimeInterval] = [:]
        for snap in latestSnapshots {
            let key = String(snap.portIndex)
            if let prev = session.powerOutStateByPort[key] {
                if snap.id > 0 && snap.id < prev.lastRowID {
                    // PowerOut table rotated: reset cursor and filter strictly after last seen timestamp.
                    cursors[key] = 0
                    rotatedMinTimestamps[key] = prev.lastTimestamp
                } else {
                    cursors[key] = prev.lastRowID
                }
            } else {
                cursors[key] = 0
            }
        }

        let samples = powerProvider.fetchPowerOutSamples(
            afterRowIDByPort: cursors,
            sinceTimestamp: session.startTimestamp
        )
        for sample in samples {
            let key = String(sample.portIndex)
            if let minTs = rotatedMinTimestamps[key], sample.timestamp <= minTs {
                continue
            }
            session.addPowerOutSample(sample)
        }
        session.hasSeededPowerOut = true
    }

    private static func bootstrapSession(
        currentBattery: BatterySnapshot,
        powerProvider: PowerDataProvider,
        bootSessionID: String?
    ) -> TrackingSession {
        let nowTs = currentBattery.timestamp.timeIntervalSince1970
        let history = powerProvider.fetchBatteryHistory(limit: 500)
        if let baseline = UsageCalculator.findCurrentSessionBaseline(from: history) {
            let estimatedMah = UsageCalculator.estimateCumulativeDischargedMah(
                historyNewestFirst: history,
                sinceTimestamp: baseline.timestamp
            )
            let baselineVoltageV = baseline.voltageMv > 0 ? Double(baseline.voltageMv) / 1000.0 : Double(currentBattery.voltageMv) / 1000.0
            let hasHwCounter = currentBattery.accumulatedDischargeMj != nil && currentBattery.dischargeAccumulatorCount != nil
            var session = TrackingSession(
                startTimestamp: baseline.timestamp,
                startRawMah: baseline.rawMah,
                startRawMaxMah: baseline.rawMaxMah,
                startVoltageMv: baseline.voltageMv,
                startDisplayPercent: baseline.displayPercent,
                lastSeenPowerlogRowID: 0,
                lastSeenTimestamp: baseline.timestamp,
                awakeSeconds: UsageCalculator.estimateAwakeSeconds(
                    historyNewestFirst: history,
                    sinceTimestamp: baseline.timestamp,
                    untilTimestamp: nowTs
                ),
                plugTracking: currentBattery.externalConnected
                    ? PlugTrackingState(
                        plugStartPercent: currentBattery.rawPercent,
                        plugPeakPercent: currentBattery.rawPercent
                    )
                    : nil,
                cumulativeDischargedMah: estimatedMah,
                lastRawMah: currentBattery.rawCurrentMah,
                cumulativeDischargedJoules: hasHwCounter ? estimatedMah * baselineVoltageV * 3.6 : 0,
                lastDischargeAccumulatorMj: currentBattery.accumulatedDischargeMj,
                lastDischargeAccumulatorCount: currentBattery.dischargeAccumulatorCount,
                hasHardwareDischargeCounter: hasHwCounter,
                bootSessionID: bootSessionID
            )
            let samples = powerProvider.fetchSamples(afterRowID: 0, sinceTimestamp: baseline.timestamp)
            for sample in samples {
                session.addSample(sample)
            }
            let hwSamples = powerProvider.fetchHardwareSamples(afterRowID: 0, sinceTimestamp: baseline.timestamp)
            for sample in hwSamples {
                session.addHardwareSample(sample)
            }
            let powerOutSamples = powerProvider.fetchPowerOutSamples(
                afterRowIDByPort: [:],
                sinceTimestamp: baseline.timestamp
            )
            for sample in powerOutSamples {
                session.addPowerOutSample(sample)
            }
            session.hasSeededPowerOut = true
            session.lastBatteryTimestamp = nowTs
            return session
        }

        return freshSession(
            at: currentBattery,
            powerProvider: powerProvider,
            bootSessionID: bootSessionID
        )
    }
}
