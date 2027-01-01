import Foundation

/// Address helpers for ordered peer endpoints. Examples in source stay generic.
public enum PeerAddressing {
    public static func isTailscaleAddress(_ host: String) -> Bool {
        let value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasSuffix(".ts.net") { return true }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        let octets = parts.compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else { return false }
        return octets[0] == 100 && (64...127).contains(octets[1])
    }

    /// Comma, semicolon, or newline separated addresses, in the order the user wrote them.
    public static func parseOrderedList(_ raw: String) -> [String] {
        raw.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" || $0 == "\r" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public static func orderedUnique(_ addresses: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for address in addresses {
            let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed.lowercased()).inserted {
                result.append(trimmed)
            }
        }
        return result
    }
}

/// Optional private address book. Personal hostnames stay in this untracked file, never in source.
public struct PrivateFleetAddressBook: Codable, Equatable, Sendable {
    public var peers: [String: [String]]

    public init(peers: [String: [String]] = [:]) {
        self.peers = peers
    }

    public static func load(from directory: URL) -> PrivateFleetAddressBook? {
        let url = directory.appendingPathComponent("fleet-addresses.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(PrivateFleetAddressBook.self, from: data)
    }
}
