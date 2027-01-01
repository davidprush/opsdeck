import Foundation

public enum OpsDeckConstants {
    public static let defaultPort: UInt16 = 47921
    public static let bonjourServiceType: String = "_opsdeck._tcp"
    public static let missThresholdForOffline: Int = 3
    public static let probeIntervalSeconds: TimeInterval = 3.0
    public static let bundleIdentifier: String = "com.opsdeck.app"
    public static let appVersion: String = "2.0.6"
}

public enum LinkType: String, Codable, CaseIterable, Sendable {
    case thunderbolt
    case ethernet
    case wifi
    case vpn
    case tailscale
    case loopback
    case unknown

    public var badgeLabel: String {
        switch self {
        case .thunderbolt: return "THUNDERBOLT"
        case .ethernet: return "ETHERNET"
        case .wifi: return "WI-FI"
        case .vpn: return "VPN"
        case .tailscale: return "TAILSCALE"
        case .loopback: return "LOCAL"
        case .unknown: return "LINK"
        }
    }

    public var viaLabel: String {
        switch self {
        case .thunderbolt: return "VIA TB"
        case .ethernet: return "VIA ETH"
        case .wifi: return "VIA WI-FI"
        case .vpn: return "VIA VPN"
        case .tailscale: return "VIA TAILSCALE"
        case .loopback: return "LOCAL"
        case .unknown: return "LINK"
        }
    }

    public var lastViaLabel: String {
        switch self {
        case .thunderbolt: return "LAST TB"
        case .ethernet: return "LAST ETH"
        case .wifi: return "LAST WI-FI"
        case .vpn: return "LAST VPN"
        case .tailscale: return "LAST TAILSCALE"
        case .loopback: return "LOCAL"
        case .unknown: return "LAST SEEN"
        }
    }

    public var priority: Int {
        switch self {
        case .thunderbolt: return 0
        case .ethernet: return 1
        case .wifi: return 2
        case .vpn: return 3
        case .tailscale: return 3
        case .loopback: return 4
        case .unknown: return 5
        }
    }
}

public enum NodeReachability: String, Codable, Sendable {
    case online
    case checking
    case unavailable
}

public enum ThermalLevel: String, Codable, Sendable {
    case nominal
    case fair
    case serious
    case critical

    public var label: String {
        switch self {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        }
    }
}

public struct MountedVolumeInfo: Codable, Equatable, Identifiable, Sendable {
    public var id: String { mountPath }
    public var name: String
    public var mountPath: String
    public var totalGB: Double
    public var availableGB: Double

    public init(name: String, mountPath: String, totalGB: Double, availableGB: Double) {
        self.name = name
        self.mountPath = mountPath
        self.totalGB = max(0, totalGB)
        self.availableGB = max(0, availableGB)
    }

    public var usedGB: Double { max(0, totalGB - availableGB) }
    public var usedPercent: Double {
        guard totalGB > 0 else { return 0 }
        return min(100, max(0, (usedGB / totalGB) * 100.0))
    }
}

public struct NodeTelemetrySnapshot: Codable, Equatable, Sendable {
    public var cpuPercent: Double
    public var ramUsedGB: Double
    public var ramTotalGB: Double
    public var swapUsedGB: Double
    public var swapTotalGB: Double
    public var gpuPercent: Double
    public var thermal: ThermalLevel
    public var uptimeSeconds: TimeInterval
    public var volumes: [MountedVolumeInfo]
    public var sampledAt: Date

    public init(
        cpuPercent: Double = 0,
        ramUsedGB: Double = 0,
        ramTotalGB: Double = 16,
        swapUsedGB: Double = 0,
        swapTotalGB: Double = 0,
        gpuPercent: Double = 0,
        thermal: ThermalLevel = .nominal,
        uptimeSeconds: TimeInterval = 0,
        volumes: [MountedVolumeInfo] = [],
        sampledAt: Date = Date()
    ) {
        self.cpuPercent = min(100, max(0, cpuPercent))
        self.ramUsedGB = max(0, ramUsedGB)
        self.ramTotalGB = max(1, ramTotalGB)
        self.swapUsedGB = max(0, swapUsedGB)
        self.swapTotalGB = max(0, swapTotalGB)
        self.gpuPercent = min(100, max(0, gpuPercent))
        self.thermal = thermal
        self.uptimeSeconds = max(0, uptimeSeconds)
        self.volumes = volumes
        self.sampledAt = sampledAt
    }

