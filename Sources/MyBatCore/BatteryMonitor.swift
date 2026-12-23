import Foundation
import IOKit
import IOKit.ps

public final class BatteryMonitor {
    public var onPowerSourceChange: ((BatterySnapshot) -> Void)?

    private var runLoopSource: CFRunLoopSource?

    public init() {}

    deinit {
        stopMonitoring()
    }

    public func currentSnapshot() -> BatterySnapshot? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSmartBattery")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var unmanagedProperties: Unmanaged<CFMutableDictionary>?
        let status = IORegistryEntryCreateCFProperties(
            service,
            &unmanagedProperties,
            kCFAllocatorDefault,
            0
        )
        guard status == KERN_SUCCESS,
              let dict = unmanagedProperties?.takeRetainedValue() as? [String: Any] else {
            return nil
        }

        let displayPercent = (dict["CurrentCapacity"] as? Int) ?? 0
        let externalConnected = (dict["ExternalConnected"] as? Bool) ?? false
        let isCharging = (dict["IsCharging"] as? Bool) ?? false
        let voltageMv = (dict["Voltage"] as? Int) ?? 0

        let batteryData = dict["BatteryData"] as? [String: Any]
        let rawCurrentMah = (batteryData?["AppleRawCurrentCapacity"] as? Int)
            ?? (dict["AppleRawCurrentCapacity"] as? Int)
            ?? displayPercent
        let rawMaxMah = (batteryData?["AppleRawMaxCapacity"] as? Int)
            ?? (dict["AppleRawMaxCapacity"] as? Int)
            ?? 100

        let telemetryData = dict["PowerTelemetryData"] as? [String: Any]
        let accumulatedDischargeMj = Self.decodeDischargeMagnitudeMj(telemetryData?["AccumulatedBatteryDischarge"])
        let dischargeAccumulatorCount = (telemetryData?["BatteryDischargeAccumulatorCount"] as? NSNumber)?.int64Value

        return BatterySnapshot(
            timestamp: Date(),
            displayPercent: displayPercent,
            rawCurrentMah: rawCurrentMah,
            rawMaxMah: rawMaxMah,
            voltageMv: voltageMv,
            externalConnected: externalConnected,
            isCharging: isCharging,
            accumulatedDischargeMj: accumulatedDischargeMj,
            dischargeAccumulatorCount: dischargeAccumulatorCount
        )
    }

    /// Decodes `PowerTelemetryData.AccumulatedBatteryDischarge` (mJ) as a non-negative magnitude.
    /// macOS stores discharge as a negative signed 64-bit integer exposed in two's-complement UInt64 form.
    public static func decodeDischargeMagnitudeMj(_ rawValue: Any?) -> Double? {
        guard let number = rawValue as? NSNumber else { return nil }
        let signed = Int64(bitPattern: number.uint64Value)
        if signed == Int64.min {
            return Double(Int64.max)
        }
        return Double(abs(signed))
    }

    public func startMonitoring() {
        guard runLoopSource == nil else { return }

        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let monitor = Unmanaged<BatteryMonitor>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async {
                if let snapshot = monitor.currentSnapshot() {
                    monitor.onPowerSourceChange?(snapshot)
                }
            }
        }

        if let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = source
        }
    }

    public func stopMonitoring() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
    }
}
