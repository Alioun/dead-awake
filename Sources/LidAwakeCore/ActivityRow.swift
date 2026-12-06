import Foundation
import LidAwakeShared

/// An event as the raw log of the run report shows it, worded in the language of the interface.
public struct ActivityRow: Equatable {
    public let title: String
    public let detail: String?

    public init(title: String, detail: String?) {
        self.title = title
        self.detail = detail
    }

    public init(_ entry: ActivityEntry) {
        switch entry.event {
        case .modeOn(let mode):
            self.init(title: Self.modeOnTitle(mode), detail: Self.modeOnDetail(mode))
        case .modeOnBySchedule(let mode):
            self.init(title: Self.modeOnTitle(mode), detail: String(localized: "On schedule"))
        case .modeSkipped(_, let reason):
            self.init(
                title: String(localized: "Wake at did not keep the Mac awake"),
                detail: Self.text(for: reason)
            )
        case .modeOff(let mode, let reason):
            self.init(title: Self.modeOffTitle(mode), detail: Self.text(for: reason, at: entry.time))
        case .paused:
            self.init(title: String(localized: "Paused"), detail: String(localized: "Running on battery"))
        case .resumed:
            self.init(title: String(localized: "Resumed"), detail: String(localized: "Power connected"))
        case .keptAwakeByApp(let name):
            self.init(
                title: String(localized: "Kept awake by \(name)"),
                detail: String(localized: "The app asked macOS not to sleep.")
            )
        case .keptAwakeByWatchedApp(let name):
            self.init(
                title: String(localized: "Kept awake by \(name)"),
                detail: String(localized: "Started programs are working")
            )
        case .keptAwakeByLoad(let busiest):
            let name = busiest?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.init(
                title: String(localized: "Kept awake by CPU load"),
                detail: name.flatMap { $0.isEmpty ? nil : String(localized: "Busiest app: \($0)") }
            )
        case .keptAwakeByInput:
            self.init(title: String(localized: "Kept awake by keyboard or mouse"), detail: nil)
        case .idleStarted(let minutes):
            self.init(
                title: String(localized: "Idle"),
                detail: String(localized: "No work detected, counting \(minutes) minutes")
            )
        case .sleep:
            self.init(title: String(localized: "Mac went to sleep"), detail: nil)
        case .wake:
            self.init(title: String(localized: "Mac woke up"), detail: nil)
        case .scheduledWake:
            self.init(title: String(localized: "Mac woke up"), detail: String(localized: "On schedule"))
        }
    }

    // A run never happens in Off, so Off shares the wording of On.
    private static func modeOnTitle(_ mode: MainSwitch) -> String {
        switch mode {
        case .automatic: return String(localized: "Kept awake for running work")
        case .on, .off: return String(localized: "Kept awake by the switch")
        }
    }

    private static func modeOnDetail(_ mode: MainSwitch) -> String {
        switch mode {
        case .automatic: return String(localized: "A session started working")
        case .on, .off: return String(localized: "By you")
        }
    }

    private static func modeOffTitle(_ mode: MainSwitch) -> String {
        String(localized: "Normal sleep restored")
    }

    /// The same words as the stop notification, so the log and the banner agree.
    static func text(for reason: ModeOffReason, at time: Date) -> String {
        switch reason {
        case .user:
            return String(localized: "By you")
        case .stopped(.timer, _, _, let timerSeconds?):
            return String(localized: "The timer ended after \(DurationFormat.choice(timerSeconds)).")
        case .stopped(let stop, let battery, let idle, _):
            return StopNotice.body(for: StopRecord(reason: stop, time: time, batteryPercent: battery, idleMinutes: idle))
        case .error(let message):
            return errorText(message)
        case .previousSession:
            return String(localized: "Dead Awake was restarted.")
        case .workDone(let minutes):
            return RunStopNotice.workDone(minutes: minutes)
        case .batteryHot(let celsius):
            return RunStopNotice.batteryHot(celsius: celsius)
        case .sleepNow:
            return String(localized: "By you, with Sleep now on an alert.")
        }
    }

    static func text(for reason: ModeSkipReason) -> String {
        switch reason {
        case .notOnPower: return String(localized: "Not on power")
        case .error(let message): return errorText(message)
        case .missed: return String(localized: "Mac was on battery or turned off")
        }
    }

    private static func errorText(_ message: String) -> String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? String(localized: "Something went wrong") : trimmed
    }
}
