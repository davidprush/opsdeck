import SwiftUI
import AppKit

public enum OpsDeckThemeMode: String, CaseIterable, Identifiable, Sendable {
    /// The default: the new Dark when macOS is dark, the new Light when macOS is light.
    case system = "SYSTEM"
    case dark = "DARK"
    case light = "LIGHT"
    case huddy = "HUDdy"
    case slate = "SLATE"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "System"
        case .dark: return "Dark"
        case .light: return "Light"
        case .huddy: return "HUDdy"
        case .slate: return "HUDdy Slate"
        }
    }

    /// System gives Dark or Light, never HUDdy or HUDdy Slate. The other looks stay as chosen.
    public func resolved(systemIsDark: Bool) -> OpsDeckThemeMode {
        self == .system ? (systemIsDark ? .dark : .light) : self
    }
}

public enum OpsDeckTab: String, CaseIterable, Identifiable, Sendable {
    case fleet = "FLEET"
    case roles = "ROLES"
    case health = "HEALTH"
    case alerts = "ALERTS"
    case assistant = "ASSISTANT"
    case settings = "SETTINGS"

    public var id: String { rawValue }
}

public struct OpsDeckPalette: Sendable {
    public let bg: Color
    public let surface: Color
    public let card: Color
    public let cardDim: Color
    public let border: Color
    public let borderStrong: Color
    public let textPrimary: Color
    public let textSecondary: Color
    public let textMuted: Color
    public let blue: Color
    public let green: Color
    public let amber: Color
    public let red: Color
    public let purple: Color
    public let cyan: Color
    /// True for the new Dark and Light looks, which use macOS type and materials.
    public var isMac = false

    public static func forMode(_ mode: OpsDeckThemeMode) -> OpsDeckPalette {
        switch mode {
        case .system, .dark:
            return OpsDeckPalette(
                bg: Color(hex: 0x1e1e1e),
                surface: Color(hex: 0xffffff, alpha: 0.07),
                card: Color(hex: 0x2a2a2c, alpha: 0.55),
                cardDim: Color(hex: 0x2a2a2c, alpha: 0.35),
                border: Color(hex: 0xffffff, alpha: 0.12),
                borderStrong: Color(hex: 0xffffff, alpha: 0.18),
                textPrimary: Color(hex: 0xf5f5f7),
                textSecondary: Color(hex: 0xb8b8bd),
                textMuted: Color(hex: 0x98989d),
                blue: Color(hex: 0x0a84ff),
                green: Color(hex: 0x30d158),
                amber: Color(hex: 0xffd60a),
                red: Color(hex: 0xff453a),
                purple: Color(hex: 0xbf5af2),
                cyan: Color(hex: 0x64d2ff),
                isMac: true
            )
        case .light:
            return OpsDeckPalette(
                bg: Color(hex: 0xf5f5f7),
                surface: Color(hex: 0xffffff, alpha: 0.75),
                card: Color(hex: 0xffffff, alpha: 0.55),
                cardDim: Color(hex: 0xffffff, alpha: 0.35),
                border: Color(hex: 0x000000, alpha: 0.10),
                borderStrong: Color(hex: 0x000000, alpha: 0.14),
                textPrimary: Color(hex: 0x1d1d1f),
                textSecondary: Color(hex: 0x515154),
                textMuted: Color(hex: 0x6e6e73),
                blue: Color(hex: 0x007aff),
                green: Color(hex: 0x248a3d),
                amber: Color(hex: 0xa05a00),
                red: Color(hex: 0xd70015),
                purple: Color(hex: 0x8944ab),
                cyan: Color(hex: 0x0071a4),
                isMac: true
            )
        case .slate:
            return OpsDeckPalette(
                bg: Color(hex: 0x0d1117),
                surface: Color(hex: 0x11161e),
                card: Color(hex: 0x161b22),
                cardDim: Color(hex: 0x12161d),
                border: Color(hex: 0x30363d),
                borderStrong: Color(hex: 0x484f58),
                textPrimary: Color(hex: 0xe6edf3),
                textSecondary: Color(hex: 0xa9b3bf),
                textMuted: Color(hex: 0x848d97),
                blue: Color(hex: 0x4493f8),
                green: Color(hex: 0x3fb950),
                amber: Color(hex: 0xd29922),
                red: Color(hex: 0xf85149),
                purple: Color(hex: 0xbc8cff),
                cyan: Color(hex: 0x56d4dd)
            )
        case .huddy:
            return OpsDeckPalette(
                bg: Color(hex: 0x070d16),
                surface: Color(hex: 0x0b1523),
                card: Color(hex: 0x0f1c2e),
                cardDim: Color(hex: 0x0b1422),
                border: Color(hex: 0x1e3a5f),
                borderStrong: Color(hex: 0x2d5a8e),
                textPrimary: Color(hex: 0xebf5ff),
                textSecondary: Color(hex: 0x9dc0e0),
                textMuted: Color(hex: 0x7397bb),
                blue: Color(hex: 0x38bdf8),
                green: Color(hex: 0x34d399),
                amber: Color(hex: 0xfbbf24),
                red: Color(hex: 0xfb7185),
                purple: Color(hex: 0xc084fc),
                cyan: Color(hex: 0x22d3ee)
            )
        }
    }
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

public extension OpsDeckPalette {
    /// Card detail lines: brighter than secondary text, softer than primary.
    var textDetail: Color { textPrimary.opacity(0.88) }
    /// Unfilled part of a meter.
    var track: Color { isMac ? borderStrong : borderStrong.opacity(0.45) }
    /// HUD chrome is monospaced; the macOS looks use the system typeface.
    var mono: Font.Design { isMac ? .default : .monospaced }
    /// HUD chrome is uppercase; the macOS looks show the same words in title case. Panel titles do not use this.
    func chrome(_ text: String) -> String { isMac ? text.macChrome : text }
}

extension String {
    /// "THIS MAC" becomes "This Mac". Abbreviations and words that already have lowercase letters stay.
    var macChrome: String {
        let kept: Set<String> = ["CPU", "GPU", "RAM", "MLX", "TB", "ETH", "IP"]
        return split(separator: " ", omittingEmptySubsequences: false).map { word in
            kept.contains(String(word)) || word != word.uppercased() ? String(word) : word.capitalized
        }.joined(separator: " ")
    }
}

extension EnvironmentValues {
    /// True while a macOS look is drawn, for parts that get colors but no palette.
    @Entry var deckIsMac = false
}

/// Native behind-window blur for the new Dark and Light looks.
struct MacBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
