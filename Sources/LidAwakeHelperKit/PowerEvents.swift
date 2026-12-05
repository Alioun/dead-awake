import Foundation
import IOKit.pwr_mgt

public protocol PowerEventReading {
    /// Every scheduled power event in the system, whoever scheduled it.
    func events() throws -> [PowerEvent]
}

/// Reading needs no root. The root tool schedules and cancels.
public struct IOKitPowerEvents: PowerEventReading {
    public init() {}

    public func events() throws -> [PowerEvent] {
        // Nil when nothing is scheduled.
        guard let list = IOPMCopyScheduledPowerEvents()?.takeRetainedValue() else { return [] }
        guard let entries = list as? [[String: Any]] else { throw WakeScheduleError.unreadable }
        return entries.compactMap { entry in
            guard let time = entry[kIOPMPowerEventTimeKey] as? Date,
                  let owner = entry[kIOPMPowerEventAppNameKey] as? String,
                  let type = entry[kIOPMPowerEventTypeKey] as? String else { return nil }
            return PowerEvent(time: time, owner: owner, type: type)
        }
    }
}
