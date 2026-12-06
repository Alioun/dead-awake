import Foundation

/// The position of the main switch as the command line tool names it.
public enum SwitchPosition: String, Codable, CaseIterable {
    case off
    case automatic
    case on
}

/// What `dead-awake report` announces for a named run.
public enum ReportState: String, Codable, CaseIterable {
    case working
    case waiting
    case done
}

/// One line of JSON that the command line tool sends to the app.
public enum CommandLineRequest: Codable, Equatable {
    case status
    case setMode(SwitchPosition)
    /// Starts a session that lasts until `finishRun` or until the connection closes.
    case beginRun(name: String, folder: String?)
    case finishRun(exitCode: Int32, notify: Bool)
    case report(name: String, state: ReportState, folder: String?)
    /// An agent's hook reports one event of a session.
    case hook(HookReport)
}

/// One line of JSON that the app sends back for each request.
public enum CommandLineReply: Codable, Equatable {
    case status(StatusSnapshot)
    case done
    /// The app did not do what was asked; the text says why.
    case refused(String)
}

/// The sessions and the power state, as `dead-awake status --json` prints them.
///
/// The README documents this shape. Shortcuts and remote status read it too, so a field is only
/// ever added, and `schema` goes up when one changes meaning.
public struct StatusSnapshot: Codable, Equatable {
    public static let currentSchema = 1

    public enum Kind: String, Codable, CaseIterable {
        case agent
        case build
        case sleepAssertion
        case namedRun
    }

    public enum State: String, Codable, CaseIterable {
        case working
        case waiting
        case finished
    }

    public struct Session: Codable, Equatable {
        public var id: String
        public var kind: Kind
        public var name: String
        public var folder: String?
        public var state: State
        public var startedAt: Date
        public var changedAt: Date

        public init(id: String, kind: Kind, name: String, folder: String?, state: State, startedAt: Date, changedAt: Date) {
            self.id = id
            self.kind = kind
            self.name = name
            self.folder = folder
            self.state = state
            self.startedAt = startedAt
            self.changedAt = changedAt
        }

        private enum CodingKeys: String, CodingKey {
            case id, kind, name, folder, state, startedAt, changedAt
        }

        // Written out so `folder` appears as null instead of being left out.
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(id, forKey: .id)
            try container.encode(kind, forKey: .kind)
            try container.encode(name, forKey: .name)
            try container.encode(folder, forKey: .folder)
            try container.encode(state, forKey: .state)
            try container.encode(startedAt, forKey: .startedAt)
            try container.encode(changedAt, forKey: .changedAt)
        }
    }

    public var schema: Int
    public var mode: SwitchPosition
    /// True while Dead Awake keeps the Mac from sleeping with its lid closed.
    public var keepingAwake: Bool
    /// True while a hold waits on battery power for the charger.
    public var paused: Bool
    /// When the Mac may sleep after the work ended; nil outside that grace period.
    public var sleepsAt: Date?
    /// Running and recently finished sessions, in the order they started.
    public var sessions: [Session]

    public init(
        schema: Int = StatusSnapshot.currentSchema,
        mode: SwitchPosition,
        keepingAwake: Bool,
        paused: Bool,
        sleepsAt: Date?,
        sessions: [Session]
    ) {
        self.schema = schema
        self.mode = mode
        self.keepingAwake = keepingAwake
        self.paused = paused
        self.sleepsAt = sleepsAt
        self.sessions = sessions
    }

    private enum CodingKeys: String, CodingKey {
        case schema, mode, keepingAwake, paused, sleepsAt, sessions
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schema, forKey: .schema)
        try container.encode(mode, forKey: .mode)
        try container.encode(keepingAwake, forKey: .keepingAwake)
        try container.encode(paused, forKey: .paused)
        try container.encode(sleepsAt, forKey: .sleepsAt)
        try container.encode(sessions, forKey: .sessions)
    }
}

/// The JSON coding both ends use: ISO 8601 dates, and on the wire one object per line.
public enum CommandLineJSON {
    public static func encoder(pretty: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = pretty ? [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// The text of `status --json`.
    public static func statusText(_ snapshot: StatusSnapshot) throws -> String {
        String(decoding: try encoder(pretty: true).encode(snapshot), as: UTF8.self)
    }
}
