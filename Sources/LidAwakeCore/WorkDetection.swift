import Foundation
import LidAwakeShared

/// A coding agent the process scan knows by its process.
public enum AgentKind: String, CaseIterable {
    case claudeCode
    case codex
    case t3Code

    /// The product name, the same in every language.
    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .t3Code: return "T3 Code"
        }
    }

    /// T3 Code's window keeps its process busy while it is open, so only its sleep assertion and its
    /// log tell that it works.
    public var countsProcessorTime: Bool {
        self != .t3Code
    }

    /// The agent a process runs, by its name or by its executable.
    public static func of(_ process: ProcessTime) -> AgentKind? {
        if HookAgent.claudeCode.runs(process) { return .claudeCode }
        if HookAgent.codex.runs(process) { return .codex }
        guard let path = process.path, isT3CodeApp(path) else { return nil }
        return .t3Code
    }

    /// The main executable of a T3 Code app, any channel, never one of its helper apps.
    private static func isT3CodeApp(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 4 else { return false }
        let app = parts[parts.count - 4]
        return parts[parts.count - 3] == "Contents" && parts[parts.count - 2] == "MacOS"
            && app.hasPrefix("T3 Code") && app.hasSuffix(".app")
            && !path.contains("/Contents/Frameworks/")
    }
}

/// What the scan reads about one agent process beyond the process list.
public struct AgentDetails: Equatable {
    /// The working directory; nil when it could not be read.
    public let workingDirectory: String?
    /// When the agent's session log last changed; nil when it has none or it could not be read.
    public let logModified: Date?

    public init(workingDirectory: String?, logModified: Date? = nil) {
        self.workingDirectory = workingDirectory
        self.logModified = logModified
    }
}

/// One reading of everything detection looks at.
public struct ScanReading {
    /// Monotonic seconds that keep counting while the Mac sleeps.
    public let time: TimeInterval
    /// The user's processes; nil when the list could not be read.
    public let processes: [ProcessTime]?
    /// Every sleep assertion; nil when they could not be read.
    public let sleepRequests: [SleepRequest]?
    /// Core-seconds the processors spent outside idle since the Mac started; nil when unreadable.
    public let cpuBusySeconds: Double?
    /// For each agent process in `processes`, by its pid.
    public let agentDetails: [Int32: AgentDetails]
    /// Apps that count as work while they run.
    public let watchedAppPaths: [String]
    /// Dead Awake's own bundle, so its own assertions never count.
    public let ownPathPrefix: String?
    /// A working directory here or at the root names no project.
    public let homeDirectory: String

    public init(
        time: TimeInterval,
        processes: [ProcessTime]?,
        sleepRequests: [SleepRequest]?,
        cpuBusySeconds: Double?,
        agentDetails: [Int32: AgentDetails] = [:],
        watchedAppPaths: [String] = [],
        ownPathPrefix: String? = nil,
        homeDirectory: String = NSHomeDirectory()
    ) {
        self.time = time
        self.processes = processes
        self.sleepRequests = sleepRequests
        self.cpuBusySeconds = cpuBusySeconds
        self.agentDetails = agentDetails
        self.watchedAppPaths = watchedAppPaths
        self.ownPathPrefix = ownPathPrefix
        self.homeDirectory = homeDirectory
    }
}

/// A session as detection sees it, before it reaches the registry.
public struct DetectedSession: Equatable {
    public let id: String
    public let kind: WorkSession.Kind
    public let name: String
    public let projectFolder: String?
    public let state: WorkSession.State
    public let process: WorkSession.Process?
    /// What a build runs, such as swift-frontend, for the run report.
    public let subject: String?
    /// The programs an agent started spent processor time or held a sleep request within the last
    /// minute, as a background command does after a turn ended or while the agent waits for the user.
    public let childrenBusy: Bool
    /// How long the agent and everything it started stayed quiet: no processor time, no change to
    /// its log and no sleep request.
    public let quietFor: TimeInterval

    public init(
        id: String,
        kind: WorkSession.Kind,
        name: String,
        projectFolder: String? = nil,
        state: WorkSession.State = .working,
        process: WorkSession.Process? = nil,
        subject: String? = nil,
        childrenBusy: Bool = false,
        quietFor: TimeInterval = 0
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.projectFolder = projectFolder
        self.state = state
        self.process = process
        self.subject = subject
        self.childrenBusy = childrenBusy
        self.quietFor = quietFor
    }
}

