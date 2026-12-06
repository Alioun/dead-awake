import LidAwakeShared
import XCTest
@testable import LidAwakeCore

private final class FakeLid: LidMonitoring, LidStateReading {
    var closed = false
    private var handler: ((Bool) -> Void)?

    func start(_ handler: @escaping (Bool) -> Void) {
        self.handler = handler
    }

    func isClosed() -> Bool { closed }

    func change(closed: Bool) {
        self.closed = closed
        handler?(closed)
    }
}

private final class FakePower: PowerSourceReading, BatteryTemperatureReading {
    var reading = PowerReading(battery: .percent(90), source: .battery)
    var temperature: Double? = 35

    func read() -> PowerReading { reading }
    func celsius() -> Double? { temperature }
}

@MainActor
final class RunRecorderTests: XCTestCase {
    private var folder: URL!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    /// How far the recorder's clock moves on each reading, as a real clock does between calls.
    private var step: TimeInterval = 0
    private var registry: SessionRegistry!
    private let lid = FakeLid()
    private let power = FakePower()

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RunRecorderTests-\(UUID().uuidString)")
        registry = SessionRegistry(now: { [unowned self] in clock })
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private var store: RunStore { RunStore(folder: folder) }

    private func makeRecorder() -> RunRecorder {
        let recorder = RunRecorder(
            store: store,
            registry: registry,
            lidMonitor: lid,
            lidState: lid,
            powerSource: power,
            batteryTemperature: power,
            // The tests take samples through lid changes and stops; the timer never fires.
            sampleSleep: { try await Task.sleep(nanoseconds: 3_600_000_000_000) },
            now: { [unowned self] in
                clock += step
                return clock
            }
        )
        recorder.start()
        return recorder
    }

    private func at(_ minutes: Double) -> Date {
        Date(timeIntervalSince1970: 1_800_000_000 + minutes * 60)
    }

    private func advance(to minutes: Double) {
        clock = at(minutes)
    }

    // MARK: Runs

    func testAHoldWithTheLidClosedBecomesARun() {
        let recorder = makeRecorder()
        recorder.record(.modeOn(.automatic))
        XCTAssertNotNil(recorder.current)
        advance(to: 10)
        lid.change(closed: true)
        advance(to: 60)
        recorder.record(.modeOff(.automatic, .workDone(minutes: 5)))

        XCTAssertNil(recorder.current)
        let run = try? XCTUnwrap(recorder.runs.first)
        XCTAssertEqual(recorder.runs.count, 1)
        XCTAssertEqual(run?.startedAt, at(0))
        XCTAssertEqual(run?.endedAt, at(60))
        XCTAssertEqual(run?.lidClosedAt, at(10))
        XCTAssertEqual(run?.stop?.reason, .workDone(minutes: 5))
        XCTAssertEqual(run?.events.map(\.event), [.modeOn(.automatic), .modeOff(.automatic, .workDone(minutes: 5))])
        XCTAssertEqual(store.readRuns(), recorder.runs)
        XCTAssertNil(store.readCurrent())
    }

    func testAHoldThatStartsWithTheLidClosedCountsFromItsStart() {
        lid.closed = true
        let recorder = makeRecorder()
        recorder.record(.modeOn(.on))
        advance(to: 30)
        recorder.record(.modeOff(.on, .user))

        XCTAssertEqual(recorder.runs.first?.lid, [RunRecord.LidChange(time: at(0), closed: true)])
        XCTAssertTrue(recorder.runs.first?.lidClosedAtEnd ?? false)
    }

    func testAHoldWithTheLidOpenThroughoutIsDropped() {
        let recorder = makeRecorder()
        recorder.record(.modeOn(.automatic))
        advance(to: 30)
        recorder.record(.modeOff(.automatic, .user))

        XCTAssertTrue(recorder.runs.isEmpty)
        XCTAssertNil(recorder.current)
        XCTAssertTrue(store.readRuns().isEmpty)
    }

    func testEventsOutsideAHoldAreDropped() {
        let recorder = makeRecorder()
        recorder.record(.wake)
        recorder.record(.modeOff(.automatic, .previousSession))
        XCTAssertNil(recorder.current)
        XCTAssertTrue(recorder.runs.isEmpty)
    }

    func testAStartWithoutAStopEndsTheEarlierRunAsInterrupted() {
        lid.closed = true
        let recorder = makeRecorder()
        recorder.record(.modeOn(.automatic))
        advance(to: 20)
        recorder.record(.modeOn(.on))

        XCTAssertEqual(recorder.runs.count, 1)
        XCTAssertNil(recorder.runs.first?.stop)
        XCTAssertEqual(recorder.runs.first?.endedAt, at(20))
        XCTAssertEqual(RunEnding(recorder.runs[0]), .interrupted)
        XCTAssertEqual(recorder.current?.mode, .on)
    }

