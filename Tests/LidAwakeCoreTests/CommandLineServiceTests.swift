import LidAwakeShared
import XCTest
@testable import LidAwakeCore

@MainActor
final class CommandLineServiceTests: XCTestCase {
    private var registry: SessionRegistry!
    private var selected: [MainSwitch] = []
    private var refusal: String?
    private var finished: [CommandLineService.FinishedRun] = []
    private var service: CommandLineService!

    override func setUp() async throws {
        registry = SessionRegistry(now: { Date(timeIntervalSince1970: 1_795_996_800) })
        selected = []
        refusal = nil
        finished = []
        service = CommandLineService(
            registry: registry,
            snapshot: { [unowned self] in
                StatusSnapshot(sessions: registry.sessions, mode: .automatic, keepingAwake: false, paused: false, sleepsAt: nil)
            },
            selectMode: { [unowned self] mode in
                selected.append(mode)
                return refusal
            },
            runFinished: { [unowned self] in finished.append($0) }
        )
    }

    func testARunHoldsASessionUntilItFinishes() async {
        let begin = await service.handle(.beginRun(name: "make release", folder: "/tmp/app"), connection: 1)
        XCTAssertEqual(begin, .done)
        XCTAssertEqual(registry.running.map(\.name), ["make release"])
        XCTAssertEqual(registry.running.first?.kind, .namedRun)
        XCTAssertEqual(registry.running.first?.projectFolder, "/tmp/app")
        XCTAssertTrue(registry.isAnyWorking)

        let finish = await service.handle(.finishRun(exitCode: 2, notify: true), connection: 1)
        XCTAssertEqual(finish, .done)
        XCTAssertFalse(registry.isAnyWorking)
        XCTAssertEqual(finished, [CommandLineService.FinishedRun(name: "make release", exitCode: 2, notify: true)])
    }

    func testAClosedConnectionEndsItsRunOnly() async {
        _ = await service.handle(.beginRun(name: "one", folder: nil), connection: 1)
        _ = await service.handle(.beginRun(name: "two", folder: nil), connection: 2)
        service.connectionClosed(1)
        XCTAssertEqual(registry.running.map(\.name), ["two"])
        XCTAssertTrue(finished.isEmpty, "a killed run sends no alert")
    }

    func testFinishWithoutARunIsRefused() async {
        let reply = await service.handle(.finishRun(exitCode: 0, notify: false), connection: 7)
        guard case .refused = reply else { return XCTFail("got \(reply)") }
    }

    func testReportsUpdateOneSessionPerName() async {
        _ = await service.handle(.report(name: "nightly", state: .working, folder: "/srv"), connection: 1)
        _ = await service.handle(.report(name: "nightly", state: .waiting, folder: nil), connection: 2)
        XCTAssertEqual(registry.running.count, 1)
        XCTAssertEqual(registry.running.first?.state, .waiting)
        XCTAssertEqual(registry.running.first?.projectFolder, "/srv")
        XCTAssertFalse(registry.isAnyWorking)

        _ = await service.handle(.report(name: "nightly", state: .done, folder: nil), connection: 3)
        XCTAssertTrue(registry.running.isEmpty)
        let again = await service.handle(.report(name: "nightly", state: .done, folder: nil), connection: 3)
        XCTAssertEqual(again, .done, "a repeated done changes nothing")
    }

    func testAReportOutlivesItsConnection() async {
        _ = await service.handle(.report(name: "deploy", state: .working, folder: nil), connection: 1)
        service.connectionClosed(1)
        XCTAssertEqual(registry.running.map(\.name), ["deploy"])
    }

    func testNamesAreTrimmedAndCutAndMustNotBeEmpty() async {
        let empty = await service.handle(.report(name: "  ", state: .working, folder: nil), connection: 1)
        guard case .refused = empty else { return XCTFail("got \(empty)") }
        _ = await service.handle(.beginRun(name: " " + String(repeating: "x", count: 500), folder: nil), connection: 1)
        XCTAssertEqual(registry.running.first?.name.count, CommandLineService.maximumNameLength)
    }

