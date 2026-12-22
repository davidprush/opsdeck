import Foundation
import Darwin
import SystemConfiguration

/// Names and addresses at which other Macs can reach this one.
enum LocalNames {
    static func reachable() -> [String] {
        var names: [String] = []
        if let bonjour = SCDynamicStoreCopyLocalHostName(nil) as String? {
            names.append("\(bonjour).local")
        }
        // Not ProcessInfo.hostName, which can wait many seconds for DNS.
        var buffer = [UInt8](repeating: 0, count: Int(NI_MAXHOST))
        let status = buffer.withUnsafeMutableBytes { gethostname($0.baseAddress?.assumingMemoryBound(to: CChar.self), $0.count) }
        let host = status == 0 ? String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self) : ""
        if host.contains("."), host != "localhost", !names.contains(where: { $0.caseInsensitiveCompare(host) == .orderedSame }) {
            names.append(host)
        }
        return names + addresses()
    }

    private static func addresses() -> [String] {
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
            found.append("\(String(decoding: bytes, as: UTF8.self)) (\(String(cString: entry.pointee.ifa_name)))")
        }
        return found
    }
}
