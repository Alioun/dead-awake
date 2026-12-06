import LidAwakeShared
import XCTest
@testable import LidAwakeCore

private final class FakeAssertion: PowerAssertion {
    var shouldFail = false
    private(set) var acquireCount = 0
    private(set) var releaseCount = 0
    private(set) var isHeld = false

    func acquire() throws {
        acquireCount += 1
        if shouldFail {
            throw PowerAssertionError(code: -1)
        }
        isHeld = true
    }

    func release() {
        releaseCount += 1
        isHeld = false
    }
}

@MainActor
private final class FakeHelper: HelperPreparing {
    var notReady: HelperError?
    private(set) var prepareCount = 0

    func prepareForSession() async throws {
        prepareCount += 1
        if let notReady { throw notReady }
    }

    func isReady() async -> Bool {
        notReady == nil
    }
}

@MainActor
private final class FakeSessions: LidSessionService {
    var startError: Error?
    var renewError: Error?
    var stopRecord: StopRecord?
    var paused = false
    var session: SessionOwnership = .noSession
    var statusError: Error?
    private(set) var calls: [String] = []
    /// The number of other calls made before each status request.
    private(set) var statusRequests: [Int] = []
    private(set) var safety: [SafetySettings] = []

    /// Called when a session starts.
    var probeAtStart: (() -> Void)?

    func startSession(leaseSeconds: Int, safety: SafetySettings) async throws {
        probeAtStart?()
        calls.append("start \(leaseSeconds)")
        self.safety.append(safety)
        if let startError { throw startError }
    }

    func renewSession(leaseSeconds: Int, safety: SafetySettings) async throws {
        calls.append("renew \(leaseSeconds)")
        self.safety.append(safety)
        if let renewError { throw renewError }
    }

    /// Read when the session ends, to see what was true at that moment.
    var probeAtEnd: (() -> Bool)?
    private(set) var probedAtEnd: [Bool] = []

    func endSession() async throws {
        calls.append("end")
        if let probeAtEnd { probedAtEnd.append(probeAtEnd()) }
    }

    func clearLeftover() async throws {
        calls.append("clear")
    }

    func sessionStatus() async throws -> HelperSessionStatus {
        statusRequests.append(calls.count)
        if let statusError { throw statusError }
        return HelperSessionStatus(
            flag: .unknown,
            session: session,
            timerRemaining: nil,
            power: PowerReading(battery: .unknown, source: .unknown),
            thermal: .unknown,
            paused: paused
        )
    }

    func lastStopReason() async throws -> StopRecord? {
        calls.append("reason")
        return stopRecord
    }

    func clearStopReason() async throws {
        calls.append("clear reason")
        stopRecord = nil
    }
}

@MainActor
private final class FakeNotifier: StopNotifying {
    private(set) var authorizationRequests = 0
    private(set) var posts: [String] = []

    func requestAuthorization() {
        authorizationRequests += 1
    }

    func post(title: String, body: String) {
        posts.append("\(title): \(body)")
    }

    private(set) var stops: [String] = []
    private(set) var workEnds: [TimeInterval] = []

    func postStop(title: String, body: String) {
        stops.append(body)
        post(title: title, body: body)
    }

    func workEnded(sleepsIn seconds: TimeInterval) {
        workEnds.append(seconds)
    }
}

private final class FakeSystemSleeper: SystemSleeping {
    private(set) var count = 0

    func sleepNow() { count += 1 }
}

private final class FakePowerSourceMonitor: PowerSourceMonitoring {
    private var handler: (() -> Void)?

    func start(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    func change() {
        handler?()
    }
}

private final class FakePowerSource: PowerSourceReading {
    var source: PowerSource = .ac
    private(set) var reads = 0

    func read() -> PowerReading {
        reads += 1
        return PowerReading(battery: .percent(80), source: source)
    }
}

private final class FakeLidMonitor: LidMonitoring {
    private var handler: ((Bool) -> Void)?

    func start(_ handler: @escaping (Bool) -> Void) {
        self.handler = handler
    }

    func change(closed: Bool) {
        handler?(closed)
    }
}

private final class FakeScreenLocker: ScreenLocking {
    var isAvailable = true
    private(set) var lockCount = 0

    func lock() {
        lockCount += 1
    }
}

private final class FakeExternalDisplays: ExternalDisplayReading {
    var connected = false

    func isConnected() -> Bool { connected }
}

private final class FakeDisplaySleeper: DisplaySleeping {
    private(set) var count = 0

    func sleepDisplays() { count += 1 }
}

@MainActor
private final class FakeActivityLog: ActivityLogging {
    private(set) var records: [(event: ActivityEvent, time: Date?)] = []

    var events: [ActivityEvent] {
        records.map(\.event)
    }

    func record(_ event: ActivityEvent, at time: Date?) {
        records.append((event, time))
    }
}

@MainActor
private final class FakeIdleEvents: IdleEventFetching {
    var pending: [IdleEvent] = []
    var error: Error?
    private let sessions: FakeSessions
    /// The session calls made before each request, so its place among them can be checked.
    private(set) var requests: [[String]] = []

    init(sessions: FakeSessions) {
        self.sessions = sessions
    }

    func takeIdleEvents() async throws -> [IdleEvent] {
        requests.append(sessions.calls)
        if let error { throw error }
        defer { pending = [] }
        return pending
    }
}

private final class FakeTime {
    var now: TimeInterval = 1000
}

private final class FakeActivity: ActivityHolding {
    private(set) var isActive = false

