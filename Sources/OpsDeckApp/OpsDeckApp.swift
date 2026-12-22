import SwiftUI
import AppKit
import OpsDeckCore
import OpsDeckAssistant
import OpsDeckUI

@MainActor
final class OpsDeckAppDelegate: NSObject, NSApplicationDelegate {
    var desiredSize = NSSize(width: 1440, height: 900)
    var snapshotPath: String? = nil
    weak var vm: OpsDeckViewModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        if let outPath = snapshotPath, let vm {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                let hosting = NSHostingView(rootView: OpsDeckRootView(vm: vm))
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
                if let rep = hosting.bitmapImageRepForCachingDisplay(in: bounds) {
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
        OpsDeckApp.main()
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

        var initialTheme: OpsDeckThemeMode = .slate
        if let idx = args.firstIndex(of: "--theme"), idx + 1 < args.count {
            if args[idx + 1].lowercased() == "huddy" {
                initialTheme = .huddy
            }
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

        var stateDir: URL? = nil
        if let idx = args.firstIndex(of: "--state-dir"), idx + 1 < args.count {
            stateDir = URL(fileURLWithPath: args[idx + 1], isDirectory: true)
        }

        var port: UInt16 = OpsDeckConstants.defaultPort
        if let idx = args.firstIndex(of: "--port"), idx + 1 < args.count, let p = UInt16(args[idx + 1]) {
            port = p
        }

        // Optional diagnostics: one JSON line for each Assistant generation.
        var assistantLog: URL? = nil
        if let idx = args.firstIndex(of: "--assistant-log"), idx + 1 < args.count {
            assistantLog = URL(fileURLWithPath: args[idx + 1])
        }

        let model = OpsDeckViewModel(
            useFixture: useFixture,
            initialTab: initialTab,
            initialTheme: initialTheme,
            stateDirectory: stateDir,
            preferredPort: port,
            assistant: AdvisoryCoordinator(isEnabled: snapPath == nil, logURL: assistantLog)
        )
        if args.contains("--theme") {
            model.themeMode = initialTheme // an explicit launch option wins over the saved theme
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
