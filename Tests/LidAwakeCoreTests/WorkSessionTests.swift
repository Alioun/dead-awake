import XCTest
@testable import LidAwakeCore

@MainActor
final class SessionRegistryTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeRegistry() -> SessionRegistry {
        SessionRegistry(now: { [unowned self] in clock })
    }

    func testStartsEmpty() {
        let registry = makeRegistry()
        XCTAssertEqual(registry.sessions, [])
        XCTAssertFalse(registry.isAnyWorking)
    }

    func testBeginAddsAWorkingSession() {
        let registry = makeRegistry()
        let id = registry.begin(id: "a", kind: .agent, name: "Claude Code", projectFolder: "/Users/me/atlas")
        XCTAssertEqual(id, "a")
        XCTAssertEqual(registry.sessions, [
            WorkSession(id: "a", kind: .agent, name: "Claude Code", projectFolder: "/Users/me/atlas", state: .working, startedAt: clock),
        ])
        XCTAssertTrue(registry.isAnyWorking)
    }

    func testBeginWithoutAnIdMakesOne() {
        let registry = makeRegistry()
        let first = registry.begin(kind: .namedRun, name: "backup")
        let second = registry.begin(kind: .namedRun, name: "backup")
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(registry.sessions.count, 2)
    }

    func testWaitingSessionsDoNotCountAsWork() {
        let registry = makeRegistry()
        registry.begin(id: "a", kind: .agent, name: "Codex", state: .waiting)
        XCTAssertFalse(registry.isAnyWorking)
        registry.update(id: "a", state: .working)
        XCTAssertTrue(registry.isAnyWorking)
    }

    func testUpdateRecordsWhenTheStateChanged() {
        let registry = makeRegistry()
        registry.begin(id: "a", kind: .agent, name: "Codex")
        clock += 60
        XCTAssertTrue(registry.update(id: "a", state: .waiting))
        XCTAssertEqual(registry.session(id: "a")?.changedAt, clock)

        clock += 60
        XCTAssertTrue(registry.update(id: "a", state: .waiting))
        XCTAssertEqual(registry.session(id: "a")?.changedAt, clock - 60, "The same state is no change")
    }

    func testAnUpdatePublishesTheStateAndItsTimeTogether() {
        let registry = makeRegistry()
        registry.begin(id: "a", kind: .agent, name: "Codex")
        clock += 60
        var published: [WorkSession] = []
        let subscription = registry.$sessions.dropFirst().sink { published.append(contentsOf: $0) }
        registry.update(id: "a", state: .waiting)
        XCTAssertEqual(published.map(\.state), [.waiting])
        XCTAssertEqual(published.map(\.changedAt), [clock])
        subscription.cancel()
    }

    func testUpdateOfAnUnknownOrFinishedSessionFails() {
        let registry = makeRegistry()
        XCTAssertFalse(registry.update(id: "x", state: .working))
        registry.begin(id: "a", kind: .build, name: "make")
        XCTAssertTrue(registry.finish(id: "a"))
        XCTAssertFalse(registry.update(id: "a", state: .working))
        XCTAssertFalse(registry.finish(id: "a"))
    }

    func testBeginOnARunningSessionKeepsItsStart() {
        let registry = makeRegistry()
        let start = clock
        registry.begin(id: "a", kind: .agent, name: "Claude Code", projectFolder: "/p")
        clock += 60
        registry.begin(id: "a", kind: .agent, name: "Claude Code · review", state: .waiting)
        let session = registry.session(id: "a")
        XCTAssertEqual(registry.sessions.count, 1)
        XCTAssertEqual(session?.startedAt, start)
        XCTAssertEqual(session?.name, "Claude Code · review")
        XCTAssertEqual(session?.projectFolder, "/p", "A missing folder keeps the known one")
        XCTAssertEqual(session?.state, .waiting)
        XCTAssertEqual(session?.changedAt, clock)
    }

    func testBeginOnAFinishedSessionStartsANewOne() {
        let registry = makeRegistry()
        registry.begin(id: "a", kind: .agent, name: "Codex")
        registry.begin(id: "b", kind: .build, name: "make")
        registry.finish(id: "a")
        clock += 60
        registry.begin(id: "a", kind: .agent, name: "Codex")
        XCTAssertEqual(registry.sessions.map(\.id), ["b", "a"])
        XCTAssertEqual(registry.session(id: "a")?.startedAt, clock)
        XCTAssertEqual(registry.session(id: "a")?.state, .working)
    }

    func testRunningLeavesOutFinishedSessions() {
        let registry = makeRegistry()
        registry.begin(id: "a", kind: .agent, name: "Codex")
        registry.begin(id: "b", kind: .sleepAssertion, name: "Music", state: .waiting)
        registry.begin(id: "c", kind: .build, name: "make")
        registry.finish(id: "c")
        XCTAssertEqual(registry.running.map(\.id), ["a", "b"])
    }

    func testClearFinishedKeepsTheRunningSessions() {
        let registry = makeRegistry()
        registry.begin(id: "a", kind: .agent, name: "Codex")
        registry.begin(id: "b", kind: .build, name: "make")
        registry.finish(id: "b")
        registry.clearFinished()
        XCTAssertEqual(registry.sessions.map(\.id), ["a"])
    }

    func testOldestFinishedSessionsMakeRoom() {
        let registry = makeRegistry()
        let count = SessionRegistry.finishedCapacity + 3
        for index in 0..<count {
            registry.begin(id: "\(index)", kind: .build, name: "job")
            clock += 1
            registry.finish(id: "\(index)")
        }
        registry.begin(id: "running", kind: .agent, name: "Codex")
        XCTAssertEqual(registry.sessions.filter { $0.state == .finished }.count, SessionRegistry.finishedCapacity)
        XCTAssertNil(registry.session(id: "0"))
        XCTAssertNil(registry.session(id: "2"))
        XCTAssertNotNil(registry.session(id: "3"))
        XCTAssertNotNil(registry.session(id: "running"))
    }

    func testABatchPublishesOnce() {
        let registry = makeRegistry()
        registry.begin(id: "a", kind: .agent, name: "Claude Code")
        var published: [[WorkSession.State]] = []
        let subscription = registry.$sessions.dropFirst().sink { published.append($0.map(\.state)) }
        registry.batch {
            registry.update(id: "a", state: .waiting)
            XCTAssertEqual(registry.session(id: "a")?.state, .waiting, "reads see the batch so far")
            registry.begin(id: "b", kind: .agent, name: "Codex")
        }
        XCTAssertEqual(published, [[.waiting, .working]])
        registry.batch {}
        XCTAssertEqual(published.count, 1, "a batch without changes publishes nothing")
        subscription.cancel()
    }
}

