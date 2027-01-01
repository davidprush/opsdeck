import Foundation
import Darwin
import OpsDeckCore
import OpsDeckLink

public struct DoctorCheck: Codable, Equatable, Identifiable, Sendable {
    public enum Status: String, Codable, Sendable {
        case pass
        case warn
        case fail
    }

    public var id: String { name }
    public var name: String
    public var status: Status
    public var summary: String
    public var remediation: String?

    public init(name: String, status: Status, summary: String, remediation: String? = nil) {
        self.name = name
        self.status = status
        self.summary = summary
        self.remediation = remediation
    }
}

public struct DoctorReport: Codable, Equatable, Sendable {
    public var checkedAt: Date
    public var port: UInt16
    public var checks: [DoctorCheck]

    public init(checkedAt: Date = Date(), port: UInt16 = OpsDeckConstants.defaultPort, checks: [DoctorCheck]) {
        self.checkedAt = checkedAt
        self.port = port
        self.checks = checks
    }

    public var overallPassed: Bool {
        checks.allSatisfy { $0.status != .fail }
    }

    public var formattedText: String {
        var lines: [String] = ["OpsDeck Doctor (port \(port)):"]
        for c in checks {
            let tag: String
            switch c.status {
            case .pass: tag = "[PASS]"
            case .warn: tag = "[WARN]"
            case .fail: tag = "[FAIL]"
            }
            lines.append("  \(tag) \(c.name): \(c.summary)")
            if let rem = c.remediation, !rem.isEmpty {
                lines.append("         Fix: \(rem)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

public enum NodeDoctor {
    /// Runs read-only local diagnostics (zero admin prompts): codesign, port listener,
    /// macOS Application Firewall (socketfilterfw), LaunchAgent/LaunchDaemon, and active interfaces.
    public static func run(
        executableURL: URL? = nil,
        port: UInt16 = OpsDeckConstants.defaultPort
    ) -> DoctorReport {
        let exec = (executableURL ?? Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
        var checks: [DoctorCheck] = []

        checks.append(checkCodesign(executable: exec))
        checks.append(checkListener(port: port))
        checks.append(checkFirewall(executable: exec))
        checks.append(checkAutoStart(executable: exec))
        checks.append(checkInterfaces())
        checks.append(checkVPNDefaultRoute())

        return DoctorReport(checkedAt: Date(), port: port, checks: checks)
    }

    static func checkCodesign(executable: URL) -> DoctorCheck {
        let target: URL
        if let appRange = executable.path.range(of: ".app/") {
            target = URL(fileURLWithPath: String(executable.path[..<appRange.upperBound].dropLast()))
        } else {
            target = executable
        }
        let res = runTool("/usr/bin/codesign", ["--verify", "--deep", "--strict", target.path])
        if res.status == 0 {
            return DoctorCheck(name: "Code Signature", status: .pass, summary: "Valid signature on \(target.lastPathComponent)")
        }
        return DoctorCheck(
            name: "Code Signature",
            status: .warn,
            summary: "Signature verification returned status \(res.status) for \(target.lastPathComponent)",
            remediation: "Reinstall OpsDeck.app from OpsDeck-2.0.0.dmg or re-sign locally."
        )
    }

    static func checkListener(port: UInt16) -> DoctorCheck {
        let reachable = isLocalPortReachable(port: port)
        if reachable {
            return DoctorCheck(name: "Listener (TCP \(port))", status: .pass, summary: "Listening and accepting local TCP connections on port \(port)")
        }
        return DoctorCheck(
            name: "Listener (TCP \(port))",
            status: .warn,
            summary: "No service is currently listening on localhost:\(port)",
            remediation: "Open OpsDeck.app or start headless mode with: opsdeckctl agent install (or sudo opsdeckctl daemon install --user $USER)"
        )
    }

    static func checkFirewall(executable: URL) -> DoctorCheck {
        let stateRes = runTool("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"])
        let stateText = stateRes.output
        let enabled = stateText.lowercased().contains("enabled")
        if !enabled {
            return DoctorCheck(
                name: "Application Firewall",
                status: .pass,
                summary: "macOS Application Firewall is disabled (incoming port 47921 is not blocked by socketfilterfw)"
            )
        }
        let listRes = runTool("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--listapps"])
        let listText = listRes.output
        let hasOpsDeck = listText.contains("OpsDeck") || listText.contains("opsdeckctl")
        let blocked = hasOpsDeck && listText.lowercased().contains("block") && !listText.lowercased().contains("allow incoming connections")
        if hasOpsDeck && !blocked {
            return DoctorCheck(
                name: "Application Firewall",
                status: .pass,
                summary: "Enabled, and OpsDeck is listed in socketfilterfw"
            )
        }
        let cmd = LaunchDaemon.firewallAllowCommand(binaryPath: executable.path)
        return DoctorCheck(
            name: "Application Firewall",
            status: .warn,
            summary: "macOS Application Firewall is enabled and OpsDeck may need an explicit allow rule",
            remediation: cmd
        )
    }

    static func checkAutoStart(executable: URL) -> DoctorCheck {
        let agent = LaunchAgent(executable: executable)
        let daemon = LaunchDaemon(executable: executable)
        if daemon.isLoaded {
            return DoctorCheck(name: "Headless Auto-Start", status: .pass, summary: "Boot-time LaunchDaemon is installed and running")
        }
        if agent.isLoaded {
            return DoctorCheck(name: "Headless Auto-Start", status: .pass, summary: "Per-user LaunchAgent is installed and running")
        }
        if daemon.isInstalled {
            return DoctorCheck(name: "Headless Auto-Start", status: .warn, summary: "LaunchDaemon plist exists but is not loaded")
        }
        if agent.isInstalled {
            return DoctorCheck(name: "Headless Auto-Start", status: .warn, summary: "LaunchAgent plist exists but is not loaded")
        }
        return DoctorCheck(
            name: "Headless Auto-Start",
            status: .pass,
            summary: "Not installed (windowed app mode; optional for desktop Macs)"
        )
    }

    static func checkInterfaces() -> DoctorCheck {
        let active = InterfaceClassifier.activeInterfaces().filter { $0.linkType != .loopback }
        if active.isEmpty {
            return DoctorCheck(name: "Network Interfaces", status: .warn, summary: "No active non-loopback network interfaces detected")
        }
        let summary = active.map { "\($0.name) (\($0.linkType.badgeLabel))" }.joined(separator: ", ")
        return DoctorCheck(name: "Network Interfaces", status: .pass, summary: summary)
    }

    private static func isLocalPortReachable(port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var tv = timeval(tv_sec: 0, tv_usec: 300_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
        return ok
    }


    /// Warns when a VPN utun owns the default route and that interface is not Tailscale.
    static func checkVPNDefaultRoute() -> DoctorCheck {
        let result = runTool("/sbin/route", ["-n", "get", "default"])
        var iface = ""
        for line in result.output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("interface:") {
                iface = trimmed.split(separator: ":").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            }
        }
        guard iface.lowercased().hasPrefix("utun") else {
            return DoctorCheck(name: "VPN Route", status: .pass, summary: "Default route is not a VPN tunnel")
        }
        let tailscale = InterfaceClassifier.interfaceHasTailscaleAddress(iface)
        if tailscale {
            return DoctorCheck(name: "VPN Route", status: .pass, summary: "Default route uses Tailscale on \(iface)")
        }
        return DoctorCheck(
            name: "VPN Route",
            status: .warn,
            summary: "Default route uses \(iface), a VPN that is not Tailscale. A VPN such as ProtonVPN may be capturing LAN routes."
        )
    }

    private static func runTool(_ path: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