    func begin() { isActive = true }
    func end() { isActive = false }
}

private final class FakeBatteryTemperature: BatteryTemperatureReading {
    var value: Double?

    func celsius() -> Double? { value }
}

@MainActor
final class ModeControllerTests: XCTestCase {
    private let assertion = FakeAssertion()
    private let helper = FakeHelper()
    private let sessions = FakeSessions()
    private let activity = FakeActivity()
    private let notifier = FakeNotifier()
    private let powerMonitor = FakePowerSourceMonitor()
    private let lidMonitor = FakeLidMonitor()
    private let power = FakePowerSource()
    private let temperature = FakeBatteryTemperature()
    private let locker = FakeScreenLocker()
    private let externalDisplays = FakeExternalDisplays()
    private let displaySleeper = FakeDisplaySleeper()
    private let systemSleeper = FakeSystemSleeper()
    private let time = FakeTime()
    private let log = FakeActivityLog()
    private let wallTime = Date(timeIntervalSince1970: 1_800_000_000)
    private lazy var idleEvents = FakeIdleEvents(sessions: sessions)
    private let suiteName = "ModeControllerTests-\(UUID().uuidString)"
    private lazy var preferences = SafetyPreferences(defaults: UserDefaults(suiteName: suiteName)!)
    private let pausedNotice = "Dead Awake paused: Running on battery. It resumes when you plug in."

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func makeController(renewalSleep: (() async throws -> Void)? = nil) -> ModeController {
        let time = self.time
        let wallTime = self.wallTime
        return ModeController(
            displayAssertion: assertion,
            helper: helper,
            sessions: sessions,
            preferences: preferences,
            notifier: notifier,
            activity: activity,
            powerSourceMonitor: powerMonitor,
            powerSource: power,
            batteryTemperature: temperature,
            lidMonitor: lidMonitor,
            screenLocker: locker,
            externalDisplays: externalDisplays,
            displaySleeper: displaySleeper,
            systemSleeper: systemSleeper,
            activityLog: log,
            idleEvents: idleEvents,
            leaseSeconds: 120,
            renewalSleep: renewalSleep ?? { try await Task.sleep(nanoseconds: 3_600_000_000_000) },
            timerCheckSleep: { try await Task.sleep(nanoseconds: 3_600_000_000_000) },
            now: { time.now },
            wallClock: { wallTime }
        )
    }

    private func settle(until done: () -> Bool) async {
        for _ in 0..<200 where !done() {
            await Task.yield()
        }
    }

    /// Automatic with one working session, held.
    private func holdingForWork() async throws -> ModeController {
        let controller = makeController()
        try await controller.select(.automatic)
        controller.registry.begin(id: "a", kind: .agent, name: "Claude Code")
        await controller.reconcile()
        XCTAssertTrue(controller.isHolding)
        return controller
    }

    // MARK: Switch

    func testStartsOff() {
        let controller = makeController()
        XCTAssertEqual(controller.mode, .off)
        XCTAssertEqual(controller.shownMode, .off)
        XCTAssertFalse(controller.isHolding)
        XCTAssertFalse(assertion.isHeld)
        XCTAssertEqual(sessions.calls, [])
    }

    func testSelectStoresThePosition() async throws {
        let controller = makeController()
        try await controller.select(.automatic)
        XCTAssertEqual(preferences.mainSwitch, .automatic)
        try await controller.select(.on)
        XCTAssertEqual(preferences.mainSwitch, .on)
        try await controller.select(.off)
        XCTAssertEqual(preferences.mainSwitch, .off)
    }

    func testShownModeChangesOnlyOnceASwitchIsOver() async throws {
        let controller = makeController()
        var shownAtStart: MainSwitch?
        sessions.probeAtStart = { shownAtStart = controller.shownMode }
        try await controller.select(.on)
        XCTAssertEqual(shownAtStart, .off)
        XCTAssertEqual(controller.shownMode, .on)
    }

    func testShownModeStaysWhenOnDoesNotTurnOn() async {
        sessions.startError = HelperError.timeout
        let controller = makeController()
        try? await controller.select(.on)
        XCTAssertEqual(controller.mode, .off)
        XCTAssertEqual(controller.shownMode, .off)
    }

    func testAuthorizationRequestedOnce() async throws {
        let controller = makeController()
        try await controller.select(.automatic)
        try await controller.select(.on)
        XCTAssertEqual(notifier.authorizationRequests, 1)
    }

    // MARK: Automatic

    func testAutomaticWithoutWorkHoldsNothing() async throws {
        let controller = makeController()
        try await controller.select(.automatic)
        XCTAssertEqual(controller.mode, .automatic)
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(sessions.calls, [])
        XCTAssertEqual(helper.prepareCount, 0)
    }

    func testAutomaticHoldsOnceASessionWorks() async throws {
        let controller = makeController()
        try await controller.select(.automatic)
        controller.registry.begin(id: "a", kind: .agent, name: "Claude Code")
        await settle { controller.isHolding }
        XCTAssertTrue(controller.isHolding)
        XCTAssertEqual(helper.prepareCount, 1)
        XCTAssertEqual(sessions.calls, ["start 120"])
        XCTAssertTrue(activity.isActive)
        XCTAssertEqual(log.events, [.modeOn(.automatic)])
    }

