import XCTest
@testable import LidAwakeCore

private struct RegisterError: Error {}

private final class FakeService: HelperService {
    var registration: HelperRegistration
    var registerResult: HelperRegistration = .enabled
    var registerThrows = false
    var onRegister: () -> Void = {}
    private(set) var calls: [String] = []

    init(_ registration: HelperRegistration) {
        self.registration = registration
    }

    func register() throws {
        calls.append("register")
        registration = registerResult
        onRegister()
        if registerThrows {
            throw RegisterError()
        }
    }

    func unregister() async throws {
        calls.append("unregister")
        registration = .notRegistered
    }
}

private final class FakeTool: ToolApproving {
    var current: ToolStatus
    var result: ToolApprovalResult = .approved
    var statusAfterApproval: ToolStatus = .current
    private(set) var approvals = 0

    init(_ status: ToolStatus = .current) {
        current = status
    }

    func status() -> ToolStatus { current }

    func approve() async -> ToolApprovalResult {
        approvals += 1
        if result == .approved {
            current = statusAfterApproval
        }
        return result
    }
}

private final class FakeConnection: HelperConnecting {
    var version: Int?
    var build: String? = "build-b"
    var buildFails = false
    private(set) var buildReads = 0

    init(_ version: Int?) {
        self.version = version
    }

    func protocolVersion() async throws -> Int {
        guard let version else { throw HelperError.timeout }
        return version
    }

    func buildIdentifier() async throws -> String? {
        buildReads += 1
        if buildFails {
            throw HelperError.timeout
        }
        return build
    }
}

private final class FakeWakes: ScheduledWakeService {
    var setError: Error?
    private(set) var minutes: [Int] = []
    /// The service calls made before the wakes were cancelled.
    private(set) var serviceCallsAtSet: [[String]] = []
    var service: FakeService?

    func setScheduledWake(minuteOfDay: Int) async throws {
        minutes.append(minuteOfDay)
        serviceCallsAtSet.append(service?.calls ?? [])
        if let setError { throw setError }
    }

    func scheduledWakes() async throws -> [Date] { [] }
}

@MainActor
final class HelperClientTests: XCTestCase {
    private let applications = URL(fileURLWithPath: "/Applications/Dead Awake.app")
    private let elsewhere = URL(fileURLWithPath: "/Users/someone/Downloads/Dead Awake.app")

    private var bundledBuild: String? = "build-b"

    private func client(
        _ service: FakeService,
        _ connection: FakeConnection,
        bundle: URL? = nil,
        tool: FakeTool = FakeTool()
    ) -> HelperClient {
        HelperClient(
            service: service,
            tool: tool,
            connection: connection,
            bundleURL: bundle ?? applications,
            expectedVersion: 1,
            reinstallDelay: {},
            bundledBuild: { self.bundledBuild }
        )
    }

    func testStateMapping() async {
        let cases: [(HelperRegistration, Int?, HelperState)] = [
            (.notRegistered, nil, .notInstalled),
            (.stale, 1, .outdated),
            (.stale, nil, .outdated),
            (.enabled, 1, .ready),
            (.enabled, 2, .outdated),
            (.enabled, nil, .error(HelperError.timeout.localizedDescription)),
        ]
        for (registration, version, expected) in cases {
            let sut = client(FakeService(registration), FakeConnection(version))
            await sut.refresh()
            XCTAssertEqual(sut.state, expected, "\(registration) \(String(describing: version))")
        }
    }

    func testRegisteredIsNotReadyWithoutReply() async {
        let sut = client(FakeService(.enabled), FakeConnection(nil))
        await sut.refresh()
        XCTAssertNotEqual(sut.state, .ready)
    }

    func testInstallOutsideApplicationsFails() async {
        let service = FakeService(.notRegistered)
        let sut = client(service, FakeConnection(nil), bundle: elsewhere)
        await sut.install()
        XCTAssertEqual(sut.state, .error(HelperError.notInApplications.localizedDescription))
        XCTAssertEqual(service.calls, [])
    }

    func testInstallRegistersTheAgent() async {
        let service = FakeService(.notRegistered)
        let sut = client(service, FakeConnection(1))
        await sut.install()
        XCTAssertEqual(sut.state, .ready)
        XCTAssertEqual(service.calls, ["register"])
    }

    func testInstallFailure() async {
        let service = FakeService(.notRegistered)
        service.registerResult = .notRegistered
        service.registerThrows = true
        let sut = client(service, FakeConnection(nil))
        await sut.install()
        guard case .error = sut.state else {
            return XCTFail("expected error, got \(sut.state)")
        }
    }

