import Foundation
import LidAwakeShared

/// How a run ended, in the words of the run report.
public enum RunEnding: Equatable {
    case running
    case workDone
    /// "Sleep now" on an alert.
    case sleepNow
    case lowBattery(percent: Int?)
    case batteryHot(celsius: Int)
    case thermal
    /// The battery, the thermal state or the power source could not be read.
    case unreadable
    case timerCap
    case user
    case error
    /// The app quit, crashed or stopped renewing before the hold ended.
    case interrupted

    public init(_ run: RunRecord) {
        guard !run.isRunning else {
            self = .running
            return
        }
        guard let reason = run.stop?.reason else {
            self = .interrupted
            return
        }
        switch reason {
        case .user: self = .user
        case .workDone: self = .workDone
        case .sleepNow: self = .sleepNow
        case .error: self = .error
        case .previousSession: self = .interrupted
        case .batteryHot(let celsius): self = .batteryHot(celsius: celsius)
        case .stopped(let stop, let battery, _, _):
            switch stop {
            case .idle: self = .workDone
            case .timer: self = .timerCap
            case .battery: self = .lowBattery(percent: battery)
            case .thermal: self = .thermal
            case .batteryUnreadable, .thermalUnreadable, .powerUnreadable: self = .unreadable
            case .leaseExpired: self = .interrupted
            }
        }
    }

    /// The "Ended" fact.
    public var label: String {
        switch self {
        case .running: return String(localized: "Running")
        case .workDone: return String(localized: "Work done")
        case .sleepNow: return String(localized: "Sleep now")
        case .lowBattery: return String(localized: "Low battery")
        case .batteryHot: return String(localized: "Battery hot")
        case .thermal: return String(localized: "Mac too warm")
        case .unreadable: return String(localized: "Reading failed")
        case .timerCap: return String(localized: "Timer cap")
        case .user: return String(localized: "Turned off")
        case .error: return String(localized: "Error")
        case .interrupted: return String(localized: "Interrupted")
        }
    }

    /// A protection, the timer cap, an error or a quit stopped the run before the work ended; the
    /// list says so in place of the times.
    public var stoppedText: String? {
        switch self {
        case .running, .workDone, .sleepNow, .user:
            return nil
        case .lowBattery(let percent?):
            return String(localized: "Stopped: battery at \(DurationFormat.percent(percent))")
        case .lowBattery(nil):
            return String(localized: "Stopped: low battery")
        case .batteryHot(let celsius):
            return String(localized: "Stopped: battery at \(DurationFormat.celsius(celsius))")
        case .thermal:
            return String(localized: "Stopped: Mac too warm")
        case .unreadable:
            return String(localized: "Stopped: a reading failed")
        case .timerCap:
            return String(localized: "Stopped: timer cap")
        case .error:
            return String(localized: "Stopped: error")
        case .interrupted:
            return String(localized: "Stopped: Dead Awake quit")
        }
    }

    /// Why the run ended, said after "slept at 23:46" or "ended at 23:46".
    var clause: String {
        switch self {
        case .running: return ""
        case .workDone: return String(localized: "after all work finished")
        case .sleepNow: return String(localized: "after Sleep now")
        case .lowBattery(let percent?): return String(localized: "when the battery reached \(DurationFormat.percent(percent))")
        case .lowBattery(nil): return String(localized: "on low battery")
        case .batteryHot(let celsius): return String(localized: "when the battery reached \(DurationFormat.celsius(celsius))")
        case .thermal: return String(localized: "because the Mac got too warm")
        case .unreadable: return String(localized: "because a reading failed")
        case .timerCap: return String(localized: "when the timer cap ran out")
        case .user: return String(localized: "after you turned it off")
        case .error: return String(localized: "after an error")
        case .interrupted: return String(localized: "when Dead Awake quit")
        }
    }
}

/// Words the run report shows for times and days, in one calendar and locale.
public struct RunReportFormat {
    public let calendar: Calendar
    public let locale: Locale

    public init(calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) {
        self.calendar = calendar
        self.locale = locale
    }

