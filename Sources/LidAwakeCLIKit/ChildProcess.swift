import Darwin
import Foundation

/// How a command started by the tool ended.
enum ChildOutcome: Equatable {
    case exited(Int32)
    case signaled(Int32)
    case notFound
    case cannotExecute(Int32)

    /// The code a shell would report.
    var exitCode: Int32 {
        switch self {
        case .exited(let code): return code
        case .signaled(let signal): return 128 + signal
        case .notFound: return DeadAwakeTool.ExitCode.notFound
        case .cannotExecute: return DeadAwakeTool.ExitCode.cannotExecute
        }
    }
}

enum ChildProcess {
    /// Signals the child gets back at their default action, whatever the tool does with them.
    private static let resetSignals = [SIGINT, SIGQUIT, SIGTERM, SIGHUP, SIGPIPE]

    /// Runs `arguments`, found through `PATH`, and waits for it.
    ///
    /// The child shares the terminal, so Control-C and Control-\ reach it from the terminal
    /// directly; the tool ignores them meanwhile and outlives the child to finish the session.
    /// SIGTERM and SIGHUP sent to the tool alone are passed on to the child.
    /// `quiet` sends the child's output to /dev/null and leaves the signals alone.
    static func run(_ arguments: [String], environment: [String]? = nil, quiet: Bool = false) -> ChildOutcome {
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var defaults = sigset_t()
        sigemptyset(&defaults)
        for signal in resetSignals {
            sigaddset(&defaults, signal)
        }
        var mask = sigset_t()
        sigemptyset(&mask)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setsigmask(&attributes, &mask)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        if quiet {
            posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
            posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        }

        let argv = arguments.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        let variables = environment ?? ProcessInfo.processInfo.environment.map { "\($0.key)=\($0.value)" }
        let envp = variables.map { strdup($0) } + [nil]
        defer { envp.forEach { free($0) } }

        if !quiet {
            Darwin.signal(SIGINT, SIG_IGN)
            Darwin.signal(SIGQUIT, SIG_IGN)
            Darwin.signal(SIGTERM, SIG_IGN)
            Darwin.signal(SIGHUP, SIG_IGN)
        }
        defer {
            if !quiet {
                for signal in [SIGINT, SIGQUIT, SIGTERM, SIGHUP] {
                    Darwin.signal(signal, SIG_DFL)
                }
            }
        }

        var pid: pid_t = 0
        let result = argv.withUnsafeBufferPointer { argvBuffer -> Int32 in
            let argvPointer = UnsafeMutablePointer(mutating: argvBuffer.baseAddress!)
            return envp.withUnsafeBufferPointer { envBuffer in
                posix_spawnp(&pid, arguments[0], &actions, &attributes, argvPointer, UnsafeMutablePointer(mutating: envBuffer.baseAddress!))
            }
        }
        if result == ENOENT {
            return .notFound
        }
        guard result == 0 else {
            return .cannotExecute(result)
        }

        let forwarders: [DispatchSourceSignal] = quiet ? [] : [SIGTERM, SIGHUP].map { signal in
            let source = DispatchSource.makeSignalSource(signal: signal, queue: .global())
            source.setEventHandler { kill(pid, signal) }
            source.resume()
            return source
        }
        defer { forwarders.forEach { $0.cancel() } }

        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 {
            guard errno == EINTR else { return .cannotExecute(errno) }
        }
        let signal = status & 0x7F
        if signal == 0 {
            return .exited((status >> 8) & 0xFF)
        }
        return .signaled(signal)
    }
}
