import LidAwakeShared
import XCTest
@testable import LidAwakeCore

final class OrderedJSONTests: XCTestCase {
    func testKeepsKeyOrderNumbersAndEscapes() throws {
        let text = """
        {
          "zeta": 1.50,
          "alpha": [true, false, null, -2e3],
          "text": "quote \\" slash \\\\ tab \\t é \\ud83d\\ude00 \\u0001",
          "empty": {},
          "none": []
        }
        """
        let value = try OrderedJSON.parse(text)
        XCTAssertEqual(value.text(), """
        {
          "zeta": 1.50,
          "alpha": [
            true,
            false,
            null,
            -2e3
          ],
          "text": "quote \\" slash \\\\ tab \\t é 😀 \\u0001",
          "empty": {},
          "none": []
        }
        """)
        XCTAssertEqual(try OrderedJSON.parse(value.text()), value)
    }

    func testRejectsBrokenText() {
        for text in ["{", "{\"a\" 1}", "[1,]", "01x", "\"open", "{} {}", "nul"] {
            XCTAssertThrowsError(try OrderedJSON.parse(text), text)
        }
    }
}

final class AgentHookSettingsTests: XCTestCase {
    private let tool = "/Applications/Dead Awake.app/Contents/MacOS/dead-awake"
    private var claudeCommand: String { AgentHookCommand.command(tool: tool, agent: .claudeCode) }

    /// A Claude Code settings file with the user's own settings and hooks.
    private let claudeSample = """
    {
      "model": "opus",
      "permissions": {
        "allow": [
          "Bash(git status)"
        ]
      },
      "hooks": {
        "Stop": [
          {
            "hooks": [
              {
                "type": "command",
                "command": "/Users/me/.claude/hooks/stop.py",
                "timeout": 5
              }
            ]
          }
        ]
      },
      "statusLine": {
        "type": "command",
        "command": "~/bin/status"
      }
    }
    """

    func testTheCommandRunsTheBundledToolOnlyWhileItIsThere() {
        XCTAssertEqual(
            claudeCommand,
            "[ ! -x '/Applications/Dead Awake.app/Contents/MacOS/dead-awake' ] || '/Applications/Dead Awake.app/Contents/MacOS/dead-awake' hook claude-code"
        )
        XCTAssertTrue(AgentHookCommand.isOurs(claudeCommand, agent: .claudeCode))
        XCTAssertFalse(AgentHookCommand.isOurs(claudeCommand, agent: .codex))
        XCTAssertFalse(AgentHookCommand.isOurs("/Users/me/.claude/hooks/stop.py", agent: .claudeCode))
    }

    func testConnectAddsEveryEventAfterTheUsersHooksAndKeepsTheRest() throws {
        let before = try OrderedJSON.parse(claudeSample)
        let after = try JSONHookSettings.connect(before, agent: .claudeCode, command: claudeCommand)
        guard case .object(let members) = after else { return XCTFail() }
        XCTAssertEqual(members.map(\.key), ["model", "permissions", "hooks", "statusLine"])
        XCTAssertEqual(after["permissions"], before["permissions"])
        XCTAssertEqual(after["statusLine"], before["statusLine"])
        guard case .object(let events)? = after["hooks"] else { return XCTFail() }
        XCTAssertEqual(events.map(\.key), [
            "Stop", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Notification", "StopFailure", "SessionEnd",
        ])
        let stop = after["hooks"]?["Stop"]?.arrayValue ?? []
        XCTAssertEqual(stop.count, 2)
        XCTAssertEqual(stop.first?["hooks"]?.arrayValue?.first?["command"]?.stringValue, "/Users/me/.claude/hooks/stop.py")
        XCTAssertEqual(stop.last?["hooks"]?.arrayValue?.first?["command"]?.stringValue, claudeCommand)
        let notification = after["hooks"]?["Notification"]?.arrayValue?.first
        XCTAssertEqual(notification?["matcher"]?.stringValue, "elicitation_dialog|permission_prompt|idle_prompt")
        XCTAssertNil(after["hooks"]?["PreToolUse"]?.arrayValue?.first?["matcher"], "no matcher means every tool")
        XCTAssertEqual(JSONHookSettings.status(after, agent: .claudeCode, command: claudeCommand), .connected)
        XCTAssertEqual(JSONHookSettings.status(after, agent: .codex, command: claudeCommand), .notConnected)
    }

