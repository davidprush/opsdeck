import Foundation
import OpsDeckCore
import OpsDeckNode

let help = """
opsdeckctl runs and controls OpsDeck without a window.

  opsdeckctl serve                         Run the fleet node here until Control-C
  opsdeckctl pair                          Show the pairing code, port, fingerprint and names of this Mac
  opsdeckctl status                        Show fleet, roles, health and alerts
  opsdeckctl code [--rotate]               Show the pairing code, or make a new one

  opsdeckctl role list
  opsdeckctl role define NAME [--class service|pinned|client|capability|label] [--notes TEXT]
  opsdeckctl role assign ROLE MAC
  opsdeckctl role move ROLE FROM_MAC TO_MAC
  opsdeckctl role merge ROLE INTO_ROLE
  opsdeckctl system remove MAC
  opsdeckctl undo                          Undo the last role change or removal

  opsdeckctl agent install                 Start the node at login (zero-admin LaunchAgent)
  opsdeckctl agent uninstall               Stop it and no longer start it at login
  opsdeckctl agent status

  opsdeckctl daemon install [--user USER]  Start at boot before login (LaunchDaemon, requires sudo)
  opsdeckctl daemon uninstall              Remove boot-time LaunchDaemon (requires sudo)
  opsdeckctl daemon status                 Check LaunchDaemon status

  opsdeckctl doctor [--json]               Check listener, firewall (socketfilterfw), codesign & interfaces

MAC and ROLE are names, or the first 4 or more characters of an id. "this" is this Mac.
Every role change, removal and undo asks [y/n]. Nothing changes on a remote Mac.
Options: --port PORT for serve and agent install, --state-dir FOLDER for all commands.
"""

struct Options {
    var arguments: [String] = []
    var port = OpsDeckConstants.defaultPort
    var stateDirectory: URL?
    /// The options as given, for the login agent.
    var forwarded: [String] = []

    init(_ raw: [String]) throws {
        var rest = raw[...]
        while let argument = rest.popFirst() {
            switch argument {
            case "--port":
                guard let value = rest.popFirst(), let port = UInt16(value), port > 0 else {
                    throw NodeCommandError("--port needs a number from 1 to 65535.")
                }
                self.port = port
                forwarded += [argument, value]
            case "--state-dir":
                guard let value = rest.popFirst(), !value.isEmpty else {
                    throw NodeCommandError("--state-dir needs a folder.")
                }
                let url = URL(fileURLWithPath: value, isDirectory: true).standardizedFileURL
                stateDirectory = url
                forwarded += [argument, url.path]
            default:
                arguments.append(argument)
            }
        }
    }

    var directory: URL { FleetPersistenceStore(directoryURL: stateDirectory).directoryURL }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("opsdeckctl: \(message)\n".utf8))
    exit(1)
}

// MARK: - serve

@MainActor
enum HeadlessNode {
    private static var node: FleetNodeController?
    private static var server: ControlServer?
    private static var signals: [any DispatchSourceSignal] = []

