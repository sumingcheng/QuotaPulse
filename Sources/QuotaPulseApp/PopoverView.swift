import QuotaPulseCore
import SwiftUI

struct PopoverView: View {
    @ObservedObject var store: MonitorStore
    var onPreferredSizeChange: ((CGSize) -> Void)? = nil
    var onOpenSettings: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedRing: RingSelection?

    private let maxPopoverWidth: CGFloat = 580
    private let maxDetailHeight: CGFloat = 200
    private static let defaultCollapsedHeight: CGFloat = 111

    enum RingSelection: Equatable {
        case cpu
        case memory
        case quota(providerCode: String, ringId: String)
    }

    private struct ProviderSection: Identifiable {
        let id: String
        let snapshot: ProviderQuotaSnapshot
        let rings: [QuotaWindowRing]
    }

    private var lang: ResolvedLanguage {
        store.resolvedLanguage
    }

    private static func buildVisibleSections(
        store: MonitorStore,
        language: ResolvedLanguage,
        asOf now: Date
    ) -> [ProviderSection] {
        let specs: [(ProviderQuotaSnapshot, String)] = [
            (store.agy, "AGY"),
            (store.codex, "Codex"),
            (store.claude, "Claude")
        ]
        var sections: [ProviderSection] = []
        sections.reserveCapacity(3)
        for (snap, prefix) in specs {
            let rings = snap.windowRings(displayPrefix: prefix, language: language, asOf: now)
            if !rings.isEmpty {
                sections.append(ProviderSection(id: snap.shortCode, snapshot: snap, rings: rings))
            }
        }
        return sections
    }

    private static func naturalRowWidth(for sections: [ProviderSection]) -> CGFloat {
        let ringCount = 2 + sections.reduce(0) { $0 + $1.rings.count }
        let dividerCount = sections.count
        let tileWidth: CGFloat = 66
        let dividerWidth: CGFloat = 9
        let horizontalPadding: CGFloat = 24
        return CGFloat(ringCount) * tileWidth + CGFloat(dividerCount) * dividerWidth + horizontalPadding
    }

    /// Computes exact collapsed popover size for instant, jump-free initial sizing in `AppDelegate`.
    static func preferredCollapsedSize(for store: MonitorStore, asOf now: Date = Date()) -> NSSize {
        let sections = buildVisibleSections(store: store, language: store.resolvedLanguage, asOf: now)
        let width = min(580, naturalRowWidth(for: sections))
        return NSSize(width: ceil(width), height: defaultCollapsedHeight)
    }

