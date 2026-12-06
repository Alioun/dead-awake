import Combine
import Foundation
import LidAwakeShared

@MainActor
public final class SafetyPreferences: ObservableObject {
    public enum Key {
        public static let mainSwitch = "mainSwitch"
        public static let workEndGraceMinutes = "workEndGraceMinutes"
        public static let timerEnabled = "timerEnabled"
        public static let timerSeconds = "timerSeconds"
        public static let batteryLimitEnabled = "batteryLimitEnabled"
        public static let batteryLimitPercent = "batteryLimitPercent"
        public static let thermalProtectionEnabled = "thermalProtectionEnabled"
        public static let batteryTemperatureLimitEnabled = "batteryTemperatureLimitEnabled"
        public static let batteryTemperatureLimitCelsius = "batteryTemperatureLimitCelsius"
        public static let chargingOnlyEnabled = "chargingOnlyEnabled"
        public static let lockOnLidCloseEnabled = "lockOnLidCloseEnabled"
        public static let keepScreenOnEnabled = "keepScreenOnEnabled"
        public static let watchedAppPaths = "watchedAppPaths"
    }

    public static let timerChoices = [1800, 3600, 7200, 14_400, 28_800]
    public static let batteryLimitChoices = [10, 20, 30, 40, 50]
    public static let workEndGraceRange = 1...240
    public static let workEndGraceChoices = [5, 10, 15, 30]
    public static let batteryTemperatureRange = 30...60
    public static let batteryTemperatureChoices = [40, 45, 50]

    /// The position the user last chose. The app is never started in On (`MainSwitch.atLaunch`).
    /// Not sent to the helper, so changing it does not fire `changes`.
    @Published public var mainSwitch: MainSwitch {
        didSet { defaults.set(mainSwitch.rawValue, forKey: Key.mainSwitch) }
    }
    /// Minutes a closed Mac stays awake in Automatic after no session works. Not sent to the helper.
    @Published public var workEndGraceMinutes: Int {
        didSet { defaults.set(workEndGraceMinutes, forKey: Key.workEndGraceMinutes) }
    }
    @Published public var timerEnabled: Bool {
        didSet { save(timerEnabled, Key.timerEnabled) }
    }
    @Published public var timerSeconds: Int {
        didSet { save(timerSeconds, Key.timerSeconds) }
    }
    @Published public var batteryLimitEnabled: Bool {
        didSet { save(batteryLimitEnabled, Key.batteryLimitEnabled) }
    }
    @Published public var batteryLimitPercent: Int {
        didSet { save(batteryLimitPercent, Key.batteryLimitPercent) }
    }
    @Published public var thermalProtectionEnabled: Bool {
        didSet { save(thermalProtectionEnabled, Key.thermalProtectionEnabled) }
    }
    /// The app checks the battery temperature itself, so these are not sent to the helper.
    @Published public var batteryTemperatureLimitEnabled: Bool {
        didSet { defaults.set(batteryTemperatureLimitEnabled, forKey: Key.batteryTemperatureLimitEnabled) }
    }
    @Published public var batteryTemperatureLimitCelsius: Int {
        didSet { defaults.set(batteryTemperatureLimitCelsius, forKey: Key.batteryTemperatureLimitCelsius) }
    }
    @Published public var chargingOnlyEnabled: Bool {
        didSet { save(chargingOnlyEnabled, Key.chargingOnlyEnabled) }
    }
    /// Apps whose started programs will count as work once builds are detected. Not sent to the helper.
    @Published public var watchedAppPaths: [String] {
        didSet { defaults.set(watchedAppPaths, forKey: Key.watchedAppPaths) }
    }
    /// Not sent to the helper, so changing it does not fire `changes`.
    @Published public var lockOnLidCloseEnabled: Bool {
        didSet { defaults.set(lockOnLidCloseEnabled, forKey: Key.lockOnLidCloseEnabled) }
    }
    /// Keeps the display on while the Mac is held awake and the lid is open. Not sent to the helper.
    @Published public var keepScreenOnEnabled: Bool {
        didSet { defaults.set(keepScreenOnEnabled, forKey: Key.keepScreenOnEnabled) }
    }

