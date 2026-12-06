import Foundation
import LidAwakeShared

/// The command each of Dead Awake's hooks runs, and how Dead Awake finds its own hooks again.
public enum AgentHookCommand {
    /// Runs the bundled tool, and does nothing once the app is gone, so a deleted app never makes a
    /// hook fail.
    public static func command(tool: String, agent: HookAgent) -> String {
        let quoted = ToolApprovalScript.quote(tool)
        return "[ ! -x \(quoted) ] || \(quoted) hook \(agent.rawValue)"
    }

    /// True for a hook of Dead Awake's for `agent`, from this copy of the app or from one that moved.
    public static func isOurs(_ command: String, agent: HookAgent) -> Bool {
        command.hasSuffix("/dead-awake' hook \(agent.rawValue)")
    }
}

/// Whether an agent's settings run Dead Awake's hooks.
public enum AgentHookStatus: Equatable {
    case notConnected
    case connected
    /// Some of Dead Awake's hooks are there, but not all, or they run another copy of the app.
    case outdated
}

public enum AgentHookError: Error, Equatable {
    case notJSON(path: String)
    /// The file sets hooks in a form Dead Awake cannot add to without rewriting the user's own.
    case cannotAdd(path: String)
    case cannotRead(path: String)
    case cannotWrite(path: String)

    public var message: String {
        switch self {
        case .notJSON(let path):
            return String(localized: "\(Self.shown(path)) is not valid JSON.")
        case .cannotAdd(let path):
            return String(localized: "\(Self.shown(path)) sets hooks in a form Dead Awake cannot add to.")
        case .cannotRead(let path):
            return String(localized: "Dead Awake could not read \(Self.shown(path)).")
        case .cannotWrite(let path):
            return String(localized: "Dead Awake could not write \(Self.shown(path)).")
        }
    }

    private static func shown(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}

/// Dead Awake's hooks in a JSON file of the shape Claude Code's `settings.json` and Codex's
/// `hooks.json` share: `hooks`, then a list of matcher groups per event, each with its handlers.
public enum JSONHookSettings {
    public static func status(_ root: OrderedJSON, agent: HookAgent, command: String) -> AgentHookStatus {
        let ours = handlers(in: root).filter { AgentHookCommand.isOurs($0.command, agent: agent) }
        guard !ours.isEmpty else { return .notConnected }
        let wanted = HookEvents.events(for: agent)
        guard ours.count == wanted.count else { return .outdated }
        for event in wanted {
            let match = ours.contains { handler in
                handler.event == event.name && handler.matcher == event.matcher
                    && handler.handler == self.handler(command: command, event: event)
            }
            if !match { return .outdated }
        }
        return .connected
    }

    /// Adds Dead Awake's hooks for `agent` after the user's own, and replaces older ones of its own.
    /// A file already connected comes back unchanged.
    public static func connect(_ root: OrderedJSON, agent: HookAgent, command: String) throws -> OrderedJSON {
        guard case .object = root else { throw ShapeError() }
        if status(root, agent: agent, command: command) == .connected { return root }
        guard case .object(var members) = try disconnect(root, agent: agent) else { throw ShapeError() }
        var hooks: [(key: String, value: OrderedJSON)] = []
        if let index = members.lastIndex(where: { $0.key == "hooks" }) {
            guard case .object(let existing) = members[index].value else { throw ShapeError() }
            hooks = existing
        }
        for event in HookEvents.events(for: agent) {
            var group: [(key: String, value: OrderedJSON)] = []
            if let matcher = event.matcher {
                group.append(("matcher", .string(matcher)))
            }
            group.append(("hooks", .array([handler(command: command, event: event)])))
            if let index = hooks.lastIndex(where: { $0.key == event.name }) {
                guard case .array(var groups) = hooks[index].value else { throw ShapeError() }
                groups.append(.object(group))
                hooks[index].value = .array(groups)
            } else {
                hooks.append((event.name, .array([.object(group)])))
            }
        }
        if let index = members.lastIndex(where: { $0.key == "hooks" }) {
            members[index].value = .object(hooks)
        } else {
            members.append(("hooks", .object(hooks)))
        }
        return .object(members)
    }

