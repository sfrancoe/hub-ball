import SwiftUI

/// 3D studio-lit vulcanized rubber hockey puck styled to match the tactile lighting of the MLB, NBA, and NFL icons.
struct LabHockeyPuck: View {
    var body: some View {
        Canvas { context, size in
            var ctx = context
            ctx.translateBy(x: size.width / 2, y: size.height / 2 + size.height * 0.03)
            let scale = min(size.width, size.height) / 28
            ctx.scaleBy(x: scale, y: scale)

            let rx: CGFloat = 11.4
            let ry: CGFloat = 5.4
            let thickness: CGFloat = 5.6
            let topY: CGFloat = -thickness * 0.45
            let botY: CGFloat = thickness * 0.55
            let k: CGFloat = 0.5523

            // Soft ambient drop shadow underneath the puck
            let shadowRect = CGRect(x: -rx * 1.04, y: botY - ry * 0.72 + 1.4, width: rx * 2.08, height: ry * 1.95)
            ctx.fill(Path(ellipseIn: shadowRect), with: .color(.black.opacity(0.45)))

            // Sidewall cylinder body
            var sidewall = Path()
            sidewall.move(to: CGPoint(x: -rx, y: topY))
            sidewall.addLine(to: CGPoint(x: -rx, y: botY))
            sidewall.addCurve(to: CGPoint(x: 0, y: botY + ry),
                              control1: CGPoint(x: -rx, y: botY + ry * k),
                              control2: CGPoint(x: -rx * k, y: botY + ry))
            sidewall.addCurve(to: CGPoint(x: rx, y: botY),
                              control1: CGPoint(x: rx * k, y: botY + ry),
                              control2: CGPoint(x: rx, y: botY + ry * k))
            sidewall.addLine(to: CGPoint(x: rx, y: topY))
            sidewall.closeSubpath()

            // Horizontal cylindrical studio lighting across the rubber sidewall
            let sideGradient = Gradient(stops: [
                .init(color: Color(hubHex: "#555E6D"), location: 0.00),
                .init(color: Color(hubHex: "#313742"), location: 0.14),
                .init(color: Color(hubHex: "#191D24"), location: 0.45),
                .init(color: Color(hubHex: "#262C36"), location: 0.76),
                .init(color: Color(hubHex: "#47505E"), location: 0.92),
                .init(color: Color(hubHex: "#2C323C"), location: 1.00),
            ])
            ctx.fill(
                sidewall,
                with: .linearGradient(sideGradient, startPoint: CGPoint(x: -rx, y: 0), endPoint: CGPoint(x: rx, y: 0))
            )

            // Knurled vulcanized-rubber vertical ridges clipped to sidewall
            var clippedSide = ctx
            clippedSide.clip(to: sidewall)
            for x in stride(from: -9.8 as CGFloat, through: 9.8, by: 1.65) {
                let norm = x / rx
                let edgeY = ry * (1 - norm * norm).squareRoot()
                let yTop = topY + edgeY
                let yBot = botY + edgeY
                var ridge = Path()
                ridge.move(to: CGPoint(x: x, y: yTop))
                ridge.addLine(to: CGPoint(x: x, y: yBot))
                let light = max(0.06, 0.24 * (1 - abs(norm + 0.15)))
                clippedSide.stroke(ridge, with: .color(.white.opacity(light)), lineWidth: 0.55)
            }

            // Bottom rim catch-light so puck separates cleanly from dark header backgrounds
            var bottomRim = Path()
            bottomRim.move(to: CGPoint(x: -rx + 0.4, y: botY))
            bottomRim.addCurve(to: CGPoint(x: 0, y: botY + ry),
                               control1: CGPoint(x: -rx + 0.4, y: botY + ry * k),
                               control2: CGPoint(x: -rx * k, y: botY + ry))
            bottomRim.addCurve(to: CGPoint(x: rx - 0.4, y: botY),
                               control1: CGPoint(x: rx * k, y: botY + ry),
                               control2: CGPoint(x: rx - 0.4, y: botY + ry * k))
            ctx.stroke(
                bottomRim,
                with: .linearGradient(
                    Gradient(colors: [Color(hubHex: "#7E899B").opacity(0.65), Color(hubHex: "#4E5766").opacity(0.45), Color(hubHex: "#7E899B").opacity(0.65)]),
                    startPoint: CGPoint(x: -rx, y: botY),
                    endPoint: CGPoint(x: rx, y: botY)
                ),
                lineWidth: 0.85
            )

            // Top face with realistic studio rubber sheen (matching 3D light direction of the emoji balls)
            let topRect = CGRect(x: -rx, y: topY - ry, width: rx * 2, height: ry * 2)
            let topEllipse = Path(ellipseIn: topRect)
            let topGradient = Gradient(stops: [
                .init(color: Color(hubHex: "#6D7788"), location: 0.0),
                .init(color: Color(hubHex: "#3C4350"), location: 0.38),
                .init(color: Color(hubHex: "#1E222B"), location: 0.82),
                .init(color: Color(hubHex: "#2A303B"), location: 1.0),
            ])
            ctx.fill(
                topEllipse,
                with: .radialGradient(
                    topGradient,
                    center: CGPoint(x: -rx * 0.36, y: topY - ry * 0.38),
                    startRadius: 0.5,
                    endRadius: rx * 1.45
                )
            )

            // Subtle inner recessed rubber ring on the top face
            let innerRect = CGRect(x: -rx * 0.72, y: topY - ry * 0.68, width: rx * 1.44, height: ry * 1.36)
            ctx.stroke(Path(ellipseIn: innerRect), with: .color(.white.opacity(0.11)), lineWidth: 0.65)

            // Soft top-left specular crescent highlight (classic 3D emoji gloss cue)
            var clippedTop = ctx
            clippedTop.clip(to: topEllipse)
            let glossRect = CGRect(x: -rx * 0.82, y: topY - ry * 0.92, width: rx * 1.15, height: ry * 0.95)
            clippedTop.fill(
                Path(ellipseIn: glossRect),
                with: .radialGradient(
                    Gradient(colors: [.white.opacity(0.28), .white.opacity(0.0)]),
                    center: CGPoint(x: -rx * 0.35, y: topY - ry * 0.45),
                    startRadius: 0.2,
                    endRadius: rx * 0.68
                )
            )

            // Chamfered metallic-silver top edge bevel (reads clearly on dark glass without looking wireframe)
            let bevelGradient = Gradient(colors: [
                Color.white.opacity(0.72),
                Color(hubHex: "#9BA5B6").opacity(0.32),
                Color(hubHex: "#6C7587").opacity(0.55)
            ])
            ctx.stroke(
                topEllipse,
                with: .linearGradient(bevelGradient, startPoint: CGPoint(x: -rx, y: topY - ry), endPoint: CGPoint(x: rx, y: topY + ry)),
                lineWidth: 0.95
            )
        }
        .accessibilityHidden(true)
    }
}