    func testLongReportNamesWithTheSameStartStayApart() async {
        let start = String(repeating: "x", count: CommandLineService.maximumNameLength)
        _ = await service.handle(.report(name: start + " first", state: .working, folder: nil), connection: 1)
        _ = await service.handle(.report(name: start + " second", state: .working, folder: nil), connection: 1)
        XCTAssertEqual(registry.running.count, 2)
        _ = await service.handle(.report(name: start + " second", state: .done, folder: nil), connection: 1)
        XCTAssertTrue(registry.isAnyWorking, "the first report still works")
        XCTAssertEqual(registry.running.first?.name, start)
    }

    private func hook(_ session: String, _ state: ReportState, agent: HookAgent = .claudeCode, folder: String? = "/tmp/app", pid: Int32? = 40) async -> CommandLineReply {
        await service.handle(.hook(HookReport(agent: agent, session: session, state: state, folder: folder, pid: pid, startTime: 7)), connection: 9)
    }

    func testAHookHoldsOneAgentSessionPerSessionID() async {
        let first = await hook("s1", .working)
        XCTAssertEqual(first, .done)
        _ = await hook("s2", .waiting, agent: .codex, folder: "/tmp/other", pid: 41)
        _ = await hook("s3", .working, folder: "/tmp/app", pid: 42)
        XCTAssertEqual(registry.running.map(\.id), ["hook:claude-code:s1", "hook:codex:s2", "hook:claude-code:s3"])
        let session = registry.session(id: "hook:claude-code:s1")
        XCTAssertEqual(session?.kind, .agent)
        XCTAssertEqual(session?.name, "Claude Code")
        XCTAssertEqual(session?.projectFolder, "/tmp/app")
        XCTAssertEqual(session?.process, WorkSession.Process(pid: 40, startTime: 7))
        XCTAssertEqual(registry.session(id: "hook:codex:s2")?.state, .waiting)

        _ = await hook("s1", .waiting)
        XCTAssertEqual(registry.session(id: "hook:claude-code:s1")?.state, .waiting)
        _ = await hook("s1", .done)
        XCTAssertEqual(registry.session(id: "hook:claude-code:s1")?.state, .finished)
        _ = await hook("s1", .working)
        XCTAssertEqual(registry.session(id: "hook:claude-code:s1")?.state, .working, "the next prompt starts it again")
    }

    func testAHookInTheHomeFolderNamesNoProject() async {
        service = CommandLineService(
            registry: registry,
            snapshot: { StatusSnapshot(mode: .automatic, keepingAwake: false, paused: false, sleepsAt: nil, sessions: []) },
            selectMode: { _ in nil },
            homeDirectory: "/Users/me"
        )
        _ = await hook("s1", .working, folder: "/Users/me/")
        XCTAssertNil(registry.session(id: "hook:claude-code:s1")?.projectFolder)
    }

    func testDoneForAnUnknownSessionAddsNothing() async {
        let reply = await hook("never", .done)
        XCTAssertEqual(reply, .done)
        XCTAssertTrue(registry.sessions.isEmpty)
    }

    func testAHookWithoutASessionIsRefused() async {
        guard case .refused = await hook(" ", .working) else { return XCTFail("expected a refusal") }
    }

    func testModeReturnsTheStatusOrTheRefusal() async {
        let moved = await service.handle(.setMode(.on), connection: 1)
        guard case .status = moved else { return XCTFail("got \(moved)") }
        refusal = "Approval needed"
        let refused = await service.handle(.setMode(.off), connection: 1)
        XCTAssertEqual(refused, .refused("Approval needed"))
        XCTAssertEqual(selected, [.on, .off])
    }

    func testRequestsWaitUntilTheSwitchIsRestored() async {
        var release: CheckedContinuation<Void, Never>?
        var isReady = false
        let gated = CommandLineService(
            registry: registry,
            snapshot: { StatusSnapshot(mode: .off, keepingAwake: false, paused: false, sleepsAt: nil, sessions: []) },
            selectMode: { [unowned self] mode in
                XCTAssertTrue(isReady, "the switch moved before the launch restore ended")
                selected.append(mode)
                return nil
            },
            waitUntilReady: {
                guard !isReady else { return }
                await withCheckedContinuation { release = $0 }
            }
        )
        let request = Task { await gated.handle(.setMode(.off), connection: 1) }
        for _ in 0..<100 where release == nil {
            await Task.yield()
        }
        XCTAssertTrue(selected.isEmpty)
        isReady = true
        release?.resume()
        _ = await request.value
        XCTAssertEqual(selected, [.off])
    }

