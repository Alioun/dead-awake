import CryptoKit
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
    /// Named by UID, which no other account shares and which never holds a dot that sudo would skip.
    /// The `dead_awake_` prefix differs from the `dead-awake-` and `lid-awake-` of 1.x, so no 1.x
    /// file, even one for an account named like a number, can have this name.
    public static func sudoersPath(forUserID userID: uid_t) -> String {
        "/etc/sudoers.d/dead_awake_uid_\(userID)"
    }

    /// The rules of Dead Awake 1.x, and of 1.0 and 1.1 under the name Lid Awake, which the new rule
    /// replaces. They wrote each dot in the user name as `_`, so `first.last` and `first_last`
    /// share these files.
    public static func legacySudoersPaths(forUser user: String) -> [String] {
        let name = user.replacingOccurrences(of: ".", with: "_")
        return ["/etc/sudoers.d/dead-awake-" + name, "/etc/sudoers.d/lid-awake-" + name]
    }

    /// Removes a legacy file only when one of its lines starts with exactly `user` and a space, so
    /// the rule of another account that maps to the same file name stays. A failed removal sets `s`.
    static func legacyCleanup(user: String) -> String {
        "for f in \(legacySudoersPaths(forUser: user).joined(separator: " ")); do"
            + " if /usr/bin/sed -n 's/ .*//p' \"$f\" 2>/dev/null | /usr/bin/grep -qxF -- \(quote(user));"
            + " then /bin/rm -f \"$f\" || s=1; fi; done"
    }

    /// Makes the tool directory root's own: no symlink, owned by root:wheel, mode 0755 and no ACL.
    /// A directory the user could write would let them swap the staged tool or rule after the check.
    static func secureDirectory(_ directory: String) -> String {
        "[ ! -L \(directory) ] || exit 1; "
            + "/usr/bin/install -d -m 0755 -o root -g wheel \(directory) || exit 1; "
            + "/bin/chmod -N \(directory) 2>/dev/null; "
            + "[ ! -L \(directory) ]"
            + " && [ \"$(/usr/bin/stat -f '%Su:%Sg:%Lp' \(directory))\" = root:wheel:755 ]"
            + " && [ -z \"$(/bin/ls -lde \(directory) | /usr/bin/sed 1d)\" ] || exit 1"
    }

    /// Letters, digits, `.`, `_` and `-` only, so the name is safe in the rule and in the shell.
    public static func isValid(user: String) -> Bool {
        !user.isEmpty && user.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
    }

    public static func rule(forUser user: String) -> String {
        "\(user) ALL=(root) NOPASSWD: \(PrivilegedTool.installedPath) *"
    }

    /// The hex SHA-256 of `data`, as `shasum -a 256` prints it.
    public static func sha256(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Installs the tool and the rule. Nil for a user name the rule cannot hold.
    ///
    /// The bundle is writable by the user, so its tool can change while the password prompt waits.
    /// Root therefore copies it into a mktemp file in the root-only tool directory, installs that
    /// copy only if its bytes match `toolSHA256`, and only then checks the rule with visudo and
    /// installs it. Root writes the rule into its own mktemp file there too.
    public static func shell(user: String, userID: uid_t, bundledTool: String, toolSHA256: String) -> String? {
        guard isValid(user: user) else { return nil }
        let installed = PrivilegedTool.installedPath
        let directory = (installed as NSString).deletingLastPathComponent
        return [
            secureDirectory(directory),
            "t=$(/usr/bin/mktemp \(directory)/.dead-awake-rule.XXXXXX) || exit 1",
            "p=$(/usr/bin/mktemp \(directory)/.dead-awake-tool.XXXXXX) || { /bin/rm -f \"$t\"; exit 1; }",
            "printf '%s\\n' \(quote(rule(forUser: user))) > \"$t\"",
            "/bin/cat \(quote(bundledTool)) > \"$p\""
                + " && [ \"$(/usr/bin/shasum -a 256 \"$p\" | /usr/bin/cut -d ' ' -f 1)\" = \(quote(toolSHA256)) ]"
                + " && /usr/sbin/chown root:wheel \"$p\""
                + " && /bin/chmod 0755 \"$p\""
                + " && /bin/mv -f \"$p\" \(installed)"
                + " && /usr/sbin/visudo -cqf \"$t\""
                + " && /usr/bin/install -m 0440 -o root -g wheel \"$t\" \(sudoersPath(forUserID: userID)); s=$?",
            "if [ $s -eq 0 ]; then \(legacyCleanup(user: user)); fi",
            "/bin/rm -f \"$t\" \"$p\"",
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

public enum AdminShellResult: Equatable {
    case succeeded
    case cancelled
    /// `status` is the script's exit status, or the AppleScript error number.
    case failed(status: Int?, message: String?)
}

/// Runs a shell script as root behind the one macOS admin password prompt.
public enum AdminShell {
    /// The AppleScript error for a prompt the user cancelled.
    static let userCancelled = -128

    /// NSAppleScript runs on the main thread; macOS shows its own password dialog meanwhile.
    @MainActor
    public static func run(_ shell: String) -> AdminShellResult {
        var error: NSDictionary?
        NSAppleScript(source: ToolApprovalScript.appleScript(running: shell))?.executeAndReturnError(&error)
        guard let error else { return .succeeded }
        let number = error[NSAppleScript.errorNumber] as? Int
        if number == userCancelled {
            return .cancelled
        }
        return .failed(status: number, message: error[NSAppleScript.errorMessage] as? String)
    }
}

public struct SudoToolApproval: ToolApproving {
    private let runner: CommandRunning
    private let bundleURL: URL
    private let user: String
    private let userID: uid_t

    public init(
        runner: CommandRunning = ProcessRunner(),
        bundleURL: URL = Bundle.main.bundleURL,
        user: String = NSUserName(),
        userID: uid_t = getuid()
    ) {
        self.runner = runner
        self.bundleURL = bundleURL
        self.user = user
        self.userID = userID
    }

    public func status() -> ToolStatus {
        let manager = FileManager.default
        return ToolStatus.from(
            versionRun: try? PrivilegedToolRunner(runner: runner).result(of: .version),
            bundled: HelperBuild.identifier(ofFile: PrivilegedTool.bundledURL(inBundle: bundleURL)),
            ruleExists: manager.fileExists(atPath: ToolApprovalScript.sudoersPath(forUserID: userID)),
            toolExists: manager.fileExists(atPath: PrivilegedTool.installedPath)
        )
    }

    @MainActor
    public func approve() async -> ToolApprovalResult {
        let bundledTool = PrivilegedTool.bundledURL(inBundle: bundleURL)
        guard let toolData = try? Data(contentsOf: bundledTool) else {
            return .failed(String(localized: "The tool that changes sleep settings could not be installed."))
        }
        guard let shell = ToolApprovalScript.shell(
            user: user,
            userID: userID,
            bundledTool: bundledTool.path,
            toolSHA256: ToolApprovalScript.sha256(of: toolData)
        ) else {
            return .failed(String(localized: "Your user name has characters that Dead Awake cannot put in a sudoers rule."))
        }
        switch AdminShell.run(shell) {
        case .succeeded:
            break
        case .cancelled:
            return .cancelled
        case .failed(_, let message):
            return .failed(message ?? String(localized: "The tool that changes sleep settings could not be installed."))
        }
        guard status() == .current else {
            return .failed(String(localized: "The tool that changes sleep settings could not be installed."))
        }
        return .approved
    }
}