    func testWaitingSessionCountsAsIdle() async throws {
        let controller = makeController()
        try await controller.select(.automatic)
        controller.registry.begin(id: "a", kind: .agent, name: "Claude Code", state: .waiting)
        await controller.reconcile()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(sessions.calls, [])
    }

    func testMacSleepsFiveMinutesAfterTheWorkEnds() async throws {
        let controller = try await holdingForWork()
        controller.registry.update(id: "a", state: .waiting)
        await controller.reconcile()
        XCTAssertTrue(controller.isHolding)
        XCTAssertEqual(controller.sleepsIn(), 300)

        time.now += 299
        await controller.check()
        XCTAssertTrue(controller.isHolding)
        XCTAssertEqual(controller.sleepsIn(), 1)

        time.now += 1
        await controller.check()
        XCTAssertFalse(controller.isHolding)
        XCTAssertNil(controller.sleepsIn())
        XCTAssertEqual(controller.mode, .automatic)
        XCTAssertEqual(sessions.calls, ["start 120", "end", "reason"])
        XCTAssertFalse(activity.isActive)
        XCTAssertEqual(controller.lastStop, RunStop(mode: .automatic, reason: .workDone(minutes: 5), time: wallTime))
        XCTAssertEqual(log.events.last, .modeOff(.automatic, .workDone(minutes: 5)))
        XCTAssertEqual(notifier.posts, [], "Work that ended is no stop to announce")
    }

    func testNewWorkCancelsTheGracePeriod() async throws {
        let controller = try await holdingForWork()
        controller.registry.finish(id: "a")
        await controller.reconcile()
        time.now += 200

        controller.registry.begin(id: "b", kind: .build, name: "swift build")
        await controller.reconcile()
        XCTAssertNil(controller.sleepsIn())

        controller.registry.finish(id: "b")
        time.now += 10
        await controller.reconcile()
        XCTAssertEqual(controller.sleepsIn(), 300, "The grace period starts again from the new end")
        XCTAssertEqual(sessions.calls, ["start 120"])
    }

    func testTheGracePeriodFollowsThePreference() async throws {
        preferences.workEndGraceMinutes = 10
        let controller = try await holdingForWork()
        controller.registry.finish(id: "a")
        await controller.reconcile()
        time.now += 300
        await controller.reconcile()
        XCTAssertTrue(controller.isHolding)

        time.now += 300
        await controller.reconcile()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(controller.lastStop?.reason, .workDone(minutes: 10))
    }

    func testANewHoldClearsTheFinishedSessions() async throws {
        let controller = try await holdingForWork()
        controller.registry.finish(id: "a")
        await controller.reconcile()
        time.now += 300
        await controller.reconcile()
        XCTAssertEqual(controller.registry.sessions.count, 1)

        controller.registry.begin(id: "b", kind: .agent, name: "Codex")
        await controller.reconcile()
        XCTAssertTrue(controller.isHolding)
        XCTAssertEqual(controller.registry.sessions.map(\.id), ["b"])
    }

    func testOffEndsTheHoldOfAutomatic() async throws {
        let controller = try await holdingForWork()
        try await controller.select(.off)
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(sessions.calls, ["start 120", "end", "reason"])
        XCTAssertEqual(log.events.last, .modeOff(.automatic, .user))

        controller.registry.begin(id: "b", kind: .agent, name: "Codex")
        await controller.reconcile()
        XCTAssertFalse(controller.isHolding, "Off never holds")
    }

    func testUserStopDoesNotBlockTheNextHold() async throws {
        let controller = try await holdingForWork()
        try await controller.select(.off)
        try await controller.select(.automatic)
        XCTAssertTrue(controller.isHolding)
        XCTAssertEqual(sessions.calls, ["start 120", "end", "reason", "start 120"])
    }

    func testRefusedHoldIsNotRetriedWhileTheWorkLasts() async throws {
        sessions.startError = HelperError.timeout
        let controller = makeController()
        try await controller.select(.automatic)
        controller.registry.begin(id: "a", kind: .agent, name: "Claude Code")
        await controller.reconcile()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(controller.message, .couldNotTurnOn(HelperError.timeout.localizedDescription))

        sessions.startError = nil
        await controller.reconcile()
        XCTAssertFalse(controller.isHolding)

        controller.registry.finish(id: "a")
        await controller.reconcile()
        controller.registry.begin(id: "b", kind: .agent, name: "Codex")
        await controller.reconcile()
        XCTAssertTrue(controller.isHolding)
    }

    // MARK: On

    func testOnHoldsWithoutWork() async throws {
        let controller = makeController()
        try await controller.select(.on)
        XCTAssertEqual(controller.mode, .on)
        XCTAssertTrue(controller.isHolding)
        XCTAssertEqual(sessions.calls, ["start 120"])
        XCTAssertEqual(log.events, [.modeOn(.on)])
        XCTAssertNil(controller.message)
    }

    func testOnIgnoresTheEndOfWork() async throws {
        let controller = makeController()
        try await controller.select(.on)
        controller.registry.begin(id: "a", kind: .agent, name: "Claude Code")
        controller.registry.finish(id: "a")
        time.now += 3600
        await controller.check()
        XCTAssertTrue(controller.isHolding)
        XCTAssertNil(controller.sleepsIn())
    }

