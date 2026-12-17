import LidAwakeShared
import XCTest
@testable import LidAwakeCore

final class NightStripTests: XCTestCase {
    private let format: RunReportFormat = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return RunReportFormat(calendar: calendar, locale: Locale(identifier: "en_GB"))
    }()

    private var now: Date { time(23, 10) }

    private func time(_ hour: Int, _ minute: Int) -> Date {
        format.calendar.date(from: DateComponents(year: 2026, month: 10, day: 16, hour: hour, minute: minute))!
    }

    private func session(
        _ id: String,
        kind: WorkSession.Kind = .agent,
        name: String = "Claude Code",
        folder: String? = nil,
        state: WorkSession.State = .working,
        started: Date,
        changed: Date? = nil,
        subject: String? = nil
    ) -> WorkSession {
        WorkSession(id: id, kind: kind, name: name, projectFolder: folder, state: state, startedAt: started, changedAt: changed, subject: subject)
    }

    private func strip(
        _ sessions: [WorkSession],
        lastRun: RunRecord? = nil,
        mode: MainSwitch = .automatic,
        sleepsIn: TimeInterval? = nil,
        timer: TimeInterval? = nil,
        isPaused: Bool = false,
        isHolding: Bool = true,
        holdStarted: Date? = nil
    ) -> NightStrip {
        NightStrip(
            sessions: sessions,
            lastRun: lastRun,
            mode: mode,
            sleepsIn: sleepsIn,
            timerRemaining: timer,
            graceMinutes: 5,
            isPaused: isPaused,
            isHolding: isHolding,
            holdStarted: holdStarted,
            now: now,
            format: format
        )
    }

    /// The three sessions of docs/design/popover-dark.png.
    private var mockSessions: [WorkSession] {
        [
            session("claude", folder: "/Users/me/dead-awake", started: time(22, 28)),
            session("codex", name: "Codex", folder: "/Users/me/infra", state: .waiting, started: time(22, 4), changed: time(23, 7)),
            session("build", kind: .build, name: "Build running: swift-frontend", started: time(22, 58), subject: "swift-frontend"),
        ]
    }

    func testTheMockReadsAsDrawn() {
        let strip = strip(mockSessions)
        XCTAssertEqual(strip.range, "22:00 – now")
        XCTAssertEqual(strip.lanes.map(\.name), ["Codex", "Claude Code", "Build"])
        XCTAssertEqual(strip.lanes.map(\.detail), ["infra", "dead-awake", "swift-frontend"])
        XCTAssertEqual(strip.lanes.map(\.status), ["Waiting · 3 min", "Working · 42 min", "High load · 12 min"])
        XCTAssertEqual(strip.lanes.map(\.tone), [.waiting, .working, .neutral])
        XCTAssertEqual(strip.moreCount, 0)
        XCTAssertEqual(strip.mac?.status, "Awake 1 h 6 min")
        XCTAssertEqual(strip.mac?.ending, .sleeps)
        XCTAssertEqual(strip.sentence, "Sleeps 5 min after the last session ends.")
        XCTAssertFalse(strip.isEmpty)
    }

    func testLanesRunFromTheirStartToNow() throws {
        let strip = strip(mockSessions)
        // The axis runs from 22:00 to 23:10, with now at 0.875.
        let claude = try XCTUnwrap(strip.lanes.first { $0.id == "claude" })
        XCTAssertEqual(claude.start, 28.0 / 70 * NightStrip.nowPosition, accuracy: 0.0001)
        XCTAssertEqual(claude.end, NightStrip.nowPosition)
        // A waiting session's bar ends where it began to wait; the ring marks now.
        let codex = try XCTUnwrap(strip.lanes.first { $0.id == "codex" })
        XCTAssertEqual(codex.end, 67.0 / 70 * NightStrip.nowPosition, accuracy: 0.0001)
        XCTAssertEqual(strip.mac?.start ?? -1, 4.0 / 70 * NightStrip.nowPosition, accuracy: 0.0001)
    }

    func testWaitingFirstThenByStart() {
        let sessions = [
            session("a", started: time(22, 0)),
            session("b", state: .waiting, started: time(22, 30), changed: time(23, 0)),
            session("c", started: time(21, 50)),
            session("d", state: .waiting, started: time(22, 40), changed: time(22, 50)),
        ]
        XCTAssertEqual(strip(sessions).lanes.map(\.id), ["d", "b", "c", "a"])
    }

    func testMoreThanFourSessionsAreCounted() {
        let sessions = (0..<6).map { session("s\($0)", started: time(22, $0 * 5)) }
        let strip = strip(sessions)
        XCTAssertEqual(strip.lanes.map(\.id), ["s0", "s1", "s2", "s3"])
        XCTAssertEqual(strip.moreCount, 2)
    }

    func testFinishedSessionsGetNoLaneWhileOthersRun() {
        let sessions = [
            session("done", state: .finished, started: time(21, 0), changed: time(22, 0)),
            session("live", started: time(22, 30)),
        ]
        XCTAssertEqual(strip(sessions).lanes.map(\.id), ["live"])
    }

    func testOtherKindsNameTheirState() {
        let sessions = [
            session("app", kind: .build, name: "Final Cut Pro", started: time(23, 0)),
            session("hold", kind: .sleepAssertion, name: "Time Machine", started: time(23, 1)),
            session("run", kind: .namedRun, name: "nightly-export", started: time(23, 2)),
        ]
        let lanes = strip(sessions).lanes
        XCTAssertEqual(lanes.map(\.name), ["Final Cut Pro", "Time Machine", "nightly-export"])
        XCTAssertEqual(lanes.map(\.status), ["Running · 10 min", "Prevents sleep · 9 min", "Working · 8 min"])
        XCTAssertEqual(lanes.map(\.tone), [.neutral, .neutral, .working])
    }

    func testEmptyStripShowsTheLastFinishedSession() throws {
        let sessions = [
            session("old", name: "Codex", state: .finished, started: time(19, 0), changed: time(20, 0)),
            session("last", folder: "/Users/me/atlas", state: .finished, started: time(20, 36), changed: time(21, 48)),
        ]
        let strip = strip(sessions)
        XCTAssertTrue(strip.isEmpty)
        XCTAssertNil(strip.mac)
        XCTAssertEqual(strip.range, "Last run ended 21:48")
        let lane = try XCTUnwrap(strip.lanes.first)
        XCTAssertEqual(strip.lanes.count, 1)
        XCTAssertEqual(lane.name, "Claude Code")
        XCTAssertEqual(lane.detail, "atlas")
        XCTAssertEqual(lane.status, "Done · 1 h 12 min")
        XCTAssertEqual(lane.tone, .done)
        XCTAssertEqual(
            strip.sentence,
            "When an agent or build starts, it appears here. Closing the lid now puts the Mac to sleep."
        )
    }

    func testEmptyStripFallsBackToTheLastRun() throws {
        var run = RunRecord(mode: .automatic, startedAt: time(20, 0))
        run.endedAt = time(21, 30)
        run.lanes = [
            RunRecord.Lane(id: "a", kind: .agent, name: "Codex", project: "infra", segments: [
                RunRecord.Segment(state: .working, start: time(20, 0), end: time(21, 0)),
            ]),
            RunRecord.Lane(id: "b", kind: .build, name: "Build · swift-frontend", project: nil, segments: [
                RunRecord.Segment(state: .working, start: time(20, 10), end: time(21, 20)),
            ]),
        ]
        let strip = strip([], lastRun: run)
        XCTAssertEqual(strip.range, "Last run ended 21:20")
        XCTAssertEqual(strip.lanes.map(\.name), ["Build · swift-frontend"])
        XCTAssertEqual(strip.lanes.first?.status, "Done · 1 h 10 min")
    }

    func testNothingEverRan() {
        let strip = strip([])
        XCTAssertNil(strip.range)
        XCTAssertTrue(strip.lanes.isEmpty)
        XCTAssertTrue(strip.isEmpty)
    }

    func testSentenceFollowsTheMode() {
        let working = [session("a", started: time(22, 0))]
        XCTAssertEqual(strip(working, mode: .off).sentence, "Closing the lid puts the Mac to sleep.")
        XCTAssertEqual(strip(working, mode: .off).mac?.ending, .asUsual)
        XCTAssertEqual(strip(working, mode: .on).sentence, "Stays awake until you turn it off.")
        XCTAssertEqual(strip(working, mode: .on).mac?.ending, .staysAwake)
        XCTAssertEqual(strip(working, mode: .on, timer: 80 * 60).sentence, "Sleeps in 1 h 20 min, when the timer runs out.")
        XCTAssertEqual(strip(working, mode: .on, timer: 80 * 60).mac?.ending, .sleeps)
        XCTAssertEqual(strip(working, sleepsIn: 4 * 60 + 10).sentence, "Sleeps in 5 min.")
    }

    func testOnlyExplainAutomaticWhenItCanKeepTheMacAwake() {
        let working = [session("a", started: time(22, 0))]
        let explanation = "Stays awake with the lid closed while work runs."
        XCTAssertEqual(strip([], isHolding: false).modeExplanation, explanation)
        XCTAssertEqual(strip(working).modeExplanation, explanation)
        XCTAssertNil(strip(working, isPaused: true).modeExplanation)
        XCTAssertNil(strip(working, isHolding: false).modeExplanation)
        XCTAssertNil(strip(working, mode: .off).modeExplanation)
        XCTAssertNil(strip(working, mode: .on).modeExplanation)
        XCTAssertNil(strip(working, mode: .on, timer: 80 * 60).modeExplanation)
    }

    func testOnlyWaitingAgentsLetTheMacSleep() {
        let waiting = [session("a", state: .waiting, started: time(22, 0), changed: time(23, 0))]
        XCTAssertEqual(strip(waiting).sentence, "Closing the lid now puts the Mac to sleep.")
        XCTAssertEqual(strip(waiting).mac?.ending, .asUsual)
        // Inside the grace period the Mac still sleeps at its end.
        XCTAssertEqual(strip(waiting, sleepsIn: 120).mac?.ending, .sleeps)
    }

    func testAPausedHoldSleepsAsUsual() {
        let working = [session("a", started: time(22, 0))]
        for mode in [MainSwitch.automatic, .on] {
            let paused = strip(working, mode: mode, isPaused: true)
            XCTAssertEqual(paused.sentence, "Closing the lid puts the Mac to sleep.", "\(mode)")
            XCTAssertEqual(paused.mac?.ending, .asUsual, "\(mode)")
        }
    }

    func testAStoppedHoldSleepsAsUsual() {
        // The timer cap, a protection or Sleep now ended the hold while work still runs.
        let working = [session("a", started: time(22, 0))]
        for mode in [MainSwitch.automatic, .on] {
            let stopped = strip(working, mode: mode, isHolding: false)
            XCTAssertEqual(stopped.sentence, "Closing the lid puts the Mac to sleep.", "\(mode)")
            XCTAssertEqual(stopped.mac?.ending, .asUsual, "\(mode)")
        }
        // With only waiting agents and the grace period over, no hold is the normal case.
        let waiting = [session("w", state: .waiting, started: time(22, 0), changed: time(23, 0))]
        XCTAssertEqual(strip(waiting, isHolding: false).sentence, "Closing the lid now puts the Mac to sleep.")
        XCTAssertEqual(strip([], isHolding: false).sentence, "When an agent or build starts, it appears here. Closing the lid now puts the Mac to sleep.")
    }

    func testTheMacLaneStartsAtAnEarlierHold() {
        let strip = strip([session("a", started: time(22, 30))], mode: .on, holdStarted: time(20, 0))
        XCTAssertEqual(strip.mac?.status, "Awake 3 h 10 min")
        XCTAssertEqual(strip.mac?.start, 0)
        XCTAssertEqual(strip.range, "20:00 – now")
        // A hold that began after the session leaves the lane where the session began.
        XCTAssertEqual(self.strip([session("a", started: time(22, 30))], holdStarted: time(22, 50)).mac?.status, "Awake 40 min")
    }

    func testAxisStartsOnARoundTime() {
        let calendar = format.calendar
        XCTAssertEqual(NightStrip.axisStart(earliest: time(22, 4), now: now, calendar: calendar), time(22, 0))
        XCTAssertEqual(NightStrip.axisStart(earliest: time(23, 3), now: now, calendar: calendar), time(23, 0))
        XCTAssertEqual(NightStrip.axisStart(earliest: time(19, 47), now: now, calendar: calendar), time(19, 30))
    }

    func testTicksLeaveRoomForNow() {
        let ticks = NightStrip.ticks(start: time(22, 0), now: now, format: format)
        XCTAssertEqual(ticks.map(\.label), ["22:00", "22:30"])
        XCTAssertEqual(ticks.first?.position, 0)
        for tick in ticks.dropFirst() {
            XCTAssertGreaterThanOrEqual(tick.position, 0.3)
            XCTAssertLessThanOrEqual(tick.position, NightStrip.nowPosition - 0.25)
        }
    }
}

