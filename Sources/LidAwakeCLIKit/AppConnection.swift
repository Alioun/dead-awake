import Darwin
import Foundation
import LidAwakeShared

/// Connects to the running app, starting it first when nothing answers and `launch` allows it.
enum AppConnection {
    /// How long the tool waits for a freshly started app to listen.
    static let launchTimeout: TimeInterval = 10

    static func open(path: String = CommandLineSocket.defaultPath(), launch: Bool = true) -> LineConnection? {
        if let connection = try? CommandLineSocket.connect(to: path) {
            return connection
        }
        guard launch, AppLauncher.launch() else { return nil }
        let deadline = Date().addingTimeInterval(launchTimeout)
        while Date() < deadline {
            usleep(100_000)
            if let connection = try? CommandLineSocket.connect(to: path) {
                return connection
            }
        }
        return nil
    }
}

/// Starts Dead Awake in the background through `open`.
enum AppLauncher {
    /// The variables `open` keeps. The caller's other variables, such as API keys or
    /// `ELECTRON_RUN_AS_NODE`, never reach the app.
    static let keptVariables = ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG"]

    static func launch() -> Bool {
        var arguments = ["/usr/bin/open", "-g"]
        if let bundle = enclosingApp(of: executablePath()) {
            arguments.append(bundle)
        } else {
            arguments += ["-b", HelperConstants.appBundleIdentifier]
        }
        let environment = ProcessInfo.processInfo.environment
        var variables = keptVariables.compactMap { name in environment[name].map { "\(name)=\($0)" } }
        variables.append("PATH=/usr/bin:/bin:/usr/sbin:/sbin")
        return ChildProcess.run(arguments, environment: variables, quiet: true).exitCode == 0
    }

    /// The `.app` folder that holds the tool at `Contents/MacOS/`, with symlinks resolved, so the
    /// link in `/usr/local/bin` starts the app it points into.
    static func enclosingApp(of executable: String) -> String? {
        let resolved = (executable as NSString).resolvingSymlinksInPath
        let macOS = (resolved as NSString).deletingLastPathComponent
        let contents = (macOS as NSString).deletingLastPathComponent
        let app = (contents as NSString).deletingLastPathComponent
        guard (macOS as NSString).lastPathComponent == "MacOS",
              (contents as NSString).lastPathComponent == "Contents",
              (app as NSString).pathExtension == "app" else { return nil }
        return app
    }

    static func executablePath() -> String {
        var size: UInt32 = 0
        _NSGetExecutablePath(nil, &size)
        var buffer = [CChar](repeating: 0, count: Int(size))
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return CommandLine.arguments[0] }
        return String(cString: buffer)
    }
}

/// The app's string tables, found from the tool's place in the bundle, so the tool speaks the
/// user's language. A tool outside a bundle, as in a test, falls back to the English keys.
enum Strings {
    static let bundle: Bundle = {
        guard let app = AppLauncher.enclosingApp(of: AppLauncher.executablePath()).flatMap(Bundle.init(path:)) else {
            return .main
        }
        // Foundation gives a bundle other than the main one the main bundle's language, and the
        // tool started through its link has no main bundle. So the user's language is picked here
        // and its .lproj folder read as a bundle of its own.
        let language = Bundle.preferredLocalizations(from: app.localizations, forPreferences: Locale.preferredLanguages).first
        return language
            .flatMap { app.path(forResource: $0, ofType: "lproj") }
            .flatMap(Bundle.init(path:)) ?? app
    }()
}