    func testASecondConnectChangesNothing() throws {
        let once = try JSONHookSettings.connect(try OrderedJSON.parse(claudeSample), agent: .claudeCode, command: claudeCommand)
        XCTAssertEqual(try JSONHookSettings.connect(once, agent: .claudeCode, command: claudeCommand).text(), once.text())
    }

    func testDisconnectGivesBackTheFileAsItWas() throws {
        let before = try OrderedJSON.parse(claudeSample)
        let connected = try JSONHookSettings.connect(before, agent: .claudeCode, command: claudeCommand)
        let after = try JSONHookSettings.disconnect(connected, agent: .claudeCode)
        XCTAssertEqual(after.text(), claudeSample)
        XCTAssertEqual(JSONHookSettings.status(after, agent: .claudeCode, command: claudeCommand), .notConnected)
    }

    func testDisconnectDropsTheHooksKeyOnlyWhenItHeldOnlyDeadAwakes() throws {
        let connected = try JSONHookSettings.connect(.object([("model", .string("opus"))]), agent: .claudeCode, command: claudeCommand)
        XCTAssertEqual(try JSONHookSettings.disconnect(connected, agent: .claudeCode).text(), "{\n  \"model\": \"opus\"\n}")
        let emptyHooks = OrderedJSON.object([("hooks", .object([]))])
        XCTAssertEqual(try JSONHookSettings.disconnect(emptyHooks, agent: .claudeCode), emptyHooks)
    }

    func testDisconnectKeepsAUsersHandlerThatSharesAGroup() throws {
        let mine = OrderedJSON.object([("type", .string("command")), ("command", .string("say hi"))])
        let ours = JSONHookSettings.handler(command: claudeCommand, event: HookEvent(name: "Stop"))
        let root = OrderedJSON.object([("hooks", .object([("Stop", .array([.object([("hooks", .array([mine, ours]))])]))]))])
        let after = try JSONHookSettings.disconnect(root, agent: .claudeCode)
        XCTAssertEqual(after["hooks"]?["Stop"]?.arrayValue?.first?["hooks"]?.arrayValue, [mine])
    }

    func testHooksOfAMovedAppAreOutOfDateAndConnectReplacesThem() throws {
        let old = AgentHookCommand.command(tool: "/Users/me/Downloads/Dead Awake.app/Contents/MacOS/dead-awake", agent: .claudeCode)
        let stale = try JSONHookSettings.connect(try OrderedJSON.parse(claudeSample), agent: .claudeCode, command: old)
        XCTAssertEqual(JSONHookSettings.status(stale, agent: .claudeCode, command: claudeCommand), .outdated)
        let fresh = try JSONHookSettings.connect(stale, agent: .claudeCode, command: claudeCommand)
        XCTAssertEqual(JSONHookSettings.status(fresh, agent: .claudeCode, command: claudeCommand), .connected)
        XCTAssertFalse(fresh.text().contains("Downloads"))
        XCTAssertEqual(try JSONHookSettings.disconnect(stale, agent: .claudeCode).text(), try OrderedJSON.parse(claudeSample).text())
    }

    func testAnUnexpectedShapeIsNotChanged() {
        XCTAssertThrowsError(try JSONHookSettings.connect(.array([]), agent: .claudeCode, command: claudeCommand))
        let hooksList = OrderedJSON.object([("hooks", .array([]))])
        XCTAssertThrowsError(try JSONHookSettings.connect(hooksList, agent: .claudeCode, command: claudeCommand))
    }

