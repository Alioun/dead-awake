import Foundation

/// A coding agent whose hooks call `dead-awake hook`.
public enum HookAgent: String, Codable, CaseIterable {
    case claudeCode = "claude-code"
    case codex

    /// The product name, the same in every language.
    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        }
    }

    /// The name of the agent's process, the one its hooks run under.
    public var processName: String {
        switch self {
        case .claudeCode: return "claude"
        case .codex: return "codex"
        }
    }

    /// Whether the process runs the agent. Claude Code's native installer runs a file named after
    /// its version, such as `~/.local/share/claude/versions/2.1.337`, so the process name is the
    /// version number and only the path tells.
    public func runs(_ process: ProcessTime) -> Bool {
        if process.name == processName { return true }
        guard self == .claudeCode, let path = process.path else { return false }
        return path.contains("/claude/versions/") || (path as NSString).lastPathComponent == processName
    }
}

/// One hook event Dead Awake listens to, as the agent's settings name it.
public struct HookEvent: Equatable {
    public let name: String
    /// Limits the event to some tools or notification types; nil matches all of them.
    public let matcher: String?
    /// Seconds the agent waits for the hook.
    public let timeout: Int

    public init(name: String, matcher: String? = nil, timeout: Int = 5) {
        self.name = name
        self.matcher = matcher
        self.timeout = timeout
    }
}

/// Which events each agent's hooks report, and what each one means. Events of subagents stay out,
/// since they carry the session id of the main agent.
public enum HookEvents {
    /// Claude Code's notification types that mean the agent waits for the user.
    static let claudeCodeWaitingNotifications: Set<String> = ["permission_prompt", "elicitation_dialog"]
    /// Claude Code sends this once its prompt has sat idle for a minute. Esc during a turn skips
    /// `Stop`, so this is what ends a turn the user broke off.
    static let claudeCodeIdleNotification = "idle_prompt"
    /// Claude Code's tool that asks the user a question and waits for the answer.
    static let claudeCodeQuestionTool = "AskUserQuestion"

    public static func events(for agent: HookAgent) -> [HookEvent] {
        switch agent {
        case .claudeCode:
            return [
                HookEvent(name: "UserPromptSubmit"),
                HookEvent(name: "PreToolUse"),
                HookEvent(name: "PostToolUse"),
                HookEvent(name: "PermissionRequest"),
                HookEvent(
                    name: "Notification",
                    matcher: (claudeCodeWaitingNotifications.sorted() + [claudeCodeIdleNotification]).joined(separator: "|")
                ),
                HookEvent(name: "Stop"),
                HookEvent(name: "StopFailure"),
                HookEvent(name: "SessionEnd"),
            ]
        case .codex:
            return [
                HookEvent(name: "UserPromptSubmit"),
                HookEvent(name: "PreToolUse"),
                HookEvent(name: "PostToolUse"),
                HookEvent(name: "PermissionRequest"),
                HookEvent(name: "Stop"),
                // Codex lets these two run for 3 seconds at most.
                HookEvent(name: "Interrupt", timeout: 3),
                HookEvent(name: "SessionEnd", timeout: 3),
            ]
        }
    }

    /// The state an event reports; nil for an event that reports nothing.
    public static func state(
        agent: HookAgent,
        event: String,
        toolName: String? = nil,
        notificationType: String? = nil
    ) -> ReportState? {
        switch (agent, event) {
        case (_, "UserPromptSubmit"), (_, "PostToolUse"):
            return .working
        case (.claudeCode, "PreToolUse"):
            return toolName == claudeCodeQuestionTool ? .waiting : .working
        case (.codex, "PreToolUse"):
            return .working
        case (_, "PermissionRequest"):
            return .waiting
        case (.claudeCode, "Notification"):
            if notificationType == claudeCodeIdleNotification { return .done }
            return notificationType.map(claudeCodeWaitingNotifications.contains) == true ? .waiting : nil
        case (_, "Stop"), (_, "SessionEnd"), (.claudeCode, "StopFailure"), (.codex, "Interrupt"):
            return .done
        default:
            return nil
        }
    }
}

/// What `dead-awake hook` tells the app about one hook event. It names the session, its folder and
/// the agent's process, and never the prompt, the question or the output.
public struct HookReport: Codable, Equatable {
    public var agent: HookAgent
    public var session: String
    public var state: ReportState
    public var folder: String?
    /// The agent's process, so the session ends when the agent exits without a hook.
    public var pid: Int32?
    public var startTime: UInt64?

    public init(agent: HookAgent, session: String, state: ReportState, folder: String?, pid: Int32? = nil, startTime: UInt64? = nil) {
        self.agent = agent
        self.session = session
        self.state = state
        self.folder = folder
        self.pid = pid
        self.startTime = startTime
    }
}
