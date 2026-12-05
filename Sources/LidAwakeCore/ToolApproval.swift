import Foundation
import LidAwakeShared

/// Whether the helper can run the root tool through sudo without a password.
public enum ToolStatus: Equatable {
    /// No sudoers rule lets this user run the tool.
    case notApproved
    /// The rule is there, but the tool is missing or comes from another build of the app.
    case outdated
    case current

    /// `versionRun` is the result of `sudo -n <tool> version`, nil when it could not run.
    /// A bundled build that cannot be read counts as matching, so a failed read never blocks a session.
    public static func from(versionRun: CommandResult?, bundled: String?, ruleExists: Bool, toolExists: Bool) -> ToolStatus {
        if let versionRun, versionRun.status == 0 {
            guard let bundled else { return .current }
            let installed = versionRun.output.trimmingCharacters(in: .whitespacesAndNewlines)
            return installed == bundled ? .current : .outdated
        }
        return ruleExists && !toolExists ? .outdated : .notApproved
    }

    /// The field `--helper-status` prints.
    public var statusField: String {
        switch self {
        case .notApproved: return "tool=not-approved"
        case .outdated: return "tool=outdated"
        case .current: return "tool=current"
        }
    }
}

public enum ToolApprovalResult: Equatable {
    case approved
    case cancelled
    case failed(String)
}

public protocol ToolApproving {
    func status() -> ToolStatus
    /// Shows the one macOS admin prompt that installs the tool and the sudoers rule.
    @MainActor func approve() async -> ToolApprovalResult
}

/// The shell script that the admin prompt runs as root.
public enum ToolApprovalScript {
    /// sudo skips files in sudoers.d whose name contains a dot, so dots in the user name become `_`.
    public static func sudoersPath(forUser user: String) -> String {
        "/etc/sudoers.d/dead-awake-" + user.replacingOccurrences(of: ".", with: "_")
    }

    /// Dead Awake 1.x wrote its rule for pmset to `sudoersPath`, which the new rule replaces.
    /// Versions 1.0 and 1.1, named Lid Awake, used this name.
    public static func legacySudoersPath(forUser user: String) -> String {
        "/etc/sudoers.d/lid-awake-" + user.replacingOccurrences(of: ".", with: "_")
    }

    /// Letters, digits, `.`, `_` and `-` only, so the name is safe in the rule and in the shell.
    public static func isValid(user: String) -> Bool {
        !user.isEmpty && user.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
    }

    public static func rule(forUser user: String) -> String {
        "\(user) ALL=(root) NOPASSWD: \(PrivilegedTool.installedPath) *"
    }

    /// Copies the bundled tool, owned by root, then checks the rule with visudo and installs it.
    /// Root writes the rule into its own mktemp file, so no user process can swap it before install.
    /// Nil for a user name the rule cannot hold.
    public static func shell(user: String, bundledTool: String) -> String? {
        guard isValid(user: user) else { return nil }
        let installed = PrivilegedTool.installedPath
        let directory = (installed as NSString).deletingLastPathComponent
        return [
            "t=$(/usr/bin/mktemp /tmp/dead-awake.XXXXXX) || exit 1",
            "printf '%s\\n' \(quote(rule(forUser: user))) > \"$t\"",
            "/bin/mkdir -p \(directory)"
                + " && /usr/bin/install -m 0755 -o root -g wheel \(quote(bundledTool)) \(installed)"
                + " && /usr/sbin/visudo -cqf \"$t\""
                + " && /usr/bin/install -m 0440 -o root -g wheel \"$t\" \(sudoersPath(forUser: user))"
                + " && /bin/rm -f \(legacySudoersPath(forUser: user)); s=$?",
            "/bin/rm -f \"$t\"",
            "exit $s",
        ].joined(separator: "; ")
    }

    public static func appleScript(running shell: String) -> String {
        let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "do shell script \"\(escaped)\" with administrator privileges"
    }

    /// A single-quoted shell word.
    static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

public struct SudoToolApproval: ToolApproving {
    /// The AppleScript error for a prompt the user cancelled.
    static let userCancelled = -128

    private let runner: CommandRunning
    private let bundleURL: URL
    private let user: String

    public init(runner: CommandRunning = ProcessRunner(), bundleURL: URL = Bundle.main.bundleURL, user: String = NSUserName()) {
        self.runner = runner
        self.bundleURL = bundleURL
        self.user = user
    }

    public func status() -> ToolStatus {
        let manager = FileManager.default
        return ToolStatus.from(
            versionRun: try? PrivilegedToolRunner(runner: runner).result(of: .version),
            bundled: HelperBuild.identifier(ofFile: PrivilegedTool.bundledURL(inBundle: bundleURL)),
            ruleExists: manager.fileExists(atPath: ToolApprovalScript.sudoersPath(forUser: user)),
            toolExists: manager.fileExists(atPath: PrivilegedTool.installedPath)
        )
    }

    /// NSAppleScript runs on the main thread; macOS shows its own password dialog meanwhile.
    @MainActor
    public func approve() async -> ToolApprovalResult {
        let bundledTool = PrivilegedTool.bundledURL(inBundle: bundleURL).path
        guard let shell = ToolApprovalScript.shell(user: user, bundledTool: bundledTool) else {
            return .failed(String(localized: "Your user name has characters that Dead Awake cannot put in a sudoers rule."))
        }
        var error: NSDictionary?
        NSAppleScript(source: ToolApprovalScript.appleScript(running: shell))?.executeAndReturnError(&error)
        if let error {
            if error[NSAppleScript.errorNumber] as? Int == Self.userCancelled {
                return .cancelled
            }
            let message = error[NSAppleScript.errorMessage] as? String
            return .failed(message ?? String(localized: "The tool that changes sleep settings could not be installed."))
        }
        guard status() == .current else {
            return .failed(String(localized: "The tool that changes sleep settings could not be installed."))
        }
        return .approved
    }
}
