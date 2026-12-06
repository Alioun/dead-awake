import LidAwakeShared
import XCTest
@testable import LidAwakeCore

final class RunStoreTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RunStoreTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private var store: RunStore { RunStore(folder: folder) }

    private func at(_ minutes: Double) -> Date {
        Date(timeIntervalSince1970: 1_800_000_000 + minutes * 60)
    }

    private func run(startingAt minutes: Double, events: [ActivityEntry] = []) -> RunRecord {
        RunRecord(
            mode: .automatic,
            startedAt: at(minutes),
            endedAt: at(minutes + 30),
            stop: RunStop(mode: .automatic, reason: .stopped(.timer, timerSeconds: 1800), time: at(minutes + 30)),
            lid: [RunRecord.LidChange(time: at(minutes + 1), closed: true)],
            lanes: [RunRecord.Lane(id: "a", kind: .agent, name: "Codex", project: "infra", segments: [
                RunRecord.Segment(state: .working, start: at(minutes), end: at(minutes + 10)),
                RunRecord.Segment(state: .waiting, start: at(minutes + 10), end: at(minutes + 30)),
            ])],
            samples: [RunRecord.Sample(time: at(minutes), batteryPercent: 80, celsius: 36.5, onBattery: true)],
            peak: RunRecord.Peak(time: at(minutes), celsius: 36.5),
            events: events
        )
    }

    /// Every kind of event, so each one is written and read back.
    private let everyEvent: [ActivityEvent] = [
        .modeOn(.automatic),
        .modeOnBySchedule(.on),
        .modeSkipped(.automatic, .notOnPower),
        .modeSkipped(.automatic, .missed),
        .modeSkipped(.automatic, .error("no helper")),
        .modeOff(.automatic, .user),
        .modeOff(.automatic, .error("failed")),
        .modeOff(.automatic, .previousSession),
        .modeOff(.automatic, .workDone(minutes: 5)),
        .modeOff(.automatic, .batteryHot(celsius: 46)),
        .modeOff(.on, .stopped(.battery, batteryPercent: 20)),
        .modeOff(.on, .stopped(.idle, idleMinutes: 15)),
        .modeOff(.on, .stopped(.timer, timerSeconds: 3600)),
        .modeOff(.on, .stopped(.leaseExpired)),
        .paused,
        .resumed,
        .sleep,
        .wake,
        .scheduledWake,
        .keptAwakeByApp("Xcode"),
        .keptAwakeByWatchedApp("Example Studio"),
        .keptAwakeByLoad(busiest: "swift-frontend"),
        .keptAwakeByLoad(busiest: nil),
        .keptAwakeByInput,
        .idleStarted(minutes: 10),
    ]

    func testRunsRoundTripNewestFirst() {
        let events = everyEvent.enumerated().map { ActivityEntry(time: at(Double($0.offset)), event: $0.element) }
        let runs = [run(startingAt: 0, events: events), run(startingAt: 100)]
        store.writeRuns(runs)
        XCTAssertEqual(store.readRuns(), runs.reversed())
    }

    func testTheRunningRunRoundTripsAndCanBeRemoved() {
        var current = run(startingAt: 0)
        current.endedAt = nil
        current.stop = nil
        store.writeCurrent(current)
        XCTAssertEqual(store.readCurrent(), current)
        store.writeCurrent(nil)
        XCTAssertNil(store.readCurrent())
    }

    func testMissingFilesReadEmpty() {
        XCTAssertEqual(store.readRuns(), [])
        XCTAssertNil(store.readCurrent())
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "reading creates nothing")
    }

    func testDamagedOrOtherFormatReadsEmpty() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.runsURL)
        XCTAssertEqual(store.readRuns(), [])
        try Data(#"{"version": 2, "runs": []}"#.utf8).write(to: store.runsURL)
        XCTAssertEqual(store.readRuns(), [])
    }

    func testADamagedRunOrEventIsSkipped() throws {
        store.writeRuns([run(startingAt: 0, events: [ActivityEntry(time: at(0), event: .wake)])])
        let data = try Data(contentsOf: store.runsURL)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var runs = try XCTUnwrap(json["runs"] as? [[String: Any]])
        var events = try XCTUnwrap(runs[0]["events"] as? [[String: Any]])
        events.append(["kind": "from-a-later-version", "time": 1_800_000_000])
        events.append(["kind": "sleep"])
        runs[0]["events"] = events
        runs.append(["id": "not a uuid"])
        json["runs"] = runs
        try JSONSerialization.data(withJSONObject: json).write(to: store.runsURL)

        let read = store.readRuns()
        XCTAssertEqual(read.count, 1)
        XCTAssertEqual(read.first?.events.map(\.event), [.wake])
    }

    func testFilesArePrivate() throws {
        store.writeRuns([run(startingAt: 0)])
        let file = try FileManager.default.attributesOfItem(atPath: store.runsURL.path)
        let folderAttributes = try FileManager.default.attributesOfItem(atPath: folder.path)
        XCTAssertEqual((file[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual((folderAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
    }

    func testAWriteFailureIsNotThrown() throws {
        try Data("file in the way".utf8).write(to: folder)
        store.writeRuns([run(startingAt: 0)])
        store.writeCurrent(run(startingAt: 0))
        XCTAssertEqual(store.readRuns(), [])
    }
}
