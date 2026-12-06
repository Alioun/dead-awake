import Foundation
import LidAwakeShared

/// One hold of the Mac: what kept it awake, the battery and its temperature over time, and how the
/// hold ended. The run report keeps the holds during which the lid was closed.
public struct RunRecord: Identifiable, Equatable {
    /// A session that kept the Mac awake, with the stretches it worked or waited during the run.
    public struct Lane: Identifiable, Equatable {
        public let id: String
        public let kind: WorkSession.Kind
        public var name: String
        /// The last part of the project folder, when it is known.
        public var project: String?
        public var segments: [Segment]

        public init(id: String, kind: WorkSession.Kind, name: String, project: String?, segments: [Segment]) {
            self.id = id
            self.kind = kind
            self.name = name
            self.project = project
            self.segments = segments
        }
    }

    public struct Segment: Equatable {
        public enum State: String, Codable {
            case working
            case waiting
        }

        public let state: State
        public let start: Date
        /// Nil while the stretch goes on.
        public var end: Date?

        public init(state: State, start: Date, end: Date? = nil) {
            self.state = state
            self.start = start
            self.end = end
        }
    }

    /// A reading of the battery and its temperature; a value that could not be read is nil.
    public struct Sample: Equatable, Codable {
        public let time: Date
        public let batteryPercent: Int?
        public let celsius: Double?
        /// True on battery, false on power, nil when the source is unknown.
        public let onBattery: Bool?

        public init(time: Date, batteryPercent: Int?, celsius: Double?, onBattery: Bool?) {
            self.time = time
            self.batteryPercent = batteryPercent
            self.celsius = celsius
            self.onBattery = onBattery
        }
    }

    public struct LidChange: Equatable, Codable {
        public let time: Date
        public let closed: Bool

        public init(time: Date, closed: Bool) {
            self.time = time
            self.closed = closed
        }
    }

    /// The hottest sample, kept apart so thinning the samples never loses it.
    public struct Peak: Equatable, Codable {
        public let time: Date
        public let celsius: Double

        public init(time: Date, celsius: Double) {
            self.time = time
            self.celsius = celsius
        }
    }

    public let id: UUID
    public let mode: MainSwitch
    public let startedAt: Date
    /// When the run ended; nil while it runs.
    public var endedAt: Date?
    /// Why the run ended. Nil for a run that ended because the app quit or stopped before the hold
    /// ended, and while it runs.
    public var stop: RunStop?
    /// Lid changes in time order. A run that starts with the lid closed starts with a closing.
    public var lid: [LidChange]
    public var lanes: [Lane]
    public var samples: [Sample]
    public var peak: Peak?
    /// What the app recorded during the run, in time order.
    public var events: [ActivityEntry]

    public init(
        id: UUID = UUID(),
        mode: MainSwitch,
        startedAt: Date,
        endedAt: Date? = nil,
        stop: RunStop? = nil,
        lid: [LidChange] = [],
        lanes: [Lane] = [],
        samples: [Sample] = [],
        peak: Peak? = nil,
        events: [ActivityEntry] = []
    ) {
        self.id = id
        self.mode = mode
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.stop = stop
        self.lid = lid
        self.lanes = lanes
        self.samples = samples
        self.peak = peak
        self.events = events
    }

    public var isRunning: Bool { endedAt == nil }

    /// The first time the lid closed during the run.
    public var lidClosedAt: Date? {
        lid.first(where: \.closed)?.time
    }

    /// True when the lid was closed when the run ended, so the Mac went to sleep then.
    public var lidClosedAtEnd: Bool {
        lid.last?.closed ?? false
    }
}

// MARK: - Coding

extension RunRecord: Codable {
    private enum Key: String, CodingKey {
        case id, mode, started, ended, stop, lid, lanes, samples, peak, events
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        id = try container.decode(UUID.self, forKey: .id)
        guard let mode = MainSwitch(rawValue: try container.decode(String.self, forKey: .mode)) else {
            throw DecodingError.dataCorruptedError(forKey: .mode, in: container, debugDescription: "Unknown switch position")
        }
        self.mode = mode
        startedAt = try container.decode(Date.self, forKey: .started)
        endedAt = try container.decodeIfPresent(Date.self, forKey: .ended)
        // The stop is stored as the event that reported it, so it reads like any other event.
        if let stored = try container.decodeIfPresent(StoredEntry.self, forKey: .stop),
           let entry = stored.entry,
           case .modeOff(let mode, let reason) = entry.event {
            stop = RunStop(mode: mode, reason: reason, time: entry.time)
        } else {
            stop = nil
        }
        lid = try container.decodeIfPresent([LidChange].self, forKey: .lid) ?? []
        lanes = try container.decodeIfPresent([Lane].self, forKey: .lanes) ?? []
        samples = try container.decodeIfPresent([Sample].self, forKey: .samples) ?? []
        peak = try container.decodeIfPresent(Peak.self, forKey: .peak)
        events = (try container.decodeIfPresent([StoredEntry].self, forKey: .events) ?? []).compactMap(\.entry)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        try container.encode(id, forKey: .id)
        try container.encode(mode.rawValue, forKey: .mode)
        try container.encode(startedAt, forKey: .started)
        try container.encodeIfPresent(endedAt, forKey: .ended)
        if let stop {
            try container.encode(StoredEntry(ActivityEntry(time: stop.time, event: .modeOff(stop.mode, stop.reason))), forKey: .stop)
        }
        try container.encode(lid, forKey: .lid)
        try container.encode(lanes, forKey: .lanes)
        try container.encode(samples, forKey: .samples)
        try container.encodeIfPresent(peak, forKey: .peak)
        try container.encode(events.map(StoredEntry.init), forKey: .events)
    }
}

extension RunRecord.Lane: Codable {
    private enum Key: String, CodingKey {
        case id, kind, name, project, segments
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        id = try container.decode(String.self, forKey: .id)
        // A kind added by a newer version reads as the most general one.
        kind = WorkSession.Kind(rawValue: try container.decode(String.self, forKey: .kind)) ?? .sleepAssertion
        name = try container.decode(String.self, forKey: .name)
        project = try container.decodeIfPresent(String.self, forKey: .project)
        segments = try container.decode([RunRecord.Segment].self, forKey: .segments)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind.rawValue, forKey: .kind)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(project, forKey: .project)
        try container.encode(segments, forKey: .segments)
    }
}

extension RunRecord.Segment: Codable {}
