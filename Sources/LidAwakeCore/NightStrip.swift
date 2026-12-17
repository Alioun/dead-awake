import Foundation
import LidAwakeShared

/// The "Tonight" strip in the menu bar window: a lane per running session from its start to now,
/// the Mac's own lane running on to the projected sleep point, a time axis and a sentence on when
/// the Mac sleeps. Positions are fractions of the track's width; "now" sits at `nowPosition` and
/// the projection to the sleep point fills the rest.
public struct NightStrip: Equatable {
    /// How many sessions get a lane; the rest are counted in `moreCount`.
    public static let maxLanes = 4
    /// Where "now" sits on the track, as in the mock: 273 of 312 points.
    public static let nowPosition = 0.875

    public struct Lane: Identifiable, Equatable {
        public enum Tone: Equatable {
            /// An agent or a named run at work: an accent bar.
            case working
            /// An agent waiting for the user: an accent bar up to when it began to wait, then an
            /// accent ring at now.
            case waiting
            /// A build or another program: a grey bar.
            case neutral
            /// A finished session in the empty strip: a dimmed bar.
            case done
        }

        public let id: String
        /// "Codex", "Build".
        public let name: String
        /// The project folder or what a build runs: "infra", "swift-frontend".
        public let detail: String?
        /// "Waiting · 3 min".
        public let status: String
        public let tone: Tone
        public let start: Double
        /// Where the bar ends; for a waiting session, where the waiting began.
        public let end: Double
    }

    /// The Mac's own lane, under the sessions.
    public struct MacLane: Equatable {
        public enum Ending: Equatable {
            /// The Mac sleeps on its own once the work ends: a dashed projection to a crescent.
            case sleeps
            /// The Mac stays awake until the user turns it off: the line runs on to the edge.
            case staysAwake
            /// Off: the Mac sleeps as usual when the lid closes, so the line ends at now.
            case asUsual
        }

        /// "Awake 1 h 10 min".
        public let status: String
        public let start: Double
        public let ending: Ending
    }

    public struct Tick: Equatable {
        public let position: Double
        public let label: String
    }

    /// "22:00 – now", or "Last run ended 21:48" when nothing runs.
    public let range: String?
    public let lanes: [Lane]
    /// Running sessions without a lane of their own.
    public let moreCount: Int
    /// Nil in the empty strip.
    public let mac: MacLane?
    /// Clock times along the axis, before "now".
    public let ticks: [Tick]
    /// When the Mac sleeps, or what closing the lid does now.
    public let sentence: String
    public let modeExplanation: String?

    /// Whether no session runs; the lane shown, if any, is the last one that finished.
    public var isEmpty: Bool { mac == nil }

