import SwiftUI
import AppKit
import OpsDeckCore
import OpsDeckAssistant
import OpsDeckNode
import OpsDeckUI

@MainActor
final class OpsDeckAppDelegate: NSObject, NSApplicationDelegate {
    var desiredSize = NSSize(width: 1440, height: 900)
    var snapshotPath: String? = nil
    weak var vm: OpsDeckViewModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        vm?.followSystemAppearance(of: NSApp)

        if let outPath = snapshotPath, let vm {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                let hosting = NSHostingView(rootView: OpsDeckRootView(vm: vm, inlineSheetsForSnapshot: true))
                hosting.frame = NSRect(origin: .zero, size: self.desiredSize)
                let window = NSWindow(
                    contentRect: hosting.frame,
                    styleMask: [.titled, .closable, .resizable],
                    backing: .buffered,
                    defer: false
                )
                window.title = "OpsDeck"
                window.contentView = hosting
                window.setContentSize(self.desiredSize)
                window.center()
                window.makeKeyAndOrderFront(nil)
                hosting.layoutSubtreeIfNeeded()
                let bounds = hosting.bounds
                let scale = 2
                let pxW = Int(bounds.width) * scale
                let pxH = Int(bounds.height) * scale
                if let rep = NSBitmapImageRep(
                    bitmapDataPlanes: nil,
                    pixelsWide: pxW,
                    pixelsHigh: pxH,
                    bitsPerSample: 8,
                    samplesPerPixel: 4,
                    hasAlpha: true,
                    isPlanar: false,
                    colorSpaceName: .deviceRGB,
                    bytesPerRow: 0,
                    bitsPerPixel: 0
                ) {
                    rep.size = bounds.size
                    hosting.cacheDisplay(in: bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: outPath))
                    }
                }
                vm.stopTimers()
                NSApp.terminate(nil)
            }
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, let win = NSApp.windows.first else { return }
            win.title = "OpsDeck"
            win.setContentSize(self.desiredSize)
            win.center()
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        vm?.stopTimers()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
enum OpsDeckMain {
    static func main() {
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: WorkerTextRuntime.argument), idx + 1 < args.count {
            WorkerTextRuntime.runWorker(modelDirectory: args[idx + 1])
        }
        if !args.contains("--fixture") {
            claimNode()
        }
        OpsDeckApp.main()
    }

    /// Held for the life of the app. Nil in the demo fleet.
    @MainActor static private(set) var claim: NodeClaim?

    /// One node at a time: reports a running node and exits.
    @MainActor
    private static func claimNode() {
        do {
            let directory = FleetPersistenceStore(directoryURL: LaunchOptions.stateDirectory).directoryURL
            claim = try NodeClaim.acquire(directory: directory, kind: .windowed)
        } catch {
            reportAndExit(error.localizedDescription)
        }
        // Port occupancy is checked asynchronously off @MainActor after launch so the window appears immediately.
    }

    @MainActor
    static func reportAndExit(_ message: String) -> Never {
        FileHandle.standardError.write(Data("OpsDeck: \(message)\n".utf8))
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "OpsDeck is already running"
        alert.informativeText = message
        alert.addButton(withTitle: "Quit")
        // Exits also when no one is at the Mac to click.
        let timeout = Timer(timeInterval: 30, repeats: false) { _ in exit(1) }
        RunLoop.main.add(timeout, forMode: .common)
        alert.runModal()
        exit(1)
    }
}

private enum LaunchOptions {
    static var stateDirectory: URL? {
        value(after: "--state-dir").map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static var port: UInt16 {
        value(after: "--port").flatMap(UInt16.init) ?? OpsDeckConstants.defaultPort
    }

    private static func value(after option: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: option), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }
}

struct OpsDeckApp: App {
    @NSApplicationDelegateAdaptor(OpsDeckAppDelegate.self) var appDelegate
    @State private var vm: OpsDeckViewModel

