import AppKit
import QuotaPulseCore

/// Renders the menu bar item directly via AppKit (bespoke vector icon, stacked image, or attributed string).
/// Avoids SwiftUI layout overhead in the status bar so ticks cost virtually zero CPU.
@MainActor
enum StatusBarRenderer {
    private static let tagFont = NSFont.systemFont(ofSize: 9.5, weight: .semibold)
    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .medium)
    private static let sepFont = NSFont.systemFont(ofSize: 10.5, weight: .regular)

    private static let stackedTagFont = NSFont.systemFont(ofSize: 7.0, weight: .bold)
    private static let stackedValueFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)

    static func apply(
        to button: NSStatusBarButton,
        system: SystemSnapshot,
        providers: [ProviderQuotaSnapshot],
        style: MenuBarStyle,
        memoryUnit: MemoryDisplayUnit,
        language: ResolvedLanguage
    ) {
        let visible = providers.filter(\.isVisibleInUI)

        button.toolTip = PulseFormatting.menuBarSummaryText(
            system: system,
            providers: visible,
            style: .icon,
            memoryUnit: memoryUnit,
            language: language
        )

        switch style {
        case .icon:
            button.attributedTitle = NSAttributedString(string: "")
            button.imagePosition = .imageOnly
            button.image = renderSingleIconImage(system: system, providers: visible)
        case .stacked:
            button.attributedTitle = NSAttributedString(string: "")
            button.imagePosition = .imageOnly
            button.image = renderStackedImage(
                system: system,
                providers: visible,
                memoryUnit: memoryUnit
            )
        case .standard, .compact:
            button.image = nil
            button.imagePosition = .noImage
            button.attributedTitle = renderSingleLine(
                system: system,
                providers: visible,
                style: style,
                memoryUnit: memoryUnit
            )
        }
    }

    // MARK: - Minimalist Apple-Style Ring & Pulse Dot Icon (18x18pt vector)

    static func renderSingleIconImage(
        system: SystemSnapshot,
        providers: [ProviderQuotaSnapshot]
    ) -> NSImage {
        let alertColor = overallAlertColor(system: system, providers: providers)
        return renderBrandMarkImage(alertColor: alertColor)
    }

    /// Bespoke vector icon: crisp 275° rounded ring + floating spark dot nested at 45° top-right.
    /// Pure monochrome template when healthy; the nested dot itself tints orange/red on alert.
    static func renderBrandMarkImage(alertColor: NSColor?) -> NSImage {
        let canvasSize = NSSize(width: 18, height: 18)
        let img = NSImage(size: canvasSize, flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let radius: CGFloat = 6.1
            let strokeWidth: CGFloat = 1.85

            let ringPath = NSBezierPath()
            ringPath.appendArc(
                withCenter: center,
                radius: radius,
                startAngle: 86,
                endAngle: 4,
                clockwise: false
            )
            ringPath.lineWidth = strokeWidth
            ringPath.lineCapStyle = .round

            let ringColor: NSColor = (alertColor == nil) ? .black : .labelColor
            ringColor.setStroke()
            ringPath.stroke()

            let angleRad = 45.0 * Double.pi / 180.0
            let dotCenter = NSPoint(
                x: center.x + CGFloat(cos(angleRad)) * radius,
                y: center.y + CGFloat(sin(angleRad)) * radius
            )
            let dotRadius: CGFloat = 1.65
            let dotRect = NSRect(
                x: dotCenter.x - dotRadius,
                y: dotCenter.y - dotRadius,
                width: dotRadius * 2,
                height: dotRadius * 2
            )
            let dotColor: NSColor = alertColor ?? ringColor
            dotColor.setFill()
            NSBezierPath(ovalIn: dotRect).fill()

            return true
        }
        img.isTemplate = (alertColor == nil)
        return img
    }

    private static func overallAlertColor(
        system: SystemSnapshot,
        providers: [ProviderQuotaSnapshot]
    ) -> NSColor? {
        let minQuota = providers
            .filter(\.isVisibleInUI)
            .compactMap(\.headlineRemainingPercent)
            .min()

        if system.cpu.totalPercent >= 92 || system.memory.pressure == .critical || (minQuota ?? 100) <= 10 {
            return .systemRed
        }
        if system.cpu.totalPercent >= 85 || (minQuota ?? 100) <= 20 {
            return .systemOrange
        }
        return nil
    }

    // MARK: - Dual-Row Stacked Image (~98pt for 2 providers, auto-scales for 1–3 providers)

    static func renderStackedImage(
        system: SystemSnapshot,
        providers: [ProviderQuotaSnapshot],
        memoryUnit: MemoryDisplayUnit
    ) -> NSImage {
        let cpuText = "\(Int(system.cpu.totalPercent.rounded()))%"
        let cpuColor = usageValueColor(percent: system.cpu.totalPercent, warnAt: 78, critAt: 92)

        let memText: String
        switch memoryUnit {
        case .percent:
            memText = "\(Int(system.memory.usedPercent.rounded()))%"
        case .gigabytes:
            memText = PulseFormatting.formatGB(system.memory.usedBytes, compact: true)
        }
        let memColor = memoryValueColor(memory: system.memory)

        let active = providers.filter(\.isVisibleInUI)
        let quotaCols = Int(ceil(Double(active.count) / 2.0))

        let leftColWidth: CGFloat = (memoryUnit == .gigabytes) ? 51 : 43
        let quotaColWidth: CGFloat = 43
        let dividerGap: CGFloat = 8
        let colGap: CGFloat = 6
        let padX: CGFloat = 2

        var totalWidth = padX * 2 + leftColWidth
        if quotaCols > 0 {
            totalWidth += dividerGap + CGFloat(quotaCols) * quotaColWidth + CGFloat(max(0, quotaCols - 1)) * colGap
        }
        let totalHeight: CGFloat = 22

        let image = NSImage(size: NSSize(width: totalWidth, height: totalHeight), flipped: true) { rect in
            let tagColor = NSColor.secondaryLabelColor

            // Left column: Hardware (CPU / MEM)
            drawStackedCell(tag: "CPU", value: cpuText, tagColor: tagColor, valueColor: cpuColor, x: padX, y: 0.5, width: leftColWidth)
            drawStackedCell(tag: "MEM", value: memText, tagColor: tagColor, valueColor: memColor, x: padX, y: 11.0, width: leftColWidth)

            guard !active.isEmpty else { return true }

            let divX = padX + leftColWidth + (dividerGap / 2.0)
            NSColor.tertiaryLabelColor.withAlphaComponent(0.45).setFill()
            NSRect(x: divX, y: 3.5, width: 0.75, height: rect.height - 7.0).fill()

            let baseX = padX + leftColWidth + dividerGap
            for (idx, provider) in active.enumerated() {
                let col = idx / 2
                let row = idx % 2
                let x = baseX + CGFloat(col) * (quotaColWidth + colGap)
                let y: CGFloat = (row == 0) ? 0.5 : 11.0
                let pct = provider.headlineRemainingPercent
                let text = pct.map { "\($0)%" } ?? (provider.status == .loading ? "…" : "--")
                let color = quotaValueColor(remainingPercent: pct, status: provider.status)
                drawStackedCell(tag: provider.shortCode, value: text, tagColor: tagColor, valueColor: color, x: x, y: y, width: quotaColWidth)
            }

            return true
        }

        image.isTemplate = false
        return image
    }

    private static func drawStackedCell(
        tag: String,
        value: String,
        tagColor: NSColor,
        valueColor: NSColor,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat
    ) {
        let tagAttr = NSAttributedString(
            string: tag,
            attributes: [.font: stackedTagFont, .foregroundColor: tagColor]
        )
        let valAttr = NSAttributedString(
            string: value,
            attributes: [.font: stackedValueFont, .foregroundColor: valueColor]
        )

        let valSize = valAttr.size()
        tagAttr.draw(at: NSPoint(x: x, y: y + 1.4))
        valAttr.draw(at: NSPoint(x: x + width - valSize.width, y: y))
    }

    // MARK: - Single-Line Attributed Title (Standard & Compact)

    static func renderSingleLine(
        system: SystemSnapshot,
        providers: [ProviderQuotaSnapshot],
        style: MenuBarStyle,
        memoryUnit: MemoryDisplayUnit
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()

        let cpuVal = Int(system.cpu.totalPercent.rounded())
        let cpuText = "\(cpuVal)%"
        let cpuColor = usageValueColor(percent: system.cpu.totalPercent, warnAt: 78, critAt: 92)

        let memText: String
        switch memoryUnit {
        case .percent:
            memText = "\(Int(system.memory.usedPercent.rounded()))%"
        case .gigabytes:
            memText = PulseFormatting.formatGB(system.memory.usedBytes, compact: true)
        }
        let memColor = memoryValueColor(memory: system.memory)

        let isCompact = (style == .compact)
        let separator = isCompact ? " · " : "  "

        appendMetric(into: result, tag: isCompact ? "C" : "CPU", value: cpuText, valueColor: cpuColor)
        appendSeparator(into: result, text: separator)
        appendMetric(into: result, tag: isCompact ? "M" : "MEM", value: memText, valueColor: memColor)

        for provider in providers.filter(\.isVisibleInUI) {
            appendSeparator(into: result, text: separator)
            let pct = provider.headlineRemainingPercent
            let text = pct.map { "\($0)%" } ?? (provider.status == .loading ? "…" : "--")
            let color = quotaValueColor(remainingPercent: pct, status: provider.status)
            let tag: String
            if isCompact {
                tag = (provider.shortCode == "CDX") ? "X" : String(provider.shortCode.prefix(1))
            } else {
                tag = provider.shortCode
            }
            appendMetric(into: result, tag: tag, value: text, valueColor: color)
        }

        return result
    }

    private static func appendMetric(
        into target: NSMutableAttributedString,
        tag: String,
        value: String,
        valueColor: NSColor
    ) {
        let tagAttrs: [NSAttributedString.Key: Any] = [
            .font: tagFont,
            .foregroundColor: NSColor.secondaryLabelColor,
            .baselineOffset: 0.7
        ]
        let valueAttrs: [NSAttributedString.Key: Any] = [
            .font: valueFont,
            .foregroundColor: valueColor
        ]

        target.append(NSAttributedString(string: tag + " ", attributes: tagAttrs))
        target.append(NSAttributedString(string: value, attributes: valueAttrs))
    }

    private static func appendSeparator(into target: NSMutableAttributedString, text: String) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: sepFont,
            .foregroundColor: NSColor.tertiaryLabelColor
        ]
        target.append(NSAttributedString(string: text, attributes: attrs))
    }

    private static func usageValueColor(percent: Double, warnAt: Double, critAt: Double) -> NSColor {
        if percent >= critAt { return .systemRed }
        if percent >= warnAt { return .systemOrange }
        return .labelColor
    }

    private static func memoryValueColor(memory: MemoryMetrics) -> NSColor {
        switch memory.pressure {
        case .critical:
            return .systemRed
        case .warning:
            return .systemOrange
        case .normal:
            return usageValueColor(percent: memory.usedPercent, warnAt: 85, critAt: 94)
        }
    }

    private static func quotaValueColor(remainingPercent: Int?, status: QuotaProviderStatus) -> NSColor {
        if let pct = remainingPercent {
            if pct <= 10 { return .systemRed }
            if pct <= 25 { return .systemOrange }
            return .labelColor
        }
        switch status {
        case .error:
            return .systemOrange
        default:
            return .tertiaryLabelColor
        }
    }
}