    /// - Parameters:
    ///   - sessions: every session the registry holds, running and finished.
    ///   - lastRun: the newest recorded run, for the last finished lane when the registry holds no
    ///     finished session, as after a relaunch.
    ///   - sleepsIn: seconds left of the grace period after the work ended; nil outside it.
    ///   - timerRemaining: seconds left on the timer cap of the current hold; nil when it is off.
    ///   - graceMinutes: how long the Mac stays awake after the last session ends.
    ///   - isPaused: whether a protection paused the hold, so the Mac sleeps as usual.
    ///   - isHolding: whether a hold keeps the Mac awake. In On, or in Automatic while work runs,
    ///     no hold means one was stopped or refused, and the Mac sleeps as usual.
    ///   - holdStarted: when the current hold began; the Mac's lane starts there when it is earlier.
    public init(
        sessions: [WorkSession],
        lastRun: RunRecord? = nil,
        mode: MainSwitch,
        sleepsIn: TimeInterval?,
        timerRemaining: TimeInterval?,
        graceMinutes: Int,
        isPaused: Bool = false,
        isHolding: Bool = true,
        holdStarted: Date? = nil,
        now: Date,
        format: RunReportFormat
    ) {
        let running = sessions.filter { $0.state != .finished }
        let isWorking = running.contains { $0.isWorking }
        let sleepsAsUsual = isPaused || (!isHolding && (mode == .on || isWorking))
        modeExplanation = mode == .automatic && !sleepsAsUsual
            ? String(localized: "Stays awake with the lid closed while work runs.")
            : nil
        sentence = Self.sentence(
            isWorking: isWorking,
            hasRunning: !running.isEmpty,
            mode: mode,
            sleepsIn: sleepsIn,
            timerRemaining: timerRemaining,
            graceMinutes: graceMinutes,
            isPaused: sleepsAsUsual
        )
        guard let firstSession = running.map(\.startedAt).min() else {
            mac = nil
            ticks = []
            moreCount = 0
            if let last = Self.lastFinished(sessions: sessions, lastRun: lastRun) {
                range = String(localized: "Last run ended \(format.time(last.end))")
                let duration = max(last.end.timeIntervalSince(last.start), 0)
                lanes = [Lane(
                    id: last.id,
                    name: last.name,
                    detail: last.detail,
                    status: String(localized: "Done · \(DurationFormat.remaining(Int(duration.rounded())))"),
                    tone: .done,
                    // A finished run has no now: the bar takes the middle of the track, as in the mock.
                    start: 0.065,
                    end: 0.64
                )]
            } else {
                range = nil
                lanes = []
            }
            return
        }

        // In On the Mac can have been held awake long before the first session still running.
        let earliest = min(firstSession, holdStarted ?? firstSession)
        let axisStart = Self.axisStart(earliest: earliest, now: now, calendar: format.calendar)
        let position = { (time: Date) -> Double in
            let span = now.timeIntervalSince(axisStart)
            guard span > 0 else { return Self.nowPosition }
            return min(max(time.timeIntervalSince(axisStart) / span, 0), 1) * Self.nowPosition
        }
        let ordered = Self.ordered(running)
        lanes = ordered.prefix(Self.maxLanes).map { session in
            let tone = Self.tone(of: session)
            let end = tone == .waiting ? position(max(session.changedAt, session.startedAt)) : Self.nowPosition
            return Lane(
                id: session.id,
                name: Self.name(of: session),
                detail: Self.detail(of: session),
                status: Self.status(of: session, tone: tone, now: now),
                tone: tone,
                start: position(session.startedAt),
                end: end
            )
        }
        moreCount = max(ordered.count - Self.maxLanes, 0)
        range = String(localized: "\(format.time(axisStart)) – now")
        let awake = max(now.timeIntervalSince(earliest), 0)
        mac = MacLane(
            status: String(localized: "Awake \(DurationFormat.remaining(Int(awake.rounded())))"),
            start: position(earliest),
            ending: Self.ending(mode: mode, isWorking: isWorking, sleepsIn: sleepsIn, timerRemaining: timerRemaining, isPaused: sleepsAsUsual)
        )
        ticks = Self.ticks(start: axisStart, now: now, format: format)
    }

    /// Waiting sessions first, longest waiting first, then the rest by start time.
    static func ordered(_ sessions: [WorkSession]) -> [WorkSession] {
        sessions.enumerated().sorted { first, second in
            let a = first.element
            let b = second.element
            let aWaits = a.state == .waiting
            let bWaits = b.state == .waiting
            if aWaits != bWaits { return aWaits }
            if aWaits, a.changedAt != b.changedAt { return a.changedAt < b.changedAt }
            if a.startedAt != b.startedAt { return a.startedAt < b.startedAt }
            return first.offset < second.offset
        }.map(\.element)
    }

    static func tone(of session: WorkSession) -> Lane.Tone {
        switch (session.kind, session.state) {
        case (_, .finished): return .done
        case (_, .waiting): return .waiting
        case (.agent, .working), (.namedRun, .working): return .working
        case (.build, .working), (.sleepAssertion, .working): return .neutral
        }
    }

    /// A build is named "Build" with what it runs as its detail; everything else by its own name.
    static func name(of session: WorkSession) -> String {
        session.kind == .build && session.subject != nil ? String(localized: "Build") : session.name
    }

    static func detail(of session: WorkSession) -> String? {
        if session.kind == .build, let subject = session.subject {
            return subject
        }
        return folderName(session.projectFolder)
    }

    private static func folderName(_ path: String?) -> String? {
        guard let path else { return nil }
        let name = URL(fileURLWithPath: path).lastPathComponent
        return name.isEmpty || name == "/" ? nil : name
    }