    func testInstallReregistersOutdatedHelper() async {
        let service = FakeService(.enabled)
        service.registerResult = .enabled
        let connection = FakeConnection(2)
        let sut = client(service, connection)
        await sut.refresh()
        XCTAssertEqual(sut.state, .outdated)

        service.onRegister = { connection.version = 1 }
        await sut.install()
        XCTAssertEqual(service.calls, ["unregister", "register"])
        XCTAssertEqual(sut.state, .ready)
    }

    func testInstallReregistersSilentHelper() async {
        let service = FakeService(.enabled)
        service.registerResult = .enabled
        let sut = client(service, FakeConnection(nil))
        await sut.install()
        XCTAssertEqual(service.calls, ["unregister", "register"])
    }

    func testInstallKeepsReadyHelper() async {
        let service = FakeService(.enabled)
        let sut = client(service, FakeConnection(1))
        await sut.install()
        XCTAssertEqual(service.calls, [])
        XCTAssertEqual(sut.state, .ready)
    }

    func testUninstall() async {
        let service = FakeService(.enabled)
        let sut = client(service, FakeConnection(1))
        await sut.uninstall()
        XCTAssertEqual(service.calls, ["unregister"])
        XCTAssertEqual(sut.state, .notInstalled)
    }

    func testUninstallCancelsTheWakesBeforeUnregistering() async {
        let service = FakeService(.enabled)
        let wakes = FakeWakes()
        wakes.service = service
        let sut = client(service, FakeConnection(1))
        await sut.uninstall(cancelingWakesWith: wakes)
        XCTAssertEqual(wakes.minutes, [-1])
        XCTAssertEqual(wakes.serviceCallsAtSet, [[]], "the wakes go first")
        XCTAssertEqual(service.calls, ["unregister"])
        XCTAssertEqual(sut.state, .notInstalled)
    }

    func testUninstallUnregistersEvenWhenCancellingTheWakesFails() async {
        let service = FakeService(.enabled)
        let wakes = FakeWakes()
        wakes.setError = HelperError.timeout
        let sut = client(service, FakeConnection(1))
        await sut.uninstall(cancelingWakesWith: wakes)
        XCTAssertEqual(wakes.minutes, [-1])
        XCTAssertEqual(service.calls, ["unregister"])
        XCTAssertEqual(sut.state, .notInstalled)
    }

    func testUninstallLeavesTheWakesToAnotherProtocolOrASilentHelper() async {
        for version in [2, nil] as [Int?] {
            let service = FakeService(.enabled)
            let wakes = FakeWakes()
            let sut = client(service, FakeConnection(version))
            await sut.uninstall(cancelingWakesWith: wakes)
            XCTAssertEqual(wakes.minutes, [], "\(String(describing: version))")
            XCTAssertEqual(service.calls, ["unregister"])
        }
    }

    func testUninstallDoesNotChangeTheWakeSetting() async {
        let suite = "HelperClientTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = WakePreferences(defaults: defaults)
        preferences.wakeEnabled = true
        let sut = client(FakeService(.enabled), FakeConnection(1))
        await sut.uninstall(cancelingWakesWith: FakeWakes())
        XCTAssertTrue(WakePreferences(defaults: defaults).wakeEnabled)
    }

    // MARK: Setup states

    func testSetupStatesComeInOrderRuleToolAgent() async {
        let cases: [(ToolStatus, HelperRegistration, HelperState)] = [
            (.notApproved, .enabled, .notApproved),
            (.notApproved, .notRegistered, .notApproved),
            (.outdated, .enabled, .toolOutdated),
            (.outdated, .notRegistered, .toolOutdated),
            (.current, .notRegistered, .notInstalled),
            (.current, .enabled, .ready),
        ]
        for (tool, registration, expected) in cases {
            let sut = client(FakeService(registration), FakeConnection(1), tool: FakeTool(tool))
            await sut.refresh()
            XCTAssertEqual(sut.state, expected, "\(tool) \(registration)")
        }
    }

    func testApprovalInstallsTheToolAndLeavesTheAgentToInstall() async {
        let service = FakeService(.notRegistered)
        let tool = FakeTool(.notApproved)
        let sut = client(service, FakeConnection(1), tool: tool)
        let result = await sut.approve()
        XCTAssertEqual(result, .approved)
        XCTAssertEqual(tool.approvals, 1)
        XCTAssertEqual(sut.state, .notInstalled)
        XCTAssertEqual(service.calls, [])
    }

    func testCancelledApprovalKeepsTheState() async {
        let tool = FakeTool(.outdated)
        tool.result = .cancelled
        let sut = client(FakeService(.enabled), FakeConnection(1), tool: tool)
        let result = await sut.approve()
        XCTAssertEqual(result, .cancelled)
        XCTAssertEqual(sut.state, .toolOutdated)
    }