    // MARK: Codex config.toml

    private var codexCommand: String { AgentHookCommand.command(tool: tool, agent: .codex) }

    private let codexSample = """
    model = "gpt-6.1-sol"

    [features]
    hooks = true

    [hooks.state."/Users/me/.codex/hooks.json:stop:0:0"]
    trusted_hash = "sha256:abc"

    """

    func testTheCodexBlockQuotesTheCommandAndCapsShortTimeouts() {
        let block = CodexTOMLHooks.block(command: codexCommand)
        XCTAssertTrue(block.hasPrefix(CodexTOMLHooks.begin))
        XCTAssertTrue(block.hasSuffix(CodexTOMLHooks.end))
        XCTAssertTrue(block.contains("""
        [[hooks.Interrupt]]
        [[hooks.Interrupt.hooks]]
        type = "command"
        command = "[ ! -x '/Applications/Dead Awake.app/Contents/MacOS/dead-awake' ] || '/Applications/Dead Awake.app/Contents/MacOS/dead-awake' hook codex"
        timeout = 3
        """), block)
        XCTAssertEqual(CodexTOMLHooks.quoted("a\"b\\c\u{1}"), "\"a\\\"b\\\\c\\u0001\"")
    }

    func testCodexConnectAppendsTheBlockOnceAndDisconnectRemovesIt() throws {
        let connected = try CodexTOMLHooks.connect(codexSample, command: codexCommand)
        XCTAssertTrue(connected.hasPrefix(codexSample))
        XCTAssertTrue(connected.hasSuffix(CodexTOMLHooks.end + "\n"))
        XCTAssertEqual(CodexTOMLHooks.status(connected, command: codexCommand), .connected)
        XCTAssertEqual(try CodexTOMLHooks.connect(connected, command: codexCommand), connected)
        XCTAssertEqual(try CodexTOMLHooks.disconnect(connected), codexSample)
        XCTAssertEqual(try CodexTOMLHooks.disconnect(codexSample), codexSample)
    }

    func testCodexConnectIntoAnEmptyFileAndBack() throws {
        let connected = try CodexTOMLHooks.connect("", command: codexCommand)
        XCTAssertEqual(connected, CodexTOMLHooks.block(command: codexCommand) + "\n")
        XCTAssertEqual(try CodexTOMLHooks.disconnect(connected), "")
    }

    func testCodexDisconnectKeepsWhatTheUserAddedAfterTheBlock() throws {
        let connected = try CodexTOMLHooks.connect("a = 1\n", command: codexCommand) + "[tui]\ntheme = \"dark\"\n"
        XCTAssertEqual(try CodexTOMLHooks.disconnect(connected), "a = 1\n[tui]\ntheme = \"dark\"\n")
    }

    func testCodexBlockOfAMovedAppIsOutOfDateAndReplaced() throws {
        let old = AgentHookCommand.command(tool: "/tmp/Dead Awake.app/Contents/MacOS/dead-awake", agent: .codex)
        let stale = try CodexTOMLHooks.connect(codexSample, command: old)
        XCTAssertEqual(CodexTOMLHooks.status(stale, command: codexCommand), .outdated)
        let fresh = try CodexTOMLHooks.connect(stale, command: codexCommand)
        XCTAssertEqual(fresh, try CodexTOMLHooks.connect(codexSample, command: codexCommand))
    }

    func testCodexHooksTheBlockCannotExtendAreRefused() {
        for text in [
            "hooks = { Stop = [] }\n",
            "[hooks]\nStop = []\n",
            "hooks.UserPromptSubmit = []\n",
            "[hooks.SessionEnd]\nmatcher = \"x\"\n",
        ] {
            XCTAssertThrowsError(try CodexTOMLHooks.connect(text, command: codexCommand), text)
        }
        for text in ["[[hooks.Stop]]\n[[hooks.Stop.hooks]]\ncommand = \"x\"\n", codexSample] {
            XCTAssertNoThrow(try CodexTOMLHooks.connect(text, command: codexCommand), text)
        }
    }

