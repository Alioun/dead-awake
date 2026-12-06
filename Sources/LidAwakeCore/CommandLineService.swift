import Foundation
import LidAwakeShared

/// Answers the command line tool: reads the status, moves the main switch and keeps the
/// sessions of `run` and `report` in the registry.
@MainActor
public final class CommandLineService {
    /// A command started with `dead-awake run` has exited.
    public struct FinishedRun: Equatable {
        public let name: String
        public let exitCode: Int32
        /// The run asked for an alert with `--notify`.
        public let notify: Bool
    }

    /// Names longer than this are cut, so a long command line does not flood the window.
    public static let maximumNameLength = 120

    private let registry: SessionRegistry
    private let snapshot: () -> StatusSnapshot
    private let selectMode: (MainSwitch) async -> String?
    private let runFinished: (FinishedRun) -> Void
    private let waitUntilReady: () async -> Void
    private let homeDirectory: String
    /// The session each connection's `run` holds.
    private var runs: [Int: String] = [:]

    /// `selectMode` moves the switch and returns why it did not move, nil when it did.
    /// `waitUntilReady` returns once the app has restored the switch at launch. Every request waits
    /// for it, so a `mode` sent meanwhile is not undone by the restore.
    public init(
        registry: SessionRegistry,
        snapshot: @escaping () -> StatusSnapshot,
        selectMode: @escaping (MainSwitch) async -> String?,
        runFinished: @escaping (FinishedRun) -> Void = { _ in },
        waitUntilReady: @escaping () async -> Void = {},
        homeDirectory: String = NSHomeDirectory()
    ) {
        self.registry = registry
        self.snapshot = snapshot
        self.selectMode = selectMode
        self.runFinished = runFinished
        self.waitUntilReady = waitUntilReady
        self.homeDirectory = homeDirectory
    }

    public func handle(_ request: CommandLineRequest, connection: Int) async -> CommandLineReply {
        await waitUntilReady()
        switch request {
        case .status:
            return .status(snapshot())
        case .setMode(let position):
            if let refusal = await selectMode(MainSwitch(position)) {
                return .refused(refusal)
            }
            return .status(snapshot())
        case let .beginRun(name, folder):
            guard let name = Self.trimmed(name).map(Self.shortened) else { return .refused(String(localized: "The run needs a name.")) }
            if let previous = runs[connection] {
                registry.finish(id: previous)
            }
            runs[connection] = registry.begin(kind: .namedRun, name: name, projectFolder: folder)
            return .done
        case let .finishRun(exitCode, notify):
            guard let id = runs.removeValue(forKey: connection) else {
                return .refused(String(localized: "No run is open on this connection."))
            }
            let name = registry.session(id: id)?.name ?? ""
            registry.finish(id: id)
            runFinished(FinishedRun(name: name, exitCode: exitCode, notify: notify))
            return .done
        case let .report(name, state, folder):
            guard let fullName = Self.trimmed(name) else { return .refused(String(localized: "The report needs a name.")) }
            // The whole name tells reports apart; only the name shown is cut.
            let id = Self.reportID(fullName)
            let name = Self.shortened(fullName)
            switch state {
            case .working, .waiting:
                registry.begin(
                    id: id,
                    kind: .namedRun,
                    name: name,
                    projectFolder: folder,
                    state: state == .working ? .working : .waiting
                )
            case .done:
                // Done for a run that is not running changes nothing, so a repeated report is harmless.
                registry.finish(id: id)
            }
            return .done
        case .hook(let report):
            guard let session = Self.trimmed(report.session) else { return .refused(String(localized: "The hook named no session.")) }
            let id = Self.hookID(agent: report.agent, session: session)
            switch report.state {
            case .working, .waiting:
                registry.begin(
                    id: id,
                    kind: .agent,
                    name: report.agent.displayName,
                    projectFolder: DetectionRules.projectFolder(report.folder, home: homeDirectory),
                    state: report.state == .working ? .working : .waiting,
                    process: report.pid.map { WorkSession.Process(pid: $0, startTime: report.startTime) }
                )
            case .done:
                // A session the hooks never started stays unknown: detection shows its process.
                registry.finish(id: id)
            }
            return .done
        }
    }

    /// A `run` whose tool went away without finishing, as when it was killed, ends here.
    public func connectionClosed(_ connection: Int) {
        guard let id = runs.removeValue(forKey: connection) else { return }
        registry.finish(id: id)
    }

    public static func reportID(_ name: String) -> String {
        "report:" + name
    }

    /// Every id a hook gives starts with this.
    nonisolated public static let hookIDPrefix = "hook:"

    /// The session id keeps sessions apart, also two sessions of one agent in one folder.
    nonisolated public static func hookID(agent: HookAgent, session: String) -> String {
        "\(hookIDPrefix)\(agent.rawValue):\(session)"
    }

    static func trimmed(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func shortened(_ name: String) -> String {
        String(name.prefix(maximumNameLength))
    }
}

extension MainSwitch {
    public init(_ position: SwitchPosition) {
        switch position {
        case .off: self = .off
        case .automatic: self = .automatic
        case .on: self = .on
        }
    }

    public var position: SwitchPosition {
        switch self {
        case .off: return .off
        case .automatic: return .automatic
        case .on: return .on
        }
    }
}

extension StatusSnapshot {
    public init(sessions: [WorkSession], mode: MainSwitch, keepingAwake: Bool, paused: Bool, sleepsAt: Date?) {
        self.init(
            mode: mode.position,
            keepingAwake: keepingAwake,
            paused: paused,
            sleepsAt: sleepsAt,
            sessions: sessions.map(Session.init)
        )
    }
}

extension StatusSnapshot.Session {
    public init(_ session: WorkSession) {
        self.init(
            id: session.id,
            kind: StatusSnapshot.Kind(session.kind),
            name: session.name,
            folder: session.projectFolder,
            state: StatusSnapshot.State(session.state),
            startedAt: session.startedAt,
            changedAt: session.changedAt
        )
    }
}

// Spelled out, so a renamed case in the app cannot change the documented JSON by accident.
extension StatusSnapshot.Kind {
    init(_ kind: WorkSession.Kind) {
        switch kind {
        case .agent: self = .agent
        case .build: self = .build
        case .sleepAssertion: self = .sleepAssertion
        case .namedRun: self = .namedRun
        }
    }
}

extension StatusSnapshot.State {
    init(_ state: WorkSession.State) {
        switch state {
        case .working: self = .working
        case .waiting: self = .waiting
        case .finished: self = .finished
        }
    }
}

extension ModeController {
    /// What `dead-awake status` reports at `date`.
    public func statusSnapshot(at date: Date = Date()) -> StatusSnapshot {
        StatusSnapshot(
            sessions: registry.sessions,
            mode: mode,
            keepingAwake: isHolding,
            paused: isPaused,
            sleepsAt: sleepsIn().map { date.addingTimeInterval($0) }
        )
    }
}