    /// Removes Dead Awake's hooks for `agent`, and any group, event or `hooks` key that held only them.
    public static func disconnect(_ root: OrderedJSON, agent: HookAgent) throws -> OrderedJSON {
        guard case .object(var members) = root else { throw ShapeError() }
        guard let hooksIndex = members.lastIndex(where: { $0.key == "hooks" }),
              case .object(let events) = members[hooksIndex].value else { return root }
        var keptEvents: [(key: String, value: OrderedJSON)] = []
        for event in events {
            guard case .array(let groups) = event.value else {
                keptEvents.append(event)
                continue
            }
            var keptGroups: [OrderedJSON] = []
            for group in groups {
                guard case .object(var fields) = group,
                      let index = fields.lastIndex(where: { $0.key == "hooks" }),
                      case .array(let handlers) = fields[index].value else {
                    keptGroups.append(group)
                    continue
                }
                let kept = handlers.filter { handler in
                    !(handler["command"]?.stringValue.map { AgentHookCommand.isOurs($0, agent: agent) } ?? false)
                }
                if kept.count == handlers.count {
                    keptGroups.append(group)
                } else if !kept.isEmpty {
                    fields[index].value = .array(kept)
                    keptGroups.append(.object(fields))
                }
            }
            if !keptGroups.isEmpty || groups.isEmpty {
                keptEvents.append((event.key, .array(keptGroups)))
            }
        }
        if keptEvents.isEmpty && !events.isEmpty {
            members.remove(at: hooksIndex)
        } else {
            members[hooksIndex].value = .object(keptEvents)
        }
        return .object(members)
    }

    /// The root is not an object, or `hooks` or an event in it has a shape Dead Awake cannot add to.
    struct ShapeError: Error {}

    static func handler(command: String, event: HookEvent) -> OrderedJSON {
        .object([
            ("type", .string("command")),
            ("command", .string(command)),
            ("timeout", .number(String(event.timeout))),
        ])
    }

    private struct FoundHandler {
        let event: String
        let matcher: String?
        let command: String
        let handler: OrderedJSON
    }

    private static func handlers(in root: OrderedJSON) -> [FoundHandler] {
        guard case .object(let events)? = root["hooks"] else { return [] }
        var found: [FoundHandler] = []
        for event in events {
            for group in event.value.arrayValue ?? [] {
                for handler in group["hooks"]?.arrayValue ?? [] {
                    guard let command = handler["command"]?.stringValue else { continue }
                    found.append(FoundHandler(event: event.key, matcher: group["matcher"]?.stringValue, command: command, handler: handler))
                }
            }
        }
        return found
    }
}

/// Dead Awake's hooks in Codex's `config.toml`: one block of `[[hooks.<Event>]]` tables at the end
/// of the file, between two comment lines that mark it as Dead Awake's. Codex appends tables of its
/// own, such as the `[hooks.state]` records of approved hooks, and they can land inside the block;
/// they stay in the file and never count as Dead Awake's.
public enum CodexTOMLHooks {
    static let begin = "# Dead Awake hooks begin. Disconnect in Dead Awake removes this block."
    static let end = "# Dead Awake hooks end."

    public static func block(command: String) -> String {
        var lines = [begin]
        for event in HookEvents.events(for: .codex) {
            lines.append("[[hooks.\(event.name)]]")
            if let matcher = event.matcher {
                lines.append("matcher = \(quoted(matcher))")
            }
            lines.append("[[hooks.\(event.name).hooks]]")
            lines.append("type = \"command\"")
            lines.append("command = \(quoted(command))")
            lines.append("timeout = \(event.timeout)")
            lines.append("")
        }
        lines[lines.count - 1] = end
        return lines.joined(separator: "\n")
    }

    public static func status(_ text: String, command: String) -> AgentHookStatus {
        let all = lines(text)
        guard let range = blockRange(in: all) else {
            return text.contains(begin) ? .outdated : .notConnected
        }
        let found = split(all[range]).ours.filter { !$0.isEmpty }
        return found == lines(block(command: command)).filter { !$0.isEmpty } ? .connected : .outdated
    }

