import Foundation
import IOKit.ps

enum BatteryStatus: String {
    case unavailable = "Battery data unavailable"
    case absent = "No internal battery"
    case onBattery = "On battery"
    case charging = "Charging"
    case charged = "Charged"
    case pluggedIn = "Plugged in, not charging"
}

struct BatteryReading {
    var status: BatteryStatus = .unavailable
    var percent: Int?
    var chargingWatts: Double?

    var wattsLabel: String? {
        chargingWatts.map { $0.formatted(.number.precision(.fractionLength(1))) + " W" }
    }

    var summary: String {
        [percent.map { "\($0)%" }, status.rawValue,
         status == .charging ? (wattsLabel ?? "Wattage unavailable") : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

enum BatteryCollector {
    static func collect() -> BatteryReading {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return BatteryReading() }

        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any]
            else { return BatteryReading() }
            guard details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  details[kIOPSIsPresentKey] as? Bool != false else { continue }

            let percent: Int?
            if let current = details[kIOPSCurrentCapacityKey] as? Int, current >= 0,
               let maximum = details[kIOPSMaxCapacityKey] as? Int, maximum > 0 {
                percent = Int((100 * min(1, Double(current) / Double(maximum))).rounded())
            } else {
                percent = nil
            }

            let status: BatteryStatus
            if details[kIOPSIsChargingKey] as? Bool == true {
                status = .charging
            } else if details[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue {
                status = .onBattery
            } else if details[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                      details[kIOPSIsChargingKey] as? Bool == false {
                status = details[kIOPSIsChargedKey] as? Bool == true ? .charged : .pluggedIn
            } else {
                status = .unavailable
            }

            return BatteryReading(status: status, percent: percent,
                                  chargingWatts: status == .charging ? readChargingWatts() : nil)
        }
        return BatteryReading(status: .absent)
    }

    private static func readChargingWatts() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }

        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let fields = properties?.takeRetainedValue() as? [String: Any],
              fields["IsCharging"] as? Bool == true,
              let voltage = fields["Voltage"] as? NSNumber,
              let current = (fields["InstantAmperage"] ?? fields["Amperage"]) as? NSNumber else { return nil }

        // The registry may expose negative current as an unsigned two's-complement value.
        return watts(millivolts: voltage.int64Value, milliamps: current.int64Value)
    }

    static func watts(millivolts: Int64, milliamps: Int64) -> Double? {
        guard (1...30_000).contains(millivolts), (0...30_000).contains(milliamps) else { return nil }
        return Double(millivolts * milliamps) / 1_000_000
    }
}
