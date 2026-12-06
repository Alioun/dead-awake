import Combine
import Foundation
import LidAwakeShared

/// Lines under a setting that does nothing at the moment or was changed by another one.
/// They only explain; no setting changes because of them.
public enum SettingNotice {
    /// Under Watched apps, which is dimmed: detection of builds takes the list over later.
    public static let watchedAppsUnused = String(localized: "Not counted as work yet.")
    /// Under Wake at.
    public static let wakeOnBattery = String(localized: "The Mac is on battery, so the wake will not turn the mode on.")
    /// Under Stop on low battery and Only while charging, which are dimmed while the line shows.
    public static let noBattery = String(localized: "This Mac has no battery.")

    /// A Mac woken on battery is not kept awake.
    public static func showsWakeOnBattery(wakeEnabled: Bool, power: PowerSource) -> Bool {
        wakeEnabled && power == .battery
    }

    public static func hasNoBattery(_ battery: BatteryLevel) -> Bool {
        battery == .none
    }
}

/// The power source as the window shows it, read again each time the Mac switches between
/// battery and power.
@MainActor
public final class PowerStatus: ObservableObject {
    @Published public private(set) var reading: PowerReading

    private let source: PowerSourceReading
    private let monitor: PowerSourceMonitoring

    public init(
        source: PowerSourceReading = IOKitPowerSource(),
        monitor: PowerSourceMonitoring = IOKitPowerSourceMonitor()
    ) {
        self.source = source
        self.monitor = monitor
        reading = source.read()
        monitor.start { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
    }

    public func refresh() {
        let current = source.read()
        if current != reading {
            reading = current
        }
    }
}
