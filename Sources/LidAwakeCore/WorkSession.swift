import Combine
import Foundation

/// One unit of work on the Mac, such as an agent run or a build. Detection, the agents' hooks and
/// the command line tool add and update sessions through `SessionRegistry`.
public struct WorkSession: Identifiable, Equatable {
    public enum Kind: String, CaseIterable {
        /// A coding agent such as Claude Code, Codex or T3 Code.
        case agent
        /// A build or another job that keeps the processor busy.
        case build
        /// A program that asked macOS not to sleep.
        case sleepAssertion
        /// A command run through the command line tool under a name.
        case namedRun
    }

    public enum State: String, CaseIterable {
        case working
        /// An agent waits for the user; it counts as idle.
        case waiting
        case finished
    }

    /// The process a session runs in, so a session whose process exits can end.
    public struct Process: Equatable {
        public let pid: Int32
        /// When the process started, so a number reused by a new process is not taken for the old one;
        /// nil when only the number is known.
        public let startTime: UInt64?

        public init(pid: Int32, startTime: UInt64? = nil) {
            self.pid = pid
            self.startTime = startTime
        }
    }

    public let id: String
    public let kind: Kind
    public var name: String
    /// The folder the work runs in, when it is known.
    public var projectFolder: String?
    public var state: State
    public let startedAt: Date
    /// When the state last changed.
    public var changedAt: Date
    /// The process the work runs in, when it is known.
    public var process: Process?
    /// What a build runs, such as swift-frontend, when it is known. The run report names the
    /// build by it, since `name` describes it as running.
    public var subject: String?

    public init(
        id: String,
        kind: Kind,
        name: String,
        projectFolder: String? = nil,
        state: State = .working,
        startedAt: Date,
        changedAt: Date? = nil,
        process: Process? = nil,
        subject: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.projectFolder = projectFolder
        self.state = state
        self.startedAt = startedAt
        self.changedAt = changedAt ?? startedAt
        self.process = process
        self.subject = subject
    }

    /// Only a working session keeps a closed Mac awake in Automatic.
    public var isWorking: Bool { state == .working }
}

/// The sessions on this Mac, running and recently finished, in the order they started.
@MainActor
public final class SessionRegistry: ObservableObject {
    /// Finished sessions kept for the window and the run report; older ones make room for newer.
    public static let finishedCapacity = 50

    @Published public private(set) var sessions: [WorkSession] = []

    /// The sessions while `batch` runs; published once it ends.
    private var draft: [WorkSession]?

    private var list: [WorkSession] {
        get { draft ?? sessions }
        set {
            if draft != nil {
                draft = newValue
            } else {
                sessions = newValue
            }
        }
    }

    private let now: () -> Date

    public init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    public var isAnyWorking: Bool {
        list.contains { $0.isWorking }
    }

    /// The sessions that have not finished.
    public var running: [WorkSession] {
        list.filter { $0.state != .finished }
    }

    public func session(id: String) -> WorkSession? {
        list.first { $0.id == id }
    }

    /// Adds a session, or brings back one with the same id that had finished. A session that is
    /// still running keeps its start time and takes the new name, folder, state and process.
    @discardableResult
    public func begin(
        id: String = UUID().uuidString,
        kind: WorkSession.Kind,
        name: String,
        projectFolder: String? = nil,
        state: WorkSession.State = .working,
        process: WorkSession.Process? = nil,
        subject: String? = nil
    ) -> String {
        let time = now()
        if let index = list.firstIndex(where: { $0.id == id }) {
            var session = list[index]
            if session.state == .finished {
                list.remove(at: index)
            } else {
                let before = session
                session.name = name
                session.projectFolder = projectFolder ?? session.projectFolder
                session.process = process ?? session.process
                session.subject = subject ?? session.subject
                if session.state != state {
                    session.state = state
                    session.changedAt = time
                }
                // A scan repeats the same session every few seconds; only a change is published.
                if session != before {
                    list[index] = session
                }
                return id
            }
        }
        list.append(WorkSession(
            id: id,
            kind: kind,
            name: name,
            projectFolder: projectFolder,
            state: state,
            startedAt: time,
            process: process,
            subject: subject
        ))
        return id
    }

    /// Changes the state of a running session; false when no running session has this id.
    @discardableResult
    public func update(id: String, state: WorkSession.State) -> Bool {
        guard let index = list.firstIndex(where: { $0.id == id && $0.state != .finished }) else {
            return false
        }
        guard list[index].state != state else { return true }
        // One write, so observers never see the new state with the old time.
        var session = list[index]
        session.state = state
        session.changedAt = now()
        list[index] = session
        if state == .finished {
            dropOldFinished()
        }
        return true
    }

    /// Marks a running session finished; false when no running session has this id.
    @discardableResult
    public func finish(id: String) -> Bool {
        update(id: id, state: .finished)
    }

    /// Runs several changes and publishes them as one, so an observer never sees the moment between
    /// two of them, such as one agent that stopped working before another started.
    public func batch(_ changes: () -> Void) {
        guard draft == nil else {
            changes()
            return
        }
        draft = sessions
        changes()
        let result = draft ?? sessions
        draft = nil
        if result != sessions {
            sessions = result
        }
    }

    /// Removes the finished sessions, as when a new run begins.
    public func clearFinished() {
        list.removeAll { $0.state == .finished }
    }

    private func dropOldFinished() {
        let finished = list.filter { $0.state == .finished }
        guard finished.count > Self.finishedCapacity else { return }
        let oldest = finished.sorted { $0.changedAt < $1.changedAt }.prefix(finished.count - Self.finishedCapacity)
        let ids = Set(oldest.map(\.id))
        list.removeAll { ids.contains($0.id) }
    }
}