    var body: some View {
        let now = Date()
        let sections = Self.buildVisibleSections(store: store, language: lang, asOf: now)
        let ringIDs = sections.flatMap { section in
            section.rings.map { "\(section.snapshot.shortCode):\($0.id)" }
        }
        let rowWidth = Self.naturalRowWidth(for: sections)
        let width = min(maxPopoverWidth, rowWidth)
        let needsHorizontalScroll = rowWidth > maxPopoverWidth
        let activeSelection = validSelectedRing(ringIDs: ringIDs)

        VStack(spacing: 8) {
            if needsHorizontalScroll {
                ScrollView(.horizontal, showsIndicators: false) {
                    ringsRow(sections: sections, asOf: now)
                        .frame(width: rowWidth - 24)
                        .padding(.trailing, 4)
                }
                .padding(.trailing, 18)
            } else {
                ringsRow(sections: sections, asOf: now)
            }

            if let selected = activeSelection {
                detailDrawer(for: selected, sections: sections, asOf: now)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(width: width, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .overlay(alignment: .topTrailing) {
            PopoverSettingsButton(tooltip: L10n.settingsTooltip(lang)) {
                onOpenSettings?()
            }
            .padding(.top, 5)
            .padding(.trailing, 6)
        }
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: PopoverContentSizeKey.self, value: geo.size)
            }
        )
        .onPreferenceChange(PopoverContentSizeKey.self) { size in
            guard size.width > 1, size.height > 1 else { return }
            onPreferredSizeChange?(CGSize(width: ceil(size.width), height: ceil(size.height)))
        }
        .onChange(of: ringIDs) { _, newIDs in
            if case let .quota(code, ringId) = selectedRing,
               !newIDs.contains("\(code):\(ringId)") {
                selectedRing = nil
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
    }

    private func validSelectedRing(ringIDs: [String]) -> RingSelection? {
        guard let sel = selectedRing else { return nil }
        if case let .quota(code, ringId) = sel {
            guard ringIDs.contains("\(code):\(ringId)") else { return nil }
        }
        return sel
    }

    // MARK: - Dynamic Apple-Style Circular Rings (System | AGY | Codex | Claude)

    private func ringsRow(sections: [ProviderSection], asOf now: Date) -> some View {
        let cpu = store.system.cpu
        let mem = store.system.memory

        return HStack(spacing: 0) {
            // Section 1: Hardware (CPU & Memory)
            RingGaugeTile(
                title: L10n.cpuTitle(lang),
                subtitle: L10n.cores(cpu.coreCount, lang),
                valueText: "\(Int(cpu.totalPercent.rounded()))%",
                progress: cpu.totalPercent / 100.0,
                tint: cpuRingColor(cpu.totalPercent),
                isSelected: selectedRing == .cpu
            ) {
                toggleSelection(.cpu)
            }

            RingGaugeTile(
                title: L10n.memoryTitle(lang),
                subtitle: PulseFormatting.formatMemoryRatio(usedBytes: mem.usedBytes, totalBytes: mem.totalBytes),
                valueText: "\(Int(mem.usedPercent.rounded()))%",
                progress: mem.usedPercent / 100.0,
                tint: memoryRingColor(mem),
                isSelected: selectedRing == .memory
            ) {
                toggleSelection(.memory)
            }

            ForEach(sections) { section in
                hairlineDivider

                ForEach(section.rings) { ring in
                    let sel = RingSelection.quota(providerCode: section.snapshot.shortCode, ringId: ring.id)
                    let exhausted = ring.status == .ok && ring.remainingPercent.map { Int($0.rounded()) == 0 } == true
                    RingGaugeTile(
                        title: ring.title,
                        subtitle: ringSubtitle(ring, planBadge: section.snapshot.planBadge, asOf: now),
                        valueText: ringValueText(ring),
                        progress: (ring.remainingPercent ?? 0) / 100.0,
                        tint: ringColor(ring),
                        isSelected: selectedRing == sel,
                        isExhausted: exhausted
                    ) {
                        toggleSelection(sel)
                    }
                }
            }
        }
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.11))
            .frame(width: 0.5, height: 38)
            .padding(.bottom, 16)
            .padding(.horizontal, 4)
    }

    private func toggleSelection(_ target: RingSelection) {
        withAnimation(.easeInOut(duration: 0.16)) {
            selectedRing = (selectedRing == target) ? nil : target
        }
    }

    // MARK: - On-Demand Detail Capsule (Appears only when tapping a ring)

