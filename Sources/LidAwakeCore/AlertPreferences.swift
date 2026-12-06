import Combine
import Foundation

/// Which alerts the user wants and where phone pushes go. The ntfy access token is kept in the
/// Keychain through `TokenStoring`, never here.
@MainActor
public final class AlertPreferences: ObservableObject {
    public enum Key {
        public static let agentWaiting = "alertAgentWaiting"
        public static let workDone = "alertWorkDone"
        public static let protectionStopped = "alertProtectionStopped"
        public static let agentFinished = "alertAgentFinished"
        public static let pushesEnabled = "alertPushesEnabled"
        public static let server = "alertNtfyServer"
        public static let topic = "alertNtfyTopic"
        public static let commandTopic = "alertNtfyCommandTopic"
    }

    public static let defaultServer = "https://ntfy.sh"

    @Published public var agentWaiting: Bool {
        didSet { defaults.set(agentWaiting, forKey: Key.agentWaiting) }
    }
    @Published public var workDone: Bool {
        didSet { defaults.set(workDone, forKey: Key.workDone) }
    }
    @Published public var protectionStopped: Bool {
        didSet { defaults.set(protectionStopped, forKey: Key.protectionStopped) }
    }
    @Published public var agentFinished: Bool {
        didSet { defaults.set(agentFinished, forKey: Key.agentFinished) }
    }
    /// Off until the user turns it on, so nothing reaches an ntfy server before a phone subscribed.
    @Published public private(set) var pushesEnabled: Bool {
        didSet { defaults.set(pushesEnabled, forKey: Key.pushesEnabled) }
    }
    /// The ntfy server as the user typed it.
    @Published public var server: String {
        didSet { defaults.set(server, forKey: Key.server) }
    }
    /// The topic the phone subscribes to; empty until pushes are first turned on.
    @Published public private(set) var topic: String {
        didSet { defaults.set(topic, forKey: Key.topic) }
    }
    /// The topic the push buttons send commands to and the app listens on.
    @Published public private(set) var commandTopic: String {
        didSet { defaults.set(commandTopic, forKey: Key.commandTopic) }
    }

    private let defaults: UserDefaults
    private let makeTopic: () -> String

    public init(defaults: UserDefaults = .standard, makeTopic: @escaping () -> String = AlertTopic.random) {
        self.defaults = defaults
        self.makeTopic = makeTopic
        defaults.register(defaults: [
            Key.agentWaiting: true,
            Key.workDone: true,
            Key.protectionStopped: true,
            Key.agentFinished: false,
            Key.pushesEnabled: false,
            Key.server: Self.defaultServer,
            Key.topic: "",
            Key.commandTopic: "",
        ])
        agentWaiting = defaults.bool(forKey: Key.agentWaiting)
        workDone = defaults.bool(forKey: Key.workDone)
        protectionStopped = defaults.bool(forKey: Key.protectionStopped)
        agentFinished = defaults.bool(forKey: Key.agentFinished)
        pushesEnabled = defaults.bool(forKey: Key.pushesEnabled)
        server = defaults.string(forKey: Key.server) ?? Self.defaultServer
        topic = defaults.string(forKey: Key.topic) ?? ""
        commandTopic = defaults.string(forKey: Key.commandTopic) ?? ""
    }

    /// Turns phone pushes on or off. The first time they go on, both topics are made.
    public func setPushesEnabled(_ isOn: Bool) {
        if isOn, topic.isEmpty || commandTopic.isEmpty {
            newTopics()
        }
        pushesEnabled = isOn
    }

    /// Replaces both topics, so a phone or anyone else who knew the old ones no longer gets alerts
    /// or controls the Mac. The phone has to scan the new code.
    public func newTopics() {
        topic = makeTopic()
        commandTopic = makeTopic()
    }

    /// The server as an http or https address without a trailing slash; nil when the text is not one.
    public var serverURL: URL? {
        Self.serverURL(server)
    }

    public static func serverURL(_ text: String) -> URL? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = components.host, !host.isEmpty,
              components.query == nil, components.fragment == nil
        else { return nil }
        return components.url
    }

    /// Where pushes go; nil while pushes are off or the server address is not valid.
    public var pushTarget: NtfyTarget? {
        guard pushesEnabled, let serverURL, !topic.isEmpty, !commandTopic.isEmpty else { return nil }
        return NtfyTarget(server: serverURL, topic: topic, commandTopic: commandTopic)
    }

    /// The address the QR code holds: the topic on the server, which the ntfy app and its web page
    /// both open.
    public var subscribeLink: String? {
        pushTarget.map { $0.server.appendingPathComponent($0.topic).absoluteString }
    }

    /// Whether the user wants this alert. A `run --notify` was asked for on the command line, so it
    /// always goes out.
    public func allows(_ event: AlertEvent) -> Bool {
        switch event {
        case .agentWaiting: return agentWaiting
        case .workDone: return workDone
        case .protectionStopped: return protectionStopped
        case .agentFinished: return agentFinished
        case .runFinished: return true
        }
    }
}

/// The random names of the ntfy topics. Anyone who knows a topic can read its alerts or send its
/// commands, so it is long enough that nobody guesses it.
public enum AlertTopic {
    /// 32 characters of ntfy's topic alphabet, 160 random bits.
    public static func random() -> String {
        var generator = SystemRandomNumberGenerator()
        return make(bytes: (0..<20).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    /// The bytes in lowercase base32, five bits per character.
    public static func make(bytes: [UInt8]) -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567")
        var result = ""
        var buffer = 0
        var bits = 0
        for byte in bytes {
            buffer = (buffer << 8) | Int(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                result.append(alphabet[(buffer >> bits) & 31])
            }
        }
        if bits > 0 {
            result.append(alphabet[(buffer << (5 - bits)) & 31])
        }
        return result
    }
}
