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

    private func shell(user: String = "alex", userID: uid_t = 501, bundledTool: String? = nil) -> String? {
        ToolApprovalScript.shell(user: user, userID: userID, bundledTool: bundledTool ?? self.bundledTool, toolSHA256: toolHash)
    }

    func testTheRuleIsNamedByUserID() {
        XCTAssertEqual(ToolApprovalScript.sudoersPath(forUserID: 501), "/etc/sudoers.d/dead_awake_uid_501")
        XCTAssertEqual(ToolApprovalScript.sudoersPath(forUserID: 502), "/etc/sudoers.d/dead_awake_uid_502")
    }

    func testLegacyPathsReplaceDotsInTheUserName() {
        XCTAssertEqual(
            ToolApprovalScript.legacySudoersPaths(forUser: "first.last"),
            ["/etc/sudoers.d/dead-awake-first_last", "/etc/sudoers.d/lid-awake-first_last"]
        )
    }

    /// 1.x named its files `dead-awake-<name>` and `lid-awake-<name>`, so no 1.x account,
    /// even one named like a number, can own the file of a UID rule.
    func testNoLegacyPathCanBeANewRule() {
        for user in ["501", "uid_501", "uid-501", "_uid_501"] {
            XCTAssertFalse(ToolApprovalScript.legacySudoersPaths(forUser: user).contains(ToolApprovalScript.sudoersPath(forUserID: 501)), user)
        }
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
            "/usr/bin/install -m 0440 -o root -g wheel \"$t\" /etc/sudoers.d/dead_awake_uid_501",
        ]
        let cleanup = "for f in /etc/sudoers.d/dead-awake-first_last /etc/sudoers.d/lid-awake-first_last; do"
            + " if /usr/bin/sed -n 's/ .*//p' \"$f\" 2>/dev/null | /usr/bin/grep -qxF -- 'first.last';"
            + " then /bin/rm -f \"$f\" || s=1; fi; done"
        let directory = "/Library/PrivilegedHelperTools"
        let lines: [String] = [
            "[ ! -L \(directory) ] || exit 1",
            "/usr/bin/install -d -m 0755 -o root -g wheel \(directory) || exit 1",
            "/bin/chmod -N \(directory) 2>/dev/null",
            "[ ! -L \(directory) ] && [ \"$(/usr/bin/stat -f '%Su:%Sg:%Lp' \(directory))\" = root:wheel:755 ]"
                + " && [ -z \"$(/bin/ls -lde \(directory) | /usr/bin/sed 1d)\" ] || exit 1",
            "t=$(/usr/bin/mktemp /Library/PrivilegedHelperTools/.dead-awake-rule.XXXXXX) || exit 1",
            "p=$(/usr/bin/mktemp /Library/PrivilegedHelperTools/.dead-awake-tool.XXXXXX) || { /bin/rm -f \"$t\"; exit 1; }",
            "printf '%s\\n' 'first.last ALL=(root) NOPASSWD: \(installed) *' > \"$t\"",
            chain.joined(separator: " && ") + "; s=$?",
            "if [ $s -eq 0 ]; then \(cleanup); fi",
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
        XCTAssertEqual(chain.components(separatedBy: " && ").count, 7)
    }

    /// Runs the script in sh with its root paths moved into a temporary directory.
    /// `sudoers` holds the files already in sudoers.d, by name.
    private func runOutsideRoot(
        user: String = "alex",
        sudoers: [String: String] = [:],
        toolBytes: Data = Data("tool".utf8),
        expectedHash: String? = nil,
        prepare: (URL) throws -> Void = { _ in }
    ) throws -> (status: Int32, root: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sudoersDirectory = root.appendingPathComponent("sudoers")
        try FileManager.default.createDirectory(at: sudoersDirectory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        for (name, text) in sudoers {
            try Data(text.utf8).write(to: sudoersDirectory.appendingPathComponent(name))
        }
        try prepare(root)
        let bundled = root.appendingPathComponent("bundled")
        try toolBytes.write(to: bundled)
        let hash = expectedHash ?? ToolApprovalScript.sha256(of: toolBytes)
        let script = try XCTUnwrap(ToolApprovalScript.shell(user: user, userID: 501, bundledTool: bundled.path, toolSHA256: hash))
            .replacingOccurrences(of: "/usr/sbin/chown root:wheel", with: "/usr/bin/true")
            .replacingOccurrences(of: "/usr/sbin/visudo -cqf", with: "/usr/bin/true")
            .replacingOccurrences(of: "-o root -g wheel ", with: "")
            // The test runs as the user, so only the mode of the tool directory is checked.
            .replacingOccurrences(of: "'%Su:%Sg:%Lp'", with: "'%Lp'")
            .replacingOccurrences(of: "= root:wheel:755", with: "= 755")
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
        let (status, root) = try runOutsideRoot()
        XCTAssertEqual(status, 0)
        XCTAssertEqual(contents(of: root.appendingPathComponent("tools")), ["io.github.alioun.dead-awake.power"])
        XCTAssertEqual(contents(of: root.appendingPathComponent("sudoers")), ["dead_awake_uid_501"])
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

    func testTheLegacyRulesOfThisUserAreRemoved() throws {
        let (status, root) = try runOutsideRoot(user: "first.last", sudoers: [
            "dead-awake-first_last": "first.last ALL=(root) NOPASSWD: /usr/bin/pmset sleepnow\n",
            "lid-awake-first_last": "first.last ALL=(root) NOPASSWD: /usr/bin/pmset sleepnow\n",
        ])
        XCTAssertEqual(status, 0)
        XCTAssertEqual(contents(of: root.appendingPathComponent("sudoers")), ["dead_awake_uid_501"])
    }

    /// `first_last` and `first.last` share the legacy file names. Approving one keeps the other's rule.
    func testTheLegacyRulesOfAnotherAccountStay() throws {
        let other = [
            "dead-awake-first_last": "first_last ALL=(root) NOPASSWD: /usr/bin/pmset sleepnow\n",
            "lid-awake-first_last": "xfirst.last ALL=(root) NOPASSWD: /usr/bin/pmset sleepnow\n",
        ]
        let (status, root) = try runOutsideRoot(user: "first.last", sudoers: other)
        XCTAssertEqual(status, 0)
        XCTAssertEqual(
            contents(of: root.appendingPathComponent("sudoers")),
            ["dead-awake-first_last", "dead_awake_uid_501", "lid-awake-first_last"]
        )
    }

    /// A tool directory that is a symlink could lead to a directory the user can write.
    func testASymlinkedToolDirectoryInstallsNothing() throws {
        let (status, root) = try runOutsideRoot { root in
            let elsewhere = root.appendingPathComponent("elsewhere")
            try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("tools"), withDestinationURL: elsewhere)
        }
        XCTAssertNotEqual(status, 0)
        XCTAssertEqual(contents(of: root.appendingPathComponent("elsewhere")), [])
        XCTAssertEqual(contents(of: root.appendingPathComponent("sudoers")), [])
    }

    /// A legacy rule that cannot be removed, here a file flagged immutable, fails the approval,
    /// although the last file in the loop is absent.
    func testAFailedLegacyRemovalFailsTheApproval() throws {
        let locked = "dead-awake-first_last"
        let (status, root) = try runOutsideRoot(
            user: "first.last",
            sudoers: [locked: "first.last ALL=(root) NOPASSWD: /usr/bin/pmset sleepnow\n"]
        ) { root in
            let file = root.appendingPathComponent("sudoers").appendingPathComponent(locked).path
            XCTAssertEqual(chflags(file, UInt32(UF_IMMUTABLE)), 0)
            self.addTeardownBlock { chflags(file, 0) }
        }
        XCTAssertNotEqual(status, 0)
        XCTAssertTrue(contents(of: root.appendingPathComponent("sudoers")).contains(locked))
    }

    func testTheLegacyCleanupIsGuardedByTheUserName() throws {
        let shell = try XCTUnwrap(shell(user: "first.last"))
        XCTAssertFalse(shell.contains("/bin/rm -f /etc/sudoers.d/"))
        XCTAssertTrue(shell.contains("| /usr/bin/grep -qxF -- 'first.last'; then /bin/rm -f \"$f\" || s=1; fi"))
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
    /// A user and a UID with no rule on any Mac, so the result does not depend on this Mac's sudoers files.
    private let user = "dead-awake-tests-nobody"
    private let userID: uid_t = 999_999_999

    func testAWorkingVersionRunIsCurrent() {
        let runner = VersionRunner(CommandResult(status: 0, output: "ABC\n"))
        let approval = SudoToolApproval(runner: runner, bundleURL: bundle, user: user, userID: userID)
        XCTAssertEqual(approval.status(), .current)
        XCTAssertEqual(runner.calls.map(\.path), ["/usr/bin/sudo"])
        XCTAssertEqual(runner.calls.map(\.arguments), [["-n", PrivilegedTool.installedPath, "version"]])
    }

    func testARefusedVersionRunIsNotApproved() {
        let runner = VersionRunner(CommandResult(status: 1, output: ""))
        XCTAssertEqual(SudoToolApproval(runner: runner, bundleURL: bundle, user: user, userID: userID).status(), .notApproved)
    }

    /// Without the bundled bytes there is no hash to check, so no prompt opens.
    @MainActor
    func testAnUnreadableBundledToolFailsBeforeThePrompt() async {
        let runner = VersionRunner(CommandResult(status: 1, output: ""))
        let result = await SudoToolApproval(runner: runner, bundleURL: bundle, user: user, userID: userID).approve()
        XCTAssertEqual(result, .failed("The tool that changes sleep settings could not be installed."))
        XCTAssertTrue(runner.calls.isEmpty)
    }
}
