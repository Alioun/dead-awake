import LidAwakeShared
import XCTest
@testable import LidAwakeCore

private func process(
    _ pid: Int32,
    _ name: String,
    parent: Int32 = 1,
    path: String? = nil,
    cpu: Double = 0,
    started: UInt64 = 1
) -> ProcessTime {
    ProcessTime(
        pid: pid,
        startTime: started,
        name: name,
        cpuTime: UInt64(cpu * 1000),
        parentPID: parent,
        path: path ?? "/usr/local/bin/\(name)",
        cpuSecondsWithReaped: cpu
    )
}

private func reading(
    at time: TimeInterval,
    _ processes: [ProcessTime]?,
    requests: [SleepRequest]? = [],
    busy: Double? = nil,
    details: [Int32: AgentDetails] = [:],
    apps: [String] = []
) -> ScanReading {
    ScanReading(
        time: time,
        processes: processes,
        sleepRequests: requests,
        cpuBusySeconds: busy,
        agentDetails: details,
        watchedAppPaths: apps,
        ownPathPrefix: "/Applications/Dead Awake.app/",
        homeDirectory: "/Users/me"
    )
}

private func assertion(_ pid: Int32?, _ name: String, kind: String = "PreventUserIdleSystemSleep") -> SleepRequest {
    SleepRequest(kind: kind, processName: name, executablePath: "/usr/local/bin/\(name)", pid: pid)
}

private let t3Path = "/Applications/T3 Code (Nightly).app/Contents/MacOS/T3 Code (Nightly)"
private let t3HelperPath = "/Applications/T3 Code.app/Contents/Frameworks/T3 Code Helper (Renderer).app/Contents/MacOS/T3 Code Helper (Renderer)"

final class AgentKindTests: XCTestCase {
    func testAgentsByProcessName() {
        XCTAssertEqual(AgentKind.of(process(1, "claude")), .claudeCode)
        XCTAssertEqual(AgentKind.of(process(1, "codex")), .codex)
        XCTAssertNil(AgentKind.of(process(1, "node")))
        XCTAssertEqual(AgentKind.of(process(1, "2.1.337", path: "/Users/me/.local/share/claude/versions/2.1.337")), .claudeCode)
        XCTAssertNil(AgentKind.of(process(1, "Claude", path: "/Applications/Claude.app/Contents/MacOS/Claude")))
    }

    func testT3CodeByItsMainExecutableOnly() {
        XCTAssertEqual(AgentKind.of(process(1, "T3 Code (Nightly)", path: t3Path)), .t3Code)
        XCTAssertEqual(AgentKind.of(process(1, "T3 Code", path: "/Applications/T3 Code.app/Contents/MacOS/T3 Code")), .t3Code)
        XCTAssertNil(AgentKind.of(process(1, "T3 Code Helper (Renderer)", path: t3HelperPath)))
    }

    func testClaudeCodeLogFolder() {
        XCTAssertEqual(
            AgentLogs.claudeCodeFolder(for: "/Users/me/.t3/scratch", home: "/Users/me"),
            "/Users/me/.claude/projects/-Users-me--t3-scratch"
        )
    }
}

final class DetectionRulesTests: XCTestCase {
    // MARK: Process scan

    func testEachAgentProcessIsASessionWithItsProjectFolder() throws {
        var rules = DetectionRules()
        let sessions = try XCTUnwrap(rules.step(reading(
            at: 0,
            [process(10, "claude", started: 7), process(11, "codex"), process(12, "zsh")],
            details: [
                10: AgentDetails(workingDirectory: "/Users/me/projects/dead-awake"),
                11: AgentDetails(workingDirectory: "/Users/me"),
            ]
        )))
        XCTAssertEqual(sessions, [
            DetectedSession(
                id: "detected:agent:10:7",
                kind: .agent,
                name: "Claude Code",
                projectFolder: "/Users/me/projects/dead-awake",
                state: .waiting,
                process: WorkSession.Process(pid: 10, startTime: 7)
            ),
            DetectedSession(
                id: "detected:agent:11:1",
                kind: .agent,
                name: "Codex",
                projectFolder: nil,
                state: .waiting,
                process: WorkSession.Process(pid: 11, startTime: 1)
            ),
        ])
    }

