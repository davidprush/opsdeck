import Foundation

/// Optional system-wide LaunchDaemon that starts the headless OpsDeck node at boot (before user login).
/// Installs to /Library/LaunchDaemons/com.opsdeck.node.plist and runs under the chosen user account.
public struct LaunchDaemon: Sendable {
    public static let label = "com.opsdeck.node"
    public static let defaultPlistPath = "/Library/LaunchDaemons/\(label).plist"

    public let executable: URL
    public let userName: String
    public let homeDirectory: URL
    public let options: [String]
    public let plistURL: URL
    public let logURL: URL

    public init(
        executable: URL,
        userName: String = NSUserName(),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        options: [String] = [],
        plistURL: URL = URL(fileURLWithPath: LaunchDaemon.defaultPlistPath),
        logURL: URL? = nil
    ) {
        self.executable = executable
        self.userName = userName
        self.homeDirectory = homeDirectory
        self.options = options
        self.plistURL = plistURL
        self.logURL = logURL ?? homeDirectory.appendingPathComponent("Library/Logs/OpsDeck/headless-daemon.log")
    }

    public func plist() throws -> Data {
        var env: [String: String] = [
            "HOME": homeDirectory.path,
            "USER": userName
        ]
        if let path = ProcessInfo.processInfo.environment["PATH"], !path.isEmpty {
            env["PATH"] = path
        } else {
            env["PATH"] = "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        }

        let dict: [String: Any] = [
            "Label": Self.label,
            "UserName": userName,
            "WorkingDirectory": homeDirectory.path,
            "EnvironmentVariables": env,
            "ProgramArguments": [executable.path, "serve"] + options,
            "RunAtLoad": true,
            "KeepAlive": true,
            "ProcessType": "Interactive",
            "AssociatedBundleIdentifiers": "com.opsdeck.app",
            "StandardOutPath": logURL.path,
            "StandardErrorPath": logURL.path
        ]
        return try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }

    public var isInstalled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }
    public var isLoaded: Bool { launchctl("print", "system/\(Self.label)").status == 0 }

    public var locationProblem: String? {
        executable.path.hasPrefix("/Volumes/") || executable.path.contains("/AppTranslocation/")
            ? "Copy OpsDeck.app to /Applications or ~/Applications first. \(executable.path) disappears when the disk image is ejected."
            : nil
    }

    /// Writes the LaunchDaemon plist and loads it into the system domain. Requires root (sudo).
    public func install() throws {
        guard geteuid() == 0 else {
            throw NodeCommandError("Installing a boot-time LaunchDaemon requires sudo: sudo \(executable.path) daemon install --user \(userName)")
        }
        let files = FileManager.default
        try files.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try plist().write(to: plistURL, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: plistURL.path)
        _ = launchctl("bootout", "system/\(Self.label)")
        let result = launchctl("bootstrap", "system", plistURL.path)
        guard result.status == 0 else {
            throw NodeCommandError("launchctl could not start the LaunchDaemon: \(result.output)")
        }
    }

    public func uninstall() throws {
        guard geteuid() == 0 else {
            throw NodeCommandError("Uninstalling the LaunchDaemon requires sudo: sudo \(executable.path) daemon uninstall")
        }
        if isLoaded {
            _ = launchctl("bootout", "system/\(Self.label)")
            for _ in 0..<50 where isLoaded { usleep(200_000) }
        }
        if isInstalled {
            try FileManager.default.removeItem(at: plistURL)
        }
    }

    public static func installCommand(
        executablePath: String = "/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl",
        user: String = "$USER"
    ) -> String {
        "sudo \(executablePath) daemon install --user \(user)"
    }

    public static func firewallAllowCommand(
        binaryPath: String = "/Applications/OpsDeck.app/Contents/MacOS/opsdeckctl"
    ) -> String {
        "sudo /usr/libexec/ApplicationFirewall/socketfilterfw --add \(binaryPath) --unblockapp \(binaryPath)"
    }

    private func launchctl(_ arguments: String...) -> (status: Int32, output: String) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
