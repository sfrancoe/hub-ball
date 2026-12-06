import SwiftUI

extension NBATeam {
    var primaryGlow: Color {
        if sport == .nfl && abbreviation == "NE" { return Color(hubHex: "#C60C30") }
        if sport == .nba && abbreviation == "BOS" { return Color(hubHex: "#008348") }
        return Color(hubHex: color)
    }

    var secondaryGlow: Color {
        if sport == .nfl && abbreviation == "NE" { return Color(hubHex: "#12448C") }
        if sport == .nba && abbreviation == "BOS" { return Color(hubHex: "#004D2A") }
        return Color(hubHex: alternateColor ?? color)
    }
}

struct TeamAmbientBackground: View {
    let team: NBATeam
    let viewport: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The split view draws its own background. Sample the same window-relative
    // gradient behind its content and the league switcher for one continuous wash.
    var body: some View {
        GeometryReader { geo in
            let rect = geo.frame(in: .named("hubPadWindow"))
            let compact = !HubBallAdaptiveLayout.usesExpandedWorkspace(size: viewport)
            ZStack {
                HubBallTheme.canvasBackground
                wash(team.primaryGlow.opacity(0.36), x: 0.15, y: 0.08, radius: compact ? min(520, viewport.width * 0.92) : 520, rect: rect)
                wash(team.secondaryGlow.opacity(0.38), x: 0.85, y: 0.10, radius: compact ? min(560, viewport.width * 1.05) : 560, rect: rect)
            }
        }
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: team.logoAssetName)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func wash(_ color: Color, x: CGFloat, y: CGFloat, radius: CGFloat, rect: CGRect) -> some View {
        let center = UnitPoint(x: (viewport.width * x - rect.minX) / max(1, rect.width),
                               y: (viewport.height * y - rect.minY) / max(1, rect.height))
        return RadialGradient(colors: [color, .clear], center: center, startRadius: 20, endRadius: radius)
    }
}
