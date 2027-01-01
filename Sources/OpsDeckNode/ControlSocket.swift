import Foundation
import Darwin
import OpsDeckCore

/// How opsdeckctl reaches the node that runs on this Mac: a socket in the state folder, for this user only.
enum ControlSocket {
    static func path(in directory: URL) -> String {
        directory.appendingPathComponent("control.sock").path
    }

    static func open() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw failure("create") }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        return fd
    }

    static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) throws -> T {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw NodeCommandError("The state folder path is too long for a control socket: \(path)")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    static func failure(_ step: String) -> NodeCommandError {
        NodeCommandError("Could not \(step) the control socket: \(String(cString: strerror(errno)))")
    }

    /// Sets the time limit for one read or write, and turns a closed connection into an error.
    static func prepare(_ fd: Int32, seconds: Int) {
        var limit = timeval(tv_sec: seconds, tv_usec: 0)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    static func readAll(_ fd: Int32, limit: Int) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count < 0 { return nil }
            if count == 0 { return data }
            data.append(contentsOf: buffer.prefix(count))
            if data.count > limit { return nil }
        }
    }

    static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = write(fd, bytes.baseAddress! + sent, bytes.count - sent)
                if count <= 0 { return false }
                sent += count
            }
            return true
        }
    }
}

/// Lets opsdeckctl use a running node. It keeps the claim, because only the one node may own the socket.
@MainActor
public final class ControlServer {
    private let claim: NodeClaim
    private let path: String
    private let source: DispatchSourceRead

    public init(node: FleetNodeController, kind: NodeKind, claim: NodeClaim) throws {
        let path = ControlSocket.path(in: node.store.directoryURL)
        let fd = try ControlSocket.open()
        unlink(path) // left by a crash; the claim proves that no other node uses it
        let bound = try ControlSocket.withAddress(path) { Darwin.bind(fd, $0, $1) }
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 8) == 0 else {
            let error = ControlSocket.failure("open")
            close(fd)
            throw error
        }
        let runner = NodeCommandRunner(node: node, kind: kind)
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "com.opsdeck.control"))
        source.setEventHandler { @Sendable in
            let connection = accept(fd, nil, nil)
            guard connection >= 0 else { return }
            Self.serve(connection, with: runner)
        }
        source.setCancelHandler { @Sendable in close(fd) }
        source.resume()
        self.path = path
        self.claim = claim
    }

    public func stop() {
        guard !source.isCancelled else { return }
        source.cancel()
        unlink(path)
    }

    private nonisolated static func serve(_ connection: Int32, with runner: NodeCommandRunner) {
        ControlSocket.prepare(connection, seconds: 5)
        var user: uid_t = 0
        var group: gid_t = 0
        guard getpeereid(connection, &user, &group) == 0, user == getuid(),
              let data = ControlSocket.readAll(connection, limit: 65_536),
              let request = try? JSONDecoder().decode(NodeRequest.self, from: data) else {
            close(connection)
            return
        }
        Task { @MainActor in
            if let reply = try? JSONEncoder().encode(await runner.runAsync(request)) {
                _ = ControlSocket.writeAll(connection, reply)
            }
            close(connection)
        }
    }
}

public enum ControlClient {
    /// Sends a request to the running node. Nil means that no node answers on the socket.
    public static func send(_ request: NodeRequest, directory: URL) throws -> NodeReply? {
        let fd = try ControlSocket.open()
        defer { close(fd) }
        let connected = try ControlSocket.withAddress(ControlSocket.path(in: directory)) { connect(fd, $0, $1) }
        guard connected == 0 else { return nil }
        ControlSocket.prepare(fd, seconds: 15)
        guard ControlSocket.writeAll(fd, try JSONEncoder().encode(request)),
              shutdown(fd, SHUT_WR) == 0,
              let data = ControlSocket.readAll(fd, limit: 4_194_304),
              let reply = try? JSONDecoder().decode(NodeReply.self, from: data) else {
            throw NodeCommandError("The running OpsDeck node did not answer. Check opsdeckctl status before you repeat a change.")
        }
        return reply
    }
}
