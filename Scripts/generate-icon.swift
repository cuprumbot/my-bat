#!/usr/bin/env swift
import AppKit
import Foundation

// Renders a clean, macOS-native squircle battery icon suitable for both Light and Dark Dock.
func renderIcon(pixelSize: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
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
    ) else { return nil }

    let s = CGFloat(pixelSize)
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }

    guard let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // Standard macOS Big Sur+ icon grid: ~824/1024 rounded squircle centered on transparent canvas.
    let inset = s * (100.0 / 1024.0)
    let tileSize = s - inset * 2.0
    let tileRect = CGRect(x: inset, y: inset, width: tileSize, height: tileSize)
    let cornerRadius = tileSize * 0.2237
    let tilePath = CGPath(roundedRect: tileRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Soft outer shadow so tile separates crisply against Light Mode Dock.
    ctx.saveGState()
    if pixelSize >= 32 {
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * 0.012),
            blur: s * 0.028,
            color: NSColor(calibratedWhite: 0, alpha: 0.30).cgColor
        )
    }
    ctx.addPath(tilePath)
    ctx.setFillColor(NSColor(calibratedRed: 0.11, green: 0.13, blue: 0.16, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Background gradient (deep graphite -> charcoal slate).
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        NSColor(calibratedRed: 0.22, green: 0.25, blue: 0.29, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.09, green: 0.11, blue: 0.13, alpha: 1.0).cgColor
    ] as CFArray
    if let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            bgGradient,
            start: CGPoint(x: s / 2, y: tileRect.maxY),
            end: CGPoint(x: s / 2, y: tileRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    // Subtle crisp inner border so tile also stands out cleanly against Dark Mode Dock.
    ctx.saveGState()
    let rimInset = max(0.5, s * 0.004)
    let rimRect = tileRect.insetBy(dx: rimInset, dy: rimInset)
    let rimRadius = max(1, cornerRadius - rimInset)
    let rimPath = CGPath(roundedRect: rimRect, cornerWidth: rimRadius, cornerHeight: rimRadius, transform: nil)
    ctx.addPath(rimPath)
    ctx.setLineWidth(max(1.0, s * 0.009))
    ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.20).cgColor)
    ctx.strokePath()
    ctx.restoreGState()

    // Battery body outline (centered slightly left to visually balance the terminal nub).
    let bodyW = tileSize * 0.56
    let bodyH = tileSize * 0.30
    let nubW = tileSize * 0.055
    let nubH = bodyH * 0.36
    let nubGap = tileSize * 0.024
    let totalW = bodyW + nubGap + nubW
    let bodyX = (s - totalW) / 2.0
    let bodyY = (s - bodyH) / 2.0
    let strokeW = max(1.2, tileSize * 0.036)

    let bodyRect = CGRect(x: bodyX, y: bodyY, width: bodyW, height: bodyH)
    let bodyRadius = bodyH * 0.24
    let bodyPath = CGPath(roundedRect: bodyRect, cornerWidth: bodyRadius, cornerHeight: bodyRadius, transform: nil)

    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.90).cgColor)
    ctx.setLineWidth(strokeW)
    ctx.strokePath()
    ctx.restoreGState()

    // Terminal nub on right side.
    let nubRect = CGRect(
        x: bodyRect.maxX + nubGap,
        y: bodyRect.midY - nubH / 2.0,
        width: nubW,
        height: nubH
    )
    let nubPath = CGPath(roundedRect: nubRect, cornerWidth: nubW * 0.45, cornerHeight: nubW * 0.45, transform: nil)
    ctx.saveGState()
    ctx.addPath(nubPath)
    ctx.setFillColor(NSColor(calibratedWhite: 1.0, alpha: 0.72).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Inner charge fill (~72%, refined macOS green gradient).
    let fillPad = strokeW * 0.5 + tileSize * 0.036
    let innerRect = bodyRect.insetBy(dx: fillPad, dy: fillPad)
    let fillWidth = innerRect.width * 0.72
    let fillRect = CGRect(x: innerRect.minX, y: innerRect.minY, width: fillWidth, height: innerRect.height)
    let fillRadius = max(1.0, innerRect.height * 0.20)
    let fillPath = CGPath(roundedRect: fillRect, cornerWidth: fillRadius, cornerHeight: fillRadius, transform: nil)

    ctx.saveGState()
    ctx.addPath(fillPath)
    ctx.clip()
    let greenColors = [
        NSColor(calibratedRed: 0.34, green: 0.87, blue: 0.44, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.19, green: 0.75, blue: 0.35, alpha: 1.0).cgColor
    ] as CFArray
    if let greenGradient = CGGradient(colorsSpace: colorSpace, colors: greenColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            greenGradient,
            start: CGPoint(x: fillRect.midX, y: fillRect.maxY),
            end: CGPoint(x: fillRect.midX, y: fillRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    return rep.representation(using: .png, properties: [:])
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let resourcesDir = root.appendingPathComponent("Resources", isDirectory: true)
let iconsetDir = root.appendingPathComponent(".build/AppIcon.iconset", isDirectory: true)
let icnsURL = resourcesDir.appendingPathComponent("AppIcon.icns")

let fm = FileManager.default
try? fm.removeItem(at: iconsetDir)
try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

let specs: [(name: String, px: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for spec in specs {
    guard let png = renderIcon(pixelSize: spec.px) else {
        fatalError("Failed to render \(spec.name)")
    }
    try png.write(to: iconsetDir.appendingPathComponent(spec.name))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsURL.path]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fatalError("iconutil failed with status \(proc.terminationStatus)")
}

try? fm.removeItem(at: iconsetDir)
print("Generated \(icnsURL.path)")
