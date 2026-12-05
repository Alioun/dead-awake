import Foundation
import LidAwakeShared

/// Runs the root tool through `sudo -n`. The sudoers rule that the app's one admin prompt writes
/// lets the user run the tool without a password; without the rule sudo refuses at once.
public struct PrivilegedToolRunner {
    public static let sudoPath = "/usr/bin/sudo"
    public static let timeout: TimeInterval = 10

    private let runner: CommandRunning
    private let toolPath: String

    public init(runner: CommandRunning = ProcessRunner(), toolPath: String = PrivilegedTool.installedPath) {
        self.runner = runner
        self.toolPath = toolPath
    }

    /// Returns the result whatever the status. sudo exits 1 when it refuses.
    public func result(of command: PrivilegedCommand) throws -> CommandResult {
        try runner.run(Self.sudoPath, ["-n", toolPath] + command.arguments, timeout: Self.timeout)
    }

    /// Throws `PrivilegedToolError` unless the command exits 0.
    public func run(_ command: PrivilegedCommand) throws {
        let result = try result(of: command)
        guard result.status == 0 else {
            throw PrivilegedToolError(command: command, status: result.status)
        }
    }
}

public struct PrivilegedToolError: Error, Equatable, LocalizedError {
    public let command: PrivilegedCommand
    public let status: Int32

    public init(command: PrivilegedCommand, status: Int32) {
        self.command = command
        self.status = status
    }

    public var errorDescription: String? {
        let line = ([PrivilegedTool.bundledName] + command.arguments).joined(separator: " ")
        switch status {
        case PrivilegedTool.Exit.notRoot:
            return "\(line) did not run as root."
        case PrivilegedTool.Exit.usage:
            return "\(line) was refused as unknown."
        default:
            return "\(line) exited with status \(status). If Dead Awake is not approved, approve it in the app."
        }
    }
}

/// Reads SleepDisabled with `pmset -g`, which needs no root, and writes it through the root tool.
public struct SudoSleepFlag: SleepFlag {
    private let reader: PmsetSleepFlag
    private let tool: PrivilegedToolRunner

    public init(runner: CommandRunning = ProcessRunner(), toolPath: String = PrivilegedTool.installedPath) {
        self.reader = PmsetSleepFlag(runner: runner)
        self.tool = PrivilegedToolRunner(runner: runner, toolPath: toolPath)
    }

    public func read() throws -> Bool {
        try reader.read()
    }

    public func write(_ value: Bool) throws {
        try tool.run(.disableSleep(value))
        guard try read() == value else {
            throw SleepFlagError.notApplied(expected: value)
        }
    }
}

/// Reads the scheduled events directly, which needs no root, and schedules and cancels through the root tool.
public struct SudoPowerEvents: PowerEventScheduling {
    private let reader: PowerEventReading
    private let tool: PrivilegedToolRunner

    public init(
        reader: PowerEventReading = IOKitPowerEvents(),
        runner: CommandRunning = ProcessRunner(),
        toolPath: String = PrivilegedTool.installedPath
    ) {
        self.reader = reader
        self.tool = PrivilegedToolRunner(runner: runner, toolPath: toolPath)
    }

    public func events() throws -> [PowerEvent] {
        try reader.events()
    }

    public func scheduleWake(at time: Date) throws {
        try tool.run(.scheduleWake(time))
    }

    public func cancelWake(at time: Date) throws {
        try tool.run(.cancelWake(time))
    }
}

