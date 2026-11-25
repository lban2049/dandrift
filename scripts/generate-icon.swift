#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Dandrift (蒲絮) App Icon Generator
// Renders a 1024x1024 macOS squircle M1 Obsidian Dark dandelion icon and builds branding/AppIcon.icns.

let fileManager = FileManager.default
let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let rootDir = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let brandingDir = rootDir.appendingPathComponent("branding", isDirectory: true)
let masterPNGURL = brandingDir.appendingPathComponent("dandrift-icon-1024.png")
let iconsetURL = brandingDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
let icnsURL = brandingDir.appendingPathComponent("AppIcon.icns")

try fileManager.createDirectory(at: brandingDir, withIntermediateDirectories: true)

func color(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, alpha])!
}

/// Draws a geometric dandelion parachute seed (伞状蒲絮) centered around its stalk midpoint.
func drawPappusSeed(
    in ctx: CGContext,
    center: CGPoint,
    scale: CGFloat,
    tiltDegrees: CGFloat,
    hex: UInt32,
    alpha: CGFloat,
    glowAlpha: CGFloat = 0.0
) {
    ctx.saveGState()
    ctx.translateBy(x: center.x, y: center.y)
    // Negative angle tilts +Y clockwise toward the upper-right wind direction.
    ctx.rotate(by: -tiltDegrees * .pi / 180.0)
    ctx.scaleBy(x: scale, y: scale)

    if glowAlpha > 0 {
        ctx.setShadow(offset: .zero, blur: 18, color: color(0xFFFFFF, alpha: glowAlpha))
    }

    let strokeColor = color(hex, alpha: alpha)
    let fillColor = color(hex, alpha: alpha)

    // 1. Sleek teardrop / diamond achene at the bottom
    let achene = CGMutablePath()
    achene.move(to: CGPoint(x: 0, y: -56))
    achene.addQuadCurve(to: CGPoint(x: 5.5, y: -39), control: CGPoint(x: 6.5, y: -49))
    achene.addQuadCurve(to: CGPoint(x: 0, y: -27), control: CGPoint(x: 3.5, y: -31))
    achene.addQuadCurve(to: CGPoint(x: -5.5, y: -39), control: CGPoint(x: -3.5, y: -31))
    achene.addQuadCurve(to: CGPoint(x: 0, y: -56), control: CGPoint(x: -6.5, y: -49))
    achene.closeSubpath()
    ctx.addPath(achene)
    ctx.setFillColor(fillColor)
    ctx.fillPath()

    // 2. Slender stalk connecting achene to umbrella hub
    ctx.setStrokeColor(strokeColor)
    ctx.setLineWidth(4.4)
    ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: 0, y: -29))
    ctx.addLine(to: CGPoint(x: 0, y: 12))
    ctx.strokePath()

    // 3. Umbrella hub dot
    ctx.setFillColor(fillColor)
    ctx.addEllipse(in: CGRect(x: -4.2, y: 7.8, width: 8.4, height: 8.4))
    ctx.fillPath()

    // 4. Five geometric radiating parachute bristles with spherical crown tips
    let bristleSpecs: [(angleDeg: CGFloat, length: CGFloat, dotRadius: CGFloat)] = [
        (-52, 42, 4.4),
        (-26, 47, 4.8),
        (0, 51, 5.2),
        (26, 47, 4.8),
        (52, 42, 4.4),
    ]

    let hub = CGPoint(x: 0, y: 12)
    for spec in bristleSpecs {
        // Angle measured from +Y axis (top)
        let rad = spec.angleDeg * .pi / 180.0
        let tip = CGPoint(
            x: hub.x + sin(rad) * spec.length,
            y: hub.y + cos(rad) * spec.length
        )
        let ctrl = CGPoint(
            x: hub.x + sin(rad) * (spec.length * 0.45) * 0.78,
            y: hub.y + cos(rad) * (spec.length * 0.52)
        )

        ctx.setStrokeColor(color(hex, alpha: alpha * 0.92))
        ctx.setLineWidth(3.6)
        ctx.setLineCap(.round)
        ctx.move(to: hub)
        ctx.addQuadCurve(to: tip, control: ctrl)
        ctx.strokePath()

        ctx.setFillColor(fillColor)
        ctx.addEllipse(
            in: CGRect(
                x: tip.x - spec.dotRadius,
                y: tip.y - spec.dotRadius,
                width: spec.dotRadius * 2,
                height: spec.dotRadius * 2
            )
        )
        ctx.fillPath()
    }

    ctx.restoreGState()
}

