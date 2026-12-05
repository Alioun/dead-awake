import Foundation

public struct CommandResult: Equatable {
    public let status: Int32
    public let output: String

    public init(status: Int32, output: String) {
        self.status = status
        self.output = output
    }
}

public protocol CommandRunning {
    func run(_ path: String, _ arguments: [String], timeout: TimeInterval) throws -> CommandResult
}

public struct CommandTimedOut: Error, Equatable, LocalizedError {
    public let path: String

    public init(path: String) {
        self.path = path
    }

    public var errorDescription: String? {
        "\((path as NSString).lastPathComponent) did not finish in time."
    }
}

/// Runs a program with an empty environment, no input and standard error discarded,
/// and returns its exit status and standard output.
public struct ProcessRunner: CommandRunning {
    public init() {}

    public func run(_ path: String, _ arguments: [String], timeout: TimeInterval) throws -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = [:]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()

        // Drain the pipe while the process runs so a full pipe cannot block it.
        var output = Data()
        let drained = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            output = pipe.fileHandleForReading.readDataToEndOfFile()
            drained.signal()
        }

        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            throw CommandTimedOut(path: path)
        }
        drained.wait()
        return CommandResult(status: process.terminationStatus, output: String(decoding: output, as: UTF8.self))
    }
}
