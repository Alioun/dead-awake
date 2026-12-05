import XCTest
@testable import LidAwakeHelperKit
import LidAwakeShared

private final class ScriptedRunner: CommandRunning {
    var results: [CommandResult]
    private(set) var calls: [(path: String, arguments: [String])] = []

    init(_ results: [CommandResult]) {
        self.results = results
    }

    func run(_ path: String, _ arguments: [String], timeout: TimeInterval) throws -> CommandResult {
        calls.append((path, arguments))
        guard !results.isEmpty else {
            XCTFail("unexpected command \(path) \(arguments)")
            return CommandResult(status: 127, output: "")
        }
        return results.removeFirst()
    }
}

private struct FixedEvents: PowerEventReading {
    let list: [PowerEvent]

    func events() throws -> [PowerEvent] { list }
}

private func pmset(sleepDisabled: Int) -> CommandResult {
    CommandResult(status: 0, output: "System-wide power settings:\n SleepDisabled\t\t\(sleepDisabled)\n")
}

private let ok = CommandResult(status: 0, output: "")
private let tool = "/tmp/tool"
private let sudo = "/usr/bin/sudo"

final class PrivilegedToolRunnerTests: XCTestCase {
    func testRunsTheToolThroughSudoWithoutAPrompt() throws {
        let runner = ScriptedRunner([ok])
        try PrivilegedToolRunner(runner: runner, toolPath: tool).run(.disableSleep(true))
        XCTAssertEqual(runner.calls.map(\.path), [sudo])
        XCTAssertEqual(runner.calls.map(\.arguments), [["-n", tool, "disable-sleep", "on"]])
    }

    func testDefaultsToTheInstalledTool() throws {
        let runner = ScriptedRunner([ok])
        try PrivilegedToolRunner(runner: runner).run(.sleepNow)
        XCTAssertEqual(runner.calls.map(\.arguments), [["-n", PrivilegedTool.installedPath, "sleep-now"]])
    }

    func testANonzeroStatusThrowsWithTheCommand() {
        let runner = ScriptedRunner([CommandResult(status: 1, output: "")])
        XCTAssertThrowsError(try PrivilegedToolRunner(runner: runner, toolPath: tool).run(.sleepNow)) { error in
            XCTAssertEqual(error as? PrivilegedToolError, PrivilegedToolError(command: .sleepNow, status: 1))
        }
    }

    func testResultIsReturnedWhateverTheStatus() throws {
        let runner = ScriptedRunner([CommandResult(status: 1, output: "x\n")])
        let result = try PrivilegedToolRunner(runner: runner, toolPath: tool).result(of: .version)
        XCTAssertEqual(result, CommandResult(status: 1, output: "x\n"))
        XCTAssertEqual(runner.calls.map(\.arguments), [["-n", tool, "version"]])
    }

    func testErrorDescriptions() {
        XCTAssertEqual(
            PrivilegedToolError(command: .disableSleep(false), status: 77).errorDescription,
            "DeadAwakePower disable-sleep off did not run as root."
        )
        XCTAssertEqual(
            PrivilegedToolError(command: .sleepNow, status: 64).errorDescription,
            "DeadAwakePower sleep-now was refused as unknown."
        )
        XCTAssertEqual(
            PrivilegedToolError(command: .sleepNow, status: 1).errorDescription,
            "DeadAwakePower sleep-now exited with status 1. If Dead Awake is not approved, approve it in the app."
        )
    }
}

final class SudoSleepFlagTests: XCTestCase {
    func testReadsWithPmsetAndNoSudo() throws {
        let runner = ScriptedRunner([pmset(sleepDisabled: 1)])
        XCTAssertTrue(try SudoSleepFlag(runner: runner, toolPath: tool).read())
        XCTAssertEqual(runner.calls.map(\.path), ["/usr/bin/pmset"])
        XCTAssertEqual(runner.calls.map(\.arguments), [["-g"]])
    }

