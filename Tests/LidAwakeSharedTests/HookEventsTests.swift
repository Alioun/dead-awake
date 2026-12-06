import LidAwakeShared
import XCTest

final class HookEventsTests: XCTestCase {
    func testClaudeCodeEvents() {
        let state = { (event: String, tool: String?, notification: String?) in
            HookEvents.state(agent: .claudeCode, event: event, toolName: tool, notificationType: notification)
        }
        XCTAssertEqual(state("UserPromptSubmit", nil, nil), .working)
        XCTAssertEqual(state("PreToolUse", "Bash", nil), .working)
        XCTAssertEqual(state("PreToolUse", "AskUserQuestion", nil), .waiting)
        XCTAssertEqual(state("PostToolUse", "AskUserQuestion", nil), .working)
        XCTAssertEqual(state("PermissionRequest", "Bash", nil), .waiting)
        XCTAssertEqual(state("Notification", nil, "permission_prompt"), .waiting)
        XCTAssertEqual(state("Notification", nil, "elicitation_dialog"), .waiting)
        XCTAssertEqual(state("Notification", nil, "idle_prompt"), .done, "Esc skips Stop, so an idle prompt ends the turn")
        XCTAssertNil(state("Notification", nil, "auth_success"))
        XCTAssertNil(state("Notification", nil, nil))
        XCTAssertEqual(state("Stop", nil, nil), .done)
        XCTAssertEqual(state("StopFailure", nil, nil), .done)
        XCTAssertEqual(state("SessionEnd", nil, nil), .done)
        XCTAssertNil(state("SubagentStop", nil, nil), "a subagent carries the main session's id")
        XCTAssertNil(state("SessionStart", nil, nil))
    }

    func testCodexEvents() {
        let state = { (event: String) in HookEvents.state(agent: .codex, event: event) }
        XCTAssertEqual(state("UserPromptSubmit"), .working)
        XCTAssertEqual(state("PreToolUse"), .working)
        XCTAssertEqual(state("PostToolUse"), .working)
        XCTAssertEqual(state("PermissionRequest"), .waiting)
        XCTAssertEqual(state("Stop"), .done)
        XCTAssertEqual(state("Interrupt"), .done)
        XCTAssertEqual(state("SessionEnd"), .done)
        XCTAssertNil(state("StopFailure"))
        XCTAssertNil(state("SubagentStop"))
    }

    func testClaudeCodeListensForTheIdlePrompt() {
        let notification = HookEvents.events(for: .claudeCode).first { $0.name == "Notification" }
        XCTAssertEqual(notification?.matcher?.split(separator: "|").sorted(), ["elicitation_dialog", "idle_prompt", "permission_prompt"])
    }

    func testAgentProcessesByNameOrClaudeCodesInstalledVersion() {
        let process = { (name: String, path: String?) in ProcessTime(pid: 1, startTime: 1, name: name, cpuTime: 0, path: path) }
        XCTAssertTrue(HookAgent.claudeCode.runs(process("claude", nil)))
        // The native installer runs a file named after the version, behind the ~/.local/bin/claude link.
        XCTAssertTrue(HookAgent.claudeCode.runs(process("2.1.337", "/Users/me/.local/share/claude/versions/2.1.337")))
        XCTAssertTrue(HookAgent.claudeCode.runs(process("", "/opt/homebrew/Caskroom/claude-code/2.1.337/claude")))
        XCTAssertFalse(HookAgent.claudeCode.runs(process("2.1.337", "/Users/me/.local/share/other/2.1.337")))
        XCTAssertFalse(HookAgent.claudeCode.runs(process("codex", nil)))
        XCTAssertTrue(HookAgent.codex.runs(process("codex", "/opt/homebrew/bin/codex")))
        XCTAssertFalse(HookAgent.codex.runs(process("2.1.337", "/Users/me/.local/share/claude/versions/2.1.337")))
    }

    func testEveryEventWrittenReportsAState() {
        for agent in HookAgent.allCases {
            for event in HookEvents.events(for: agent) {
                let notification = event.matcher?.split(separator: "|").first.map(String.init)
                XCTAssertNotNil(
                    HookEvents.state(agent: agent, event: event.name, notificationType: notification),
                    "\(agent) \(event.name)"
                )
            }
        }
        XCTAssertTrue(HookEvents.events(for: .codex).filter { ["Interrupt", "SessionEnd"].contains($0.name) }.allSatisfy { $0.timeout <= 3 })
    }
}
