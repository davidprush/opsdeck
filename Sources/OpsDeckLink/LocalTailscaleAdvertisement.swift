import Foundation
import Darwin
import OpsDeckCore

/// This Mac's own Tailscale IPv4 addresses and MagicDNS name, for peers to store as alternates.
public enum LocalTailscaleAdvertisement {
    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var magic: String?
        var at = Date.distantPast
        var refreshing = false
        var waiters: [@Sendable (String?) -> Void] = []
    }
    private static let cache = Cache()

    /// Returns immediately. The Tailscale CLI is never run on the caller, and never under tests.
    public static func addresses() -> [String] {
        var found = localTailscaleIPv4s()
        if let magic = cachedMagicDNSName(), !found.contains(where: { $0.caseInsensitiveCompare(magic) == .orderedSame }) {
            found.append(magic)
        }
        return found
    }

    /// The last cached MagicDNS name. Starts a background refresh when the cache is stale.
    public static func cachedMagicDNSName() -> String? {
        cache.lock.lock()
        let magic = cache.magic
        let start = !skipCLI && !cache.refreshing && Date().timeIntervalSince(cache.at) >= 30
        if start { cache.refreshing = true }
        cache.lock.unlock()
        if start { refreshInBackground() }
        return magic
    }

    /// Waits for the shared cached lookup without blocking the calling actor.
    public static func magicDNSName() async -> String? {
        if skipCLI { return nil }
        return await withCheckedContinuation { continuation in
            cache.lock.lock()
            if !cache.refreshing && Date().timeIntervalSince(cache.at) < 30 {
                let magic = cache.magic
                cache.lock.unlock()
                continuation.resume(returning: magic)
                return
            }
            cache.waiters.append { continuation.resume(returning: $0) }
            let start = !cache.refreshing
            if start { cache.refreshing = true }
            cache.lock.unlock()
            if start { refreshInBackground() }
        }
    }

    private static func refreshInBackground() {
        DispatchQueue.global(qos: .utility).async {
            let name = magicDNS()
            cache.lock.lock()
            cache.magic = name
            cache.at = Date()
            cache.refreshing = false
            let waiters = cache.waiters
            cache.waiters = []
            cache.lock.unlock()
            for waiter in waiters { waiter(name) }
        }
    }

    private static var skipCLI: Bool {
        let info = ProcessInfo.processInfo
        if info.environment["OPSDECK_TEST_LOOPBACK"] == "1" { return true }
        let executable = info.arguments.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
        return ["swiftpm-testing-helper", "swiftpm-xctest-helper", "xctest"].contains(executable)
    }

    private static func localTailscaleIPv4s() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var found: [String] = []
        for entry in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let entry, let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            let flags = Int32(entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let bytes = text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            let ip = String(decoding: bytes, as: UTF8.self)
            if PeerAddressing.isTailscaleAddress(ip), !found.contains(ip) {
                found.append(ip)
            }
        }
        return found
    }

    private static func magicDNS() -> String? {
        let candidates = [
            "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
            "/usr/local/bin/tailscale",
            "/opt/homebrew/bin/tailscale"
        ]
        guard let tool = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["status", "--json"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(1.0)
        while process.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let me = json["Self"] as? [String: Any],
              var dns = me["DNSName"] as? String else { return nil }
        dns = dns.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !dns.isEmpty, PeerAddressing.isTailscaleAddress(dns) else { return nil }
        return dns
    }
}
