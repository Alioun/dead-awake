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

    public let id: String
    public let kind: Kind
    public var name: String
    /// The folder the work runs in, when it is known.
    public var projectFolder: String?
    public var state: State
    public let startedAt: Date
    /// When the state last changed.
    public var changedAt: Date

    public init(
        id: String,
        kind: Kind,
        name: String,
        projectFolder: String? = nil,
        state: State = .working,
        startedAt: Date,
        changedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.projectFolder = projectFolder
        self.state = state
        self.startedAt = startedAt
        self.changedAt = changedAt ?? startedAt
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

    private let now: () -> Date

    public init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    public var isAnyWorking: Bool {
        sessions.contains { $0.isWorking }
    }

    /// The sessions that have not finished.
    public var running: [WorkSession] {
        sessions.filter { $0.state != .finished }
    }

    public func session(id: String) -> WorkSession? {
        sessions.first { $0.id == id }
    }

    /// Adds a session, or brings back one with the same id that had finished. A session that is
    /// still running keeps its start time and takes the new name, folder and state.
    @discardableResult
    public func begin(
        id: String = UUID().uuidString,
        kind: WorkSession.Kind,
        name: String,
        projectFolder: String? = nil,
        state: WorkSession.State = .working
    ) -> String {
        let time = now()
        if let index = sessions.firstIndex(where: { $0.id == id }) {
            var session = sessions[index]
            if session.state == .finished {
                sessions.remove(at: index)
            } else {
                session.name = name
                session.projectFolder = projectFolder ?? session.projectFolder
                if session.state != state {
                    session.state = state
                    session.changedAt = time
                }
                sessions[index] = session
                return id
            }
        }
        sessions.append(WorkSession(
            id: id,
            kind: kind,
            name: name,
            projectFolder: projectFolder,
            state: state,
            startedAt: time
        ))
        return id
    }

    /// Changes the state of a running session; false when no running session has this id.
    @discardableResult
    public func update(id: String, state: WorkSession.State) -> Bool {
        guard let index = sessions.firstIndex(where: { $0.id == id && $0.state != .finished }) else {
            return false
        }
        guard sessions[index].state != state else { return true }
        sessions[index].state = state
        sessions[index].changedAt = now()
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

    /// Removes the finished sessions, as when a new run begins.
    public func clearFinished() {
        sessions.removeAll { $0.state == .finished }
    }

    private func dropOldFinished() {
        let finished = sessions.filter { $0.state == .finished }
        guard finished.count > Self.finishedCapacity else { return }
        let oldest = finished.sorted { $0.changedAt < $1.changedAt }.prefix(finished.count - Self.finishedCapacity)
        let ids = Set(oldest.map(\.id))
        sessions.removeAll { ids.contains($0.id) }
    }
}