    init() {
        let args = ProcessInfo.processInfo.arguments
        let useFixture = args.contains("--fixture")

        var initialTab: OpsDeckTab = .fleet
        if let idx = args.firstIndex(of: "--tab"), idx + 1 < args.count {
            if let parsed = OpsDeckTab(rawValue: args[idx + 1].uppercased()) {
                initialTab = parsed
            }
        }

        var initialTheme: OpsDeckThemeMode = .system
        if let idx = args.firstIndex(of: "--theme"), idx + 1 < args.count {
            let name = args[idx + 1].lowercased()
            initialTheme = OpsDeckThemeMode.allCases.first { $0.rawValue.lowercased() == name } ?? .system
        }

        var width: CGFloat = 1440
        var height: CGFloat = 900
        if let idx = args.firstIndex(of: "--width"), idx + 1 < args.count, let w = Double(args[idx + 1]) {
            width = CGFloat(w)
        }
        if let idx = args.firstIndex(of: "--height"), idx + 1 < args.count, let h = Double(args[idx + 1]) {
            height = CGFloat(h)
        }

        var snapPath: String? = nil
        if let idx = args.firstIndex(of: "--snapshot"), idx + 1 < args.count {
            snapPath = args[idx + 1]
        }

        // Optional diagnostics: one JSON line for each Assistant generation.
        var assistantLog: URL? = nil
        if let idx = args.firstIndex(of: "--assistant-log"), idx + 1 < args.count {
            assistantLog = URL(fileURLWithPath: args[idx + 1])
        }

        var portOccupiedHandler: (@MainActor (String) -> Void)? = nil
        if !useFixture {
            portOccupiedHandler = { @MainActor (name: String) -> Void in
                OpsDeckMain.reportAndExit("Another OpsDeck node (\(name)) already uses port \(LaunchOptions.port) on this Mac. Quit it first.")
            }
        }
        let model = OpsDeckViewModel(
            useFixture: useFixture,
            initialTab: initialTab,
            initialTheme: initialTheme,
            stateDirectory: LaunchOptions.stateDirectory,
            preferredPort: LaunchOptions.port,
            assistant: AdvisoryCoordinator(isEnabled: snapPath == nil, logURL: assistantLog),
            claim: OpsDeckMain.claim,
            onPortOccupied: portOccupiedHandler
        )
        if args.contains("--theme") {
            model.themeMode = initialTheme // an explicit launch option wins over the saved theme
        }
        if let idx = args.firstIndex(of: "--inspect"), idx + 1 < args.count {
            let target = args[idx + 1]
            if let num = Int(target), num >= 0, num < model.nodes.count {
                model.openInspector(for: model.nodes[num].id)
            } else if let match = model.nodes.first(where: { $0.effectiveName.localizedCaseInsensitiveContains(target) }) {
                model.openInspector(for: match.id)
            } else if let first = model.nodes.first {
                model.openInspector(for: first.id)
            }
        }
        if let idx = args.firstIndex(of: "--sheet"), idx + 1 < args.count {
            switch args[idx + 1].lowercased() {
            case "add-mac-timeout":
                model.pairHostInput = "mini-headless.local"
                model.pairPortInput = "47921"
                model.pairCodeInput = "482910"
                model.pairErrorMessage = "Peer connection timed out."
                model.pairErrorIsTimeout = true
                model.showAddMacSheet = true
            case "headless-setup":
                model.showHeadlessSetupSheet = true
            default:
                break
            }
        }
        _vm = State(initialValue: model)
        appDelegate.desiredSize = NSSize(width: width, height: height)
        appDelegate.snapshotPath = snapPath
        appDelegate.vm = model
    }

    var body: some Scene {
        WindowGroup("OpsDeck") {
            OpsDeckRootView(vm: vm)
                .frame(minWidth: DeckMetrics.minimumWindow.width, minHeight: DeckMetrics.minimumWindow.height)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1440, height: 900)
    }
}
