import XCTest
@testable import LidAwakeCore

@MainActor
private final class FakeInstaller: HelperInstalling {
    var state: HelperState
    var isInApplications = true
    /// The state registration leaves behind.
    var stateAfterInstall: HelperState = .ready
    /// What the admin prompt returns, and the state an approval leaves behind.
    var approvalResult: ToolApprovalResult = .approved
    var stateAfterApproval: HelperState = .notInstalled
    private(set) var calls: [String] = []

    init(_ state: HelperState) {
        self.state = state
    }

    func refresh() async {
        calls.append("refresh")
    }

    func install() async {
        calls.append("install")
        state = stateAfterInstall
    }

    func approve() async -> ToolApprovalResult {
        calls.append("approve")
        if approvalResult == .approved {
            state = stateAfterApproval
        }
        return approvalResult
    }
}

@MainActor
final class HelperSetupTests: XCTestCase {
    private var selected: [MainSwitch] = []
    private var dismissals = 0
    private var wakeSyncs = 0

    private func makeSetup(_ helper: FakeInstaller) -> HelperSetup {
        HelperSetup(
            helper: helper,
            dismissModeMessage: { [unowned self] in self.dismissals += 1 },
            selectMode: { [unowned self] in self.selected.append($0) },
            syncWake: { [unowned self] in self.wakeSyncs += 1 }
        )
    }

    private func waitingForApproval() async -> (FakeInstaller, HelperSetup) {
        let helper = FakeInstaller(.notApproved)
        let setup = makeSetup(helper)
        await setup.select(.automatic)
        return (helper, setup)
    }

    func testOnWaitsForTheHelperLikeAutomatic() async {
        let helper = FakeInstaller(.notApproved)
        let setup = makeSetup(helper)
        await setup.select(.on)
        XCTAssertEqual(setup.prompt, .approval)
        XCTAssertEqual(selected, [])

        await setup.performPromptAction()
        XCTAssertEqual(selected, [.on])
        XCTAssertNil(setup.prompt)
    }

    func testNoPromptBeforeModeIsChosen() {
        let helper = FakeInstaller(.notInstalled)
        let setup = makeSetup(helper)
        XCTAssertNil(setup.prompt)
        XCTAssertFalse(setup.isWaiting)
        XCTAssertEqual(helper.calls, [])
    }

    func testChoosingAnyModeDismissesModeMessage() async {
        let (_, setup) = await waitingForApproval()
        XCTAssertEqual(setup.prompt, .approval)
        XCTAssertEqual(dismissals, 1)
        XCTAssertEqual(selected, [])

        await setup.select(.off)
        XCTAssertEqual(dismissals, 2)
        await setup.select(.on)
        XCTAssertEqual(dismissals, 3)
    }

    func testReadyHelperStartsModeAtOnce() async {
        let helper = FakeInstaller(.ready)
        let setup = makeSetup(helper)
        await setup.select(.automatic)
        XCTAssertEqual(helper.calls, ["refresh"])
        XCTAssertEqual(selected, [.automatic])
        XCTAssertNil(setup.prompt)
        XCTAssertFalse(setup.isWaiting)
    }

    func testMissingHelperIsRegisteredAndModeStarts() async {
        let helper = FakeInstaller(.notInstalled)
        let setup = makeSetup(helper)
        await setup.select(.automatic)
        XCTAssertEqual(helper.calls, ["refresh", "install"])
        XCTAssertEqual(selected, [.automatic])
        XCTAssertNil(setup.prompt)
    }

    func testOutdatedHelperIsReinstalledAndModeStarts() async {
        let helper = FakeInstaller(.outdated)
        let setup = makeSetup(helper)
        await setup.select(.automatic)
        XCTAssertEqual(helper.calls, ["refresh", "install"])
        XCTAssertEqual(selected, [.automatic])
        XCTAssertNil(setup.prompt)
    }

