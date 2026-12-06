import Darwin
import Foundation

/// Where the app listens for the command line tool: a Unix domain socket in the app's support
/// folder, which only the user can open. No network port is involved.
public enum CommandLineSocket {
    public static func defaultPath(home: String = NSHomeDirectory()) -> String {
        (home as NSString).appendingPathComponent(
            "Library/Application Support/\(HelperConstants.appBundleIdentifier)/cli.sock"
        )
    }

    public enum Failure: Error, Equatable {
        /// A socket path longer than `sockaddr_un` holds.
        case pathTooLong(String)
        /// A system call failed with this errno.
        case system(String, Int32)

        public var message: String {
            switch self {
            case .pathTooLong(let path): return "socket path too long: \(path)"
            case .system(let call, let code): return "\(call): \(String(cString: strerror(code)))"
            }
        }
    }

    /// A connected socket to the app, closed on exec so a command run by the tool never holds it.
    public static func connect(to path: String) throws -> LineConnection {
        let descriptor = try makeSocket()
        do {
            try withAddress(path) { address, length in
                guard Darwin.connect(descriptor, address, length) == 0 else {
                    throw Failure.system("connect", errno)
                }
            }
        } catch {
            close(descriptor)
            throw error
        }
        return LineConnection(descriptor: descriptor)
    }

    /// A listening socket at `path`, readable and writable by the user only.
    public static func listen(at path: String) throws -> Int32 {
        let descriptor = try makeSocket()
        do {
            try withAddress(path) { address, length in
                guard bind(descriptor, address, length) == 0 else { throw Failure.system("bind", errno) }
            }
            guard chmod(path, 0o600) == 0 else { throw Failure.system("chmod", errno) }
            guard Darwin.listen(descriptor, 16) == 0 else { throw Failure.system("listen", errno) }
        } catch {
            close(descriptor)
            throw error
        }
        return descriptor
    }

    /// True when the process at the other end runs as this user.
    public static func peerIsSameUser(_ descriptor: Int32) -> Bool {
        var user: uid_t = 0
        var group: gid_t = 0
        return getpeereid(descriptor, &user, &group) == 0 && user == getuid()
    }

    private static func makeSocket() throws -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Failure.system("socket", errno) }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        var on: Int32 = 1
        // A write to a closed peer returns EPIPE instead of killing the process.
        _ = setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        return descriptor
    }

    private static func withAddress(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) throws -> Void) throws {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else { throw Failure.pathTooLong(path) }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        try withUnsafePointer(to: &address) { pointer in
            try pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                try body(address, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }
}

/// A socket that carries one JSON object per line, read and written with blocking calls.
public final class LineConnection {
    /// The longest line accepted; a status with many sessions stays far below it.
    public static let maximumLine = 1 << 20

    public let descriptor: Int32
    private var buffer = Data()
    private var isClosed = false

    public init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        close()
    }

    /// Makes a read or write that waits longer than `seconds` fail instead of blocking.
    public func setTimeout(_ seconds: Int) {
        var time = timeval(tv_sec: seconds, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        _ = setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &time, size)
        _ = setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &time, size)
    }

    public func close() {
        guard !isClosed else { return }
        isClosed = true
        Darwin.close(descriptor)
    }

    public func send<Value: Encodable>(_ value: Value) throws {
        var data = try CommandLineJSON.encoder().encode(value)
        data.append(0x0A)
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let written = write(descriptor, raw.baseAddress! + offset, raw.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw CommandLineSocket.Failure.system("write", errno)
                }
                offset += written
            }
        }
    }

    /// The next value, or nil once the other end closed the connection.
    public func receive<Value: Decodable>(_ type: Value.Type) throws -> Value? {
        guard let line = try readLine() else { return nil }
        return try CommandLineJSON.decoder().decode(type, from: line)
    }

    private func readLine() throws -> Data? {
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            if let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<newline]
                buffer = Data(buffer[buffer.index(after: newline)...])
                return Data(line)
            }
            guard buffer.count <= Self.maximumLine else {
                throw CommandLineSocket.Failure.system("read", EMSGSIZE)
            }
            let count = read(descriptor, &chunk, chunk.count)
            if count < 0 {
                if errno == EINTR { continue }
                throw CommandLineSocket.Failure.system("read", errno)
            }
            if count == 0 {
                return nil
            }
            buffer.append(contentsOf: chunk[0..<count])
        }
    }
}
