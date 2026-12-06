@testable import LidAwakeCLIKit
import LidAwakeShared
import XCTest

final class HookCommandTests: XCTestCase {
    private let agent = ProcessTime(pid: 40, startTime: 7, name: "claude", cpuTime: 0, parentPID: 1)

    private func report(_ json: String, agent hookAgent: HookAgent = .claudeCode) -> HookReport? {
        HookCommand.report(hookAgent, input: Data(json.utf8), process: agent)
    }

    func testPassesOnTheSessionFolderStateAndProcessOnly() throws {
        let event = """
        {"session_id":"abc","transcript_path":"/Users/me/.claude/projects/x.jsonl","cwd":"/Users/me/app",
         "hook_event_name":"UserPromptSubmit","prompt":"deploy the secret thing","permission_mode":"default"}
        """
        let value = try XCTUnwrap(report(event))
        XCTAssertEqual(value, HookReport(agent: .claudeCode, session: "abc", state: .working, folder: "/Users/me/app", pid: 40, startTime: 7))
        let wire = String(decoding: try CommandLineJSON.encoder().encode(CommandLineRequest.hook(value)), as: UTF8.self)
        XCTAssertFalse(wire.contains("secret"), wire)
        XCTAssertFalse(wire.contains("transcript"), wire)
    }

    func testReadsTheToolAndNotificationType() {
        XCTAssertEqual(report(#"{"session_id":"a","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_input":{"q":"?"}}"#)?.state, .waiting)
        XCTAssertEqual(report(#"{"session_id":"a","hook_event_name":"Notification","notification_type":"permission_prompt","message":"x"}"#)?.state, .waiting)
        XCTAssertEqual(report(#"{"session_id":"a","hook_event_name":"Stop","last_assistant_message":"all done"}"#, agent: .codex)?.state, .done)
    }

    func testAnEventWithoutAStateOrSessionReportsNothing() {
        XCTAssertNil(report(#"{"session_id":"a","hook_event_name":"Notification","notification_type":"auth_success"}"#))
        XCTAssertNil(report(#"{"hook_event_name":"Stop"}"#))
        XCTAssertNil(report(#"{"session_id":"  ","hook_event_name":"Stop"}"#))
        XCTAssertNil(report("not json"))
        XCTAssertNil(report(""))
    }

    func testAnEmptyFolderIsNone() {
        XCTAssertNil(report(#"{"session_id":"a","cwd":"","hook_event_name":"Stop"}"#)?.folder)
    }

    func testFindsTheNearestAgentAboveTheHook() {
        let processes: [Int32: ProcessTime] = [
            300: ProcessTime(pid: 300, startTime: 3, name: "sh", cpuTime: 0, parentPID: 200),
            200: ProcessTime(pid: 200, startTime: 2, name: "claude", cpuTime: 0, parentPID: 100),
            100: ProcessTime(pid: 100, startTime: 1, name: "codex", cpuTime: 0, parentPID: 1),
        ]
        XCTAssertEqual(HookCommand.agentProcess(.claudeCode, from: 300, read: { processes[$0] })?.pid, 200)
        XCTAssertEqual(HookCommand.agentProcess(.codex, from: 300, read: { processes[$0] })?.pid, 100)
        XCTAssertNil(HookCommand.agentProcess(.claudeCode, from: 999, read: { processes[$0] }))
        let native: [Int32: ProcessTime] = [
            300: ProcessTime(pid: 300, startTime: 3, name: "sh", cpuTime: 0, parentPID: 200),
            200: ProcessTime(pid: 200, startTime: 2, name: "2.1.337", cpuTime: 0, parentPID: 1, path: "/Users/me/.local/share/claude/versions/2.1.337"),
        ]
        XCTAssertEqual(HookCommand.agentProcess(.claudeCode, from: 300, read: { native[$0] })?.pid, 200)
        let loop: [Int32: ProcessTime] = [5: ProcessTime(pid: 5, startTime: 1, name: "sh", cpuTime: 0, parentPID: 5)]
        XCTAssertNil(HookCommand.agentProcess(.claudeCode, from: 5, read: { loop[$0] }))
    }
}
