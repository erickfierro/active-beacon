#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("Uso: generate-icon.swift <ruta-salida.icns>\n", stderr)
    exit(1)
}

let outputICNSPath = CommandLine.arguments[1]
let fm = FileManager.default
let tempDir = fm.temporaryDirectory.appendingPathComponent("ab-icon-\(UUID().uuidString)", isDirectory: true)
let iconsetDir = tempDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)

defer {
    try? fm.removeItem(at: tempDir)
}

try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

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
    ) else {
        return nil
    }

    rep.size = NSSize(width: pixelSize, height: pixelSize)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }

    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        return nil
    }
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    let s = CGFloat(pixelSize)

    // macOS app icon outer margin & rounded squircle
    let inset = s * 0.08
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let cardPath = CGPath(
        roundedRect: cardRect,
        cornerWidth: cornerRadius,
        cornerHeight: cornerRadius,
        transform: nil
    )

    // Drop shadow for depth at larger sizes
    if pixelSize >= 64 {
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * 0.015),
            blur: s * 0.035,
            color: NSColor.black.withAlphaComponent(0.32).cgColor
        )
        ctx.addPath(cardPath)
        ctx.setFillColor(NSColor(calibratedRed: 0.05, green: 0.14, blue: 0.12, alpha: 1.0).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
    }

    // Clip to squircle and paint deep emerald-slate gradient
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        NSColor(calibratedRed: 0.06, green: 0.26, blue: 0.19, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.04, green: 0.12, blue: 0.14, alpha: 1.0).cgColor
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: s * 0.5, y: s - inset),
            end: CGPoint(x: s * 0.5, y: inset),
            options: []
        )
    }

    // Subtle radial mint glow behind center
    let glowColors = [
        NSColor(calibratedRed: 0.20, green: 0.85, blue: 0.48, alpha: 0.34).cgColor,
        NSColor(calibratedRed: 0.20, green: 0.85, blue: 0.48, alpha: 0.0).cgColor
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        let center = CGPoint(x: s * 0.5, y: s * 0.5)
        ctx.drawRadialGradient(
            glow,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: cardRect.width * 0.48,
            options: []
        )
    }

    // Concentric beacon rings
    let center = CGPoint(x: s * 0.5, y: s * 0.5)
    for (radiusFactor, alpha) in [(0.34, 0.22), (0.24, 0.38)] {
        let r = cardRect.width * radiusFactor
        let ringRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        ctx.setStrokeColor(NSColor(calibratedRed: 0.32, green: 0.93, blue: 0.56, alpha: alpha).cgColor)
        ctx.setLineWidth(max(1.0, s * 0.022))
        ctx.strokeEllipse(in: ringRect)
    }

    // Inner bright emerald disc
    let discR = cardRect.width * 0.165
    let discRect = CGRect(x: center.x - discR, y: center.y - discR, width: discR * 2, height: discR * 2)
    ctx.setFillColor(NSColor(calibratedRed: 0.18, green: 0.82, blue: 0.44, alpha: 0.95).cgColor)
    ctx.fillEllipse(in: discRect)

    // Crisp lightning bolt in center
    let bolt = CGMutablePath()
    let bx = center.x
    let by = center.y
    let u = cardRect.width * 0.022
    bolt.move(to: CGPoint(x: bx + u * 1.4, y: by + u * 5.6))
    bolt.addLine(to: CGPoint(x: bx - u * 3.4, y: by - u * 0.3))
    bolt.addLine(to: CGPoint(x: bx - u * 0.3, y: by - u * 0.3))
    bolt.addLine(to: CGPoint(x: bx - u * 1.4, y: by - u * 5.6))
    bolt.addLine(to: CGPoint(x: bx + u * 3.4, y: by + u * 0.3))
    bolt.addLine(to: CGPoint(x: bx + u * 0.3, y: by + u * 0.3))
    bolt.closeSubpath()

    ctx.setFillColor(NSColor.white.cgColor)
    ctx.addPath(bolt)
    ctx.fillPath()

    ctx.restoreGState()

    // Subtle crisp inner highlight border
    ctx.addPath(cardPath)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.strokePath()

    return rep.representation(using: .png, properties: [:])
}

let sizes: [(name: String, px: Int)] = [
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

for item in sizes {
    guard let png = renderIcon(pixelSize: item.px) else {
        fputs("Error: no se pudo renderizar \(item.name)\n", stderr)
        exit(1)
    }
    try png.write(to: iconsetDir.appendingPathComponent(item.name))
}

let outputURL = URL(fileURLWithPath: outputICNSPath)
try fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
if fm.fileExists(atPath: outputICNSPath) {
    try fm.removeItem(atPath: outputICNSPath)
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetDir.path, "-o", outputICNSPath]
try process.run()
process.waitUntilExit()

if process.terminationStatus != 0 {
    fputs("Error: iconutil falló con código \(process.terminationStatus)\n", stderr)
    exit(process.terminationStatus)
}
