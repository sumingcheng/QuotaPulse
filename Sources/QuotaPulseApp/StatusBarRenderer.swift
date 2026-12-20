import AppKit
import QuotaPulseCore

/// Renders the menu bar item directly via AppKit (bespoke vector icon, stacked image, or attributed string).
/// Avoids SwiftUI layout overhead in the status bar so ticks cost virtually zero CPU.
@MainActor
enum StatusBarRenderer {
    private enum AlertTone: Equatable {
        case normal
        case warning
        case critical
        case muted

        var color: NSColor {
            switch self {
            case .normal: return .labelColor
            case .warning: return .systemOrange
            case .critical: return .systemRed
            case .muted: return .tertiaryLabelColor
            }
        }
    }

    private enum BrandMarkState: Equatable {
        case normal
        case warning
        case critical
    }

    private struct RenderedProviderItem: Equatable {
        let tag: String
        let text: String
        let tone: AlertTone
    }

    private enum RenderSignature: Equatable {
        case icon(BrandMarkState)
        case stacked(
            cpuText: String,
            cpuTone: AlertTone,
            memText: String,
            memTone: AlertTone,
            memoryUnit: MemoryDisplayUnit,
            items: [RenderedProviderItem]
        )
        case singleLine(
            isCompact: Bool,
            cpuText: String,
            cpuTone: AlertTone,
            memText: String,
            memTone: AlertTone,
            items: [RenderedProviderItem]
        )
    }