    /// The block's lines in Dead Awake's tables and in anyone else's, each in file order.
    private static func split(_ block: ArraySlice<String>) -> (ours: [String], foreign: [String]) {
        let events = Set(HookEvents.events(for: .codex).map(\.name))
        var ours: [String] = []
        var foreign: [String] = []
        var inOurs = true
        for line in block {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if line == begin || line == end {
                inOurs = true
            } else if trimmed.hasPrefix("[") {
                let name = trimmed.drop { $0 == "[" }.prefix { $0 != "]" }.trimmingCharacters(in: .whitespaces)
                let event = name.hasPrefix("hooks.") ? String(name.dropFirst("hooks.".count)) : ""
                let eventName = event.hasSuffix(".hooks") ? String(event.dropLast(".hooks".count)) : event
                inOurs = trimmed.hasPrefix("[[") && events.contains(eventName)
            }
            if inOurs {
                ours.append(line)
            } else {
                foreign.append(line)
            }
        }
        while foreign.last?.isEmpty == true { foreign.removeLast() }
        return (ours, foreign)
    }

    /// Puts the block at the end of the file, in place of an older one. A file already connected
    /// comes back unchanged.
    public static func connect(_ text: String, command: String) throws -> String {
        if status(text, command: command) == .connected { return text }
        var rest = try disconnect(text)
        guard !definesHooksStatically(rest) else { throw JSONHookSettings.ShapeError() }
        if !rest.isEmpty {
            if !rest.hasSuffix("\n") { rest += "\n" }
            if !rest.hasSuffix("\n\n") { rest += "\n" }
        }
        return rest + block(command: command) + "\n"
    }

    /// Removes the block and the blank line Connect put before it. Tables of others inside the block
    /// stay where the block was.
    public static func disconnect(_ text: String) throws -> String {
        var all = lines(text)
        guard let range = blockRange(in: all) else {
            if text.contains(begin) { throw JSONHookSettings.ShapeError() }
            return text
        }
        let foreign = split(all[range]).foreign
        var lower = range.lowerBound
        if lower > 0, all[lower - 1].isEmpty, foreign.isEmpty { lower -= 1 }
        var upper = range.upperBound
        // The newline that ended the block's last line goes with it.
        if upper < all.count, all[upper].isEmpty, upper == all.count - 1 { upper += 1 }
        all.replaceSubrange(lower..<upper, with: foreign + (foreign.isEmpty || upper == all.count ? [] : [""]))
        if all.isEmpty { return "" }
        var result = all.joined(separator: "\n")
        if text.hasSuffix("\n"), !result.hasSuffix("\n") { result += "\n" }
        return result
    }

    private static func lines(_ text: String) -> [String] {
        text.components(separatedBy: "\n")
    }

    private static func blockRange(in lines: [String]) -> Range<Int>? {
        guard let start = lines.firstIndex(of: begin),
              let stop = lines[start...].firstIndex(of: end) else { return nil }
        return start..<(stop + 1)
    }

    /// True when the file, outside Dead Awake's block, holds hooks of the user's own. Their
    /// `[hooks.state]` records of approved hooks are no hooks.
    static func definesOwnHooks(_ text: String) throws -> Bool {
        let rest = try disconnect(text)
        let hasTable = lines(rest).contains { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("[") else { return false }
            let name = line.drop { $0 == "[" }.prefix { $0 != "]" }.trimmingCharacters(in: .whitespaces)
            return (name == "hooks" || name.hasPrefix("hooks.")) && !name.hasPrefix("hooks.state")
        }
        return hasTable || definesHooksStatically(rest)
    }

    /// True when the file gives `hooks` or one of Dead Awake's events as a plain value or a single
    /// table, which a `[[hooks.<Event>]]` table cannot extend.
    static func definesHooksStatically(_ text: String) -> Bool {
        let events = Set(HookEvents.events(for: .codex).map(\.name))
        var table = ""
        for raw in lines(text) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[[") {
                table = String(line.dropFirst(2).prefix { $0 != "]" }).trimmingCharacters(in: .whitespaces)
                continue
            }
            if line.hasPrefix("[") {
                table = String(line.dropFirst().prefix { $0 != "]" }).trimmingCharacters(in: .whitespaces)
                if table.hasPrefix("hooks."), events.contains(String(table.dropFirst("hooks.".count))) { return true }
                continue
            }
            guard let equals = line.firstIndex(of: "="), !line.hasPrefix("#") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\"", with: "")
            let path = table.isEmpty ? key : table + "." + key
            if path == "hooks" { return true }
            if path.hasPrefix("hooks."), events.contains(String(path.dropFirst("hooks.".count))) { return true }
        }
        return false
    }

