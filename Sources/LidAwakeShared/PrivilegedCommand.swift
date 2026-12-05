import Foundation

/// The root tool that the helper agent runs through `sudo -n` for the few things only root may
/// do. The sudoers rule lets the user run it with any arguments, so the tool accepts exactly
/// these commands and nothing else.
public enum PrivilegedTool {
    public static let identifier = "io.github.alioun.dead-awake.power"
    public static let installedPath = "/Library/PrivilegedHelperTools/\(identifier)"
    /// Inside the app bundle, beside the app's own executable.
    public static let bundledName = "DeadAwakePower"

    public static func bundledURL(inBundle bundleURL: URL) -> URL {
        bundleURL.appendingPathComponent("Contents/MacOS/\(bundledName)")
    }

    /// Exit statuses besides 0.
    public enum Exit {
        /// The arguments are not a command; nothing was done.
        public static let usage: Int32 = 64
        /// A command other than `version` was run without root; nothing was done.
        public static let notRoot: Int32 = 77
        /// The command ran and failed.
        public static let failed: Int32 = 1
    }
}

public enum PrivilegedCommand: Equatable, Sendable {
    /// Sets or clears the system flag `SleepDisabled`.
    case disableSleep(Bool)
    case sleepNow
    /// A one-time wake under the helper's identifier, in whole seconds.
    case scheduleWake(Date)
    case cancelWake(Date)
    /// Prints the tool's build identifier, so the app can tell an outdated copy.
    case version

    /// Wake times outside these years are refused.
    static let earliest: Int64 = 978_307_200 // 2001-01-01
    static let latest: Int64 = 4_102_444_800 // 2100-01-01

    /// `arguments` excludes the program name. Anything but one exact command is nil.
    public init?(arguments: [String]) {
        switch arguments {
        case ["disable-sleep", "on"]: self = .disableSleep(true)
        case ["disable-sleep", "off"]: self = .disableSleep(false)
        case ["sleep-now"]: self = .sleepNow
        case ["version"]: self = .version
        case let verb where verb.count == 2 && verb[0] == "schedule-wake":
            guard let time = Self.time(verb[1]) else { return nil }
            self = .scheduleWake(time)
        case let verb where verb.count == 2 && verb[0] == "cancel-wake":
            guard let time = Self.time(verb[1]) else { return nil }
            self = .cancelWake(time)
        default:
            return nil
        }
    }

    public var arguments: [String] {
        switch self {
        case .disableSleep(let on): return ["disable-sleep", on ? "on" : "off"]
        case .sleepNow: return ["sleep-now"]
        case .scheduleWake(let time): return ["schedule-wake", Self.text(time)]
        case .cancelWake(let time): return ["cancel-wake", Self.text(time)]
        case .version: return ["version"]
        }
    }

    public var needsRoot: Bool {
        self != .version
    }

    /// Seconds since 1970 in plain ASCII digits, no sign and no leading zero.
    private static func time(_ text: String) -> Date? {
        let digits = text.utf8
        guard (1...11).contains(digits.count),
              digits.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }),
              digits.first != UInt8(ascii: "0"),
              let seconds = Int64(text),
              (earliest...latest).contains(seconds) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    private static func text(_ time: Date) -> String {
        String(Int64(time.timeIntervalSince1970.rounded()))
    }
}
