import Foundation
import LidAwakeShared

/// One invocation of `dead-awake`, parsed from its arguments.
public enum ToolCommand: Equatable {
    /// `run [--notify] [--name NAME] -- <command…>`
    case run(name: String?, notify: Bool, command: [String])
    /// `status [--json]`
    case status(json: Bool)
    /// `mode off|auto|on`
    case mode(SwitchPosition)
    /// `report <name> working|waiting|done`
    case report(name: String, state: ReportState)
    /// `hook claude-code|codex`, run by an agent's hook with the event on stdin.
    case hook(HookAgent)
    case help

    public struct UsageError: Error, Equatable {
        public let message: String
    }

    public static let usage = """
    usage: dead-awake run [--notify] [--name NAME] -- <command> [arguments…]
           dead-awake status [--json]
           dead-awake mode off|auto|on
           dead-awake report <name> working|waiting|done
           dead-awake hook claude-code|codex
    """

    /// `arguments` leaves out the program name.
    public static func parse(_ arguments: [String]) -> Result<ToolCommand, UsageError> {
        guard let verb = arguments.first else { return .success(.help) }
        let rest = Array(arguments.dropFirst())
        switch verb {
        case "help", "-h", "--help":
            return .success(.help)
        case "run":
            return parseRun(rest)
        case "status":
            switch rest {
            case []: return .success(.status(json: false))
            case ["--json"]: return .success(.status(json: true))
            default: return failure(String(localized: "status takes only --json", bundle: Strings.bundle))
            }
        case "mode":
            guard rest.count == 1, let position = position(rest[0]) else {
                return failure(String(localized: "mode takes one of off, auto or on", bundle: Strings.bundle))
            }
            return .success(.mode(position))
        case "report":
            guard rest.count == 2 else { return failure(String(localized: "report takes a name and working, waiting or done", bundle: Strings.bundle)) }
            guard !rest[0].trimmingCharacters(in: .whitespaces).isEmpty else {
                return failure(String(localized: "report needs a name", bundle: Strings.bundle))
            }
            guard let state = ReportState(rawValue: rest[1]) else {
                return failure(String(localized: "report takes working, waiting or done, not \(rest[1])", bundle: Strings.bundle))
            }
            return .success(.report(name: rest[0], state: state))
        case "hook":
            guard rest.count == 1, let agent = HookAgent(rawValue: rest[0]) else {
                return failure(String(localized: "hook takes claude-code or codex", bundle: Strings.bundle))
            }
            return .success(.hook(agent))
        default:
            return failure(String(localized: "unknown command \(verb)", bundle: Strings.bundle))
        }
    }

    private static func parseRun(_ arguments: [String]) -> Result<ToolCommand, UsageError> {
        var notify = false
        var name: String?
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--" {
                index += 1
                break
            } else if argument == "--notify" {
                notify = true
            } else if argument == "--name" {
                guard index + 1 < arguments.count else { return failure(String(localized: "--name needs a value", bundle: Strings.bundle)) }
                index += 1
                name = arguments[index]
            } else if argument.hasPrefix("--name=") {
                name = String(argument.dropFirst("--name=".count))
            } else if argument.hasPrefix("-") {
                return failure(String(localized: "unknown option \(argument) for run. Put the command after --.", bundle: Strings.bundle))
            } else {
                break
            }
            index += 1
        }
        if let name, name.trimmingCharacters(in: .whitespaces).isEmpty {
            return failure(String(localized: "--name needs a value", bundle: Strings.bundle))
        }
        let command = Array(arguments[index...])
        guard !command.isEmpty else { return failure(String(localized: "run needs a command after --", bundle: Strings.bundle)) }
        return .success(.run(name: name, notify: notify, command: command))
    }

    private static func position(_ word: String) -> SwitchPosition? {
        switch word {
        case "off": return .off
        case "auto", "automatic": return .automatic
        case "on": return .on
        default: return nil
        }
    }

    private static func failure(_ message: String) -> Result<ToolCommand, UsageError> {
        .failure(UsageError(message: message))
    }
}
