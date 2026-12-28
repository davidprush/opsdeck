import Foundation
import Darwin
import Network
import SystemConfiguration
import OpsDeckCore

public struct DetectedInterface: Equatable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let displayName: String
    public let linkType: LinkType
    public let isUp: Bool
    public let estimatedBandwidthGbps: Double

    public init(
        name: String,
        displayName: String? = nil,
        linkType: LinkType,
        isUp: Bool,
        estimatedBandwidthGbps: Double
    ) {
        self.name = name
        self.displayName = displayName ?? name
        self.linkType = linkType
        self.isUp = isUp
        self.estimatedBandwidthGbps = estimatedBandwidthGbps
    }
}

public struct HardwareInterfaceDescriptor: Equatable, Sendable {
    public let bsdName: String
    public let interfaceType: String
    public let displayName: String

    public init(bsdName: String, interfaceType: String, displayName: String) {
        self.bsdName = bsdName
        self.interfaceType = interfaceType
        self.displayName = displayName
    }
}

public enum InterfaceClassifier {
    /// True for an address that only works on the Mac that reported it. Network adds the interface after "%".
    public static func isLoopbackAddress(_ host: String) -> Bool {
        let bare = host.split(separator: "%").first.map(String.init) ?? host
        return bare == "localhost" || bare == "::1" || bare.hasPrefix("127.")
    }

    /// Queries macOS SystemConfiguration for real BSD interface hardware types and display names.
    public static func systemHardwareMap() -> [String: HardwareInterfaceDescriptor] {
        guard let list = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else {
            return [:]
        }
        var map: [String: HardwareInterfaceDescriptor] = [:]
        for iface in list {
            guard let bsdName = SCNetworkInterfaceGetBSDName(iface) as String? else { continue }
            let typeStr = (SCNetworkInterfaceGetInterfaceType(iface) as String?) ?? ""
            let display = (SCNetworkInterfaceGetLocalizedDisplayName(iface) as String?) ?? bsdName
            map[bsdName.lowercased()] = HardwareInterfaceDescriptor(
                bsdName: bsdName,
                interfaceType: typeStr,
                displayName: display
            )
        }
        return map
    }

    /// Classifies an interface using a hardware descriptor map (from SCNetworkInterfaceCopyAll or test fixtures).
    /// Never assumes `bridge*` is Thunderbolt or `en0` is Wi-Fi without hardware confirmation.
    public static func classify(
        interfaceName: String,
        hardwareMap: [String: HardwareInterfaceDescriptor]? = nil
    ) -> LinkType {
        let lower = interfaceName.lowercased()
        if lower.hasPrefix("lo") {
            return .loopback
        }
        if lower.hasPrefix("utun") || lower.hasPrefix("ipsec") || lower.hasPrefix("ppp") || lower.hasPrefix("wg") {
            return .vpn
        }

        let map = hardwareMap ?? systemHardwareMap()
        if let hw = map[lower] {
            let typeLower = hw.interfaceType.lowercased()
            let displayLower = hw.displayName.lowercased()

            if typeLower == (kSCNetworkInterfaceTypeIEEE80211 as String).lowercased() ||
                displayLower.contains("wi-fi") || displayLower.contains("wifi") || displayLower.contains("airport") {
                return .wifi
            }
            if displayLower.contains("thunderbolt") {
                return .thunderbolt
            }
            if typeLower == "Bridge".lowercased() {
                // Non-Thunderbolt bridges (e.g. VM/Docker/ICS bridge100) are not Thunderbolt.
                return .unknown
            }
            if typeLower == (kSCNetworkInterfaceTypeEthernet as String).lowercased() ||
                displayLower.contains("ethernet") || displayLower.contains("lan") {
                return .ethernet
            }
        }

        // Pure name fallback when no SCNetworkInterface entry exists:
        if lower.contains("thunderbolt") {
            return .thunderbolt
        }
        if lower.hasPrefix("bridge") {
            // Do not blindly treat bridge0 / bridge100 as Thunderbolt without SCNetworkInterface confirmation.
            return .unknown
        }
        if lower.hasPrefix("en") {
            // Do not hardcode en0 as Wi-Fi (Mac mini / Studio use en0 for built-in Ethernet).
            return .ethernet
        }
        return .unknown
    }

    /// Classifies an active NWConnection path to determine the actual per-peer transport.
    public static func classify(
        path: NWPath?,
        hardwareMap: [String: HardwareInterfaceDescriptor]? = nil
    ) -> LinkType {
        guard let path else { return .unknown }
        let map = hardwareMap ?? systemHardwareMap()

        // First inspect available interfaces on the path with real hardware metadata.
        for iface in path.availableInterfaces {
            let byHardware = classify(interfaceName: iface.name, hardwareMap: map)
            if byHardware != .unknown {
                return byHardware
            }
            switch iface.type {
            case .wifi: return .wifi
            case .wiredEthernet: return .ethernet
            case .loopback: return .loopback
            case .other:
                if iface.name.lowercased().hasPrefix("utun") { return .vpn }
            default:
                break
            }
        }

        if path.usesInterfaceType(.loopback) { return .loopback }
        if path.usesInterfaceType(.wiredEthernet) { return .ethernet }
        if path.usesInterfaceType(.wifi) { return .wifi }
        return .unknown
    }

    public static func estimatedBandwidthGbps(for linkType: LinkType) -> Double {
        switch linkType {
        case .thunderbolt: return 40.0
        case .ethernet: return 1.0
        case .wifi: return 1.2
        case .vpn: return 0.5
        case .loopback: return 40.0
        case .unknown: return 0.5
        }
    }

    public static func activeInterfaces(
        hardwareMap: [String: HardwareInterfaceDescriptor]? = nil
    ) -> [DetectedInterface] {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return [] }
        defer { freeifaddrs(first) }

        let map = hardwareMap ?? systemHardwareMap()
        var seen: Set<String> = []
        var result: [DetectedInterface] = []
        var ptr: UnsafeMutablePointer<ifaddrs>? = first

        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            if let namePtr = current.pointee.ifa_name {
                let name = String(cString: namePtr)
                let family = current.pointee.ifa_addr?.pointee.sa_family
                if isUp && (family == UInt8(AF_INET) || family == UInt8(AF_INET6)) && !seen.contains(name) {
                    let kind = classify(interfaceName: name, hardwareMap: map)
                    if kind != .unknown {
                        seen.insert(name)
                        let display = map[name.lowercased()]?.displayName ?? name
                        result.append(DetectedInterface(
                            name: name,
                            displayName: display,
                            linkType: kind,
                            isUp: true,
                            estimatedBandwidthGbps: estimatedBandwidthGbps(for: kind)
                        ))
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }

        return result.sorted { $0.linkType.priority < $1.linkType.priority }
    }

    public static func preferredLinkType() -> LinkType {
        let active = activeInterfaces().filter { $0.linkType != .loopback }
        return active.first?.linkType ?? .wifi
    }

    public static func activeNonLoopbackLinkTypes() -> [LinkType] {
        let kinds = activeInterfaces().map(\.linkType).filter { $0 != .loopback && $0 != .unknown }
        var unique: [LinkType] = []
        for k in kinds where !unique.contains(k) { unique.append(k) }
        return unique
    }
}