    func testOnlyTheNewestSixtyRunsAreKept() {
        lid.closed = true
        let recorder = makeRecorder()
        for index in 0...RunRecorder.capacity {
            advance(to: Double(index * 10))
            recorder.record(.modeOn(.automatic))
            advance(to: Double(index * 10 + 5))
            recorder.record(.modeOff(.automatic, .user))
        }

        XCTAssertEqual(recorder.runs.count, 60)
        XCTAssertEqual(recorder.runs.first?.startedAt, at(600))
        XCTAssertEqual(recorder.runs.last?.startedAt, at(10))
        XCTAssertEqual(store.readRuns().count, 60)
    }

    // MARK: A stop found later

    func testAStopFoundAfterTheWakeEndsTheRunWhenItHappened() {
        let recorder = makeRecorder()
        recorder.record(.modeOn(.automatic))
        advance(to: 5)
        lid.change(closed: true)
        _ = registry.begin(id: "a", kind: .agent, name: "Codex")
        advance(to: 40)
        recorder.record(.sleep)
        // The Mac slept with the lid closed and woke hours later.
        advance(to: 600)
        recorder.record(.wake)
        power.reading = PowerReading(battery: .percent(10), source: .ac)
        recorder.record(.modeOff(.automatic, .stopped(.battery, batteryPercent: 20)), at: at(40))

        let run = recorder.runs.first
        XCTAssertEqual(run?.endedAt, at(40))
        XCTAssertEqual(run?.events.map(\.event), [
            .modeOn(.automatic),
            .sleep,
            .modeOff(.automatic, .stopped(.battery, batteryPercent: 20)),
        ])
        XCTAssertFalse(run?.samples.contains { $0.batteryPercent == 10 } ?? true, "the reading after the wake is left out")
        XCTAssertEqual(run?.lanes.first?.segments.last?.end, at(40))
        XCTAssertEqual(RunEnding(run!), .lowBattery(percent: 20))
    }

    func testTheSameEventIsRecordedOnce() {
        let recorder = makeRecorder()
        recorder.record(.modeOn(.automatic))
        recorder.record(.paused, at: at(1))
        recorder.record(.paused, at: at(1))
        XCTAssertEqual(recorder.current?.events.filter { $0.event == .paused }.count, 1)
    }

    // MARK: Lanes

    func testSessionsBecomeLanesWithTheirWorkingAndWaitingStretches() {
        lid.closed = true
        let recorder = makeRecorder()
        _ = registry.begin(id: "codex", kind: .agent, name: "Codex", projectFolder: "/Users/me/infra")
        advance(to: 2)
        recorder.record(.modeOn(.automatic))
        advance(to: 10)
        registry.update(id: "codex", state: .waiting)
        advance(to: 15)
        registry.update(id: "codex", state: .working)
        _ = registry.begin(id: "build", kind: .build, name: "Build running: swift-frontend", subject: "swift-frontend")
        advance(to: 30)
        registry.finish(id: "codex")
        advance(to: 40)
        recorder.record(.modeOff(.automatic, .workDone(minutes: 5)))

        let lanes = recorder.runs.first?.lanes ?? []
        XCTAssertEqual(lanes.map(\.id), ["codex", "build"])
        XCTAssertEqual(lanes.map(\.name), ["Codex", "Build · swift-frontend"], "a build is named by what it ran")
        XCTAssertEqual(lanes.first?.project, "infra")
        XCTAssertEqual(lanes.first?.segments, [
            RunRecord.Segment(state: .working, start: at(2), end: at(10)),
            RunRecord.Segment(state: .waiting, start: at(10), end: at(15)),
            RunRecord.Segment(state: .working, start: at(15), end: at(30)),
        ])
        XCTAssertEqual(lanes.last?.segments, [RunRecord.Segment(state: .working, start: at(15), end: at(40))])
    }

    func testASessionThatDisappearsEndsItsLane() {
        lid.closed = true
        let recorder = makeRecorder()
        recorder.record(.modeOn(.automatic))
        _ = registry.begin(id: "a", kind: .agent, name: "Claude Code")
        advance(to: 10)
        registry.finish(id: "a")
        registry.clearFinished()
        advance(to: 20)
        recorder.record(.modeOff(.automatic, .user))
        XCTAssertEqual(recorder.runs.first?.lanes.first?.segments.last?.end, at(10))
    }

