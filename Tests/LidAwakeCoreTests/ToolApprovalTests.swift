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
        XCTAssertNil(ToolApprovalScript.shell(user: "a b", bundledTool: bundledTool))
    }

    func testTheScriptInstallsTheToolAndTheCheckedRule() throws {
        let shell = try XCTUnwrap(ToolApprovalScript.shell(user: "first.last", bundledTool: bundledTool))
        let installed = PrivilegedTool.installedPath
        XCTAssertEqual(shell, [
            "t=$(/usr/bin/mktemp /tmp/dead-awake.XXXXXX) || exit 1",
            "printf '%s\\n' 'first.last ALL=(root) NOPASSWD: \(installed) *' > \"$t\"",
            "/bin/mkdir -p /Library/PrivilegedHelperTools"
                + " && /usr/bin/install -m 0755 -o root -g wheel '\(bundledTool)' \(installed)"
                + " && /usr/sbin/visudo -cqf \"$t\""
                + " && /usr/bin/install -m 0440 -o root -g wheel \"$t\" /etc/sudoers.d/dead-awake-first_last"
                + " && /bin/rm -f /etc/sudoers.d/lid-awake-first_last; s=$?",
            "/bin/rm -f \"$t\"",
            "exit $s",
        ].joined(separator: "; "))
    }

    func testTheRuleIsCheckedBeforeItIsInstalled() throws {
        let shell = try XCTUnwrap(ToolApprovalScript.shell(user: "alex", bundledTool: bundledTool))
        let check = try XCTUnwrap(shell.range(of: "visudo -cqf"))
        let install = try XCTUnwrap(shell.range(of: "install -m 0440"))
        XCTAssertLessThan(check.lowerBound, install.lowerBound)
    }

    func testABundlePathWithAQuoteStaysOneWord() throws {
        let shell = try XCTUnwrap(ToolApprovalScript.shell(user: "alex", bundledTool: "/Users/alex/it's here/DeadAwakePower"))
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
        let shell = try XCTUnwrap(ToolApprovalScript.shell(user: "first.last", bundledTool: "/Users/alex/it's here/DeadAwakePower"))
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
}
