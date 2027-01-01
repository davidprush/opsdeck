import AppKit
import SwiftUI
import Testing
@testable import OpsDeckUI

/// Offscreen render of the unreachable-reason popover. Writes nothing unless OPSDECK_RENDER_DIR is set.
@MainActor
@Suite("Unreachable reason popover render")
struct PopoverRenderTests {
    @Test("Render the unreachable-reason popover offscreen when a render folder is requested")
    func renderPopover() throws {
        guard let dir = ProcessInfo.processInfo.environment["OPSDECK_RENDER_DIR"], !dir.isEmpty else { return }
        let fm = FileManager.default
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let sample = "No known address answered (tried 3): sample-mac-a.example:47921, sample-mac-b.example:47921, sample-tailnet.example:47921"
        let cases: [(String, OpsDeckThemeMode, ColorScheme, NSAppearance.Name)] = [
            ("light", .light, .light, .aqua),
            ("dark", .dark, .dark, .darkAqua),
        ]
        for (name, mode, scheme, appearanceName) in cases {
            let palette = OpsDeckPalette.forMode(mode)
            let view = UnreachableReasonPopoverContent(text: sample, size: 11.5, p: palette)
                .background(palette.bg)
                .environment(\.colorScheme, scheme)
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: appearanceName)
            let pointSize = NSSize(width: 320, height: 120)
            host.frame = NSRect(origin: .zero, size: pointSize)
            host.layoutSubtreeIfNeeded()
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: 640,
                pixelsHigh: 240,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else {
                Issue.record("Could not allocate \(name) bitmap")
                continue
            }
            rep.size = pointSize
            host.cacheDisplay(in: host.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else {
                Issue.record("Could not encode \(name) popover")
                continue
            }
            let path = (dir as NSString).appendingPathComponent("opsdeck-208-unreachable-reason-popover-\(name)-2x-hosting.png")
            #expect(!fm.fileExists(atPath: path), "Refusing to overwrite")
            if fm.fileExists(atPath: path) { continue }
            try png.write(to: URL(fileURLWithPath: path))
            #expect(rep.pixelsWide == 640)
        }
    }
}
