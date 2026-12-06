import Foundation
import IOKit

public protocol BatteryTemperatureReading {
    /// Degrees Celsius; nil on a Mac without a battery or when the battery does not report it.
    func celsius() -> Double?
}

/// Reads the battery's temperature from the AppleSmartBattery service, which needs no root.
public struct IOKitBatteryTemperature: BatteryTemperatureReading {
    public init() {}

    public func celsius() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        guard let value = IORegistryEntryCreateCFProperty(service, "Temperature" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Int
        else {
            return nil
        }
        return Self.celsius(fromRaw: value)
    }

    /// The service reports hundredths of a degree Celsius; 0 or less means no reading.
    static func celsius(fromRaw value: Int) -> Double? {
        value > 0 ? Double(value) / 100 : nil
    }
}

/// Reads nothing, for controllers made for the window snapshots and for Macs without a battery.
public struct NoBatteryTemperature: BatteryTemperatureReading {
    public init() {}

    public func celsius() -> Double? { nil }
}