    func testCodexTablesThatLandInTheBlockStay() throws {
        let approval = "[hooks.state.\"/Users/me/.codex/config.toml:stop:0:0\"]\ntrusted_hash = \"sha256:def\"\n"
        let connected = try CodexTOMLHooks.connect(codexSample, command: codexCommand)
        // Codex appends a new table before the comment that ends the block.
        let approved = connected.replacingOccurrences(of: "\n" + CodexTOMLHooks.end, with: "\n\n" + approval + CodexTOMLHooks.end)
        XCTAssertEqual(CodexTOMLHooks.status(approved, command: codexCommand), .connected)
        XCTAssertEqual(try CodexTOMLHooks.connect(approved, command: codexCommand), approved)
        XCTAssertEqual(try CodexTOMLHooks.disconnect(approved), codexSample + "\n" + approval)
        XCTAssertFalse(try CodexTOMLHooks.definesOwnHooks(approved), "approvals are no hooks")
    }

    func testADamagedCodexBlockIsNotGuessedAt() {
        let damaged = "a = 1\n\(CodexTOMLHooks.begin)\n[[hooks.Stop]]\n"
        XCTAssertEqual(CodexTOMLHooks.status(damaged, command: codexCommand), .outdated)
        XCTAssertThrowsError(try CodexTOMLHooks.disconnect(damaged))
    }
}

