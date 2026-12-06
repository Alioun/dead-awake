import LidAwakeShared
import XCTest
@testable import LidAwakeCore

@MainActor
private final class FakeLocal: LocalNotifying {
    var onCommand: ((AlertCommand) -> Void)?
    private(set) var posts: [(title: String, body: String, choices: Bool)] = []

    func requestAuthorization() {}

    func post(title: String, body: String, offersChoices: Bool) {
        posts.append((title, body, offersChoices))
    }
}

private final class FakeNtfy: NtfyPublishing, @unchecked Sendable {
    var error: Error?
    private(set) var pushes: [(push: NtfyPush, server: URL, token: String?)] = []

    func publish(_ push: NtfyPush, to server: URL, token: String?) async throws {
        pushes.append((push, server, token))
        if let error { throw error }
    }
}

@MainActor
private final class FakeListener: NtfyCommandListening {
    private(set) var starts: [(server: URL, topic: String, token: String?)] = []
    private(set) var stops = 0
    var onCommand: ((AlertCommand) -> Void)?

    func start(server: URL, topic: String, token: String?, onCommand: @escaping (AlertCommand) -> Void) {
        starts.append((server, topic, token))
        self.onCommand = onCommand
    }

    func stop() {
        stops += 1
    }
}

@MainActor
private final class FakeTokens: TokenStoring {
    var token: String?

    func read() -> String? { token }
    func write(_ token: String?) { self.token = token }
}

private final class FakeLid: LidStateReading {
    var closed = false
    func isClosed() -> Bool { closed }
}

private final class FakeDisplays: ExternalDisplayReading {
    var connected = false
    func isConnected() -> Bool { connected }
}

@MainActor
private final class NoSessions: LidSessionService, HelperPreparing {
    func prepareForSession() async throws {}
    func isReady() async -> Bool { true }
    func startSession(leaseSeconds: Int, safety: SafetySettings) async throws {}
    func renewSession(leaseSeconds: Int, safety: SafetySettings) async throws {}
    func endSession() async throws {}
    func clearLeftover() async throws {}
    func sessionStatus() async throws -> HelperSessionStatus { throw CancellationError() }
    func lastStopReason() async throws -> StopRecord? { nil }
    func clearStopReason() async throws {}
}

private final class NoLid: LidMonitoring, PowerSourceMonitoring {
    func start(_ handler: @escaping (Bool) -> Void) {}
    func start(_ handler: @escaping () -> Void) {}
}

private final class NoTemperature: BatteryTemperatureReading {
    func celsius() -> Double? { nil }
}

private final class CountingSleeper: SystemSleeping {
    private(set) var count = 0
    func sleepNow() { count += 1 }
}

private final class NoAssertion: PowerAssertion {
    var isHeld: Bool { false }
    func acquire() throws {}
    func release() {}
}

private final class NoActivity: ActivityHolding {
    func begin() {}
    func end() {}
}

final class AlertEventTests: XCTestCase {
    func testWaitingNamesTheAgentAndTheProjectFolder() {
        let message = AlertEvent.agentWaiting(name: "Claude Code", folder: "/Users/me/projects/dead-awake").message
        XCTAssertEqual(message.headline, "Claude Code · dead-awake is waiting for you")
        XCTAssertNil(message.detail)
        XCTAssertTrue(message.offersChoices)
        XCTAssertTrue(message.isUrgent)
    }

    func testWaitingWithoutAFolderNamesTheAgent() {
        XCTAssertEqual(AlertEvent.agentWaiting(name: "Codex", folder: nil).message.headline, "Codex is waiting for you")
        XCTAssertEqual(AlertEvent.agentWaiting(name: "Codex", folder: "/").message.headline, "Codex is waiting for you")
    }

    func testWorkDoneSaysWhenTheMacSleeps() {
        let message = AlertEvent.workDone(minutes: 5).message
        XCTAssertEqual(message.headline, "All work is done")
        XCTAssertEqual(message.detail, "The Mac sleeps in 5 min.")
        XCTAssertTrue(message.offersChoices)
        XCTAssertFalse(message.isUrgent)
    }

    func testAProtectionStopCarriesNoButtons() {
        let message = AlertEvent.protectionStopped(title: "Dead Awake turned off", body: "The Mac got too hot.").message
        XCTAssertEqual(message.headline, "Dead Awake turned off")
        XCTAssertEqual(message.detail, "The Mac got too hot.")
        XCTAssertFalse(message.offersChoices)
    }

