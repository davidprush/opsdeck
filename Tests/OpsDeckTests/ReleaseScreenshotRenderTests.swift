import AppKit
import SwiftUI
import Testing
@testable import OpsDeckCore
@testable import OpsDeckUI

/// Offscreen 2x Retina screenshot renderer for release docs. Writes nothing unless OPSDECK_SCREENSHOT_DIR is set.
@MainActor
@Suite("Release 2.0.6 offscreen Retina screenshots")
struct ReleaseScreenshotRenderTests {
    @Test("Render 2.0.6 Light and Dark Retina screenshots offscreen when requested")
    func renderReleaseScreenshots() throws {
        guard let dir = ProcessInfo.processInfo.environment["OPSDECK_SCREENSHOT_DIR"], !dir.isEmpty else { return }
        let fm = FileManager.default
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)

        let pointSize = NSSize(width: 1280, height: 800)
        let pxW = Int(pointSize.width) * 2
        let pxH = Int(pointSize.height) * 2

        struct Spec {
            let filename: String
            let tab: OpsDeckTab
            let openInspector: Bool
            let mode: OpsDeckThemeMode
            let scheme: ColorScheme
            let appearance: NSAppearance.Name
        }

        let specs: [Spec] = [
            Spec(filename: "2.0.6-fleet-dark.png", tab: .fleet, openInspector: false, mode: .dark, scheme: .dark, appearance: .darkAqua),
            Spec(filename: "2.0.6-fleet-light.png", tab: .fleet, openInspector: false, mode: .light, scheme: .light, appearance: .aqua),
            Spec(filename: "2.0.6-inspector-dark.png", tab: .fleet, openInspector: true, mode: .dark, scheme: .dark, appearance: .darkAqua),
            Spec(filename: "2.0.6-inspector-light.png", tab: .fleet, openInspector: true, mode: .light, scheme: .light, appearance: .aqua),
            Spec(filename: "2.0.6-roles-dark.png", tab: .roles, openInspector: false, mode: .dark, scheme: .dark, appearance: .darkAqua),
        ]

        for spec in specs {
            let tmpState = fm.temporaryDirectory.appendingPathComponent("opsdeck-shot-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: tmpState) }
            let vm = OpsDeckViewModel(
                useFixture: true,
                initialTab: spec.tab,
                initialTheme: spec.mode,
                stateDirectory: tmpState,
                assistant: .init(findModel: { nil }, isEnabled: false)
            )
            vm.themeMode = spec.mode
            if spec.openInspector, let first = vm.nodes.first {
                vm.openInspector(for: first.id)
            }
            defer { vm.stopTimers() }

            let root = OpsDeckRootView(vm: vm, inlineSheetsForSnapshot: true)
                .environment(\.colorScheme, spec.scheme)
            let host = NSHostingView(rootView: root)
            host.appearance = NSAppearance(named: spec.appearance)
            host.frame = NSRect(origin: .zero, size: pointSize)
            host.layoutSubtreeIfNeeded()

            guard let rep = NSBitmapImageRep(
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
            ) else {
                Issue.record("Could not allocate bitmap for \(spec.filename)")
                continue
            }
            rep.size = pointSize
            host.cacheDisplay(in: host.bounds, to: rep)

            guard let png = rep.representation(using: .png, properties: [:]) else {
                Issue.record("Could not encode PNG for \(spec.filename)")
                continue
            }
            let outPath = (dir as NSString).appendingPathComponent(spec.filename)
            #expect(!fm.fileExists(atPath: outPath), "Refusing to overwrite existing screenshot \(spec.filename)")
            if fm.fileExists(atPath: outPath) { continue }
            try png.write(to: URL(fileURLWithPath: outPath))
            #expect(rep.pixelsWide == pxW && rep.pixelsHigh == pxH)
        }
    }
}
