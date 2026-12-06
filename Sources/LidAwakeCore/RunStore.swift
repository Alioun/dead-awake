import Foundation

/// Keeps the finished runs in one file and the running one in another, both private to the user.
/// The running run is written each minute, so the larger file of finished runs is written only
/// when a run ends.
public struct RunStore {
    public static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("io.github.alioun.dead-awake", isDirectory: true)
    }

    /// The file of LidAwake's activity log, which the run report replaced.
    static let oldActivityLogName = "activity-log.json"

    public let folder: URL

    public init(folder: URL = RunStore.defaultFolder) {
        self.folder = folder
    }

    var runsURL: URL { folder.appendingPathComponent("runs.json") }
    var currentURL: URL { folder.appendingPathComponent("current-run.json") }

    /// Newest first. An unreadable file counts as no runs, and an unreadable run is skipped.
    public func readRuns() -> [RunRecord] {
        guard let data = try? Data(contentsOf: runsURL),
              let file = try? Self.decoder.decode(RunsFile.self, from: data),
              file.version == RunsFile.currentVersion
        else {
            return []
        }
        return file.runs.compactMap(\.run).sorted { $0.startedAt > $1.startedAt }
    }

    public func readCurrent() -> RunRecord? {
        guard let data = try? Data(contentsOf: currentURL),
              let file = try? Self.decoder.decode(CurrentFile.self, from: data),
              file.version == RunsFile.currentVersion
        else {
            return nil
        }
        return file.run
    }

    // The report only informs, so a failed write is dropped rather than shown.
    public func writeRuns(_ runs: [RunRecord]) {
        let file = RunsFile(version: RunsFile.currentVersion, runs: runs.map(StoredRun.init))
        guard let data = try? Self.encoder.encode(file) else { return }
        try? Self.write(data, to: runsURL)
    }

    public func writeCurrent(_ run: RunRecord?) {
        guard let run else {
            try? FileManager.default.removeItem(at: currentURL)
            return
        }
        guard let data = try? Self.encoder.encode(CurrentFile(version: RunsFile.currentVersion, run: run)) else { return }
        try? Self.write(data, to: currentURL)
    }

    /// Removes the activity log of LidAwake; nothing in it is carried over.
    public func removeOldActivityLog() {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(Self.oldActivityLogName))
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

    /// Writes a private temporary file next to `url` and renames it over `url`, so a reader sees
    /// either the old or the new file, never a part of one.
    private static func write(_ data: Data, to url: URL) throws {
        let manager = FileManager.default
        let folder = url.deletingLastPathComponent()
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temporary = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        guard manager.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard rename(temporary.path, url.path) == 0 else {
            try? manager.removeItem(at: temporary)
            throw CocoaError(.fileWriteUnknown)
        }
    }
}

/// `version` changes only when older readers could not make sense of the file.
struct RunsFile: Codable {
    static let currentVersion = 1

    let version: Int
    let runs: [StoredRun]
}

struct CurrentFile: Codable {
    let version: Int
    let run: RunRecord
}

struct StoredRun: Codable {
    /// Nil for a run this version cannot read.
    let run: RunRecord?

    init(_ run: RunRecord) {
        self.run = run
    }

    // A damaged run is skipped, so it does not cost the others.
    init(from decoder: Decoder) {
        run = try? RunRecord(from: decoder)
    }

    func encode(to encoder: Encoder) throws {
        try run?.encode(to: encoder)
    }
}
