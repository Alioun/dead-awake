import LidAwakeShared
import XCTest
@testable import LidAwakeCore

final class StatusLineTests: XCTestCase {
    private let eightyMinutes: TimeInterval = 80 * 60

    private func line(
        _ mode: MainSwitch,
        holding: Bool = true,
        paused: Bool = false,
        sleepsIn: TimeInterval? = nil,
        timer: TimeInterval? = nil,
        battery: BatteryLevel = .percent(82)
    ) -> String? {
        StatusLine.text(mode: mode, isHolding: holding, isPaused: paused, sleepsIn: sleepsIn, timerRemaining: timer, battery: battery)
    }

    func testOffShowsNothing() {
        XCTAssertNil(line(.off))
        XCTAssertNil(line(.off, holding: false))
    }

    func testAutomaticWithoutWorkWaits() {
        XCTAssertEqual(line(.automatic, holding: false), "Waiting for work")
    }

    func testHoldingShowsTheBattery() {
        XCTAssertEqual(line(.automatic), "Battery 82%")
        XCTAssertEqual(line(.on), "Battery 82%")
    }

    func testHoldingWithTimer() {
        XCTAssertEqual(line(.on, timer: eightyMinutes), "1 h 20 min left · Battery 82%")
    }

    func testGraceAfterTheWorkComesFirst() {
        XCTAssertEqual(line(.automatic, sleepsIn: 4 * 60 + 10, timer: eightyMinutes), "Sleeps in 5 min · 1 h 20 min left · Battery 82%")
    }

    func testPausedOnBattery() {
        XCTAssertEqual(line(.automatic, paused: true, timer: eightyMinutes), "Paused · on battery")
        XCTAssertEqual(line(.on, holding: false, paused: true), "Paused · on battery")
    }

    func testUnreadableBattery() {
        XCTAssertEqual(line(.on, timer: eightyMinutes, battery: .unknown), "1 h 20 min left · Battery unknown")
        XCTAssertEqual(line(.on, battery: .unknown), "Battery unknown")
    }

    func testMacWithoutBattery() {
        XCTAssertEqual(line(.on, timer: eightyMinutes, battery: .none), "1 h 20 min left")
        XCTAssertNil(line(.on, battery: .none))
    }

    func testRemainingTimeRoundsUpToMinutes() {
        XCTAssertEqual(DurationFormat.remaining(1), "1 min")
        XCTAssertEqual(DurationFormat.remaining(45 * 60), "45 min")
        XCTAssertEqual(DurationFormat.remaining(7200), "2 h")
        XCTAssertEqual(DurationFormat.remaining(4741), "1 h 20 min")
    }

    func testCelsius() {
        XCTAssertEqual(DurationFormat.celsius(45), "45 °C")
    }
}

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

final class OpeningFocusTests: XCTestCase {
    func testOffFocusesOff() {
        XCTAssertEqual(OpeningFocus.card(selected: .off), .off)
    }

    func testOnFocusesOn() {
        XCTAssertEqual(OpeningFocus.card(selected: .on), .on)
    }

    func testAutomaticFocusesAutomatic() {
        XCTAssertEqual(OpeningFocus.card(selected: .automatic), .automatic)
    }

    func testFocusOnSelectedCardFollowsNewSelection() {
        XCTAssertEqual(OpeningFocus.card(focused: .on, previous: .on, selected: .automatic), .automatic)
    }

    func testFocusOnOtherCardMovesToNewSelection() {
        XCTAssertEqual(OpeningFocus.card(focused: .off, previous: .on, selected: .automatic), .automatic)
    }

    func testFocusOnCardMovesToOffWhenModeEndsOnItsOwn() {
        XCTAssertEqual(OpeningFocus.card(focused: .automatic, previous: .automatic, selected: .off), .off)
    }

    func testFocusOnCardThatBecomesSelectedStaysOnIt() {
        XCTAssertEqual(OpeningFocus.card(focused: .automatic, previous: .off, selected: .automatic), .automatic)
    }

    func testNoFocusOnCardsStaysAsIs() {
        XCTAssertNil(OpeningFocus.card(focused: nil, previous: .off, selected: .automatic))
        XCTAssertNil(OpeningFocus.card(focused: nil, previous: .automatic, selected: .off))
    }

    func testUnchangedModeKeepsFocus() {
        XCTAssertEqual(OpeningFocus.card(focused: .off, previous: .on, selected: .on), .off)
        XCTAssertEqual(OpeningFocus.card(focused: .automatic, previous: .automatic, selected: .automatic), .automatic)
        XCTAssertNil(OpeningFocus.card(focused: nil, previous: .on, selected: .on))
    }
}

final class CardFocusRingTests: XCTestCase {
    func testSelectedCardWithFocusHasNoRingOfItsOwn() {
        XCTAssertFalse(CardFocusRing.isShown(card: .automatic, focused: .automatic, selected: .automatic))
    }

    func testOtherCardWithFocusHasRing() {
        XCTAssertTrue(CardFocusRing.isShown(card: .automatic, focused: .automatic, selected: .off))
    }

    func testCardWithoutFocusHasNoRing() {
        XCTAssertFalse(CardFocusRing.isShown(card: .automatic, focused: .off, selected: .on))
        XCTAssertFalse(CardFocusRing.isShown(card: .automatic, focused: nil, selected: .off))
    }
}