    func testOnNeedsAReadyHelper() async {
        helper.notReady = .notReady("Install the helper to run with the lid closed.")
        let controller = makeController()
        do {
            try await controller.select(.on)
            XCTFail("expected an error")
        } catch {}
        XCTAssertEqual(controller.mode, .off)
        XCTAssertEqual(sessions.calls, [])
        XCTAssertEqual(controller.message, .couldNotTurnOn("Install the helper to run with the lid closed."))
        XCTAssertEqual(preferences.mainSwitch, .automatic, "A refused position is not stored")
    }

    func testOnFromAHoldOfAutomaticKeepsTheSession() async throws {
        let controller = try await holdingForWork()
        try await controller.select(.on)
        XCTAssertEqual(sessions.calls, ["start 120"])
        try await controller.select(.off)
        XCTAssertEqual(log.events.last, .modeOff(.on, .user))
    }

    func testAutomaticFromOnWithoutWorkStartsTheGracePeriod() async throws {
        let controller = makeController()
        try await controller.select(.on)
        try await controller.select(.automatic)
        XCTAssertTrue(controller.isHolding)
        XCTAssertEqual(controller.sleepsIn(), 300)
    }

    func testEndForQuitKeepsTheStoredPosition() async throws {
        let controller = makeController()
        try await controller.select(.on)
        await controller.endForQuit()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(sessions.calls, ["start 120", "end", "reason"])
        XCTAssertEqual(preferences.mainSwitch, .on)
    }

    // MARK: Protections

    func testHelperSettingsAreSentWithoutTheIdleCount() async throws {
        preferences.watchedAppPaths = ["/Applications/Editor.app"]
        let controller = makeController()
        try await controller.select(.on)
        XCTAssertEqual(sessions.safety, [preferences.helperSettings])
        XCTAssertEqual(sessions.safety.first?.idleSleepMinutes, 0)
        XCTAssertEqual(sessions.safety.first?.watchedAppPaths, [])
    }

    func testSettingChangeSendsRenewalWhileHolding() async throws {
        let controller = makeController()
        try await controller.select(.on)
        preferences.thermalProtectionEnabled = false
        await settle { sessions.calls.count >= 2 }
        XCTAssertEqual(sessions.calls, ["start 120", "renew 120"])
        XCTAssertEqual(sessions.safety.last?.thermalProtection, false)
    }

    func testSettingChangeWithoutAHoldSendsNothing() async throws {
        let controller = makeController()
        try await controller.select(.automatic)
        preferences.thermalProtectionEnabled = false
        await settle { false }
        XCTAssertEqual(sessions.calls, [])
        XCTAssertFalse(controller.isHolding)
    }

    func testBatteryTemperatureEndsTheHoldAndOnFallsBackToAutomatic() async throws {
        let controller = makeController()
        try await controller.select(.on)
        controller.registry.begin(id: "a", kind: .agent, name: "Claude Code")
        temperature.value = 45.2

        await controller.check()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(controller.mode, .automatic)
        XCTAssertEqual(preferences.mainSwitch, .automatic)
        XCTAssertEqual(sessions.calls, ["start 120", "end", "reason"])
        XCTAssertEqual(notifier.posts, ["Dead Awake turned off: The battery reached 45 °C."])
        XCTAssertEqual(controller.message, .turnedOff("The battery reached 45 °C."))
        XCTAssertEqual(controller.lastStop, RunStop(mode: .on, reason: .batteryHot(celsius: 45), time: wallTime))
        XCTAssertEqual(log.events.last, .modeOff(.on, .batteryHot(celsius: 45)))

        temperature.value = 30
        await controller.check()
        XCTAssertFalse(controller.isHolding, "The work that was running does not start a new hold")
    }

    func testRestartBlockEndsOnceNoSessionWorks() async throws {
        let controller = try await holdingForWork()
        temperature.value = 50
        await controller.check()
        XCTAssertFalse(controller.isHolding)
        XCTAssertTrue(controller.lastStop?.blocksRestart ?? false)
        temperature.value = nil

        controller.registry.update(id: "a", state: .waiting)
        await controller.reconcile()
        controller.registry.update(id: "a", state: .working)
        await controller.reconcile()
        XCTAssertTrue(controller.isHolding)
    }

    func testAMomentWithoutWorkClearsTheBlockEvenWhenItIsNotSeenByReconcile() async throws {
        let controller = try await holdingForWork()
        temperature.value = 50
        await controller.check()
        XCTAssertFalse(controller.isHolding)
        temperature.value = nil

        controller.registry.finish(id: "a")
        controller.registry.begin(id: "b", kind: .agent, name: "Codex")
        await controller.reconcile()
        XCTAssertTrue(controller.isHolding, "New work after the old ended holds again")
    }

    func testHelperStopFoundAtTheEndOfTheGracePeriodIsReportedInstead() async throws {
        let controller = try await holdingForWork()
        controller.registry.update(id: "a", state: .waiting)
        await controller.reconcile()
        time.now += 300
        sessions.stopRecord = StopRecord(reason: .thermal, time: wallTime)
        await controller.check()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(sessions.calls, ["start 120", "end", "reason", "clear reason"])
        XCTAssertEqual(notifier.posts, ["Dead Awake turned off: The Mac got too hot."])
        XCTAssertEqual(log.events.last, .modeOff(.automatic, .stopped(.thermal)))
        XCTAssertTrue(controller.lastStop?.blocksRestart ?? false)
    }