func renderIcon(size: Int) -> NSBitmapImageRep {
    let pixels = size
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: pixels, height: pixels)

    NSGraphicsContext.saveGraphicsState()
    let nsContext = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsContext
    let ctx = nsContext.cgContext

    let s = CGFloat(pixels)
    let scale = s / 1024.0
    ctx.scaleBy(x: scale, y: scale)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS squircle bounds (824x824 centered in 1024x1024)
    let cardRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let cornerRadius: CGFloat = 185
    let squirclePath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // 1. Subtle outer drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 32, color: CGColor(gray: 0, alpha: 0.45))
    ctx.addPath(squirclePath)
    ctx.setFillColor(color(0x0A0B0D))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Clip to squircle & draw M1 Obsidian Dark gradient (#27292E -> #15171A -> #0A0B0D)
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let bgGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [color(0x27292E), color(0x15171A), color(0x0A0B0D)] as CFArray,
        locations: [0.0, 0.52, 1.0]
    )!
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: 240, y: 924),
        end: CGPoint(x: 784, y: 100),
        options: []
    )

    // 3. Soft white radial micro-glow positioned at lower-left-center behind the dandelion head
    let headCenter = CGPoint(x: 382, y: 422)
    let glowGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            color(0xFFFFFF, alpha: 0.13),
            color(0xD1D5DB, alpha: 0.05),
            color(0x0A0B0D, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 0.45, 1.0]
    )!
    ctx.drawRadialGradient(
        glowGradient,
        startCenter: headCenter,
        startRadius: 12,
        endCenter: headCenter,
        endRadius: 360,
        options: []
    )

    // 4. Graceful curved stem (gray-white linear gradient from lower-left into dandelion core)
    let stemPath = CGMutablePath()
    stemPath.move(to: CGPoint(x: 244, y: 162))
    stemPath.addCurve(
        to: headCenter,
        control1: CGPoint(x: 268, y: 266),
        control2: CGPoint(x: 322, y: 356)
    )
    let strokedStem = stemPath.copy(
        strokingWithWidth: 13.0,
        lineCap: .round,
        lineJoin: .round,
        miterLimit: 4.0
    )
    ctx.saveGState()
    ctx.addPath(strokedStem)
    ctx.clip()
    let stemGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [color(0x525760), color(0x9CA3AF), color(0xE5E7EB)] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(
        stemGradient,
        start: CGPoint(x: 244, y: 162),
        end: headCenter,
        options: []
    )
    ctx.restoreGState()

    // 5. Lush geometric dandelion filaments & circular crown tips across left-lower hemisphere
    // Angles in CG coordinates (0 = right, 90 = up, 180 = left, 270 = down).
    // Stem enters around ~236 deg; upper-right wind-swept sector (~8..86 deg) remains open for dispersed seeds.
    let stemAngleDeg: CGFloat = 236.0
    let innerRayAngles: [CGFloat] = stride(from: 95.5, through: 350.5, by: 15.0).map { CGFloat($0) }
    for deg in innerRayAngles {
        if abs(deg - stemAngleDeg) < 12.0 { continue }
        let rad = deg * .pi / 180.0
        let start = CGPoint(x: headCenter.x + cos(rad) * 44, y: headCenter.y + sin(rad) * 44)
        let tip = CGPoint(x: headCenter.x + cos(rad) * 136, y: headCenter.y + sin(rad) * 136)

        ctx.setStrokeColor(color(0xCBD5E1, alpha: 0.42))
        ctx.setLineWidth(3.4)
        ctx.setLineCap(.round)
        ctx.move(to: start)
        ctx.addLine(to: tip)
        ctx.strokePath()

        ctx.setFillColor(color(0xE2E8F0, alpha: 0.62))
        ctx.addEllipse(in: CGRect(x: tip.x - 5.2, y: tip.y - 5.2, width: 10.4, height: 10.4))
        ctx.fillPath()
    }

    let outerRayAngles: [CGFloat] = stride(from: 88.0, through: 358.0, by: 15.0).map { CGFloat($0) }
    for deg in outerRayAngles {
        if abs(deg - stemAngleDeg) < 12.0 { continue }
        let rad = deg * .pi / 180.0
        let start = CGPoint(x: headCenter.x + cos(rad) * 44, y: headCenter.y + sin(rad) * 44)
        let tip = CGPoint(x: headCenter.x + cos(rad) * 184, y: headCenter.y + sin(rad) * 184)

        ctx.setStrokeColor(color(0xE5E7EB, alpha: 0.82))
        ctx.setLineWidth(4.6)
        ctx.setLineCap(.round)
        ctx.move(to: start)
        ctx.addLine(to: tip)
        ctx.strokePath()

        // Crown dot tip
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 6, color: color(0xFFFFFF, alpha: 0.25))
        ctx.setFillColor(color(0xF8FAFC, alpha: 0.96))
        ctx.addEllipse(in: CGRect(x: tip.x - 8.0, y: tip.y - 8.0, width: 16.0, height: 16.0))
        ctx.fillPath()
        ctx.restoreGState()
    }

    // 6. Deep obsidian silver-rimmed receptacle core with pure white center highlight
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 16, color: color(0x000000, alpha: 0.65))
    ctx.setFillColor(color(0x0D0F12))
    ctx.addEllipse(in: CGRect(x: headCenter.x - 44, y: headCenter.y - 44, width: 88, height: 88))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.setStrokeColor(color(0xD8DEE8, alpha: 0.92))
    ctx.setLineWidth(7.0)
    ctx.addEllipse(in: CGRect(x: headCenter.x - 40.5, y: headCenter.y - 40.5, width: 81, height: 81))
    ctx.strokePath()

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 10, color: color(0xFFFFFF, alpha: 0.55))
    ctx.setFillColor(color(0xFFFFFF))
    ctx.addEllipse(in: CGRect(x: headCenter.x - 13, y: headCenter.y - 13, width: 26, height: 26))
    ctx.fillPath()
    ctx.restoreGState()

    // 7. Three complete geometric dandelion parachute seeds drifting upper-right ("风起播散")
    // Near -> Mid -> Far: Pure white, light silver-gray, soft gray along a gentle wind curve
    drawPappusSeed(
        in: ctx,
        center: CGPoint(x: 556, y: 594),
        scale: 1.16,
        tiltDegrees: 34,
        hex: 0xFFFFFF,
        alpha: 0.99,
        glowAlpha: 0.28
    )
    drawPappusSeed(
        in: ctx,
        center: CGPoint(x: 694, y: 702),
        scale: 0.89,
        tiltDegrees: 45,
        hex: 0xD1D5DB,
        alpha: 0.92,
        glowAlpha: 0.16
    )
    drawPappusSeed(
        in: ctx,
        center: CGPoint(x: 804, y: 774),
        scale: 0.68,
        tiltDegrees: 57,
        hex: 0x9CA3AF,
        alpha: 0.84,
        glowAlpha: 0.06
    )

    // 8. Subtle silver-white inner border on squircle
    let borderRect = cardRect.insetBy(dx: 2, dy: 2)
    let borderPath = CGPath(roundedRect: borderRect, cornerWidth: cornerRadius - 2, cornerHeight: cornerRadius - 2, transform: nil)
    ctx.addPath(borderPath)
    ctx.setStrokeColor(color(0xE2E8F0, alpha: 0.16))
    ctx.setLineWidth(3.5)
    ctx.strokePath()

    ctx.restoreGState() // End squircle clip

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func writePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "DandriftIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try data.write(to: url, options: .atomic)
}

