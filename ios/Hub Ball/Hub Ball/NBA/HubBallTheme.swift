import SwiftUI

enum HubBallTheme {
    static let canvasBackground = Color(hubHex: "#0B0D12")
    static let cardTint = Color(hubHex: "#1C2028").opacity(0.68)
    static let elevatedSurface = Color(hubHex: "#2A303C").opacity(0.65)
    // Match the rendered glass while masking stats that scroll behind the pinned names.
    static let pinnedColumnSurface = Color(hubHex: "#1F2228")
    static let cardBorder = Color.white.opacity(0.12)
    static let cardTopHighlight = Color.white.opacity(0.08)
    static let subtleDivider = Color.white.opacity(0.06)
    static let textPrimary = Color.white
    static let textSecondary = Color(hubHex: "#EBEBF5").opacity(0.68)
    static let textTertiary = Color(hubHex: "#EBEBF5").opacity(0.56)
    static let accentBlue = Color(hubHex: "#3B9EFF")
    static let winBackground = Color(hubHex: "#30D158").opacity(0.24)
    static let winBorder = Color(hubHex: "#30D158").opacity(0.45)
    static let winText = Color(hubHex: "#4ADE80")
    static let lossBackground = Color(hubHex: "#8E8E93").opacity(0.20)
    static let lossBorder = Color.white.opacity(0.10)
    static let lossText = Color(hubHex: "#EBEBF5").opacity(0.72)
    static let activeRowHighlight = Color.white.opacity(0.09)
    static let cardCornerRadius: CGFloat = 16
    static let pillCornerRadius: CGFloat = 10
    static let cardPaddingH: CGFloat = 16
    static let cardPaddingV: CGFloat = 14
    static let gridSpacing: CGFloat = 14
}

struct GlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(HubBallTheme.cardTint))
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.18), HubBallTheme.cardTopHighlight,
                                                            .white.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                    .allowsHitTesting(false)
            }
            .environment(\.colorScheme, .dark)
    }
}

extension View {
    func hubBallGlassCard(cornerRadius: CGFloat = HubBallTheme.cardCornerRadius) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius))
    }

    func hubTableHeading() -> some View {
        font(.caption2.weight(.medium)).textCase(.uppercase).tracking(0.4)
            .foregroundStyle(HubBallTheme.textTertiary)
    }
}
