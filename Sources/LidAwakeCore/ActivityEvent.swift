import Foundation
import LidAwakeShared

/// What happened, without any text: the run report words it in the language of the interface.
public enum ActivityEvent: Equatable {
    case modeOn(MainSwitch)
    /// Turned on after the Mac woke on schedule.
    case modeOnBySchedule(MainSwitch)
    /// Not turned on after the Mac woke on schedule.
    case modeSkipped(MainSwitch, ModeSkipReason)
    case modeOff(MainSwitch, ModeOffReason)
    case paused
    case resumed
    case sleep
    case wake
    /// The Mac woke at a time the helper scheduled.
    case scheduledWake
    /// A program asked macOS not to sleep.
    case keptAwakeByApp(String)
    /// A program started by a watched app worked; the name is the app's.
    case keptAwakeByWatchedApp(String)
    /// `busiest` is the process that spent the most processor time in that minute.
    case keptAwakeByLoad(busiest: String?)
    case keptAwakeByInput
    /// Nothing worked and the idle count began; `minutes` is the number it runs to.
    case idleStarted(minutes: Int)
}

extension ActivityEvent {
    public init(_ cause: IdleCause) {
        switch cause {
        case .app(let name): self = .keptAwakeByApp(name)
        case .watched(let name): self = .keptAwakeByWatchedApp(name)
        case .input: self = .keptAwakeByInput
        case .load(let busiest): self = .keptAwakeByLoad(busiest: busiest)
        case .idle(let minutes): self = .idleStarted(minutes: minutes)
        }
    }
}

public enum ModeOffReason: Equatable {
    case user
    /// Set by the helper. `timerSeconds` is the length
    /// of the timer when it fired.
    case stopped(StopReason, batteryPercent: Int? = nil, idleMinutes: Int? = nil, timerSeconds: Int? = nil)
    case error(String)
    /// A session of an earlier run, ended when the app started.
    case previousSession
    /// No session worked for the grace period of `minutes`, so Automatic let the Mac sleep.
    case workDone(minutes: Int)
    /// The battery reached `celsius`, at or above the battery temperature limit.
    case batteryHot(celsius: Int)
    /// The user chose Sleep now on an alert.
    case sleepNow
}

public enum ModeSkipReason: Equatable {
    case notOnPower
    case error(String)
    /// The scheduled time passed while the Mac slept or was turned off, and the app never saw the wake.
    case missed
}

public struct ActivityEntry: Equatable {
    public let time: Date
    public let event: ActivityEvent

    public init(time: Date, event: ActivityEvent) {
        self.time = time
        self.event = event
    }
}

@MainActor
public protocol ActivityLogging: AnyObject {
    /// `time` is when the event happened; nil means now.
    func record(_ event: ActivityEvent, at time: Date?)
}

extension ActivityLogging {
    public func record(_ event: ActivityEvent) {
        record(event, at: nil)
    }
}

/// One event as stored in a run. A run keeps a list of these, and readers skip kinds they do not
/// know, so a newer version can add kinds without making older runs unreadable.
struct StoredEntry: Codable {
    /// Nil for an entry of a kind this version does not know.
    let entry: ActivityEntry?

    init(_ entry: ActivityEntry) {
        self.entry = entry
    }

    private enum Key: String, CodingKey {
        case kind, time, mode, reason, battery, idle, timer, message, name, busiest, minutes, by, celsius
    }

    // A damaged entry is skipped like an unknown one, so it does not cost the rest of the log.
    init(from decoder: Decoder) {
        entry = (try? Self.entry(from: decoder)) ?? nil
    }

