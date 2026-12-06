import Combine
import Foundation
import LidAwakeShared

/// Something Dead Awake tells the user. It names the work by agent and project folder and never
/// carries an agent's prompt, question or output.
public enum AlertEvent: Equatable {
    case agentWaiting(name: String, folder: String?)
    /// No session works any more; the Mac sleeps in `minutes` unless new work starts.
    case workDone(minutes: Int)
    /// A protection, the timer cap or an error ended the hold.
    case protectionStopped(title: String, body: String)
    case agentFinished(name: String, folder: String?)
    /// A command started with `dead-awake run --notify` exited.
    case runFinished(name: String, exitCode: Int32)

    public var message: AlertMessage {
        switch self {
        case let .agentWaiting(name, folder):
            let subject = Self.subject(name: name, folder: folder)
            return AlertMessage(
                headline: String(localized: "\(subject) is waiting for you"),
                offersChoices: true,
                isUrgent: true
            )
        case .workDone(let minutes):
            return AlertMessage(
                headline: String(localized: "All work is done"),
                detail: String(localized: "The Mac sleeps in \(minutes) min."),
                offersChoices: true
            )
        case let .protectionStopped(title, body):
            return AlertMessage(headline: title, detail: body, isUrgent: true)
        case let .agentFinished(name, folder):
            let subject = Self.subject(name: name, folder: folder)
            return AlertMessage(headline: String(localized: "\(subject) finished"))
        case let .runFinished(name, exitCode):
            if exitCode == 0 {
                return AlertMessage(headline: String(localized: "\(name) finished"))
            }
            return AlertMessage(headline: String(localized: "\(name) failed with exit code \(Int(exitCode))"))
        }
    }

    /// "Claude Code · dead-awake": the name, then the last part of the folder when it is known.
    static func subject(name: String, folder: String?) -> String {
        guard let folder, case let last = URL(fileURLWithPath: folder).lastPathComponent, !last.isEmpty, last != "/" else {
            return name
        }
        return "\(name) · \(last)"
    }
}

/// The words of an alert, shown the same way as a macOS notification and as a push.
public struct AlertMessage: Equatable {
    public let headline: String
    public let detail: String?
    /// The alert carries Keep awake 30 min and Sleep now.
    public let offersChoices: Bool
    /// Pushed with high priority, so the phone shows it even in a focus mode that lets those through.
    public let isUrgent: Bool

    public init(headline: String, detail: String? = nil, offersChoices: Bool = false, isUrgent: Bool = false) {
        self.headline = headline
        self.detail = detail
        self.offersChoices = offersChoices
        self.isUrgent = isUrgent
    }
}

/// What the buttons of an alert, or the same words sent to the command topic, ask for.
public enum AlertCommand: String, CaseIterable {
    case keepAwake = "keep awake"
    case sleepNow = "sleep now"

    public static let keepAwakeMinutes = 30