    public var ramFreeGB: Double {
        max(0, ramTotalGB - ramUsedGB)
    }

    public var ramUsageRatio: Double {
        min(1, max(0, ramUsedGB / max(1, ramTotalGB)))
    }

    public var swapUsageRatio: Double {
        if swapTotalGB > 0 {
            return min(1, max(0, swapUsedGB / swapTotalGB))
        }
        return min(1, max(0, swapUsedGB / 2.0))
    }

    public var uptimeFormatted: String {
        let totalMinutes = Int(uptimeSeconds / 60)
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let mins = totalMinutes % 60
        if days > 0 {
            return "up \(days)d \(hours)h"
        }
        if hours > 0 {
            return "up \(hours)h \(mins)m"
        }
        return "up \(max(1, mins))m"
    }
}

extension FleetNode {
    /// Text of the link pill while this Mac is offline. Records saved before Tailscale had its own
    /// type can still say Wi-Fi, so the recorded link detail and the last working address also count.
    public var offlineLinkLabel: String {
        if linkType == .loopback || linkType == .tailscale { return linkType.lastViaLabel }

        func isTailscale(_ address: String) -> Bool {
            let bare = address.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? address
            return PeerAddressing.isTailscaleAddress(bare)
        }

        if linkDetail == "via Tailscale" || linkDetail == "via TAILSCALE" || linkDetail.hasPrefix("via TAILSCALE to ") {
            return LinkType.tailscale.lastViaLabel
        }
        if !isLocal {
            // Without a user-set order, the host address is the endpoint that last worked.
            if addressOrderLocked != true && isTailscale(hostAddress) {
                return LinkType.tailscale.lastViaLabel
            }
            let addresses = ([hostAddress] + alternateAddresses)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !addresses.isEmpty && addresses.allSatisfy(isTailscale) {
                return LinkType.tailscale.lastViaLabel
            }
        }
        if linkType != .unknown { return linkType.lastViaLabel }
        // No stored type: recover it from the recorded detail, if that detail names one.
        for candidate in LinkType.allCases where candidate != .unknown && candidate != .loopback {
            if linkDetail == "via \(candidate.badgeLabel)" || linkDetail.hasPrefix("via \(candidate.badgeLabel) to ") {
                return candidate.lastViaLabel
            }
        }
        return LinkType.unknown.lastViaLabel
    }
}

