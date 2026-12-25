import Foundation

public struct HiveDeckSwarmStatus: Equatable, Sendable {
    public let isAvailable: Bool
    public let appURL: URL?
    public let summary: String
    public let linkedPeerCount: Int

    public init(isAvailable: Bool, appURL: URL?, summary: String, linkedPeerCount: Int) {
        self.isAvailable = isAvailable
        self.appURL = appURL
        self.summary = summary
        self.linkedPeerCount = linkedPeerCount
    }

    public static let unavailable = HiveDeckSwarmStatus(
        isAvailable: false,
        appURL: nil,
        summary: "HiveDeck not installed",
        linkedPeerCount: 0
    )
}

public enum HiveDeckStatusBridge {
    /// Read-only optional probe for HiveDeck. Never writes to HiveDeck and never blocks OpsDeck if absent.
    public static func probe(customAppPaths: [String]? = nil) -> HiveDeckSwarmStatus {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = customAppPaths ?? [
            "/Applications/HiveDeck.app",
            "\(home)/Applications/HiveDeck.app"
        ]
        guard let foundPath = candidates.first(where: { fm.fileExists(atPath: $0) }) else {
            return .unavailable
        }

        let appURL = URL(fileURLWithPath: foundPath)
        let statePath = "\(home)/Library/Application Support/HiveDeck/fleet-state.json"
        if let data = try? Data(contentsOf: URL(fileURLWithPath: statePath)),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let peers = obj["peers"] as? [[String: Any]] {
            let count = peers.count + 1
            let label = peers.isEmpty ? "Local HiveDeck ready · read-only status" : "Swarm linked (\(count) Macs) · read-only status"
            return HiveDeckSwarmStatus(isAvailable: true, appURL: appURL, summary: label, linkedPeerCount: peers.count)
        }

        return HiveDeckSwarmStatus(
            isAvailable: true,
            appURL: appURL,
            summary: "HiveDeck installed · read-only status",
            linkedPeerCount: 0
        )
    }
}
