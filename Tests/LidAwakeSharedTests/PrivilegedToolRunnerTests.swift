import XCTest
@testable import LidAwakeShared

private final class ScriptedRunner: CommandRunning {
    var results: [CommandResult]
    private(set) var calls: [(path: String, arguments: [String])] = []

    init(_ results: [CommandResult]) {
        self.results = results
    }

    func run(_ path: String, _ arguments: [String], timeout: TimeInterval) throws -> CommandResult {
        calls.append((path, arguments))
        return results.removeFirst()
    }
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