    public func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// "Today", "Tonight", "Last night", "Yesterday", a weekday within the week, then a date.
    public func title(of run: RunRecord, now: Date) -> String {
        let start = run.startedAt
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: now)).day ?? 0
        let hour = calendar.component(.hour, from: start)
        switch days {
        case ..<1:
            if hour < 5 { return String(localized: "Last night") }
            return hour >= 18 ? String(localized: "Tonight") : String(localized: "Today")
        case 1:
            return hour >= 18 ? String(localized: "Last night") : String(localized: "Yesterday")
        case 2..<7:
            return formatted(start, template: "EEEE")
        default:
            let sameYear = calendar.component(.year, from: start) == calendar.component(.year, from: now)
            return formatted(start, template: sameYear ? "EEEEdMMMM" : "dMMMMy")
        }
    }

    func isThisWeek(_ run: RunRecord, now: Date) -> Bool {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: run.startedAt), to: calendar.startOfDay(for: now)).day ?? 0
        return days < 7
    }

    private func formatted(_ date: Date, template: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}

/// A run in the sidebar.
public struct RunListItem: Identifiable, Equatable {
    public let id: UUID
    public let title: String
    /// "22:02 – 23:46 · 3 sessions", or what stopped the run.
    public let subtitle: String

    public init(run: RunRecord, now: Date, format: RunReportFormat) {
        id = run.id
        title = format.title(of: run, now: now)
        if let stopped = RunEnding(run).stoppedText {
            subtitle = stopped
        } else {
            let range = RunReport.range(of: run, format: format)
            subtitle = String(localized: "\(range) · \(RunReport.sessionCount(run.lanes.count))")
        }
    }
}

public struct RunListSection: Identifiable, Equatable {
    public enum Kind: Equatable {
        case thisWeek
        case earlier
    }

    public let kind: Kind
    public let items: [RunListItem]

    public var id: Kind { kind }

    public var title: String {
        switch kind {
        case .thisWeek: return String(localized: "This week")
        case .earlier: return String(localized: "Earlier")
        }
    }

    /// The running run first, then the finished ones newest first, split at a week ago.
    public static func list(current: RunRecord?, runs: [RunRecord], now: Date, format: RunReportFormat) -> [RunListSection] {
        let all = (current.map { [$0] } ?? []) + runs
        var thisWeek: [RunListItem] = []
        var earlier: [RunListItem] = []
        for run in all {
            let item = RunListItem(run: run, now: now, format: format)
            if format.isThisWeek(run, now: now) {
                thisWeek.append(item)
            } else {
                earlier.append(item)
            }
        }
        return [
            RunListSection(kind: .thisWeek, items: thisWeek),
            RunListSection(kind: .earlier, items: earlier),
        ].filter { !$0.items.isEmpty }
    }
}

/// The detail pane of one run: the heading, the facts, the lanes on a time axis, the battery line
/// and the raw log. Positions are fractions of the axis, from 0 at its start to 1 at its end.
public struct RunReport: Equatable {
    public struct Fact: Equatable {
        public let label: String
        public let value: String
    }

    public struct LaneRow: Identifiable, Equatable {
        public enum Tone: Equatable {
            /// An agent or a named run: accent bars.
            case agent
            /// A build or another program: grey bars.
            case neutral
        }

        public struct Bar: Equatable {
            public let start: Double
            public let end: Double
            public let waiting: Bool
        }

        public let id: String
        public let title: String
        /// "1 h 15 min · waited 8 min".
        public let detail: String
        public let tone: Tone
        public let bars: [Bar]
    }

    /// The Mac's own lane: awake from the start to `awakeEnd` except for `naps`, then asleep to the
    /// end of the axis when the lid was closed at the end.
    public struct MacLane: Equatable {
        public struct Nap: Equatable {
            public let start: Double
            public let end: Double
        }

        public let detail: String
        public let awakeEnd: Double
        public let sleeps: Bool
        /// Stretches the Mac slept while the run went on, such as a pause on battery.
        public let naps: [Nap]
    }