final class PopoverStatusTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func session(_ kind: WorkSession.Kind, _ state: WorkSession.State) -> WorkSession {
        WorkSession(id: UUID().uuidString, kind: kind, name: "x", state: state, startedAt: start)
    }

    func testTitleNamesTheWork() {
        XCTAssertEqual(PopoverStatus.title(sessions: []), "Nothing running")
        XCTAssertEqual(PopoverStatus.title(sessions: [session(.agent, .finished)]), "Nothing running")
        XCTAssertEqual(PopoverStatus.title(sessions: [session(.agent, .working), session(.agent, .working), session(.build, .working)]), "2 agents working")
        XCTAssertEqual(PopoverStatus.title(sessions: [session(.build, .working), session(.namedRun, .working)]), "2 jobs running")
        XCTAssertEqual(PopoverStatus.title(sessions: [session(.agent, .working), session(.agent, .waiting)]), "Waiting for you")
    }

    func testPowerLine() {
        let battery = PowerReading(battery: .percent(64), source: .battery)
        XCTAssertEqual(PopoverStatus.power(lidClosed: false, reading: battery, celsius: 36.4, isPaused: false), "Lid open, on battery · 64% · 36 °C")
        let ac = PowerReading(battery: .percent(100), source: .ac)
        XCTAssertEqual(PopoverStatus.power(lidClosed: true, reading: ac, celsius: nil, isPaused: false), "Lid closed, on power · 100%")
        let desktop = PowerReading(battery: .none, source: .ac)
        XCTAssertEqual(PopoverStatus.power(lidClosed: nil, reading: desktop, celsius: nil, isPaused: false), "On power")
        XCTAssertEqual(PopoverStatus.power(lidClosed: false, reading: battery, celsius: nil, isPaused: true), "Lid open, on battery, paused · 64%")
    }
}

