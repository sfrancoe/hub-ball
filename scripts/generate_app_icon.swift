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
            colors: [rgba(0.14, 0.14, 0.16), rgba(0.05, 0.05, 0.06)] as CFArray,
            locations: [0, 1]
        )!
        ctx.drawLinearGradient(bg, start: CGPoint(x: s * 0.5, y: s), end: CGPoint(x: s * 0.5, y: 0), options: [])
    } else {
        // Smooth midnight-navy to obsidian gradient (deeper in Dark variant)
        let topBg = variant == .dark ? rgba(0.052, 0.086, 0.145) : rgba(0.072, 0.118, 0.188)
        let midBg = variant == .dark ? rgba(0.032, 0.052, 0.092) : rgba(0.045, 0.072, 0.122)
        let botBg = variant == .dark ? rgba(0.018, 0.026, 0.046) : rgba(0.025, 0.038, 0.065)
        let bg = CGGradient(
            colorsSpace: cs,
            colors: [topBg, midBg, botBg] as CFArray,
            locations: [0.0, 0.55, 1.0]
        )!
        ctx.drawLinearGradient(bg, start: CGPoint(x: s * 0.5, y: s), end: CGPoint(x: s * 0.5, y: 0), options: [])

        // Soft top stadium spotlight glow
        let topGlow = CGGradient(
            colorsSpace: cs,
            colors: [rgba(0.22, 0.58, 1.0, variant == .dark ? 0.22 : 0.28), rgba(0.22, 0.58, 1.0, 0.0)] as CFArray,
            locations: [0, 1]
        )!
        ctx.drawRadialGradient(
            topGlow,
            startCenter: CGPoint(x: s * 0.5, y: s * 0.96), startRadius: 0,
            endCenter: CGPoint(x: s * 0.5, y: s * 0.88), endRadius: s * 0.58,
            options: []
        )
    }

    // 2. Wide, high-legibility stacked typography: "HUB" (white) over "BALL" (luminous sky blue)
    func makeFont(_ pt: CGFloat) -> NSFont {
        NSFont(name: "AvenirNext-Bold", size: pt) ?? NSFont.systemFont(ofSize: pt, weight: .heavy)
    }
    let hubFont = makeFont(s * 0.285)
    let ballFont = makeFont(s * 0.262)

    let shadow = NSShadow()
    shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.42)
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.008)
    shadow.shadowBlurRadius = s * 0.022

    let hubAttrs: [NSAttributedString.Key: Any] = [
        .font: hubFont,
        .foregroundColor: NSColor.white,
        .kern: s * 0.016,
        .shadow: shadow,
    ]
    let ballColor = variant == .tinted
        ? NSColor(calibratedWhite: 0.78, alpha: 1.0)
        : NSColor(calibratedRed: 0.275, green: 0.675, blue: 1.0, alpha: 1.0) // Luminous sky blue
    let ballAttrs: [NSAttributedString.Key: Any] = [
        .font: ballFont,
        .foregroundColor: ballColor,
        .kern: s * 0.014,
        .shadow: shadow,
    ]

    let hubStr = NSString(string: "HUB")
    let ballStr = NSString(string: "BALL")
    let hubSize = hubStr.size(withAttributes: hubAttrs)
    let ballSize = ballStr.size(withAttributes: ballAttrs)

    // 3. Slim luminous horizontal divider transitioning smoothly from white to electric blue
    let barHeight = s * (22.0 / 1024.0)
    let barY = s * 0.5
    let gap = s * 0.070 + barHeight * 0.5
    let hubBaseline = barY + gap
    let ballBaseline = barY - gap - ballFont.capHeight

    let barWidth = max(hubSize.width, ballSize.width) * 1.02
    let barRect = CGRect(x: (s - barWidth) / 2, y: barY - barHeight / 2, width: barWidth, height: barHeight)
    let barPath = CGPath(roundedRect: barRect, cornerWidth: barHeight / 2, cornerHeight: barHeight / 2, transform: nil)

    // Smooth continuous layered glow along the bar
    let glowRGB: (CGFloat, CGFloat, CGFloat) = variant == .tinted ? (0.85, 0.85, 0.88) : (0.28, 0.68, 1.0)
    let baseRGB: (CGFloat, CGFloat, CGFloat) = variant == .tinted ? (0.90, 0.90, 0.92) : (0.55, 0.82, 1.0)
    for (blur, alpha) in [(s * (34.0 / 1024.0), CGFloat(0.45)), (s * (14.0 / 1024.0), CGFloat(0.65))] {
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: blur, color: rgba(glowRGB.0, glowRGB.1, glowRGB.2, alpha))
        ctx.addPath(barPath)
        ctx.setFillColor(rgba(baseRGB.0, baseRGB.1, baseRGB.2, 1.0))
        ctx.fillPath()
        ctx.restoreGState()
    }

    ctx.saveGState()
    ctx.addPath(barPath)
    ctx.clip()
    let barColors: [CGColor] = variant == .tinted
        ? [rgba(1.0, 1.0, 1.0), rgba(0.88, 0.88, 0.90), rgba(0.68, 0.68, 0.72), rgba(0.55, 0.55, 0.60)]
        : [rgba(1.0, 1.0, 1.0), rgba(0.92, 0.97, 1.0), rgba(0.42, 0.76, 1.0), rgba(0.12, 0.53, 1.0)]
    let barGrad = CGGradient(colorsSpace: cs, colors: barColors as CFArray, locations: [0.0, 0.26, 0.68, 1.0])!
    ctx.drawLinearGradient(
        barGrad,
        start: CGPoint(x: barRect.minX, y: barY),
        end: CGPoint(x: barRect.maxX, y: barY),
        options: []
    )
    ctx.restoreGState()

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    hubStr.draw(at: NSPoint(x: (s - hubSize.width) / 2 + s * 0.008, y: hubBaseline + hubFont.descender), withAttributes: hubAttrs)
    ballStr.draw(at: NSPoint(x: (s - ballSize.width) / 2 + s * 0.007, y: ballBaseline + ballFont.descender), withAttributes: ballAttrs)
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
