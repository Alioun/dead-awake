import Foundation
import LidAwakeShared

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


public protocol SystemSleeping {
    func sleepNow() throws
}

/// Puts the Mac to sleep through the root tool, as `pmset sleepnow` does.
public struct SudoSystemSleep: SystemSleeping {
    private let tool: PrivilegedToolRunner

    public init(runner: CommandRunning = ProcessRunner(), toolPath: String = PrivilegedTool.installedPath) {
        self.tool = PrivilegedToolRunner(runner: runner, toolPath: toolPath)
    }

    public func sleepNow() throws {
        try tool.run(.sleepNow)
    }
}
