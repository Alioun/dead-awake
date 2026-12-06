@testable import LidAwakeCLIKit
import LidAwakeShared
import XCTest

final class ToolCommandTests: XCTestCase {
    private func parse(_ arguments: String...) -> Result<ToolCommand, ToolCommand.UsageError> {
        ToolCommand.parse(arguments)
    }

    private func assertUsageError(_ result: Result<ToolCommand, ToolCommand.UsageError>, file: StaticString = #filePath, line: UInt = #line) {
        if case .success(let command) = result {
            XCTFail("expected a usage error, got \(command)", file: file, line: line)
        }
    }

    func testRunTakesTheCommandAfterTheSeparator() {
        XCTAssertEqual(parse("run", "--", "make", "release"), .success(.run(name: nil, notify: false, command: ["make", "release"])))
    }

    func testRunKeepsTheCommandsOwnOptions() {
        XCTAssertEqual(
            parse("run", "--notify", "--", "rsync", "-a", "--notify", "src/", "dst/"),
            .success(.run(name: nil, notify: true, command: ["rsync", "-a", "--notify", "src/", "dst/"]))
        )
    }

    func testRunTakesANameInEitherSpelling() {
        XCTAssertEqual(parse("run", "--name", "nightly", "--", "make"), .success(.run(name: "nightly", notify: false, command: ["make"])))
        XCTAssertEqual(parse("run", "--name=nightly", "--notify", "--", "make"), .success(.run(name: "nightly", notify: true, command: ["make"])))
    }

    func testRunAcceptsACommandWithoutTheSeparator() {
        XCTAssertEqual(parse("run", "make", "-j8"), .success(.run(name: nil, notify: false, command: ["make", "-j8"])))
    }

    func testRunRefusesAMissingCommandOrAnUnknownOption() {
        assertUsageError(parse("run"))
        assertUsageError(parse("run", "--notify", "--"))
        assertUsageError(parse("run", "--name"))
        assertUsageError(parse("run", "--name", "", "--", "make"))
        assertUsageError(parse("run", "--quiet", "--", "make"))
    }

    func testStatus() {
        XCTAssertEqual(parse("status"), .success(.status(json: false)))
        XCTAssertEqual(parse("status", "--json"), .success(.status(json: true)))
        assertUsageError(parse("status", "--yaml"))
    }

    func testModeAcceptsAutoAndAutomatic() {
        XCTAssertEqual(parse("mode", "off"), .success(.mode(.off)))
        XCTAssertEqual(parse("mode", "auto"), .success(.mode(.automatic)))
        XCTAssertEqual(parse("mode", "automatic"), .success(.mode(.automatic)))
        XCTAssertEqual(parse("mode", "on"), .success(.mode(.on)))
        assertUsageError(parse("mode"))
        assertUsageError(parse("mode", "always"))
        assertUsageError(parse("mode", "on", "off"))
    }

    func testReport() {
        XCTAssertEqual(parse("report", "nightly build", "working"), .success(.report(name: "nightly build", state: .working)))
        XCTAssertEqual(parse("report", "x", "waiting"), .success(.report(name: "x", state: .waiting)))
        XCTAssertEqual(parse("report", "x", "done"), .success(.report(name: "x", state: .done)))
        assertUsageError(parse("report", "x"))
        assertUsageError(parse("report", "x", "finished"))
        assertUsageError(parse("report", " ", "done"))
    }

    func testHookNamesTheAgent() {
        XCTAssertEqual(parse("hook", "claude-code"), .success(.hook(.claudeCode)))
        XCTAssertEqual(parse("hook", "codex"), .success(.hook(.codex)))
        assertUsageError(parse("hook"))
        assertUsageError(parse("hook", "cursor"))
        assertUsageError(parse("hook", "codex", "extra"))
    }

    func testHelpAndUnknownCommands() {
        XCTAssertEqual(parse(), .success(.help))
        XCTAssertEqual(parse("--help"), .success(.help))
        XCTAssertEqual(parse("help"), .success(.help))
        assertUsageError(parse("start"))
    }

