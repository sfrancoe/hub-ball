#!/usr/bin/env swift
// Original IP-safe Hub Ball team crests (circular two-tone team medallions with bold abbreviations).
// Zero third-party artwork or network access. Renders 192x192 PNGs directly into Assets.xcassets.
import AppKit
import CoreGraphics
import Foundation

let onlyTeam = CommandLine.arguments.dropFirst().first
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let catalog = root.appendingPathComponent("ios/Hub Ball/Hub Ball/Assets.xcassets")
let sports = ["mlb", "nba", "nfl", "nhl"]

struct RGB {
    let r: CGFloat, g: CGFloat, b: CGFloat
    var nsColor: NSColor { NSColor(calibratedRed: r, green: g, blue: b, alpha: 1) }
    var luminance: CGFloat { 0.2126 * r + 0.7152 * g + 0.0722 * b }
    func mixed(with other: RGB, amount: CGFloat) -> RGB {
        RGB(r: r + (other.r - r) * amount, g: g + (other.g - g) * amount, b: b + (other.b - b) * amount)
    }
    func darkened(_ factor: CGFloat) -> RGB {
        RGB(r: max(0, r * (1 - factor)), g: max(0, g * (1 - factor)), b: max(0, b * (1 - factor)))
    }
    func lightened(_ factor: CGFloat) -> RGB {
        RGB(r: min(1, r + (1 - r) * factor), g: min(1, g + (1 - g) * factor), b: min(1, b + (1 - b) * factor))
    }
}

func parseHex(_ hex: String?) -> RGB? {
    guard let hex else { return nil }
    let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
    guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else { return nil }
    return RGB(
        r: CGFloat((value >> 16) & 255) / 255,
        g: CGFloat((value >> 8) & 255) / 255,
        b: CGFloat(value & 255) / 255
    )
}

func resolvedPalette(primaryHex: String?, alternateHex: String?, sport: String, abbr: String) -> (primary: RGB, accent: RGB) {
    // Signature overrides for teams whose raw registry hex is pure black/near-black so they read vividly on dark UI.
    var primary = parseHex(primaryHex) ?? RGB(r: 0.16, g: 0.28, b: 0.48)
    var accent = parseHex(alternateHex) ?? primary.lightened(0.35)

    if sport == "nhl" && abbr == "BOS" {
        primary = RGB(r: 0.09, g: 0.09, b: 0.10)
        accent = RGB(r: 0.99, g: 0.72, b: 0.09)
    } else if sport == "nfl" && abbr == "NE" {
        primary = RGB(r: 0.05, g: 0.14, b: 0.30)
        accent = RGB(r: 0.78, g: 0.06, b: 0.18)
    } else if sport == "mlb" && abbr == "BOS" {
        primary = RGB(r: 0.74, g: 0.12, b: 0.18)
        accent = RGB(r: 0.08, g: 0.15, b: 0.30)
    } else if primary.luminance < 0.035 {
        // Lift pure-black teams to rich charcoal-obsidian so the medallion has depth and contrast.
        primary = RGB(r: 0.12, g: 0.13, b: 0.16)
        if accent.luminance < 0.15 { accent = RGB(r: 0.78, g: 0.80, b: 0.84) }
    } else if primary.luminance > 0.82 {
        // Very light / white primaries: swap with alternate if alternate is richer.
        if accent.luminance < 0.72 {
            swap(&primary, &accent)
        } else {
            primary = primary.darkened(0.22)
        }
    }

    // Ensure accent ring pops nicely against primary
    let diff = abs(primary.luminance - accent.luminance)
    if diff < 0.12 && abs(primary.r - accent.r) + abs(primary.g - accent.g) + abs(primary.b - accent.b) < 0.25 {
        accent = primary.luminance > 0.45 ? primary.darkened(0.42) : primary.lightened(0.45)
    }
    return (primary, accent)
}

