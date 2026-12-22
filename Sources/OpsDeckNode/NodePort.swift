import Foundation
import Darwin
import OpsDeckLink

/// What already uses the node's port on this Mac. The listener can share a port, so it does not notice by itself.
public enum NodePort {
    public enum Occupant: Equatable, Sendable {
        case opsDeck(name: String)
        case other
    }

    public static func occupant(of port: UInt16) -> Occupant? {
        guard accepts(port) else { return nil }
        let answer = Answer()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            answer.name = await OpsDeckLinkService.localNodeName(port: port)
            done.signal()
        }
        done.wait()
        return answer.name.map { .opsDeck(name: $0) } ?? .other
    }

    private static func accepts(_ port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
    }

    /// Written once before the semaphore signals, read after it.
    private final class Answer: @unchecked Sendable {
        var name: String?
    }
}
