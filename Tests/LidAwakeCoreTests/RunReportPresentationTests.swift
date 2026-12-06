import LidAwakeShared
import XCTest
@testable import LidAwakeCore

final class RunReportPresentationTests: XCTestCase {
    private let format: RunReportFormat = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return RunReportFormat(calendar: calendar, locale: Locale(identifier: "en_GB"))
    }()

    /// October 2026 in Berlin. The 15th is a Thursday.
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        format.calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute))!
    }

    private lazy var now = at(15, 9, 40)

    /// The run of the mock: three sessions, the lid closed on battery, sleep once the work was done.
    private func mockRun() -> RunRecord {
        RunRecord(
            mode: .automatic,
            startedAt: at(14, 22, 2),
            endedAt: at(14, 23, 46),
            stop: RunStop(mode: .automatic, reason: .workDone(minutes: 5), time: at(14, 23, 46)),
            lid: [RunRecord.LidChange(time: at(14, 22, 15), closed: true)],
            lanes: [
                RunRecord.Lane(id: "claude", kind: .agent, name: "Claude Code", project: "dead-awake", segments: [
                    RunRecord.Segment(state: .working, start: at(14, 22, 26), end: at(14, 23, 39)),
                ]),
                RunRecord.Lane(id: "codex", kind: .agent, name: "Codex", project: "infra", segments: [
                    RunRecord.Segment(state: .working, start: at(14, 22, 6), end: at(14, 23, 0)),
                    RunRecord.Segment(state: .waiting, start: at(14, 23, 0), end: at(14, 23, 8)),
                    RunRecord.Segment(state: .working, start: at(14, 23, 8), end: at(14, 23, 29)),
                ]),
                RunRecord.Lane(id: "build", kind: .build, name: "Build · swift-frontend", project: nil, segments: [
                    RunRecord.Segment(state: .working, start: at(14, 22, 52), end: at(14, 23, 6)),
                ]),
            ],
            samples: [
                RunRecord.Sample(time: at(14, 22, 2), batteryPercent: 95, celsius: 33, onBattery: false),
                RunRecord.Sample(time: at(14, 22, 15), batteryPercent: 94, celsius: 34, onBattery: true),
                RunRecord.Sample(time: at(14, 23, 20), batteryPercent: 72, celsius: 41.2, onBattery: true),
                RunRecord.Sample(time: at(14, 23, 46), batteryPercent: 64, celsius: 39, onBattery: true),
            ],
            peak: RunRecord.Peak(time: at(14, 23, 20), celsius: 41.2),
            events: [
                ActivityEntry(time: at(14, 22, 2), event: .modeOn(.automatic)),
                ActivityEntry(time: at(14, 23, 46), event: .modeOff(.automatic, .workDone(minutes: 5))),
            ]
        )
    }

    private func run(_ reason: ModeOffReason?, lidClosedAtEnd: Bool = true) -> RunRecord {
        RunRecord(
            mode: .on,
            startedAt: at(14, 20),
            endedAt: at(14, 21),
            stop: reason.map { RunStop(mode: .on, reason: $0, time: at(14, 21)) },
            lid: lidClosedAtEnd
                ? [RunRecord.LidChange(time: at(14, 20), closed: true)]
                : [RunRecord.LidChange(time: at(14, 20), closed: true), RunRecord.LidChange(time: at(14, 20, 30), closed: false)]
        )
    }

    // MARK: The mock

    func testHeadingSentenceAndFactsOfTheMock() {
        let report = RunReport(run: mockRun(), now: now, format: format)
        XCTAssertEqual(report.title, "Last night")
        XCTAssertEqual(report.sentence, "Lid closed 22:15 · on battery · slept at 23:46 after all work finished")
        XCTAssertEqual(report.facts.map(\.label), ["Awake", "Battery used", "Peak temperature", "Ended"])
        XCTAssertEqual(report.facts.map(\.value), ["1 h 44 min", "31%", "41 °C", "Work done"])
    }

    func testLanesAreInStartOrderWithWorkAndWaitTimes() {
        let report = RunReport(run: mockRun(), now: now, format: format)
        XCTAssertEqual(report.lanes.map(\.title), ["Codex · infra", "Claude Code · dead-awake", "Build · swift-frontend"])
        XCTAssertEqual(report.lanes.map(\.detail), ["1 h 15 min · waited 8 min", "1 h 13 min", "14 min"])
        XCTAssertEqual(report.lanes.map(\.tone), [.agent, .agent, .neutral])
        XCTAssertEqual(report.lanes[0].bars.map(\.waiting), [false, true, false])
    }

    func testBarsSitOnTheAxisWithRoomForSleep() throws {
        let report = RunReport(run: mockRun(), now: now, format: format)
        // 104 minutes awake and 13 percent of that asleep after.
        let axis = 104 * 1.13
        let codex = try XCTUnwrap(report.lanes.first?.bars.first)
        XCTAssertEqual(codex.start, 4 / axis, accuracy: 0.001)
        XCTAssertEqual(codex.end, 58 / axis, accuracy: 0.001)
        XCTAssertEqual(report.mac.awakeEnd, 104 / axis, accuracy: 0.001)
        XCTAssertTrue(report.mac.sleeps)
        XCTAssertEqual(report.mac.detail, "Awake 22:02 – 23:46, then asleep")
    }

    func testTicksFallOnRoundTimes() {
        let report = RunReport(run: mockRun(), now: now, format: format)
        XCTAssertEqual(report.ticks.map(\.label), ["22:00", "22:30", "23:00", "23:30"])
        XCTAssertEqual(report.ticks.first?.position, 0)
        XCTAssertTrue(report.ticks.allSatisfy { $0.position <= 0.9 })
    }

    func testBatteryLineAndPeak() throws {
        let battery = RunReport(run: mockRun(), now: now, format: format).battery
        XCTAssertEqual(battery.summary, "95% → 64% · peak 41 °C at 23:20")
        XCTAssertEqual(battery.points.count, 4)
        XCTAssertEqual(battery.points.first?.level, 1)
        XCTAssertEqual(battery.points.last?.level, 0)
        let peak = try XCTUnwrap(battery.peak)
        XCTAssertEqual(peak.level, (72 - 64) / (95 - 64), accuracy: 0.001)
    }

    func testRawLogMergesEventsLidAndSessionsInTimeOrder() {
        let log = RunReport(run: mockRun(), now: now, format: format).log
        XCTAssertEqual(log.first, RunReport.LogLine(time: "22:02", text: "Kept awake for running work · A session started working"))
        XCTAssertTrue(log.contains(RunReport.LogLine(time: "22:15", text: "Lid closed")))
        XCTAssertTrue(log.contains(RunReport.LogLine(time: "23:00", text: "Codex · infra: waiting")))
        XCTAssertTrue(log.contains(RunReport.LogLine(time: "23:29", text: "Codex · infra: finished")))
        XCTAssertTrue(log.contains(RunReport.LogLine(time: "23:06", text: "Build · swift-frontend: finished")))
        XCTAssertEqual(log.last?.time, "23:46")
        XCTAssertEqual(log.map(\.time), log.map(\.time).sorted())
    }

    // MARK: Endings

    func testEndings() {
        let cases: [(ModeOffReason?, RunEnding, String)] = [
            (.workDone(minutes: 5), .workDone, "Work done"),
            (.stopped(.idle, idleMinutes: 10), .workDone, "Work done"),
            (.user, .user, "Turned off"),
            (.stopped(.timer, timerSeconds: 3600), .timerCap, "Timer cap"),
            (.stopped(.battery, batteryPercent: 20), .lowBattery(percent: 20), "Low battery"),
            (.batteryHot(celsius: 46), .batteryHot(celsius: 46), "Battery hot"),
            (.stopped(.thermal), .thermal, "Mac too warm"),
            (.stopped(.thermalUnreadable), .unreadable, "Reading failed"),
            (.stopped(.powerUnreadable), .unreadable, "Reading failed"),
            (.error("x"), .error, "Error"),
            (.previousSession, .interrupted, "Interrupted"),
            (.stopped(.leaseExpired), .interrupted, "Interrupted"),
            (.sleepNow, .sleepNow, "Sleep now"),
            (nil, .interrupted, "Interrupted"),
        ]
        for (reason, ending, label) in cases {
            XCTAssertEqual(RunEnding(run(reason)), ending, "\(String(describing: reason))")
            XCTAssertEqual(ending.label, label)
        }
        XCTAssertEqual(RunEnding.sleepNow.label, "Sleep now")
    }

    func testAStoppedRunSaysSoInTheList() {
        let item = RunListItem(run: run(.stopped(.battery, batteryPercent: 20)), now: now, format: format)
        XCTAssertEqual(item.subtitle, "Stopped: battery at 20%")
        XCTAssertEqual(RunEnding.batteryHot(celsius: 46).stoppedText, "Stopped: battery at 46 °C")
        XCTAssertNil(RunEnding.workDone.stoppedText)
        XCTAssertNil(RunEnding.user.stoppedText)
    }

    func testAFinishedRunShowsItsTimesAndSessions() {
        let item = RunListItem(run: mockRun(), now: now, format: format)
        XCTAssertEqual(item.title, "Last night")
        XCTAssertEqual(item.subtitle, "22:02 – 23:46 · 3 sessions")
    }

    func testARunEndedWithTheLidOpenDidNotSleep() {
        let report = RunReport(run: run(.user, lidClosedAtEnd: false), now: now, format: format)
        XCTAssertEqual(report.sentence, "Lid closed 20:00 · ended at 21:00 after you turned it off")
        XCTAssertFalse(report.mac.sleeps)
        XCTAssertEqual(report.mac.awakeEnd, 1)
        XCTAssertEqual(report.mac.detail, "Awake 20:00 – 21:00")
    }

    func testAProtectionIsNamedInTheSentence() {
        let report = RunReport(run: run(.stopped(.battery, batteryPercent: 20)), now: now, format: format)
        XCTAssertEqual(report.sentence, "Lid closed 20:00 · slept at 21:00 when the battery reached 20%")
    }

    func testSleepDuringTheRunIsNotAwakeTime() {
        var paused = RunRecord(
            mode: .on,
            startedAt: at(14, 22),
            endedAt: at(15, 7, 10),
            stop: RunStop(mode: .on, reason: .workDone(minutes: 5), time: at(15, 7, 10)),
            lid: [RunRecord.LidChange(time: at(14, 22), closed: true)]
        )
        paused.events = [
            ActivityEntry(time: at(14, 22, 10), event: .paused),
            ActivityEntry(time: at(14, 22, 10), event: .sleep),
            ActivityEntry(time: at(15, 7), event: .wake),
            ActivityEntry(time: at(15, 7), event: .resumed),
        ]
        let report = RunReport(run: paused, now: now, format: format)
        XCTAssertEqual(report.facts[0].value, "20 min")
        XCTAssertEqual(report.mac.naps.count, 1)
        let nap = report.mac.naps[0]
        XCTAssertLessThan(nap.start, nap.end)
        XCTAssertLessThan(nap.end, report.mac.awakeEnd)
        XCTAssertTrue(report.mac.detail.hasSuffix(" · slept 8 h 50 min in between"), report.mac.detail)
    }

    func testAScheduledWakeEndsASleep() {
        var napped = run(.user)
        napped.events = [
            ActivityEntry(time: at(14, 20, 10), event: .sleep),
            ActivityEntry(time: at(14, 20, 20), event: .scheduledWake),
        ]
        XCTAssertEqual(RunReport(run: napped, now: now, format: format).facts[0].value, "50 min")
    }

    func testASleepWithoutAWakeLastsToTheEnd() {
        var asleep = run(.user)
        asleep.events = [ActivityEntry(time: at(14, 20, 30), event: .sleep)]
        let report = RunReport(run: asleep, now: now, format: format)
        XCTAssertEqual(report.facts[0].value, "30 min")
        XCTAssertEqual(report.mac.naps.first?.end ?? 0, report.mac.awakeEnd, accuracy: 0.0001)
    }

    // MARK: Without readings

    func testARunWithoutReadingsShowsDashes() {
        let report = RunReport(run: run(.user), now: now, format: format)
        XCTAssertEqual(report.facts[1].value, "–")
        XCTAssertEqual(report.facts[2].value, "–")
        XCTAssertEqual(report.battery.summary, "No readings")
        XCTAssertTrue(report.battery.points.isEmpty)
        XCTAssertTrue(report.lanes.isEmpty)
    }

    func testACharge() {
        var charged = run(.user)
        charged.samples = [
            RunRecord.Sample(time: at(14, 20), batteryPercent: 50, celsius: nil, onBattery: false),
            RunRecord.Sample(time: at(14, 21), batteryPercent: 60, celsius: nil, onBattery: false),
        ]
        let report = RunReport(run: charged, now: now, format: format)
        XCTAssertEqual(report.facts[1].value, "+10%")
        XCTAssertEqual(report.sentence, "Lid closed 20:00 · on power · slept at 21:00 after you turned it off")
    }

    // MARK: The running run

    func testTheRunningRun() {
        var running = mockRun()
        running.endedAt = nil
        running.stop = nil
        let later = at(14, 23, 0)
        let report = RunReport(run: running, now: later, format: format)
        XCTAssertEqual(report.facts[3].value, "Running")
        XCTAssertEqual(report.sentence, "Lid closed 22:15 · on battery · awake now")
        XCTAssertEqual(report.mac.detail, "Awake since 22:02")
        XCTAssertFalse(report.mac.sleeps)
        XCTAssertEqual(RunListItem(run: running, now: later, format: format).subtitle, "22:02 – now · 3 sessions")
    }

    // MARK: The list

    func testTitles() {
        func title(_ day: Int, _ hour: Int) -> String {
            format.title(of: RunRecord(mode: .on, startedAt: at(day, hour)), now: now)
        }
        XCTAssertEqual(title(15, 2), "Last night")
        XCTAssertEqual(title(15, 8), "Today")
        XCTAssertEqual(title(15, 19), "Tonight")
        XCTAssertEqual(title(14, 22), "Last night")
        XCTAssertEqual(title(14, 14), "Yesterday")
        XCTAssertEqual(title(13, 14), "Tuesday")
        XCTAssertEqual(title(9, 14), "Friday")
        XCTAssertEqual(title(8, 14), "Thursday 8 October")
    }

    func testSectionsSplitAtAWeek() {
        let recent = RunRecord(mode: .on, startedAt: at(14, 22), endedAt: at(14, 23))
        let old = RunRecord(mode: .on, startedAt: at(1, 22), endedAt: at(1, 23))
        var running = RunRecord(mode: .on, startedAt: at(15, 9))
        running.lid = [RunRecord.LidChange(time: at(15, 9), closed: true)]
        let sections = RunListSection.list(current: running, runs: [recent, old], now: now, format: format)
        XCTAssertEqual(sections.map(\.kind), [.thisWeek, .earlier])
        XCTAssertEqual(sections[0].items.map(\.id), [running.id, recent.id])
        XCTAssertEqual(sections[1].items.map(\.id), [old.id])
        XCTAssertEqual(sections.map(\.title), ["This week", "Earlier"])
        XCTAssertTrue(RunListSection.list(current: nil, runs: [], now: now, format: format).isEmpty)
    }
}
