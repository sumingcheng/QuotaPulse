#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output.iconset>\n", stderr)
    exit(1)
}

let iconsetPath = CommandLine.arguments[1]
let fm = FileManager.default
try? fm.removeItem(atPath: iconsetPath)
try fm.createDirectory(atPath: iconsetPath, withIntermediateDirectories: true)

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
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

    // macOS app icon outer inset (~10%) and superellipse-style rounded rect
    let inset = size * 0.09
    let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = rect.width * 0.225
    let roundedPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Subtle drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.02), blur: size * 0.04, color: CGColor(gray: 0, alpha: 0.35))
    ctx.addPath(roundedPath)
    ctx.setFillColor(CGColor(red: 0.07, green: 0.09, blue: 0.13, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Background deep slate gradient clipped to rounded rect
    ctx.saveGState()
    ctx.addPath(roundedPath)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        CGColor(red: 0.13, green: 0.17, blue: 0.25, alpha: 1.0),
        CGColor(red: 0.06, green: 0.08, blue: 0.12, alpha: 1.0)
    ] as CFArray
    if let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            bgGradient,
            start: CGPoint(x: rect.midX, y: rect.maxY),
            end: CGPoint(x: rect.midX, y: rect.minY),
            options: []
        )
    }

    // Subtle top ambient glow
    let glowColors = [
        CGColor(red: 0.16, green: 0.78, blue: 0.72, alpha: 0.22),
        CGColor(red: 0.16, green: 0.78, blue: 0.72, alpha: 0.0)
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: rect.midX, y: rect.midY + rect.height * 0.1),
            startRadius: 0,
            endCenter: CGPoint(x: rect.midX, y: rect.midY),
            endRadius: rect.width * 0.55,
            options: []
        )
    }

    // Crisp pulse waveform
    let w = rect.width
    let h = rect.height
    let ox = rect.minX
    let oy = rect.minY

    let wavePoints: [(CGFloat, CGFloat)] = [
        (0.14, 0.50),
        (0.30, 0.50),
        (0.38, 0.62),
        (0.46, 0.26),
        (0.55, 0.78),
        (0.64, 0.38),
        (0.71, 0.50),
        (0.86, 0.50)
    ]

    let wavePath = CGMutablePath()
    for (idx, pt) in wavePoints.enumerated() {
        let p = CGPoint(x: ox + pt.0 * w, y: oy + pt.1 * h)
        if idx == 0 {
            wavePath.move(to: p)
        } else {
            wavePath.addLine(to: p)
        }
    }

    // Soft teal bloom behind pulse line
    ctx.saveGState()
    ctx.addPath(wavePath)
    ctx.setStrokeColor(CGColor(red: 0.20, green: 0.90, blue: 0.75, alpha: 0.45))
    ctx.setLineWidth(size * 0.085)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setShadow(offset: .zero, blur: size * 0.05, color: CGColor(red: 0.15, green: 0.85, blue: 0.75, alpha: 0.7))
    ctx.strokePath()
    ctx.restoreGState()

    // Foreground crisp gradient pulse line
    ctx.saveGState()
    ctx.addPath(wavePath)
    ctx.setLineWidth(size * 0.052)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip()

    let lineColors = [
        CGColor(red: 0.35, green: 0.75, blue: 1.00, alpha: 1.0),
        CGColor(red: 0.22, green: 0.94, blue: 0.72, alpha: 1.0)
    ] as CFArray
    if let lineGrad = CGGradient(colorsSpace: colorSpace, colors: lineColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            lineGrad,
            start: CGPoint(x: ox + w * 0.14, y: rect.midY),
            end: CGPoint(x: ox + w * 0.86, y: rect.midY),
            options: []
        )
    }
    ctx.restoreGState()

    // Subtle inner rim highlight
    ctx.addPath(roundedPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
    ctx.setLineWidth(max(1.0, size * 0.012))
    ctx.strokePath()

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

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
    let outURL = URL(fileURLWithPath: iconsetPath).appendingPathComponent(filename)
    try png.write(to: outURL)
}
print("Generated iconset at \(iconsetPath)")
