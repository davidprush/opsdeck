import Foundation

/// The optional per-user agent that starts the headless node at login. It needs no admin rights.
public struct LaunchAgent: Sendable {
    public static let label = "com.opsdeck.node"

    public let executable: URL
    public let options: [String]
    private let home: URL

    public init(executable: URL, options: [String] = [], home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.executable = executable
        self.options = options
        self.home = home
    }

    public var plistURL: URL {
        home.appendingPathComponent("Library/LaunchAgents/\(Self.label).plist")
    }

    public var logURL: URL {
        home.appendingPathComponent("Library/Logs/OpsDeck/headless.log")
    }

    public func plist() throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: [
            "Label": Self.label,
            "ProgramArguments": [executable.path, "serve"] + options,
            "RunAtLoad": true,
            "KeepAlive": true,
            "ProcessType": "Interactive", // keeps peer checks on time
            "AssociatedBundleIdentifiers": "com.opsdeck.app",
            "StandardOutPath": logURL.path,
            "StandardErrorPath": logURL.path
        ] as [String: Any], format: .xml, options: 0)
    }

    public var isInstalled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }
    public var isLoaded: Bool { launchctl("print", target).status == 0 }

    /// The reason this copy of opsdeckctl cannot start at login, or nil.
    public var locationProblem: String? {
        executable.path.hasPrefix("/Volumes/") || executable.path.contains("/AppTranslocation/")
            ? "Copy OpsDeck.app to ~/Applications first. \(executable.path) goes away when the disk image is ejected."
            : nil
    }

    /// Writes the agent file and starts it. False means that it starts at the next login, because no one is logged in now.
    public func install() throws -> Bool {
        let files = FileManager.default
        try files.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try plist().write(to: plistURL, options: .atomic)
        guard launchctl("print", "gui/\(getuid())").status == 0 else { return false }
        let result = launchctl("bootstrap", "gui/\(getuid())", plistURL.path)
        guard result.status == 0 else {
            throw NodeCommandError("launchctl could not start the agent: \(result.output)")
        }
        return true
    }

    /// Stops the agent and waits until it is gone.
    public func unload() throws {
        guard isLoaded else { return }
        let result = launchctl("bootout", target)
        for _ in 0..<50 where isLoaded { usleep(200_000) }
        if isLoaded {
            throw NodeCommandError("launchctl could not stop the agent: \(result.output)")
        }
    }

    public func uninstall() throws {
        try unload()
        if isInstalled {
            try FileManager.default.removeItem(at: plistURL)
        }
    }

    private var target: String { "gui/\(getuid())/\(Self.label)" }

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