    /// The command in `text`, in any case and with spaces around it; nil for anything else.
    public init?(text: String) {
        self.init(rawValue: text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    public var label: String {
        switch self {
        case .keepAwake: return String(localized: "Keep awake 30 min")
        case .sleepNow: return String(localized: "Sleep now")
        }
    }
}

/// Where an alert goes.
public enum AlertRoute: Equatable {
    case notification
    case push

    /// With the lid closed the user only sees the phone. A closed Mac with an external display is in
    /// use, as in macOS's clamshell mode, so it gets a notification like an open one.
    public static func decide(lidClosed: Bool, externalDisplay: Bool, pushesReady: Bool) -> AlertRoute {
        lidClosed && !externalDisplay && pushesReady ? .push : .notification
    }
}

/// macOS notifications, with Keep awake 30 min and Sleep now as buttons when an alert offers them.
@MainActor
public protocol LocalNotifying: AnyObject {
    func requestAuthorization()
    func post(title: String, body: String, offersChoices: Bool)
    /// Called when the user clicks a button of a notification.
    var onCommand: ((AlertCommand) -> Void)? { get set }
}

/// Decides which alerts go out and sends each as a macOS notification or an ntfy push. It watches
/// the sessions for agents that wait or finish, takes the mode controller's stops and the end of
/// the work, and carries out the buttons' commands.
@MainActor
public final class AlertCenter: StopNotifying {
    /// A session that goes back and forth between working and waiting is announced once in this
    /// time, and so is the end of the work.
    public static let waitingRepeatSeconds: TimeInterval = 300
    /// The controller reacts to a session change within a moment, so a waiting alert this recent
    /// came from the change that ended the work.
    static let sameChangeSeconds: TimeInterval = 10
    /// The title of each push. A macOS notification shows the app's name on its own.
    public static let pushTitle = "Dead Awake"

    public let preferences: AlertPreferences
    private let local: LocalNotifying
    private let publisher: NtfyPublishing
    private let listener: NtfyCommandListening
    private let tokens: TokenStoring
    private let lid: LidStateReading
    private let externalDisplays: ExternalDisplayReading
    private let now: () -> Date
    private weak var controller: ModeController?
    private var states: [String: WorkSession.State] = [:]
    private var lastWaitingAlert: [String: Date] = [:]
    private var lastWorkDoneAlert: Date?
    /// When a waiting alert last went out. The end of the work that the same change starts is not
    /// announced again.
    private var lastWaitingSent: Date?
    private var subscriptions: Set<AnyCancellable> = []
    private var listening: ListenerConfiguration?
    /// The push being sent, so tests can wait for it.
    private(set) var delivery: Task<Void, Never>?

    private struct ListenerConfiguration: Equatable {
        let server: URL
        let topic: String
        let token: String?
    }

    public init(
        preferences: AlertPreferences,
        local: LocalNotifying,
        publisher: NtfyPublishing = URLSessionNtfyClient(),
        listener: NtfyCommandListening? = nil,
        tokens: TokenStoring? = nil,
        lid: LidStateReading = IOKitLidState(),
        externalDisplays: ExternalDisplayReading = CGExternalDisplays(),
        now: @escaping () -> Date = Date.init
    ) {
        self.preferences = preferences
        self.local = local
        self.publisher = publisher
        self.listener = listener ?? URLSessionNtfyListener()
        self.tokens = tokens ?? KeychainTokenStore()
        self.lid = lid
        self.externalDisplays = externalDisplays
        self.now = now
        local.onCommand = { [weak self] command in
            Task { @MainActor in await self?.perform(command) }
        }
        // objectWillChange fires before the change; the listener follows once it is made.
        preferences.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateListener() }
        }.store(in: &subscriptions)
    }

    /// Starts watching the controller's sessions and listening for commands.
    public func attach(_ controller: ModeController) {
        self.controller = controller
        states = Self.states(controller.registry.sessions)
        controller.registry.$sessions.dropFirst().sink { [weak self] sessions in
            MainActor.assumeIsolated { self?.sessionsChanged(sessions) }
        }.store(in: &subscriptions)
        updateListener()
    }

    public func stop() {
        listener.stop()
        listening = nil
    }

    // MARK: - Token

    /// The access token for a self-hosted server, read from the Keychain.
    public var token: String? {
        tokens.read()
    }