    func testProcessorUseMakesAnAgentWorkForAMinute() {
        var rules = DetectionRules()
        func state(at time: TimeInterval, cpu: Double) -> WorkSession.State? {
            rules.step(reading(at: time, [process(10, "claude", cpu: cpu)]))?.first?.state
        }
        XCTAssertEqual(state(at: 0, cpu: 5), .waiting, "the first scan has nothing to compare with")
        XCTAssertEqual(state(at: 10, cpu: 5.4), .waiting, "0.04 cores")
        XCTAssertEqual(state(at: 20, cpu: 6.0), .working, "0.06 cores")
        XCTAssertEqual(state(at: 80, cpu: 6.0), .working, "60 seconds after the last activity")
        XCTAssertEqual(state(at: 81, cpu: 6.0), .waiting)
    }

    func testWhatAnAgentStartedCountsButAnotherAgentDoesNot() {
        var rules = DetectionRules()
        _ = rules.step(reading(at: 0, [
            process(10, "claude"), process(11, "swift-build", parent: 10), process(20, "claude"), process(21, "claude", parent: 20),
        ]))
        let sessions = rules.step(reading(at: 10, [
            process(10, "claude"), process(11, "swift-build", parent: 10, cpu: 8),
            process(20, "claude"), process(21, "claude", parent: 20, cpu: 8),
        ]))
        XCTAssertEqual(sessions?.map(\.state), [.working, .waiting, .working])
    }

    func testOnlyWhatAnAgentStartedMakesItsChildrenBusy() {
        var rules = DetectionRules()
        _ = rules.step(reading(at: 0, [process(10, "claude"), process(11, "make", parent: 10), process(20, "claude")]))
        let sessions = rules.step(reading(at: 10, [
            process(10, "claude"), process(11, "make", parent: 10, cpu: 8), process(20, "claude", cpu: 8),
        ]))
        XCTAssertEqual(sessions?.map(\.childrenBusy), [true, false], "the agent's own processor time is not its children's")
        let later = rules.step(reading(at: 20, [process(10, "claude", cpu: 8), process(20, "claude", cpu: 8)]))
        XCTAssertEqual(later?.first?.childrenBusy, true, "busy children count for a minute")
        let idle = rules.step(reading(at: 71, [process(10, "claude", cpu: 8), process(20, "claude", cpu: 8)]))
        XCTAssertEqual(idle?.first?.childrenBusy, false, "a child that ended counts as idle after a minute")
    }

    func testASleepRequestOfWhatAnAgentStartedMakesItsChildrenBusy() {
        var rules = DetectionRules()
        let sessions = rules.step(reading(
            at: 0,
            [process(10, "claude"), process(11, "caffeinate", parent: 10)],
            requests: [assertion(11, "caffeinate")]
        ))
        XCTAssertEqual(sessions?.map(\.childrenBusy), [true])
    }

    func testQuietForCountsFromTheLastActivityOrTheFirstScan() {
        var rules = DetectionRules()
        XCTAssertEqual(rules.step(reading(at: 0, [process(10, "claude")]))?.first?.quietFor, 0)
        XCTAssertEqual(rules.step(reading(at: 100, [process(10, "claude")]))?.first?.quietFor, 100)
        XCTAssertEqual(rules.step(reading(at: 110, [process(10, "claude", cpu: 5)]))?.first?.quietFor, 0)
        XCTAssertEqual(rules.step(reading(at: 1_010, [process(10, "claude", cpu: 5)]))?.first?.quietFor, 900)
    }