    @ViewBuilder
    private func detailDrawer(
        for selection: RingSelection,
        sections: [ProviderSection],
        asOf now: Date
    ) -> some View {
        Group {
            switch selection {
            case .cpu:
                let c = store.system.cpu
                HStack {
                    Text(L10n.cpuUserSys(user: c.userPercent, sys: c.systemPercent, lang))
                    Spacer()
                    Text(L10n.cpuLoad(avg1m: c.loadAvg1m, avg5m: c.loadAvg5m, lang))
                        .foregroundStyle(drawerMutedTextColor)
                }
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)

            case .memory:
                let m = store.system.memory
                HStack(spacing: 6) {
                    Circle()
                        .fill(pressureColor(m.pressure))
                        .frame(width: 5.5, height: 5.5)
                    Text(
                        L10n.memoryBreakdown(
                            app: PulseFormatting.formatGB(m.appBytes, compact: true),
                            wired: PulseFormatting.formatGB(m.wiredBytes, compact: true),
                            compressed: PulseFormatting.formatGB(m.compressedBytes, compact: true),
                            lang
                        )
                    )
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)

            case .quota(let code, let ringId):
                if let section = sections.first(where: { $0.snapshot.shortCode == code }),
                   let ring = section.rings.first(where: { $0.id == ringId }) {
                    quotaRingDetail(snapshot: section.snapshot, ring: ring, asOf: now)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(glassDrawerBackground)
    }

    @ViewBuilder
    private func quotaRingDetail(
        snapshot: ProviderQuotaSnapshot,
        ring: QuotaWindowRing,
        asOf now: Date
    ) -> some View {
        switch ring.status {
        case .ok:
            let items = ring.detailBuckets
            let listView = VStack(alignment: .leading, spacing: 4) {
                ForEach(items) { b in
                    HStack(spacing: 6) {
                        let leftLabel: String = {
                            if items.count > 1 {
                                return "\(b.group) · \(shortWindow(b.label))"
                            }
                            if let plan = snapshot.planBadge {
                                return "\(snapshot.providerName) \(plan) · \(shortWindow(b.label))"
                            }
                            if b.group.caseInsensitiveCompare(snapshot.providerName) == .orderedSame {
                                return "\(b.group) · \(shortWindow(b.label))"
                            }
                            return "\(snapshot.providerName) · \(b.group) · \(shortWindow(b.label))"
                        }()

                        Text(leftLabel)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        if let reset = PulseFormatting.formatResetCountdown(to: b.resetAt, from: now, language: lang) {
                            Text(L10n.resetPrefix(reset, lang))
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundStyle(drawerMutedTextColor)
                        }
                        Text("\(Int(b.remainingPercent.rounded()))%")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(quotaTextColor(b.remainingPercent))
                            .frame(width: 34, alignment: .trailing)
                    }
                }
                if let credits = snapshot.credits {
                    Text(L10n.creditsLabel(credits, lang))
                        .font(.system(size: 9.5))
                        .foregroundStyle(drawerMutedTextColor)
                }
            }

            if items.count > 6 {
                ScrollView(.vertical, showsIndicators: true) {
                    listView
                }
                .frame(maxHeight: maxDetailHeight)
            } else {
                listView
            }

        case .idle, .loading:
            Text(L10n.loadingProvider(snapshot.shortCode, lang))
                .font(.system(size: 10))
                .foregroundStyle(drawerMutedTextColor)

        case .notInstalled:
            EmptyView()

        case .unavailable(let reason):
            Text(L10n.statusReason(reason, lang))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)

        case .error(let reason):
            Text(L10n.statusReason(reason, lang))
                .font(.system(size: 10))
                .foregroundStyle(
                    colorScheme == .dark
                        ? Color(nsColor: .systemOrange)
                        : Color(red: 0.74, green: 0.39, blue: 0.0)
                )
        }
    }

    // MARK: - Formatting & Colors

    private func ringValueText(_ ring: QuotaWindowRing) -> String {
        if let pct = ring.remainingPercent {
            return "\(Int(pct.rounded()))%"
        }
        return ring.status == .loading ? "…" : "--"
    }

    private func ringSubtitle(_ ring: QuotaWindowRing, planBadge: String?, asOf now: Date) -> String {
        if ring.status != .ok {
            switch ring.status {
            case .idle, .loading: return L10n.statusLoading(lang)
            case .notInstalled: return ""
            case .unavailable: return L10n.statusSetup(lang)
            case .error: return L10n.statusError(lang)
            case .ok: break
            }
        }
        if let reset = PulseFormatting.formatResetCountdown(to: ring.resetAt, from: now, language: lang) {
            return compactCountdown(reset)
        }
        if let pct = ring.remainingPercent, pct >= 99.5 {
            return L10n.statusFull(lang)
        }
        return planBadge ?? "—"
    }

    private func shortWindow(_ label: String) -> String {
        L10n.shortWindow(label, lang)
    }

    private func compactCountdown(_ raw: String) -> String {
        if let space = raw.firstIndex(of: " ") {
            return String(raw[..<space])
        }
        return raw
    }

    private func cpuRingColor(_ pct: Double) -> Color {
        if pct >= 92 { return Color(nsColor: .systemRed) }
        if pct >= 78 { return Color(nsColor: .systemOrange) }
        return Color(nsColor: .systemBlue)
    }

    private func memoryRingColor(_ mem: MemoryMetrics) -> Color {
        switch mem.pressure {
        case .critical: return Color(nsColor: .systemRed)
        case .warning: return Color(nsColor: .systemOrange)
        case .normal:
            if mem.usedPercent >= 94 { return Color(nsColor: .systemRed) }
            if mem.usedPercent >= 85 { return Color(nsColor: .systemOrange) }
            return Color(nsColor: .systemCyan)
        }
    }

    private func ringColor(_ ring: QuotaWindowRing) -> Color {
        guard let pct = ring.remainingPercent else {
            return Color.secondary.opacity(0.4)
        }
        let rounded = Int(pct.rounded())
        if rounded <= 10 { return Color(nsColor: .systemRed) }
        if rounded <= 25 { return Color(nsColor: .systemOrange) }
        return Color(nsColor: .systemGreen)
    }

    private func quotaTextColor(_ pct: Double) -> Color {
        let rounded = Int(pct.rounded())
        if rounded <= 10 {
            return colorScheme == .dark
                ? Color(nsColor: .systemRed)
                : Color(red: 0.78, green: 0.14, blue: 0.16)
        }
        if rounded <= 25 {
            return colorScheme == .dark
                ? Color(nsColor: .systemOrange)
                : Color(red: 0.74, green: 0.39, blue: 0.0)
        }
        return .primary
    }

    private var drawerMutedTextColor: Color {
        colorScheme == .dark ? Color.primary.opacity(0.52) : Color.primary.opacity(0.55)
    }

    private func pressureColor(_ pressure: MemoryPressureLevel) -> Color {
        switch pressure {
        case .normal: return Color(nsColor: .systemGreen)
        case .warning: return Color(nsColor: .systemOrange)
        case .critical: return Color(nsColor: .systemRed)
        }
    }

    private var glassDrawerBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return shape
            .fill(colorScheme == .dark ? Color.white.opacity(0.065) : Color.white.opacity(0.76))
            .overlay(
                shape.strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.09),
                    lineWidth: 0.65
                )
            )
    }
}

