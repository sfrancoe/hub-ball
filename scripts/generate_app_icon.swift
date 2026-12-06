#!/usr/bin/env swift
// Generates flagship 1024x1024 Hub Ball App Icons (Default, Dark, Tinted) matching HubBallTheme.
import AppKit
import CoreGraphics
import Foundation

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconSet = root.appendingPathComponent("ios/Hub Ball/Hub Ball/Assets.xcassets/AppIcon.appiconset")

enum IconVariant { case standard, dark, tinted }

func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    NSColor(calibratedRed: r, green: g, blue: b, alpha: a).cgColor
}

func renderIcon(_ variant: IconVariant, size: Int = 1024) -> Data {
    let s = CGFloat(size)
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { fatalError("Failed to create CGContext") }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // 1. Background canvas
    if variant == .tinted {
        let bg = CGGradient(
            colorsSpace: cs,
            colors: [rgba(0.16, 0.16, 0.18), rgba(0.06, 0.06, 0.07)] as CFArray,
            locations: [0, 1]
        )!
        ctx.drawLinearGradient(bg, start: CGPoint(x: s/2, y: s), end: CGPoint(x: s/2, y: 0), options: [])
    } else {
        // Obsidian base
        let topBg = variant == .dark ? rgba(0.055, 0.070, 0.105) : rgba(0.075, 0.098, 0.145)
        let botBg = rgba(0.032, 0.039, 0.058)
        let bg = CGGradient(colorsSpace: cs, colors: [topBg, botBg] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(bg, start: CGPoint(x: s/2, y: s), end: CGPoint(x: s/2, y: 0), options: [])

        // Stadium ambient radial glows (Electric Blue top-left, subtle Emerald bottom-right)
        let blueGlow = CGGradient(
            colorsSpace: cs,
            colors: [rgba(0.23, 0.62, 1.0, variant == .dark ? 0.30 : 0.38), rgba(0.23, 0.62, 1.0, 0.0)] as CFArray,
            locations: [0, 1]
        )!
        ctx.drawRadialGradient(blueGlow, startCenter: CGPoint(x: s * 0.24, y: s * 0.80), startRadius: 0,
                               endCenter: CGPoint(x: s * 0.28, y: s * 0.76), endRadius: s * 0.68, options: [])

        let emeraldGlow = CGGradient(
            colorsSpace: cs,
            colors: [rgba(0.19, 0.82, 0.35, variant == .dark ? 0.16 : 0.22), rgba(0.19, 0.82, 0.35, 0.0)] as CFArray,
            locations: [0, 1]
        )!
        ctx.drawRadialGradient(emeraldGlow, startCenter: CGPoint(x: s * 0.82, y: s * 0.18), startRadius: 0,
                               endCenter: CGPoint(x: s * 0.78, y: s * 0.22), endRadius: s * 0.56, options: [])
    }

    // 2. Center glassmorphic medallion ring (4-quadrant segmented precision halo)
    let center = CGPoint(x: s * 0.5, y: s * 0.5)
    let outerR = s * 0.415
    let innerR = s * 0.372
    let medallionRect = CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2)

    // Subtle dark glass inner disk
    ctx.saveGState()
    ctx.addEllipse(in: medallionRect)
    ctx.clip()
    let diskTop = variant == .tinted ? rgba(0.24, 0.24, 0.26, 0.75) : rgba(0.14, 0.17, 0.23, 0.82)
    let diskBot = variant == .tinted ? rgba(0.08, 0.08, 0.09, 0.90) : rgba(0.05, 0.065, 0.095, 0.92)
    let diskGrad = CGGradient(colorsSpace: cs, colors: [diskTop, diskBot] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(diskGrad, start: CGPoint(x: s/2, y: center.y + innerR), end: CGPoint(x: s/2, y: center.y - innerR), options: [])
    ctx.restoreGState()

    // Inner glass specular border
    ctx.setStrokeColor(rgba(1, 1, 1, variant == .tinted ? 0.28 : 0.20))
    ctx.setLineWidth(s * 0.008)
    ctx.strokeEllipse(in: medallionRect)

    // 4-sport precision outer segmented arcs (4 crisp 76-degree arcs with 14-degree gaps at N/E/S/W)
    let arcWidth = s * 0.022
    let gapRad: CGFloat = 0.13
    let quadrants: [(CGFloat, CGFloat, CGColor)] = [
        (0 + gapRad, .pi / 2 - gapRad, variant == .tinted ? rgba(0.92, 0.92, 0.95) : rgba(0.23, 0.62, 1.0, 0.95)), // Electric blue
        (.pi / 2 + gapRad, .pi - gapRad, variant == .tinted ? rgba(0.75, 0.75, 0.78) : rgba(1.0, 1.0, 1.0, 0.85)), // Crisp white
        (.pi + gapRad, 1.5 * .pi - gapRad, variant == .tinted ? rgba(0.92, 0.92, 0.95) : rgba(0.29, 0.87, 0.50, 0.92)), // Emerald win green
        (1.5 * .pi + gapRad, 2 * .pi - gapRad, variant == .tinted ? rgba(0.75, 0.75, 0.78) : rgba(0.23, 0.62, 1.0, 0.75)), // Sky accent
    ]
    ctx.setLineCap(.round)
    ctx.setLineWidth(arcWidth)
    for (startA, endA, col) in quadrants {
        ctx.setStrokeColor(col)
        ctx.addArc(center: center, radius: outerR, startAngle: startA, endAngle: endA, clockwise: false)
        ctx.strokePath()
    }

    // 3. Stacked flagship typography: "HUB" (pure white) over "BALL" (electric blue)
    let fontName = "AvenirNextCondensed-Heavy"
    let hubFont = NSFont(name: fontName, size: s * 0.255) ?? NSFont.systemFont(ofSize: s * 0.255, weight: .black)
    let ballFont = NSFont(name: fontName, size: s * 0.255) ?? NSFont.systemFont(ofSize: s * 0.255, weight: .black)

    let shadow = NSShadow()
    shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.55)
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
    shadow.shadowBlurRadius = s * 0.028

    let hubAttrs: [NSAttributedString.Key: Any] = [
        .font: hubFont,
        .foregroundColor: NSColor.white,
        .kern: s * 0.012,
        .shadow: shadow
    ]
    let ballColor = variant == .tinted
        ? NSColor(calibratedWhite: 0.82, alpha: 1)
        : NSColor(calibratedRed: 0.231, green: 0.620, blue: 1.0, alpha: 1) // #3B9EFF HubBallTheme.accentBlue
    let ballAttrs: [NSAttributedString.Key: Any] = [
        .font: ballFont,
        .foregroundColor: ballColor,
        .kern: s * 0.010,
        .shadow: shadow
    ]

    let hubStr = NSString(string: "HUB")
    let ballStr = NSString(string: "BALL")
    let hubSize = hubStr.size(withAttributes: hubAttrs)
    let ballSize = ballStr.size(withAttributes: ballAttrs)

    let lineGap = s * 0.030
    let capH = hubFont.capHeight
    let totalVisualH = capH * 2 + lineGap
    let topBaseline = center.y + totalVisualH / 2 - capH
    let botBaseline = center.y - totalVisualH / 2

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    hubStr.draw(at: NSPoint(x: (s - hubSize.width) / 2, y: topBaseline + hubFont.descender), withAttributes: hubAttrs)
    ballStr.draw(at: NSPoint(x: (s - ballSize.width) / 2, y: botBaseline + ballFont.descender), withAttributes: ballAttrs)
    NSGraphicsContext.restoreGraphicsState()

    guard let cg = ctx.makeImage() else { fatalError("makeImage failed") }
    return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!
}

try renderIcon(.standard).write(to: iconSet.appendingPathComponent("AppIcon-FourSport.png"))
try renderIcon(.dark).write(to: iconSet.appendingPathComponent("AppIcon-FourSport-Dark.png"))
try renderIcon(.tinted).write(to: iconSet.appendingPathComponent("AppIcon-FourSport-Tinted.png"))

let contents = """
{
  "images" : [
    {
      "filename" : "AppIcon-FourSport.png",
      "idiom" : "universal",
      "platform" : "ios",
      "size" : "1024x1024"
    },
    {
      "appearances" : [
        {
          "appearance" : "luminosity",
          "value" : "dark"
        }
      ],
      "filename" : "AppIcon-FourSport-Dark.png",
      "idiom" : "universal",
      "platform" : "ios",
      "size" : "1024x1024"
    },
    {
      "appearances" : [
        {
          "appearance" : "luminosity",
          "value" : "tinted"
        }
      ],
      "filename" : "AppIcon-FourSport-Tinted.png",
      "idiom" : "universal",
      "platform" : "ios",
      "size" : "1024x1024"
    }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
"""
try contents.write(to: iconSet.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
print("Generated Default, Dark, and Tinted 1024x1024 App Icons.")