    func testT3CodeWorksByItsAssertionNotItsProcessorUse() {
        var rules = DetectionRules()
        let t3 = { (cpu: Double) in process(30, "T3 Code (Nightly)", path: t3Path, cpu: cpu) }
        _ = rules.step(reading(at: 0, [t3(0)]))
        XCTAssertEqual(rules.step(reading(at: 10, [t3(50)]))?.map(\.state), [.waiting])
        let held = SleepRequest(kind: "PreventUserIdleSystemSleep", processName: "T3 Code (Nightly)", executablePath: t3Path, pid: 30)
        let sessions = rules.step(reading(at: 20, [t3(50)], requests: [held]))
        XCTAssertEqual(sessions?.map(\.name), ["T3 Code"], "the assertion shows once, as T3 Code")
        XCTAssertEqual(sessions?.map(\.state), [.working])
    }

    func testAChangedSessionLogMakesAnAgentWork() {
        var rules = DetectionRules()
        let first = Date(timeIntervalSince1970: 1_000)
        func state(at time: TimeInterval, log: Date) -> WorkSession.State? {
            rules.step(reading(
                at: time,
                [process(11, "codex")],
                details: [11: AgentDetails(workingDirectory: nil, logModified: log)]
            ))?.first?.state
        }
        XCTAssertEqual(state(at: 0, log: first), .waiting)
        XCTAssertEqual(state(at: 10, log: first), .waiting)
        XCTAssertEqual(state(at: 20, log: first + 15), .working)
    }

    // MARK: Sleep assertions

    func testAnAssertionIsASessionUnderItsProcessName() {
        var rules = DetectionRules()
        let sessions = rules.step(reading(
            at: 0,
            [process(40, "caffeinate", started: 3)],
            requests: [assertion(40, "caffeinate"), assertion(40, "caffeinate"), assertion(nil, "backupd-helper")]
        ))
        XCTAssertEqual(sessions, [
            DetectedSession(
                id: "detected:assertion:40:3",
                kind: .sleepAssertion,
                name: "caffeinate",
                process: WorkSession.Process(pid: 40, startTime: 3)
            ),
            DetectedSession(id: "detected:assertion:backupd-helper", kind: .sleepAssertion, name: "backupd-helper"),
        ])
    }

    func testAnAssertionFromWhatAnAgentStartedGoesToTheAgent() {
        var rules = DetectionRules()
        let sessions = rules.step(reading(
            at: 0,
            [process(10, "claude"), process(11, "zsh", parent: 10), process(12, "caffeinate", parent: 11)],
            requests: [assertion(12, "caffeinate")]
        ))
        XCTAssertEqual(sessions?.map(\.name), ["Claude Code"])
        XCTAssertEqual(sessions?.map(\.state), [.working])
    }

    func testOwnSystemAndDisplayAssertionsDoNotCount() {
        var rules = DetectionRules()
        let sessions = rules.step(reading(at: 0, [], requests: [
            SleepRequest(
                kind: "PreventUserIdleSystemSleep",
                processName: "Dead Awake",
                executablePath: "/Applications/Dead Awake.app/Contents/MacOS/Dead Awake"
            ),
            SleepRequest(kind: "PreventUserIdleSystemSleep", processName: "powerd", executablePath: "/System/Library/powerd"),
            assertion(50, "player", kind: "PreventUserIdleDisplaySleep"),
        ]))
        XCTAssertEqual(sessions, [])
    }

    // MARK: Builds

    func testLoadAboveOneAndAHalfCoresIsABuild() {
        let start = [process(60, "cc1"), process(61, "Mail")]
        let end = [process(60, "cc1", cpu: 70), process(61, "Mail", cpu: 2)]

        var atThreshold = DetectionRules()
        _ = atThreshold.step(reading(at: 0, start, busy: 1_000))
        XCTAssertEqual(atThreshold.step(reading(at: 60, end, busy: 1_090)), [], "1.5 cores is not above 1.5")

        var above = DetectionRules()
        _ = above.step(reading(at: 0, start, busy: 1_000))
        XCTAssertEqual(above.step(reading(at: 60, end, busy: 1_090.6)), [
            DetectedSession(id: "detected:build", kind: .build, name: "Build running: cc1", subject: "cc1"),
        ])
    }