    func testSnapshotMapsEverySessionField() {
        let start = Date(timeIntervalSince1970: 100)
        let session = WorkSession(id: "x", kind: .sleepAssertion, name: "caffeinate", projectFolder: "/a", state: .waiting, startedAt: start, changedAt: start.addingTimeInterval(5))
        let snapshot = StatusSnapshot(sessions: [session], mode: .on, keepingAwake: true, paused: true, sleepsAt: nil)
        XCTAssertEqual(snapshot.mode, .on)
        XCTAssertEqual(snapshot.sessions, [
            StatusSnapshot.Session(id: "x", kind: .sleepAssertion, name: "caffeinate", folder: "/a", state: .waiting, startedAt: start, changedAt: start.addingTimeInterval(5)),
        ])
        for kind in WorkSession.Kind.allCases {
            XCTAssertEqual(StatusSnapshot.Kind(kind).rawValue, kind.rawValue)
        }
        for state in WorkSession.State.allCases {
            XCTAssertEqual(StatusSnapshot.State(state).rawValue, state.rawValue)
        }
        for position in SwitchPosition.allCases {
            XCTAssertEqual(MainSwitch(position).position, position)
        }
    }
}

/// The server over a real socket in a temporary folder, as the tool reaches it.
@MainActor
final class CommandLineServerTests: XCTestCase {
    private var folder: String!
    private var path: String!
    private var registry: SessionRegistry!
    private var server: CommandLineServer!

    override func setUp() async throws {
        // Short, because a socket path holds at most 103 bytes.
        folder = "/tmp/da-\(UUID().uuidString.prefix(8))"
        path = folder + "/cli.sock"
        registry = SessionRegistry()
        let service = CommandLineService(
            registry: registry,
            snapshot: { [unowned self] in
                StatusSnapshot(sessions: registry.sessions, mode: .off, keepingAwake: false, paused: false, sleepsAt: nil)
            },
            selectMode: { _ in nil }
        )
        server = CommandLineServer(
            path: path,
            handle: { request, connection in await service.handle(request, connection: connection) },
            closed: { connection in service.connectionClosed(connection) }
        )
        try server.start()
    }

    override func tearDown() async throws {
        server.stop()
        try? FileManager.default.removeItem(atPath: folder)
    }

    /// Blocking socket calls run off the main actor, which answers the requests.
    private nonisolated func exchange(_ connection: LineConnection, _ request: CommandLineRequest) async throws -> CommandLineReply? {
        try await Task.detached {
            try connection.send(request)
            return try connection.receive(CommandLineReply.self)
        }.value
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(condition())
    }

    func testTheSocketIsTheUsersOnly() throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(attributes[.type] as? FileAttributeType, .typeSocket)
    }

    func testStatusOverTheSocket() async throws {
        let connection = try CommandLineSocket.connect(to: path)
        let reply = try await exchange(connection, .status)
        guard case .status(let snapshot) = reply else { return XCTFail("got \(String(describing: reply))") }
        XCTAssertEqual(snapshot.mode, .off)
        XCTAssertEqual(snapshot.schema, 1)
    }

    func testAKilledRunEndsItsSession() async throws {
        let connection = try CommandLineSocket.connect(to: path)
        let reply = try await exchange(connection, .beginRun(name: "sleep 600", folder: nil))
        XCTAssertEqual(reply, .done)
        XCTAssertTrue(registry.isAnyWorking)
        connection.close()
        try await waitUntil { !registry.isAnyWorking }
    }

    func testAnUnreadableLineIsRefusedAndTheConnectionStaysOpen() async throws {
        let connection = try CommandLineSocket.connect(to: path)
        let reply = try await exchange(connection, CommandLineRequest.status)
        guard case .status = reply else { return XCTFail() }
        let garbage = try await Task.detached { () -> CommandLineReply? in
            try connection.send(["nonsense": true])
            return try connection.receive(CommandLineReply.self)
        }.value
        guard case .refused = garbage else { return XCTFail("got \(String(describing: garbage))") }
        let after = try await exchange(connection, .status)
        guard case .status = after else { return XCTFail() }
    }

    func testASecondServerFindsTheFirstAndAStaleSocketIsReplaced() throws {
        let second = CommandLineServer(path: path, handle: { _, _ in .done }, closed: { _ in })
        XCTAssertThrowsError(try second.start()) { error in
            XCTAssertEqual(error as? CommandLineServer.StartError, .alreadyServed)
        }
        server.stop()
        // A socket file left behind by a crash, with nobody listening.
        let stale = try CommandLineSocket.listen(at: path)
        close(stale)
        XCTAssertNoThrow(try second.start())
        second.stop()
    }
}