    public struct Tick: Equatable {
        public let position: Double
        public let label: String
    }

    public struct BatteryChart: Equatable {
        public struct Point: Equatable {
            public let position: Double
            /// 0 at the lowest level drawn, 1 at the highest.
            public let level: Double
        }

        /// "95% → 64% · peak 41 °C at 23:20".
        public let summary: String
        public let points: [Point]
        /// Where the temperature peaked, on the battery line.
        public let peak: Point?
    }

    public struct LogLine: Equatable {
        public let time: String
        public let text: String
    }

    public let title: String
    public let sentence: String
    public let facts: [Fact]
    public let lanes: [LaneRow]
    public let mac: MacLane
    public let ticks: [Tick]
    public let battery: BatteryChart
    public let log: [LogLine]

    public init(run: RunRecord, now: Date, format: RunReportFormat) {
        let ending = RunEnding(run)
        let end = run.endedAt ?? max(now, run.startedAt)
        let duration = end.timeIntervalSince(run.startedAt)
        // A run that ended with the lid closed shows a stretch of sleep after it.
        let sleeps = !run.isRunning && run.lidClosedAtEnd
        let axisEnd = end.addingTimeInterval(sleeps ? max(duration * 0.13, 120) : 0)
        let axis = Axis(start: run.startedAt, end: axisEnd)

        title = format.title(of: run, now: now)
        sentence = Self.sentence(run: run, ending: ending, end: end, format: format)
        let naps = Self.naps(of: run, end: end)
        let asleep = naps.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
        facts = Self.facts(run: run, ending: ending, awake: max(duration - asleep, 0))
        lanes = run.lanes
            .sorted { ($0.segments.first?.start ?? .distantPast) < ($1.segments.first?.start ?? .distantPast) }
            .map { Self.laneRow($0, axis: axis, end: end) }
        let range = String(localized: "\(format.time(run.startedAt)) – \(format.time(end))")
        let macDetail: String
        if run.isRunning {
            macDetail = String(localized: "Awake since \(format.time(run.startedAt))")
        } else if sleeps {
            macDetail = String(localized: "Awake \(range), then asleep")
        } else {
            macDetail = String(localized: "Awake \(range)")
        }
        // Time asleep during the run is named, since the line alone shows it only as a gap.
        let napText = asleep >= 60
            ? " · " + String(localized: "slept \(DurationFormat.remaining(Int(asleep.rounded()))) in between")
            : ""
        mac = MacLane(
            detail: macDetail + napText,
            awakeEnd: axis.position(end),
            sleeps: sleeps,
            naps: naps.map { MacLane.Nap(start: axis.position($0.start), end: axis.position($0.end)) }
        )
        ticks = Self.ticks(axis: axis, format: format)
        battery = Self.battery(run: run, axis: axis, format: format)
        log = Self.log(run: run, end: end, format: format)
    }

    // MARK: - Parts

    static func range(of run: RunRecord, format: RunReportFormat) -> String {
        guard let end = run.endedAt else {
            return String(localized: "\(format.time(run.startedAt)) – now")
        }
        return String(localized: "\(format.time(run.startedAt)) – \(format.time(end))")
    }

    static func sessionCount(_ count: Int) -> String {
        String(localized: "\(count) sessions")
    }

    private static func sentence(run: RunRecord, ending: RunEnding, end: Date, format: RunReportFormat) -> String {
        var parts: [String] = []
        if let closed = run.lidClosedAt {
            parts.append(String(localized: "Lid closed \(format.time(closed))"))
            let power = run.samples.first { $0.time >= closed && $0.onBattery != nil }?.onBattery
                ?? run.samples.last { $0.onBattery != nil }?.onBattery
            switch power {
            case true?: parts.append(String(localized: "on battery"))
            case false?: parts.append(String(localized: "on power"))
            case nil: break
            }
        } else {
            parts.append(String(localized: "Lid open"))
        }
        if run.isRunning {
            parts.append(String(localized: "awake now"))
        } else {
            let time = format.time(end)
            let phrase = run.lidClosedAtEnd ? String(localized: "slept at \(time)") : String(localized: "ended at \(time)")
            parts.append(String(localized: "\(phrase) \(ending.clause)"))
        }
        return parts.joined(separator: " · ")
    }