    func testTheLoadNeedsTwentySecondsAndAveragesOverAMinute() {
        var rules = DetectionRules()
        _ = rules.step(reading(at: 0, [], busy: 0))
        XCTAssertEqual(rules.step(reading(at: 10, [], busy: 100)), [], "too short a span")
        XCTAssertEqual(rules.step(reading(at: 20, [], busy: 100))?.map(\.id), ["detected:build"])
        // 70 to 140: the samples at 0 and 10 are dropped, the one at 20 is the base.
        XCTAssertEqual(rules.step(reading(at: 70, [], busy: 140)), [], "40 core-seconds over 50 seconds")
    }

    func testAnUnreadableCounterGivesNoBuild() {
        var rules = DetectionRules()
        _ = rules.step(reading(at: 0, [], busy: nil))
        XCTAssertEqual(rules.step(reading(at: 60, [], busy: nil)), [])
    }

    // MARK: Watched apps

    func testAWatchedAppCountsWhileItRuns() {
        var rules = DetectionRules()
        let app = "/Applications/Final Cut Pro.app"
        let running = process(70, "Final Cut Pro", path: app + "/Contents/MacOS/Final Cut Pro")
        XCTAssertEqual(rules.step(reading(at: 0, [running], apps: [app])), [
            DetectedSession(id: "detected:app:/Applications/Final Cut Pro.app", kind: .build, name: "Final Cut Pro"),
        ])
        XCTAssertEqual(rules.step(reading(at: 10, [], apps: [app])), [])
    }

    func testAnAssertionFromAWatchedAppShowsOnce() {
        var rules = DetectionRules()
        let app = "/Applications/Studio.app"
        let path = app + "/Contents/MacOS/Studio"
        let sessions = rules.step(reading(
            at: 0,
            [process(71, "Studio", path: path)],
            requests: [SleepRequest(kind: "PreventSystemSleep", processName: "Studio", executablePath: path, pid: 71)],
            apps: [app]
        ))
        XCTAssertEqual(sessions?.map(\.name), ["Studio"])
    }

    func testAnUnreadableProcessListChangesNothing() {
        var rules = DetectionRules()
        XCTAssertNil(rules.step(reading(at: 0, nil)))
    }
}