    // MARK: Samples

    func testSamplesAndThePeakTemperature() {
        let recorder = makeRecorder()
        recorder.record(.modeOn(.automatic))
        advance(to: 10)
        power.temperature = 41
        power.reading = PowerReading(battery: .percent(80), source: .battery)
        lid.change(closed: true)
        advance(to: 20)
        power.temperature = 38
        power.reading = PowerReading(battery: .percent(70), source: .battery)
        recorder.record(.modeOff(.automatic, .workDone(minutes: 5)))

        let run = recorder.runs.first
        XCTAssertEqual(run?.samples.map(\.batteryPercent), [90, 80, 70])
        XCTAssertEqual(run?.samples.map(\.onBattery), [true, true, true])
        XCTAssertEqual(run?.peak, RunRecord.Peak(time: at(10), celsius: 41))
    }

    func testTheLastReadingIsKeptWhenTheClockMovesOn() {
        lid.closed = true
        let recorder = makeRecorder()
        recorder.record(.modeOn(.automatic))
        power.reading = PowerReading(battery: .percent(70), source: .battery)
        power.temperature = 44
        step = 0.5
        recorder.record(.modeOff(.automatic, .batteryHot(celsius: 44)))

        let run = recorder.runs.first
        XCTAssertEqual(run?.samples.last?.batteryPercent, 70)
        XCTAssertEqual(run?.samples.last?.time, run?.endedAt)
        XCTAssertEqual(run?.peak?.celsius, 44)
    }

    func testAStopReportedSoonAfterAWakeTakesNoReadingFromTheWake() {
        lid.closed = true
        let recorder = makeRecorder()
        recorder.record(.modeOn(.automatic))
        advance(to: 10)
        recorder.record(.sleep)
        // The Mac woke within the minute and the helper reported the stop from before the sleep.
        advance(to: 11)
        recorder.record(.wake)
        power.reading = PowerReading(battery: .percent(10), source: .ac)
        power.temperature = 50
        recorder.record(.modeOff(.automatic, .stopped(.battery, batteryPercent: 20)), at: at(10))

        let run = recorder.runs.first
        XCTAssertFalse(run?.samples.contains { $0.batteryPercent == 10 } ?? true)
        XCTAssertEqual(run?.peak?.celsius, 35)
    }

    func testAMacWithoutABatteryRecordsNoLevel() {
        power.reading = PowerReading(battery: .none, source: .ac)
        power.temperature = nil
        lid.closed = true
        let recorder = makeRecorder()
        recorder.record(.modeOn(.on))
        recorder.record(.modeOff(.on, .user))
        XCTAssertEqual(recorder.runs.first?.samples.first?.batteryPercent, nil)
        XCTAssertEqual(recorder.runs.first?.samples.first?.onBattery, false)
        XCTAssertNil(recorder.runs.first?.peak)
    }

    func testThinningKeepsTheFirstAndTheLastSample() {
        let samples = (0..<7).map { RunRecord.Sample(time: at(Double($0)), batteryPercent: $0, celsius: nil, onBattery: nil) }
        XCTAssertEqual(RunRecorder.thinned(samples).map(\.batteryPercent), [0, 2, 4, 6])
        let even = Array(samples.prefix(6))
        XCTAssertEqual(RunRecorder.thinned(even).map(\.batteryPercent), [0, 2, 4, 5])
    }

    // MARK: Launch

    func testARunLeftOpenEndsAtItsLastRecordWhenTheAppStarts() {
        lid.closed = true
        let first = makeRecorder()
        first.record(.modeOn(.automatic))
        advance(to: 25)
        first.record(.paused)
        // The app quits without a stop.
        advance(to: 300)
        let second = makeRecorder()

        XCTAssertNil(second.current)
        XCTAssertEqual(second.runs.count, 1)
        XCTAssertEqual(second.runs.first?.endedAt, at(25))
        XCTAssertNil(second.runs.first?.stop)
        XCTAssertNil(store.readCurrent())
    }

    func testTheOldActivityLogIsRemoved() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = folder.appendingPathComponent("activity-log.json")
        try Data("{}".utf8).write(to: old)
        _ = makeRecorder()
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
    }

    func testARecorderWithoutAStoreWritesNothing() {
        lid.closed = true
        let recorder = RunRecorder(store: nil, registry: registry, lidMonitor: lid, lidState: lid, powerSource: power, batteryTemperature: power)
        recorder.record(.modeOn(.on))
        recorder.record(.modeOff(.on, .user))
        XCTAssertEqual(recorder.runs.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }
}