    func testFinishedAgentsAndRuns() {
        XCTAssertEqual(AlertEvent.agentFinished(name: "Codex", folder: "/w/atlas").message.headline, "Codex · atlas finished")
        XCTAssertEqual(AlertEvent.runFinished(name: "swift test", exitCode: 0).message.headline, "swift test finished")
        XCTAssertEqual(
            AlertEvent.runFinished(name: "swift test", exitCode: 2).message.headline,
            "swift test failed with exit code 2"
        )
    }

    func testCommandsAreExactWords() {
        XCTAssertEqual(AlertCommand(text: "keep awake"), .keepAwake)
        XCTAssertEqual(AlertCommand(text: "  Sleep Now\n"), .sleepNow)
        XCTAssertNil(AlertCommand(text: "sleep"))
        XCTAssertNil(AlertCommand(text: "keep awake please"))
        XCTAssertNil(AlertCommand(text: ""))
    }

    func testRouting() {
        XCTAssertEqual(AlertRoute.decide(lidClosed: false, externalDisplay: false, pushesReady: true), .notification)
        XCTAssertEqual(AlertRoute.decide(lidClosed: true, externalDisplay: false, pushesReady: true), .push)
        XCTAssertEqual(AlertRoute.decide(lidClosed: true, externalDisplay: true, pushesReady: true), .notification)
        XCTAssertEqual(AlertRoute.decide(lidClosed: true, externalDisplay: false, pushesReady: false), .notification)
    }
}

final class NtfyTests: XCTestCase {
    private let target = NtfyTarget(server: URL(string: "https://ntfy.example")!, topic: "alerts", commandTopic: "commands")