    func testApprovalPromptThenModeStartsOnApproval() async {
        let (helper, setup) = await waitingForApproval()
        XCTAssertEqual(setup.prompt, .approval)
        XCTAssertEqual(setup.prompt?.action, .approve)
        XCTAssertTrue(setup.isWaiting)
        XCTAssertEqual(selected, [])
        XCTAssertEqual(helper.calls, ["refresh"], "nothing is registered before the approval")

        await setup.performPromptAction()
        XCTAssertEqual(helper.calls, ["refresh", "approve", "refresh", "install"])
        XCTAssertEqual(selected, [.automatic])
        XCTAssertNil(setup.prompt)
        XCTAssertFalse(setup.isWaiting)
    }

    func testApprovalWaitsForTheButton() async {
        let (helper, setup) = await waitingForApproval()
        for _ in 0..<100 {
            await Task.yield()
        }
        XCTAssertEqual(helper.calls, ["refresh"])
        XCTAssertEqual(setup.prompt, .approval)
        XCTAssertTrue(setup.isWaiting)
    }

    func testOutdatedToolAsksForApprovalAgain() async {
        let helper = FakeInstaller(.toolOutdated)
        helper.stateAfterApproval = .ready
        let setup = makeSetup(helper)
        await setup.select(.automatic)
        XCTAssertEqual(setup.prompt, .toolUpdate)
        XCTAssertEqual(setup.prompt?.action, .approve)
        XCTAssertEqual(helper.calls, ["refresh"])

        await setup.performPromptAction()
        XCTAssertEqual(helper.calls, ["refresh", "approve", "refresh"])
        XCTAssertEqual(selected, [.automatic])
        XCTAssertNil(setup.prompt)
    }

    func testCancelledApprovalKeepsThePrompt() async {
        let (helper, setup) = await waitingForApproval()
        helper.approvalResult = .cancelled
        await setup.performPromptAction()
        XCTAssertEqual(helper.calls, ["refresh", "approve"])
        XCTAssertEqual(setup.prompt, .approval)
        XCTAssertTrue(setup.isWaiting)
        XCTAssertFalse(setup.isWorking)
        XCTAssertEqual(selected, [])
    }

    func testFailedApprovalShowsTheErrorAndTryAgainAsksAgain() async {
        let (helper, setup) = await waitingForApproval()
        helper.approvalResult = .failed("The tool that changes sleep settings could not be installed.")
        await setup.performPromptAction()
        XCTAssertEqual(setup.prompt, .failed("The tool that changes sleep settings could not be installed."))
        XCTAssertEqual(setup.prompt?.action, .tryAgain)
        XCTAssertFalse(setup.isWaiting)

        await setup.performPromptAction()
        XCTAssertEqual(helper.calls, ["refresh", "approve", "refresh"])
        XCTAssertEqual(setup.prompt, .approval)
        XCTAssertEqual(selected, [])
    }

    func testApprovalOutsideApplicationsShowsTheMoveMessage() async {
        let helper = FakeInstaller(.notApproved)
        helper.isInApplications = false
        let setup = makeSetup(helper)
        await setup.select(.automatic)
        XCTAssertEqual(setup.prompt, .moveToApplications)
        XCTAssertEqual(helper.calls, ["refresh"])
        XCTAssertFalse(setup.isWaiting)
    }

    func testOutsideApplicationsNothingIsRegistered() async {
        let helper = FakeInstaller(.notInstalled)
        helper.isInApplications = false
        let setup = makeSetup(helper)
        await setup.select(.automatic)
        XCTAssertEqual(helper.calls, ["refresh"])
        XCTAssertEqual(setup.prompt, .moveToApplications)
        XCTAssertEqual(
            setup.prompt?.text,
            "Dead Awake needs to be in the Applications folder to keep the Mac awake."
        )
        XCTAssertFalse(setup.isWaiting)
        XCTAssertEqual(selected, [])
    }

    func testRegistrationFailureShowsErrorAndRetries() async {
        let helper = FakeInstaller(.notInstalled)
        helper.stateAfterInstall = .error("Registration failed.")
        let setup = makeSetup(helper)
        await setup.select(.automatic)
        XCTAssertEqual(setup.prompt, .failed("Registration failed."))
        XCTAssertEqual(setup.prompt?.actionTitle, "Try Again")
        XCTAssertFalse(setup.isWaiting)
        XCTAssertEqual(selected, [])

        helper.stateAfterInstall = .ready
        await setup.performPromptAction()
        XCTAssertEqual(helper.calls, ["refresh", "install", "refresh", "install"])
        XCTAssertEqual(selected, [.automatic])
        XCTAssertNil(setup.prompt)
    }