    func testApprovalOutsideApplicationsShowsNoPrompt() async {
        let tool = FakeTool(.notApproved)
        let sut = client(FakeService(.notRegistered), FakeConnection(nil), bundle: elsewhere, tool: tool)
        let result = await sut.approve()
        XCTAssertEqual(result, .failed(HelperError.notInApplications.localizedDescription))
        XCTAssertEqual(tool.approvals, 0)
        XCTAssertEqual(sut.state, .error(HelperError.notInApplications.localizedDescription))
    }

    func testInstallDoesNotReregisterAReadyAgentWhileTheToolIsOutdated() async {
        let service = FakeService(.enabled)
        let sut = client(service, FakeConnection(1), tool: FakeTool(.outdated))
        await sut.install()
        XCTAssertEqual(service.calls, [])
        XCTAssertEqual(sut.state, .toolOutdated)
    }

    func testLaunchLeavesAnOutdatedToolForTheSetup() async {
        let service = FakeService(.enabled)
        let tool = FakeTool(.outdated)
        let sut = client(service, FakeConnection(1), tool: tool)
        await sut.updateIfOutdated()
        XCTAssertEqual(service.calls, [])
        XCTAssertEqual(tool.approvals, 0)
        XCTAssertEqual(sut.state, .toolOutdated)
    }

    func testPrepareForSessionAsksForApproval() async {
        for status in [ToolStatus.notApproved, .outdated] {
            let sut = client(FakeService(.enabled), FakeConnection(1), tool: FakeTool(status))
            do {
                try await sut.prepareForSession()
                XCTFail("expected an error")
            } catch {
                XCTAssertEqual(
                    error as? HelperError,
                    .notReady("Approve Dead Awake with your administrator password first."),
                    "\(status)"
                )
            }
        }
    }

    func testCurrentRegistrationIsReady() async {
        let sut = client(FakeService(.enabled), FakeConnection(1))
        await sut.refresh()
        XCTAssertEqual(sut.state, .ready)
        XCTAssertTrue(sut.isRegistrationCurrent)
    }

    func testStaleRegistrationIsOutdated() async {
        let sut = client(FakeService(.stale), FakeConnection(1))
        await sut.refresh()
        XCTAssertEqual(sut.state, .outdated)
        XCTAssertFalse(sut.isRegistrationCurrent)
    }

    func testInstallReplacesStaleRegistration() async {
        let service = FakeService(.stale)
        let sut = client(service, FakeConnection(1))
        await sut.install()
        XCTAssertEqual(service.calls, ["unregister", "register"])
        XCTAssertEqual(sut.state, .ready)
        XCTAssertTrue(sut.isRegistrationCurrent)
    }

    func testFailedRegistrationLeavesTheAgentUnregistered() async {
        let service = FakeService(.stale)
        service.registerResult = .notRegistered
        service.registerThrows = true
        let sut = client(service, FakeConnection(1))
        await sut.install()
        XCTAssertEqual(service.calls, ["unregister", "register"])
        guard case .error = sut.state else {
            return XCTFail("expected error, got \(sut.state)")
        }
    }

    func testLaunchUpdatesStaleRegistration() async {
        let service = FakeService(.stale)
        let sut = client(service, FakeConnection(1))
        await sut.updateIfOutdated()
        XCTAssertEqual(service.calls, ["unregister", "register"])
        XCTAssertEqual(sut.state, .ready)
    }

    /// After the app moves or updates, the stale plist can name a helper that no longer exists.
    func testLaunchReinstallsStaleRegistrationWhoseHelperIsGone() async {
        let service = FakeService(.stale)
        let connection = FakeConnection(nil)
        service.onRegister = { connection.version = 1 }
        let sut = client(service, connection)
        await sut.updateIfOutdated()
        XCTAssertEqual(service.calls, ["unregister", "register"])
        XCTAssertEqual(sut.state, .ready)
        let ready = await sut.isReady()
        XCTAssertTrue(ready)
    }

    func testPrepareForSessionReinstallsStaleRegistrationWhoseHelperIsGone() async throws {
        let service = FakeService(.stale)
        let connection = FakeConnection(nil)
        service.onRegister = { connection.version = 1 }
        let sut = client(service, connection)
        try await sut.prepareForSession()
        XCTAssertEqual(service.calls, ["unregister", "register"])
        XCTAssertEqual(sut.state, .ready)
    }

    func testLaunchUpdatesOutdatedProtocol() async {
        let service = FakeService(.enabled)
        service.registerResult = .enabled
        let connection = FakeConnection(2)
        service.onRegister = { connection.version = 1 }
        let sut = client(service, connection)
        await sut.updateIfOutdated()
        XCTAssertEqual(service.calls, ["unregister", "register"])
        XCTAssertEqual(sut.state, .ready)
    }