    static func quoted(_ text: String) -> String {
        var output = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": output += "\\\""
            case "\\": output += "\\\\"
            case "\n": output += "\\n"
            case "\t": output += "\\t"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    output += String(format: "\\u%04X", scalar.value)
                } else {
                    output.unicodeScalars.append(scalar)
                }
            }
        }
        return output + "\""
    }
}

/// Reads and writes the agents' settings files. A file that is a link, as in a dotfiles folder,
/// stays a link: the file it points to changes.
public struct AgentHookFiles {
    public let home: String
    /// Claude Code's folder: `CLAUDE_CONFIG_DIR` when it is set, else `~/.claude`.
    public let claudeFolder: String
    /// Codex's folder: `CODEX_HOME` when it is set, else `~/.codex`.
    public let codexFolder: String

    public init(home: String = NSHomeDirectory(), environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.home = home
        claudeFolder = Self.folder(environment["CLAUDE_CONFIG_DIR"], home: home) ?? home + "/.claude"
        codexFolder = Self.folder(environment["CODEX_HOME"], home: home) ?? home + "/.codex"
    }

    public var claudeSettings: String { claudeFolder + "/settings.json" }
    public var codexHooks: String { codexFolder + "/hooks.json" }
    public var codexConfig: String { codexFolder + "/config.toml" }

    /// An absolute folder from the variable, with a leading `~` read as the home folder.
    private static func folder(_ value: String?, home: String) -> String? {
        guard var value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        if value == "~" || value.hasPrefix("~/") {
            value = home + value.dropFirst()
        }
        guard value.hasPrefix("/") else { return nil }
        while value.count > 1, value.hasSuffix("/") {
            value.removeLast()
        }
        return value
    }

    public func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    /// The file's text; nil when there is no file.
    public func read(_ path: String) throws -> String? {
        guard exists(path) else { return nil }
        guard let data = FileManager.default.contents(atPath: path),
              let text = String(data: data, encoding: .utf8) else { throw AgentHookError.cannotRead(path: path) }
        return text
    }

    public func write(_ text: String, to path: String) throws {
        let target = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        let manager = FileManager.default
        let permissions = (try? manager.attributesOfItem(atPath: target.path))?[.posixPermissions]
        do {
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: target, options: .atomic)
            if let permissions {
                try manager.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path)
            }
        } catch {
            throw AgentHookError.cannotWrite(path: path)
        }
    }
}

/// Connects and disconnects each agent's hooks, and knows whether they are connected.
public struct AgentHookInstaller {
    public let files: AgentHookFiles
    /// The `dead-awake` tool the hooks run.
    public let tool: String

    public init(files: AgentHookFiles = AgentHookFiles(), tool: String) {
        self.files = files
        self.tool = tool
    }

    public func status(_ agent: HookAgent) throws -> AgentHookStatus {
        let command = AgentHookCommand.command(tool: tool, agent: agent)
        switch agent {
        case .claudeCode:
            return try jsonStatus(files.claudeSettings, agent: agent, command: command)
        case .codex:
            let toml = try files.read(files.codexConfig) ?? ""
            let tomlStatus = CodexTOMLHooks.status(toml, command: command)
            if try codexUsesConfig(toml) { return tomlStatus }
            // The hooks belong in hooks.json; a block left in config.toml needs moving.
            let jsonStatus = try jsonStatus(files.codexHooks, agent: agent, command: command)
            return tomlStatus == .notConnected ? jsonStatus : .outdated
        }
    }

    /// Codex warns when one folder holds hooks in both files, so the hooks go into hooks.json unless
    /// the user keeps hooks of their own in config.toml and has no hooks.json.
    private func codexUsesConfig(_ toml: String) throws -> Bool {
        guard !files.exists(files.codexHooks) else { return false }
        return (try? CodexTOMLHooks.definesOwnHooks(toml)) ?? true
    }

