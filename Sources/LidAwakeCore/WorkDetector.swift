import Darwin
import Foundation
import LidAwakeShared

public protocol WorkScanSource: Sendable {
    func read(watchedAppPaths: [String]) -> ScanReading
}

/// Scans the Mac every few seconds, whatever the switch says, and keeps the detected sessions in the
/// registry current. Needs no setup: it reads only what any program of the user may read.
@MainActor
public final class WorkDetector {
    public static let interval: TimeInterval = 10

    private let registry: SessionRegistry
    private let source: WorkScanSource
    private let watchedAppPaths: @MainActor () -> [String]
    private let sleep: @Sendable () async throws -> Void
    private var rules = DetectionRules()
    private var task: Task<Void, Never>?

    public init(
        registry: SessionRegistry,
        source: WorkScanSource = SystemWorkScan(),
        watchedAppPaths: @escaping @MainActor () -> [String],
        sleep: @escaping @Sendable () async throws -> Void = {
            try await Task.sleep(nanoseconds: UInt64(WorkDetector.interval * 1_000_000_000))
        }
    ) {
        self.registry = registry
        self.source = source
        self.watchedAppPaths = watchedAppPaths
        self.sleep = sleep
    }

    public func start() {
        guard task == nil else { return }
        let sleep = self.sleep
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.scan()
                do { try await sleep() } catch { return }
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
    }

    /// Reads the Mac away from the main thread, then updates the registry.
    public func scan() async {
        let paths = watchedAppPaths()
        let source = self.source
        let reading = await Task.detached(priority: .utility) {
            source.read(watchedAppPaths: paths)
        }.value
        apply(reading)
    }

    func apply(_ reading: ScanReading) {
        guard let detected = rules.step(reading) else { return }
        let changes = DetectionChanges.make(detected: detected, sessions: registry.sessions, processes: reading.processes)
        // One publish per scan: a moment with no working session would end the hold or clear the
        // restart block while work goes on.
        registry.batch {
            for session in changes.begin {
                registry.begin(
                    id: session.id,
                    kind: session.kind,
                    name: session.name,
                    projectFolder: session.projectFolder,
                    state: session.state,
                    process: session.process,
                    subject: session.subject
                )
            }
            for id in changes.finish {
                registry.finish(id: id)
            }
            for id in changes.work {
                registry.update(id: id, state: .working)
            }
            for id in changes.rest {
                registry.update(id: id, state: .waiting)
            }
        }
    }
}

/// Reads processes, sleep assertions, the processor counter and the agents' working directories and
/// session logs with documented calls, as the user the app runs as.
public struct SystemWorkScan: WorkScanSource {
    private let ownPathPrefix: String?
    private let home: String

    public init(ownPathPrefix: String? = Bundle.main.bundleURL.path + "/", home: String = NSHomeDirectory()) {
        self.ownPathPrefix = ownPathPrefix
        self.home = home
    }

    public func read(watchedAppPaths: [String]) -> ScanReading {
        let time = TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
        let processes = SystemProcessTimes().read()
        var details: [Int32: AgentDetails] = [:]
        var claudeLogs: [String: Date?] = [:]
        for process in processes ?? [] {
            guard let kind = AgentKind.of(process) else { continue }
            let directory = Self.workingDirectory(of: process.pid)
            let log: Date?
            switch kind {
            case .claudeCode:
                log = directory.flatMap { directory in
                    if let cached = claudeLogs[directory] { return cached }
                    let modified = Self.newestLog(in: AgentLogs.claudeCodeFolder(for: directory, home: home))
                    claudeLogs[directory] = modified
                    return modified
                }
            case .codex:
                log = Self.openLog(of: process.pid, under: AgentLogs.codexFolder(home: home))
            case .t3Code:
                log = nil
            }
            details[process.pid] = AgentDetails(workingDirectory: directory, logModified: log)
        }
        return ScanReading(
            time: time,
            processes: processes,
            sleepRequests: try? SystemReadings.sleepRequests().get(),
            cpuBusySeconds: SystemReadings.cpuBusySeconds(),
            agentDetails: details,
            watchedAppPaths: watchedAppPaths,
            ownPathPrefix: ownPathPrefix,
            homeDirectory: home
        )
    }

    static func workingDirectory(of pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { bytes in
            String(cString: bytes.bindMemory(to: CChar.self).baseAddress!)
        }
        return path.isEmpty ? nil : path
    }

    /// The newest change to a `.jsonl` file in the folder.
    static func newestLog(in folder: String) -> Date? {
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        return files
            .filter { $0.pathExtension == "jsonl" }
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            .max()
    }

    /// The newest change to a `.jsonl` file the process holds open inside the folder.
    static func openLog(of pid: Int32, under folder: String) -> Date? {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return nil }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 16)
        let filled = fds.withUnsafeMutableBytes { proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count)) }
        guard filled > 0 else { return nil }
        var newest: Date?
        for fd in fds.prefix(Int(filled) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { continue }
            let path = withUnsafeBytes(of: &info.pvip.vip_path) { bytes in
                String(cString: bytes.bindMemory(to: CChar.self).baseAddress!)
            }
            guard path.hasPrefix(folder), path.hasSuffix(".jsonl") else { continue }
            let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
            if let modified, newest.map({ modified > $0 }) ?? true {
                newest = modified
            }
        }
        return newest
    }
}

/// Where the agents write their session logs.
public enum AgentLogs {
    /// Claude Code keeps one folder per working directory, named after the path with every character
    /// that is not a letter or digit turned into a dash.
    public static func claudeCodeFolder(for directory: String, home: String) -> String {
        let name = String(directory.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        return home + "/.claude/projects/" + name
    }

    public static func codexFolder(home: String) -> String {
        home + "/.codex/sessions/"
    }
}
