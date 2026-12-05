import Foundation

/// Records that Dead Awake set SleepDisabled, so a flag set by another program is never cleared.
public protocol OwnershipMarker {
    var isSet: Bool { get }
    func set() throws
    func clear() throws
}

public struct FileOwnershipMarker: OwnershipMarker {
    /// The helper runs as the user, so its files live in the user's Library.
    public static let defaultDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/io.github.alioun.dead-awake", isDirectory: true)

    private let directory: URL
    private let file: URL

    public init(directory: URL = FileOwnershipMarker.defaultDirectory) {
        self.directory = directory
        self.file = directory.appendingPathComponent("sleep-disabled-by-dead-awake")
    }

    public var isSet: Bool {
        FileManager.default.fileExists(atPath: file.path)
    }

    public func set() throws {
        try prepareSupportDirectory(directory)
        guard FileManager.default.createFile(atPath: file.path, contents: Data(), attributes: [.posixPermissions: 0o644]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: file.path])
        }
    }

    public func clear() throws {
        guard isSet else { return }
        try FileManager.default.removeItem(at: file)
    }
}

func prepareSupportDirectory(_ directory: URL) throws {
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o755]
    )
}