    private static let tagFont = NSFont.systemFont(ofSize: 9.5, weight: .semibold)
    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .medium)
    private static let sepFont = NSFont.systemFont(ofSize: 10.5, weight: .regular)

    private static let stackedTagFont = NSFont.systemFont(ofSize: 7.0, weight: .bold)
    private static let stackedValueFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)

    private static let emptyAttributedTitle = NSAttributedString(string: "")

    private static let tagAttrs: [NSAttributedString.Key: Any] = [
        .font: tagFont,
        .foregroundColor: NSColor.secondaryLabelColor,
        .baselineOffset: 0.7
    ]
    private static let sepAttrs: [NSAttributedString.Key: Any] = [
        .font: sepFont,
        .foregroundColor: NSColor.tertiaryLabelColor
    ]
    private static let stackedTagAttrs: [NSAttributedString.Key: Any] = [
        .font: stackedTagFont,
        .foregroundColor: NSColor.secondaryLabelColor
    ]

    private static let valueAttrsNormal: [NSAttributedString.Key: Any] = [.font: valueFont, .foregroundColor: NSColor.labelColor]
    private static let valueAttrsWarning: [NSAttributedString.Key: Any] = [.font: valueFont, .foregroundColor: NSColor.systemOrange]
    private static let valueAttrsCritical: [NSAttributedString.Key: Any] = [.font: valueFont, .foregroundColor: NSColor.systemRed]
    private static let valueAttrsMuted: [NSAttributedString.Key: Any] = [.font: valueFont, .foregroundColor: NSColor.tertiaryLabelColor]

    private static let stackedValueAttrsNormal: [NSAttributedString.Key: Any] = [.font: stackedValueFont, .foregroundColor: NSColor.labelColor]
    private static let stackedValueAttrsWarning: [NSAttributedString.Key: Any] = [.font: stackedValueFont, .foregroundColor: NSColor.systemOrange]
    private static let stackedValueAttrsCritical: [NSAttributedString.Key: Any] = [.font: stackedValueFont, .foregroundColor: NSColor.systemRed]
    private static let stackedValueAttrsMuted: [NSAttributedString.Key: Any] = [.font: stackedValueFont, .foregroundColor: NSColor.tertiaryLabelColor]

    private static let normalBrandMarkImage = makeBrandMarkImage(alertColor: nil)
    private static let warningBrandMarkImage = makeBrandMarkImage(alertColor: .systemOrange)
    private static let criticalBrandMarkImage = makeBrandMarkImage(alertColor: .systemRed)

    private static var lastButtonID: ObjectIdentifier?
    private static var lastTooltip: String?
    private static var lastSignature: RenderSignature?

    static func apply(
        to button: NSStatusBarButton,
        system: SystemSnapshot,
        providers: [ProviderQuotaSnapshot],
        style: MenuBarStyle,
        memoryUnit: MemoryDisplayUnit,
        language: ResolvedLanguage
    ) {
        let now = Date()
        let visible = providers.filter(\.isVisibleInUI)
        let buttonID = ObjectIdentifier(button)
        let isSameButton = (buttonID == lastButtonID)

        let tooltip = PulseFormatting.menuBarSummaryText(
            system: system,
            providers: visible,
            style: .icon,
            memoryUnit: memoryUnit,
            language: language,
            asOf: now
        )
        if !isSameButton || tooltip != lastTooltip {
            button.toolTip = tooltip
            lastTooltip = tooltip
        }

        switch style {
        case .icon:
            let state = brandMarkState(system: system, visibleProviders: visible, asOf: now)
            let sig = RenderSignature.icon(state)
            guard !isSameButton || sig != lastSignature else { return }
            lastButtonID = buttonID
            lastSignature = sig

            if !button.attributedTitle.string.isEmpty {
                button.attributedTitle = emptyAttributedTitle
            }
            if button.imagePosition != .imageOnly {
                button.imagePosition = .imageOnly
            }
            let image = cachedBrandMarkImage(for: state)
            if button.image !== image {
                button.image = image
            }

        case .stacked:
            let cpuText = "\(Int(system.cpu.totalPercent.rounded()))%"
            let cpuTone = usageTone(percent: system.cpu.totalPercent, warnAt: 78, critAt: 92)
            let memText = formattedMemoryText(system.memory, unit: memoryUnit)
            let memTone = memoryTone(memory: system.memory)
            let items = buildProviderItems(visibleProviders: visible, compact: false, asOf: now)
            let sig = RenderSignature.stacked(
                cpuText: cpuText,
                cpuTone: cpuTone,
                memText: memText,
                memTone: memTone,
                memoryUnit: memoryUnit,
                items: items
            )
            guard !isSameButton || sig != lastSignature else { return }
            lastButtonID = buttonID
            lastSignature = sig

            if !button.attributedTitle.string.isEmpty {
                button.attributedTitle = emptyAttributedTitle
            }
            if button.imagePosition != .imageOnly {
                button.imagePosition = .imageOnly
            }
            button.image = renderStackedImage(
                cpuText: cpuText,
                cpuTone: cpuTone,
                memText: memText,
                memTone: memTone,
                memoryUnit: memoryUnit,
                items: items
            )

        case .standard, .compact:
            let isCompact = (style == .compact)
            let cpuText = "\(Int(system.cpu.totalPercent.rounded()))%"
            let cpuTone = usageTone(percent: system.cpu.totalPercent, warnAt: 78, critAt: 92)
            let memText = formattedMemoryText(system.memory, unit: memoryUnit)
            let memTone = memoryTone(memory: system.memory)
            let items = buildProviderItems(visibleProviders: visible, compact: isCompact, asOf: now)
            let sig = RenderSignature.singleLine(
                isCompact: isCompact,
                cpuText: cpuText,
                cpuTone: cpuTone,
                memText: memText,
                memTone: memTone,
                items: items
            )
            guard !isSameButton || sig != lastSignature else { return }
            lastButtonID = buttonID
            lastSignature = sig

            if button.image != nil {
                button.image = nil
            }
            if button.imagePosition != .noImage {
                button.imagePosition = .noImage
            }
            button.attributedTitle = renderSingleLine(
                isCompact: isCompact,
                cpuText: cpuText,
                cpuTone: cpuTone,
                memText: memText,
                memTone: memTone,
                items: items
            )
        }
    }

    // MARK: - Minimalist Apple-Style Ring & Pulse Dot Icon (18x18pt vector)

    static func renderSingleIconImage(
        system: SystemSnapshot,
        providers: [ProviderQuotaSnapshot]
    ) -> NSImage {
        let state = brandMarkState(system: system, visibleProviders: providers.filter(\.isVisibleInUI), asOf: Date())
        return cachedBrandMarkImage(for: state)
    }

    /// Bespoke vector icon: crisp 275° rounded ring + floating spark dot nested at 45° top-right.
    /// Pure monochrome template when healthy; the nested dot itself tints orange/red on alert.
    static func renderBrandMarkImage(alertColor: NSColor?) -> NSImage {
        if alertColor == nil { return normalBrandMarkImage }
        if alertColor == .systemOrange { return warningBrandMarkImage }
        if alertColor == .systemRed { return criticalBrandMarkImage }
        return makeBrandMarkImage(alertColor: alertColor)
    }

    private static func cachedBrandMarkImage(for state: BrandMarkState) -> NSImage {
        switch state {
        case .normal: return normalBrandMarkImage
        case .warning: return warningBrandMarkImage
        case .critical: return criticalBrandMarkImage
        }
    }

    private static func makeBrandMarkImage(alertColor: NSColor?) -> NSImage {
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

    private static func brandMarkState(
        system: SystemSnapshot,
        visibleProviders: [ProviderQuotaSnapshot],
        asOf now: Date
    ) -> BrandMarkState {
        var minQuota: Int?
        for provider in visibleProviders {
            if let pct = provider.headlineRemainingPercent(asOf: now) {
                if let current = minQuota {
                    if pct < current { minQuota = pct }
                } else {
                    minQuota = pct
                }
            }
        }

        if system.cpu.totalPercent >= 92 || system.memory.pressure == .critical || (minQuota ?? 100) <= 10 {
            return .critical
        }
        if system.cpu.totalPercent >= 85 || system.memory.pressure == .warning || (minQuota ?? 100) <= 20 {
            return .warning
        }
        return .normal
    }

    // MARK: - Dual-Row Stacked Image (~98pt for 2 providers, auto-scales for 1–3 providers)

    static func renderStackedImage(
        system: SystemSnapshot,
        providers: [ProviderQuotaSnapshot],
        memoryUnit: MemoryDisplayUnit
    ) -> NSImage {
        let now = Date()
        return renderStackedImage(
            cpuText: "\(Int(system.cpu.totalPercent.rounded()))%",
            cpuTone: usageTone(percent: system.cpu.totalPercent, warnAt: 78, critAt: 92),
            memText: formattedMemoryText(system.memory, unit: memoryUnit),
            memTone: memoryTone(memory: system.memory),
            memoryUnit: memoryUnit,
            items: buildProviderItems(visibleProviders: providers.filter(\.isVisibleInUI), compact: false, asOf: now)
        )
    }

    private static func renderStackedImage(
        cpuText: String,
        cpuTone: AlertTone,
        memText: String,
        memTone: AlertTone,
        memoryUnit: MemoryDisplayUnit,
        items: [RenderedProviderItem]
    ) -> NSImage {
        let quotaCols = (items.count + 1) / 2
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
            // Left column: Hardware (CPU / MEM)
            drawStackedCell(tag: "CPU", value: cpuText, valueTone: cpuTone, x: padX, y: 0.5, width: leftColWidth)
            drawStackedCell(tag: "MEM", value: memText, valueTone: memTone, x: padX, y: 11.0, width: leftColWidth)

            guard !items.isEmpty else { return true }

            let divX = padX + leftColWidth + (dividerGap / 2.0)
            NSColor.tertiaryLabelColor.withAlphaComponent(0.45).setFill()
            NSRect(x: divX, y: 3.5, width: 0.75, height: rect.height - 7.0).fill()

            let baseX = padX + leftColWidth + dividerGap
            for (idx, item) in items.enumerated() {
                let col = idx / 2
                let row = idx % 2
                let x = baseX + CGFloat(col) * (quotaColWidth + colGap)
                let y: CGFloat = (row == 0) ? 0.5 : 11.0
                drawStackedCell(tag: item.tag, value: item.text, valueTone: item.tone, x: x, y: y, width: quotaColWidth)
            }

            return true
        }

        image.isTemplate = false
        return image
    }

    private static func drawStackedCell(
        tag: String,
        value: String,
        valueTone: AlertTone,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat
    ) {
        let tagAttr = NSAttributedString(string: tag, attributes: stackedTagAttrs)
        let valAttr = NSAttributedString(string: value, attributes: stackedValueAttributes(for: valueTone))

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
        let now = Date()
        let isCompact = (style == .compact)
        return renderSingleLine(
            isCompact: isCompact,
            cpuText: "\(Int(system.cpu.totalPercent.rounded()))%",
            cpuTone: usageTone(percent: system.cpu.totalPercent, warnAt: 78, critAt: 92),
            memText: formattedMemoryText(system.memory, unit: memoryUnit),
            memTone: memoryTone(memory: system.memory),
            items: buildProviderItems(visibleProviders: providers.filter(\.isVisibleInUI), compact: isCompact, asOf: now)
        )
    }

    private static func renderSingleLine(
        isCompact: Bool,
        cpuText: String,
        cpuTone: AlertTone,
        memText: String,
        memTone: AlertTone,
        items: [RenderedProviderItem]
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let separator = isCompact ? " · " : "  "

        appendMetric(into: result, tag: isCompact ? "C" : "CPU", value: cpuText, tone: cpuTone)
        appendSeparator(into: result, text: separator)
        appendMetric(into: result, tag: isCompact ? "M" : "MEM", value: memText, tone: memTone)

        for item in items {
            appendSeparator(into: result, text: separator)
            appendMetric(into: result, tag: item.tag, value: item.text, tone: item.tone)
        }

        return result
    }

    private static func appendMetric(
        into target: NSMutableAttributedString,
        tag: String,
        value: String,
        tone: AlertTone
    ) {
        target.append(NSAttributedString(string: "\(tag) ", attributes: tagAttrs))
        target.append(NSAttributedString(string: value, attributes: valueAttributes(for: tone)))
    }

    private static func appendSeparator(into target: NSMutableAttributedString, text: String) {
        target.append(NSAttributedString(string: text, attributes: sepAttrs))
    }

    private static func valueAttributes(for tone: AlertTone) -> [NSAttributedString.Key: Any] {
        switch tone {
        case .normal: return valueAttrsNormal
        case .warning: return valueAttrsWarning
        case .critical: return valueAttrsCritical
        case .muted: return valueAttrsMuted
        }
    }

    private static func stackedValueAttributes(for tone: AlertTone) -> [NSAttributedString.Key: Any] {
        switch tone {
        case .normal: return stackedValueAttrsNormal
        case .warning: return stackedValueAttrsWarning
        case .critical: return stackedValueAttrsCritical
        case .muted: return stackedValueAttrsMuted
        }
    }

    private static func formattedMemoryText(_ memory: MemoryMetrics, unit: MemoryDisplayUnit) -> String {
        switch unit {
        case .percent:
            return "\(Int(memory.usedPercent.rounded()))%"
        case .gigabytes:
            return PulseFormatting.formatGB(memory.usedBytes, compact: true)
        }
    }

    private static func buildProviderItems(
        visibleProviders: [ProviderQuotaSnapshot],
        compact: Bool,
        asOf now: Date
    ) -> [RenderedProviderItem] {
        visibleProviders.map { provider in
            let pct = provider.headlineRemainingPercent(asOf: now)
            let text = pct.map { "\($0)%" } ?? (provider.status == .loading ? "…" : "--")
            let tone = quotaTone(remainingPercent: pct, status: provider.status)
            let tag: String
            if compact {
                tag = (provider.shortCode == "CDX") ? "X" : String(provider.shortCode.prefix(1))
            } else {
                tag = provider.shortCode
            }
            return RenderedProviderItem(tag: tag, text: text, tone: tone)
        }
    }

    private static func usageTone(percent: Double, warnAt: Double, critAt: Double) -> AlertTone {
        if percent >= critAt { return .critical }
        if percent >= warnAt { return .warning }
        return .normal
    }

    private static func memoryTone(memory: MemoryMetrics) -> AlertTone {
        switch memory.pressure {
        case .critical:
            return .critical
        case .warning:
            return .warning
        case .normal:
            return usageTone(percent: memory.usedPercent, warnAt: 85, critAt: 94)
        }
    }

    private static func quotaTone(remainingPercent: Int?, status: QuotaProviderStatus) -> AlertTone {
        if let pct = remainingPercent {
            if pct <= 10 { return .critical }
            if pct <= 25 { return .warning }
            return .normal
        }
        switch status {
        case .error:
            return .warning
        default:
            return .muted
        }
    }
}