    func testSilentHelperShowsError() async {
        let helper = FakeInstaller(.error("The helper did not respond."))
        helper.stateAfterInstall = .error("The helper did not respond.")
        let setup = makeSetup(helper)
        await setup.select(.automatic)
        XCTAssertEqual(setup.prompt, .failed("The helper did not respond."))
        XCTAssertEqual(selected, [])
    }

    func testRegistrationWithoutEffectShowsError() async {
        let helper = FakeInstaller(.notInstalled)
        helper.stateAfterInstall = .notInstalled
        let setup = makeSetup(helper)
        await setup.select(.automatic)
        XCTAssertEqual(setup.prompt, .failed("The helper could not be installed."))
        XCTAssertEqual(selected, [])
    }

    func testOtherModeCancelsWaiting() async {
        for mode in [MainSwitch.off] {
            selected = []
            let (helper, setup) = await waitingForApproval()
            await setup.select(mode)
            XCTAssertNil(setup.prompt, "\(mode)")
            XCTAssertFalse(setup.isWaiting, "\(mode)")
            XCTAssertEqual(selected, [mode])

            await setup.performPromptAction()
            XCTAssertFalse(helper.calls.contains("approve"), "\(mode)")
            XCTAssertEqual(selected, [mode], "\(mode)")
        }
    }

    func testChoosingModeAgainStartsAHelperApprovedElsewhere() async {
        let (helper, setup) = await waitingForApproval()
        helper.state = .ready
        await setup.select(.automatic)
        XCTAssertEqual(selected, [.automatic])
        XCTAssertNil(setup.prompt)
    }

    // MARK: Wake at

    func testWakeWithReadyHelperAgreesAtOnceAndLeavesTheMode() async {
        let helper = FakeInstaller(.ready)
        let setup = makeSetup(helper)
        await setup.requestWake()
        XCTAssertEqual(helper.calls, ["refresh"])
        XCTAssertEqual(wakeSyncs, 1)
        XCTAssertEqual(selected, [])
        XCTAssertNil(setup.prompt)
    }

    func testWakeTakesTheApprovalPathWithoutTurningTheModeOn() async {
        let helper = FakeInstaller(.notApproved)
        let setup = makeSetup(helper)
        await setup.requestWake()
        XCTAssertEqual(helper.calls, ["refresh"])
        XCTAssertEqual(setup.prompt, .approval, "the same message as for Run with Lid Closed")
        XCTAssertEqual(setup.prompt?.action, .approve)
        XCTAssertFalse(setup.isWaiting, "no mode waits for the helper")
        XCTAssertEqual(wakeSyncs, 0)

        await setup.performPromptAction()
        XCTAssertEqual(helper.calls, ["refresh", "approve", "refresh", "install"])
        XCTAssertEqual(wakeSyncs, 1, "the wake is agreed after the approval")
        XCTAssertEqual(selected, [], "the mode is not turned on")
        XCTAssertNil(setup.prompt)
    }

    func testWakeOutsideApplicationsShowsTheSameMessage() async {
        let helper = FakeInstaller(.notInstalled)
        helper.isInApplications = false
        let setup = makeSetup(helper)
        await setup.requestWake()
        XCTAssertEqual(setup.prompt, .moveToApplications)
        XCTAssertEqual(wakeSyncs, 0)
    }

    func testWakeTryAgainRetriesTheWake() async {
        let helper = FakeInstaller(.notInstalled)
        helper.stateAfterInstall = .error("Registration failed.")
        let setup = makeSetup(helper)
        await setup.requestWake()
        XCTAssertEqual(setup.prompt, .failed("Registration failed."))

        helper.stateAfterInstall = .ready
        await setup.performPromptAction()
        XCTAssertEqual(wakeSyncs, 1)
        XCTAssertEqual(selected, [])
        XCTAssertNil(setup.prompt)
    }

