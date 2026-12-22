import Foundation

public final class SessionCoordinator {
    private let batteryMonitor: BatteryMonitor
    private let powerProvider: PowerDataProvider
    private let sessionStore: SessionStore
    public let metadataCache: AppMetadataCache

    public private(set) var session: TrackingSession
    public private(set) var settings: AppSettings
    public private(set) var latestBattery: BatterySnapshot
    public private(set) var latestSummary: UsageSummary

    public init(
        batteryMonitor: BatteryMonitor = BatteryMonitor(),
        powerProvider: PowerDataProvider = PowerlogProvider(),
        sessionStore: SessionStore = SessionStore(),
        metadataCache: AppMetadataCache = AppMetadataCache()
    ) {
        self.batteryMonitor = batteryMonitor
        self.powerProvider = powerProvider
        self.sessionStore = sessionStore
        self.metadataCache = metadataCache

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
            // Migrate legacy session.json that predates cumulativeDischargedMah / lastRawMah.
            var migrated = false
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
            if migrated {
                sessionStore.saveSession(existing)
            }
            self.session = existing
        } else {
            self.session = Self.bootstrapSession(
                currentBattery: snapshot,
                powerProvider: powerProvider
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
            }
        }

        session.recordBatteryLevel(
            rawCurrentMah: nowSnapshot.rawCurrentMah,
            isExternalConnected: nowSnapshot.externalConnected,
            wasExternalConnected: wasExternal
        )
        session.recordVoltageSample(nowSnapshot.voltageMv)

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
        let nowTs = snapshot.timestamp.timeIntervalSince1970
        let currentMaxID = powerProvider.latestRowID()
        let currentMaxHwID = powerProvider.latestHardwareRowID()
        session = TrackingSession(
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
            lastSeenEnergyModelRowID: currentMaxHwID,
            hardwareEnergy: HardwareEnergyTotals()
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
    }

    private static func bootstrapSession(
        currentBattery: BatterySnapshot,
        powerProvider: PowerDataProvider
    ) -> TrackingSession {
        let nowTs = currentBattery.timestamp.timeIntervalSince1970
        let history = powerProvider.fetchBatteryHistory(limit: 500)
        if let baseline = UsageCalculator.findCurrentSessionBaseline(from: history) {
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
                cumulativeDischargedMah: UsageCalculator.estimateCumulativeDischargedMah(
                    historyNewestFirst: history,
                    sinceTimestamp: baseline.timestamp
                ),
                lastRawMah: currentBattery.rawCurrentMah
            )
            let samples = powerProvider.fetchSamples(afterRowID: 0, sinceTimestamp: baseline.timestamp)
            for sample in samples {
                session.addSample(sample)
            }
            let hwSamples = powerProvider.fetchHardwareSamples(afterRowID: 0, sinceTimestamp: baseline.timestamp)
            for sample in hwSamples {
                session.addHardwareSample(sample)
            }
            session.lastBatteryTimestamp = nowTs
            return session
        }

        return TrackingSession(
            startTimestamp: nowTs,
            startRawMah: currentBattery.rawCurrentMah,
            startRawMaxMah: currentBattery.rawMaxMah,
            startVoltageMv: currentBattery.voltageMv,
            startDisplayPercent: currentBattery.displayPercent,
            lastSeenPowerlogRowID: powerProvider.latestRowID(),
            lastSeenTimestamp: nowTs,
            awakeSeconds: 0,
            plugTracking: currentBattery.externalConnected
                ? PlugTrackingState(
                    plugStartPercent: currentBattery.rawPercent,
                    plugPeakPercent: currentBattery.rawPercent
                )
                : nil,
            lastSeenEnergyModelRowID: powerProvider.latestHardwareRowID()
        )
    }
}
