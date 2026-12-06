import Foundation

/// The link in `/usr/local/bin` that puts the bundled `dead-awake` tool on the user's PATH.
public enum CommandLineToolLink {
    public static let installedPath = "/usr/local/bin/dead-awake"
    /// The admin script's exit status when a file that is not a link already has the name.
    static let otherFileStatus = 3

    public static func bundledURL(inBundle bundleURL: URL) -> URL {
        bundleURL.appendingPathComponent("Contents/MacOS/dead-awake")
    }

    /// True when the link points at this bundle's tool.
    public static func isInstalled(linkDestination: String?, bundledTool: String) -> Bool {
        guard let linkDestination else { return false }
        return (linkDestination as NSString).standardizingPath == (bundledTool as NSString).standardizingPath
    }

    /// Run as root: replaces a link of an earlier copy of the app, but never a real file.
    public static func shell(bundledTool: String) -> String {
        let tool = ToolApprovalScript.quote(bundledTool)
        let link = ToolApprovalScript.quote(installedPath)
        return [
            "[ -x \(tool) ] || exit 2",
            "if [ -e \(link) ] && [ ! -L \(link) ]; then exit \(otherFileStatus); fi",
            "/bin/mkdir -p /usr/local/bin && /bin/ln -sfh \(tool) \(link)",
        ].joined(separator: "; ")
    }
}

/// The "Command line tool" row: whether the link is in place, and installing it with the admin prompt.
@MainActor
public final class CommandLineToolInstaller: ObservableObject {
    @Published public private(set) var isInstalled = false
    /// Why the last install did not work; nil after a success or a cancelled prompt.
    @Published public private(set) var failure: String?

    private let bundledTool: String
    private let linkDestination: () -> String?
    private let runAdminShell: @MainActor (String) -> AdminShellResult

    public init(
        bundleURL: URL = Bundle.main.bundleURL,
        linkDestination: @escaping () -> String? = {
            try? FileManager.default.destinationOfSymbolicLink(atPath: CommandLineToolLink.installedPath)
        },
        runAdminShell: @escaping @MainActor (String) -> AdminShellResult = AdminShell.run
    ) {
        bundledTool = CommandLineToolLink.bundledURL(inBundle: bundleURL).path
        self.linkDestination = linkDestination
        self.runAdminShell = runAdminShell
        refresh()
    }

    public func refresh() {
        isInstalled = CommandLineToolLink.isInstalled(linkDestination: linkDestination(), bundledTool: bundledTool)
    }

    /// Shows the macOS admin prompt and links the tool; macOS runs the prompt on the main thread.
    public func install() {
        let result = runAdminShell(CommandLineToolLink.shell(bundledTool: bundledTool))
        refresh()
        switch result {
        case .succeeded where isInstalled, .cancelled:
            failure = nil
        case .failed(let status, _) where status == CommandLineToolLink.otherFileStatus:
            failure = String(localized: "Another file is already at \(CommandLineToolLink.installedPath).")
        case .succeeded, .failed:
            failure = String(localized: "The command line tool could not be installed.")
        }
    }
}
