#!/usr/bin/env swift
// Original sport-equipment illustrations. No third-party artwork or network access.
import AppKit
import Foundation

// Optionally regenerate just one mark, e.g. `swift ... nhl:1`.
let onlyTeam = CommandLine.arguments.dropFirst().first
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let catalog = root.appendingPathComponent("ios/Hub Ball/LabResources/TeamLogos.xcassets")
let navy = NSColor(calibratedRed: 0.035, green: 0.09, blue: 0.15, alpha: 1)
let sports = ["mlb", "nba", "nfl", "nhl"]
func color(_ hex: String) -> NSColor {
    let value = UInt32(hex.replacingOccurrences(of: "#", with: ""), radix: 16) ?? 0
    let r = CGFloat((value >> 16) & 255) / 255
    let g = CGFloat((value >> 8) & 255) / 255
    let b = CGFloat(value & 255) / 255
    let base = NSColor(calibratedRed: r, green: g, blue: b, alpha: 1)
    var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
    base.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
    // Lift brightness without adding white, keeping the original color family vivid.
    // Shift deep blues slightly toward bright azure so they read against navy.
    if saturation > 0.15 {
        if hue >= 0.59 && hue < 0.70 { hue = min(hue, 0.60) }
        return NSColor(calibratedHue: hue, saturation: max(saturation, 0.82), brightness: max(brightness, 0.92), alpha: 1)
    }
    return NSColor(calibratedHue: hue, saturation: saturation, brightness: max(brightness, 0.75), alpha: 1)
}
func curve(_ points: [CGPoint], width: CGFloat = 7) {
    let path = NSBezierPath(); path.lineWidth = width; path.lineCapStyle = .round; path.lineJoinStyle = .round
    path.move(to: points[0]); path.curve(to: points[3], controlPoint1: points[1], controlPoint2: points[2]); path.stroke()
}
func line(_ a: CGPoint, _ b: CGPoint, width: CGFloat = 7) {
    let path = NSBezierPath(); path.lineWidth = width; path.lineCapStyle = .round; path.move(to: a); path.line(to: b); path.stroke()
}
func render(_ sport: String, _ tint: NSColor, outline: NSColor = navy, outlineBody: Bool = false) -> Data {
    let image = NSImage(size: NSSize(width: 128, height: 128))
    image.lockFocus(); tint.setFill()
    if sport == "nfl" {
        let ball = NSBezierPath(); ball.move(to: CGPoint(x: 14, y: 27)); ball.curve(to: CGPoint(x: 104, y: 104), controlPoint1: CGPoint(x: 15, y: 82), controlPoint2: CGPoint(x: 58, y: 114)); ball.curve(to: CGPoint(x: 14, y: 27), controlPoint1: CGPoint(x: 111, y: 51), controlPoint2: CGPoint(x: 67, y: 15)); ball.close(); ball.fill()
        navy.setStroke(); line(CGPoint(x: 43, y: 50), CGPoint(x: 78, y: 81), width: 5)
        for i in 0..<4 { let x = CGFloat(48 + i * 8); let y = CGFloat(55 + i * 7); line(CGPoint(x: x-4, y: y+5), CGPoint(x: x+4, y: y-5), width: 4) }
    } else if sport == "nhl" {
        // An oblique puck with a broad, uncluttered top and a visible lower edge.
        let body = NSBezierPath(roundedRect: NSRect(x: 15, y: 28, width: 98, height: 62), xRadius: 25, yRadius: 25); body.fill()
        outline.setStroke()
        if outlineBody { body.lineWidth = 6; body.stroke() }
        let arc = NSBezierPath(); arc.lineWidth = 6; arc.move(to: CGPoint(x: 18, y: 64)); arc.curve(to: CGPoint(x: 110, y: 64), controlPoint1: CGPoint(x: 20, y: 35), controlPoint2: CGPoint(x: 108, y: 35)); arc.stroke()
        let top = NSBezierPath(ovalIn: NSRect(x: 15, y: 48, width: 98, height: 48)); top.lineWidth = 6; top.stroke()
    } else {
        NSBezierPath(ovalIn: NSRect(x: 12, y: 12, width: 104, height: 104)).fill(); navy.setStroke()
        if sport == "nba" {
            curve([CGPoint(x: 33,y: 18), CGPoint(x: 15,y: 57), CGPoint(x: 36,y: 94), CGPoint(x: 71,y: 116)])
            curve([CGPoint(x: 13,y: 75), CGPoint(x: 51,y: 86), CGPoint(x: 83,y: 67), CGPoint(x: 110,y: 44)])
            curve([CGPoint(x: 53,y: 13), CGPoint(x: 34,y: 53), CGPoint(x: 61,y: 94), CGPoint(x: 99,y: 104)])
        } else {
            curve([CGPoint(x: 32,y: 20), CGPoint(x: 66,y: 45), CGPoint(x: 67,y: 83), CGPoint(x: 32,y: 108)], width: 5)
            curve([CGPoint(x: 96,y: 20), CGPoint(x: 62,y: 45), CGPoint(x: 61,y: 83), CGPoint(x: 96,y: 108)], width: 5)
            for y in stride(from: 37, through: 91, by: 13) {
                let x: CGFloat = (y == 37 || y == 89) ? 43 : 51
                line(CGPoint(x: x-5, y: CGFloat(y)+4), CGPoint(x: x+5, y: CGFloat(y)-4), width: 4)
                line(CGPoint(x: 128-x-5, y: CGFloat(y)-4), CGPoint(x: 128-x+5, y: CGFloat(y)+4), width: 4)
            }
        }
    }
    image.unlockFocus()
    let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
    return bitmap.representation(using: .png, properties: [:])!
}
let fm = FileManager.default
var generated = 0
for sport in sports {
    let filename = sport == "mlb" ? "mlb-lab" : sport
    let data = try Data(contentsOf: root.appendingPathComponent("config/\(filename)-teams.json"))
    let teams = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
    for team in teams {
        let id = team["id"] as! String
        if let onlyTeam, onlyTeam != "\(sport):\(id)" { continue }
        generated += 1
        let folder = catalog.appendingPathComponent("LabTeam-\(sport)-\(id).imageset")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let isBruins = sport == "nhl" && id == "1"
        let markColor: String
        if isBruins { markColor = team["alternateColor"] as! String }
        else if sport == "mlb" && team["abbreviation"] as? String == "BOS" {
            markColor = teams.first { $0["abbreviation"] as? String == "CIN" }!["color"] as! String
        } else { markColor = team["color"] as! String }
        try render(sport, color(markColor), outline: isBruins ? .black : navy, outlineBody: isBruins).write(to: folder.appendingPathComponent("logo.png"))
        let contents = "{\"images\":[{\"filename\":\"logo.png\",\"idiom\":\"universal\"}],\"info\":{\"author\":\"xcode\",\"version\":1},\"properties\":{\"template-rendering-intent\":\"original\"}}\n"
        try contents.write(to: folder.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
    }
}
guard generated > 0 else { fatalError("Unknown team: \(onlyTeam ?? "")") }
print("Generated \(generated) team marks")
// Replace the unused league artwork as well, so it cannot be bundled by accident.
for sport in sports where onlyTeam == nil {
    let folder = root.appendingPathComponent("ios/Hub Ball/Hub Ball/Assets.xcassets/League-\(sport).imageset")
    try render(sport, color("#EBAA45")).write(to: folder.appendingPathComponent("logo.png"))
}