/// Turns one scan after another into sessions: agents found by process, programs that hold a sleep
/// assertion, a build when the load is high, and the apps that count as work while they run.
public struct DetectionRules {
    /// Every id detection gives starts with this, so its sessions are told from those of hooks and
    /// the command line tool.
    public static let idPrefix = "detected:"
    /// Load above this many busy cores counts as a build.
    public static let buildCores = 1.5
    /// The load is averaged over this span.
    public static let loadSpan: TimeInterval = 60
    /// A shorter span gives no load yet.
    public static let minimumLoadSpan: TimeInterval = 20
    /// An agent and the programs it started count as active above this many cores between two scans.
    public static let agentCores = 0.05
    /// An agent stays working this long after it was last active, then it waits.
    public static let agentLinger: TimeInterval = 60
    /// A hook's working session waits once its agent stayed quiet this long. Claude Code skips its
    /// Stop hook when the user interrupts a turn, and in T3 Code no idle notification follows.
    /// Claude Code's Bash tool stops a command after 10 minutes, so a quiet tool ends before this.
    public static let hookQuietLimit: TimeInterval = 15 * 60

    private struct ProcessKey: Hashable {
        let pid: Int32
        let startTime: UInt64
    }

    private var lastTime: TimeInterval?
    private var lastProcesses: [ProcessTime]?
    private var lastTreeSeconds: [ProcessKey: Double] = [:]
    private var lastChildSeconds: [ProcessKey: Double] = [:]
    private var lastLogModified: [ProcessKey: Date] = [:]
    private var lastActive: [ProcessKey: TimeInterval] = [:]
    private var lastChildActive: [ProcessKey: TimeInterval] = [:]
    private var firstSeen: [ProcessKey: TimeInterval] = [:]
    private var loadSamples: [(time: TimeInterval, busySeconds: Double)] = []

    public init() {}

    /// The sessions this reading shows. Nil when the process list could not be read: the sessions
    /// stay as they are until a reading succeeds.
    public mutating func step(_ reading: ScanReading) -> [DetectedSession]? {
        let cores = averageCores(reading)
        guard let processes = reading.processes else { return nil }
        defer {
            lastTime = reading.time
            lastProcesses = processes
        }
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let agents = processes.compactMap { process in AgentKind.of(process).map { (process, $0) } }
        let agentPIDs = Set(agents.map(\.0.pid))

        // Assertions go to the nearest agent that runs them or to the watched app they come from;
        // the rest are sessions of their own.
        var heldByAgent = Set<Int32>()
        var heldByApp = Set<String>()
        var holders: [(name: String, process: ProcessTime?)] = []
        for request in reading.sleepRequests ?? []
        where BusyRules.counts(request, ownPathPrefix: reading.ownPathPrefix) {
            let process = request.pid.flatMap { byPID[$0] }
            if let process, let agent = Self.nearestAgent(of: process, in: byPID, agents: agentPIDs) {
                heldByAgent.insert(agent)
            } else if let path = request.executablePath, let app = Self.watchedApp(running: path, in: reading.watchedAppPaths) {
                heldByApp.insert(app)
            } else if !holders.contains(where: { $0.name == request.processName && $0.process?.pid == process?.pid }) {
                holders.append((request.processName, process))
            }
        }

        var sessions: [DetectedSession] = []
        sessions += agentSessions(agents, reading: reading, byPID: byPID, agentPIDs: agentPIDs, heldByAgent: heldByAgent)
        for holder in holders where !holder.name.isEmpty {
            let process = holder.process
            let id = process.map { "\(Self.idPrefix)assertion:\($0.pid):\($0.startTime)" }
                ?? "\(Self.idPrefix)assertion:\(holder.name)"
            sessions.append(DetectedSession(
                id: id,
                kind: .sleepAssertion,
                name: holder.name,
                process: process.map { WorkSession.Process(pid: $0.pid, startTime: $0.startTime) }
            ))
        }
        if let cores, cores > Self.buildCores {
            let busiest = BusiestProcess.name(from: lastProcesses, to: processes)
            let name = busiest.map { String(localized: "Build running: \($0)") } ?? String(localized: "Build running")
            sessions.append(DetectedSession(id: "\(Self.idPrefix)build", kind: .build, name: name, subject: busiest))
        }
        for app in reading.watchedAppPaths where Self.isRunning(app, in: processes) || heldByApp.contains(app) {
            sessions.append(DetectedSession(
                id: "\(Self.idPrefix)app:\(app)",
                kind: .build,
                name: WatchedApps.name(ofAppAt: app)
            ))
        }
        return sessions
    }