    func testChoosingAnotherModeKeepsTheWakeWaiting() async {
        let helper = FakeInstaller(.notApproved)
        let setup = makeSetup(helper)
        await setup.requestWake()
        await setup.select(.off)
        XCTAssertEqual(selected, [.off])
        XCTAssertEqual(setup.prompt, .approval)

        await setup.performPromptAction()
        XCTAssertEqual(wakeSyncs, 1)
        XCTAssertEqual(selected, [.off])
    }

    func testTurningWakeOffDropsTheWait() async {
        let helper = FakeInstaller(.notApproved)
        let setup = makeSetup(helper)
        await setup.requestWake()
        setup.cancelWake()
        XCTAssertNil(setup.prompt)

        await setup.performPromptAction()
        XCTAssertEqual(helper.calls, ["refresh"])
        XCTAssertEqual(wakeSyncs, 0)
    }

    func testWakeDuringTheModeWaitIsAgreedWhenTheModeStarts() async {
        let (helper, setup) = await waitingForApproval()
        await setup.requestWake()
        XCTAssertTrue(setup.isWaiting, "the mode keeps waiting")
        XCTAssertEqual(helper.calls, ["refresh"])

        await setup.performPromptAction()
        XCTAssertEqual(selected, [.automatic])
        XCTAssertEqual(wakeSyncs, 1)
    }

    func testModeAloneDoesNotAgreeTheWake() async {
        let helper = FakeInstaller(.ready)
        let setup = makeSetup(helper)
        await setup.select(.automatic)
        XCTAssertEqual(selected, [.automatic])
        XCTAssertEqual(wakeSyncs, 0)
    }

    // MARK: Approval text

    private let wakeApprovalText =
        "Dead Awake needs your administrator password once to install the tool that changes sleep settings."
    private let modeApprovalText =
        "Dead Awake needs your administrator password once to install the tool that changes sleep settings. The mode turns on as soon as you approve."
    private let wakeUpdateText =
        "Dead Awake was updated and needs your administrator password to update the tool that changes sleep settings."
    private let modeUpdateText =
        "Dead Awake was updated and needs your administrator password to update the tool that changes sleep settings. The mode turns on as soon as you approve."

    private func helperMessage(_ setup: HelperSetup) -> WindowMessage? {
        WindowMessage.list(helper: setup.prompt, helperForWake: setup.isPromptForWake, mode: nil).first
    }

    func testWakeApprovalPromisesNothingAboutTheMode() async {
        for (state, text) in [(HelperState.notApproved, wakeApprovalText), (.toolOutdated, wakeUpdateText)] {
            let setup = makeSetup(FakeInstaller(state))
            await setup.requestWake()
            XCTAssertTrue(setup.isPromptForWake)
            let message = helperMessage(setup)
            XCTAssertEqual(message?.text, text)
            XCTAssertEqual(message?.title, "Approval needed")
            XCTAssertEqual(message?.action, .approve)
            XCTAssertEqual(message?.actionTitle, "Approve")
        }
    }

    func testModeApprovalKeepsItsTexts() async {
        for (state, text) in [(HelperState.notApproved, modeApprovalText), (.toolOutdated, modeUpdateText)] {
            let setup = makeSetup(FakeInstaller(state))
            await setup.select(.automatic)
            XCTAssertFalse(setup.isPromptForWake)
            XCTAssertEqual(helperMessage(setup)?.text, text)
        }
    }

    func testChoosingTheModeAfterTheWakeShowsTheModeText() async {
        let helper = FakeInstaller(.notApproved)
        let setup = makeSetup(helper)
        await setup.requestWake()
        await setup.select(.automatic)
        XCTAssertEqual(setup.prompt, .approval)
        XCTAssertEqual(helperMessage(setup)?.text, modeApprovalText)
    }

    func testOtherPromptsReadTheSameOnBothPaths() {
        for prompt in [HelperPrompt.moveToApplications, .failed("Registration failed.")] {
            XCTAssertEqual(prompt.text(forWake: true), prompt.text, "\(prompt)")
        }
    }
}