func resizePNG(_ sourceRep: NSBitmapImageRep, pixelSize: Int, to url: URL) throws {
    let targetRep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    targetRep.size = NSSize(width: pixelSize, height: pixelSize)

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: targetRep)!
    ctx.imageInterpolation = .high
    NSGraphicsContext.current = ctx
    sourceRep.draw(in: NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
    NSGraphicsContext.restoreGraphicsState()

    try writePNG(targetRep, to: url)
}

let masterRep = renderIcon(size: 1024)
try writePNG(masterRep, to: masterPNGURL)

if fileManager.fileExists(atPath: iconsetURL.path) {
    try fileManager.removeItem(at: iconsetURL)
}
try fileManager.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

let iconSizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (filename, px) in iconSizes {
    try resizePNG(masterRep, pixelSize: px, to: iconsetURL.appendingPathComponent(filename))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetURL.path, "-o", icnsURL.path]
try process.run()
process.waitUntilExit()

guard process.terminationStatus == 0 else {
    fputs("Error: iconutil failed with exit code \(process.terminationStatus)\n", stderr)
    exit(1)
}

try? fileManager.removeItem(at: iconsetURL)
print("[Dandrift] Generated icon PNG: \(masterPNGURL.path)")
print("[Dandrift] Generated AppIcon.icns: \(icnsURL.path)")
