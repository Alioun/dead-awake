import Darwin
import Foundation
import LidAwakeShared

/// Listens on the command line tool's socket. Each connection gets a thread that reads one
/// request per line and answers it on the main actor, so the handler sees requests in order.
public final class CommandLineServer {
    public typealias Handler = @MainActor (CommandLineRequest, _ connection: Int) async -> CommandLineReply
    public typealias Closed = @MainActor (_ connection: Int) -> Void

    public enum StartError: Error, Equatable {
        /// Another copy of the app already answers on the socket.
        case alreadyServed
        case failed(String)
    }

    public let path: String
    private let handle: Handler
    private let closed: Closed
    private let lock = NSLock()
    private var listener: Int32 = -1
    private var nextConnection = 0
    private var connections: [Int: LineConnection] = [:]

    public init(path: String = CommandLineSocket.defaultPath(), handle: @escaping Handler, closed: @escaping Closed) {
        self.path = path
        self.handle = handle
        self.closed = closed
    }

    public func start() throws {
        let folder = (path as NSString).deletingLastPathComponent
        do {
            try FileManager.default.createDirectory(
                atPath: folder,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw StartError.failed(error.localizedDescription)
        }
        if let probe = try? CommandLineSocket.connect(to: path) {
            probe.close()
            throw StartError.alreadyServed
        }
        // Left by an earlier run that ended without removing it.
        unlink(path)
        let descriptor: Int32
        do {
            descriptor = try CommandLineSocket.listen(at: path)
        } catch let failure as CommandLineSocket.Failure {
            throw StartError.failed(failure.message)
        }
        lock.withLock { listener = descriptor }
        let thread = Thread { [self] in acceptConnections(on: descriptor) }
        thread.name = "dead-awake command line"
        thread.start()
    }

    /// Stops listening, closes every connection and removes the socket.
    public func stop() {
        // shutdown wakes the threads blocked in accept and read; they close their own descriptors.
        // A connection leaves the list under the lock before it closes, so every descriptor
        // shut down here is still open.
        let descriptor = lock.withLock { () -> Int32 in
            let descriptor = listener
            listener = -1
            for connection in connections.values {
                Darwin.shutdown(connection.descriptor, SHUT_RDWR)
            }
            return descriptor
        }
        guard descriptor >= 0 else { return }
        unlink(path)
        Darwin.shutdown(descriptor, SHUT_RDWR)
        Darwin.close(descriptor)
    }

    private func acceptConnections(on descriptor: Int32) {
        while true {
            let client = accept(descriptor, nil, nil)
            if client < 0 {
                if errno == EINTR || errno == ECONNABORTED { continue }
                return
            }
            guard CommandLineSocket.peerIsSameUser(client) else {
                Darwin.close(client)
                continue
            }
            _ = fcntl(client, F_SETFD, FD_CLOEXEC)
            var on: Int32 = 1
            _ = setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            let connection = LineConnection(descriptor: client)
            let id: Int? = lock.withLock {
                guard listener >= 0 else { return nil }
                nextConnection += 1
                connections[nextConnection] = connection
                return nextConnection
            }
            guard let id else {
                connection.close()
                return
            }
            let thread = Thread { [self] in serve(connection, id: id) }
            thread.name = "dead-awake command line \(id)"
            thread.start()
        }
    }

    private func serve(_ connection: LineConnection, id: Int) {
        defer {
            lock.withLock { connections[id] = nil }
            connection.close()
            let closed = self.closed
            Task { @MainActor in closed(id) }
        }
        while true {
            let reply: CommandLineReply
            do {
                guard let request = try connection.receive(CommandLineRequest.self) else { return }
                reply = answer(request, connection: id)
            } catch is DecodingError {
                reply = .refused(String(localized: "Dead Awake did not understand the request. The tool and the app may come from different builds."))
            } catch {
                return
            }
            guard (try? connection.send(reply)) != nil else { return }
        }
    }

    /// Blocks this connection's thread until the main actor has answered.
    private func answer(_ request: CommandLineRequest, connection: Int) -> CommandLineReply {
        let result = ReplyBox()
        let done = DispatchSemaphore(value: 0)
        let handle = self.handle
        Task { @MainActor in
            result.reply = await handle(request, connection)
            done.signal()
        }
        done.wait()
        return result.reply
    }
}

private final class ReplyBox: @unchecked Sendable {
    var reply: CommandLineReply = .done
}