    static func run(_ options: Options) throws -> Never {
        let claim = try NodeClaim.acquire(directory: options.directory, kind: .headless)
        switch NodePort.occupant(of: options.port) {
        case .opsDeck(let name):
            throw NodeCommandError("Another OpsDeck node (\(name)) already uses port \(options.port) on this Mac. Quit it first.")
        case .other:
            throw NodeCommandError("Another program already uses port \(options.port) on this Mac.")
        case nil:
            break
        }

        let node = FleetNodeController(stateDirectory: options.stateDirectory, preferredPort: options.port, nodeKind: .headless)
        node.onEvent = { log($0.message) }
        server = try ControlServer(node: node, kind: .headless, claim: claim)
        try node.start()
        self.node = node

        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { stop() } }
            source.resume()
            signals.append(source)
        }
        Task { await confirmListening(on: options.port) }
        dispatchMain()
    }

    private static func confirmListening(on port: UInt16) async {
        for _ in 0..<50 {
            if node?.isListening == true {
                log("Headless node ready on port \(port), pid \(getpid()). Run opsdeckctl pair for the pairing code.")
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        server?.stop()
        fail("Could not listen on port \(port).")
    }

    private static func stop() {
        log("Stopped")
        server?.stop()
        node?.stop()
        exit(0)
    }

    private static func log(_ message: String) {
        print("\(Date().formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateTimeSeparator(.space).time(includingFractionalSeconds: false)))  \(message)")
    }
}

// MARK: - Commands on the node

/// Uses the running node, headless or windowed. Without one it works on the saved state.
@MainActor
func send(_ request: NodeRequest, _ options: Options) throws -> NodeReply {
    if let reply = try ControlClient.send(request, directory: options.directory) {
        return reply
    }
    let claim = try NodeClaim.acquire(directory: options.directory, kind: .command)
    return withExtendedLifetime(claim) {
        let node = FleetNodeController(stateDirectory: options.stateDirectory, preferredPort: options.port)
        return NodeCommandRunner(node: node, kind: nil).runForOneShotCLI(request)
    }
}

/// Asks until the answer is y or n. The end of input counts as n.
func confirmed(_ confirmation: NodeReply.Confirmation) -> Bool {
    print(confirmation.question)
    print(confirmation.detail)
    while true {
        print("[y/n] ", terminator: "")
        guard let answer = readLine()?.trimmingCharacters(in: .whitespaces).lowercased() else {
            print("")
            return false
        }
        switch answer {
        case "y", "yes": return true
        case "n", "no": return false
        default: print("Type y or n.")
        }
    }
}

@MainActor
func runCommand(_ options: Options) throws {
    var reply = try send(NodeRequest(arguments: options.arguments), options)
    if let confirmation = reply.confirmation {
        guard confirmed(confirmation) else {
            print("No change made.")
            return
        }
        reply = try send(NodeRequest(arguments: options.arguments, confirmedEpoch: confirmation.epoch), options)
    }
    guard reply.ok else { fail(reply.text) }
    print(reply.text)
}

// MARK: - Login agent

func runAgent(_ options: Options) throws {
    let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
    let agent = LaunchAgent(executable: executable.resolvingSymlinksInPath(), options: options.forwarded)
    switch options.arguments.dropFirst().joined(separator: " ") {
    case "install":
        if let problem = agent.locationProblem { throw NodeCommandError(problem) }
        try agent.unload() // an update replaces the running one
        _ = try NodeClaim.acquire(directory: options.directory, kind: .command)
        print("Agent file: \(agent.plistURL.path)")
        print("Log: \(agent.logURL.path)")
        guard try agent.install() else {
            print("No one is logged in to the desktop, so the node starts at the next login. Use opsdeckctl serve until then.")
            return
        }
        for _ in 0..<40 {
            if try ControlClient.send(NodeRequest(arguments: ["code"]), directory: options.directory)?.ok == true {
                print("The headless node runs now, starts at login, and restarts if it quits.")
                return
            }
            usleep(250_000)
        }
        throw NodeCommandError("The agent is installed, but its node does not answer. See the log.")
    case "uninstall":
        let wasInstalled = agent.isInstalled || agent.isLoaded
        try agent.uninstall()
        print(wasInstalled ? "The agent is stopped and removed. Fleet and roles are kept." : "No agent is installed.")
    case "status":
        print("Installed: \(agent.isInstalled ? "yes" : "no")")
        print("Running: \(agent.isLoaded ? "yes" : "no")")
    default:
        throw NodeCommandError("Usage: opsdeckctl agent install|uninstall|status")
    }
}

// MARK: - Boot-time LaunchDaemon

func runDaemon(_ options: Options) throws {
    let executable = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
    let subArgs = Array(options.arguments.dropFirst())
    let sub = subArgs.first ?? ""
    var user = ProcessInfo.processInfo.environment["SUDO_USER"] ?? NSUserName()
    var homePath: String? = nil

    var i = 1
    while i < subArgs.count {
        if subArgs[i] == "--user", i + 1 < subArgs.count {
            user = subArgs[i + 1]
            i += 2
        } else if subArgs[i] == "--home", i + 1 < subArgs.count {
            homePath = subArgs[i + 1]
            i += 2
        } else {
            i += 1
        }
    }

    let resolvedHome: URL
    if let homePath {
        resolvedHome = URL(fileURLWithPath: homePath, isDirectory: true)
    } else if let pw = getpwnam(user), let dir = pw.pointee.pw_dir {
        resolvedHome = URL(fileURLWithPath: String(cString: dir), isDirectory: true)
    } else {
        resolvedHome = FileManager.default.homeDirectoryForCurrentUser
    }

    let daemon = LaunchDaemon(executable: executable, userName: user, homeDirectory: resolvedHome, options: options.forwarded)
    switch sub {
    case "install":
        if let problem = daemon.locationProblem { throw NodeCommandError(problem) }
        try daemon.install()
        print("LaunchDaemon installed: \(daemon.plistURL.path)")
        print("User: \(daemon.userName) (home: \(daemon.homeDirectory.path))")
        print("Log: \(daemon.logURL.path)")
        print("The headless node now starts at boot before login and restarts automatically.")
    case "uninstall":
        let existed = daemon.isInstalled || daemon.isLoaded
        try daemon.uninstall()
        print(existed ? "LaunchDaemon stopped and removed. Fleet and roles are kept." : "No LaunchDaemon is installed.")
    case "status":
        print("Plist: \(daemon.plistURL.path)")
        print("Installed: \(daemon.isInstalled ? "yes" : "no")")
        print("Running: \(daemon.isLoaded ? "yes" : "no")")
    default:
        throw NodeCommandError("Usage: opsdeckctl daemon install [--user USER] | uninstall | status")
    }
}

// MARK: - Doctor

func runDoctor(_ options: Options) throws {
    let asJSON = options.arguments.contains("--json")
    let report = NodeDoctor.run(port: options.port)
    if asJSON {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(report)
        print(String(decoding: data, as: UTF8.self))
    } else {
        print(report.formattedText)
    }
}

// MARK: - Main

setvbuf(stdout, nil, _IOLBF, 0)
do {
    let options = try Options(Array(CommandLine.arguments.dropFirst()))
    switch options.arguments.first {
    case nil, "help", "--help", "-h":
        print(help)
    case "--version":
        let bundleVer = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        print("opsdeckctl \(bundleVer ?? OpsDeckConstants.appVersion)")
    case "serve":
        guard options.arguments.count == 1 else { throw NodeCommandError("Usage: opsdeckctl serve [--port PORT]") }
        try HeadlessNode.run(options)
    case "agent":
        try runAgent(options)
    case "daemon":
        try runDaemon(options)
    case "doctor":
        try runDoctor(options)
    default:
        _ = try NodeCommand.parse(options.arguments) // reports a typing error without a node
        try runCommand(options)
    }
} catch {
    fail(error.localizedDescription)
}
