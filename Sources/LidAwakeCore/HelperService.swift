import Foundation
import LidAwakeShared
import ServiceManagement

public enum HelperRegistration: Equatable {
    case notRegistered
    /// The agent plist names another copy of the app or differs from the one this build writes.
    case stale
    case enabled
}

public protocol HelperService {
    var registration: HelperRegistration { get }
    func register() throws
    func unregister() async throws
    func openSystemSettings()
}

public protocol HelperConnecting {
    func protocolVersion() async throws -> Int
    func buildIdentifier() async throws -> String?
}

public protocol IdleStatusReading {
    func idleStatus() async throws -> IdleStatus
}

public protocol IdleEventFetching {
    /// The events the helper collected since the last call; each one is handed over once.
    func takeIdleEvents() async throws -> [IdleEvent]
}

/// Has no events, so a controller made without a helper records none.
public struct NoIdleEvents: IdleEventFetching {
    public init() {}

    public func takeIdleEvents() async throws -> [IdleEvent] { [] }
}

public protocol LidSessionService {
    func startSession(leaseSeconds: Int, safety: SafetySettings) async throws
    func renewSession(leaseSeconds: Int, safety: SafetySettings) async throws
    func endSession() async throws
    func clearLeftover() async throws
    func sessionStatus() async throws -> HelperSessionStatus
    func lastStopReason() async throws -> StopRecord?
    func clearStopReason() async throws
}

public enum HelperError: Error, Equatable, LocalizedError {
    case notInApplications
    case timeout
    case connection(String)
    case notReady(String)
    case helper(HelperResultCode, String)
    case agentNotLoaded(Int32)
    case agentNotUnloaded

    public var errorDescription: String? {
        switch self {
        case .notInApplications:
            return String(localized: "Dead Awake must be in /Applications to install the helper.")
        case .timeout:
            return String(localized: "The helper did not respond.")
        case .connection(let message), .notReady(let message), .helper(_, let message):
            return message
        case .agentNotLoaded(let status):
            return String(localized: "The helper could not start (error \(status)). Allow Dead Awake to run in the background in System Settings > General > Login Items & Extensions.")
        case .agentNotUnloaded:
            return String(localized: "The helper did not stop.")
        }
    }
}

/// Runs the helper as a per-user launch agent: a plist in ~/Library/LaunchAgents that names the
/// helper inside this app, loaded into the user's GUI session with launchctl. launchd starts the
/// helper when the app connects to its Mach service and once at each login.
///
/// SMAppService is not used: for a build without a Team ID it pins the job to the helper's code
/// hash, so the job dies with a launch constraint violation after every update.
public struct LaunchAgentHelperService: HelperService {
    public static let launchctlPath = "/bin/launchctl"
    public static let timeout: TimeInterval = 30

    private let runner: CommandRunning
    private let helperPath: String
    private let plistURL: URL
    private let userID: uid_t

    public init(
        runner: CommandRunning = ProcessRunner(),
        bundleURL: URL = Bundle.main.bundleURL,
        launchAgentsDirectory: URL = HelperAgentPlist.defaultDirectory,
        userID: uid_t = getuid()
    ) {
        self.runner = runner
        self.helperPath = HelperBuild.executableURL(inBundle: bundleURL).path
        self.plistURL = launchAgentsDirectory.appendingPathComponent(HelperConstants.plistName)
        self.userID = userID
    }

    private var domain: String { "gui/\(userID)" }
    private var service: String { "\(domain)/\(HelperConstants.helperIdentifier)" }

    public var registration: HelperRegistration {
        guard let data = try? Data(contentsOf: plistURL) else { return .notRegistered }
        guard HelperAgentPlist.matches(data, helperPath: helperPath) else { return .stale }
        return isLoaded ? .enabled : .notRegistered
    }

    private var isLoaded: Bool {
        (try? launchctl(["print", service]).status) == 0
    }

    public func register() throws {
        if isLoaded {
            _ = try launchctl(["bootout", service])
        }
        try FileManager.default.createDirectory(
            at: plistURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try HelperAgentPlist.contents(helperPath: helperPath).write(to: plistURL, options: .atomic)
        let status = try launchctl(["bootstrap", domain, plistURL.path]).status
        guard status == 0 else { throw HelperError.agentNotLoaded(status) }
    }

    public func unregister() async throws {
        if isLoaded {
            _ = try launchctl(["bootout", service])
        }
        if FileManager.default.fileExists(atPath: plistURL.path) {
            try FileManager.default.removeItem(at: plistURL)
        }
        guard !isLoaded else { throw HelperError.agentNotUnloaded }
    }

    /// Login Items & Extensions, where the user can stop or allow background items.
    public func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private func launchctl(_ arguments: [String]) throws -> CommandResult {
        try runner.run(Self.launchctlPath, arguments, timeout: Self.timeout)
    }
}

public enum HelperAgentPlist {
    public static let defaultDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents", isDirectory: true)