    private mutating func agentSessions(
        _ agents: [(ProcessTime, AgentKind)],
        reading: ScanReading,
        byPID: [Int32: ProcessTime],
        agentPIDs: Set<Int32>,
        heldByAgent: Set<Int32>
    ) -> [DetectedSession] {
        let children = Dictionary(grouping: byPID.values, by: \.parentPID)
        var seen = Set<ProcessKey>()
        var sessions: [DetectedSession] = []
        for (process, kind) in agents {
            let key = ProcessKey(pid: process.pid, startTime: process.startTime)
            seen.insert(key)
            let details = reading.agentDetails[process.pid]
            let holdsSleep = heldByAgent.contains(process.pid)
            var active = holdsSleep
            if firstSeen[key] == nil {
                firstSeen[key] = reading.time
            }

            let treeSeconds = Self.treeSeconds(of: process, children: children, agents: agentPIDs)
            // The programs it started that still run; one that ended drops out, so a fall counts as none.
            let childSeconds = treeSeconds - process.cpuSecondsWithReaped
            var childrenBusy = holdsSleep
            if kind.countsProcessorTime, let lastTime, reading.time > lastTime {
                let span = reading.time - lastTime
                if let before = lastTreeSeconds[key] {
                    active = active || (treeSeconds - before) / span > Self.agentCores
                }
                if let before = lastChildSeconds[key] {
                    childrenBusy = childrenBusy || (childSeconds - before) / span > Self.agentCores
                }
            }
            lastTreeSeconds[key] = treeSeconds
            lastChildSeconds[key] = childSeconds

            if let modified = details?.logModified {
                if let before = lastLogModified[key], modified > before {
                    active = true
                }
                lastLogModified[key] = modified
            }

            if active {
                lastActive[key] = reading.time
            }
            if childrenBusy {
                lastChildActive[key] = reading.time
            }
            let working = lastActive[key].map { reading.time - $0 <= Self.agentLinger } ?? false
            let childrenWorking = lastChildActive[key].map { reading.time - $0 <= Self.agentLinger } ?? false
            let quietSince = lastActive[key] ?? firstSeen[key] ?? reading.time
            sessions.append(DetectedSession(
                id: "\(Self.idPrefix)agent:\(process.pid):\(process.startTime)",
                kind: .agent,
                name: kind.displayName,
                projectFolder: Self.projectFolder(details?.workingDirectory, home: reading.homeDirectory),
                state: working ? .working : .waiting,
                process: WorkSession.Process(pid: process.pid, startTime: process.startTime),
                childrenBusy: childrenWorking,
                quietFor: reading.time - quietSince
            ))
        }
        lastTreeSeconds = lastTreeSeconds.filter { seen.contains($0.key) }
        lastChildSeconds = lastChildSeconds.filter { seen.contains($0.key) }
        lastLogModified = lastLogModified.filter { seen.contains($0.key) }
        lastActive = lastActive.filter { seen.contains($0.key) }
        lastChildActive = lastChildActive.filter { seen.contains($0.key) }
        firstSeen = firstSeen.filter { seen.contains($0.key) }
        return sessions
    }

    /// Busy cores over the last minute; nil while the span is too short or the counter unreadable.
    private mutating func averageCores(_ reading: ScanReading) -> Double? {
        guard let busy = reading.cpuBusySeconds else { return nil }
        // A counter that went back belongs to a restarted Mac.
        if let last = loadSamples.last, busy < last.busySeconds || reading.time <= last.time {
            loadSamples = []
        }
        loadSamples.append((reading.time, busy))
        while loadSamples.count > 2, reading.time - loadSamples[1].time >= Self.loadSpan {
            loadSamples.removeFirst()
        }
        guard let first = loadSamples.first else { return nil }
        let span = reading.time - first.time
        guard span >= Self.minimumLoadSpan else { return nil }
        return (busy - first.busySeconds) / span
    }

    /// The processor seconds of a process and of what it started, leaving out other agents and what
    /// they started, since those are sessions of their own.
    private static func treeSeconds(of root: ProcessTime, children: [Int32: [ProcessTime]], agents: Set<Int32>) -> Double {
        var total = root.cpuSecondsWithReaped
        var stack = children[root.pid] ?? []
        var visited: Set<Int32> = [root.pid]
        while let process = stack.popLast() {
            guard !agents.contains(process.pid), visited.insert(process.pid).inserted else { continue }
            total += process.cpuSecondsWithReaped
            stack += children[process.pid] ?? []
        }
        return total
    }

    /// The process itself or its nearest ancestor that is an agent.
    private static func nearestAgent(of process: ProcessTime, in byPID: [Int32: ProcessTime], agents: Set<Int32>) -> Int32? {
        var current: ProcessTime? = process
        var visited = Set<Int32>()
        while let step = current, visited.insert(step.pid).inserted {
            if agents.contains(step.pid) { return step.pid }
            guard step.parentPID > 1 else { return nil }
            current = byPID[step.parentPID]
        }
        return nil
    }

    private static func watchedApp(running path: String, in apps: [String]) -> String? {
        apps.first { path.hasPrefix($0 + "/Contents/MacOS/") }
    }