    func testRunNameIsTheProgramsFileNameWithoutArguments() {
        XCTAssertEqual(RunName.of(["/usr/bin/make", "release"]), "make")
        // An agent's prompt in the arguments must never reach the status.
        XCTAssertEqual(RunName.of(["claude", "-p", "private prompt"]), "claude")
    }

    func testPlainStatusListsRunningSessions() {
        let start = Date(timeIntervalSince1970: 1_795_996_800)
        let snapshot = StatusSnapshot(
            mode: .automatic,
            keepingAwake: true,
            paused: false,
            sleepsAt: start.addingTimeInterval(1800),
            sessions: [
                .init(id: "a", kind: .namedRun, name: "make release", folder: "/tmp/app", state: .working, startedAt: start, changedAt: start),
                .init(id: "b", kind: .agent, name: "claude", folder: nil, state: .waiting, startedAt: start, changedAt: start),
                .init(id: "c", kind: .build, name: "old", folder: nil, state: .finished, startedAt: start, changedAt: start),
            ]
        )
        XCTAssertEqual(StatusText.plain(snapshot, timeZone: TimeZone(identifier: "UTC")!), """
        Mode: Automatic, keeping the Mac awake
        Sleeps at 00:30
        working make release (/tmp/app, since 00:00)
        waiting claude (since 00:00)
        """)
    }

    func testPlainStatusWithoutSessions() {
        let snapshot = StatusSnapshot(mode: .off, keepingAwake: false, paused: false, sleepsAt: nil, sessions: [])
        XCTAssertEqual(StatusText.plain(snapshot), "Mode: Off\nNo sessions are running.")
    }

    func testEnclosingAppOfTheBundledTool() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let macOS = folder.appendingPathComponent("Dead Awake.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let tool = macOS.appendingPathComponent("dead-awake")
        FileManager.default.createFile(atPath: tool.path, contents: Data())
        let link = folder.appendingPathComponent("dead-awake")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: tool)

        let app = (folder.appendingPathComponent("Dead Awake.app").path as NSString).resolvingSymlinksInPath
        XCTAssertEqual(AppLauncher.enclosingApp(of: link.path), app)
        XCTAssertEqual(AppLauncher.enclosingApp(of: tool.path), app)
        XCTAssertNil(AppLauncher.enclosingApp(of: "/usr/local/bin/dead-awake-dev"))
    }
}

final class ChildProcessTests: XCTestCase {
    func testPassesTheExitCodeThrough() {
        XCTAssertEqual(ChildProcess.run(["/bin/sh", "-c", "exit 3"]), .exited(3))
        XCTAssertEqual(ChildProcess.run(["true"]), .exited(0))
    }

    func testReportsTheSignalThatEndedTheCommand() {
        let outcome = ChildProcess.run(["/bin/sh", "-c", "kill -TERM $$"])
        XCTAssertEqual(outcome, .signaled(SIGTERM))
        XCTAssertEqual(outcome.exitCode, 128 + SIGTERM)
    }

    func testAMissingCommandIsNotFound() {
        let outcome = ChildProcess.run(["dead-awake-no-such-command-\(UUID().uuidString)"])
        XCTAssertEqual(outcome, .notFound)
        XCTAssertEqual(outcome.exitCode, 127)
    }

    func testTheCommandGetsSignalsBackAtTheirDefault() {
        // An ignored signal would carry over through exec, and the shell would survive its own SIGINT.
        signal(SIGINT, SIG_IGN)
        defer { signal(SIGINT, SIG_DFL) }
        XCTAssertEqual(ChildProcess.run(["/bin/sh", "-c", "kill -INT $$; exit 0"]), .signaled(SIGINT))
    }

    func testTheCommandGetsOnlyTheGivenEnvironment() throws {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        let outcome = ChildProcess.run(
            ["/bin/sh", "-c", "echo \"$KEPT,${HOME-unset}\" > \"$OUT\""],
            environment: ["OUT=\(output.path)", "KEPT=yes"]
        )
        XCTAssertEqual(outcome, .exited(0))
        XCTAssertEqual(try String(contentsOf: output), "yes,unset\n")
    }
}
