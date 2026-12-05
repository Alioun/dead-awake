import XCTest
@testable import LidAwakeCore
import LidAwakeShared

private final class VersionRunner: CommandRunning {
    let result: CommandResult
    private(set) var calls: [(path: String, arguments: [String])] = []

    init(_ result: CommandResult) {
        self.result = result
    }

    func run(_ path: String, _ arguments: [String], timeout: TimeInterval) throws -> CommandResult {
        calls.append((path, arguments))
        return result
    }
}

final class ToolStatusTests: XCTestCase {
    private func run(_ status: Int32, _ output: String = "") -> CommandResult {
        CommandResult(status: status, output: output)
    }

    func testAMatchingVersionIsCurrent() {
        XCTAssertEqual(ToolStatus.from(versionRun: run(0, "ABC\n"), bundled: "ABC", ruleExists: true, toolExists: true), .current)
    }

    func testAnotherVersionIsOutdated() {
        XCTAssertEqual(ToolStatus.from(versionRun: run(0, "OLD\n"), bundled: "NEW", ruleExists: true, toolExists: true), .outdated)
    }

    func testAnUnreadableBundledBuildCountsAsMatching() {
        XCTAssertEqual(ToolStatus.from(versionRun: run(0, "ABC"), bundled: nil, ruleExists: true, toolExists: true), .current)
    }

    func testARuleWithoutTheToolIsOutdated() {
        XCTAssertEqual(ToolStatus.from(versionRun: run(1), bundled: "ABC", ruleExists: true, toolExists: false), .outdated)
    }

    func testARefusedRunIsNotApproved() {
        XCTAssertEqual(ToolStatus.from(versionRun: run(1), bundled: "ABC", ruleExists: false, toolExists: false), .notApproved)
        XCTAssertEqual(ToolStatus.from(versionRun: run(1), bundled: "ABC", ruleExists: false, toolExists: true), .notApproved)
        XCTAssertEqual(ToolStatus.from(versionRun: nil, bundled: "ABC", ruleExists: false, toolExists: false), .notApproved)
    }

    func testARuleThatRefusesTheToolIsNotApproved() {
        // The rule file is there, but it does not let this user run the tool.
        XCTAssertEqual(ToolStatus.from(versionRun: run(1), bundled: "ABC", ruleExists: true, toolExists: true), .notApproved)
    }

    func testStatusFields() {
        XCTAssertEqual(ToolStatus.notApproved.statusField, "tool=not-approved")
        XCTAssertEqual(ToolStatus.outdated.statusField, "tool=outdated")
        XCTAssertEqual(ToolStatus.current.statusField, "tool=current")
    }
}

final class ToolApprovalScriptTests: XCTestCase {
    private let bundledTool = "/Applications/Dead Awake.app/Contents/MacOS/DeadAwakePower"
    private let toolHash = String(repeating: "ab", count: 32)

    private func shell(user: String = "alex", bundledTool: String? = nil) -> String? {
        ToolApprovalScript.shell(user: user, bundledTool: bundledTool ?? self.bundledTool, toolSHA256: toolHash)
    }

    func testSudoersPathsReplaceDotsInTheUserName() {
        XCTAssertEqual(ToolApprovalScript.sudoersPath(forUser: "alex"), "/etc/sudoers.d/dead-awake-alex")
        XCTAssertEqual(ToolApprovalScript.sudoersPath(forUser: "first.last"), "/etc/sudoers.d/dead-awake-first_last")
        XCTAssertEqual(ToolApprovalScript.legacySudoersPath(forUser: "first.last"), "/etc/sudoers.d/lid-awake-first_last")
    }

    func testTheRuleAllowsOnlyTheInstalledTool() {
        XCTAssertEqual(
            ToolApprovalScript.rule(forUser: "first.last"),
            "first.last ALL=(root) NOPASSWD: /Library/PrivilegedHelperTools/io.github.alioun.dead-awake.power *"
        )
    }

    func testUserNames() {
        for valid in ["alex", "first.last", "a_b-c", "user42"] {
            XCTAssertTrue(ToolApprovalScript.isValid(user: valid), valid)
        }
        for invalid in ["", "a b", "a'b", "a\"b", "a;b", "a$b", "a\nb", "ä", "a*b", "a,b", "a:b"] {
            XCTAssertFalse(ToolApprovalScript.isValid(user: invalid), invalid)
        }
    }

