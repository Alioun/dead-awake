import Foundation
import Security

/// The ntfy server and the two topics: the phone subscribes to `topic`, and the push buttons send
/// commands to `commandTopic`, which the app listens on over an outgoing connection.
public struct NtfyTarget: Equatable {
    public let server: URL
    public let topic: String
    public let commandTopic: String

    public init(server: URL, topic: String, commandTopic: String) {
        self.server = server
        self.topic = topic
        self.commandTopic = commandTopic
    }
}

/// One push, in the JSON ntfy takes when it is posted to the server's root.
public struct NtfyPush: Equatable, Encodable {
    /// An `http` action: the ntfy app sends `body` to the command topic when its button is tapped.
    public struct Action: Equatable, Encodable {
        public let action = "http"
        public let label: String
        public let url: String
        public let method = "POST"
        public let body: String
        public let headers: [String: String]?
        /// The push goes away once a button is tapped.
        public let clear = true

        private enum CodingKeys: String, CodingKey {
            case action, label, url, method, body, headers, clear
        }
    }

    public let topic: String
    public let title: String
    public let message: String
    /// ntfy's 4, high; nil for the default.
    public let priority: Int?
    public let actions: [Action]?

    /// The token goes into the buttons too, so a server that needs it accepts the commands. It only
    /// travels to the same server that already holds it.
    public init(_ alert: AlertMessage, title: String, target: NtfyTarget, token: String?) {
        topic = target.topic
        self.title = title
        message = [alert.headline, alert.detail].compactMap { $0 }.joined(separator: "\n")
        priority = alert.isUrgent ? 4 : nil
        guard alert.offersChoices else {
            actions = nil
            return
        }
        let url = target.server.appendingPathComponent(target.commandTopic).absoluteString
        let headers = token.map { ["Authorization": "Bearer \($0)"] }
        actions = [AlertCommand.keepAwake, .sleepNow].map {
            Action(label: $0.label, url: url, body: $0.rawValue, headers: headers)
        }
    }
}

public protocol NtfyPublishing {
    func publish(_ push: NtfyPush, to server: URL, token: String?) async throws
}

public struct NtfyError: LocalizedError, Equatable {
    public let statusCode: Int

    public var errorDescription: String? {
        "The ntfy server answered \(statusCode)."
    }
}

public struct URLSessionNtfyClient: NtfyPublishing {
    private let session: URLSession

    public init(session: URLSession = URLSession(configuration: .ephemeral)) {
        self.session = session
    }

    public func publish(_ push: NtfyPush, to server: URL, token: String?) async throws {
        var request = URLRequest(url: server, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(push)
        let (_, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw NtfyError(statusCode: status) }
    }
}

/// Reads the lines of ntfy's JSON stream, one event per line.
public enum NtfyStream {
    /// A command older than this was sent while the Mac slept or was offline, and is dropped, so a
    /// Sleep now from before a wake does not put the Mac back to sleep.
    public static let freshSeconds: TimeInterval = 120

    public struct Message: Equatable {
        public let id: String
        public let time: Date
        public let text: String
    }

    /// The address that streams the topic's new messages, after the one with id `since` when given.
    public static func subscribeURL(server: URL, topic: String, since: String?) -> URL {
        let url = server.appendingPathComponent(topic).appendingPathComponent("json")
        guard let since, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.queryItems = [URLQueryItem(name: "since", value: since)]
        return components.url ?? url
    }

    /// The message in a line; nil for keepalives, the open event and anything that is not JSON.
    public static func message(fromLine line: String) -> Message? {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["event"] as? String == "message",
              let id = object["id"] as? String,
              let time = object["time"] as? Double
        else { return nil }
        return Message(id: id, time: Date(timeIntervalSince1970: time), text: object["message"] as? String ?? "")
    }

    /// The command a message carries, when it is one and was sent within `freshSeconds` of `now`.
    public static func command(in message: Message, now: Date) -> AlertCommand? {
        guard abs(now.timeIntervalSince(message.time)) <= freshSeconds else { return nil }
        return AlertCommand(text: message.text)
    }
}

@MainActor
public protocol NtfyCommandListening: AnyObject {
    /// Listens on `topic` until `stop`, reconnecting after errors, and calls `onCommand` on the main
    /// actor for each fresh command.
    func start(server: URL, topic: String, token: String?, onCommand: @escaping (AlertCommand) -> Void)
    func stop()
}

/// Keeps one outgoing connection to the command topic open; Dead Awake opens no port.
@MainActor
public final class URLSessionNtfyListener: NtfyCommandListening {
    private let session: URLSession
    private var task: Task<Void, Never>?

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        // ntfy sends a keepalive every 45 seconds; a quieter connection is gone.
        configuration.timeoutIntervalForRequest = 90
        configuration.timeoutIntervalForResource = .greatestFiniteMagnitude
        session = URLSession(configuration: configuration)
    }

    public func start(server: URL, topic: String, token: String?, onCommand: @escaping (AlertCommand) -> Void) {
        stop()
        let session = self.session
        task = Task {
            var since: String?
            var delay: UInt64 = 2
            while !Task.isCancelled {
                do {
                    var request = URLRequest(url: NtfyStream.subscribeURL(server: server, topic: topic, since: since))
                    if let token {
                        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                    }
                    let (bytes, response) = try await session.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else { throw NtfyError(statusCode: status) }
                    delay = 2
                    for try await line in bytes.lines {
                        guard let message = NtfyStream.message(fromLine: line) else { continue }
                        since = message.id
                        if let command = NtfyStream.command(in: message, now: Date()) {
                            onCommand(command)
                        }
                    }
                } catch {
                    if Task.isCancelled { return }
                }
                try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
                delay = min(delay * 2, 60)
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
    }
}

/// The access token for a self-hosted ntfy server.
@MainActor
public protocol TokenStoring: AnyObject {
    func read() -> String?
    /// Stores `token`, or removes the stored one when it is nil.
    func write(_ token: String?)
}

/// Keeps the token as a generic password in the login Keychain.
@MainActor
public final class KeychainTokenStore: TokenStoring {
    private let service: String
    private let account = "ntfy"

    public init(service: String = "Dead Awake ntfy access token") {
        self.service = service
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func read() -> String? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty
        else { return nil }
        return token
    }

    public func write(_ token: String?) {
        guard let token, let data = token.data(using: .utf8) else {
            SecItemDelete(query as CFDictionary)
            return
        }
        let update = [kSecValueData as String: data]
        if SecItemUpdate(query as CFDictionary, update as CFDictionary) == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(item as CFDictionary, nil)
        }
    }
}
