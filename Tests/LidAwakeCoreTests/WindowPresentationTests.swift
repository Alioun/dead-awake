import LidAwakeShared
import XCTest
@testable import LidAwakeCore

final class SessionLineTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testNameAndState() {
        let session = WorkSession(id: "a", kind: .agent, name: "Claude Code", startedAt: start)
        XCTAssertEqual(SessionLine.text(for: session), "Claude Code: working")
    }

    func testProjectFolderShowsItsLastComponent() {
        let session = WorkSession(
            id: "a", kind: .build, name: "swift build", projectFolder: "/Users/me/projects/atlas", state: .waiting, startedAt: start
        )
        XCTAssertEqual(SessionLine.text(for: session), "swift build · atlas: waiting")
    }

    func testAWorkingBuildShowsItsNameAlone() {
        let session = WorkSession(id: "b", kind: .build, name: "Build running: swift-frontend", startedAt: start)
        XCTAssertEqual(SessionLine.text(for: session), "Build running: swift-frontend")
    }

    func testStates() {
        XCTAssertEqual(SessionLine.stateText(.working), "working")
        XCTAssertEqual(SessionLine.stateText(.waiting), "waiting")
        XCTAssertEqual(SessionLine.stateText(.finished), "finished")
    }
}

final class MainSwitchTests: XCTestCase {
    func testPositionsInOrder() {
        XCTAssertEqual(MainSwitch.allCases, [.off, .automatic, .on])
        XCTAssertEqual(MainSwitch.allCases.map(\.name), ["Off", "Automatic", "On"])
    }

    func testOnIsNeverRestoredAtLaunch() {
        XCTAssertEqual(MainSwitch.off.atLaunch, .off)
        XCTAssertEqual(MainSwitch.automatic.atLaunch, .automatic)
        XCTAssertEqual(MainSwitch.on.atLaunch, .automatic)
    }
}

final class WindowMessageTests: XCTestCase {
    private func only(helper: HelperPrompt? = nil, mode: ModeMessage? = nil) -> WindowMessage? {
        let messages = WindowMessage.list(helper: helper, mode: mode)
        XCTAssertEqual(messages.count, 1)
        return messages.first
    }

    func testNothingToSay() {
        XCTAssertEqual(WindowMessage.list(helper: nil, mode: nil), [])
    }

    func testPauseOnBatteryTakesTheModePlace() {
        let messages = WindowMessage.list(helper: .approval, mode: nil, isPausedOnBattery: true)
        XCTAssertEqual(messages.map(\.source), [.helper, .mode])
        XCTAssertEqual(messages.last?.kind, .info)
        XCTAssertEqual(messages.last?.title, "Dead Awake paused")
        XCTAssertEqual(
            messages.last?.text,
            "Only while charging is on, so the Mac sleeps as usual until power is connected."
        )
        XCTAssertNil(messages.last?.actionTitle)
        XCTAssertFalse(messages.last?.isDismissible ?? true)
    }

    func testModeMessageWinsOverThePause() {
        let messages = WindowMessage.list(helper: nil, mode: .failed("Boom"), isPausedOnBattery: true)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?.title, "Something went wrong")
    }

    func testNoPauseNoBanner() {
        XCTAssertEqual(WindowMessage.list(helper: nil, mode: nil, isPausedOnBattery: false), [])
    }

    func testApproval() {
        let message = only(helper: .approval)
        XCTAssertEqual(message?.kind, .actionNeeded)
        XCTAssertEqual(message?.title, "Approval needed")
        XCTAssertEqual(
            message?.text,
            "Dead Awake needs your administrator password once to install the tool that changes sleep settings. The mode turns on as soon as you approve."
        )
        XCTAssertEqual(message?.action, .approve)
        XCTAssertEqual(message?.actionTitle, "Approve")
    }

    func testToolUpdate() {
        let message = only(helper: .toolUpdate)
        XCTAssertEqual(message?.kind, .actionNeeded)
        XCTAssertEqual(message?.title, "Approval needed")
        XCTAssertEqual(
            message?.text,
            "Dead Awake was updated and needs your administrator password to update the tool that changes sleep settings. The mode turns on as soon as you approve."
        )
        XCTAssertEqual(message?.action, .approve)
        XCTAssertEqual(message?.actionTitle, "Approve")
    }

    func testMoveToApplications() {
        let message = only(helper: .moveToApplications)
        XCTAssertEqual(message?.kind, .actionNeeded)
        XCTAssertEqual(message?.title, "Move Dead Awake to Applications")
        XCTAssertEqual(message?.text, "Dead Awake needs to be in the Applications folder to keep the Mac awake.")
        XCTAssertNil(message?.action)
        XCTAssertNil(message?.actionTitle)
    }

    func testHelperFailed() {
        let message = only(helper: .failed("Broken"))
        XCTAssertEqual(message?.kind, .error)
        XCTAssertEqual(message?.title, "The helper did not start")
        XCTAssertEqual(message?.text, "Broken")
        XCTAssertEqual(message?.action, .tryAgain)
        XCTAssertEqual(message?.actionTitle, "Try Again")
    }

    func testCouldNotTurnOn() {
        let message = only(mode: .couldNotTurnOn("The battery is at 12%, at or below the 20% limit."))
        XCTAssertEqual(message?.kind, .error)
        XCTAssertEqual(message?.title, "Could not turn on")
        XCTAssertEqual(message?.text, "The battery is at 12%, at or below the 20% limit.")
        XCTAssertNil(message?.action)
        XCTAssertNil(message?.actionTitle)
    }

    func testTurnedOff() {
        let message = only(mode: .turnedOff("The timer ran out."))
        XCTAssertEqual(message?.kind, .info)
        XCTAssertEqual(message?.title, "Dead Awake turned off")
        XCTAssertEqual(message?.text, "The timer ran out.")
        XCTAssertNil(message?.action)
        XCTAssertNil(message?.actionTitle)
    }

    func testTurnedOffWithError() {
        let message = only(mode: .turnedOffWithError("The helper did not respond."))
        XCTAssertEqual(message?.kind, .error)
        XCTAssertEqual(message?.title, "Dead Awake turned off")
        XCTAssertEqual(message?.text, "The helper did not respond.")
        XCTAssertNil(message?.actionTitle)
    }

    func testFailed() {
        let message = only(mode: .failed("Broken"))
        XCTAssertEqual(message?.kind, .error)
        XCTAssertEqual(message?.title, "Something went wrong")
        XCTAssertEqual(message?.text, "Broken")
        XCTAssertNil(message?.actionTitle)
    }

    func testRestarted() {
        let message = only(mode: .restarted)
        XCTAssertEqual(message?.kind, .info)
        XCTAssertEqual(message?.title, "Dead Awake turned off")
        XCTAssertEqual(message?.text, "Dead Awake was restarted. Turn the mode on again if you need it.")
        XCTAssertNil(message?.action)
        XCTAssertNil(message?.actionTitle)
    }

    func testHelperMessageStandsAboveModeMessage() {
        let messages = WindowMessage.list(helper: .approval, mode: .turnedOff("The timer ran out."))
        XCTAssertEqual(messages.map(\.source), [.helper, .mode])
        XCTAssertEqual(messages.map(\.title), ["Approval needed", "Dead Awake turned off"])
    }
}