    /// The job: the helper's Mach service, a run at each login, and a restart only after a crash.
    /// The helper exits on its own when it has nothing to do.
    public static func job(helperPath: String) -> [String: Any] {
        [
            "Label": HelperConstants.helperIdentifier,
            "Program": helperPath,
            "MachServices": [HelperConstants.machServiceName: true],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
        ]
    }

    public static func contents(helperPath: String) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: job(helperPath: helperPath), format: .xml, options: 0)
    }

    public static func matches(_ data: Data, helperPath: String) -> Bool {
        guard let found = try? PropertyListSerialization.propertyList(from: data, format: nil) as? NSDictionary else {
            return false
        }
        return found.isEqual(to: job(helperPath: helperPath))
    }
}

public struct XPCHelperConnection: HelperConnecting, LidSessionService, IdleStatusReading, IdleEventFetching {
    private let timeout: TimeInterval
    private let sessionTimeout: TimeInterval

    // Session calls may run the root tool and pmset with a 10 second limit each.
    public init(timeout: TimeInterval = 10, sessionTimeout: TimeInterval = 25) {
        self.timeout = timeout
        self.sessionTimeout = sessionTimeout
    }

    public func protocolVersion() async throws -> Int {
        try await call(timeout: timeout) { helper, done in
            helper.protocolVersion { done(.success($0)) }
        }
    }

    public func buildIdentifier() async throws -> String? {
        try await call(timeout: timeout) { helper, done in
            helper.buildIdentifier { done(.success($0)) }
        }
    }

    public func startSession(leaseSeconds: Int, safety: SafetySettings) async throws {
        try await call(timeout: sessionTimeout) { helper, done in
            helper.startSession(
                leaseSeconds: leaseSeconds,
                timerSeconds: safety.timerSeconds,
                batteryLimitPercent: safety.batteryLimitPercent,
                thermalProtection: safety.thermalProtection,
                thermalStopAtFair: safety.thermalStopAtFair,
                chargingOnly: safety.chargingOnly,
                idleSleepMinutes: safety.idleSleepMinutes,
                watchedAppPaths: safety.watchedAppPaths
            ) { done(Self.result($0, $1)) }
        }
    }

    public func renewSession(leaseSeconds: Int, safety: SafetySettings) async throws {
        try await call(timeout: sessionTimeout) { helper, done in
            helper.renewSession(
                leaseSeconds: leaseSeconds,
                timerSeconds: safety.timerSeconds,
                batteryLimitPercent: safety.batteryLimitPercent,
                thermalProtection: safety.thermalProtection,
                thermalStopAtFair: safety.thermalStopAtFair,
                chargingOnly: safety.chargingOnly,
                idleSleepMinutes: safety.idleSleepMinutes,
                watchedAppPaths: safety.watchedAppPaths
            ) { done(Self.result($0, $1)) }
        }
    }

    public func endSession() async throws {
        try await call(timeout: sessionTimeout) { helper, done in
            helper.endSession { done(Self.result($0, $1)) }
        }
    }

    public func clearLeftover() async throws {
        try await call(timeout: sessionTimeout) { helper, done in
            helper.clearLeftover { done(Self.result($0, $1)) }
        }
    }

    public func sessionStatus() async throws -> HelperSessionStatus {
        try await call(timeout: sessionTimeout) { helper, done in
            helper.sessionStatus { code, message, flag, session, timer, battery, source, thermal, paused in
                done(Self.result(code, message).flatMap {
                    guard let flag = SleepFlagState(rawValue: flag),
                          let session = SessionOwnership(rawValue: session),
                          let battery = BatteryLevel(wireValue: battery),
                          let source = PowerSource(rawValue: source),
                          let thermal = ThermalState(rawValue: thermal) else {
                        return .failure(HelperError.connection(String(localized: "Unexpected helper reply.")))
                    }
                    return .success(HelperSessionStatus(
                        flag: flag,
                        session: session,
                        timerRemaining: timer < 0 ? nil : timer,
                        power: PowerReading(battery: battery, source: source),
                        thermal: thermal,
                        paused: paused
                    ))
                })
            }
        }
    }