    private static func entry(from decoder: Decoder) throws -> ActivityEntry? {
        let container = try decoder.container(keyedBy: Key.self)
        let kind = try container.decode(String.self, forKey: .kind)
        let event: ActivityEvent?
        switch kind {
        case ActivityToken.modeOn:
            let bySchedule = try container.decodeIfPresent(String.self, forKey: .by) == ActivityToken.schedule
            event = try container.decode(String.self, forKey: .mode).modeFromToken
                .map { bySchedule ? .modeOnBySchedule($0) : .modeOn($0) }
        case ActivityToken.modeOff:
            event = try modeOff(from: container)
        case ActivityToken.modeSkipped:
            event = try modeSkipped(from: container)
        case ActivityToken.paused:
            event = .paused
        case ActivityToken.resumed:
            event = .resumed
        case ActivityToken.sleep:
            event = .sleep
        case ActivityToken.wake:
            let bySchedule = try container.decodeIfPresent(String.self, forKey: .by) == ActivityToken.schedule
            event = bySchedule ? .scheduledWake : .wake
        case ActivityToken.busyApp:
            event = .keptAwakeByApp(try container.decode(String.self, forKey: .name))
        case ActivityToken.busyWatched:
            event = .keptAwakeByWatchedApp(try container.decode(String.self, forKey: .name))
        case ActivityToken.busyCPU:
            event = .keptAwakeByLoad(busiest: try container.decodeIfPresent(String.self, forKey: .busiest))
        case ActivityToken.busyInput:
            event = .keptAwakeByInput
        case ActivityToken.idleStart:
            event = .idleStarted(minutes: try container.decode(Int.self, forKey: .minutes))
        default:
            event = nil
        }
        guard let event else { return nil }
        let time = Date(timeIntervalSince1970: try container.decode(Double.self, forKey: .time))
        return ActivityEntry(time: time, event: event)
    }

    private static func modeOff(from container: KeyedDecodingContainer<Key>) throws -> ActivityEvent? {
        guard let mode = try container.decode(String.self, forKey: .mode).modeFromToken else { return nil }
        let token = try container.decode(String.self, forKey: .reason)
        let reason: ModeOffReason
        switch token {
        case ActivityToken.user:
            reason = .user
        case ActivityToken.error:
            reason = .error(try container.decodeIfPresent(String.self, forKey: .message) ?? "")
        case ActivityToken.previousSession:
            reason = .previousSession
        case ActivityToken.sleepNow:
            reason = .sleepNow
        case ActivityToken.workDone:
            reason = .workDone(minutes: try container.decode(Int.self, forKey: .minutes))
        case ActivityToken.batteryHot:
            reason = .batteryHot(celsius: try container.decode(Int.self, forKey: .celsius))
        default:
            guard let stop = ActivityToken.stopReason(token) else { return nil }
            reason = .stopped(
                stop,
                batteryPercent: try container.decodeIfPresent(Int.self, forKey: .battery),
                idleMinutes: try container.decodeIfPresent(Int.self, forKey: .idle),
                timerSeconds: try container.decodeIfPresent(Int.self, forKey: .timer)
            )
        }
        return .modeOff(mode, reason)
    }

    private static func modeSkipped(from container: KeyedDecodingContainer<Key>) throws -> ActivityEvent? {
        guard let mode = try container.decode(String.self, forKey: .mode).modeFromToken else { return nil }
        switch try container.decode(String.self, forKey: .reason) {
        case ActivityToken.notOnPower:
            return .modeSkipped(mode, .notOnPower)
        case ActivityToken.missed:
            return .modeSkipped(mode, .missed)
        case ActivityToken.error:
            return .modeSkipped(mode, .error(try container.decodeIfPresent(String.self, forKey: .message) ?? ""))
        default:
            return nil
        }
    }

    func encode(to encoder: Encoder) throws {
        guard let entry else { return }
        var container = encoder.container(keyedBy: Key.self)
        try container.encode(ActivityToken.kind(of: entry.event), forKey: .kind)
        try container.encode(entry.time.timeIntervalSince1970, forKey: .time)
        switch entry.event {
        case .modeOn(let mode):
            try container.encode(ActivityToken.mode(mode), forKey: .mode)
        case .modeOnBySchedule(let mode):
            try container.encode(ActivityToken.mode(mode), forKey: .mode)
            try container.encode(ActivityToken.schedule, forKey: .by)
        case .modeSkipped(let mode, let reason):
            try container.encode(ActivityToken.mode(mode), forKey: .mode)
            try container.encode(ActivityToken.reason(reason), forKey: .reason)
            if case .error(let message) = reason {
                try container.encode(message, forKey: .message)
            }
        case .scheduledWake:
            try container.encode(ActivityToken.schedule, forKey: .by)
        case .modeOff(let mode, let reason):
            try container.encode(ActivityToken.mode(mode), forKey: .mode)
            try container.encode(ActivityToken.reason(reason), forKey: .reason)
            switch reason {
            case .user, .previousSession, .sleepNow:
                break
            case .error(let message):
                try container.encode(message, forKey: .message)
            case .workDone(let minutes):
                try container.encode(minutes, forKey: .minutes)
            case .batteryHot(let celsius):
                try container.encode(celsius, forKey: .celsius)
            case .stopped(_, let battery, let idle, let timer):
                try container.encodeIfPresent(battery, forKey: .battery)
                try container.encodeIfPresent(idle, forKey: .idle)
                try container.encodeIfPresent(timer, forKey: .timer)
            }
        case .keptAwakeByApp(let name), .keptAwakeByWatchedApp(let name):
            try container.encode(name, forKey: .name)
        case .keptAwakeByLoad(let busiest):
            try container.encodeIfPresent(busiest, forKey: .busiest)
        case .idleStarted(let minutes):
            try container.encode(minutes, forKey: .minutes)
        case .paused, .resumed, .sleep, .wake, .keptAwakeByInput:
            break
        }
    }
}

