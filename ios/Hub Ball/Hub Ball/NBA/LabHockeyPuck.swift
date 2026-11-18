import SwiftUI

/// The same puck geometry and palette as scripts/draw_lab_icon.swift.
struct LabHockeyPuck: View {
    var body: some View {
        Canvas { context, size in
            var drawing = context
            drawing.translateBy(x: size.width / 2, y: size.height / 2)
            drawing.scaleBy(x: size.width / 28, y: size.height / 28)
            let rx: CGFloat = 11.5, ry: CGFloat = 4.8, half: CGFloat = 2.8
            let k: CGFloat = 0.5523
            var silhouette = Path()
            silhouette.move(to: CGPoint(x: -rx, y: -half))
            silhouette.addCurve(to: CGPoint(x: 0, y: -half - ry), control1: CGPoint(x: -rx, y: -half - ry * k), control2: CGPoint(x: -rx * k, y: -half - ry))
            silhouette.addCurve(to: CGPoint(x: rx, y: -half), control1: CGPoint(x: rx * k, y: -half - ry), control2: CGPoint(x: rx, y: -half - ry * k))
            silhouette.addLine(to: CGPoint(x: rx, y: half))
            silhouette.addCurve(to: CGPoint(x: 0, y: half + ry), control1: CGPoint(x: rx, y: half + ry * k), control2: CGPoint(x: rx * k, y: half + ry))
            silhouette.addCurve(to: CGPoint(x: -rx, y: half), control1: CGPoint(x: -rx * k, y: half + ry), control2: CGPoint(x: -rx, y: half + ry * k))
            silhouette.closeSubpath()
            drawing.fill(silhouette, with: .color(Color(hubHex: "#141414")))
            var ridges = Path()
            for x: CGFloat in [-7.5, -3.8, 0, 3.8, 7.5] {
                let curveY = ry * (1 - (x / rx) * (x / rx)).squareRoot()
                ridges.move(to: CGPoint(x: x, y: -half + curveY + 0.9))
                ridges.addLine(to: CGPoint(x: x, y: half + curveY - 0.9))
            }
            drawing.stroke(ridges, with: .color(Color(hubHex: "#3A3A3A")), lineWidth: 0.8)
            let top = Path(ellipseIn: CGRect(x: -rx, y: -half - ry, width: rx * 2, height: ry * 2))
            drawing.fill(top, with: .color(Color(hubHex: "#2C2C2C")))
            drawing.stroke(top, with: .color(.white), lineWidth: 1.2)
            drawing.stroke(silhouette, with: .color(.white), lineWidth: 1.5)
        }
        .accessibilityHidden(true)
    }
}