    func testHelperStopBeforeAFailedRenewalIsReported() async throws {
        let controller = makeController()
        try await controller.select(.on)
        sessions.stopRecord = StopRecord(reason: .thermal, time: wallTime)
        sessions.renewError = HelperError.timeout
        await controller.renew()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(log.events.last, .modeOff(.on, .stopped(.thermal)))
        XCTAssertNil(sessions.stopRecord, "The record is read once")
    }

    func testHelperStopFromBeforeTheHoldIsNotItsEnd() async throws {
        let controller = makeController()
        try await controller.select(.on)
        sessions.stopRecord = StopRecord(reason: .thermal, time: wallTime - 60)
        try await controller.select(.off)
        XCTAssertEqual(log.events.last, .modeOff(.on, .user))
        XCTAssertEqual(controller.lastStop?.reason, .user)
        XCTAssertNil(sessions.stopRecord, "The stale record is cleared")
        XCTAssertEqual(notifier.posts, [])
    }

    func testWorkSeenOnlyBetweenTwoChecksRestartsTheGracePeriod() async throws {
        let controller = try await holdingForWork()
        controller.registry.finish(id: "a")
        await controller.reconcile()
        time.now += 299
        controller.registry.begin(id: "b", kind: .build, name: "swift build")
        controller.registry.finish(id: "b")
        await controller.reconcile()
        time.now += 1
        await controller.check()
        XCTAssertTrue(controller.isHolding)
        XCTAssertEqual(controller.sleepsIn(), 299)
    }

    func testHelperStopFoundAtABatteryHeatStopIsReportedOnce() async throws {
        let controller = try await holdingForWork()
        temperature.value = 50
        sessions.stopRecord = StopRecord(reason: .thermal, time: wallTime)
        await controller.check()
        XCTAssertEqual(notifier.posts, ["Dead Awake turned off: The Mac got too hot."])
        XCTAssertEqual(controller.message, .turnedOff("The Mac got too hot."))
        XCTAssertEqual(log.events.last, .modeOff(.automatic, .stopped(.thermal)))
    }

    func testHotBatteryRefusesToStart() async {
        temperature.value = 47.6
        let controller = makeController()
        do {
            try await controller.select(.on)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? BatteryTooHot, BatteryTooHot(celsius: 48))
        }
        XCTAssertEqual(controller.mode, .off)
        XCTAssertEqual(helper.prepareCount, 0)
        XCTAssertEqual(controller.message, .couldNotTurnOn("The battery reached 48 °C."))
    }

    func testBatteryTemperatureBelowTheLimitOrOffOrUnreadableKeepsTheHold() async throws {
        let controller = makeController()
        try await controller.select(.on)
        temperature.value = 44.9
        await controller.check()
        XCTAssertTrue(controller.isHolding)

        temperature.value = nil
        await controller.check()
        XCTAssertTrue(controller.isHolding)

        preferences.batteryTemperatureLimitEnabled = false
        temperature.value = 58
        await controller.check()
        XCTAssertTrue(controller.isHolding)
    }

    func testTheLimitFollowsThePreference() async throws {
        preferences.batteryTemperatureLimitCelsius = 40
        let controller = makeController()
        try await controller.select(.on)
        temperature.value = 41
        await controller.check()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(controller.lastStop?.reason, .batteryHot(celsius: 41))
    }

    func testHelperStopIsReportedAndOnFallsBackToAutomatic() async throws {
        let controller = makeController()
        try await controller.select(.on)

        sessions.stopRecord = StopRecord(reason: .battery, time: wallTime, batteryPercent: 15)
        sessions.renewError = HelperError.helper(.noSession, "No active session.")
        await controller.renew()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(controller.mode, .automatic)
        XCTAssertFalse(activity.isActive)
        XCTAssertEqual(sessions.calls, ["start 120", "renew 120", "end", "reason", "clear reason"])
        XCTAssertEqual(notifier.posts, ["Dead Awake turned off: The battery dropped to 15%."])
        XCTAssertEqual(controller.message, .turnedOff("The battery dropped to 15%."))
        XCTAssertEqual(log.events.last, .modeOff(.on, .stopped(.battery, batteryPercent: 15)))
    }

    func testTimerCapEndsAHoldOfAutomaticAndBlocksTheRestart() async throws {
        preferences.timerEnabled = true
        preferences.timerSeconds = 3600
        let controller = try await holdingForWork()
        XCTAssertEqual(controller.timerRemaining(), 3600)

        time.now += 1800
        await controller.check()
        XCTAssertEqual(sessions.calls, ["start 120"], "The timer has not run out")

        time.now += 1800
        sessions.stopRecord = StopRecord(reason: .timer, time: wallTime)
        sessions.renewError = HelperError.helper(.noSession, "No active session.")
        await controller.check()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(log.events.last, .modeOff(.automatic, .stopped(.timer, timerSeconds: 3600)))
        XCTAssertEqual(sessions.calls.filter { $0 == "start 120" }.count, 1, "The session still works but is not held again")
    }

    func testTimerCountsFromTheStartOfEachHold() async throws {
        preferences.timerEnabled = true
        preferences.timerSeconds = 3600
        let controller = try await holdingForWork()
        time.now += 1000
        try await controller.select(.off)
        XCTAssertNil(controller.timerRemaining())
        try await controller.select(.automatic)
        XCTAssertEqual(controller.timerRemaining(), 3600)
    }