    /// From each sleep to the next wake, scheduled or not, within the run. A sleep without a wake
    /// lasts to the end.
    static func naps(of run: RunRecord, end: Date) -> [(start: Date, end: Date)] {
        var naps: [(start: Date, end: Date)] = []
        var asleepSince: Date?
        for entry in run.events.sorted(by: { $0.time < $1.time }) {
            switch entry.event {
            case .sleep where asleepSince == nil:
                asleepSince = max(entry.time, run.startedAt)
            case .wake, .scheduledWake:
                if let start = asleepSince, entry.time > start {
                    naps.append((start, min(entry.time, end)))
                }
                asleepSince = nil
            default:
                break
            }
        }
        if let start = asleepSince, end > start {
            naps.append((start, end))
        }
        return naps.filter { $0.end > $0.start }
    }

    private static func facts(run: RunRecord, ending: RunEnding, awake: TimeInterval) -> [Fact] {
        let percents = run.samples.compactMap(\.batteryPercent)
        let used: String
        if let first = percents.first, let last = percents.last {
            let drop = first - last
            used = drop >= 0 ? DurationFormat.percent(drop) : String(localized: "+\(DurationFormat.percent(-drop))")
        } else {
            used = "–"
        }
        let peak = run.peak.map { DurationFormat.celsius(Int($0.celsius.rounded())) } ?? "–"
        return [
            Fact(label: String(localized: "Awake"), value: DurationFormat.remaining(Int(awake.rounded()))),
            Fact(label: String(localized: "Battery used"), value: used),
            Fact(label: String(localized: "Peak temperature"), value: peak),
            Fact(label: String(localized: "Ended"), value: ending.label),
        ]
    }

    private static func laneRow(_ lane: RunRecord.Lane, axis: Axis, end: Date) -> LaneRow {
        var worked: TimeInterval = 0
        var waited: TimeInterval = 0
        var bars: [LaneRow.Bar] = []
        for segment in lane.segments {
            let segmentEnd = segment.end ?? end
            let length = max(segmentEnd.timeIntervalSince(segment.start), 0)
            switch segment.state {
            case .working: worked += length
            case .waiting: waited += length
            }
            bars.append(LaneRow.Bar(
                start: axis.position(segment.start),
                end: axis.position(segmentEnd),
                waiting: segment.state == .waiting
            ))
        }
        var details: [String] = []
        if worked > 0 || waited == 0 {
            details.append(DurationFormat.remaining(Int(worked.rounded())))
        }
        if waited > 0 {
            details.append(String(localized: "waited \(DurationFormat.remaining(Int(waited.rounded())))"))
        }
        let title = lane.project.map { String(localized: "\(lane.name) · \($0)") } ?? lane.name
        let tone: LaneRow.Tone = lane.kind == .agent || lane.kind == .namedRun ? .agent : .neutral
        return LaneRow(id: lane.id, title: title, detail: details.joined(separator: " · "), tone: tone, bars: bars)
    }

    /// Steps of whole minutes that give two to five labels across the axis, on round clock times.
    private static func ticks(axis: Axis, format: RunReportFormat) -> [Tick] {
        let span = axis.end.timeIntervalSince(axis.start)
        guard span > 0 else { return [] }
        let steps = [5, 10, 15, 30, 60, 120, 180, 360, 720].map { TimeInterval($0 * 60) }
        let step = steps.first { span / $0 <= 4 } ?? steps.last!
        let calendar = format.calendar
        let dayStart = calendar.startOfDay(for: axis.start)
        let offset = axis.start.timeIntervalSince(dayStart)
        var time = dayStart.addingTimeInterval((offset / step).rounded(.down) * step)
        var ticks: [Tick] = []
        while time <= axis.end {
            let position = axis.position(time)
            // A label that starts past nine tenths of the axis would run off its end.
            if time >= axis.start.addingTimeInterval(-step / 4), position <= 0.9 {
                ticks.append(Tick(position: max(position, 0), label: format.time(time)))
            }
            time.addTimeInterval(step)
        }
        return ticks
    }

