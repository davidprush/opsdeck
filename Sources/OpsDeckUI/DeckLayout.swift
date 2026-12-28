import SwiftUI
import OpsDeckHealth

/// Scales type, spacing and control heights to the space a tab actually has, so content fills
/// large windows and still fits the smallest supported window without clipping.
public struct DeckMetrics: Equatable, Sendable {
    /// Smallest supported window content size.
    public static let minimumWindow = CGSize(width: 860, height: 640)
    public static let minimumScale: CGFloat = 0.84
    public static let maximumScale: CGFloat = 1.5

    public let scale: CGFloat

    public init(scale: CGFloat) {
        self.scale = min(Self.maximumScale, max(Self.minimumScale, scale))
    }

    /// Size is the content area below the header and status strip.
    public init(contentSize: CGSize) {
        self.init(scale: min(contentSize.width / 1200, contentSize.height / 660))
    }

    public var isTight: Bool { scale < 0.95 }

    /// Scaled spacing or control size.
    public func s(_ value: CGFloat) -> CGFloat { value * scale }

    /// Scaled font size with a legibility floor.
    public func f(_ size: CGFloat, floor: CGFloat = 8.5) -> CGFloat { max(floor, size * scale) }

    /// Height for each of count rows sharing available, clamped to a readable range.
    public static func rowHeight(available: CGFloat, count: Int, spacing: CGFloat, min lower: CGFloat, max upper: CGFloat) -> CGFloat {
        guard count > 0 else { return lower }
        let each = (available - spacing * CGFloat(count - 1)) / CGFloat(count)
        return Swift.min(upper, Swift.max(lower, each))
    }

    /// Number of whole rows that fit, so a feed never shows a partly cut entry.
    public static func wholeRows(available: CGFloat, count: Int, rowHeight: CGFloat) -> Int {
        guard rowHeight > 0, available > 0 else { return 0 }
        return Swift.min(count, Int(available / rowHeight))
    }
}

struct DeckPill: View {
    let text: String
    let color: Color
    let size: CGFloat
    var filled: Bool = true
    @Environment(\.deckIsMac) private var isMac

    var body: some View {
        Text(isMac ? text.macChrome : text)
            .font(.system(size: size, weight: isMac ? .medium : .bold, design: isMac ? .default : .monospaced))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, size * 0.7)
            .padding(.vertical, size * 0.25)
            .background(color.opacity(filled ? 0.13 : 0))
            .overlay(Capsule().stroke(color.opacity(0.6), lineWidth: 0.9))
            .clipShape(Capsule())
    }
}

struct DeckSectionLabel: View {
    let text: String
    let color: Color
    let size: CGFloat
    /// A panel title has an accent dot in the macOS looks.
    var isTitle: Bool = false
    @Environment(\.deckIsMac) private var isMac

    var body: some View {
        HStack(spacing: 6) {
            if isMac && isTitle {
                Circle().fill(Color.deckMacAccent).frame(width: 5, height: 5)
            }
            Text(text)
                .font(.system(size: size, weight: isMac ? .semibold : .bold, design: isMac ? .default : .monospaced))
                .foregroundStyle(isMac && isTitle ? Color.primary : color)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }
}

struct DeckButton: View {
    let title: String
    let foreground: Color
    let fill: Color
    let stroke: Color
    let size: CGFloat
    let height: CGFloat
    var fillsWidth: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(foreground)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, size * 0.7)
                .frame(maxWidth: fillsWidth ? .infinity : nil)
                .frame(height: height)
                .background(fill)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(stroke, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// Standard panel chrome. The content is pinned top-leading and fills the panel.
    func deckPanel(_ p: OpsDeckPalette, padding: CGFloat, fill: Color? = nil, stroke: Color? = nil, lineWidth: CGFloat = 1) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(fill ?? p.card)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.isMac ? p.border : stroke ?? p.border, lineWidth: p.isMac ? 0.5 : lineWidth))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    func deckInset(_ p: OpsDeckPalette, stroke: Color? = nil) -> some View {
        self
            .background(p.surface)
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(p.isMac ? p.border : stroke ?? p.border, lineWidth: p.isMac ? 0.5 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 7))
    }
}

private extension Color {
    /// The macOS-look accent: #0a84ff on dark, #007aff on light.
    static let deckMacAccent = Color(nsColor: NSColor(name: nil) { appearance in
        NSColor(OpsDeckPalette.forMode(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light).blue)
    })
}

extension OpsDeckPalette {
    func healthColor(_ level: NodeHealthLevel) -> Color {
        switch level {
        case .healthy: return green
        case .watch: return amber
        case .degraded: return red
        case .checking: return textSecondary
        case .unavailable: return textSecondary
        }
    }
}