    private static func status(of session: WorkSession, tone: Lane.Tone, now: Date) -> String {
        let since = tone == .waiting ? max(session.changedAt, session.startedAt) : session.startedAt
        let duration = DurationFormat.remaining(Int(max(now.timeIntervalSince(since), 0).rounded()))
        switch (tone, session.kind) {
        case (.waiting, _): return String(localized: "Waiting · \(duration)")
        case (_, .build) where session.subject != nil: return String(localized: "High load · \(duration)")
        case (_, .sleepAssertion): return String(localized: "Prevents sleep · \(duration)")
        case (.neutral, _): return String(localized: "Running · \(duration)")
        default: return String(localized: "Working · \(duration)")
        }
    }

    private static func ending(
        mode: MainSwitch,
        isWorking: Bool,
        sleepsIn: TimeInterval?,
        timerRemaining: TimeInterval?,
        isPaused: Bool
    ) -> MacLane.Ending {
        if isPaused { return .asUsual }
        switch mode {
        case .off: return .asUsual
        // Only waiting agents and the grace period over: closing the lid sleeps now.
        case .automatic: return isWorking || sleepsIn != nil ? .sleeps : .asUsual
        case .on: return timerRemaining == nil ? .staysAwake : .sleeps
        }
    }

    /// The earliest start rounded down to a round clock time, so the first label reads well.
    static func axisStart(earliest: Date, now: Date, calendar: Calendar) -> Date {
        let span = now.timeIntervalSince(earliest)
        let step: TimeInterval = span < 20 * 60 ? 5 * 60 : span < 3 * 3600 ? 10 * 60 : 30 * 60
        let dayStart = calendar.startOfDay(for: earliest)
        let offset = earliest.timeIntervalSince(dayStart)
        return dayStart.addingTimeInterval((offset / step).rounded(.down) * step)
    }

    /// The axis start and one or two round clock times after it, short of the "now" label.
    static func ticks(start: Date, now: Date, format: RunReportFormat) -> [Tick] {
        let span = now.timeIntervalSince(start)
        guard span > 0 else { return [] }
        var ticks = [Tick(position: 0, label: format.time(start))]
        let steps = [5, 10, 15, 20, 30, 60, 120, 180, 360, 720].map { TimeInterval($0 * 60) }
        guard let step = steps.first(where: { span / $0 <= 2.5 }) else { return ticks }
        var time = start.addingTimeInterval(step)
        while time < now {
            let position = time.timeIntervalSince(start) / span * nowPosition
            // Labels closer than this to the start or to now would run into theirs.
            if position >= 0.3, position <= nowPosition - 0.25 {
                ticks.append(Tick(position: position, label: format.time(time)))
            }
            time.addTimeInterval(step)
        }
        return ticks
    }

    private struct Finished {
        let id: String
        let name: String
        let detail: String?
        let start: Date
        let end: Date
    }

    /// The session that ended last, from the registry, else the newest run's last lane.
    private static func lastFinished(sessions: [WorkSession], lastRun: RunRecord?) -> Finished? {
        if let session = sessions.filter({ $0.state == .finished }).max(by: { $0.changedAt < $1.changedAt }) {
            return Finished(
                id: session.id,
                name: name(of: session),
                detail: detail(of: session),
                start: session.startedAt,
                end: session.changedAt
            )
        }
        guard let run = lastRun, let runEnd = run.endedAt else { return nil }
        let lanes = run.lanes.compactMap { lane -> Finished? in
            guard let first = lane.segments.first else { return nil }
            let end = lane.segments.compactMap(\.end).max() ?? runEnd
            // The run stores the project as a folder name already, and a build as "Build · swift-frontend".
            return Finished(id: lane.id, name: lane.name, detail: lane.project, start: first.start, end: min(end, runEnd))
        }
        return lanes.max { $0.end < $1.end }
    }

