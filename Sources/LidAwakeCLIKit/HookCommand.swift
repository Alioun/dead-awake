import Darwin
import Foundation
import LidAwakeShared

/// `dead-awake hook claude-code|codex`: an agent's hook runs it with the event as JSON on stdin.
/// It passes on the event's state, the session id, the folder and the agent's process, and nothing
/// else of the event, so the prompt, the question and the output never reach Dead Awake.
public enum HookCommand {
    /// Seconds the hook waits for the app, well inside the agents' hook timeouts.
    static let appTimeout = 2
    /// Parent processes searched for the agent; a hook runs a few shells below it at most.
    static let ancestorLimit = 32
    /// Longer session ids are cut, so a broken hook cannot flood the app.
    static let maximumSessionLength = 200

    /// The fields read from the event. Every other field is skipped while decoding.
    struct Input: Decodable {
        let hookEventName: String
        let sessionId: String?
        let cwd: String?
        let toolName: String?
        let notificationType: String?

        enum CodingKeys: String, CodingKey {
            case hookEventName = "hook_event_name"
            case sessionId = "session_id"
            case cwd
            case toolName = "tool_name"
            case notificationType = "notification_type"
        }
    }

    /// Runs the hook. It prints nothing and exits 0 whatever happens, so it never blocks or slows
    /// the agent, and it does not start the app when the user has quit it.
    public static func run(_ agent: HookAgent, input: Data) -> Int32 {
        let process = agentProcess(agent, from: getppid(), read: SystemProcessTimes.reading(of:))
        guard let report = report(agent, input: input, process: process),
              let connection = AppConnection.open(launch: false) else { return 0 }
        defer { connection.close() }
        connection.setTimeout(appTimeout)
        if (try? connection.send(CommandLineRequest.hook(report))) != nil {
            _ = try? connection.receive(CommandLineReply.self)
        }
        return 0
    }

    /// What the event reports; nil when it reports nothing or cannot be read.
    static func report(_ agent: HookAgent, input: Data, process: ProcessTime?) -> HookReport? {
        guard let event = try? JSONDecoder().decode(Input.self, from: input),
              let session = event.sessionId?.trimmingCharacters(in: .whitespacesAndNewlines), !session.isEmpty,
              let state = HookEvents.state(
                agent: agent,
                event: event.hookEventName,
                toolName: event.toolName,
                notificationType: event.notificationType
              ) else { return nil }
        let folder = event.cwd.flatMap { $0.isEmpty ? nil : $0 }
        return HookReport(
            agent: agent,
            session: String(session.prefix(maximumSessionLength)),
            state: state,
            folder: folder,
            pid: process?.pid,
            startTime: process?.startTime
        )
    }

    /// The nearest process at or above `pid` that runs the agent.
    static func agentProcess(_ agent: HookAgent, from pid: Int32, read: (Int32) -> ProcessTime?) -> ProcessTime? {
        var current = pid
        var visited = Set<Int32>()
        for _ in 0..<ancestorLimit {
            guard current > 1, visited.insert(current).inserted, let process = read(current) else { return nil }
            if agent.runs(process) {
                return process
            }
            current = process.parentPID
        }
        return nil
    }
}