    /// Fires after any setting the helper uses has changed.
    public let changes = PassthroughSubject<Void, Never>()

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.mainSwitch: MainSwitch.automatic.rawValue,
            Key.workEndGraceMinutes: 5,
            Key.timerEnabled: false,
            Key.timerSeconds: 7200,
            Key.batteryLimitEnabled: true,
            Key.batteryLimitPercent: 20,
            Key.thermalProtectionEnabled: true,
            Key.batteryTemperatureLimitEnabled: true,
            Key.batteryTemperatureLimitCelsius: 45,
            Key.chargingOnlyEnabled: true,
            Key.lockOnLidCloseEnabled: true,
            Key.keepScreenOnEnabled: false,
            Key.watchedAppPaths: [String](),
        ])
        mainSwitch = defaults.string(forKey: Key.mainSwitch).flatMap(MainSwitch.init(rawValue:)) ?? .automatic
        workEndGraceMinutes = Self.clamp(defaults.integer(forKey: Key.workEndGraceMinutes), to: Self.workEndGraceRange)
        timerEnabled = defaults.bool(forKey: Key.timerEnabled)
        timerSeconds = Self.clamp(defaults.integer(forKey: Key.timerSeconds), to: SafetySettings.timerRange)
        batteryLimitEnabled = defaults.bool(forKey: Key.batteryLimitEnabled)
        batteryLimitPercent = Self.clamp(
            defaults.integer(forKey: Key.batteryLimitPercent),
            to: SafetySettings.batteryLimitRange
        )
        thermalProtectionEnabled = defaults.bool(forKey: Key.thermalProtectionEnabled)
        batteryTemperatureLimitEnabled = defaults.bool(forKey: Key.batteryTemperatureLimitEnabled)
        batteryTemperatureLimitCelsius = Self.clamp(
            defaults.integer(forKey: Key.batteryTemperatureLimitCelsius),
            to: Self.batteryTemperatureRange
        )
        chargingOnlyEnabled = defaults.bool(forKey: Key.chargingOnlyEnabled)
        lockOnLidCloseEnabled = defaults.bool(forKey: Key.lockOnLidCloseEnabled)
        keepScreenOnEnabled = defaults.bool(forKey: Key.keepScreenOnEnabled)
        watchedAppPaths = defaults.stringArray(forKey: Key.watchedAppPaths) ?? []
    }

    /// The timer caps every hold, in Automatic and in On.
    public var timerLimit: Int? {
        timerEnabled ? timerSeconds : nil
    }

    /// Only while charging already pauses the session on battery, so the battery limit is not used then.
    public var batteryLimitApplies: Bool {
        !chargingOnlyEnabled
    }

    /// The battery temperature that ends a hold; nil when the limit is off.
    public var batteryTemperatureLimit: Int? {
        batteryTemperatureLimitEnabled ? batteryTemperatureLimitCelsius : nil
    }

    public var workEndGraceSeconds: TimeInterval {
        TimeInterval(workEndGraceMinutes * 60)
    }

    /// The app decides when the work has ended, so the helper's own idle count stays off.
    public var helperSettings: SafetySettings {
        SafetySettings(
            timerSeconds: timerEnabled ? timerSeconds : 0,
            batteryLimitPercent: batteryLimitApplies && batteryLimitEnabled ? batteryLimitPercent : 0,
            thermalProtection: thermalProtectionEnabled,
            thermalStopAtFair: false,
            chargingOnly: chargingOnlyEnabled,
            idleSleepMinutes: 0,
            watchedAppPaths: []
        )
    }

    /// A stored value the helper would reject is read as the nearest one it accepts.
    static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        changes.send()
    }
}
