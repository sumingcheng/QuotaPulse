import AppKit
import Foundation
import QuotaPulseCore
import SwiftUI

/// Renders pixel-accurate 2x Retina screenshots of the real AppKit StatusBarRenderer
/// and SwiftUI PopoverView using live local telemetry. Used for visual QA & README assets.
@MainActor
enum PreviewRenderer {
    static func renderLiveShowcase(to outputDir: URL) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let monitor = SystemMonitor()
        var cpuSamples: [Double] = []
        var memSamples: [Double] = []
        var latestSys = monitor.sample()

        // Collect a few real live samples for the sparkline
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(120))
            latestSys = monitor.sample()
            cpuSamples.append(latestSys.cpu.totalPercent)
            memSamples.append(latestSys.memory.usedPercent)
        }

        async let agyFetch = AntigravityQuotaProvider().fetch()
        async let codexFetch = CodexQuotaProvider().fetch()
        let (agy, codex) = await (agyFetch, codexFetch)

        // Pad history smoothly to 20 points anchored around the real live baseline for clean sparkline preview
        let cpuHistory = buildSparkline(realSamples: cpuSamples, targetCount: 20)
        let memHistory = buildSparkline(realSamples: memSamples, targetCount: 20)

        let store = MonitorStore()
        store.menuBarStyle = .stacked
        store.memoryUnit = .percent
        store.applyPreviewData(
            system: latestSys,
            agy: agy,
            codex: codex,
            cpuHistory: cpuHistory,
            memoryHistory: memHistory
        )

        let popoverBitmap = renderPopover(store: store, appearance: NSAppearance(named: .darkAqua)!)
        let showcaseData = composeShowcasePNG(
            popoverBitmap: popoverBitmap,
            system: latestSys,
            agy: agy,
            codex: codex
        )

        let outPath = outputDir.appendingPathComponent("preview.png")
        try showcaseData.write(to: outPath)
        print("Rendered live preview: \(outPath.path)")
    }

    private static func buildSparkline(realSamples: [Double], targetCount: Int) -> [Double] {
        guard !realSamples.isEmpty else { return [] }
        if realSamples.count >= targetCount {
            return Array(realSamples.suffix(targetCount))
        }
        let first = realSamples[0]
        let padCount = targetCount - realSamples.count
        let prefix = (0..<padCount).map { i -> Double in
            let wave = sin(Double(i) * 0.7) * 1.8
            return min(100, max(0, first + wave))
        }
        return prefix + realSamples
    }

    private static func renderPopover(store: MonitorStore, appearance: NSAppearance) -> NSBitmapImageRep {
        let root = PopoverView(store: store, onQuit: {})
            .environment(\.colorScheme, appearance.name == .darkAqua ? .dark : .light)
        let hosting = NSHostingView(rootView: root)
        hosting.appearance = appearance

        let fitting = hosting.fittingSize
        let size = NSSize(width: 344, height: max(360, fitting.height))
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()

        // Create an offscreen window so SwiftUI lays out & renders with full Retina fidelity
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.backgroundColor = .clear
        window.isOpaque = false
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()

        let scale: CGFloat = 2.0
        let pxW = Int(size.width * scale)
        let pxH = Int(size.height * scale)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        return rep
    }

    private static func composeShowcasePNG(
        popoverBitmap: NSBitmapImageRep,
        system: SystemSnapshot,
        agy: ProviderQuotaSnapshot,
        codex: ProviderQuotaSnapshot
    ) -> Data {
        let popSize = popoverBitmap.size
        let canvasW: CGFloat = 520
        let barH: CGFloat = 32
        let gapTop: CGFloat = 14
        let padBottom: CGFloat = 28
        let canvasH = barH + gapTop + popSize.height + padBottom
        let scale: CGFloat = 2.0

        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(canvasW * scale),
            pixelsHigh: Int(canvasH * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        rep.size = NSSize(width: canvasW, height: canvasH)

        let darkAppearance = NSAppearance(named: .darkAqua)!
        NSGraphicsContext.saveGraphicsState()
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            return Data()
        }
        NSGraphicsContext.current = ctx

        darkAppearance.performAsCurrentDrawingAppearance {
            let cg = ctx.cgContext

            // Sleek macOS dark wallpaper backdrop
            let cs = CGColorSpaceCreateDeviceRGB()
            let bgColors = [
                CGColor(red: 0.09, green: 0.12, blue: 0.20, alpha: 1.0),
                CGColor(red: 0.05, green: 0.07, blue: 0.12, alpha: 1.0)
            ] as CFArray
            if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 1.0]) {
                cg.drawLinearGradient(
                    grad,
                    start: CGPoint(x: 0, y: canvasH),
                    end: CGPoint(x: canvasW, y: 0),
                    options: []
                )
            }

            // Subtle ambient teal glow
            let glowColors = [
                CGColor(red: 0.12, green: 0.56, blue: 0.64, alpha: 0.22),
                CGColor(red: 0.12, green: 0.56, blue: 0.64, alpha: 0.0)
            ] as CFArray
            if let glow = CGGradient(colorsSpace: cs, colors: glowColors, locations: [0.0, 1.0]) {
                cg.drawRadialGradient(
                    glow,
                    startCenter: CGPoint(x: canvasW * 0.5, y: canvasH * 0.72),
                    startRadius: 10,
                    endCenter: CGPoint(x: canvasW * 0.5, y: canvasH * 0.60),
                    endRadius: 280,
                    options: []
                )
            }

            // macOS top menu bar strip
            let barRect = NSRect(x: 0, y: canvasH - barH, width: canvasW, height: barH)
            NSColor(calibratedWhite: 0.10, alpha: 0.88).setFill()
            barRect.fill()
            NSColor(calibratedWhite: 1.0, alpha: 0.12).setFill()
            NSRect(x: 0, y: canvasH - barH, width: canvasW, height: 0.75).fill()

            // Render actual QuotaPulse stacked status item in the menu bar
            let stackedImg = StatusBarRenderer.renderStackedImage(
                system: system,
                agy: agy,
                codex: codex,
                memoryUnit: .percent
            )
            let pillPadX: CGFloat = 7
            let pillW = stackedImg.size.width + pillPadX * 2
            let pillH: CGFloat = 24
            let pillX = (canvasW - pillW) / 2.0
            let pillY = canvasH - barH + (barH - pillH) / 2.0

            let pillPath = NSBezierPath(roundedRect: NSRect(x: pillX, y: pillY, width: pillW, height: pillH), xRadius: 5, yRadius: 5)
            NSColor(calibratedWhite: 1.0, alpha: 0.14).setFill()
            pillPath.fill()

            let imgRect = NSRect(
                x: pillX + pillPadX,
                y: canvasH - barH + (barH - stackedImg.size.height) / 2.0,
                width: stackedImg.size.width,
                height: stackedImg.size.height
            )
            stackedImg.draw(in: imgRect)

            // Faux clock on the right side of the menu bar for realism
            let clockAttr = NSAttributedString(
                string: "23:00",
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium),
                    .foregroundColor: NSColor.white.withAlphaComponent(0.88)
                ]
            )
            let clockSize = clockAttr.size()
            clockAttr.draw(at: NSPoint(x: canvasW - clockSize.width - 16, y: canvasH - barH + (barH - clockSize.height) / 2.0))

            // Popover container with drop shadow & rounded macOS corner radius
            let popX = (canvasW - popSize.width) / 2.0
            let popY = padBottom
            let popRect = NSRect(x: popX, y: popY, width: popSize.width, height: popSize.height)
            let popPath = NSBezierPath(roundedRect: popRect, xRadius: 12, yRadius: 12)

            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: CGColor(gray: 0, alpha: 0.55))
            NSColor(calibratedRed: 0.14, green: 0.15, blue: 0.18, alpha: 0.96).setFill()
            popPath.fill()
            cg.restoreGState()

            // Caret triangle pointing to the menu bar item
            let caret = NSBezierPath()
            let midX = canvasW / 2.0
            let topY = popRect.maxY
            caret.move(to: NSPoint(x: midX - 9, y: topY))
            caret.line(to: NSPoint(x: midX, y: topY + 8))
            caret.line(to: NSPoint(x: midX + 9, y: topY))
            caret.close()
            NSColor(calibratedRed: 0.14, green: 0.15, blue: 0.18, alpha: 0.96).setFill()
            caret.fill()

            // Clip & draw the real SwiftUI popover bitmap
            cg.saveGState()
            popPath.addClip()
            popoverBitmap.draw(in: popRect)
            cg.restoreGState()

            // Crisp popover border
            NSColor(calibratedWhite: 1.0, alpha: 0.14).setStroke()
            popPath.lineWidth = 0.8
            popPath.stroke()
        }

        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:]) ?? Data()
    }
}
