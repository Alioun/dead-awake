import XCTest
@testable import LidAwakeCore
import LidAwakeShared

/// Plays launchctl for one job: `print` succeeds while the job is loaded.
private final class FakeLaunchctl: CommandRunning {
    var loaded = false
    var bootstrapStatus: Int32 = 0
    var bootoutUnloads = true
    private(set) var calls: [[String]] = []

    func run(_ path: String, _ arguments: [String], timeout: TimeInterval) throws -> CommandResult {
        XCTAssertEqual(path, "/bin/launchctl")
        calls.append(arguments)
        switch arguments.first {
        case "print":
            return CommandResult(status: loaded ? 0 : 113, output: "")
        case "bootout":
            if bootoutUnloads { loaded = false }
            return CommandResult(status: 0, output: "")
        case "bootstrap":
            if bootstrapStatus == 0 { loaded = true }
            return CommandResult(status: bootstrapStatus, output: "")
        default:
            XCTFail("unexpected launchctl \(arguments)")
            return CommandResult(status: 64, output: "")
        }
    }
}

final class LaunchAgentHelperServiceTests: XCTestCase {
    private let bundle = URL(fileURLWithPath: "/Applications/Dead Awake.app")
    private let helperPath = "/Applications/Dead Awake.app/Contents/MacOS/DeadAwakeHelper"
    private let service = "gui/501/io.github.alioun.dead-awake.helper"
    private var agents: URL!
    private var plist: URL { agents.appendingPathComponent("io.github.alioun.dead-awake.helper.plist") }

    override func setUpWithError() throws {
        agents = FileManager.default.temporaryDirectory
            .appendingPathComponent("LaunchAgentHelperServiceTests-\(UUID().uuidString)")
            .appendingPathComponent("LaunchAgents")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: agents.deletingLastPathComponent())
    }

    private func sut(_ launchctl: FakeLaunchctl, bundle: URL? = nil) -> LaunchAgentHelperService {
        LaunchAgentHelperService(
            runner: launchctl,
            bundleURL: bundle ?? self.bundle,
            launchAgentsDirectory: agents,
            userID: 501
        )
    }

    private func job() throws -> NSDictionary {
        let data = try Data(contentsOf: plist)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? NSDictionary)
    }

    func testTheJobNamesTheHelperInThisApp() {
        let job = HelperAgentPlist.job(helperPath: helperPath) as NSDictionary
        XCTAssertEqual(job["Label"] as? String, "io.github.alioun.dead-awake.helper")
        XCTAssertEqual(job["Program"] as? String, helperPath)
        XCTAssertEqual(job["MachServices"] as? [String: Bool], ["io.github.alioun.dead-awake.helper": true])
        XCTAssertEqual(job["RunAtLoad"] as? Bool, true)
        XCTAssertEqual(job["KeepAlive"] as? [String: Bool], ["SuccessfulExit": false])
        XCTAssertEqual(job.count, 5)
    }

    func testNoPlistIsNotRegistered() {
        let launchctl = FakeLaunchctl()
        launchctl.loaded = true
        XCTAssertEqual(sut(launchctl).registration, .notRegistered)
    }

    func testRegisterWritesThePlistAndLoadsIt() throws {
        let launchctl = FakeLaunchctl()
        let service = sut(launchctl)
        try service.register()
        XCTAssertEqual(launchctl.calls, [["print", self.service], ["bootstrap", "gui/501", plist.path]])
        XCTAssertEqual(try job(), HelperAgentPlist.job(helperPath: helperPath) as NSDictionary)
        XCTAssertEqual(service.registration, .enabled)
    }

    func testRegisterUnloadsALoadedJobFirst() throws {
        let launchctl = FakeLaunchctl()
        launchctl.loaded = true
        try sut(launchctl).register()
        XCTAssertEqual(launchctl.calls.map(\.first), ["print", "bootout", "bootstrap"])
        XCTAssertEqual(launchctl.calls[1], ["bootout", service])
    }

    func testAPlistThatIsNotLoadedIsNotRegistered() throws {
        let launchctl = FakeLaunchctl()
        let service = sut(launchctl)
        try service.register()
        launchctl.loaded = false
        XCTAssertEqual(service.registration, .notRegistered)
    }

    func testAPlistForAnotherCopyOfTheAppIsStale() throws {
        let launchctl = FakeLaunchctl()
        try sut(launchctl, bundle: URL(fileURLWithPath: "/Users/someone/Applications/Dead Awake.app")).register()
        XCTAssertEqual(sut(launchctl).registration, .stale)
    }

    func testAnOlderPlistIsStale() throws {
        let launchctl = FakeLaunchctl()
        launchctl.loaded = true
        var older = HelperAgentPlist.job(helperPath: helperPath)
        older["AssociatedBundleIdentifiers"] = ["io.github.alioun.dead-awake"]
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: older, format: .xml, options: 0).write(to: plist)
        XCTAssertEqual(sut(launchctl).registration, .stale)
        try Data("not a plist".utf8).write(to: plist)
        XCTAssertEqual(sut(launchctl).registration, .stale)
    }

    func testAFailedBootstrapThrows() {
        let launchctl = FakeLaunchctl()
        launchctl.bootstrapStatus = 5
        XCTAssertThrowsError(try sut(launchctl).register()) { error in
            XCTAssertEqual(error as? HelperError, .agentNotLoaded(5))
        }
        XCTAssertEqual(sut(launchctl).registration, .notRegistered)
    }

    func testUnregisterUnloadsAndRemovesThePlist() async throws {
        let launchctl = FakeLaunchctl()
        let service = sut(launchctl)
        try service.register()
        try await service.unregister()
        XCTAssertFalse(FileManager.default.fileExists(atPath: plist.path))
        XCTAssertFalse(launchctl.loaded)
        XCTAssertTrue(launchctl.calls.contains(["bootout", self.service]))
        XCTAssertEqual(service.registration, .notRegistered)
    }

    func testUnregisterWithoutAJobDoesNothing() async throws {
        let launchctl = FakeLaunchctl()
        try await sut(launchctl).unregister()
        XCTAssertEqual(launchctl.calls, [["print", service], ["print", service]])
    }

    func testAJobThatStaysLoadedThrows() async throws {
        let launchctl = FakeLaunchctl()
        let service = sut(launchctl)
        try service.register()
        launchctl.bootoutUnloads = false
        do {
            try await service.unregister()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? HelperError, .agentNotUnloaded)
        }
    }
}