    func testWritesThroughTheToolThenChecks() throws {
        for value in [true, false] {
            let runner = ScriptedRunner([ok, pmset(sleepDisabled: value ? 1 : 0)])
            try SudoSleepFlag(runner: runner, toolPath: tool).write(value)
            XCTAssertEqual(runner.calls.map(\.path), [sudo, "/usr/bin/pmset"])
            XCTAssertEqual(runner.calls.first?.arguments, ["-n", tool, "disable-sleep", value ? "on" : "off"])
        }
    }

    func testAFailedToolRunIsNotChecked() {
        let runner = ScriptedRunner([CommandResult(status: 1, output: "")])
        XCTAssertThrowsError(try SudoSleepFlag(runner: runner, toolPath: tool).write(true)) { error in
            XCTAssertEqual(error as? PrivilegedToolError, PrivilegedToolError(command: .disableSleep(true), status: 1))
        }
        XCTAssertEqual(runner.calls.count, 1)
    }

    func testAValueThatDidNotChangeFails() {
        let runner = ScriptedRunner([ok, pmset(sleepDisabled: 0)])
        XCTAssertThrowsError(try SudoSleepFlag(runner: runner, toolPath: tool).write(true)) { error in
            XCTAssertEqual(error as? SleepFlagError, .notApplied(expected: true))
        }
    }
}

final class SudoPowerEventsTests: XCTestCase {
    private let wake = Date(timeIntervalSince1970: 1_800_000_000)

    func testReadsEventsWithoutTheTool() throws {
        let event = PowerEvent(time: wake, owner: "other", type: "wake")
        let runner = ScriptedRunner([])
        let events = SudoPowerEvents(reader: FixedEvents(list: [event]), runner: runner, toolPath: tool)
        XCTAssertEqual(try events.events(), [event])
        XCTAssertTrue(runner.calls.isEmpty)
    }

    func testSchedulesAndCancelsThroughTheTool() throws {
        let runner = ScriptedRunner([ok, ok])
        let events = SudoPowerEvents(reader: FixedEvents(list: []), runner: runner, toolPath: tool)
        try events.scheduleWake(at: wake)
        try events.cancelWake(at: wake.addingTimeInterval(86_400))
        XCTAssertEqual(runner.calls.map(\.path), [sudo, sudo])
        XCTAssertEqual(runner.calls.map(\.arguments), [
            ["-n", tool, "schedule-wake", "1800000000"],
            ["-n", tool, "cancel-wake", "1800086400"],
        ])
    }

    func testAFailedWakeThrows() {
        let runner = ScriptedRunner([CommandResult(status: 1, output: "")])
        let events = SudoPowerEvents(reader: FixedEvents(list: []), runner: runner, toolPath: tool)
        XCTAssertThrowsError(try events.scheduleWake(at: wake)) { error in
            XCTAssertEqual(error as? PrivilegedToolError, PrivilegedToolError(command: .scheduleWake(wake), status: 1))
        }
    }

    func testTheSchedulerKeepsItsWakesThroughTheTool() {
        let other = PowerEvent(time: wake, owner: "other", type: "wake")
        let stale = PowerEvent(time: wake.addingTimeInterval(3_600), owner: WakeSchedule.owner, type: WakeSchedule.wakeType)
        let runner = ScriptedRunner([ok, ok, ok])
        let events = SudoPowerEvents(reader: FixedEvents(list: [other, stale]), runner: runner, toolPath: tool)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let scheduler = WakeScheduler(events: events, now: { self.wake }, calendar: { calendar })
        // 1800000000 is 2027-01-15 08:00 UTC, so 07:30 comes next on the 16th and the 17th.
        XCTAssertEqual(scheduler.set(minuteOfDay: 7 * 60 + 30), .ok)
        XCTAssertEqual(runner.calls.map(\.arguments), [
            ["-n", tool, "schedule-wake", "1800084600"],
            ["-n", tool, "schedule-wake", "1800171000"],
            ["-n", tool, "cancel-wake", "1800003600"],
        ])
    }
}