// MARK: - Apple Activity / Battery Ring Tile

private struct RingGaugeTile: View {
    let title: String
    let subtitle: String
    let valueText: String
    let progress: Double
    let tint: Color
    let isSelected: Bool
    var isExhausted: Bool = false
    let onTap: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    private let ringSize: CGFloat = 48
    private let lineWidth: CGFloat = 4.6

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 5) {
                ZStack {
                    Circle()
                        .fill(
                            isSelected
                                ? tint.opacity(colorScheme == .dark ? 0.14 : 0.11)
                                : (isHovering ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.05) : Color.clear)
                        )
                        .frame(width: ringSize + 6, height: ringSize + 6)

                    Circle()
                        .stroke(
                            isExhausted
                                ? Color(nsColor: .systemRed).opacity(colorScheme == .dark ? 0.34 : 0.28)
                                : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.10),
                            lineWidth: lineWidth
                        )
                        .frame(width: ringSize, height: ringSize)

                    Circle()
                        .trim(from: 0, to: isExhausted ? 0 : clampedProgress)
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(colors: [tint.opacity(0.72), tint]),
                                center: .center,
                                startAngle: .degrees(0),
                                endAngle: .degrees(max(20, 360 * clampedProgress))
                            ),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: ringSize, height: ringSize)
                        .animation(.easeOut(duration: 0.4), value: clampedProgress)

                    Text(valueText)
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(
                            isExhausted
                                ? (colorScheme == .dark
                                    ? Color(nsColor: .systemRed)
                                    : Color(red: 0.78, green: 0.14, blue: 0.16))
                                : Color.primary
                        )
                        .lineLimit(1)
                }

                VStack(spacing: 1) {
                    Text(title)
                        .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .frame(height: 13)

                    Text(subtitle)
                        .font(.system(size: 8.5, weight: .regular).monospacedDigit())
                        .foregroundStyle(
                            colorScheme == .dark
                                ? Color.primary.opacity(0.46)
                                : Color.primary.opacity(0.52)
                        )
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovering = hovering
        }
    }

    private var clampedProgress: CGFloat {
        CGFloat(min(1.0, max(0.0, progress)))
    }
}

private struct PopoverSettingsButton: View {
    let tooltip: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "gearshape")
                .font(.system(size: 10.5, weight: .regular))
                .foregroundStyle(
                    isHovering
                        ? Color.primary.opacity(colorScheme == .dark ? 0.90 : 0.84)
                        : Color.primary.opacity(colorScheme == .dark ? 0.40 : 0.38)
                )
                .frame(width: 19, height: 19)
                .background(
                    Circle()
                        .fill(
                            isHovering
                                ? Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.08)
                                : Color.clear
                        )
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(",", modifiers: .command)
        .help(tooltip)
        .accessibilityLabel(tooltip)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovering = hovering
            }
        }
    }
}

private struct PopoverContentSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next.width > 0 && next.height > 0 {
            value = next
        }
    }
}
