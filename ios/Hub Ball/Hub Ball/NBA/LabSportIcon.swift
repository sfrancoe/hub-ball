import SwiftUI

/// Cohesive custom vector emblems for all four leagues (replacing mixed emojis).
struct LabSportIcon: View {
    let sport: LabSport
    var selected: Bool = true

    private var strokeColor: Color {
        selected ? .white : .white.opacity(0.76)
    }

    private var seamColor: Color {
        selected ? HubBallTheme.accentBlue : .white.opacity(0.60)
    }

    var body: some View {
        Canvas { context, size in
            var drawing = context
            drawing.translateBy(x: size.width / 2, y: size.height / 2)
            let scale = min(size.width, size.height) / 28
            drawing.scaleBy(x: scale, y: scale)

            switch sport {
            case .mlb:
                drawBaseball(&drawing)
            case .nhl:
                drawHockeyPuck(&drawing)
            case .nba:
                drawBasketball(&drawing)
            case .nfl:
                drawFootball(&drawing)
            }
        }
        .accessibilityHidden(true)
    }

    private func drawBaseball(_ ctx: inout GraphicsContext) {
        let r: CGFloat = 10.8
        let circle = Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
        ctx.fill(circle, with: .color(Color(hubHex: "#1E242E")))

        var clipped = ctx
        clipped.clip(to: circle)

        var leftSeam = Path()
        leftSeam.move(to: CGPoint(x: -5.8, y: -9.8))
        leftSeam.addCurve(to: CGPoint(x: -5.8, y: 9.8),
                          control1: CGPoint(x: -0.8, y: -4.2),
                          control2: CGPoint(x: -0.8, y: 4.2))

        var rightSeam = Path()
        rightSeam.move(to: CGPoint(x: 5.8, y: -9.8))
        rightSeam.addCurve(to: CGPoint(x: 5.8, y: 9.8),
                           control1: CGPoint(x: 0.8, y: -4.2),
                           control2: CGPoint(x: 0.8, y: 4.2))

        let seamStyle = StrokeStyle(lineWidth: 1.35, lineCap: .round)
        clipped.stroke(leftSeam, with: .color(seamColor), style: seamStyle)
        clipped.stroke(rightSeam, with: .color(seamColor), style: seamStyle)

        var stitches = Path()
        for (y, xOff): (CGFloat, CGFloat) in [(-5.4, 3.6), (-1.8, 2.5), (1.8, 2.5), (5.4, 3.6)] {
            stitches.move(to: CGPoint(x: -xOff - 1.3, y: y - 0.9))
            stitches.addLine(to: CGPoint(x: -xOff + 1.3, y: y + 0.9))
            stitches.move(to: CGPoint(x: xOff + 1.3, y: y - 0.9))
            stitches.addLine(to: CGPoint(x: xOff - 1.3, y: y + 0.9))
        }
        clipped.stroke(stitches, with: .color(seamColor), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))