    func testRenewalErrorEndsTheHold() async throws {
        let controller = makeController()
        try await controller.select(.on)

        sessions.renewError = HelperError.timeout
        await controller.renew()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(controller.mode, .automatic)
        XCTAssertEqual(sessions.calls, ["start 120", "renew 120", "end", "reason"])
        XCTAssertEqual(controller.message, .turnedOffWithError(HelperError.timeout.localizedDescription))
        XCTAssertEqual(log.events.last, .modeOff(.on, .error(HelperError.timeout.localizedDescription)))
    }

    func testMissingSessionWithoutAReasonIsAnError() async throws {
        let controller = makeController()
        try await controller.select(.on)
        sessions.renewError = HelperError.helper(.noSession, "No active session.")
        await controller.renew()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(controller.message, .turnedOffWithError("No active session."))
    }

    func testRenewalsRunOnSchedule() async throws {
        let ticks = AsyncStream<Void>.makeStream()
        var iterator = ticks.stream.makeAsyncIterator()
        let tick = { () async throws -> Void in
            _ = await iterator.next()
            try Task.checkCancellation()
        }
        let controller = makeController(renewalSleep: tick)
        try await controller.select(.on)

        ticks.continuation.yield()
        await settle { sessions.calls.count >= 2 }
        XCTAssertEqual(sessions.calls, ["start 120", "renew 120"])

        try await controller.select(.off)
        ticks.continuation.yield()
        await settle { false }
        XCTAssertEqual(sessions.calls, ["start 120", "renew 120", "end", "reason"])
    }

    // MARK: Screen

    func testKeepScreenOnHoldsTheDisplayOnlyDuringAHold() async throws {
        preferences.keepScreenOnEnabled = true
        let controller = makeController()
        try await controller.select(.automatic)
        XCTAssertFalse(assertion.isHeld)

        controller.registry.begin(id: "a", kind: .agent, name: "Claude Code")
        await controller.reconcile()
        XCTAssertTrue(assertion.isHeld)

        preferences.keepScreenOnEnabled = false
        XCTAssertFalse(assertion.isHeld)
        preferences.keepScreenOnEnabled = true
        XCTAssertTrue(assertion.isHeld)

        try await controller.select(.off)
        XCTAssertFalse(assertion.isHeld)
    }

    func testScreenStaysAsUsualWithTheSettingOff() async throws {
        let controller = makeController()
        try await controller.select(.on)
        XCTAssertEqual(assertion.acquireCount, 0)
    }

    // MARK: Launch

    func testClearLeftoverWhenHelperReady() async {
        let controller = makeController()
        await controller.clearLeftover()
        XCTAssertEqual(sessions.calls, ["clear", "reason"])
        XCTAssertNil(controller.message)
    }

    func testClearLeftoverSkippedWithoutHelper() async {
        helper.notReady = .notReady("Install the helper to run with the lid closed.")
        let controller = makeController()
        await controller.clearLeftover()
        XCTAssertEqual(sessions.calls, [])
        XCTAssertEqual(sessions.statusRequests, [])
    }

    func testLaunchEndsTheSessionOfAnEarlierRun() async {
        sessions.session = .ours
        let controller = makeController()
        await controller.clearLeftover()
        XCTAssertEqual(sessions.calls, ["end", "reason"])
        XCTAssertEqual(controller.message, .restarted)
        XCTAssertEqual(controller.lastStop?.reason, .previousSession)
        XCTAssertEqual(controller.mode, .off)
        XCTAssertEqual(notifier.posts, [])
    }

    func testLaunchReportsTheReasonTheHelperKept() async {
        sessions.stopRecord = StopRecord(reason: .thermal, time: wallTime)
        let controller = makeController()
        await controller.clearLeftover()
        XCTAssertEqual(sessions.calls, ["clear", "reason", "clear reason"])
        XCTAssertEqual(controller.message, .turnedOff("The Mac got too hot."))
        XCTAssertEqual(log.records.last?.time, wallTime)
    }

    func testDismissMessage() async {
        sessions.session = .ours
        let controller = makeController()
        await controller.clearLeftover()
        controller.dismissMessage()
        XCTAssertNil(controller.message)
    }

    // MARK: Pause

    func testPauseNotifiesOnce() async throws {
        let controller = makeController()
        try await controller.select(.on)
        XCTAssertFalse(controller.isPaused)

        sessions.paused = true
        powerMonitor.change()
        await settle { controller.isPaused }
        XCTAssertTrue(controller.isPaused)
        XCTAssertEqual(notifier.posts, [pausedNotice])

        await controller.renew()
        XCTAssertEqual(notifier.posts, [pausedNotice])
        XCTAssertEqual(log.events, [.modeOn(.on), .paused])
    }

    func testResumeIsSilent() async throws {
        sessions.paused = true
        let controller = makeController()
        try await controller.select(.on)
        XCTAssertTrue(controller.isPaused)

        sessions.paused = false
        powerMonitor.change()
        await settle { !controller.isPaused }
        XCTAssertEqual(notifier.posts, [pausedNotice])
        XCTAssertEqual(log.events.last, .resumed)
    }