    func testLaunchKeepsCurrentRegistration() async {
        let service = FakeService(.enabled)
        let sut = client(service, FakeConnection(1))
        await sut.updateIfOutdated()
        XCTAssertEqual(service.calls, [])
        XCTAssertEqual(sut.state, .ready)
    }

    func testLaunchSkipsUninstalledHelper() async {
        let service = FakeService(.notRegistered)
        let sut = client(service, FakeConnection(nil))
        await sut.updateIfOutdated()
        XCTAssertEqual(service.calls, [])
        XCTAssertEqual(sut.state, .notInstalled)
    }

    func testLaunchOutsideApplicationsDoesNotReregister() async {
        let service = FakeService(.stale)
        let sut = client(service, FakeConnection(1), bundle: elsewhere)
        await sut.updateIfOutdated()
        XCTAssertEqual(service.calls, [])
        XCTAssertEqual(sut.state, .error(HelperError.notInApplications.localizedDescription))
    }

    func testPrepareForSessionReregistersStaleRegistration() async throws {
        let service = FakeService(.stale)
        let sut = client(service, FakeConnection(1))
        try await sut.prepareForSession()
        XCTAssertEqual(service.calls, ["unregister", "register"])
        XCTAssertEqual(sut.state, .ready)
    }

    func testMatchingBuildIsReady() async {
        let service = FakeService(.enabled)
        let sut = client(service, FakeConnection(1))
        await sut.updateIfOutdated()
        XCTAssertEqual(service.calls, [])
        XCTAssertEqual(sut.state, .ready)
    }

    func testDifferentBuildIsOutdated() async {
        let connection = FakeConnection(1)
        connection.build = "build-a"
        let sut = client(FakeService(.enabled), connection)
        await sut.refresh()
        XCTAssertEqual(sut.state, .outdated)
    }

    func testLaunchReregistersHelperOfAnotherBuild() async {
        let service = FakeService(.enabled)
        service.registerResult = .enabled
        let connection = FakeConnection(1)
        connection.build = "build-a"
        service.onRegister = { connection.build = "build-b" }
        let sut = client(service, connection)
        await sut.updateIfOutdated()
        XCTAssertEqual(service.calls, ["unregister", "register"])
        XCTAssertEqual(sut.state, .ready)
    }

    func testStillDifferentBuildIsReregisteredOnceAtLaunchAndOnceBeforeSession() async {
        let service = FakeService(.enabled)
        service.registerResult = .enabled
        let connection = FakeConnection(1)
        connection.build = "build-a"
        let sut = client(service, connection)
        await sut.updateIfOutdated()
        XCTAssertEqual(service.calls, ["unregister", "register"])
        XCTAssertEqual(sut.state, .outdated)

        do {
            try await sut.prepareForSession()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(
                error as? HelperError,
                .notReady(String(localized: "The helper could not be updated."))
            )
        }
        XCTAssertEqual(service.calls, ["unregister", "register", "unregister", "register"])
        XCTAssertEqual(sut.state, .outdated)
    }

    func testUnreadableRunningBuildIsNotOutdated() async {
        let service = FakeService(.enabled)
        let failing = FakeConnection(1)
        failing.buildFails = true
        let silent = FakeConnection(1)
        silent.build = nil
        for connection in [failing, silent] {
            let sut = client(service, connection)
            await sut.updateIfOutdated()
            XCTAssertEqual(sut.state, .ready)
        }
        XCTAssertEqual(service.calls, [])
    }

    func testUnreadableBundledBuildIsNotOutdated() async throws {
        bundledBuild = nil
        let service = FakeService(.enabled)
        let connection = FakeConnection(1)
        connection.build = "build-a"
        let sut = client(service, connection)
        try await sut.prepareForSession()
        XCTAssertEqual(service.calls, [])
        XCTAssertEqual(sut.state, .ready)
    }

    func testProtocolVersionIsCheckedBeforeBuild() async {
        let connection = FakeConnection(2)
        let sut = client(FakeService(.enabled), connection)
        await sut.refresh()
        XCTAssertEqual(sut.state, .outdated)
        XCTAssertEqual(connection.buildReads, 0)
    }

    func testBuildStatus() async {
        let connection = FakeConnection(1)
        let sut = client(FakeService(.enabled), connection)
        let current = await sut.buildStatus()
        XCTAssertEqual(current, .current)
        connection.build = "build-a"
        let stale = await sut.buildStatus()
        XCTAssertEqual(stale, .stale)
        connection.buildFails = true
        let unknown = await sut.buildStatus()
        XCTAssertEqual(unknown, .unknown)
    }

    func testBuildStatusField() {
        XCTAssertEqual(HelperBuildStatus.current.statusField, "build=current")
        XCTAssertEqual(HelperBuildStatus.stale.statusField, "build=stale")
        XCTAssertEqual(HelperBuildStatus.unknown.statusField, "build=unknown")
    }
}