func renderCrest(abbr: String, primary: RGB, accent: RGB, size: Int = 192) -> Data {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { fatalError("Failed to create CGContext") }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let pad: CGFloat = s * 0.045
    let outerRect = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let innerPad: CGFloat = pad + s * 0.052
    let innerRect = CGRect(x: innerPad, y: innerPad, width: s - innerPad * 2, height: s - innerPad * 2)

    // 1. Outer accent trim ring with subtle vertical studio sheen
    ctx.saveGState()
    ctx.addEllipse(in: outerRect)
    ctx.clip()
    let ringTop = accent.lightened(0.18).nsColor.cgColor
    let ringBot = accent.darkened(0.18).nsColor.cgColor
    if let ringGrad = CGGradient(colorsSpace: colorSpace, colors: [ringTop, ringBot] as CFArray, locations: [0, 1]) {
        ctx.drawLinearGradient(ringGrad, start: CGPoint(x: s * 0.5, y: s - pad), end: CGPoint(x: s * 0.5, y: pad), options: [])
    }
    ctx.restoreGState()

    // Subtle dark hairline separator between ring and medallion face
    let sepPad = innerPad - s * 0.012
    ctx.setFillColor(NSColor(calibratedWhite: 0.04, alpha: 0.65).cgColor)
    ctx.fillEllipse(in: CGRect(x: sepPad, y: sepPad, width: s - sepPad * 2, height: s - sepPad * 2))

    // 2. Main medallion face with rich radial + linear team gradient
    ctx.saveGState()
    ctx.addEllipse(in: innerRect)
    ctx.clip()

    let faceTop = primary.lightened(0.16).nsColor.cgColor
    let faceMid = primary.nsColor.cgColor
    let faceBot = primary.darkened(0.28).nsColor.cgColor
    if let faceGrad = CGGradient(colorsSpace: colorSpace, colors: [faceTop, faceMid, faceBot] as CFArray, locations: [0, 0.52, 1]) {
        ctx.drawLinearGradient(faceGrad, start: CGPoint(x: s * 0.25, y: s - innerPad), end: CGPoint(x: s * 0.75, y: innerPad), options: [])
    }

    // Subtle diagonal athletic band for unmistakable handcrafted medallion depth
    ctx.saveGState()
    ctx.translateBy(x: s * 0.5, y: s * 0.5)
    ctx.rotate(by: -0.52)
    ctx.setFillColor(accent.nsColor.withAlphaComponent(0.15).cgColor)
    ctx.fill(CGRect(x: -s, y: s * 0.14, width: s * 2, height: s * 0.20))
    ctx.setFillColor(NSColor(calibratedWhite: 1.0, alpha: 0.07).cgColor)
    ctx.fill(CGRect(x: -s, y: s * 0.34, width: s * 2, height: s * 0.06))
    ctx.restoreGState()

    // Soft top specular arc
    if let glossGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [NSColor(calibratedWhite: 1.0, alpha: 0.22).cgColor, NSColor(calibratedWhite: 1.0, alpha: 0.0).cgColor] as CFArray,
        locations: [0, 1]
    ) {
        ctx.drawRadialGradient(
            glossGrad,
            startCenter: CGPoint(x: s * 0.38, y: s * 0.80), startRadius: 0,
            endCenter: CGPoint(x: s * 0.45, y: s * 0.65), endRadius: s * 0.52,
            options: []
        )
    }
    ctx.restoreGState()

    // 3. Crisp inner specular rim + outer dark-UI visibility rim
    ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor)
    ctx.setLineWidth(s * 0.012)
    ctx.strokeEllipse(in: innerRect.insetBy(dx: s * 0.006, dy: s * 0.006))

    ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.18).cgColor)
    ctx.setLineWidth(s * 0.010)
    ctx.strokeEllipse(in: outerRect.insetBy(dx: s * 0.005, dy: s * 0.005))

    // 4. Bold, ultra-legible centered monogram abbreviation
    let textColor: NSColor = primary.luminance > 0.58
        ? NSColor(calibratedRed: 0.07, green: 0.08, blue: 0.11, alpha: 1)
        : NSColor.white

    let len = abbr.count
    let fontSize: CGFloat = len <= 2 ? s * 0.40 : (len == 3 ? s * 0.335 : s * 0.27)
    let font = NSFont(name: "AvenirNextCondensed-Heavy", size: fontSize)
        ?? NSFont.systemFont(ofSize: fontSize, weight: .black)

    let shadow = NSShadow()
    shadow.shadowColor = primary.luminance > 0.58
        ? NSColor(calibratedWhite: 1.0, alpha: 0.35)
        : NSColor(calibratedWhite: 0.0, alpha: 0.55)
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.014)
    shadow.shadowBlurRadius = s * 0.028

    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: textColor,
        .kern: len <= 2 ? 1.5 : 0.6,
        .shadow: shadow
    ]
    let nsText = NSString(string: abbr)
    let textSize = nsText.size(withAttributes: attrs)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    let drawPoint = NSPoint(
        x: (s - textSize.width) / 2.0,
        y: (s - font.capHeight) / 2.0 + font.descender
    )
    nsText.draw(at: drawPoint, withAttributes: attrs)
    NSGraphicsContext.restoreGraphicsState()

    guard let cgImage = ctx.makeImage() else { fatalError("makeImage failed") }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("PNG encode failed") }
    return png
}

