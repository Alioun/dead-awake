import Darwin
import Foundation
import LidAwakeShared

/// The `dead-awake` program: parses its arguments, reaches the app and prints the answer.
public enum DeadAwakeTool {
    public enum ExitCode {
        public static let refused: Int32 = 1
        public static let usage: Int32 = 64
        public static let unavailable: Int32 = 69
        public static let cannotExecute: Int32 = 126
        public static let notFound: Int32 = 127
    }

    /// `arguments` leaves out the program name.
    public static func main(_ arguments: [String]) -> Int32 {
        switch ToolCommand.parse(arguments) {
        case .failure(let error):
            printError("dead-awake: \(error.message)\n\(ToolCommand.usage)")
            return ExitCode.usage
        case .success(.help):
            print(ToolCommand.usage)
            return 0
        case let .success(.run(name, notify, command)):
            return run(command, name: name, notify: notify)
        case .success(.status(let json)):
            return ask(.status) { reply in
                guard case .status(let snapshot) = reply else { return nil }
                return json ? (try? CommandLineJSON.statusText(snapshot)) : StatusText.plain(snapshot)
            }
        case .success(.mode(let position)):
            return ask(.setMode(position)) { reply in
                guard case .status(let snapshot) = reply else { return nil }
                return StatusText.modeLine(snapshot)
            }
        case let .success(.report(name, state)):
            return ask(.report(name: name, state: state, folder: currentFolder)) { reply in
                reply == .done ? "" : nil
            }
        case .success(.hook(let agent)):
            return HookCommand.run(agent, input: FileHandle.standardInput.readDataToEndOfFile())
        }
    }

    /// Sends one request and prints what `text` makes of the reply.
    private static func ask(_ request: CommandLineRequest, text: (CommandLineReply) -> String?) -> Int32 {
        guard let connection = AppConnection.open() else {
            printError("dead-awake: " + String(localized: "Dead Awake could not be reached. Is the app installed?", bundle: Strings.bundle))
            return ExitCode.unavailable
        }
        defer { connection.close() }
        let reply: CommandLineReply?
        do {
            try connection.send(request)
            reply = try connection.receive(CommandLineReply.self)
        } catch {
            printError("dead-awake: " + String(localized: "The connection to Dead Awake failed: \(String(describing: error))", bundle: Strings.bundle))
            return ExitCode.unavailable
        }
        if case .refused(let message) = reply {
            printError("dead-awake: \(message)")
            return ExitCode.refused
        }
        guard let reply, let output = text(reply) else {
            printError("dead-awake: " + String(localized: "Dead Awake gave an answer the tool did not expect.", bundle: Strings.bundle))
            return ExitCode.refused
        }
        if !output.isEmpty {
            print(output)
        }
        return 0
    }

    /// Holds a session while `command` runs and exits as it did. The command runs even when the
    /// app cannot be reached, since the work matters more than keeping the Mac awake for it.
    private static func run(_ command: [String], name: String?, notify: Bool) -> Int32 {
        let connection = AppConnection.open()
        var holdsSession = false
        if let connection {
            let runName = name ?? RunName.of(command)
            if (try? connection.send(CommandLineRequest.beginRun(name: runName, folder: currentFolder))) != nil,
               (try? connection.receive(CommandLineReply.self)) == .done {
                holdsSession = true
            }
        }
        if !holdsSession {
            printError("dead-awake: " + String(localized: "Dead Awake could not be reached. The command runs without a session.", bundle: Strings.bundle))
        }
        let outcome = ChildProcess.run(command)
        if holdsSession, let connection {
            let code = outcome.exitCode
            if (try? connection.send(CommandLineRequest.finishRun(exitCode: code, notify: notify))) != nil {
                _ = try? connection.receive(CommandLineReply.self)
            }
        }
        connection?.close()
        switch outcome {
        case .exited(let code):
            return code
        case .signaled(let signal):
            // Dying of the same signal lets a calling shell or script see the interruption.
            Darwin.signal(signal, SIG_DFL)
            kill(getpid(), signal)
            return 128 + signal
        case .notFound:
            printError("dead-awake: " + String(localized: "\(command[0]): command not found", bundle: Strings.bundle))
            return ExitCode.notFound
        case .cannotExecute(let code):
            printError("dead-awake: \(command[0]): \(String(cString: strerror(code)))")
            return ExitCode.cannotExecute
        }
    }

    private static var currentFolder: String {
        FileManager.default.currentDirectoryPath
    }

    static func printError(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}

/// The name a run gets without `--name`: the program's file name alone. The arguments stay out,
/// because they can hold an agent's prompt, and the status can leave this Mac.
public enum RunName {
    public static func of(_ command: [String]) -> String {
        guard let program = command.first else { return "" }
        return (program as NSString).lastPathComponent
    }
}

/// How `status` reads without `--json`, in the user's language.
public enum StatusText {
    public static func plain(_ snapshot: StatusSnapshot, timeZone: TimeZone = .current) -> String {
        var lines = [modeLine(snapshot)]
        if let sleepsAt = snapshot.sleepsAt {
            let time = clock(sleepsAt, timeZone: timeZone)
            lines.append(String(localized: "Sleeps at \(time)", bundle: Strings.bundle))
        }
        let running = snapshot.sessions.filter { $0.state != .finished }
        if running.isEmpty {
            lines.append(String(localized: "No sessions are running.", bundle: Strings.bundle))
        }
        for session in running {
            var details = [String]()
            if let folder = session.folder {
                details.append((folder as NSString).abbreviatingWithTildeInPath)
            }
            let time = clock(session.startedAt, timeZone: timeZone)
            details.append(String(localized: "since \(time)", bundle: Strings.bundle))
            lines.append("\(stateName(session.state)) \(session.name) (\(details.joined(separator: ", ")))")
        }
        return lines.joined(separator: "\n")
    }

    public static func modeLine(_ snapshot: StatusSnapshot) -> String {
        let mode = modeName(snapshot.mode)
        if snapshot.paused {
            return String(localized: "Mode: \(mode), paused on battery", bundle: Strings.bundle)
        }
        if snapshot.keepingAwake {
            return String(localized: "Mode: \(mode), keeping the Mac awake", bundle: Strings.bundle)
        }
        return String(localized: "Mode: \(mode)", bundle: Strings.bundle)
    }

    private static func modeName(_ position: SwitchPosition) -> String {
        switch position {
        case .off: return String(localized: "Off", bundle: Strings.bundle)
        case .automatic: return String(localized: "Automatic", bundle: Strings.bundle)
        case .on: return String(localized: "On", bundle: Strings.bundle)
        }
    }

    private static func stateName(_ state: StatusSnapshot.State) -> String {
        switch state {
        case .working: return String(localized: "working", bundle: Strings.bundle)
        case .waiting: return String(localized: "waiting", bundle: Strings.bundle)
        case .finished: return ""
        }
    }

    private static func clock(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
