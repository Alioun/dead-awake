import Combine
import Foundation
import LidAwakeShared

/// Records each hold of the Mac as a run for the run report. It takes the events the app logs: a
/// hold starts at `modeOn` and ends at `modeOff`. In between it follows the lid and the sessions
/// and reads the battery and its temperature each minute. A run during which the lid never
/// closed is dropped when it ends.
@MainActor
public final class RunRecorder: ActivityLogging, ObservableObject {
    /// Finished runs kept; older ones make room for newer.
    public static let capacity = 60
    /// A run holds about 12 hours of minute samples; beyond that every other sample goes.
    static let sampleLimit = 720
    static let eventLimit = 500
    static let laneLimit = 100
    /// A stop reported this close to now happened now, so the battery read now belongs to the run.
    static let recentStop: TimeInterval = 90

    /// Finished runs, newest first.
    @Published public private(set) var runs: [RunRecord]
    /// The run of the hold going on now.
    @Published public private(set) var current: RunRecord?

    private let store: RunStore?
    private let registry: SessionRegistry
    private let lidMonitor: LidMonitoring
    private let lidState: LidStateReading
    private let powerSource: PowerSourceReading
    private let batteryTemperature: BatteryTemperatureReading
    private let sampleSleep: () async throws -> Void
    private let now: () -> Date
    private var sampling: Task<Void, Never>?
    private var subscription: AnyCancellable?

    /// Reads the stored runs. A run left open by an app that quit or crashed ends where its record
    /// ends. A nil `store` writes nothing.
    public init(
        store: RunStore? = RunStore(),
        registry: SessionRegistry,
        lidMonitor: LidMonitoring = IOKitLidMonitor(),
        lidState: LidStateReading = IOKitLidState(),
        powerSource: PowerSourceReading = IOKitPowerSource(),
        batteryTemperature: BatteryTemperatureReading = IOKitBatteryTemperature(),
        sampleSleep: @escaping () async throws -> Void = { try await Task.sleep(nanoseconds: 60_000_000_000) },
        now: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.registry = registry
        self.lidMonitor = lidMonitor
        self.lidState = lidState
        self.powerSource = powerSource
        self.batteryTemperature = batteryTemperature
        self.sampleSleep = sampleSleep
        self.now = now
        var runs = store?.readRuns() ?? []
        if let store {
            store.removeOldActivityLog()
            if let leftover = store.readCurrent() {
                let ended = Self.closed(leftover, stop: nil, at: Self.lastTime(of: leftover))
                if ended.lidClosedAt != nil {
                    runs = Self.inserting(ended, into: runs)
                    store.writeRuns(runs)
                }
                store.writeCurrent(nil)
            }
        }
        self.runs = runs
    }

    public func start() {
        lidMonitor.start { [weak self] closed in
            self?.lidChanged(closed: closed)
        }
        subscription = registry.$sessions.sink { [weak self] sessions in
            self?.sessionsChanged(sessions)
        }
    }

    public func record(_ event: ActivityEvent, at time: Date?) {
        let entry = ActivityEntry(time: time ?? now(), event: event)
        switch event {
        case .modeOn(let mode), .modeOnBySchedule(let mode):
            if current != nil {
                finish(stop: nil, at: entry.time)
            }
            begin(mode: mode, with: entry)
        case .modeOff(let mode, let reason):
            guard current != nil else { return }
            append(entry)
            finish(stop: RunStop(mode: mode, reason: reason, time: entry.time), at: entry.time)
        default:
            guard current != nil else { return }
            append(entry)
            saveCurrent()
        }
    }

    // MARK: - The running run

    private func begin(mode: MainSwitch, with entry: ActivityEntry) {
        var run = RunRecord(mode: mode, startedAt: entry.time, events: [entry])
        if lidState.isClosed() {
            run.lid = [RunRecord.LidChange(time: entry.time, closed: true)]
        }
        current = run
        sessionsChanged(registry.sessions)
        takeSample()
        sampling?.cancel()
        sampling = Task { [weak self, sampleSleep] in
            while true {
                do {
                    try await sampleSleep()
                } catch {
                    return
                }
                guard !Task.isCancelled, let self else { return }
                self.takeSample()
            }
        }
    }

    private func finish(stop: RunStop?, at time: Date) {
        sampling?.cancel()
        sampling = nil
        // A stop found after the Mac woke happened before it slept; a reading now would describe
        // the wake, not the run. A sleep or wake recorded at or after the stop says so even when
        // the report came within seconds. The closing reading carries the stop's time, so
        // trimming at the end keeps it.
        let sleptSinceStop = current?.events.contains { entry in
            entry.time >= time && [.sleep, .wake, .scheduledWake].contains(entry.event)
        } ?? false
        if !sleptSinceStop, abs(now().timeIntervalSince(time)) < Self.recentStop {
            takeSample(at: min(time, now()), save: false)
        }
        guard let run = current else { return }
        current = nil
        store?.writeCurrent(nil)
        let ended = Self.closed(run, stop: stop, at: time)
        guard ended.lidClosedAt != nil else { return }
        runs = Self.inserting(ended, into: runs)
        store?.writeRuns(runs)
    }

    private func append(_ entry: ActivityEntry) {
        guard var run = current else { return }
        // A reason the helper still reports after an earlier report could not clear it.
        guard !run.events.contains(entry) else { return }
        // Events reported late, such as a stop found after the Mac woke, go where they happened.
        let index = run.events.lastIndex { $0.time <= entry.time }.map { $0 + 1 } ?? 0
        run.events.insert(entry, at: index)
        if run.events.count > Self.eventLimit {
            run.events.removeFirst(run.events.count - Self.eventLimit)
        }
        current = run
    }

