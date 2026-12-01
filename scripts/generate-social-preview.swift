#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates branding/social-preview.png (1280x640) for GitHub Open Graph / social sharing.

let fileManager = FileManager.default
let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let rootDir = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let brandingDir = rootDir.appendingPathComponent("branding", isDirectory: true)
let iconURL = brandingDir.appendingPathComponent("dandrift-icon-1024.png")
let outputURL = brandingDir.appendingPathComponent("social-preview.png")

let width = 1280
let height = 640

func srgbColor(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, alpha])!
}

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: width,
    pixelsHigh: height,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: width * 4,
    bitsPerPixel: 32
)!

guard let nsContext = NSGraphicsContext(bitmapImageRep: rep) else {
    fatalError("Failed to create NSGraphicsContext")
}
NSGraphicsContext.current = nsContext
let ctx = nsContext.cgContext
let canvas = CGRect(x: 0, y: 0, width: width, height: height)

// 1. Background obsidian gradient
let bgGradient = CGGradient(
    colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
    colors: [
        srgbColor(0x161920),
        srgbColor(0x0D0F13),
        srgbColor(0x090A0D),
    ] as CFArray,
    locations: [0.0, 0.55, 1.0]
)!
ctx.drawLinearGradient(
    bgGradient,
    start: CGPoint(x: 0, y: CGFloat(height)),
    end: CGPoint(x: CGFloat(width), y: 0),
    options: []
)

// Subtle atmospheric radial glows
let leftGlow = CGGradient(
    colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
    colors: [
        srgbColor(0x3B82F6, alpha: 0.16),
        srgbColor(0x3B82F6, alpha: 0.04),
        srgbColor(0x3B82F6, alpha: 0.0),
    ] as CFArray,
    locations: [0.0, 0.45, 1.0]
)!
ctx.drawRadialGradient(
    leftGlow,
    startCenter: CGPoint(x: 236, y: 320),
    startRadius: 0,
    endCenter: CGPoint(x: 236, y: 320),
    endRadius: 340,
    options: []
)

let rightGlow = CGGradient(
    colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
    colors: [
        srgbColor(0xFFFFFF, alpha: 0.06),
        srgbColor(0xFFFFFF, alpha: 0.0),
    ] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.drawRadialGradient(
    rightGlow,
    startCenter: CGPoint(x: 980, y: 470),
    startRadius: 0,
    endCenter: CGPoint(x: 980, y: 470),
    endRadius: 380,
    options: []
)

// Subtle border frame
let outerRect = canvas.insetBy(dx: 24, dy: 24)
let outerPath = CGPath(roundedRect: outerRect, cornerWidth: 24, cornerHeight: 24, transform: nil)
ctx.setStrokeColor(srgbColor(0xFFFFFF, alpha: 0.08))
ctx.setLineWidth(1.5)
ctx.addPath(outerPath)
ctx.strokePath()

// 2. App Icon on the left
if let iconImage = NSImage(contentsOf: iconURL) {
    let iconRect = CGRect(x: 112, y: 196, width: 248, height: 248)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: srgbColor(0x000000, alpha: 0.65))
    iconImage.draw(in: iconRect)
    ctx.restoreGState()
}

// 3. Typography on the right
func drawText(
    _ string: String,
    at point: CGPoint,
    font: NSFont,
    color: NSColor,
    kern: CGFloat = 0
) -> CGSize {
    var attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
    ]
    if kern != 0 {
        attrs[.kern] = kern
    }
    let attrStr = NSAttributedString(string: string, attributes: attrs)
    let size = attrStr.size()
    attrStr.draw(at: point)
    return size
}

