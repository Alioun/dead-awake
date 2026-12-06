import Combine
import Foundation

@MainActor
public protocol HelperInstalling: AnyObject {
    var state: HelperState { get }
    var isInApplications: Bool { get }
    func refresh() async
    func install() async
    func approve() async -> ToolApprovalResult
}

extension HelperClient: HelperInstalling {}

/// Gets the helper ready when Automatic or On is chosen and moves the switch once it is.
/// Turning Wake at on takes the same path, but agrees the wake with the helper instead.
///
/// The steps follow `HelperState`: the user approves the root tool with the admin prompt, which
/// also replaces an outdated tool, then the agent is registered without asking.
@MainActor
public final class HelperSetup: ObservableObject {
    /// What the window asks of the user; nil until Automatic or On is chosen and while nothing is needed.
    @Published public private(set) var prompt: HelperPrompt?
    /// True while the switch waits for the helper and moves once the user approves.
    @Published public private(set) var isWaiting = false
    /// True when the prompt comes from turning Wake at on rather than from choosing the mode.
    public var isPromptForWake: Bool { goal == .wake }
    /// True while the helper is being checked, approved or registered.
    @Published public private(set) var isWorking = false

    private let helper: HelperInstalling
    private let dismissModeMessage: () -> Void
    private let selectMode: (MainSwitch) async throws -> Void
    private let syncWake: () async -> Void
    private var attempt = 0
    private var goal = Goal.mode(.automatic)
    /// Wake at was turned on before the helper was ready; the wake is agreed once it is.
    private var wakeIsPending = false

    private enum Goal: Equatable {
        case mode(MainSwitch)
        case wake
    }

    public init(
        helper: HelperInstalling,
        dismissModeMessage: @escaping () -> Void = {},
        selectMode: @escaping (MainSwitch) async throws -> Void,
        syncWake: @escaping () async -> Void = {}
    ) {
        self.helper = helper
        self.dismissModeMessage = dismissModeMessage
        self.selectMode = selectMode
        self.syncWake = syncWake
    }

    /// The choice of a switch position. Off needs no helper; Automatic and On do.
    public func select(_ mode: MainSwitch) async {
        dismissModeMessage()
        guard mode != .off else {
            // A wait for Wake at does not depend on the switch.
            if goal != .wake {
                cancel()
            }
            try? await selectMode(mode)
            return
        }
        await requestHelper(for: .mode(mode))
    }

    /// Wake at turned on: gets the helper ready, asking for approval when needed, then agrees
    /// the wake with it. The mode is left as it is.
    public func requestWake() async {
        wakeIsPending = true
        // The switch is already waiting for the same helper and agrees the wake too.
        guard !isWaiting else { return }
        await requestHelper(for: .wake)
    }

    /// Wake at turned off: nothing is left to wait for.
    public func cancelWake() {
        wakeIsPending = false
        if goal == .wake {
            cancel()
        }
    }

    /// The action button of the current prompt.
    public func performPromptAction() async {
        switch prompt?.action {
        case .approve:
            await approve()
        case .tryAgain:
            await requestHelper(for: goal)
        case nil:
            break
        }
    }

    private func approve() async {
        guard !isWorking else { return }
        let current = attempt
        isWorking = true
        let result = await helper.approve()
        isWorking = false
        guard current == attempt else { return }
        switch result {
        case .approved:
            await requestHelper(for: goal)
        case .cancelled:
            // The prompt stays, so the user can approve later.
            break
        case .failed(let message):
            stopWaiting(with: .failed(message))
        }
    }

    private func requestHelper(for goal: Goal) async {
        guard !isWorking else { return }
        cancel()
        self.goal = goal
        let current = attempt
        isWaiting = goal != .wake
        isWorking = true
        defer { isWorking = false }

        await helper.refresh()
        guard current == attempt else { return }
        if helper.state != .ready {
            // The tool is copied from the app and the agent names it, so the app has to stay put.
            guard helper.isInApplications else {
                stopWaiting(with: .moveToApplications)
                return
            }
        }
        switch helper.state {
        case .notInstalled, .outdated, .error:
            await helper.install()
            guard current == attempt else { return }
        case .ready, .notApproved, .toolOutdated:
            // Approval waits for the user to press the prompt's button.
            break
        }

        switch helper.state {
        case .ready:
            await start()
        case .notApproved:
            prompt = .approval
        case .toolOutdated:
            prompt = .toolUpdate
        case .notInstalled:
            stopWaiting(with: .failed(String(localized: "The helper could not be installed.")))
        case .outdated:
            stopWaiting(with: .failed(String(localized: "The helper could not be updated.")))
        case .error(let message):
            stopWaiting(with: .failed(message))
        }
    }

    private func start() async {
        prompt = nil
        isWaiting = false
        if case .mode(let mode) = goal {
            try? await selectMode(mode)
        }
        if wakeIsPending {
            wakeIsPending = false
            await syncWake()
        }
    }

    private func stopWaiting(with prompt: HelperPrompt) {
        self.prompt = prompt
        isWaiting = false
    }

    private func cancel() {
        attempt += 1
        prompt = nil
        isWaiting = false
    }
}