    public func connect(_ agent: HookAgent) throws {
        let command = AgentHookCommand.command(tool: tool, agent: agent)
        switch agent {
        case .claudeCode:
            try connectJSON(files.claudeSettings, agent: agent, command: command)
        case .codex:
            if try codexUsesConfig(try files.read(files.codexConfig) ?? "") {
                try change(files.codexConfig, create: true) { try CodexTOMLHooks.connect($0, command: command) }
            } else {
                try connectJSON(files.codexHooks, agent: agent, command: command)
                try change(files.codexConfig) { try CodexTOMLHooks.disconnect($0) }
            }
        }
    }

    public func disconnect(_ agent: HookAgent) throws {
        switch agent {
        case .claudeCode:
            try changeJSON(files.claudeSettings) { try JSONHookSettings.disconnect($0, agent: agent) }
        case .codex:
            try changeJSON(files.codexHooks) { try JSONHookSettings.disconnect($0, agent: agent) }
            try change(files.codexConfig) { try CodexTOMLHooks.disconnect($0) }
        }
    }

    private func jsonStatus(_ path: String, agent: HookAgent, command: String) throws -> AgentHookStatus {
        guard let text = try files.read(path) else { return .notConnected }
        return JSONHookSettings.status(try parse(text, path: path), agent: agent, command: command)
    }

    private func connectJSON(_ path: String, agent: HookAgent, command: String) throws {
        try changeJSON(path, create: true) { try JSONHookSettings.connect($0, agent: agent, command: command) }
    }

    /// Writes the file only when its value changes, so a repeated Connect or Disconnect leaves it be.
    private func changeJSON(_ path: String, create: Bool = false, _ body: (OrderedJSON) throws -> OrderedJSON) throws {
        guard let text = try files.read(path) ?? (create ? "" : nil) else { return }
        let before = try parse(text, path: path)
        let after: OrderedJSON
        do { after = try body(before) } catch is JSONHookSettings.ShapeError { throw AgentHookError.cannotAdd(path: path) }
        guard after != before else { return }
        try files.write(after.text() + "\n", to: path)
    }

    private func change(_ path: String, create: Bool = false, _ body: (String) throws -> String) throws {
        guard let text = try files.read(path) ?? (create ? "" : nil) else { return }
        let after: String
        do { after = try body(text) } catch is JSONHookSettings.ShapeError { throw AgentHookError.cannotAdd(path: path) }
        guard after != text else { return }
        try files.write(after, to: path)
    }

    private func parse(_ text: String, path: String) throws -> OrderedJSON {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .object([]) }
        do { return try OrderedJSON.parse(text) } catch { throw AgentHookError.notJSON(path: path) }
    }
}

/// The Agents pane's model: each agent's state, kept current while the Settings window is open.
@MainActor
public final class AgentHooks: ObservableObject {
    public enum State: Equatable {
        case notConnected
        case connected
        case outdated
        case failed(String)
    }

    @Published public private(set) var states: [HookAgent: State] = [:]
    private let installer: AgentHookInstaller?

    public init(installer: AgentHookInstaller) {
        self.installer = installer
    }

    /// Made-up states and no files, for `--render-window`.
    public init(fixed: [HookAgent: State]) {
        installer = nil
        states = fixed
    }

    public func state(_ agent: HookAgent) -> State {
        states[agent] ?? .notConnected
    }

    public func refresh() {
        guard let installer else { return }
        var next: [HookAgent: State] = [:]
        for agent in HookAgent.allCases {
            next[agent] = Self.state { try installer.status(agent) }
        }
        if next != states { states = next }
    }

    public func connect(_ agent: HookAgent) {
        perform(agent) { try $0.connect(agent) }
    }

    public func disconnect(_ agent: HookAgent) {
        perform(agent) { try $0.disconnect(agent) }
    }

    private func perform(_ agent: HookAgent, _ change: (AgentHookInstaller) throws -> Void) {
        guard let installer else { return }
        do {
            try change(installer)
            states[agent] = Self.state { try installer.status(agent) }
        } catch {
            states[agent] = .failed(Self.message(error))
        }
    }

    private static func state(_ read: () throws -> AgentHookStatus) -> State {
        do {
            switch try read() {
            case .notConnected: return .notConnected
            case .connected: return .connected
            case .outdated: return .outdated
            }
        } catch {
            return .failed(message(error))
        }
    }

    private static func message(_ error: Error) -> String {
        (error as? AgentHookError)?.message ?? error.localizedDescription
    }
}