@MainActor
final class CommandLineToolInstallerTests: XCTestCase {
    private let bundle = URL(fileURLWithPath: "/Applications/Dead Awake.app")
    private let bundledTool = "/Applications/Dead Awake.app/Contents/MacOS/dead-awake"

    func testInstalledOnlyWhenTheLinkPointsAtThisBundle() {
        XCTAssertTrue(CommandLineToolLink.isInstalled(linkDestination: bundledTool, bundledTool: bundledTool))
        XCTAssertFalse(CommandLineToolLink.isInstalled(linkDestination: "/Users/me/Downloads/Dead Awake.app/Contents/MacOS/dead-awake", bundledTool: bundledTool))
        XCTAssertFalse(CommandLineToolLink.isInstalled(linkDestination: nil, bundledTool: bundledTool))
    }

    func testTheScriptLinksTheToolAndKeepsARealFile() {
        XCTAssertEqual(
            CommandLineToolLink.shell(bundledTool: bundledTool),
            "[ -x '\(bundledTool)' ] || exit 2; "
                + "if [ -e '/usr/local/bin/dead-awake' ] && [ ! -L '/usr/local/bin/dead-awake' ]; then exit 3; fi; "
                + "/bin/mkdir -p /usr/local/bin && /bin/ln -sfh '\(bundledTool)' '/usr/local/bin/dead-awake'"
        )
    }

    func testTheScriptQuotesAnAppPathWithAQuote() {
        let shell = CommandLineToolLink.shell(bundledTool: "/Users/me/Apps/Me's.app/Contents/MacOS/dead-awake")
        XCTAssertTrue(shell.contains("'/Users/me/Apps/Me'\\''s.app/Contents/MacOS/dead-awake'"), shell)
    }

    func testTheScriptRunsAgainstARealLink() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let tool = folder + "/tool"
        FileManager.default.createFile(atPath: tool, contents: Data(), attributes: [.posixPermissions: 0o755])
        let link = folder + "/dead-awake"
        let shell = CommandLineToolLink.shell(bundledTool: tool)
            .replacingOccurrences(of: CommandLineToolLink.installedPath, with: link)
            .replacingOccurrences(of: "/bin/mkdir -p /usr/local/bin && ", with: "")

        XCTAssertEqual(try run(shell), 0)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link), tool)
        XCTAssertEqual(try run(shell), 0, "an existing link is replaced")

        try FileManager.default.removeItem(atPath: link)
        FileManager.default.createFile(atPath: link, contents: Data("mine".utf8))
        XCTAssertEqual(try run(shell), 3)
        XCTAssertEqual(try String(contentsOfFile: link), "mine")
    }

    private func run(_ shell: String) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", shell]
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    func testInstallReportsEachOutcome() {
        var destination: String?
        var result = AdminShellResult.succeeded
        var scripts: [String] = []
        let installer = CommandLineToolInstaller(
            bundleURL: bundle,
            linkDestination: { destination },
            runAdminShell: { shell in
                scripts.append(shell)
                if result == .succeeded {
                    destination = self.bundledTool
                }
                return result
            }
        )
        XCTAssertFalse(installer.isInstalled)

        result = .failed(status: 3, message: nil)
        installer.install()
        XCTAssertFalse(installer.isInstalled)
        XCTAssertEqual(installer.failure, "Another file is already at /usr/local/bin/dead-awake.")

        result = .cancelled
        installer.install()
        XCTAssertNil(installer.failure)

        result = .failed(status: 1, message: "boom")
        installer.install()
        XCTAssertEqual(installer.failure, "The command line tool could not be installed.")

        result = .succeeded
        installer.install()
        XCTAssertTrue(installer.isInstalled)
        XCTAssertNil(installer.failure)
        XCTAssertEqual(scripts.count, 4)
        XCTAssertEqual(scripts.first, CommandLineToolLink.shell(bundledTool: bundledTool))
    }
}