// Top eyebrow badge
let eyebrowText = "MACOS NATIVE · ZERO CLOUD STORAGE · MIT"
let eyebrowFont = NSFont.monospacedSystemFont(ofSize: 14, weight: .semibold)
let eyebrowAttrs: [NSAttributedString.Key: Any] = [
    .font: eyebrowFont,
    .foregroundColor: NSColor(calibratedRed: 0.56, green: 0.78, blue: 1.0, alpha: 0.95),
    .kern: 1.2,
]
let eyebrowStr = NSAttributedString(string: eyebrowText, attributes: eyebrowAttrs)
let eyebrowSize = eyebrowStr.size()
let eyebrowPill = CGRect(x: 420, y: 432, width: eyebrowSize.width + 28, height: 32)
ctx.setFillColor(srgbColor(0x0A84FF, alpha: 0.14))
ctx.addPath(CGPath(roundedRect: eyebrowPill, cornerWidth: 16, cornerHeight: 16, transform: nil))
ctx.fillPath()
ctx.setStrokeColor(srgbColor(0x0A84FF, alpha: 0.34))
ctx.setLineWidth(1)
ctx.addPath(CGPath(roundedRect: eyebrowPill, cornerWidth: 16, cornerHeight: 16, transform: nil))
ctx.strokePath()
eyebrowStr.draw(at: CGPoint(x: eyebrowPill.minX + 14, y: eyebrowPill.minY + (32 - eyebrowSize.height) / 2))

// Main title
_ = drawText(
    "Dandrift · 蒲絮",
    at: CGPoint(x: 418, y: 336),
    font: NSFont.systemFont(ofSize: 64, weight: .bold),
    color: NSColor(white: 0.97, alpha: 1.0),
    kern: -0.6
)

// Subtitle
_ = drawText(
    "一念吹起，多处落根 —— macOS 快捷捕捉与多出口分发路由器",
    at: CGPoint(x: 420, y: 282),
    font: NSFont.systemFont(ofSize: 23, weight: .medium),
    color: NSColor(white: 0.76, alpha: 1.0)
)

// English tagline
_ = drawText(
    "Capture once via global hotkey or screenshot, route cleanly to local notes & social feeds.",
    at: CGPoint(x: 420, y: 244),
    font: NSFont.systemFont(ofSize: 17, weight: .regular),
    color: NSColor(white: 0.56, alpha: 1.0)
)

// 4. Destination pills row
let pills = [
    "Markdown / Obsidian",
    "flomo",
    "X · Auto Thread",
    "即刻 · 选圈子",
    "Custom HTTP",
    "Cloudflare R2"
]

var cursorX: CGFloat = 420
let pillY: CGFloat = 156
let pillHeight: CGFloat = 36
let pillFont = NSFont.systemFont(ofSize: 14.5, weight: .medium)

for label in pills {
    let attr = NSAttributedString(
        string: label,
        attributes: [
            .font: pillFont,
            .foregroundColor: NSColor(white: 0.90, alpha: 1.0),
        ]
    )
    let textSize = attr.size()
    let pillWidth = textSize.width + 28
    let pillRect = CGRect(x: cursorX, y: pillY, width: pillWidth, height: pillHeight)

    ctx.setFillColor(srgbColor(0xFFFFFF, alpha: 0.065))
    ctx.addPath(CGPath(roundedRect: pillRect, cornerWidth: 18, cornerHeight: 18, transform: nil))
    ctx.fillPath()

    ctx.setStrokeColor(srgbColor(0xFFFFFF, alpha: 0.14))
    ctx.setLineWidth(1)
    ctx.addPath(CGPath(roundedRect: pillRect, cornerWidth: 18, cornerHeight: 18, transform: nil))
    ctx.strokePath()

    attr.draw(at: CGPoint(x: pillRect.minX + 14, y: pillRect.minY + (pillHeight - textSize.height) / 2))
    cursorX += pillWidth + 10
}

// 5. Footer URL
_ = drawText(
    "github.com/lban2049/dandrift",
    at: CGPoint(x: 420, y: 84),
    font: NSFont.monospacedSystemFont(ofSize: 15, weight: .medium),
    color: NSColor(white: 0.50, alpha: 1.0)
)

NSGraphicsContext.current = nil

guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fatalError("Failed to encode social-preview.png")
}
try pngData.write(to: outputURL)
print("Generated \(outputURL.path)")