final class DetectionChangesTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    private func session(_ id: String, kind: WorkSession.Kind = .agent, pid: Int32?, started: UInt64? = nil) -> WorkSession {
        WorkSession(id: id, kind: kind, name: id, startedAt: start, process: pid.map { WorkSession.Process(pid: $0, startTime: started) })
    }

    private func detectedAgent(_ pid: Int32) -> DetectedSession {
        DetectedSession(
            id: "detected:agent:\(pid):1",
            kind: .agent,
            name: "Claude Code",
            process: WorkSession.Process(pid: pid, startTime: 1)
        )
    }

    func testAProcessAHookReportedShowsOnce() {
        let changes = DetectionChanges.make(
            detected: [detectedAgent(10), detectedAgent(20)],
            sessions: [session("hook:a", pid: 10), session("detected:agent:10:1", pid: 10, started: 1)],
            processes: [process(10, "claude"), process(20, "claude")]
        )
        XCTAssertEqual(changes.begin, [detectedAgent(20)])
        XCTAssertEqual(changes.finish, ["detected:agent:10:1"])
    }

    func testADetectedSessionThatIsGoneEnds() {
        var finished = session("detected:agent:30:1", pid: 30, started: 1)
        finished.state = .finished
        let changes = DetectionChanges.make(
            detected: [],
            sessions: [session("detected:build", kind: .build, pid: nil), finished],
            processes: []
        )
        XCTAssertEqual(changes.finish, ["detected:build"], "a finished session is left alone")
    }

    func testASessionWhoseProcessExitedEnds() {
        let changes = DetectionChanges.make(
            detected: [],
            sessions: [
                session("hook:gone", pid: 99),
                session("hook:reused", pid: 11, started: 5),
                session("hook:alive", pid: 12, started: 1),
                session("hook:number-only", pid: 13),
                session("cli:no-process", kind: .namedRun, pid: nil),
            ],
            processes: [process(11, "claude", started: 6), process(12, "codex"), process(13, "claude", started: 9)]
        )
        XCTAssertEqual(changes.finish, ["hook:gone", "hook:reused"])
    }

    func testAReusedNumberShowsTheNewProcessAtOnce() {
        let replacement = DetectedSession(
            id: "detected:agent:42:2",
            kind: .agent,
            name: "Claude Code",
            process: WorkSession.Process(pid: 42, startTime: 2)
        )
        let changes = DetectionChanges.make(
            detected: [replacement],
            sessions: [session("hook:old", pid: 42, started: 1)],
            processes: [process(42, "claude", started: 2)]
        )
        XCTAssertEqual(changes.begin, [replacement])
        XCTAssertEqual(changes.finish, ["hook:old"])
    }

    func testNothingEndsByExitWhileTheListIsUnreadable() {
        let changes = DetectionChanges.make(detected: [], sessions: [session("hook:a", pid: 99)], processes: nil)
        XCTAssertEqual(changes.finish, [])
    }

    func testASessionAHookEndedHidesItsAgentWhileItRuns() {
        var done = session("hook:claude-code:s1", pid: 10, started: 1)
        done.state = .finished
        var oldRun = session("report:deploy", kind: .namedRun, pid: 20, started: 1)
        oldRun.state = .finished
        let changes = DetectionChanges.make(
            detected: [detectedAgent(10), detectedAgent(20)],
            sessions: [done, oldRun],
            processes: [process(10, "claude"), process(20, "claude")]
        )
        XCTAssertEqual(changes.begin, [detectedAgent(20)], "only a hook's ended session hides its agent")
        XCTAssertEqual(changes.finish, [])
    }

    func testAfterAHookEndedATurnWhatItsAgentStartedStillWorks() {
        var done = session("hook:claude-code:s1", pid: 10, started: 1)
        done.state = .finished
        let busy = DetectedSession(
            id: "detected:agent:10:1",
            kind: .agent,
            name: "Claude Code",
            state: .waiting,
            process: WorkSession.Process(pid: 10, startTime: 1),
            childrenBusy: true
        )
        let changes = DetectionChanges.make(detected: [busy], sessions: [done], processes: [process(10, "claude")])
        XCTAssertEqual(changes.begin.map(\.id), ["detected:agent:10:1"])
        XCTAssertEqual(changes.begin.map(\.state), [.working], "a background command is work")
    }

    func testAWorkingHookSessionWaitsOnceItsAgentStayedQuiet() {
        let quiet = { (pid: Int32, seconds: TimeInterval) in
            DetectedSession(
                id: "detected:agent:\(pid):1",
                kind: .agent,
                name: "Claude Code",
                state: .waiting,
                process: WorkSession.Process(pid: pid, startTime: 1),
                quietFor: seconds
            )
        }
        var waiting = session("hook:claude-code:s3", pid: 30, started: 1)
        waiting.state = .waiting
        let changes = DetectionChanges.make(
            detected: [quiet(10, DetectionRules.hookQuietLimit), quiet(20, DetectionRules.hookQuietLimit - 1), quiet(30, 9_999)],
            sessions: [session("hook:claude-code:s1", pid: 10, started: 1), session("hook:claude-code:s2", pid: 20, started: 1), waiting],
            processes: [process(10, "claude"), process(20, "claude"), process(30, "claude")]
        )
        XCTAssertEqual(changes.rest, ["hook:claude-code:s1"])
        XCTAssertEqual(changes.work, [])
    }

    func testAWaitingHookSessionWorksWhileItsAgentsProgramsAreBusy() {
        var waiting = session("hook:claude-code:s1", pid: 10, started: 1)
        waiting.state = .waiting
        var quiet = session("hook:codex:s2", pid: 20, started: 1)
        quiet.state = .waiting
        var reused = session("hook:codex:s3", pid: 30, started: 1)
        reused.state = .waiting
        let busy = { (pid: Int32, started: UInt64) in
            DetectedSession(
                id: "detected:agent:\(pid):\(started)",
                kind: .agent,
                name: "Agent",
                process: WorkSession.Process(pid: pid, startTime: started),
                childrenBusy: true
            )
        }
        let changes = DetectionChanges.make(
            detected: [busy(10, 1), detectedAgent(20), busy(30, 2)],
            sessions: [waiting, quiet, reused],
            processes: [process(10, "claude"), process(20, "codex"), process(30, "codex", started: 2)]
        )
        XCTAssertEqual(changes.work, ["hook:claude-code:s1"])
    }
}