    private static func battery(run: RunRecord, axis: Axis, format: RunReportFormat) -> BatteryChart {
        let readings = run.samples.compactMap { sample in sample.batteryPercent.map { (sample.time, Double($0)) } }
        var parts: [String] = []
        if let first = readings.first, let last = readings.last {
            parts.append(String(localized: "\(DurationFormat.percent(Int(first.1))) → \(DurationFormat.percent(Int(last.1)))"))
        }
        if let peak = run.peak {
            let celsius = DurationFormat.celsius(Int(peak.celsius.rounded()))
            parts.append(String(localized: "peak \(celsius) at \(format.time(peak.time))"))
        }
        let summary = parts.isEmpty ? String(localized: "No readings") : parts.joined(separator: " · ")
        guard readings.count >= 2 else {
            return BatteryChart(summary: summary, points: [], peak: nil)
        }
        // The levels fill the height, with at least 20 points of the scale shown.
        let high = readings.map(\.1).max()!
        let low = min(readings.map(\.1).min()!, high - 20)
        let level = { (value: Double) in (value - low) / (high - low) }
        let points = readings.map { BatteryChart.Point(position: axis.position($0.0), level: level($0.1)) }
        let peak = run.peak.map { peak -> BatteryChart.Point in
            BatteryChart.Point(position: axis.position(peak.time), level: level(Self.value(at: peak.time, in: readings)))
        }
        return BatteryChart(summary: summary, points: points, peak: peak)
    }

    /// The battery level at `time`, read off the line between the samples around it.
    private static func value(at time: Date, in readings: [(Date, Double)]) -> Double {
        guard let after = readings.firstIndex(where: { $0.0 >= time }) else { return readings.last!.1 }
        guard after > 0 else { return readings[after].1 }
        let (t0, v0) = readings[after - 1]
        let (t1, v1) = readings[after]
        let span = t1.timeIntervalSince(t0)
        guard span > 0 else { return v1 }
        return v0 + (v1 - v0) * time.timeIntervalSince(t0) / span
    }

    /// The events, the lid and the sessions' changes in time order. Sessions show by name and
    /// project only, never with what an agent was asked or said.
    private static func log(run: RunRecord, end: Date, format: RunReportFormat) -> [LogLine] {
        var lines: [(Date, Int, String)] = []
        for entry in run.events {
            let row = ActivityRow(entry)
            lines.append((entry.time, lines.count, row.detail.map { "\(row.title) · \($0)" } ?? row.title))
        }
        for change in run.lid {
            lines.append((change.time, lines.count, change.closed ? String(localized: "Lid closed") : String(localized: "Lid opened")))
        }
        for lane in run.lanes {
            for segment in lane.segments {
                let state: WorkSession.State = segment.state == .working ? .working : .waiting
                lines.append((segment.start, lines.count, Self.sessionLine(lane, state)))
            }
            if let last = lane.segments.last?.end, last < end {
                lines.append((last, lines.count, Self.sessionLine(lane, .finished)))
            }
        }
        return lines
            .sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
            .map { LogLine(time: format.time($0.0), text: $0.2) }
    }

    private static func sessionLine(_ lane: RunRecord.Lane, _ state: WorkSession.State) -> String {
        let stateText = SessionLine.stateText(state)
        guard let folder = lane.project else {
            return String(localized: "\(lane.name): \(stateText)")
        }
        return String(localized: "\(lane.name) · \(folder): \(stateText)")
    }
}

private struct Axis {
    let start: Date
    let end: Date

    func position(_ time: Date) -> Double {
        let span = end.timeIntervalSince(start)
        guard span > 0 else { return 0 }
        return min(max(time.timeIntervalSince(start) / span, 0), 1)
    }
}
