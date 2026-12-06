import Foundation
import IOKit
import IOKit.pwr_mgt
import LidAwakeShared
import os

/// One reading of everything that makes the Mac count as working.
public struct BusySample: Equatable {
    /// Core-seconds spent outside the idle state since the Mac started;
    /// nil when the counter could not be read.
    public let cpuBusySeconds: Double?
    /// Seconds since the last keyboard or mouse input; nil when it could not be read.
    public let inputIdleSeconds: Double?
    /// Every request the Mac holds right now, nothing left out;
    /// nil when the requests could not be read.
    public let sleepRequests: [SleepRequest]?

    public init(cpuBusySeconds: Double?, inputIdleSeconds: Double?, sleepRequests: [SleepRequest]?) {
        self.cpuBusySeconds = cpuBusySeconds
        self.inputIdleSeconds = inputIdleSeconds
        self.sleepRequests = sleepRequests
    }
}

public protocol BusySignalSource {
    /// Path the program and its helper run from; requests from inside it never count.
    var ownPathPrefix: String? { get }
    func read() -> BusySample
}

/// Reads the signals from macOS itself, with documented calls only and without starting any program.
public struct SystemBusySignals: BusySignalSource {
    public let ownPathPrefix: String?
    private let requests: SleepRequestReader

    public init(
        ownPathPrefix: String? = SystemBusySignals.enclosingBundlePath(),
        requests: SleepRequestReader = SleepRequestReader()
    ) {
        self.ownPathPrefix = ownPathPrefix
        self.requests = requests
    }

    public func read() -> BusySample {
        BusySample(
            cpuBusySeconds: Self.cpuBusySeconds(),
            inputIdleSeconds: Self.inputIdleSeconds(),
            sleepRequests: requests.read()
        )
    }

    /// The bundle this binary runs from, so its own requests and those of the program next to it are
    /// left out without naming either. Falls back to the directory of the binary.
    public static func enclosingBundlePath() -> String? {
        guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
        var directory = executable.deletingLastPathComponent()
        while directory.path != "/" {
            if directory.pathExtension == "app" {
                return directory.path + "/"
            }
            directory = directory.deletingLastPathComponent()
        }
        return executable.deletingLastPathComponent().path + "/"
    }

    static func cpuBusySeconds() -> Double? {
        SystemReadings.cpuBusySeconds()
    }

    // The window server is tied to a login session, so the idle time comes from the driver itself.
    static func inputIdleSeconds() -> Double? {
        var iterator: io_iterator_t = 0
        let matching = IOServiceMatching("IOHIDSystem")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        let service = IOIteratorNext(iterator)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let property = IORegistryEntryCreateCFProperty(
            service,
            "HIDIdleTime" as CFString,
            kCFAllocatorDefault,
            0
        ) else {
            return nil
        }
        guard let nanoseconds = property.takeRetainedValue() as? NSNumber else { return nil }
        return nanoseconds.doubleValue / 1_000_000_000
    }

    public static func attemptSleepRequests() -> Result<[SleepRequest], SleepRequestFailure> {
        SystemReadings.sleepRequests()
    }
}

public protocol SleepRequestLog {
    func write(_ line: String)
}

/// The system log of macOS, under the helper's identifier.
public struct SystemSleepRequestLog: SleepRequestLog {
    private let logger = Logger(subsystem: HelperConstants.helperIdentifier, category: "sleep-requests")

    public init() {}

    public func write(_ line: String) {
        logger.error("\(line, privacy: .public)")
    }
}

/// Reads the sleep requests, once more right away when that fails, and when the second attempt fails
/// too, takes the last reading that succeeded, if it is recent. A request that has ended can so count
/// for up to a minute longer: the Mac may stay awake a little longer, never go to sleep earlier.
///
/// Not thread-safe: the helper calls it from one queue.
public final class SleepRequestReader {
    /// The last reading that succeeded stands in for this long.
    public static let lastReadingLifetime: TimeInterval = 60
    /// One failure is written to the log at most this often.
    public static let logInterval: TimeInterval = 30

    private let attempt: () -> Result<[SleepRequest], SleepRequestFailure>
    private let clock: SessionClock
    private let log: SleepRequestLog
    private var lastReading: (at: TimeInterval, requests: [SleepRequest])?
    private var lastLogged: [SleepRequestFailure: TimeInterval] = [:]

    /// The clock keeps counting while the Mac sleeps, so a reading from before sleep does not count as
    /// recent after it.
    public init(
        attempt: @escaping () -> Result<[SleepRequest], SleepRequestFailure> = SystemBusySignals.attemptSleepRequests,
        clock: SessionClock = MonotonicClock(),
        log: SleepRequestLog = SystemSleepRequestLog()
    ) {
        self.attempt = attempt
        self.clock = clock
        self.log = log
    }

    /// Nil when neither attempt succeeded and no recent reading is left.
    public func read() -> [SleepRequest]? {
        for _ in 0..<2 {
            switch attempt() {
            case .success(let requests):
                lastReading = (at: clock.now, requests: requests)
                return requests
            case .failure(let failure):
                note(failure)
            }
        }
        guard let lastReading, clock.now - lastReading.at <= Self.lastReadingLifetime else { return nil }
        return lastReading.requests
    }

    private func note(_ failure: SleepRequestFailure) {
        let now = clock.now
        if let logged = lastLogged[failure], now - logged < Self.logInterval { return }
        lastLogged[failure] = now
        log.write(failure.logLine)
    }
}