    /// Stores the token, or removes it when `token` is empty, and listens again with it.
    public func setToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        tokens.write(trimmed.isEmpty ? nil : trimmed)
        updateListener()
    }

    // MARK: - Sending

    /// Sends `event` if the user wants it, and says whether it went out. Alerts about the work are
    /// left out while the switch is Off.
    @discardableResult
    public func send(_ event: AlertEvent) -> Bool {
        guard preferences.allows(event) else { return false }
        switch event {
        case .agentWaiting, .agentFinished, .workDone:
            guard let controller, controller.mode != .off else { return false }
        case .protectionStopped, .runFinished:
            break
        }
        deliver(event.message)
        return true
    }

    /// The command line tool's `run` ended; it is announced when the run asked for it.
    public func runFinished(_ run: CommandLineService.FinishedRun) {
        guard run.notify else { return }
        send(.runFinished(name: run.name, exitCode: run.exitCode))
    }

    public func perform(_ command: AlertCommand) async {
        guard let controller else { return }
        switch command {
        case .keepAwake:
            await controller.keepAwake(minutes: AlertCommand.keepAwakeMinutes)
        case .sleepNow:
            await controller.sleepNow()
        }
    }

    private func deliver(_ message: AlertMessage) {
        let target = preferences.pushTarget
        let route = AlertRoute.decide(
            lidClosed: lid.isClosed(),
            externalDisplay: externalDisplays.isConnected(),
            pushesReady: target != nil
        )
        guard route == .push, let target else {
            postLocally(message)
            return
        }
        let token = tokens.read()
        let push = NtfyPush(message, title: Self.pushTitle, target: target, token: token)
        let publisher = self.publisher
        delivery = Task { [weak self] in
            do {
                try await publisher.publish(push, to: target.server, token: token)
            } catch {
                // Seen once the lid opens, so the alert is not lost.
                NSLog("Dead Awake: the push did not go out: %@", String(describing: error))
                self?.postLocally(message)
            }
        }
    }

    private func postLocally(_ message: AlertMessage) {
        local.post(title: message.headline, body: message.detail ?? "", offersChoices: message.offersChoices)
    }

    // MARK: - Sessions

    private static func states(_ sessions: [WorkSession]) -> [String: WorkSession.State] {
        Dictionary(sessions.map { ($0.id, $0.state) }, uniquingKeysWith: { $1 })
    }

    /// An agent or a named run that stops working to wait, and an agent that finishes, are announced.
    /// A session first seen waiting is not, so a scan at launch announces nothing.
    private func sessionsChanged(_ sessions: [WorkSession]) {
        let before = states
        states = Self.states(sessions)
        lastWaitingAlert = lastWaitingAlert.filter { states[$0.key] != nil }
        for session in sessions {
            guard let previous = before[session.id], previous != session.state else { continue }
            switch session.state {
            case .waiting:
                guard previous == .working, session.kind == .agent || session.kind == .namedRun else { continue }
                if let last = lastWaitingAlert[session.id], now().timeIntervalSince(last) < Self.waitingRepeatSeconds {
                    continue
                }
                lastWaitingAlert[session.id] = now()
                if send(.agentWaiting(name: session.name, folder: session.projectFolder)) {
                    lastWaitingSent = now()
                }
            case .finished:
                guard session.kind == .agent else { continue }
                send(.agentFinished(name: session.name, folder: session.projectFolder))
            case .working:
                break
            }
        }
    }

    // MARK: - Commands

    /// Listens on the command topic while pushes are on, and again whenever the server, the topic or
    /// the token changes.
    func updateListener() {
        guard controller != nil, let target = preferences.pushTarget else {
            stop()
            return
        }
        let configuration = ListenerConfiguration(server: target.server, topic: target.commandTopic, token: tokens.read())
        guard configuration != listening else { return }
        listening = configuration
        listener.start(server: configuration.server, topic: configuration.topic, token: configuration.token) { [weak self] command in
            Task { @MainActor in await self?.perform(command) }
        }
    }

    // MARK: - StopNotifying

    public func requestAuthorization() {
        local.requestAuthorization()
    }

    /// Notices such as the pause on battery stay on the Mac.
    public func post(title: String, body: String) {
        local.post(title: title, body: body, offersChoices: false)
    }

    public func postStop(title: String, body: String) {
        send(.protectionStopped(title: title, body: body))
    }

    /// Left out when a waiting alert with the same buttons went out for the change that ended the
    /// work, and announced at most once in `waitingRepeatSeconds`.
    public func workEnded(sleepsIn seconds: TimeInterval) {
        if let sent = lastWaitingSent, now().timeIntervalSince(sent) < Self.sameChangeSeconds { return }
        if let last = lastWorkDoneAlert, now().timeIntervalSince(last) < Self.waitingRepeatSeconds { return }
        if send(.workDone(minutes: max(1, Int((seconds / 60).rounded(.up))))) {
            lastWorkDoneAlert = now()
        }
    }
}