    private static func isRunning(_ app: String, in processes: [ProcessTime]) -> Bool {
        processes.contains { process in process.path.map { $0.hasPrefix(app + "/Contents/MacOS/") } ?? false }
    }

    /// The folder a session names: nil for none, for the root and for the home folder.
    static func projectFolder(_ directory: String?, home: String) -> String? {
        guard let directory, !directory.isEmpty else { return nil }
        let trimmed = directory.count > 1 && directory.hasSuffix("/") ? String(directory.dropLast()) : directory
        let homeTrimmed = home.count > 1 && home.hasSuffix("/") ? String(home.dropLast()) : home
        return trimmed == "/" || trimmed == homeTrimmed ? nil : trimmed
    }
}

/// What one scan changes in the registry.
public struct DetectionChanges: Equatable {
    public let begin: [DetectedSession]
    /// Sessions to finish: detected ones that are gone, and any session whose process exited.
    public let finish: [String]
    /// Waiting sessions of a hook whose agent's programs are busy, so they count as working. The
    /// agent's next hook sets the state again.
    public let work: [String]
    /// Working sessions of a hook whose agent stayed quiet for `DetectionRules.hookQuietLimit`, so
    /// they wait. The agent's next hook sets the state again.
    public let rest: [String]

    public init(begin: [DetectedSession], finish: [String], work: [String] = [], rest: [String] = []) {
        self.begin = begin
        self.finish = finish
        self.work = work
        self.rest = rest
    }

    /// A detected session whose process already has a session from a hook or the command line tool
    /// is left out, so each process shows once. That holds for a session a hook ended too, while its
    /// agent still runs, so the agent does not come back as a second session after each turn, unless
    /// what the agent started still works: then the detected session shows that work. A running
    /// session from any source whose process is no longer in the list ends, even when no hook
    /// reported it; nothing ends while the list is unreadable.
    public static func make(
        detected: [DetectedSession],
        sessions: [WorkSession],
        processes: [ProcessTime]?
    ) -> DetectionChanges {
        let running = sessions.filter { $0.state != .finished }
        let isDetected = { (id: String) in id.hasPrefix(DetectionRules.idPrefix) }
        let alive = processes.map { list in
            Dictionary(list.map { ($0.pid, $0.startTime) }, uniquingKeysWith: { first, _ in first })
        }
        // A process exited when its number is gone or now belongs to a process that started later.
        let exited = { (process: WorkSession.Process) -> Bool in
            guard let alive else { return false }
            guard let startTime = alive[process.pid] else { return true }
            return process.startTime.map { $0 != startTime } ?? false
        }
        let isHooked = { (id: String) in id.hasPrefix(CommandLineService.hookIDPrefix) }
        let endedByHook = sessions.filter { $0.state == .finished && isHooked($0.id) }.compactMap(\.process)
        let reported = running.filter { !isDetected($0.id) }.compactMap(\.process)
        let ended = running.filter { session in
            !isDetected(session.id) && session.process.map(exited) == true
        }
        // Only a reported process that still runs hides a detected one, so a new process with a
        // reused number shows at once.
        let reportedPIDs = Set(reported.filter { !exited($0) }.map(\.pid))
        let endedPIDs = Set(endedByHook.filter { !exited($0) }.map(\.pid))
        let begin = detected.compactMap { session -> DetectedSession? in
            guard let process = session.process else { return session }
            if reportedPIDs.contains(process.pid) { return nil }
            guard endedPIDs.contains(process.pid) else { return session }
            // After the turn, only a background command or a sleep request it holds is work.
            guard session.childrenBusy else { return nil }
            return DetectedSession(
                id: session.id,
                kind: session.kind,
                name: session.name,
                projectFolder: session.projectFolder,
                state: .working,
                process: session.process,
                subject: session.subject,
                childrenBusy: true,
                quietFor: session.quietFor
            )
        }
        let shown = Set(begin.map(\.id))
        let finish = running.filter { isDetected($0.id) && !shown.contains($0.id) }.map(\.id) + ended.map(\.id)
        let agent = { (session: WorkSession) -> DetectedSession? in
            guard isHooked(session.id), let process = session.process, !exited(process) else { return nil }
            return detected.first { found in
                guard let seen = found.process else { return false }
                return seen.pid == process.pid && (process.startTime == nil || seen.startTime == process.startTime)
            }
        }
        let work = running.filter { $0.state == .waiting && agent($0)?.childrenBusy == true }.map(\.id)
        let rest = running.filter { session in
            guard session.state == .working, let found = agent(session) else { return false }
            return found.quietFor >= DetectionRules.hookQuietLimit
        }.map(\.id)
        return DetectionChanges(begin: begin, finish: finish, work: work, rest: rest)
    }
}
