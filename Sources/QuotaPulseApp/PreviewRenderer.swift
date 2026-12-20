import AppKit
import Foundation
import QuotaPulseCore
import SwiftUI

/// Renders pixel-accurate 2x Retina previews of the real AppKit StatusBarRenderer
/// and SwiftUI PopoverView using live local telemetry (both Dark and Light macOS themes).
@MainActor
enum PreviewRenderer {
    enum RenderError: Error {
        case appearanceUnavailable
        case bitmapAllocationFailed
        case graphicsContextFailed
        case pngEncodingFailed
    }

    static func renderLiveShowcase(to outputDir: URL) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let monitor = SystemMonitor()
        let sampleStart = ContinuousClock.now

        // Start quota fetches in parallel while the CPU delta window elapses.
        async let agyFetch = AntigravityQuotaProvider().fetch()
        async let codexFetch = CodexQuotaProvider().fetch()
        async let claudeFetch = ClaudeCodeQuotaProvider().fetch()
        let (agy, codex, claude) = await (agyFetch, codexFetch, claudeFetch)

        // Ensure >= 1.1s elapsed so XNU's 1s HOST_CPU_LOAD_INFO cache window for ad-hoc binaries always advances.
        let minSampleElapsed = Duration.milliseconds(1100)
        let elapsed = sampleStart.duration(to: .now)
        if elapsed < minSampleElapsed {
            try? await Task.sleep(for: minSampleElapsed - elapsed)
        }
        let latestSys = monitor.sample()

        let store = MonitorStore(persistPreferences: false)
        store.menuBarStyle = .icon
        store.memoryUnit = .percent
        store.applyPreviewData(
            system: latestSys,
            agy: agy,
            codex: codex,
            claude: claude
        )

        let providers = [agy, codex, claude]
        guard let darkAppearance = NSAppearance(named: .darkAqua),
              let lightAppearance = NSAppearance(named: .aqua) else {
            throw RenderError.appearanceUnavailable
        }

        // Render English previews (primary README.md)
        store.appLanguage = .english
        let darkEnPopover = try renderPopover(store: store, appearance: darkAppearance)
        try composeShowcasePNG(
            popoverBitmap: darkEnPopover,
            system: latestSys,
            providers: providers,
            isDark: true
        ).write(to: outputDir.appendingPathComponent("preview.png"))

        let lightEnPopover = try renderPopover(store: store, appearance: lightAppearance)
        try composeShowcasePNG(
            popoverBitmap: lightEnPopover,
            system: latestSys,
            providers: providers,
            isDark: false
        ).write(to: outputDir.appendingPathComponent("preview_light.png"))

        // Render Simplified Chinese previews (README.zh-CN.md)
        store.appLanguage = .chinese
        let darkZhPopover = try renderPopover(store: store, appearance: darkAppearance)
        try composeShowcasePNG(
            popoverBitmap: darkZhPopover,
            system: latestSys,
            providers: providers,
            isDark: true
        ).write(to: outputDir.appendingPathComponent("preview_zh.png"))

        let lightZhPopover = try renderPopover(store: store, appearance: lightAppearance)
        try composeShowcasePNG(
            popoverBitmap: lightZhPopover,
            system: latestSys,
            providers: providers,
            isDark: false
        ).write(to: outputDir.appendingPathComponent("preview_zh_light.png"))