final class AgentHookInstallerTests: XCTestCase {
    private var home: URL!
    private var installer: AgentHookInstaller!
    private let tool = "/Applications/Dead Awake.app/Contents/MacOS/dead-awake"

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("agent-hooks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        installer = AgentHookInstaller(files: AgentHookFiles(home: home.path, environment: [:]), tool: tool)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private func write(_ text: String, _ relative: String) throws {
        let url = home.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func read(_ relative: String) throws -> String? {
        let path = home.appendingPathComponent(relative).path
        return FileManager.default.fileExists(atPath: path) ? try String(contentsOfFile: path, encoding: .utf8) : nil
    }

    func testTheAgentsFolderVariablesPickTheFiles() {
        let files = AgentHookFiles(home: "/Users/me", environment: ["CLAUDE_CONFIG_DIR": "~/dots/claude/", "CODEX_HOME": "/opt/codex"])
        XCTAssertEqual(files.claudeSettings, "/Users/me/dots/claude/settings.json")
        XCTAssertEqual(files.codexHooks, "/opt/codex/hooks.json")
        XCTAssertEqual(files.codexConfig, "/opt/codex/config.toml")
        let plain = AgentHookFiles(home: "/Users/me", environment: ["CLAUDE_CONFIG_DIR": "", "CODEX_HOME": "relative"])
        XCTAssertEqual(plain.claudeSettings, "/Users/me/.claude/settings.json")
        XCTAssertEqual(plain.codexConfig, "/Users/me/.codex/config.toml")
    }

    func testClaudeCodeConnectCreatesTheFileAndDisconnectEmptiesIt() throws {
        XCTAssertEqual(try installer.status(.claudeCode), .notConnected)
        try installer.connect(.claudeCode)
        XCTAssertEqual(try installer.status(.claudeCode), .connected)
        XCTAssertTrue(try read(".claude/settings.json")?.hasSuffix("}\n") == true)
        try installer.disconnect(.claudeCode)
        XCTAssertEqual(try read(".claude/settings.json"), "{}\n")
    }

    func testALinkedSettingsFileStaysALinkAndKeepsItsPermissions() throws {
        try write("{\n  \"model\": \"opus\"\n}\n", "dotfiles/claude-settings.json")
        let target = home.appendingPathComponent("dotfiles/claude-settings.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        let link = home.appendingPathComponent(".claude/settings.json")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        try installer.connect(.claudeCode)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), target.path)
        XCTAssertTrue(try read("dotfiles/claude-settings.json")?.contains("hook claude-code") == true)
        let permissions = try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
        try installer.disconnect(.claudeCode)
        XCTAssertEqual(try read("dotfiles/claude-settings.json"), "{\n  \"model\": \"opus\"\n}\n")
    }

    func testAnUnchangedFileIsNotWritten() throws {
        try installer.connect(.claudeCode)
        let path = home.appendingPathComponent(".claude/settings.json").path
        let old = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: path)
        try installer.connect(.claudeCode)
        try installer.disconnect(.codex)
        let modified = try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
        XCTAssertEqual(modified, old)
    }

    func testBrokenJSONIsLeftAloneAndNamed() throws {
        try write("{ \"model\": ", ".claude/settings.json")
        XCTAssertThrowsError(try installer.connect(.claudeCode)) { error in
            XCTAssertEqual(error as? AgentHookError, .notJSON(path: self.home.appendingPathComponent(".claude/settings.json").path))
        }
        XCTAssertEqual(try read(".claude/settings.json"), "{ \"model\": ")
    }

    func testCodexGoesIntoHooksJSONByDefault() throws {
        try write("model = \"x\"\n", ".codex/config.toml")
        try installer.connect(.codex)
        XCTAssertEqual(try installer.status(.codex), .connected)
        XCTAssertEqual(try read(".codex/config.toml"), "model = \"x\"\n")
        XCTAssertTrue(try read(".codex/hooks.json")?.contains("hook codex") == true)
        try installer.disconnect(.codex)
        XCTAssertEqual(try read(".codex/hooks.json"), "{}\n")
    }

    func testCodexGoesIntoConfigTOMLWhereTheUserKeepsHooks() throws {
        let mine = "[[hooks.Stop]]\n[[hooks.Stop.hooks]]\ntype = \"command\"\ncommand = \"say done\"\n"
        try write(mine, ".codex/config.toml")
        try installer.connect(.codex)
        XCTAssertEqual(try installer.status(.codex), .connected)
        XCTAssertNil(try read(".codex/hooks.json"))
        XCTAssertTrue(try read(".codex/config.toml")?.hasPrefix(mine) == true)
        try installer.disconnect(.codex)
        XCTAssertEqual(try read(".codex/config.toml"), mine)
    }

    func testCodexGoesIntoAnExistingHooksJSONAndMovesAnOldBlockThere() throws {
        try write("{\n  \"hooks\": {}\n}\n", ".codex/hooks.json")
        let block = try CodexTOMLHooks.connect("model = \"x\"\n", command: AgentHookCommand.command(tool: tool, agent: .codex))
        try write(block, ".codex/config.toml")
        XCTAssertEqual(try installer.status(.codex), .outdated)

        try installer.connect(.codex)
        XCTAssertEqual(try installer.status(.codex), .connected)
        XCTAssertEqual(try read(".codex/config.toml"), "model = \"x\"\n")
        XCTAssertTrue(try read(".codex/hooks.json")?.contains("hook codex") == true)

        try installer.disconnect(.codex)
        XCTAssertEqual(try read(".codex/hooks.json"), "{}\n", "a hooks key that held only Dead Awake's hooks goes")
        XCTAssertEqual(try installer.status(.codex), .notConnected)
    }

    @MainActor
    func testTheModelReportsEachAgentAndAFailure() throws {
        try write("not json", ".codex/hooks.json")
        let hooks = AgentHooks(installer: installer)
        hooks.refresh()
        XCTAssertEqual(hooks.state(.claudeCode), .notConnected)
        guard case .failed(let message) = hooks.state(.codex) else { return XCTFail("expected a failure") }
        XCTAssertTrue(message.contains("hooks.json"), message)
        hooks.connect(.claudeCode)
        XCTAssertEqual(hooks.state(.claudeCode), .connected)
        hooks.disconnect(.claudeCode)
        XCTAssertEqual(hooks.state(.claudeCode), .notConnected)
    }
}