let fm = FileManager.default
var generated = 0
var sheetEntries: [(String, Data)] = []

for sport in sports {
    let filename = sport == "mlb" ? "mlb-lab" : sport
    let data = try Data(contentsOf: root.appendingPathComponent("config/\(filename)-teams.json"))
    let teams = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
    for team in teams {
        let id = team["id"] as! String
        if let onlyTeam, onlyTeam != "\(sport):\(id)" { continue }
        let abbr = (team["abbreviation"] as? String ?? "").uppercased()
        let (primary, accent) = resolvedPalette(
            primaryHex: team["color"] as? String,
            alternateHex: team["alternateColor"] as? String,
            sport: sport,
            abbr: abbr
        )
        let png = renderCrest(abbr: abbr, primary: primary, accent: accent)
        let folder = catalog.appendingPathComponent("LabTeam-\(sport)-\(id).imageset")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try png.write(to: folder.appendingPathComponent("logo.png"))
        let contents = """
        {
          "images" : [
            {
              "filename" : "logo.png",
              "idiom" : "universal"
            }
          ],
          "info" : {
            "author" : "xcode",
            "version" : 1
          },
          "properties" : {
            "template-rendering-intent" : "original"
          }
        }
        """
        try contents.write(to: folder.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
        sheetEntries.append(("\(sport.uppercased()) \(abbr)", png))
        generated += 1
    }
}

guard generated > 0 else { fatalError("Unknown team: \(onlyTeam ?? "")") }
print("Generated \(generated) IP-safe custom team crests into Assets.xcassets")

// Also emit a compact visual review contact sheet to /tmp when generating all teams
if onlyTeam == nil {
    let cols = 12
    let rows = (sheetEntries.count + cols - 1) / cols
    let cell = 84
    let width = cols * cell + 24
    let height = rows * cell + 24
    let cs = CGColorSpaceCreateDeviceRGB()
    if let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                           space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
        ctx.setFillColor(NSColor(calibratedRed: 0.043, green: 0.051, blue: 0.071, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (i, entry) in sheetEntries.enumerated() {
            let col = i % cols
            let row = i / cols
            let x = 12 + col * cell + 8
            let y = height - 12 - (row + 1) * cell + 8
            if let rep = NSBitmapImageRep(data: entry.1), let cg = rep.cgImage {
                ctx.draw(cg, in: CGRect(x: x, y: y, width: cell - 16, height: cell - 16))
            }
        }
        if let cg = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: "/tmp/hub-ball-crests-preview.png"))
            print("Saved visual review contact sheet to /tmp/hub-ball-crests-preview.png")
        }
    }
}
