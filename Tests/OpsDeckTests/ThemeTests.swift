import AppKit
import Foundation
import SwiftUI
import Testing
@testable import OpsDeckCore
@testable import OpsDeckNode
@testable import OpsDeckUI

/// System is the default look, and saved looks move to it once.
@MainActor
// Serialized: every launch works on the main actor, and tests of other suites wait there with short time limits.
@Suite("Theme default, macOS appearance and saved looks", .serialized)
struct ThemeTests {
    private func makeFolder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("opsdeck-theme-\(UUID().uuidString)", isDirectory: true)
    }

    /// The view model of a relaunch on the given state. Fixture mode never saves, so this launches the live one.
    private func launch(_ folder: URL, port: UInt16) -> OpsDeckViewModel {
        let vm = OpsDeckViewModel(stateDirectory: folder, preferredPort: port, assistant: .init(findModel: { nil }, isEnabled: false))
        vm.stopTimers()
        return vm
    }

    /// Saves state the way an earlier build did: with a look and without the one-time mark.
    private func saveEarlierState(theme: String, in folder: URL) throws {
        let store = FleetPersistenceStore(directoryURL: folder)
        _ = store.loadOrCreateIdentity()
        var state = store.load()
        state.themeModeRaw = theme
        state.themeSystemMoved = nil
        state.fleetEpoch = 7
        try store.save(state)
        #expect(try !String(contentsOf: store.fileURL, encoding: .utf8).contains("themeSystemMoved"))
    }

    private func savedState(_ folder: URL) -> PersistedFleetState { FleetPersistenceStore(directoryURL: folder).load() }

    @Test("A first launch uses System and saves it")
    func systemIsDefault() {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(OpsDeckThemeMode.allCases.first == .system)
        #expect(PersistedFleetState().themeModeRaw == OpsDeckThemeMode.system.rawValue)
        #expect(OpsDeckViewModel(useFixture: true, stateDirectory: folder, assistant: .init(findModel: { nil }, isEnabled: false)).themeMode == .system)
        #expect(launch(folder, port: 49501).themeMode == .system)
        #expect(savedState(folder).themeModeRaw == "SYSTEM")
    }

    @Test("System draws the new Dark on a dark macOS and the new Light on a light one, and follows a change")
    func systemFollowsMacOS() {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let vm = OpsDeckViewModel(useFixture: true, stateDirectory: folder, assistant: .init(findModel: { nil }, isEnabled: false))
        vm.systemIsDark = true
        #expect(vm.resolvedTheme == .dark)
        #expect(vm.palette.bg == Color(hex: 0x1e1e1e) && vm.palette.textPrimary == Color(hex: 0xf5f5f7) && vm.palette.blue == Color(hex: 0x0a84ff))
        vm.systemIsDark = false
        #expect(vm.resolvedTheme == .light)
        #expect(vm.palette.bg == Color(hex: 0xf5f5f7) && vm.palette.textPrimary == Color(hex: 0x1d1d1f) && vm.palette.blue == Color(hex: 0x007aff))
        #expect(vm.themeMode == .system)
    }

    @Test("A change of the app's effective appearance reaches the view model")
    func observesAppearance() {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = NSApplication.shared
        let before = app.appearance
        defer { app.appearance = before }
        let vm = OpsDeckViewModel(useFixture: true, stateDirectory: folder, assistant: .init(findModel: { nil }, isEnabled: false))
        app.appearance = NSAppearance(named: .aqua)
        vm.followSystemAppearance(of: app)
        #expect(vm.resolvedTheme == .light)
        app.appearance = NSAppearance(named: .darkAqua)
        #expect(vm.resolvedTheme == .dark)
        app.appearance = NSAppearance(named: .aqua)
        #expect(vm.resolvedTheme == .light)
    }

    @Test("System never draws HUDdy or HUDdy Slate, and a chosen look ignores macOS", arguments: [true, false])
    func systemNeverResolvesToHUD(isDark: Bool) {
        let system = OpsDeckThemeMode.system.resolved(systemIsDark: isDark)
        #expect(system != .huddy && system != .slate && system != .system)
        #expect(OpsDeckPalette.forMode(system).isMac)
        for mode in OpsDeckThemeMode.allCases where mode != .system {
            #expect(mode.resolved(systemIsDark: isDark) == mode)
        }
        #expect(!OpsDeckPalette.forMode(.huddy).isMac && !OpsDeckPalette.forMode(.slate).isMac)
    }

    @Test("A HUDdy or HUDdy Slate look saved by an earlier build moves to System once, and a later choice stays",
          arguments: ["SLATE", "HUDdy"])
    func movesSavedHUDOnce(saved: String) throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try saveEarlierState(theme: saved, in: folder)
        let identity = savedState(folder).identity

        let vm = launch(folder, port: 49502)
        #expect(vm.themeMode == .system)
        #expect(savedState(folder).themeModeRaw == "SYSTEM")
        #expect(savedState(folder).themeSystemMoved == true)
        #expect(savedState(folder).identity == identity && savedState(folder).fleetEpoch == 7)

        let choice = try #require(OpsDeckThemeMode(rawValue: saved))
        vm.setTheme(choice)
        #expect(launch(folder, port: 49502).themeMode == choice)
        #expect(launch(folder, port: 49502).themeMode == choice)
        #expect(savedState(folder).themeModeRaw == saved)
    }

    @Test("A HUDdy or HUDdy Slate choice after a first launch stays, also after Reset Local Fleet", arguments: [OpsDeckThemeMode.huddy, .slate])
    func laterChoiceStays(choice: OpsDeckThemeMode) throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        launch(folder, port: 49503).setTheme(choice)
        #expect(launch(folder, port: 49503).themeMode == choice)
        _ = try FleetPersistenceStore(directoryURL: folder).resetLocalFleet()
        #expect(launch(folder, port: 49503).themeMode == choice)
    }

    @Test("A saved Dark, Light or System stays as it was", arguments: [OpsDeckThemeMode.dark, .light, .system])
    func otherSavedLooksStay(mode: OpsDeckThemeMode) throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try saveEarlierState(theme: mode.rawValue, in: folder)
        #expect(launch(folder, port: 49504).themeMode == mode)
        #expect(launch(folder, port: 49504).themeMode == mode)
        #expect(savedState(folder).themeModeRaw == mode.rawValue)
    }

    @Test("A saved file that cannot be decoded stays byte for byte, through launch, changes and reset",
          arguments: ["{ \"themeModeRaw\": \"SLATE\", broken", "", "{\"themeModeRaw\":\"HUDdy\"}"])
    func undecodableFileIsUntouched(contents: String) throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = FleetPersistenceStore(directoryURL: folder).fileURL
        try Data(contents.utf8).write(to: file)

        let vm = launch(folder, port: 49505)
        #expect(vm.themeMode == .system)
        vm.setTheme(.huddy)
        #expect(vm.themeMode == .huddy)
        vm.setShowHiveDeckTile(false)
        vm.confirmResetLocalFleet()
        #expect(try Data(contentsOf: file) == Data(contents.utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains(".tmp.") }.isEmpty)
    }

    @Test("A saved file without read permission stays byte for byte, and the node keeps one identity and key for the session")
    func unreadableFileIsUntouched() throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try saveEarlierState(theme: "SLATE", in: folder)
        let file = FleetPersistenceStore(directoryURL: folder).fileURL
        let before = try Data(contentsOf: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)

        let node = FleetNodeController(stateDirectory: folder)
        node.save { $0.themeModeRaw = "HUDdy" }
        #expect(node.saveError != nil)
        _ = node.rotatePairingCode()
        #expect(node.store.load().themeModeRaw == "HUDdy")
        #expect(node.store.load().fleetPSK == node.store.load().fleetPSK)
        #expect(node.store.loadOrCreateIdentity().nodeID == node.localNodeID)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        node.save { $0.themeModeRaw = "LIGHT" }
        #expect(try Data(contentsOf: file) == before)
    }

    @Test("An open window turns dark or light with macOS on System, stays dark on HUDdy, and follows macOS again on System")
    func liveWindowSwitches() async throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let vm = OpsDeckViewModel(useFixture: true, stateDirectory: folder, assistant: .init(findModel: { nil }, isEnabled: false))
        vm.systemIsDark = true
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: OpsDeckRootView(vm: vm))
        window.orderBack(nil)
        defer { window.close() }

        func settles(dark: Bool) async throws -> Bool {
            for _ in 0..<100 {
                let isDark = window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                if isDark == dark { return true }
                try await Task.sleep(for: .milliseconds(50))
            }
            return false
        }
        #expect(try await settles(dark: true))
        vm.systemIsDark = false
        #expect(try await settles(dark: false))
        vm.themeMode = .huddy
        #expect(try await settles(dark: true))
        vm.themeMode = .system
        #expect(try await settles(dark: false))
    }

    @Test("A saved look is loaded on every launch, whichever tab opens first",
          arguments: [OpsDeckThemeMode.huddy, .slate, .light], OpsDeckTab.allCases)
    func savedLookLoadsOnAnyFirstTab(choice: OpsDeckThemeMode, tab: OpsDeckTab) throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        launch(folder, port: 49506).setTheme(choice)
        let file = FleetPersistenceStore(directoryURL: folder).fileURL
        let before = try Data(contentsOf: file)

        let vm = OpsDeckViewModel(initialTab: tab, stateDirectory: folder, preferredPort: 49506,
                                  assistant: .init(findModel: { nil }, isEnabled: false))
        vm.stopTimers()
        #expect(vm.activeTab == tab)
        #expect(vm.themeMode == choice)
        #expect(try Data(contentsOf: file) == before)
    }

    @Test("With no saved look, System is still the default on every first tab", arguments: OpsDeckTab.allCases)
    func systemDefaultOnAnyFirstTab(tab: OpsDeckTab) {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let vm = OpsDeckViewModel(initialTab: tab, stateDirectory: folder, preferredPort: 49507,
                                  assistant: .init(findModel: { nil }, isEnabled: false))
        vm.stopTimers()
        #expect(vm.activeTab == tab)
        #expect(vm.themeMode == .system)
    }

    @Test("The macOS looks show HUD chrome in title case and keep abbreviations")
    func chromeCase() {
        #expect("THIS MAC".macChrome == "This Mac")
        #expect("v1 · NO REMOTE-MAC CHANGES".macChrome == "v1 · No Remote-Mac Changes")
        #expect("VIA TB".macChrome == "Via TB" && "MLX TEXT".macChrome == "MLX Text" && "WI-FI".macChrome == "Wi-Fi")
        #expect(OpsDeckPalette.forMode(.slate).chrome("THIS MAC") == "THIS MAC")
    }
}