        print("Rendered EN + ZH live previews in \(outputDir.path) (size: \(Int(darkEnPopover.size.width))x\(Int(darkEnPopover.size.height))pt)")
    }

    private static func renderPopover(store: MonitorStore, appearance: NSAppearance) throws -> NSBitmapImageRep {
        let isDark = (appearance.name == .darkAqua)
        let canvasFill = isDark
            ? Color(nsColor: NSColor(calibratedRed: 0.13, green: 0.14, blue: 0.17, alpha: 1.0))
            : Color(nsColor: NSColor(calibratedRed: 0.94, green: 0.95, blue: 0.97, alpha: 1.0))

        let root = PopoverView(store: store)
            .background(canvasFill)
            .environment(\.colorScheme, isDark ? .dark : .light)
        let hosting = NSHostingView(rootView: root)
        hosting.appearance = appearance

        let fitting = hosting.fittingSize
        let size = NSSize(width: ceil(fitting.width), height: ceil(fitting.height))
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.backgroundColor = isDark
            ? NSColor(calibratedRed: 0.13, green: 0.14, blue: 0.17, alpha: 1.0)
            : NSColor(calibratedRed: 0.94, green: 0.95, blue: 0.97, alpha: 1.0)
        window.isOpaque = true
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()

        let scale: CGFloat = 2.0
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw RenderError.bitmapAllocationFailed
        }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        return rep
    }

    private static func composeShowcasePNG(
        popoverBitmap: NSBitmapImageRep,
        system: SystemSnapshot,
        providers: [ProviderQuotaSnapshot],
        isDark: Bool
    ) throws -> Data {
        let popSize = popoverBitmap.size
        let canvasW: CGFloat = max(440, popSize.width + 96)
        let barH: CGFloat = 30
        let gapTop: CGFloat = 12
        let padBottom: CGFloat = 24
        let canvasH = barH + gapTop + popSize.height + padBottom
        let scale: CGFloat = 2.0

        guard let rep = NSBitmapImageRep(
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
        ) else {
            throw RenderError.bitmapAllocationFailed
        }
        rep.size = NSSize(width: canvasW, height: canvasH)

        guard let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua) else {
            throw RenderError.appearanceUnavailable
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            throw RenderError.graphicsContextFailed
        }
        NSGraphicsContext.current = ctx

        appearance.performAsCurrentDrawingAppearance {
            let cg = ctx.cgContext
            let cs = CGColorSpaceCreateDeviceRGB()

            // Refined Apple Sequoia-inspired wallpaper backdrop
            let bgColors: CFArray = isDark
                ? [
                    CGColor(red: 0.08, green: 0.11, blue: 0.18, alpha: 1.0),
                    CGColor(red: 0.05, green: 0.06, blue: 0.11, alpha: 1.0)
                ] as CFArray
                : [
                    CGColor(red: 0.86, green: 0.90, blue: 0.96, alpha: 1.0),
                    CGColor(red: 0.78, green: 0.84, blue: 0.92, alpha: 1.0)
                ] as CFArray
            if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 1.0]) {
                cg.drawLinearGradient(
                    grad,
                    start: CGPoint(x: 0, y: canvasH),
                    end: CGPoint(x: canvasW, y: 0),
                    options: []
                )
            }

            // Soft ambient depth glow behind popover
            let glowColors: CFArray = isDark
                ? [
                    CGColor(red: 0.18, green: 0.44, blue: 0.68, alpha: 0.28),
                    CGColor(red: 0.18, green: 0.44, blue: 0.68, alpha: 0.0)
                ] as CFArray
                : [
                    CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.55),
                    CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0)
                ] as CFArray
            if let glow = CGGradient(colorsSpace: cs, colors: glowColors, locations: [0.0, 1.0]) {
                cg.drawRadialGradient(
                    glow,
                    startCenter: CGPoint(x: canvasW * 0.5, y: canvasH * 0.62),
                    startRadius: 10,
                    endCenter: CGPoint(x: canvasW * 0.5, y: canvasH * 0.55),
                    endRadius: 240,
                    options: []
                )
            }

            // Frosted macOS top menu bar strip
            let barRect = NSRect(x: 0, y: canvasH - barH, width: canvasW, height: barH)
            let barFill = isDark
                ? NSColor(calibratedWhite: 0.09, alpha: 0.82)
                : NSColor(calibratedWhite: 0.97, alpha: 0.82)
            barFill.setFill()
            barRect.fill()

            let barHairline = isDark
                ? NSColor(calibratedWhite: 1.0, alpha: 0.10)
                : NSColor(calibratedWhite: 0.0, alpha: 0.08)
            barHairline.setFill()
            NSRect(x: 0, y: canvasH - barH, width: canvasW, height: 0.5).fill()

            // Single sleek Apple-native icon in the top menu bar
            let iconImg = StatusBarRenderer.renderSingleIconImage(
                system: system,
                providers: providers
            )
            let pillW: CGFloat = 28
            let pillH: CGFloat = 22
            let pillX = (canvasW - pillW) / 2.0
            let pillY = canvasH - barH + (barH - pillH) / 2.0

            let pillPath = NSBezierPath(
                roundedRect: NSRect(x: pillX, y: pillY, width: pillW, height: pillH),
                xRadius: 5,
                yRadius: 5
            )
            (isDark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.08)).setFill()
            pillPath.fill()

            let drawIconSize = iconImg.size
            let tintedIcon: NSImage
            if iconImg.isTemplate {
                tintedIcon = NSImage(size: drawIconSize, flipped: false) { sRect in
                    iconImg.draw(in: sRect)
                    (isDark ? NSColor.white : NSColor.black).withAlphaComponent(0.92).set()
                    sRect.fill(using: .sourceAtop)
                    return true
                }
            } else {
                tintedIcon = iconImg
            }
            tintedIcon.draw(in: NSRect(
                x: (canvasW - drawIconSize.width) / 2.0,
                y: canvasH - barH + (barH - drawIconSize.height) / 2.0,
                width: drawIconSize.width,
                height: drawIconSize.height
            ))

            // Native right-aligned clock
            let clockAttr = NSAttributedString(
                string: "23:18",
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                    .foregroundColor: isDark
                        ? NSColor.white.withAlphaComponent(0.86)
                        : NSColor.black.withAlphaComponent(0.82)
                ]
            )
            let clockSize = clockAttr.size()
            clockAttr.draw(at: NSPoint(
                x: canvasW - clockSize.width - 14,
                y: canvasH - barH + (barH - clockSize.height) / 2.0
            ))

            // Frosted macOS Popover Container (true Apple Control Center glass look)
            let popX = (canvasW - popSize.width) / 2.0
            let popY = padBottom
            let popRect = NSRect(x: popX, y: popY, width: popSize.width, height: popSize.height)
            let popPath = NSBezierPath(roundedRect: popRect, xRadius: 14, yRadius: 14)

            let popBaseColor = isDark
                ? NSColor(calibratedRed: 0.13, green: 0.14, blue: 0.17, alpha: 0.90)
                : NSColor(calibratedRed: 0.95, green: 0.96, blue: 0.98, alpha: 0.90)

            // Ambient soft elevation shadow
            cg.saveGState()
            cg.setShadow(
                offset: CGSize(width: 0, height: -10),
                blur: 28,
                color: CGColor(gray: 0, alpha: isDark ? 0.52 : 0.20)
            )
            popBaseColor.setFill()
            popPath.fill()
            cg.restoreGState()

            // Subtle popover arrow caret
            let caret = NSBezierPath()
            let midX = canvasW / 2.0
            let topY = popRect.maxY
            caret.move(to: NSPoint(x: midX - 8, y: topY - 0.5))
            caret.line(to: NSPoint(x: midX, y: topY + 7))
            caret.line(to: NSPoint(x: midX + 8, y: topY - 0.5))
            caret.close()
            popBaseColor.setFill()
            caret.fill()

            // Subtle inner glass gradient sheen inside popover
            cg.saveGState()
            popPath.addClip()
            let sheenColors: CFArray = isDark
                ? [
                    CGColor(red: 1, green: 1, blue: 1, alpha: 0.05),
                    CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
                ] as CFArray
                : [
                    CGColor(red: 1, green: 1, blue: 1, alpha: 0.35),
                    CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
                ] as CFArray
            if let sheen = CGGradient(colorsSpace: cs, colors: sheenColors, locations: [0.0, 1.0]) {
                cg.drawLinearGradient(
                    sheen,
                    start: CGPoint(x: popRect.midX, y: popRect.maxY),
                    end: CGPoint(x: popRect.midX, y: popRect.minY),
                    options: []
                )
            }

            // Real SwiftUI popover view bitmap
            popoverBitmap.draw(in: popRect)
            cg.restoreGState()

            // Apple 0.75pt luminous glass rim border
            let rimColor = isDark
                ? NSColor.white.withAlphaComponent(0.16)
                : NSColor.black.withAlphaComponent(0.10)
            rimColor.setStroke()
            popPath.lineWidth = 0.75
            popPath.stroke()
        }

        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw RenderError.pngEncodingFailed
        }
        return png
    }
}
