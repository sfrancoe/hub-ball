import SwiftUI

struct HubTeamPalette: Sendable {
    let tint: Color
    let line: Color
    let usesPinstripes: Bool

    init(team: HubTeam) {
        tint = Color(hubHex: team.colors.teamTint)
        line = Color(hubHex: team.colors.teamLine)
        usesPinstripes = team == .newYork
    }
}

enum AppColor {
    static let night = deviceColor(phone: HubBallTheme.canvasBackground, pad: Color(hubHex: "#0B1B2B"))
    static let nightRaised = deviceColor(phone: HubBallTheme.pinnedColumnSurface, pad: Color(hubHex: "#14293D"))
    static let nightCell = deviceColor(phone: Color(hubHex: "#343B48"), pad: Color(hubHex: "#22405C"))
    static let rule = deviceColor(phone: HubBallTheme.cardBorder, pad: Color(hubHex: "#26415A"))
    static let bone = deviceColor(phone: HubBallTheme.textPrimary, pad: Color(hubHex: "#F5F2EA"))
    static let scheduleGray = Color(hubHex: "#D8DEE4")
    static let boneMuted = deviceColor(phone: HubBallTheme.textSecondary, pad: Color(hubHex: "#7C93A8"))
    static let boneDim = deviceColor(phone: Color(hubHex: "#CBCDD5"), pad: Color(hubHex: "#A9BECE"))
    static let calendarOutline = deviceColor(phone: Color(hubHex: "#535B69"), pad: Color(hubHex: "#2E4E6B"))
    static let emptyDay = deviceColor(phone: Color(hubHex: "#545B68"), pad: Color(hubHex: "#41607C"))
    static let amber = deviceColor(phone: HubBallTheme.accentBlue, pad: Color(hubHex: "#E8A33D"))
    static let playoffTBD = deviceColor(phone: boneDim, pad: Color(hubHex: "#EEE6C9"))
    static let steel = deviceColor(phone: HubBallTheme.accentBlue, pad: Color(hubHex: "#4FA3D1"))

    // Legacy aliases keep existing view structure intact while routing every active
    // color through the Night Game palette above.
    static let paper = night
    static let paperRaised = nightRaised
    static let ink = bone
    static let inkMuted = boneMuted
    static let accent = amber
    static let positive = deviceColor(phone: HubBallTheme.winText, pad: amber)
    static let cream = night
    static let resultWin = deviceColor(phone: HubBallTheme.winBackground, pad: nightRaised)
    static let resultLoss = deviceColor(phone: HubBallTheme.lossBackground, pad: nightRaised)
    static let resultWinText = deviceColor(phone: HubBallTheme.winText, pad: amber)
    static let resultLossText = deviceColor(phone: HubBallTheme.lossText, pad: steel)
    static let teamAccent = bone
    static let accentSoft = nightRaised
    static let paleBlue = nightRaised
    static let paleRed = night
    static let navy = bone
    static let red = steel
    static let darkRed = steel
    static let green = deviceColor(phone: HubBallTheme.winText, pad: amber)
    static let hunterGreen = boneMuted
    static let border = rule
    static let separator = rule
    static let panelBorderWidth: CGFloat = 1

    // Shared detail screens inherit the palette from their device's approved preview.
    private static func deviceColor(phone: Color, pad: Color) -> Color {
        UIDevice.current.userInterfaceIdiom == .phone ? phone : pad
    }

    static func streakColor(_ streak: String) -> Color {
        let count = Int(streak.dropFirst()) ?? 0
        guard count >= 3 else { return bone }
        return streak.hasPrefix("W") ? resultWinText : resultLossText
    }
}

enum AppFont {
    static let displayLarge = Font.custom("BarlowCondensed-SemiBold", size: 30, relativeTo: .largeTitle)
    static let displayMedium = Font.custom("BarlowCondensed-SemiBold", size: 22, relativeTo: .title2)
    static let displaySmall = Font.custom("BarlowCondensed-SemiBold", size: 17, relativeTo: .headline)
    static let body = Font.custom("Inter-Regular", size: 16, relativeTo: .body)
    static let bodySmall = Font.custom("Inter-Regular", size: 14, relativeTo: .subheadline)
    static let label = Font.custom("Inter-Medium", size: 12, relativeTo: .caption)
    static let numberExtraLarge = Font.custom("Inter-Medium", size: 40, relativeTo: .largeTitle)
    static let numberLarge = Font.custom("Inter-Medium", size: 24, relativeTo: .title2)
    static let number = Font.custom("Inter-Regular", size: 14, relativeTo: .subheadline)
}

extension DynamicTypeSize {
    /// Expanded layouts begin before the accessibility categories so content has
    /// room to reflow instead of discovering overflow at the largest setting.
    var usesExpandedReadingLayout: Bool { self >= .xxxLarge }
}

extension Color {
    init(hubHex: String) {
        let value = UInt64(hubHex.dropFirst(), radix: 16) ?? 0
        self.init(
            red: Double((value >> 16) & 0xff) / 255,
            green: Double((value >> 8) & 0xff) / 255,
            blue: Double(value & 0xff) / 255
        )
    }
}

private struct HubCardStyleModifier: ViewModifier {
    let accent: Color?
    let padding: CGFloat

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 24)
            .padding(.horizontal, padding)
            .padding(.bottom, padding)
            .overlay(alignment: .top) {
                Rectangle().fill(accent ?? AppColor.rule).frame(height: 1)
            }
            .clipShape(Rectangle())
    }
}

extension View {
    func cardStyle(accent: Color? = nil, padding: CGFloat = 16) -> some View {
        modifier(HubCardStyleModifier(accent: accent, padding: padding))
    }

    func panelElevation() -> some View {
        self
    }
}

struct HubProminentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppFont.label)
            .foregroundStyle(AppColor.ink)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(configuration.isPressed ? AppColor.nightRaised : AppColor.night)
            .contentShape(Rectangle())
    }
}

// Use the available content width, not the physical screen: iPad windows can resize.
private struct ContentWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 390
}

private struct HubTeamPaletteKey: EnvironmentKey {
    static let defaultValue = HubTeamPalette(team: .boston)
}

extension EnvironmentValues {
    var hubContentWidth: CGFloat {
        get { self[ContentWidthKey.self] }
        set { self[ContentWidthKey.self] = newValue }
    }

    var hubTeamPalette: HubTeamPalette {
        get { self[HubTeamPaletteKey.self] }
        set { self[HubTeamPaletteKey.self] = newValue }
    }
}

struct HubMastheadBackground: View {
    let palette: HubTeamPalette

    var body: some View {
        ZStack {
            palette.tint
            if palette.usesPinstripes {
                Canvas { context, size in
                    var x: CGFloat = 0
                    while x <= size.width {
                        let stripe = Path(CGRect(x: x, y: 0, width: 1, height: size.height))
                        context.fill(stripe, with: .color(AppColor.bone.opacity(0.06)))
                        x += 9
                    }
                }
                .allowsHitTesting(false)
            }
        }
    }
}

struct HubCardGrid<Content: View>: View {
    @Environment(\.hubContentWidth) private var width
    var minimumWidth: CGFloat = 340
    var compactSpacing: CGFloat = 14
    @ViewBuilder var content: () -> Content

    var body: some View {
        let columns = width - 32 >= minimumWidth * 2 + 16 ? 2 : 1
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: columns),
            alignment: .leading,
            spacing: width >= 650 ? 16 : compactSpacing,
            content: content
        )
    }
}