    private func json(_ push: NtfyPush) throws -> [String: Any] {
        let data = try JSONEncoder().encode(push)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testAPushWithButtonsPostsTheCommandsToTheCommandTopic() throws {
        let push = NtfyPush(AlertEvent.workDone(minutes: 5).message, title: "Dead Awake", target: target, token: nil)
        let object = try json(push)
        XCTAssertEqual(object["topic"] as? String, "alerts")
        XCTAssertEqual(object["title"] as? String, "Dead Awake")
        XCTAssertEqual(object["message"] as? String, "All work is done\nThe Mac sleeps in 5 min.")
        XCTAssertNil(object["priority"])
        let actions = try XCTUnwrap(object["actions"] as? [[String: Any]])
        XCTAssertEqual(actions.count, 2)
        XCTAssertEqual(actions.map { $0["label"] as? String }, ["Keep awake 30 min", "Sleep now"])
        XCTAssertEqual(actions.map { $0["body"] as? String }, ["keep awake", "sleep now"])
        for action in actions {
            XCTAssertEqual(action["action"] as? String, "http")
            XCTAssertEqual(action["url"] as? String, "https://ntfy.example/commands")
            XCTAssertEqual(action["method"] as? String, "POST")
            XCTAssertEqual(action["clear"] as? Bool, true)
            XCTAssertNil(action["headers"])
        }
    }

    func testTheButtonsCarryTheTokenForASelfHostedServer() throws {
        let push = NtfyPush(AlertEvent.workDone(minutes: 5).message, title: "Dead Awake", target: target, token: "tk_secret")
        let actions = try XCTUnwrap(try json(push)["actions"] as? [[String: Any]])
        XCTAssertEqual(actions.first?["headers"] as? [String: String], ["Authorization": "Bearer tk_secret"])
    }

    func testAnUrgentPushWithoutButtons() throws {
        let message = AlertEvent.protectionStopped(title: "Dead Awake turned off", body: "The timer ran out.").message
        let object = try json(NtfyPush(message, title: "Dead Awake", target: target, token: nil))
        XCTAssertEqual(object["priority"] as? Int, 4)
        XCTAssertNil(object["actions"])
    }

    func testTheStreamYieldsOnlyMessages() {
        XCTAssertNil(NtfyStream.message(fromLine: #"{"id":"a","time":1,"event":"open","topic":"commands"}"#))
        XCTAssertNil(NtfyStream.message(fromLine: #"{"id":"b","time":1,"event":"keepalive","topic":"commands"}"#))
        XCTAssertNil(NtfyStream.message(fromLine: "not json"))
        XCTAssertEqual(
            NtfyStream.message(fromLine: #"{"id":"c","time":1700000000,"event":"message","topic":"commands","message":"sleep now"}"#),
            NtfyStream.Message(id: "c", time: Date(timeIntervalSince1970: 1_700_000_000), text: "sleep now")
        )
    }

    func testAStaleCommandIsDropped() {
        let sent = Date(timeIntervalSince1970: 1_700_000_000)
        let message = NtfyStream.Message(id: "c", time: sent, text: "sleep now")
        XCTAssertEqual(NtfyStream.command(in: message, now: sent.addingTimeInterval(30)), .sleepNow)
        XCTAssertNil(NtfyStream.command(in: message, now: sent.addingTimeInterval(121)), "Sent while the Mac slept")
        XCTAssertNil(NtfyStream.command(in: NtfyStream.Message(id: "d", time: sent, text: "status"), now: sent))
    }

    func testTheSubscribeAddressResumesAfterTheLastMessage() {
        XCTAssertEqual(
            NtfyStream.subscribeURL(server: target.server, topic: "commands", since: nil).absoluteString,
            "https://ntfy.example/commands/json"
        )
        XCTAssertEqual(
            NtfyStream.subscribeURL(server: target.server, topic: "commands", since: "abc").absoluteString,
            "https://ntfy.example/commands/json?since=abc"
        )
    }

    func testTopicsAreLongRandomBase32() {
        XCTAssertEqual(AlertTopic.make(bytes: [0, 0, 0, 0, 0]), "aaaaaaaa")
        XCTAssertEqual(AlertTopic.make(bytes: [0xFF, 0xFF, 0xFF, 0xFF, 0xFF]), "77777777")
        let topic = AlertTopic.random()
        XCTAssertEqual(topic.count, 32)
        XCTAssertTrue(topic.allSatisfy { "abcdefghijklmnopqrstuvwxyz234567".contains($0) })
        XCTAssertNotEqual(topic, AlertTopic.random())
    }
}

@MainActor
final class AlertPreferencesTests: XCTestCase {
    private let suiteName = "AlertPreferencesTests-\(UUID().uuidString)"
    private var topics = 0

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func makePreferences() -> AlertPreferences {
        AlertPreferences(defaults: UserDefaults(suiteName: suiteName)!) { [unowned self] in
            topics += 1
            return "topic\(topics)"
        }
    }

    func testDefaults() {
        let preferences = makePreferences()
        XCTAssertTrue(preferences.agentWaiting)
        XCTAssertTrue(preferences.workDone)
        XCTAssertTrue(preferences.protectionStopped)
        XCTAssertFalse(preferences.agentFinished)
        XCTAssertFalse(preferences.pushesEnabled)
        XCTAssertEqual(preferences.server, "https://ntfy.sh")
        XCTAssertNil(preferences.pushTarget, "Nothing goes to ntfy before the user turns pushes on")
    }

    func testTurningPushesOnMakesTheTopicsOnce() {
        let preferences = makePreferences()
        preferences.setPushesEnabled(true)
        XCTAssertEqual(preferences.pushTarget, NtfyTarget(server: URL(string: "https://ntfy.sh")!, topic: "topic1", commandTopic: "topic2"))
        XCTAssertEqual(preferences.subscribeLink, "https://ntfy.sh/topic1")
        preferences.setPushesEnabled(false)
        preferences.setPushesEnabled(true)
        XCTAssertEqual(preferences.pushTarget?.topic, "topic1")

        let reloaded = makePreferences()
        XCTAssertEqual(reloaded.pushTarget?.commandTopic, "topic2")

        preferences.newTopics()
        XCTAssertEqual(preferences.pushTarget?.topic, "topic3")
        XCTAssertEqual(preferences.pushTarget?.commandTopic, "topic4")
    }

    func testServerAddresses() {
        XCTAssertEqual(AlertPreferences.serverURL(" https://push.example.org/ ")?.absoluteString, "https://push.example.org")
        XCTAssertEqual(AlertPreferences.serverURL("http://10.0.0.2:8080")?.absoluteString, "http://10.0.0.2:8080")
        XCTAssertNil(AlertPreferences.serverURL("ntfy.sh"))
        XCTAssertNil(AlertPreferences.serverURL("ftp://ntfy.sh"))
        XCTAssertNil(AlertPreferences.serverURL("https://ntfy.sh/?a=b"))

        let preferences = makePreferences()
        preferences.setPushesEnabled(true)
        preferences.server = "not a server"
        XCTAssertNil(preferences.pushTarget)
    }
}

@MainActor
final class AlertCenterTests: XCTestCase {
    private let local = FakeLocal()
    private let ntfy = FakeNtfy()
    private let listener = FakeListener()
    private let tokens = FakeTokens()
    private let lid = FakeLid()
    private let displays = FakeDisplays()
    private let sleeper = CountingSleeper()
    private let suiteName = "AlertCenterTests-\(UUID().uuidString)"
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private lazy var defaults = UserDefaults(suiteName: suiteName)!
    private lazy var preferences = AlertPreferences(defaults: defaults, makeTopic: { "t" + UUID().uuidString.prefix(8) })
    /// The center holds its controller weakly, as the app delegate owns it; the test owns it here.
    private var controller: ModeController?

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func makeCenter(mode: MainSwitch = .automatic) async throws -> (AlertCenter, ModeController) {
        let center = AlertCenter(
            preferences: preferences,
            local: local,
            publisher: ntfy,
            listener: listener,
            tokens: tokens,
            lid: lid,
            externalDisplays: displays,
            now: { [unowned self] in clock }
        )
        let none = NoSessions()
        let controller = ModeController(
            displayAssertion: NoAssertion(),
            helper: none,
            sessions: none,
            preferences: SafetyPreferences(defaults: defaults),
            notifier: center,
            activity: NoActivity(),
            powerSourceMonitor: NoLid(),
            batteryTemperature: NoTemperature(),
            lidMonitor: NoLid(),
            systemSleeper: sleeper,
            renewalSleep: { try await Task.sleep(nanoseconds: 3_600_000_000_000) },
            timerCheckSleep: { try await Task.sleep(nanoseconds: 3_600_000_000_000) }
        )
        if mode != .off {
            try await controller.select(mode)
        }
        center.attach(controller)
        self.controller = controller
        return (center, controller)
    }

    private func pushesOn() {
        preferences.setPushesEnabled(true)
    }

    func testAWaitingAgentGetsANotificationWithTheLidOpen() async throws {
        let (_, controller) = try await makeCenter()
        controller.registry.begin(id: "a", kind: .agent, name: "Claude Code", projectFolder: "/p/dead-awake")
        controller.registry.update(id: "a", state: .waiting)
        XCTAssertEqual(local.posts.map(\.title), ["Claude Code · dead-awake is waiting for you"])
        XCTAssertEqual(local.posts.first?.choices, true)
        XCTAssertTrue(ntfy.pushes.isEmpty)
    }

    func testAWaitingAgentIsPushedWithTheLidClosed() async throws {
        pushesOn()
        lid.closed = true
        tokens.token = "tk_1"
        let (center, controller) = try await makeCenter()
        controller.registry.begin(id: "a", kind: .agent, name: "Codex", projectFolder: "/p/atlas")
        controller.registry.update(id: "a", state: .waiting)
        await center.delivery?.value
        XCTAssertEqual(ntfy.pushes.count, 1)
        XCTAssertEqual(ntfy.pushes.first?.push.message, "Codex · atlas is waiting for you")
        XCTAssertEqual(ntfy.pushes.first?.push.topic, preferences.topic)
        XCTAssertEqual(ntfy.pushes.first?.server.absoluteString, "https://ntfy.sh")
        XCTAssertEqual(ntfy.pushes.first?.token, "tk_1")
        XCTAssertTrue(local.posts.isEmpty)
    }

    func testAClosedLidWithoutPushesFallsBackToANotification() async throws {
        lid.closed = true
        let (_, controller) = try await makeCenter()
        controller.registry.begin(id: "a", kind: .agent, name: "Codex")
        controller.registry.update(id: "a", state: .waiting)
        XCTAssertEqual(local.posts.count, 1)
        XCTAssertTrue(ntfy.pushes.isEmpty)
    }

    func testAFailedPushIsShownOnTheMac() async throws {
        pushesOn()
        lid.closed = true
        ntfy.error = NtfyError(statusCode: 500)
        let (center, controller) = try await makeCenter()
        controller.registry.begin(id: "a", kind: .agent, name: "Codex")
        controller.registry.update(id: "a", state: .waiting)
        await center.delivery?.value
        XCTAssertEqual(ntfy.pushes.count, 1)
        XCTAssertEqual(local.posts.map(\.title), ["Codex is waiting for you"])
    }

    func testWaitingIsAnnouncedOnceInFiveMinutes() async throws {
        let (_, controller) = try await makeCenter()
        controller.registry.begin(id: "a", kind: .agent, name: "Codex")
        controller.registry.update(id: "a", state: .waiting)
        controller.registry.update(id: "a", state: .working)
        clock += 120
        controller.registry.update(id: "a", state: .waiting)
        XCTAssertEqual(local.posts.count, 1)
        controller.registry.update(id: "a", state: .working)
        clock += 300
        controller.registry.update(id: "a", state: .waiting)
        XCTAssertEqual(local.posts.count, 2)
    }

    func testOnlyAChangeFromWorkingIsAnnounced() async throws {
        let (_, controller) = try await makeCenter()
        controller.registry.begin(id: "a", kind: .agent, name: "Codex", state: .waiting)
        controller.registry.begin(id: "b", kind: .build, name: "swift build")
        controller.registry.update(id: "b", state: .waiting)
        controller.registry.begin(id: "c", kind: .sleepAssertion, name: "caffeinate")
        controller.registry.update(id: "c", state: .waiting)
        XCTAssertTrue(local.posts.isEmpty)

        controller.registry.begin(id: "r", kind: .namedRun, name: "deploy")
        controller.registry.update(id: "r", state: .waiting)
        XCTAssertEqual(local.posts.map(\.title), ["deploy is waiting for you"])
    }

    func testTheWaitingToggleTurnsTheAlertOff() async throws {
        preferences.agentWaiting = false
        let (_, controller) = try await makeCenter()
        controller.registry.begin(id: "a", kind: .agent, name: "Codex")
        controller.registry.update(id: "a", state: .waiting)
        XCTAssertTrue(local.posts.isEmpty)
    }

    func testNoAlertsAboutWorkWhileOff() async throws {
        let (_, controller) = try await makeCenter(mode: .off)
        controller.registry.begin(id: "a", kind: .agent, name: "Codex")
        controller.registry.update(id: "a", state: .waiting)
        controller.registry.finish(id: "a")
        XCTAssertTrue(local.posts.isEmpty)
    }

    func testFinishedAgentsOnlyWhenAskedFor() async throws {
        let (_, controller) = try await makeCenter()
        controller.registry.begin(id: "a", kind: .agent, name: "Codex", projectFolder: "/p/atlas")
        controller.registry.finish(id: "a")
        XCTAssertTrue(local.posts.isEmpty)

        preferences.agentFinished = true
        controller.registry.begin(id: "b", kind: .agent, name: "Codex", projectFolder: "/p/atlas")
        controller.registry.finish(id: "b")
        XCTAssertEqual(local.posts.map(\.title), ["Codex · atlas finished"])
    }

    func testTheEndOfTheWorkIsAnnouncedWithButtons() async throws {
        pushesOn()
        lid.closed = true
        let (center, _) = try await makeCenter()
        center.workEnded(sleepsIn: 241)
        await center.delivery?.value
        let push = try XCTUnwrap(ntfy.pushes.first?.push)
        XCTAssertEqual(push.message, "All work is done\nThe Mac sleeps in 5 min.")
        XCTAssertEqual(push.actions?.map(\.body), ["keep awake", "sleep now"])
        XCTAssertEqual(push.actions?.first?.url, "https://ntfy.sh/\(preferences.commandTopic)")
    }

    func testAWaitingAgentGetsOneAlertNotTwo() async throws {
        let (center, controller) = try await makeCenter()
        controller.registry.begin(id: "a", kind: .agent, name: "Codex")
        controller.registry.update(id: "a", state: .waiting)
        center.workEnded(sleepsIn: 300)
        XCTAssertEqual(local.posts.map(\.title), ["Codex is waiting for you"])
    }

    func testTheEndOfTheWorkIsAnnouncedWhenNoWaitingAlertWentOut() async throws {
        preferences.agentWaiting = false
        let (center, controller) = try await makeCenter()
        controller.registry.begin(id: "a", kind: .agent, name: "Codex")
        controller.registry.update(id: "a", state: .waiting)
        center.workEnded(sleepsIn: 300)
        XCTAssertEqual(local.posts.map(\.title), ["All work is done"])
    }

    func testAnOldWaitingAlertDoesNotHideTheEndOfTheWork() async throws {
        let (center, controller) = try await makeCenter()
        controller.registry.begin(id: "a", kind: .agent, name: "Codex")
        controller.registry.update(id: "a", state: .waiting)
        controller.registry.begin(id: "b", kind: .agent, name: "Claude Code")
        clock += 3600
        controller.registry.finish(id: "b")
        center.workEnded(sleepsIn: 300)
        XCTAssertEqual(local.posts.map(\.title), ["Codex is waiting for you", "All work is done"])
    }

    func testAnUnwantedEndOfTheWorkStartsNoQuietTime() async throws {
        preferences.workDone = false
        let (center, _) = try await makeCenter()
        center.workEnded(sleepsIn: 300)
        preferences.workDone = true
        clock += 60
        center.workEnded(sleepsIn: 300)
        XCTAssertEqual(local.posts.map(\.title), ["All work is done"])
    }

    func testTheEndOfTheWorkIsAnnouncedOnceInFiveMinutes() async throws {
        let (center, _) = try await makeCenter()
        center.workEnded(sleepsIn: 300)
        clock += 120
        center.workEnded(sleepsIn: 300)
        XCTAssertEqual(local.posts.count, 1)
        clock += 180
        center.workEnded(sleepsIn: 300)
        XCTAssertEqual(local.posts.map(\.title), ["All work is done", "All work is done"])
    }

    func testAProtectionStopAndTheNoticesStayLocalOrPush() async throws {
        let (center, _) = try await makeCenter()
        center.postStop(title: "Dead Awake turned off", body: "The Mac got too hot.")
        center.post(title: "Dead Awake paused", body: "Running on battery.")
        XCTAssertEqual(local.posts.map(\.title), ["Dead Awake turned off", "Dead Awake paused"])
        XCTAssertEqual(local.posts.map(\.choices), [false, false])

        preferences.protectionStopped = false
        center.postStop(title: "Dead Awake turned off", body: "The timer ran out.")
        XCTAssertEqual(local.posts.count, 2)
    }

    func testARunAsksForItsAlert() async throws {
        let (center, _) = try await makeCenter(mode: .off)
        center.runFinished(.init(name: "swift test", exitCode: 1, notify: false))
        XCTAssertTrue(local.posts.isEmpty)
        center.runFinished(.init(name: "swift test", exitCode: 1, notify: true))
        XCTAssertEqual(local.posts.map(\.title), ["swift test failed with exit code 1"])
    }

    func testTheListenerFollowsThePushSettings() async throws {
        let (center, _) = try await makeCenter()
        XCTAssertTrue(listener.starts.isEmpty, "No listening before pushes are on")

        pushesOn()
        center.updateListener()
        XCTAssertEqual(listener.starts.count, 1)
        XCTAssertEqual(listener.starts.last?.topic, preferences.commandTopic)
        XCTAssertNil(listener.starts.last?.token)

        center.updateListener()
        XCTAssertEqual(listener.starts.count, 1, "Unchanged settings keep the connection")

        center.setToken("  tk_2 ")
        XCTAssertEqual(tokens.token, "tk_2")
        XCTAssertEqual(listener.starts.last?.token, "tk_2")

        center.setToken("")
        XCTAssertNil(tokens.token)

        preferences.setPushesEnabled(false)
        let stops = listener.stops
        center.updateListener()
        XCTAssertEqual(listener.stops, stops + 1)
    }

    func testCommandsReachTheController() async throws {
        pushesOn()
        let (center, controller) = try await makeCenter()
        center.updateListener()
        XCTAssertFalse(controller.isHolding)

        await center.perform(.keepAwake)
        XCTAssertTrue(controller.isHolding)
        await controller.reconcile()
        XCTAssertEqual(try XCTUnwrap(controller.sleepsIn()), 1800, accuracy: 5)

        await center.perform(.sleepNow)
        XCTAssertFalse(controller.isHolding)
        XCTAssertEqual(sleeper.count, 1)
        XCTAssertEqual(controller.lastStop?.reason, .sleepNow)
    }
}