/// The words used for events in the runs file.
enum ActivityToken {
    static let modeOn = "mode-on"
    static let modeOff = "mode-off"
    static let modeSkipped = "mode-skipped"
    static let paused = "paused"
    static let resumed = "resumed"
    static let sleep = "sleep"
    static let wake = "wake"
    static let busyApp = "busy-app"
    static let busyWatched = "busy-watched"
    static let busyCPU = "busy-cpu"
    static let busyInput = "busy-input"
    static let idleStart = "idle-start"
    static let user = "user"
    static let error = "error"
    static let previousSession = "previous-session"
    static let workDone = "work-done"
    static let batteryHot = "battery-hot"
    static let sleepNow = "sleep-now"
    static let notOnPower = "not-on-power"
    static let missed = "missed"
    static let schedule = "schedule"

    private static let stopReasons: [(StopReason, String)] = [
        (.timer, "timer"),
        (.battery, "battery"),
        (.batteryUnreadable, "battery-unreadable"),
        (.thermal, "thermal"),
        (.thermalUnreadable, "thermal-unreadable"),
        (.powerUnreadable, "power-unreadable"),
        (.leaseExpired, "lease-expired"),
        (.idle, "idle"),
    ]

    static func kind(of event: ActivityEvent) -> String {
        switch event {
        case .modeOn, .modeOnBySchedule: return modeOn
        case .modeOff: return modeOff
        case .modeSkipped: return modeSkipped
        case .paused: return paused
        case .resumed: return resumed
        case .sleep: return sleep
        case .wake, .scheduledWake: return wake
        case .keptAwakeByApp: return busyApp
        case .keptAwakeByWatchedApp: return busyWatched
        case .keptAwakeByLoad: return busyCPU
        case .keptAwakeByInput: return busyInput
        case .idleStarted: return idleStart
        }
    }

    static func mode(_ mode: MainSwitch) -> String {
        switch mode {
        case .off: return "off"
        case .automatic: return "automatic"
        case .on: return "on"
        }
    }

    static func reason(_ reason: ModeOffReason) -> String {
        switch reason {
        case .user: return user
        case .error: return error
        case .previousSession: return previousSession
        case .workDone: return workDone
        case .batteryHot: return batteryHot
        case .sleepNow: return sleepNow
        case .stopped(let stop, _, _, _): return stopReason(stop)
        }
    }

    static func reason(_ reason: ModeSkipReason) -> String {
        switch reason {
        case .notOnPower: return notOnPower
        case .error: return error
        case .missed: return missed
        }
    }

    static func stopReason(_ reason: StopReason) -> String {
        stopReasons.first { $0.0 == reason }!.1
    }

    static func stopReason(_ token: String) -> StopReason? {
        stopReasons.first { $0.1 == token }?.0
    }
}

private extension String {
    var modeFromToken: MainSwitch? {
        return MainSwitch.allCases.first { $0 != .off && ActivityToken.mode($0) == self }
    }
}

/// Records nothing, so a controller made for the window snapshots leaves the runs file alone.
@MainActor
public final class NoActivityLog: ActivityLogging {
    public nonisolated init() {}

    public func record(_ event: ActivityEvent, at time: Date?) {}
}