    private func lidChanged(closed: Bool) {
        guard var run = current, run.lid.last?.closed != closed else { return }
        run.lid.append(RunRecord.LidChange(time: now(), closed: closed))
        current = run
        takeSample()
    }

    private func sessionsChanged(_ sessions: [WorkSession]) {
        guard var run = current else { return }
        let time = now()
        for session in sessions {
            let index = run.lanes.firstIndex { $0.id == session.id }
            let state: RunRecord.Segment.State
            switch session.state {
            case .working: state = .working
            case .waiting: state = .waiting
            case .finished:
                if let index {
                    Self.closeOpenSegment(of: &run.lanes[index], at: max(session.changedAt, run.startedAt))
                }
                continue
            }
            let start = max(session.changedAt, run.startedAt)
            if let index {
                run.lanes[index].name = Self.laneName(of: session)
                run.lanes[index].project = Self.project(of: session) ?? run.lanes[index].project
                if let last = run.lanes[index].segments.last, last.end == nil, last.state == state {
                    continue
                }
                Self.closeOpenSegment(of: &run.lanes[index], at: start)
                let segmentStart = max(start, run.lanes[index].segments.last?.end ?? start)
                run.lanes[index].segments.append(RunRecord.Segment(state: state, start: segmentStart))
            } else if run.lanes.count < Self.laneLimit {
                run.lanes.append(RunRecord.Lane(
                    id: session.id,
                    kind: session.kind,
                    name: Self.laneName(of: session),
                    project: Self.project(of: session),
                    segments: [RunRecord.Segment(state: state, start: start)]
                ))
            }
        }
        let present = Set(sessions.map(\.id))
        for index in run.lanes.indices where !present.contains(run.lanes[index].id) {
            Self.closeOpenSegment(of: &run.lanes[index], at: time)
        }
        guard run != current else { return }
        current = run
        saveCurrent()
    }

    private func takeSample(at sampleTime: Date? = nil, save: Bool = true) {
        guard var run = current else { return }
        let reading = powerSource.read()
        let percent: Int?
        if case .percent(let value) = reading.battery {
            percent = value
        } else {
            percent = nil
        }
        let onBattery: Bool?
        switch reading.source {
        case .battery: onBattery = true
        case .ac: onBattery = false
        case .unknown: onBattery = nil
        }
        let time = sampleTime ?? now()
        let celsius = batteryTemperature.celsius()
        run.samples.append(RunRecord.Sample(time: time, batteryPercent: percent, celsius: celsius, onBattery: onBattery))
        if let celsius, celsius > (run.peak?.celsius ?? -.infinity) {
            run.peak = RunRecord.Peak(time: time, celsius: celsius)
        }
        if run.samples.count > Self.sampleLimit {
            run.samples = Self.thinned(run.samples)
        }
        current = run
        if save {
            saveCurrent()
        }
    }

    private func saveCurrent() {
        store?.writeCurrent(current)
    }

    // MARK: - Helpers

    /// A build is named by what it ran, such as "Build · swift-frontend", since its live name
    /// says it is running.
    static func laneName(of session: WorkSession) -> String {
        guard session.kind == .build, let subject = session.subject else { return session.name }
        return String(localized: "Build · \(subject)")
    }

    private static func project(of session: WorkSession) -> String? {
        guard let folder = session.projectFolder else { return nil }
        let name = URL(fileURLWithPath: folder).lastPathComponent
        return name.isEmpty || name == "/" ? nil : name
    }

    private static func closeOpenSegment(of lane: inout RunRecord.Lane, at time: Date) {
        guard let last = lane.segments.indices.last, lane.segments[last].end == nil else { return }
        lane.segments[last].end = max(time, lane.segments[last].start)
    }

    /// Every other sample, always with the first and the last.
    static func thinned(_ samples: [RunRecord.Sample]) -> [RunRecord.Sample] {
        guard let last = samples.last else { return samples }
        var kept = samples.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
        if kept.last != last {
            kept.append(last)
        }
        return kept
    }

    /// The run ended at `time`: what started later is dropped and what still went on ends there.
    static func closed(_ run: RunRecord, stop: RunStop?, at time: Date) -> RunRecord {
        var run = run
        let end = max(time, run.startedAt)
        run.endedAt = end
        run.stop = stop
        run.samples.removeAll { $0.time > end }
        run.lid.removeAll { $0.time > end }
        run.events.removeAll { $0.time > end }
        if let peak = run.peak, peak.time > end {
            run.peak = run.samples
                .compactMap { sample in sample.celsius.map { RunRecord.Peak(time: sample.time, celsius: $0) } }
                .max { $0.celsius < $1.celsius }
        }
        run.lanes = run.lanes.compactMap { lane in
            var lane = lane
            lane.segments = lane.segments.compactMap { segment in
                guard segment.start <= end else { return nil }
                var segment = segment
                segment.end = min(segment.end ?? end, end)
                return segment
            }
            return lane.segments.isEmpty ? nil : lane
        }
        return run
    }

    /// The latest moment a run left open has a record of.
    static func lastTime(of run: RunRecord) -> Date {
        let times = run.samples.map(\.time)
            + run.lid.map(\.time)
            + run.events.map(\.time)
            + run.lanes.flatMap { $0.segments.flatMap { [$0.start, $0.end].compactMap { $0 } } }
        return times.max().map { max($0, run.startedAt) } ?? run.startedAt
    }

    static func inserting(_ run: RunRecord, into runs: [RunRecord]) -> [RunRecord] {
        var list = runs
        let index = list.firstIndex { $0.startedAt < run.startedAt } ?? list.endIndex
        list.insert(run, at: index)
        if list.count > capacity {
            list.removeLast(list.count - capacity)
        }
        return list
    }
}
