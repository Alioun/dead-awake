import CoreGraphics
import Foundation

public protocol ExternalDisplayReading {
    /// True while a display other than the built-in one is online.
    func isConnected() -> Bool
}

public struct CGExternalDisplays: ExternalDisplayReading {
    public init() {}

    public func isConnected() -> Bool {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return false }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return false }
        return ids.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
    }
}

public protocol DisplaySleeping {
    func sleepDisplays()
}

/// `pmset displaysleepnow` needs no root. The app starts it and does not wait for it.
public struct PmsetDisplaySleep: DisplaySleeping {
    public init() {}

    public func sleepDisplays() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
}

public protocol SystemSleeping {
    func sleepNow()
}

/// `pmset sleepnow` needs no root from the logged-in user. The app starts it and does not wait for it.
public struct PmsetSystemSleep: SystemSleeping {
    public init() {}

    public func sleepNow() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["sleepnow"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
}
