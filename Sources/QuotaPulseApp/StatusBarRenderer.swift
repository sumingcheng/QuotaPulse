import AppKit
import QuotaPulseCore

/// Renders the menu bar telemetry directly via AppKit (NSAttributedString or lazy NSImage).
/// Avoids SwiftUI layout overhead in the status bar so 2-second ticks cost virtually zero CPU.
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
        agy: ProviderQuotaSnapshot,
        codex: ProviderQuotaSnapshot,
        style: MenuBarStyle,
        memoryUnit: MemoryDisplayUnit
    ) {
        button.toolTip = PulseFormatting.menuBarSummaryText(
            system: system,
            agy: agy,
            codex: codex,
            style: .icon,
            memoryUnit: memoryUnit
        )

        switch style {
        case .icon:
            button.attributedTitle = NSAttributedString(string: "")
            button.imagePosition = .imageOnly
            button.image = renderSingleIconImage(system: system, agy: agy, codex: codex)
        case .stacked:
            button.attributedTitle = NSAttributedString(string: "")
            button.imagePosition = .imageOnly
            button.image = renderStackedImage(
                system: system,
                agy: agy,
                codex: codex,
                memoryUnit: memoryUnit
            )
        case .standard, .compact:
            button.image = nil
            button.imagePosition = .noImage
            button.attributedTitle = renderSingleLine(
                system: system,
                agy: agy,
                codex: codex,
                style: style,
                memoryUnit: memoryUnit
            )
        }
    }

    // MARK: - Single Minimalist Apple-Native Icon (18x18pt, zero clutter)

    static func renderSingleIconImage(
        system: SystemSnapshot,
        agy: ProviderQuotaSnapshot,
        codex: ProviderQuotaSnapshot
    ) -> NSImage {
        let alertColor = overallAlertColor(system: system, agy: agy, codex: codex)
        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        let baseSymbol = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "QuotaPulse")?
            .withSymbolConfiguration(config)

        // When healthy, return a pure native template SF Symbol so macOS applies exact vibrancy.
        if alertColor == nil, let sym = baseSymbol {
            sym.isTemplate = true
            return sym
        }

        // When an alert threshold triggers, composite a subtle 4.5pt Apple status dot at top-right.
        let canvasSize = NSSize(width: 20, height: 18)
        let img = NSImage(size: canvasSize, flipped: false) { rect in
            if let sym = baseSymbol {
                let symSize = sym.size
                let drawRect = NSRect(
                    x: (rect.width - symSize.width) / 2.0 - 0.5,
                    y: (rect.height - symSize.height) / 2.0,
                    width: symSize.width,
                    height: symSize.height
                )
                let tinted = NSImage(size: symSize, flipped: false) { sRect in
                    sym.draw(in: sRect)
                    NSColor.labelColor.set()
                    sRect.fill(using: .sourceAtop)
                    return true
                }
                tinted.draw(in: drawRect)
            }

            if let dotColor = alertColor {
                let dotDiameter: CGFloat = 4.5
                let dotRect = NSRect(
                    x: rect.width - dotDiameter - 0.5,
                    y: rect.height - dotDiameter - 1.0,
                    width: dotDiameter,
                    height: dotDiameter
                )
                dotColor.setFill()
                NSBezierPath(ovalIn: dotRect).fill()
            }
            return true
        }
        img.isTemplate = false
        return img
    }

    private static func overallAlertColor(
        system: SystemSnapshot,
        agy: ProviderQuotaSnapshot,
        codex: ProviderQuotaSnapshot
    ) -> NSColor? {
        let minQuota = [agy.headlineRemainingPercent, codex.headlineRemainingPercent]
            .compactMap { $0 }
            .min()

        if system.cpu.totalPercent >= 92 || system.memory.pressure == .critical || (minQuota ?? 100) <= 10 {
            return .systemRed
        }
        if system.cpu.totalPercent >= 85 || (minQuota ?? 100) <= 20 {
            return .systemOrange
        }
        return nil
    }

    // MARK: - Dual-Row Stacked Image (~108pt wide, MacBook Pro notch-friendly)

    static func renderStackedImage(
        system: SystemSnapshot,
        agy: ProviderQuotaSnapshot,
        codex: ProviderQuotaSnapshot,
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

        let agyPct = agy.headlineRemainingPercent
        let agyText = agyPct.map { "\($0)%" } ?? (agy.status == .loading ? "…" : "--")
        let agyColor = quotaValueColor(remainingPercent: agyPct, status: agy.status)

        let cdxPct = codex.headlineRemainingPercent
        let cdxText = cdxPct.map { "\($0)%" } ?? (codex.status == .loading ? "…" : "--")
        let cdxColor = quotaValueColor(remainingPercent: cdxPct, status: codex.status)

        let leftColWidth: CGFloat = (memoryUnit == .gigabytes) ? 51 : 43
        let rightColWidth: CGFloat = 43
        let dividerGap: CGFloat = 8
        let padX: CGFloat = 2
        let totalWidth = padX * 2 + leftColWidth + dividerGap + rightColWidth
        let totalHeight: CGFloat = 22

        let image = NSImage(size: NSSize(width: totalWidth, height: totalHeight), flipped: true) { rect in
            let tagColor = NSColor.secondaryLabelColor

            // Left column: Hardware (CPU / MEM)
            drawStackedCell(
                tag: "CPU",
                value: cpuText,
                tagColor: tagColor,
                valueColor: cpuColor,
                x: padX,
                y: 0.5,
                width: leftColWidth
            )
            drawStackedCell(
                tag: "MEM",
                value: memText,
                tagColor: tagColor,
                valueColor: memColor,
                x: padX,
                y: 11.0,
                width: leftColWidth
            )

            // Subtle vertical hairline separator between Hardware and AI Quotas
            let divX = padX + leftColWidth + (dividerGap / 2.0)
            NSColor.tertiaryLabelColor.withAlphaComponent(0.45).setFill()
            NSRect(x: divX, y: 3.5, width: 0.75, height: rect.height - 7.0).fill()

            // Right column: AI Quotas (AGY / CDX)
            let rightX = padX + leftColWidth + dividerGap
            drawStackedCell(
                tag: "AGY",
                value: agyText,
                tagColor: tagColor,
                valueColor: agyColor,
                x: rightX,
                y: 0.5,
                width: rightColWidth
            )
            drawStackedCell(
                tag: "CDX",
                value: cdxText,
                tagColor: tagColor,
                valueColor: cdxColor,
                x: rightX,
                y: 11.0,
                width: rightColWidth
            )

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
            attributes: [
                .font: stackedTagFont,
                .foregroundColor: tagColor
            ]
        )
        let valAttr = NSAttributedString(
            string: value,
            attributes: [
                .font: stackedValueFont,
                .foregroundColor: valueColor
            ]
        )

        let valSize = valAttr.size()
        tagAttr.draw(at: NSPoint(x: x, y: y + 1.4))
        valAttr.draw(at: NSPoint(x: x + width - valSize.width, y: y))
    }

    // MARK: - Single-Line Attributed Title (Standard & Compact)

    static func renderSingleLine(
        system: SystemSnapshot,
        agy: ProviderQuotaSnapshot,
        codex: ProviderQuotaSnapshot,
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

        let agyPct = agy.headlineRemainingPercent
        let agyText = agyPct.map { "\($0)%" } ?? (agy.status == .loading ? "…" : "--")
        let agyColor = quotaValueColor(remainingPercent: agyPct, status: agy.status)

        let cdxPct = codex.headlineRemainingPercent
        let cdxText = cdxPct.map { "\($0)%" } ?? (codex.status == .loading ? "…" : "--")
        let cdxColor = quotaValueColor(remainingPercent: cdxPct, status: codex.status)

        let isCompact = (style == .compact)
        let separator = isCompact ? " · " : "  "

        appendMetric(into: result, tag: isCompact ? "C" : "CPU", value: cpuText, valueColor: cpuColor)
        appendSeparator(into: result, text: separator)
        appendMetric(into: result, tag: isCompact ? "M" : "MEM", value: memText, valueColor: memColor)
        appendSeparator(into: result, text: separator)
        appendMetric(into: result, tag: isCompact ? "A" : "AGY", value: agyText, valueColor: agyColor)
        appendSeparator(into: result, text: separator)
        appendMetric(into: result, tag: isCompact ? "X" : "CDX", value: cdxText, valueColor: cdxColor)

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
