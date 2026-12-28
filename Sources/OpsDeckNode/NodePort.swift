import Foundation
import Darwin
import OpsDeckLink

/// What already uses the node's port on this Mac. The listener can share a port, so it does not notice by itself.
public enum NodePort {
    public enum Occupant: Equatable, Sendable {
        case opsDeck(name: String)
        case other
    }

    /// Synchronous probe with a tight timeout cap (<= 1.0 s) for CLI commands.
    public static func occupant(of port: UInt16, timeoutSeconds: TimeInterval = 0.8) -> Occupant? {
        let capped = max(0.2, min(timeoutSeconds, 1.0))
        guard accepts(port, timeoutMs: 250) else { return nil }
        let answer = Answer()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            answer.name = await OpsDeckLinkService.localNodeName(port: port, timeoutSeconds: capped)
            done.signal()
        }
        _ = done.wait(timeout: .now() + capped + 0.15)
        return answer.name.map { .opsDeck(name: $0) } ?? .other
    }

    /// Asynchronous off-main-thread probe with a tight timeout cap (<= 1.0 s) for windowed app launch.
    public static func occupantAsync(of port: UInt16, timeoutSeconds: TimeInterval = 0.8) async -> Occupant? {
        let capped = max(0.2, min(timeoutSeconds, 1.0))
        let listening = await Task.detached(priority: .userInitiated) {
            accepts(port, timeoutMs: 250)
        }.value
        guard listening else { return nil }
        let name = await OpsDeckLinkService.localNodeName(port: port, timeoutSeconds: capped)
        return name.map { .opsDeck(name: $0) } ?? .other
    }

    private static func accepts(_ port: UInt16, timeoutMs: Int32) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")

        let rc = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc == 0 { return true }
        guard errno == EINPROGRESS else { return false }

        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let ready = poll(&pfd, 1, timeoutMs)
        guard ready > 0 else { return false }
        var soError: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &len) == 0 else { return false }
        return soError == 0
    }

    /// Written once before the semaphore signals, read after it.
    private final class Answer: @unchecked Sendable {
        var name: String?
    }
}
