import AppKit
import QuotaPulseCore

/// Renders a crisp, tabular-digit NSAttributedString directly onto NSStatusBarButton.
/// Avoids SwiftUI layout overhead in the menu bar so 2-second ticks cost virtually zero CPU.
@MainActor
enum StatusBarRenderer {
    private static let tagFont = NSFont.systemFont(ofSize: 9.5, weight: .semibold)
    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .medium)
    private static let sepFont = NSFont.systemFont(ofSize: 10.5, weight: .regular)

    static func render(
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

        appendMetric(
            into: result,
            tag: isCompact ? "C" : "CPU",
            value: cpuText,
            valueColor: cpuColor,
            compact: isCompact
        )
        appendSeparator(into: result, text: separator)

        appendMetric(
            into: result,
            tag: isCompact ? "M" : "MEM",
            value: memText,
            valueColor: memColor,
            compact: isCompact
        )
        appendSeparator(into: result, text: separator)

        appendMetric(
            into: result,
            tag: isCompact ? "A" : "AGY",
            value: agyText,
            valueColor: agyColor,
            compact: isCompact
        )
        appendSeparator(into: result, text: separator)

        appendMetric(
            into: result,
            tag: isCompact ? "X" : "CDX",
            value: cdxText,
            valueColor: cdxColor,
            compact: isCompact
        )

        return result
    }

    private static func appendMetric(
        into target: NSMutableAttributedString,
        tag: String,
        value: String,
        valueColor: NSColor,
        compact: Bool
    ) {
        let tagAttrs: [NSAttributedString.Key: Any] = [
            .font: tagFont,
            .foregroundColor: NSColor.secondaryLabelColor,
            .baselineOffset: 0.7
        ]
        let gap = compact ? " " : " "
        let valueAttrs: [NSAttributedString.Key: Any] = [
            .font: valueFont,
            .foregroundColor: valueColor
        ]

        target.append(NSAttributedString(string: tag + gap, attributes: tagAttrs))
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