private final class FakeScan: WorkScanSource, @unchecked Sendable {
    var next: ScanReading

    init(_ next: ScanReading) {
        self.next = next
    }

    func read(watchedAppPaths: [String]) -> ScanReading {
        next
    }
}

@MainActor
final class WorkDetectorTests: XCTestCase {
    func testDetectedSessionsReachTheRegistryAndEndWithTheirProcess() async {
        let registry = SessionRegistry(now: { Date(timeIntervalSince1970: 1_000) })
        let scan = FakeScan(reading(at: 0, [process(10, "claude")], details: [10: AgentDetails(workingDirectory: "/Users/me/atlas")]))
        let detector = WorkDetector(registry: registry, source: scan, watchedAppPaths: { [] }, sleep: {})
        await detector.scan()
        XCTAssertEqual(registry.running.map { SessionLine.text(for: $0) }, ["Claude Code · atlas: waiting"])

        registry.begin(id: "hook:b", kind: .agent, name: "Codex", process: WorkSession.Process(pid: 20))
        scan.next = reading(at: 10, [])
        await detector.scan()
        XCTAssertEqual(registry.running, [])
        XCTAssertEqual(registry.sessions.map(\.state), [.finished, .finished])
    }

    func testOneAgentStoppingAsAnotherStartsNeverShowsAMomentWithoutWork() async {
        let registry = SessionRegistry()
        let scan = FakeScan(reading(at: 0, [process(10, "claude"), process(20, "claude")]))
        let detector = WorkDetector(registry: registry, source: scan, watchedAppPaths: { [] }, sleep: {})
        await detector.scan()
        scan.next = reading(at: 10, [process(10, "claude", cpu: 5), process(20, "claude")])
        await detector.scan()
        XCTAssertEqual(registry.sessions.map(\.state), [.working, .waiting])

        var published: [Bool] = []
        let subscription = registry.$sessions.dropFirst().sink { sessions in
            published.append(sessions.contains(where: \.isWorking))
        }
        // 70 seconds after its last activity the first agent waits, as the second starts working.
        scan.next = reading(at: 80, [process(10, "claude", cpu: 5), process(20, "claude", cpu: 10)])
        await detector.scan()
        XCTAssertEqual(registry.sessions.map(\.state), [.waiting, .working])
        XCTAssertEqual(published, [true])
        subscription.cancel()
    }

    func testARepeatedScanPublishesNothing() async {
        let registry = SessionRegistry()
        let scan = FakeScan(reading(at: 0, [process(10, "claude")]))
        let detector = WorkDetector(registry: registry, source: scan, watchedAppPaths: { [] }, sleep: {})
        await detector.scan()
        var changes = 0
        let subscription = registry.$sessions.dropFirst().sink { _ in changes += 1 }
        scan.next = reading(at: 10, [process(10, "claude")])
        await detector.scan()
        XCTAssertEqual(changes, 0)
        subscription.cancel()
    }
}