    public func idleStatus() async throws -> IdleStatus {
        try await call(timeout: timeout) { helper, done in
            helper.idleStatus { code, message, state, counted, required, cores, input, holders, watched in
                done(Self.result(code, message).flatMap {
                    guard let state = IdleState(rawValue: state) else {
                        return .failure(HelperError.connection(String(localized: "Unexpected helper reply.")))
                    }
                    return .success(IdleStatus(
                        state: state,
                        countedMinutes: counted,
                        requiredMinutes: required,
                        cores: cores < 0 ? nil : cores,
                        inputIdleSeconds: input < 0 ? nil : input,
                        holders: holders.map { $0.isEmpty ? [] : $0.components(separatedBy: "\n") },
                        watched: WatchedAppState.decode(watched ?? "")
                    ))
                })
            }
        }
    }

    public func lastStopReason() async throws -> StopRecord? {
        try await call(timeout: timeout) { helper, done in
            helper.lastStopReason { code, message, reason, time, percent, idleMinutes in
                done(Self.result(code, message).flatMap {
                    guard let reason else { return .success(nil) }
                    guard let parsed = StopReason(rawValue: reason) else {
                        return .failure(HelperError.connection(String(localized: "Unexpected helper reply.")))
                    }
                    return .success(StopRecord(
                        reason: parsed,
                        time: Date(timeIntervalSince1970: time),
                        batteryPercent: percent < 0 ? nil : percent,
                        idleMinutes: idleMinutes < 0 ? nil : idleMinutes
                    ))
                })
            }
        }
    }

    public func clearStopReason() async throws {
        try await call(timeout: timeout) { helper, done in
            helper.clearStopReason { done(Self.result($0, $1)) }
        }
    }

    public func takeIdleEvents() async throws -> [IdleEvent] {
        try await call(timeout: timeout) { helper, done in
            helper.takeIdleEvents { code, message, events in
                done(Self.result(code, message).map { IdleEventWire.decode(events ?? "") })
            }
        }
    }

    public func setScheduledWake(minuteOfDay: Int) async throws {
        try await call(timeout: timeout) { helper, done in
            helper.setScheduledWake(minuteOfDay: minuteOfDay) { done(Self.result($0, $1)) }
        }
    }

    /// The wakes the helper scheduled, earliest first.
    public func scheduledWakes() async throws -> [Date] {
        try await call(timeout: timeout) { helper, done in
            helper.scheduledWakes { code, message, wakes in
                done(Self.result(code, message).flatMap {
                    guard let wakes, let decoded = ScheduledWakeWire.decode(wakes) else {
                        return .failure(HelperError.connection(String(localized: "Unexpected helper reply.")))
                    }
                    return .success(decoded)
                })
            }
        }
    }

    static func result(_ code: Int, _ message: String?) -> Result<Void, Error> {
        guard let code = HelperResultCode(rawValue: code) else {
            return .failure(HelperError.connection(String(localized: "Unexpected helper reply.")))
        }
        guard code == .ok else {
            return .failure(HelperError.helper(code, message ?? String(localized: "The helper reported error \(code.rawValue).")))
        }
        return .success(())
    }

    private func call<T>(
        timeout: TimeInterval,
        _ body: @escaping (HelperProtocol, @escaping (Result<T, Error>) -> Void) -> Void
    ) async throws -> T {
        // The helper runs in the user's own session, so the connection is not privileged.
        let connection = NSXPCConnection(machServiceName: HelperConstants.machServiceName, options: [])
        connection.remoteObjectInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.setCodeSigningRequirement(HelperConstants.helperRequirement)
        connection.resume()
        defer { connection.invalidate() }

        return try await withCheckedThrowingContinuation { continuation in
            let reply = SingleReply(continuation)
            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                reply.resume(with: .failure(HelperError.connection(error.localizedDescription)))
            }
            guard let helper = proxy as? HelperProtocol else {
                reply.resume(with: .failure(HelperError.connection(String(localized: "Unexpected helper interface."))))
                return
            }
            body(helper) { reply.resume(with: $0) }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                reply.resume(with: .failure(HelperError.timeout))
            }
        }
    }
}

// The XPC reply, the error handler and the timeout race; only the first may resume.
private final class SingleReply<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(with result: Result<T, Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
    }
}