final class MenuBarGlyphTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func session(_ state: WorkSession.State, kind: WorkSession.Kind = .agent) -> WorkSession {
        WorkSession(id: UUID().uuidString, kind: kind, name: "x", state: state, startedAt: start)
    }

    func testOffIsDimmedWhateverRuns() {
        XCTAssertEqual(MenuBarGlyph(mode: .off, sessions: []), .off)
        XCTAssertEqual(MenuBarGlyph(mode: .off, sessions: [session(.waiting)]), .off)
    }

    func testAutomatic() {
        XCTAssertEqual(MenuBarGlyph(mode: .automatic, sessions: []), .idle)
        XCTAssertEqual(MenuBarGlyph(mode: .automatic, sessions: [session(.finished)]), .idle)
        XCTAssertEqual(MenuBarGlyph(mode: .automatic, sessions: [session(.working, kind: .build)]), .working)
        XCTAssertEqual(MenuBarGlyph(mode: .automatic, sessions: [session(.working), session(.waiting)]), .waiting)
    }

    func testOnShowsOnlyAWaitingAgent() {
        XCTAssertEqual(MenuBarGlyph(mode: .on, sessions: [session(.working)]), .on)
        XCTAssertEqual(MenuBarGlyph(mode: .on, sessions: [session(.waiting)]), .waiting)
    }
}
