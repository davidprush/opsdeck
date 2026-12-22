import SwiftUI

public enum OpsDeckThemeMode: String, CaseIterable, Identifiable, Sendable {
    case huddy = "HUDdy"
    case slate = "SLATE"

    public var id: String { rawValue }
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

    public static func forMode(_ mode: OpsDeckThemeMode) -> OpsDeckPalette {
        switch mode {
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
    var track: Color { borderStrong.opacity(0.45) }
}