public struct FleetNode: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var displayName: String
    public var customLabel: String?
    public var chipName: String
    public var coreSummary: String
    public var hardwareSummary: String
    public var memoryTotalGB: Double
    public var hostAddress: String
    public var alternateAddresses: [String]
    /// True when the user set the address order. Sticky success must not rewrite that order.
    public var addressOrderLocked: Bool?
    /// Earlier display names, kept only as discovery aliases after a rename.
    public var nameAliases: [String]?
    /// Latest name this peer reported for itself. Used to refresh a stale saved display name.
    public var reportedName: String?
    public var port: UInt16
    public var linkType: LinkType
    public var linkDetail: String
    public var linkRTTMs: Double
    public var tlsFingerprint: String
    public var publicKeyBase64: String
    public var isLocal: Bool
    public var reachability: NodeReachability
    public var consecutiveMisses: Int
    public var lastSeen: Date
    public var telemetry: NodeTelemetrySnapshot
    /// True when the Mac last reported that it runs headless, via opsdeckctl serve. Nil when unknown.
    public var runsHeadless: Bool?
    /// True only when runsHeadless came from the Mac's own signed node-kind statement, or is this Mac's own kind.
    public var kindVerified: Bool?

    public init(
        id: String,
        displayName: String,
        customLabel: String? = nil,
        chipName: String,
        coreSummary: String = "",
        hardwareSummary: String = "",
        memoryTotalGB: Double,
        hostAddress: String = "127.0.0.1",
        alternateAddresses: [String] = [],
        addressOrderLocked: Bool? = nil,
        nameAliases: [String]? = nil,
        reportedName: String? = nil,
        port: UInt16 = OpsDeckConstants.defaultPort,
        linkType: LinkType = .ethernet,
        linkDetail: String = "",
        linkRTTMs: Double = 0,
        tlsFingerprint: String = "",
        publicKeyBase64: String = "",
        isLocal: Bool = false,
        reachability: NodeReachability = .online,
        consecutiveMisses: Int = 0,
        lastSeen: Date = Date(),
        telemetry: NodeTelemetrySnapshot = NodeTelemetrySnapshot(),
        runsHeadless: Bool? = nil,
        kindVerified: Bool? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.customLabel = customLabel
        self.chipName = chipName
        self.coreSummary = coreSummary
        self.hardwareSummary = hardwareSummary
        self.memoryTotalGB = memoryTotalGB
        self.hostAddress = hostAddress
        self.alternateAddresses = alternateAddresses
        self.addressOrderLocked = addressOrderLocked
        self.nameAliases = nameAliases
        self.reportedName = reportedName
        self.port = port
        self.linkType = linkType
        self.linkDetail = linkDetail
        self.linkRTTMs = linkRTTMs
        self.tlsFingerprint = tlsFingerprint
        self.publicKeyBase64 = publicKeyBase64
        self.isLocal = isLocal
        self.reachability = reachability
        self.consecutiveMisses = consecutiveMisses
        self.lastSeen = lastSeen
        self.telemetry = telemetry
        self.runsHeadless = runsHeadless
        self.kindVerified = kindVerified
    }

    /// The card label for a Mac that runs headless, or nil.
    public var headlessLabel: String? {
        runsHeadless == true ? "HEADLESS" : nil
    }

    /// The kind pill on the fleet card.
    /// This Mac knows its own kind: HEADLESS only when it runs headless.
    /// A linked Mac shows HEADLESS only for a verified headless statement, nothing for a verified windowed one,
    /// and KIND UNKNOWN when no signed statement confirmed its kind.
    public var cardKindLabel: String? {
        if isLocal {
            return runsHeadless == true ? "HEADLESS" : nil
        }
        guard kindVerified == true, let runsHeadless else { return "KIND UNKNOWN" }
        return runsHeadless ? "HEADLESS" : nil
    }

    public var effectiveName: String {
        if let custom = customLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        return displayName
    }

    public var isOnline: Bool {
        isLocal || reachability == .online
    }

    public var isChecking: Bool {
        !isLocal && reachability == .checking
    }

    public var monogram: String {
        let parts = effectiveName.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" })
        if parts.count >= 2 {
            let a = parts[0].prefix(1)
            let b = parts[1].prefix(1)
            return "\(a)\(b)".uppercased()
        }
        return String(effectiveName.prefix(2)).uppercased()
    }

    public func lastSeenLabel(relativeTo now: Date = Date()) -> String {
        let delta = max(0, Int(now.timeIntervalSince(lastSeen)))
        if delta < 60 { return "just now" }
        if delta < 3600 { return "\(delta / 60) min ago" }
        if delta < 86400 { return "\(delta / 3600)h ago" }
        return "\(delta / 86400)d ago"
    }
}

public enum EventTone: String, Codable, Sendable {
    case info
    case success
    case warning
    case error
}

public struct FleetEvent: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var timestamp: Date
    public var message: String
    public var tone: EventTone

    public init(id: UUID = UUID(), timestamp: Date = Date(), message: String, tone: EventTone = .info) {
        self.id = id
        self.timestamp = timestamp
        self.message = message
        self.tone = tone
    }

    public func relativeTime(now: Date = Date()) -> String {
        let delta = max(0, Int(now.timeIntervalSince(timestamp)))
        if delta < 45 { return "just now" }
        if delta < 3600 { return "\(delta / 60) min ago" }
        if delta < 86400 { return "\(delta / 3600) h ago" }
        let days = delta / 86400
        return days == 1 ? "1 day ago" : "\(days) days ago"
    }
}