    func testPowerChangeWithoutAHoldSendsNothing() async throws {
        let controller = makeController()
        try await controller.select(.automatic)
        powerMonitor.change()
        await settle { false }
        XCTAssertEqual(sessions.calls, [])
        XCTAssertEqual(sessions.statusRequests, [])
    }

    // MARK: Lid

    func testLidCloseLocksAndSleepsTheDisplayDuringAHold() async throws {
        let controller = makeController()
        try await controller.select(.on)
        lidMonitor.change(closed: true)
        XCTAssertEqual(locker.lockCount, 1)
        XCTAssertEqual(displaySleeper.count, 1)
    }

    func testLidCloseWithTheLockOffOnlySleepsTheDisplay() async throws {
        preferences.lockOnLidCloseEnabled = false
        let controller = makeController()
        try await controller.select(.on)
        lidMonitor.change(closed: true)
        XCTAssertEqual(locker.lockCount, 0)
        XCTAssertEqual(displaySleeper.count, 1)
    }

    func testLidCloseWithoutAHoldDoesNothing() async throws {
        let controller = makeController()
        try await controller.select(.automatic)
        lidMonitor.change(closed: true)
        XCTAssertEqual(locker.lockCount, 0)
        XCTAssertEqual(displaySleeper.count, 0)
    }

    func testLidCloseWithAnExternalDisplayDoesNothing() async throws {
        externalDisplays.connected = true
        let controller = makeController()
        try await controller.select(.on)
        lidMonitor.change(closed: true)
        XCTAssertEqual(locker.lockCount, 0)
        XCTAssertEqual(displaySleeper.count, 0)
    }

    func testUnavailableLockShowsNotice() {
        locker.isAvailable = false
        let controller = makeController()
        XCTAssertEqual(controller.screenLockNotice, "Screen lock is not available on this macOS version.")
        preferences.lockOnLidCloseEnabled = false
        XCTAssertNil(controller.screenLockNotice)
    }

    // MARK: Wake at

    func testWakeFromOffHoldsForTheGracePeriodThenReturnsToOff() async {
        preferences.mainSwitch = .off
        let controller = makeController()
        await controller.turnOnBySchedule()
        XCTAssertTrue(controller.isHolding)
        XCTAssertEqual(controller.mode, .automatic)
        XCTAssertEqual(controller.sleepsIn(), 300)
        XCTAssertEqual(log.events, [.modeOnBySchedule(.automatic)])

        time.now += 300
        await controller.check()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(controller.mode, .off)
        XCTAssertEqual(preferences.mainSwitch, .off, "Wake at does not store a position")
        XCTAssertEqual(log.events.last, .modeOff(.automatic, .workDone(minutes: 5)))
    }

    func testWakeHoldsOnWhileWorkRuns() async throws {
        let controller = makeController()
        try await controller.select(.automatic)
        await controller.turnOnBySchedule()
        controller.registry.begin(id: "a", kind: .agent, name: "Claude Code")
        time.now += 600
        await controller.check()
        XCTAssertTrue(controller.isHolding)
        XCTAssertNil(controller.sleepsIn())
    }

    func testWakeOnBatteryIsSkipped() async {
        power.source = .battery
        let controller = makeController()
        await controller.turnOnBySchedule()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(sessions.calls, [])
        XCTAssertEqual(log.events, [.modeSkipped(.automatic, .notOnPower)])
    }

    func testWakeLeavesOnAndARunningHoldAlone() async throws {
        let controller = makeController()
        try await controller.select(.on)
        await controller.turnOnBySchedule()
        XCTAssertEqual(sessions.calls, ["start 120"])
        XCTAssertEqual(log.events, [.modeOn(.on)])
    }

    func testWakeDoesNotHoldWhileAStopBlocksTheRestart() async throws {
        let controller = try await holdingForWork()
        temperature.value = 50
        await controller.check()
        XCTAssertFalse(controller.isHolding)
        temperature.value = 30

        await controller.turnOnBySchedule()
        XCTAssertFalse(controller.isHolding)
        await controller.check()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(sessions.calls.filter { $0 == "start 120" }.count, 1)
    }

    func testWakeFailureIsRecorded() async {
        sessions.startError = HelperError.timeout
        let controller = makeController()
        await controller.turnOnBySchedule()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(controller.mode, .off)
        XCTAssertEqual(log.events, [.modeSkipped(.automatic, .error(HelperError.timeout.localizedDescription))])
    }
}

final class RunStopTests: XCTestCase {
    func testOnlyStopsTheUserAndTheWorkDidNotCauseBlockARestart() {
        let time = Date(timeIntervalSince1970: 0)
        func blocks(_ reason: ModeOffReason) -> Bool {
            RunStop(mode: .automatic, reason: reason, time: time).blocksRestart
        }
        XCTAssertFalse(blocks(.user))
        XCTAssertFalse(blocks(.workDone(minutes: 5)))
        XCTAssertFalse(blocks(.previousSession))
        XCTAssertTrue(blocks(.stopped(.thermal)))
        XCTAssertTrue(blocks(.stopped(.timer, timerSeconds: 3600)))
        XCTAssertTrue(blocks(.batteryHot(celsius: 46)))
        XCTAssertTrue(blocks(.error("Boom")))
    }
}

extension ModeControllerTests {
    // MARK: Alerts

    func testTheEndOfTheWorkIsAnnouncedOnce() async throws {
        let controller = try await holdingForWork()
        controller.registry.update(id: "a", state: .waiting)
        await controller.reconcile()
        time.now += 60
        await controller.check()
        XCTAssertEqual(notifier.workEnds, [300])
    }

