import Foundation
import Darwin

/// What is running the fleet node, or using its saved state.
public enum NodeKind: String, Codable, Sendable {
    case windowed
    case headless
    /// A short opsdeckctl command that changes saved state while no node runs.
    case command

    public var label: String {
        switch self {
        case .windowed: return "the OpsDeck app"
        case .headless: return "opsdeckctl serve"
        case .command: return "an opsdeckctl command"
        }
    }
}

public struct NodeConflict: Error, LocalizedError, Equatable, Sendable {
    public let kind: NodeKind?
    public let pid: Int32?

    public var errorDescription: String? {
        let who = kind?.label ?? "another OpsDeck node"
        let process = pid.map { " (pid \($0))" } ?? ""
        switch kind {
        case .headless:
            return "OpsDeck is already running on this Mac: \(who)\(process). Stop it first with opsdeckctl agent uninstall if it starts at login, or with Control-C or kill\(pid.map { " \($0)" } ?? "")."
        case .windowed:
            return "OpsDeck is already running on this Mac: \(who)\(process). Quit it first."
        default:
            return "OpsDeck is already in use on this Mac by \(who)\(process)."
        }
    }
}

/// One node at a time for each saved state. The lock belongs to the process, so it is free again after a crash.
public final class NodeClaim: @unchecked Sendable {
    private struct Holder: Codable {
        var pid: Int32
        var kind: NodeKind
    }

    private let descriptor: Int32

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        close(descriptor)
    }

    public static func acquire(directory: URL, kind: NodeKind) throws -> NodeClaim {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("node.lock").path
        let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        // A command holds the lock for a moment only, so wait for it.
        for attempt in 0..<10 {
            if flock(fd, LOCK_EX | LOCK_NB) == 0 {
                if let data = try? JSONEncoder().encode(Holder(pid: getpid(), kind: kind)) {
                    ftruncate(fd, 0)
                    _ = data.withUnsafeBytes { pwrite(fd, $0.baseAddress, $0.count, 0) }
                }
                return NodeClaim(descriptor: fd)
            }
            if attempt > 1, currentHolder(fd)?.kind != .command { break }
            usleep(150_000)
        }
        let holder = currentHolder(fd)
        close(fd)
        throw NodeConflict(kind: holder?.kind, pid: holder?.pid)
    }

    private static func currentHolder(_ fd: Int32) -> Holder? {
        var buffer = [UInt8](repeating: 0, count: 512)
        let count = pread(fd, &buffer, buffer.count, 0)
        guard count > 0 else { return nil }
        return try? JSONDecoder().decode(Holder.self, from: Data(buffer.prefix(count)))
    }
}
