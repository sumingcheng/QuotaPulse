#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Darwin
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: generate_icon.swift <path/to/AppIcon.iconset>\n", stderr)
    exit(1)
}

let rawIconsetPath = CommandLine.arguments[1]
let iconsetURL = URL(fileURLWithPath: rawIconsetPath).standardizedFileURL
let iconsetName = iconsetURL.lastPathComponent
guard !rawIconsetPath.isEmpty,
      iconsetURL.path != "/",
      iconsetName.hasSuffix(".iconset"),
      iconsetName.count > ".iconset".count else {
    fputs("ERROR: Output path must end with a non-empty '<name>.iconset' directory name: \(rawIconsetPath)\n", stderr)
    exit(1)
}

var existingStat = stat()
if lstat(iconsetURL.path, &existingStat) == 0 {
    guard (existingStat.st_mode & S_IFMT) == S_IFDIR else {
        fputs("ERROR: Refusing to write to non-directory or symlink path: \(iconsetURL.path)\n", stderr)
        exit(1)
    }
}

let fm = FileManager.default
try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> Data? {
    let size = CGFloat(pixelSize)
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

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

    // macOS squircle inset
    let inset = size * 0.09
    let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = rect.width * 0.225
    let roundedPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Soft outer shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.02), blur: size * 0.04, color: CGColor(gray: 0, alpha: 0.32))
    ctx.addPath(roundedPath)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle
    ctx.saveGState()
    ctx.addPath(roundedPath)
    ctx.clip()

    let cs = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        CGColor(red: 0.14, green: 0.16, blue: 0.21, alpha: 1.0),
        CGColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1.0)
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: rect.midX, y: rect.maxY),
            end: CGPoint(x: rect.midX, y: rect.minY),
            options: []
        )
    }

    // Subtle Apple ambient radial sheen
    let glowColors = [
        CGColor(red: 0.19, green: 0.82, blue: 0.54, alpha: 0.18),
        CGColor(red: 0.19, green: 0.82, blue: 0.54, alpha: 0.0)
    ] as CFArray
    if let glow = CGGradient(colorsSpace: cs, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: rect.midX + rect.width * 0.18, y: rect.midY + rect.height * 0.18),
            startRadius: 0,
            endCenter: CGPoint(x: rect.midX, y: rect.midY),
            endRadius: rect.width * 0.55,
            options: []
        )
    }

    // Minimalist Ring + Top-Right Pulse Dot matching our menu bar mark
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let radius = rect.width * 0.29
    let strokeWidth = rect.width * 0.092

    // Subtle track underneath
    ctx.saveGState()
    ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.08))
    ctx.setLineWidth(strokeWidth)
    ctx.strokePath()
    ctx.restoreGState()

    // Crisp luminous 275° ring arc (opening at 45° top-right)
    let arcPath = CGMutablePath()
    arcPath.addArc(
        center: center,
        radius: radius,
        startAngle: 86 * .pi / 180,
        endAngle: 4 * .pi / 180,
        clockwise: false
    )
    ctx.saveGState()
    ctx.addPath(arcPath)
    ctx.setLineWidth(strokeWidth)
    ctx.setLineCap(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip()

    let arcColors = [
        CGColor(red: 0.25, green: 0.65, blue: 1.00, alpha: 1.0),
        CGColor(red: 0.19, green: 0.86, blue: 0.50, alpha: 1.0)
    ] as CFArray
    if let arcGrad = CGGradient(colorsSpace: cs, colors: arcColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            arcGrad,
            start: CGPoint(x: center.x - radius, y: center.y - radius),
            end: CGPoint(x: center.x + radius, y: center.y + radius),
            options: []
        )
    }
    ctx.restoreGState()

    // Floating emerald spark dot at 45° top-right
    let angle = 45.0 * Double.pi / 180.0
    let dotCenter = CGPoint(
        x: center.x + CGFloat(cos(angle)) * radius,
        y: center.y + CGFloat(sin(angle)) * radius
    )
    let dotRadius = strokeWidth * 0.64
    let dotRect = CGRect(
        x: dotCenter.x - dotRadius,
        y: dotCenter.y - dotRadius,
        width: dotRadius * 2,
        height: dotRadius * 2
    )
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: size * 0.04, color: CGColor(red: 0.20, green: 0.90, blue: 0.55, alpha: 0.75))
    ctx.setFillColor(CGColor(red: 0.24, green: 0.90, blue: 0.54, alpha: 1.0))
    ctx.fillEllipse(in: dotRect)
    ctx.restoreGState()

    // Specular Apple inner rim highlight
    ctx.addPath(roundedPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
    ctx.setLineWidth(max(1.0, size * 0.012))
    ctx.strokePath()

    ctx.restoreGState()

    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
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

for (filename, px) in specs {
    guard let png = renderIcon(pixelSize: px) else {
        fputs("Failed to render \(filename)\n", stderr)
        exit(1)
    }
    let outURL = iconsetURL.appendingPathComponent(filename)
    var fileStat = stat()
    if lstat(outURL.path, &fileStat) == 0, (fileStat.st_mode & S_IFMT) == S_IFLNK {
        fputs("ERROR: Refusing to overwrite symlink at \(outURL.path)\n", stderr)
        exit(1)
    }
    try png.write(to: outURL, options: .atomic)
}
print("Generated iconset at \(iconsetURL.path)")