    func testAHoldWithoutWorkAnnouncesNoEnd() async throws {
        let controller = makeController()
        try await controller.select(.automatic)
        let kept1 = await controller.keepAwake(minutes: 30)
        XCTAssertTrue(kept1)
        XCTAssertTrue(controller.isHolding)
        await controller.reconcile()
        XCTAssertEqual(controller.sleepsIn(), 1800)
        XCTAssertEqual(notifier.workEnds, [], "Keep awake started this hold, so no work ended")
    }

    func testKeepAwakeHoldsPastTheGracePeriod() async throws {
        let controller = try await holdingForWork()
        controller.registry.finish(id: "a")
        await controller.reconcile()
        XCTAssertEqual(controller.sleepsIn(), 300)

        let kept2 = await controller.keepAwake(minutes: 30)
        XCTAssertTrue(kept2)
        XCTAssertEqual(controller.sleepsIn(), 1800)
        time.now += 1799
        await controller.check()
        XCTAssertTrue(controller.isHolding)
        time.now += 1
        await controller.check()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(notifier.workEnds, [300], "Keep awake during the grace period announces nothing new")
    }

    func testKeepAwakeChangesNothingWhileOff() async {
        let controller = makeController()
        let kept3 = await controller.keepAwake(minutes: 30)
        XCTAssertFalse(kept3)
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(sessions.calls, [])
    }

    func testKeepAwakeChangesNothingAfterAProtectionStoppedWork() async throws {
        let controller = try await holdingForWork()
        temperature.value = 50
        await controller.check()
        XCTAssertFalse(controller.isHolding)
        let kept4 = await controller.keepAwake(minutes: 30)
        XCTAssertFalse(kept4)
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(notifier.stops, ["The battery reached 50 °C."])
    }

    func testARefusedKeepAwakeIsNotRetried() async throws {
        sessions.startError = HelperError.timeout
        let controller = makeController()
        try await controller.select(.automatic)
        let kept5 = await controller.keepAwake(minutes: 30)
        XCTAssertFalse(kept5)
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(sessions.calls, ["start 120"])

        sessions.startError = nil
        time.now += 10
        await controller.check()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(sessions.calls, ["start 120"], "No session works, so nothing asks for the hold again")
    }

    func testSleepNowEndsTheHoldAndSleeps() async throws {
        let controller = try await holdingForWork()
        await controller.sleepNow()
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(systemSleeper.count, 1)
        XCTAssertEqual(controller.lastStop?.reason, .sleepNow)
        XCTAssertEqual(log.events.last, .modeOff(.automatic, .sleepNow))

        await controller.reconcile()
        XCTAssertFalse(controller.isHolding, "The agent still works, but Sleep now keeps Automatic from holding again")
    }

    func testSleepNowInOnFallsBackToAutomatic() async throws {
        let controller = makeController()
        try await controller.select(.on)
        await controller.sleepNow()
        XCTAssertEqual(controller.mode, .automatic)
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(systemSleeper.count, 1)
    }

    func testSleepNowWithoutAHoldStillSleeps() async {
        let controller = makeController()
        await controller.sleepNow()
        XCTAssertEqual(systemSleeper.count, 1)
        XCTAssertNil(controller.lastStop)
    }
}

extension ModeControllerTests {
    // MARK: Links and Shortcuts

    private func automation(for controller: ModeController) -> Automation {
        Automation(
            controller: controller,
            selectMode: { mode in
                try? await controller.select(mode)
                return controller.mode == mode ? nil : "refused"
            },
            waitUntilReady: {}
        )
    }

    func testShortcutKeepAwakeHoldsFromOff() async throws {
        let controller = makeController()
        try await automation(for: controller).keepAwake(minutes: 20)
        XCTAssertEqual(controller.mode, .automatic)
        XCTAssertTrue(controller.isHolding)
        await controller.reconcile()
        XCTAssertEqual(controller.sleepsIn(), 1200)
    }

    func testShortcutKeepAwakeInOnLeavesNoDeadlineForAutomatic() async throws {
        let controller = makeController()
        try await controller.select(.on)
        try await automation(for: controller).keepAwake(minutes: 60)
        try await controller.select(.automatic)
        await controller.reconcile()
        XCTAssertEqual(controller.sleepsIn(), 300, "Automatic keeps only its grace period")
    }

    func testShortcutKeepAwakeAfterAProtectionSaysWhy() async throws {
        let controller = try await holdingForWork()
        temperature.value = 50
        await controller.check()
        XCTAssertFalse(controller.isHolding)
        do {
            try await automation(for: controller).keepAwake(minutes: 30)
            XCTFail("a protection stop should refuse Keep Awake")
        } catch {
            XCTAssertEqual(error.localizedDescription, controller.message?.text)
            XCTAssertFalse(error.localizedDescription.isEmpty)
        }
        XCTAssertFalse(controller.isHolding)
    }

    func testShortcutStatusReadsTheController() async throws {
        let controller = try await holdingForWork()
        let status = await automation(for: controller).status()
        XCTAssertEqual(status.mode, .automatic)
        XCTAssertTrue(status.keepingAwake)
        XCTAssertEqual(status.sessions.map(\.name), ["Claude Code"])
    }
}