final class KeepAwakeDecisionTests: XCTestCase {
    private func decide(
        _ position: MainSwitch,
        holding: Bool = false,
        working: Bool = false,
        blocked: Bool = false,
        idleSince: TimeInterval? = nil,
        now: TimeInterval = 1000,
        keepAwakeUntil: TimeInterval? = nil
    ) -> KeepAwakeDecision {
        KeepAwakeDecision.decide(
            position: position,
            isHolding: holding,
            isAnyWorking: working,
            restartBlocked: blocked,
            idleSince: idleSince,
            now: now,
            graceSeconds: 300,
            keepAwakeUntil: keepAwakeUntil
        )
    }

    func testOffNeverHolds() {
        XCTAssertEqual(decide(.off), .release)
        XCTAssertEqual(decide(.off, holding: true, working: true), .release)
    }

    func testOnAlwaysHolds() {
        XCTAssertEqual(decide(.on), .hold)
        XCTAssertEqual(decide(.on, holding: true, idleSince: 0), .hold)
    }

    func testAutomaticHoldsWhileWorkRuns() {
        XCTAssertEqual(decide(.automatic, working: true), .hold)
        XCTAssertEqual(decide(.automatic, holding: true, working: true), .hold)
    }

    func testAutomaticWaitsAfterABlockingStop() {
        XCTAssertEqual(decide(.automatic, working: true, blocked: true), .release)
    }

    func testAutomaticWithoutWorkHoldsNothingNew() {
        XCTAssertEqual(decide(.automatic), .release)
    }

    func testAutomaticKeepsTheHoldForTheGracePeriod() {
        XCTAssertEqual(decide(.automatic, holding: true, idleSince: 900, now: 1000), .holdUntil(1200))
        XCTAssertEqual(decide(.automatic, holding: true, idleSince: 900, now: 1199), .holdUntil(1200))
        XCTAssertEqual(decide(.automatic, holding: true, idleSince: 900, now: 1200), .releaseWorkDone)
    }

    func testAutomaticCountsTheGraceFromNowWhenTheEndWasNotSeen() {
        XCTAssertEqual(decide(.automatic, holding: true, now: 1000), .holdUntil(1300))
    }

    func testKeepAwakeStartsAHoldWithoutWork() {
        XCTAssertEqual(decide(.automatic, keepAwakeUntil: 2800), .hold)
        XCTAssertEqual(decide(.automatic, keepAwakeUntil: 1000), .release, "A keep awake that ran out holds nothing")
    }

    func testKeepAwakeDoesNotOverrideABlockingStop() {
        XCTAssertEqual(decide(.automatic, blocked: true, keepAwakeUntil: 2800), .release)
    }

    func testTheMacSleepsAtTheLaterOfKeepAwakeAndTheGracePeriod() {
        XCTAssertEqual(decide(.automatic, holding: true, idleSince: 900, keepAwakeUntil: 2800), .holdUntil(2800))
        XCTAssertEqual(decide(.automatic, holding: true, idleSince: 900, keepAwakeUntil: 1100), .holdUntil(1200))
        XCTAssertEqual(decide(.automatic, holding: true, idleSince: 900, now: 2800, keepAwakeUntil: 2800), .releaseWorkDone)
    }
}

final class BatteryTemperatureTests: XCTestCase {
    func testRawValueIsInHundredthsOfADegree() {
        XCTAssertEqual(IOKitBatteryTemperature.celsius(fromRaw: 3150), 31.5)
        XCTAssertEqual(IOKitBatteryTemperature.celsius(fromRaw: 4500), 45)
    }

    func testZeroOrLessIsNoReading() {
        XCTAssertNil(IOKitBatteryTemperature.celsius(fromRaw: 0))
        XCTAssertNil(IOKitBatteryTemperature.celsius(fromRaw: -1))
    }

    func testNoBatteryReadsNothing() {
        XCTAssertNil(NoBatteryTemperature().celsius())
    }
}
