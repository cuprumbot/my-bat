import Darwin
import Foundation
import SQLite3

public final class PowerlogProvider: PowerDataProvider {
    public static let defaultDatabasePath = "/var/db/powerlog/Library/BatteryLife/CurrentPowerlog.PLSQL"

    public let name = "Powerlog"
    public let databasePath: String
    private let timebaseDenomOverNumer: Double

    public init(databasePath: String = PowerlogProvider.defaultDatabasePath) {
        self.databasePath = databasePath

        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        if info.numer > 0 && info.denom > 0 {
            self.timebaseDenomOverNumer = Double(info.denom) / Double(info.numer)
        } else {
            // Apple Silicon fallback (24 MHz timebase: 125/3 ns per tick).
            self.timebaseDenomOverNumer = 3.0 / 125.0
        }
    }

    /// Normalizes Powerlog's `time_nonempty` column (scaled by Mach timebase numer/denom) to seconds.
    public static func normalizeTimeNonempty(
        rawValue: Double,
        intervalDurationSeconds: Double,
        denomOverNumer: Double
    ) -> Double {
        guard rawValue > 0 else { return 0 }
        let seconds = rawValue * denomOverNumer
        if intervalDurationSeconds > 0 {
            return min(seconds, intervalDurationSeconds)
        }
        return seconds
    }

    public func latestRowID() -> Int64 {
        guard let db = openReadOnly() else { return 0 }
        defer { sqlite3_close(db) }

        let sql = "SELECT COALESCE(MAX(ID), 0) FROM PLCoalitionAgent_EventInterval_CoalitionInterval;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            return 0
        }
        defer { sqlite3_finalize(statement) }

        if sqlite3_step(statement) == SQLITE_ROW {
            return sqlite3_column_int64(statement, 0)
        }
        return 0
    }

    public func fetchSamples(afterRowID: Int64, sinceTimestamp: TimeInterval) -> [CoalitionSample] {
        guard let db = openReadOnly() else { return [] }
        defer { sqlite3_close(db) }

        let sql: String
        let useRowID = afterRowID > 0
        if useRowID {
            sql = """
                SELECT ID, timestamp, timestampEnd, BundleId, LaunchdName,
                       energy, gpu_energy_nj, ane_energy_nj, time_nonempty
                FROM PLCoalitionAgent_EventInterval_CoalitionInterval
                WHERE ID > ? AND timestampEnd >= ?
                ORDER BY ID ASC;
                """
        } else {
            sql = """
                SELECT ID, timestamp, timestampEnd, BundleId, LaunchdName,
                       energy, gpu_energy_nj, ane_energy_nj, time_nonempty
                FROM PLCoalitionAgent_EventInterval_CoalitionInterval
                WHERE timestampEnd >= ?
                ORDER BY ID ASC;
                """
        }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            return []
        }
        defer { sqlite3_finalize(statement) }

        if useRowID {
            sqlite3_bind_int64(statement, 1, afterRowID)
            sqlite3_bind_double(statement, 2, sinceTimestamp)
        } else {
            sqlite3_bind_double(statement, 1, sinceTimestamp)
        }

        var results: [CoalitionSample] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let id = sqlite3_column_int64(statement, 0)
            let startTs = sqlite3_column_double(statement, 1)
            let endTs = sqlite3_column_double(statement, 2)
            let bundleId = columnString(statement, 3)
            let launchdName = columnString(statement, 4)
            let cpuEnergy = sqlite3_column_double(statement, 5)
            let gpuEnergy = sqlite3_column_double(statement, 6)
            let aneEnergy = sqlite3_column_double(statement, 7)
            let rawTimeNonempty = sqlite3_column_double(statement, 8)

            let duration = max(0, endTs - startTs)
            let normalizedSeconds = Self.normalizeTimeNonempty(
                rawValue: rawTimeNonempty,
                intervalDurationSeconds: duration,
                denomOverNumer: timebaseDenomOverNumer
            )

            results.append(CoalitionSample(
                id: id,
                startTimestamp: startTs,
                endTimestamp: endTs,
                bundleId: bundleId,
                launchdName: launchdName,
                cpuEnergyNj: cpuEnergy,
                gpuEnergyNj: gpuEnergy,
                aneEnergyNj: aneEnergy,
                timeNonemptySeconds: normalizedSeconds
            ))
        }
        return results
    }

    public func fetchBatteryHistory(limit: Int = 500) -> [BatteryHistoryPoint] {
        guard let db = openReadOnly() else { return [] }
        defer { sqlite3_close(db) }

        let sql = """
            SELECT timestamp, Level, AppleRawCurrentCapacity, AppleRawMaxCapacity,
                   Voltage, ExternalConnected, IsCharging
            FROM PLBatteryAgent_EventBackward_Battery
            ORDER BY timestamp DESC
            LIMIT ?;
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            return []
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int(statement, 1, Int32(max(1, limit)))

        var points: [BatteryHistoryPoint] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            points.append(BatteryHistoryPoint(
                timestamp: sqlite3_column_double(statement, 0),
                displayPercent: Int(sqlite3_column_int(statement, 1)),
                rawCurrentMah: Int(sqlite3_column_int(statement, 2)),
                rawMaxMah: Int(sqlite3_column_int(statement, 3)),
                voltageMv: Int(sqlite3_column_int(statement, 4)),
                externalConnected: sqlite3_column_int(statement, 5) != 0,
                isCharging: sqlite3_column_int(statement, 6) != 0
            ))
        }
        return points
    }

    private func openReadOnly() -> OpaquePointer? {
        guard FileManager.default.isReadableFile(atPath: databasePath) else {
            return nil
        }
        let encodedPath = databasePath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? databasePath
        let uri = "file:\(encodedPath)?mode=ro"
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
        guard sqlite3_open_v2(uri, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        sqlite3_busy_timeout(db, 200)
        return db
    }

    private func columnString(_ statement: OpaquePointer?, _ index: Int32) -> String {
        guard let cString = sqlite3_column_text(statement, index) else {
            return ""
        }
        return String(cString: cString)
    }
}