    func testAnInvalidUserGetsNoScript() {
        XCTAssertNil(shell(user: "a b"))
    }

    func testTheHashMatchesShasum() {
        XCTAssertEqual(
            ToolApprovalScript.sha256(of: Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    func testTheScriptInstallsTheVerifiedToolAndTheCheckedRule() throws {
        let shell = try XCTUnwrap(shell(user: "first.last"))
        let installed = PrivilegedTool.installedPath
        let chain: [String] = [
            "/bin/cat '\(bundledTool)' > \"$p\"",
            "[ \"$(/usr/bin/shasum -a 256 \"$p\" | /usr/bin/cut -d ' ' -f 1)\" = '\(toolHash)' ]",
            "/usr/sbin/chown root:wheel \"$p\"",
            "/bin/chmod 0755 \"$p\"",
            "/bin/mv -f \"$p\" \(installed)",
            "/usr/sbin/visudo -cqf \"$t\"",
            "/usr/bin/install -m 0440 -o root -g wheel \"$t\" /etc/sudoers.d/dead-awake-first_last",
            "/bin/rm -f /etc/sudoers.d/lid-awake-first_last",
        ]
        let lines: [String] = [
            "/bin/mkdir -p /Library/PrivilegedHelperTools || exit 1",
            "t=$(/usr/bin/mktemp /Library/PrivilegedHelperTools/.dead-awake-rule.XXXXXX) || exit 1",
            "p=$(/usr/bin/mktemp /Library/PrivilegedHelperTools/.dead-awake-tool.XXXXXX) || { /bin/rm -f \"$t\"; exit 1; }",
            "printf '%s\\n' 'first.last ALL=(root) NOPASSWD: \(installed) *' > \"$t\"",
            chain.joined(separator: " && ") + "; s=$?",
            "/bin/rm -f \"$t\" \"$p\"",
            "exit $s",
        ]
        XCTAssertEqual(shell, lines.joined(separator: "; "))
    }

    func testTheToolIsStagedInTheRootOnlyDirectory() throws {
        let shell = try XCTUnwrap(shell())
        XCTAssertFalse(shell.contains("/tmp"))
        XCTAssertTrue(shell.contains("mktemp /Library/PrivilegedHelperTools/.dead-awake-tool."))
        XCTAssertTrue(shell.contains("mktemp /Library/PrivilegedHelperTools/.dead-awake-rule."))
    }

    func testTheToolIsVerifiedBeforeItIsInstalledAndBeforeTheRule() throws {
        let shell = try XCTUnwrap(shell())
        let steps = ["/bin/cat ", "shasum -a 256", toolHash, "chown root:wheel", "chmod 0755", "mv -f", "visudo -cqf", "install -m 0440"]
        let positions = try steps.map { try XCTUnwrap(shell.range(of: $0), $0).lowerBound }
        XCTAssertEqual(positions, positions.sorted())
        // Every step joins the next with &&, so a mismatch stops before the move and the rule.
        let chain = try XCTUnwrap(shell.components(separatedBy: "; ").first { $0.hasPrefix("/bin/cat ") })
        XCTAssertTrue(chain.contains("visudo -cqf") && chain.contains("install -m 0440"))
        XCTAssertEqual(chain.components(separatedBy: " && ").count, 8)
    }

    /// Runs the script in sh with its root paths moved into a temporary directory.
    private func runOutsideRoot(toolBytes: Data, expectedHash: String) throws -> (status: Int32, root: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sudoers"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let bundled = root.appendingPathComponent("bundled")
        try toolBytes.write(to: bundled)
        let script = try XCTUnwrap(ToolApprovalScript.shell(user: "alex", bundledTool: bundled.path, toolSHA256: expectedHash))
            .replacingOccurrences(of: "/usr/sbin/chown root:wheel", with: "/usr/bin/true")
            .replacingOccurrences(of: "/usr/sbin/visudo -cqf", with: "/usr/bin/true")
            .replacingOccurrences(of: "-o root -g wheel ", with: "")
            .replacingOccurrences(of: "/Library/PrivilegedHelperTools", with: root.appendingPathComponent("tools").path)
            .replacingOccurrences(of: "/etc/sudoers.d", with: root.appendingPathComponent("sudoers").path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        try process.run()
        process.waitUntilExit()
        return (process.terminationStatus, root)
    }

    private func contents(of directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }

    func testAMatchingToolIsInstalledWithTheRule() throws {
        let bytes = Data("tool".utf8)
        let (status, root) = try runOutsideRoot(toolBytes: bytes, expectedHash: ToolApprovalScript.sha256(of: bytes))
        XCTAssertEqual(status, 0)
        XCTAssertEqual(contents(of: root.appendingPathComponent("tools")), ["io.github.alioun.dead-awake.power"])
        XCTAssertEqual(contents(of: root.appendingPathComponent("sudoers")), ["dead-awake-alex"])
    }

    func testASwappedToolInstallsNothing() throws {
        let (status, root) = try runOutsideRoot(
            toolBytes: Data("swapped".utf8),
            expectedHash: ToolApprovalScript.sha256(of: Data("tool".utf8))
        )
        XCTAssertNotEqual(status, 0)
        XCTAssertEqual(contents(of: root.appendingPathComponent("tools")), [])
        XCTAssertEqual(contents(of: root.appendingPathComponent("sudoers")), [])
    }

    func testTheStagedFilesAreRemovedOnEveryOutcome() throws {
        let shell = try XCTUnwrap(shell())
        XCTAssertTrue(shell.hasSuffix("; /bin/rm -f \"$t\" \"$p\"; exit $s"))
    }

    func testABundlePathWithAQuoteStaysOneWord() throws {
        let shell = try XCTUnwrap(shell(bundledTool: "/Users/alex/it's here/DeadAwakePower"))
        XCTAssertTrue(shell.contains(" '/Users/alex/it'\\''s here/DeadAwakePower' "))
    }

    func testQuote() {
        XCTAssertEqual(ToolApprovalScript.quote("plain"), "'plain'")
        XCTAssertEqual(ToolApprovalScript.quote("with space"), "'with space'")
        XCTAssertEqual(ToolApprovalScript.quote("it's"), "'it'\\''s'")
    }

    func testTheAppleScriptEscapesQuotesAndBackslashes() {
        XCTAssertEqual(
            ToolApprovalScript.appleScript(running: #"printf '%s\n' "$t""#),
            #"do shell script "printf '%s\\n' \"$t\"" with administrator privileges"#
        )
    }

    func testTheAppleScriptCompiles() throws {
        let shell = try XCTUnwrap(shell(user: "first.last", bundledTool: "/Users/alex/it's here/DeadAwakePower"))
        let script = try XCTUnwrap(NSAppleScript(source: ToolApprovalScript.appleScript(running: shell)))
        var error: NSDictionary?
        XCTAssertTrue(script.compileAndReturnError(&error), "\(String(describing: error))")
    }
}

final class SudoToolApprovalTests: XCTestCase {
    /// A bundle without the tool, so the bundled build cannot be read.
    private let bundle = URL(fileURLWithPath: "/nonexistent/Dead Awake.app")
    /// A user with no rule on any Mac, so the result does not depend on this Mac's sudoers files.
    private let user = "dead-awake-tests-nobody"

    func testAWorkingVersionRunIsCurrent() {
        let runner = VersionRunner(CommandResult(status: 0, output: "ABC\n"))
        let approval = SudoToolApproval(runner: runner, bundleURL: bundle, user: user)
        XCTAssertEqual(approval.status(), .current)
        XCTAssertEqual(runner.calls.map(\.path), ["/usr/bin/sudo"])
        XCTAssertEqual(runner.calls.map(\.arguments), [["-n", PrivilegedTool.installedPath, "version"]])
    }

    func testARefusedVersionRunIsNotApproved() {
        let runner = VersionRunner(CommandResult(status: 1, output: ""))
        XCTAssertEqual(SudoToolApproval(runner: runner, bundleURL: bundle, user: user).status(), .notApproved)
    }

    /// Without the bundled bytes there is no hash to check, so no prompt opens.
    @MainActor
    func testAnUnreadableBundledToolFailsBeforeThePrompt() async {
        let runner = VersionRunner(CommandResult(status: 1, output: ""))
        let result = await SudoToolApproval(runner: runner, bundleURL: bundle, user: user).approve()
        XCTAssertEqual(result, .failed("The tool that changes sleep settings could not be installed."))
        XCTAssertTrue(runner.calls.isEmpty)
    }
}