    static func sentence(
        isWorking: Bool,
        hasRunning: Bool = false,
        mode: MainSwitch,
        sleepsIn: TimeInterval?,
        timerRemaining: TimeInterval?,
        graceMinutes: Int,
        isPaused: Bool = false
    ) -> String {
        if isPaused, mode != .off {
            return String(localized: "Closing the lid puts the Mac to sleep.")
        }
        switch mode {
        case .off:
            return String(localized: "Closing the lid puts the Mac to sleep.")
        case .on:
            guard let timerRemaining else {
                return String(localized: "Stays awake until you turn it off.")
            }
            return String(localized: "Sleeps in \(DurationFormat.remaining(Int(timerRemaining.rounded(.up)))), when the timer runs out.")
        case .automatic:
            if let sleepsIn {
                return String(localized: "Sleeps in \(DurationFormat.remaining(Int(sleepsIn.rounded(.up)))).")
            }
            if isWorking {
                return String(localized: "Sleeps \(DurationFormat.minutes(graceMinutes)) after the last session ends.")
            }
            // Agents that wait count as idle.
            if hasRunning {
                return String(localized: "Closing the lid now puts the Mac to sleep.")
            }
            return String(localized: "When an agent or build starts, it appears here. Closing the lid now puts the Mac to sleep.")
        }
    }
}

/// The two lines at the top of the menu bar window: what runs, then the power state.
public enum PopoverStatus {
    /// "Waiting for you", "2 agents working", "Nothing running".
    public static func title(sessions: [WorkSession]) -> String {
        let running = sessions.filter { $0.state != .finished }
        if running.contains(where: { $0.state == .waiting }) {
            return String(localized: "Waiting for you")
        }
        let agents = running.filter { $0.kind == .agent && $0.isWorking }.count
        if agents > 0 {
            return String(localized: "\(agents) agents working")
        }
        let jobs = running.filter(\.isWorking).count
        if jobs > 0 {
            return String(localized: "\(jobs) jobs running")
        }
        return String(localized: "Nothing running")
    }

    /// "Lid open, on battery · 64 % · 36 °C". The lid is left out on a Mac without one, the
    /// battery on a Mac without a battery, and the temperature when it cannot be read.
    /// - Parameter lidClosed: nil on a Mac without a lid.
    public static func power(lidClosed: Bool?, reading: PowerReading, celsius: Double?, isPaused: Bool) -> String {
        var first: String
        switch (lidClosed, reading.source) {
        case (true?, .battery): first = String(localized: "Lid closed, on battery")
        case (true?, _): first = String(localized: "Lid closed, on power")
        case (false?, .battery): first = String(localized: "Lid open, on battery")
        case (false?, _): first = String(localized: "Lid open, on power")
        case (nil, .battery): first = String(localized: "On battery")
        case (nil, _): first = String(localized: "On power")
        }
        if isPaused {
            first = String(localized: "\(first), paused")
        }
        var parts = [first]
        if case .percent(let percent) = reading.battery {
            parts.append(DurationFormat.percent(percent))
        }
        if let celsius {
            parts.append(DurationFormat.celsius(Int(celsius.rounded())))
        }
        return parts.joined(separator: " · ")
    }
}

/// The menu bar icon's state: a closed laptop seen side-on.
public enum MenuBarGlyph: Equatable, CaseIterable {
    /// Off: the outline, dimmed.
    case off
    /// Automatic with nothing running: the outline.
    case idle
    /// Automatic while work runs: filled, with a short dash above.
    case working
    /// An agent waits for the user: filled, with an accent dot.
    case waiting
    /// On: filled, with no mark.
    case on

    public init(mode: MainSwitch, sessions: [WorkSession]) {
        let running = sessions.filter { $0.state != .finished }
        switch mode {
        case .off:
            self = .off
        case .on:
            self = running.contains { $0.state == .waiting } ? .waiting : .on
        case .automatic:
            if running.contains(where: { $0.state == .waiting }) {
                self = .waiting
            } else if running.contains(where: \.isWorking) {
                self = .working
            } else {
                self = .idle
            }
        }
    }

    /// What VoiceOver reads for the icon.
    public var accessibilityLabel: String {
        switch self {
        case .off: return String(localized: "Dead Awake: Off")
        case .idle: return String(localized: "Dead Awake: Automatic, nothing running")
        case .working: return String(localized: "Dead Awake: Automatic, work running")
        case .waiting: return String(localized: "Dead Awake: an agent is waiting for you")
        case .on: return String(localized: "Dead Awake: On")
        }
    }
}