        ctx.stroke(circle, with: .color(strokeColor), lineWidth: 1.55)
    }

    private func drawHockeyPuck(_ ctx: inout GraphicsContext) {
        let rx: CGFloat = 11.2, ry: CGFloat = 4.6, half: CGFloat = 2.8
        let k: CGFloat = 0.5523
        var silhouette = Path()
        silhouette.move(to: CGPoint(x: -rx, y: -half))
        silhouette.addCurve(to: CGPoint(x: 0, y: -half - ry),
                            control1: CGPoint(x: -rx, y: -half - ry * k),
                            control2: CGPoint(x: -rx * k, y: -half - ry))
        silhouette.addCurve(to: CGPoint(x: rx, y: -half),
                            control1: CGPoint(x: rx * k, y: -half - ry),
                            control2: CGPoint(x: rx, y: -half - ry * k))
        silhouette.addLine(to: CGPoint(x: rx, y: half))
        silhouette.addCurve(to: CGPoint(x: 0, y: half + ry),
                            control1: CGPoint(x: rx, y: half + ry * k),
                            control2: CGPoint(x: rx * k, y: half + ry))
        silhouette.addCurve(to: CGPoint(x: -rx, y: half),
                            control1: CGPoint(x: -rx * k, y: half + ry),
                            control2: CGPoint(x: -rx, y: half + ry * k))
        silhouette.closeSubpath()

        ctx.fill(silhouette, with: .color(Color(hubHex: "#161B22")))
        var ridges = Path()
        for x: CGFloat in [-7.2, -3.6, 0, 3.6, 7.2] {
            let curveY = ry * (1 - (x / rx) * (x / rx)).squareRoot()
            ridges.move(to: CGPoint(x: x, y: -half + curveY + 0.8))
            ridges.addLine(to: CGPoint(x: x, y: half + curveY - 0.8))
        }
        ctx.stroke(ridges, with: .color(seamColor.opacity(0.65)), lineWidth: 0.9)

        let top = Path(ellipseIn: CGRect(x: -rx, y: -half - ry, width: rx * 2, height: ry * 2))
        ctx.fill(top, with: .color(Color(hubHex: "#262D38")))
        ctx.stroke(top, with: .color(strokeColor), lineWidth: 1.25)
        ctx.stroke(silhouette, with: .color(strokeColor), lineWidth: 1.55)
    }

    private func drawBasketball(_ ctx: inout GraphicsContext) {
        let r: CGFloat = 10.8
        let circle = Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
        ctx.fill(circle, with: .color(Color(hubHex: "#1E242E")))

        var clipped = ctx
        clipped.clip(to: circle)

        var lines = Path()
        // Vertical & horizontal center ribs
        lines.move(to: CGPoint(x: 0, y: -r))
        lines.addLine(to: CGPoint(x: 0, y: r))
        lines.move(to: CGPoint(x: -r, y: 0))
        lines.addLine(to: CGPoint(x: r, y: 0))
        // Left & right side arcs
        lines.move(to: CGPoint(x: -7.6, y: -8.5))
        lines.addCurve(to: CGPoint(x: -7.6, y: 8.5),
                       control1: CGPoint(x: -2.6, y: -3.5),
                       control2: CGPoint(x: -2.6, y: 3.5))
        lines.move(to: CGPoint(x: 7.6, y: -8.5))
        lines.addCurve(to: CGPoint(x: 7.6, y: 8.5),
                       control1: CGPoint(x: 2.6, y: -3.5),
                       control2: CGPoint(x: 2.6, y: 3.5))

        clipped.stroke(lines, with: .color(seamColor), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
        ctx.stroke(circle, with: .color(strokeColor), lineWidth: 1.55)
    }

    private func drawFootball(_ ctx: inout GraphicsContext) {
        var rotated = ctx
        rotated.rotate(by: .degrees(-36))

        let rx: CGFloat = 12.0, ry: CGFloat = 7.4
        var body = Path()
        body.move(to: CGPoint(x: -rx, y: 0))
        body.addQuadCurve(to: CGPoint(x: rx, y: 0), control: CGPoint(x: 0, y: -ry * 1.85))
        body.addQuadCurve(to: CGPoint(x: -rx, y: 0), control: CGPoint(x: 0, y: ry * 1.85))
        body.closeSubpath()

        rotated.fill(body, with: .color(Color(hubHex: "#1E242E")))

        var clipped = rotated
        clipped.clip(to: body)

        // End stripes
        var stripes = Path()
        stripes.move(to: CGPoint(x: -7.2, y: -6.5))
        stripes.addLine(to: CGPoint(x: -7.2, y: 6.5))
        stripes.move(to: CGPoint(x: 7.2, y: -6.5))
        stripes.addLine(to: CGPoint(x: 7.2, y: 6.5))
        clipped.stroke(stripes, with: .color(strokeColor.opacity(0.45)), lineWidth: 1.3)

        // Center spine + cross laces
        var laces = Path()
        laces.move(to: CGPoint(x: -4.2, y: 0))
        laces.addLine(to: CGPoint(x: 4.2, y: 0))
        for x: CGFloat in [-2.8, -0.95, 0.95, 2.8] {
            laces.move(to: CGPoint(x: x, y: -2.2))
            laces.addLine(to: CGPoint(x: x, y: 2.2))
        }
        clipped.stroke(laces, with: .color(seamColor), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))

        rotated.stroke(body, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.55, lineJoin: .round))
    }
}
