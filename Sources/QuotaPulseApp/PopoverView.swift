import QuotaPulseCore
import SwiftUI

struct PopoverView: View {
    @ObservedObject var store: MonitorStore
    var onQuit: () -> Void
    var onPreferredHeightChange: ((CGFloat) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedRing: RingKind?
    @State private var showSettings = false

    enum RingKind: Equatable {
        case cpu, memory, agy, codex
    }

    var body: some View {
        VStack(spacing: 8) {
            headerBar
            ringsRow

            if let selected = selectedRing {
                detailDrawer(for: selected)
                    .transition(.opacity)
            }

            if showSettings {
                settingsCard
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 296, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: PopoverContentHeightKey.self, value: geo.size.height)
            }
        )
        .onPreferenceChange(PopoverContentHeightKey.self) { height in
            guard height > 1 else { return }
            onPreferredHeightChange?(ceil(height))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
    }

    // MARK: - Minimal Header

    private var headerBar: some View {
        HStack(spacing: 5) {
            BrandMarkView(size: 11.5)
                .foregroundStyle(.secondary)

            Text("QuotaPulse")
                .font(.system(size: 11.5, weight: .semibold))
                .tracking(-0.2)

            Text(store.isRefreshingQuotas ? "· 更新中" : "· \(PulseFormatting.formatAge(since: store.lastQuotaUpdate))")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)

            Spacer(minLength: 4)

            HeaderIconButton(
                systemName: "slider.horizontal.3",
                helpText: "偏好设置",
                isActive: showSettings
            ) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    showSettings.toggle()
                    if showSettings { selectedRing = nil }
                }
            }

            HeaderIconButton(
                systemName: "power",
                helpText: "退出 QuotaPulse"
            ) {
                onQuit()
            }
        }
    }

    // MARK: - 4 Apple-Style Circular Rings

    private var ringsRow: some View {
        let cpu = store.system.cpu
        let mem = store.system.memory

        return HStack(spacing: 0) {
            RingGaugeTile(
                title: "CPU",
                subtitle: "\(cpu.coreCount)核",
                valueText: "\(Int(cpu.totalPercent.rounded()))%",
                progress: cpu.totalPercent / 100.0,
                tint: cpuRingColor(cpu.totalPercent),
                isSelected: selectedRing == .cpu
            ) {
                toggleSelection(.cpu)
            }

            RingGaugeTile(
                title: "内存",
                subtitle: PulseFormatting.formatMemoryRatio(usedBytes: mem.usedBytes, totalBytes: mem.totalBytes),
                valueText: "\(Int(mem.usedPercent.rounded()))%",
                progress: mem.usedPercent / 100.0,
                tint: memoryRingColor(mem),
                isSelected: selectedRing == .memory
            ) {
                toggleSelection(.memory)
            }

            // Whisper-thin divider separating System (left) and AI Quotas (right)
            Rectangle()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08))
                .frame(width: 0.5, height: 38)
                .padding(.bottom, 16)
                .padding(.horizontal, 4)

            RingGaugeTile(
                title: "AGY",
                subtitle: agySubtitle,
                valueText: quotaValueText(store.agy),
                progress: Double(store.agy.headlineRemainingPercent ?? 0) / 100.0,
                tint: quotaRingColor(store.agy),
                isSelected: selectedRing == .agy
            ) {
                toggleSelection(.agy)
            }

            RingGaugeTile(
                title: "Codex",
                subtitle: codexSubtitle,
                valueText: quotaValueText(store.codex),
                progress: Double(store.codex.headlineRemainingPercent ?? 0) / 100.0,
                tint: quotaRingColor(store.codex),
                isSelected: selectedRing == .codex
            ) {
                toggleSelection(.codex)
            }
        }
        .padding(.top, 2)
    }

    private func toggleSelection(_ kind: RingKind) {
        withAnimation(.easeInOut(duration: 0.16)) {
            selectedRing = (selectedRing == kind) ? nil : kind
            if selectedRing != nil { showSettings = false }
        }
    }

    // MARK: - On-Demand Detail Capsule (Appears only when tapping a ring)

    @ViewBuilder
    private func detailDrawer(for kind: RingKind) -> some View {
        Group {
            switch kind {
            case .cpu:
                let c = store.system.cpu
                HStack {
                    Text(String(format: "用户 %.0f%% · 系统 %.0f%%", c.userPercent, c.systemPercent))
                    Spacer()
                    Text(String(format: "负载 %.2f / %.2f", c.loadAvg1m, c.loadAvg5m))
                        .foregroundStyle(.tertiary)
                }
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)

            case .memory:
                let m = store.system.memory
                HStack(spacing: 6) {
                    Circle()
                        .fill(pressureColor(m.pressure))
                        .frame(width: 5.5, height: 5.5)
                    Text("App \(PulseFormatting.formatGB(m.appBytes, compact: true)) · 联动 \(PulseFormatting.formatGB(m.wiredBytes, compact: true)) · 压缩 \(PulseFormatting.formatGB(m.compressedBytes, compact: true))")
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)

            case .agy:
                quotaDetailContent(store.agy)

            case .codex:
                quotaDetailContent(store.codex)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(glassDrawerBackground)
    }

    @ViewBuilder
    private func quotaDetailContent(_ snapshot: ProviderQuotaSnapshot) -> some View {
        switch snapshot.status {
        case .ok:
            VStack(alignment: .leading, spacing: 4) {
                ForEach(snapshot.buckets) { b in
                    HStack(spacing: 6) {
                        Text(snapshot.buckets.count > 1 ? "\(b.group) · \(shortWindow(b.label))" : "\(snapshot.planBadge ?? snapshot.providerName) · \(shortWindow(b.label))")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        if let reset = PulseFormatting.formatResetCountdown(to: b.resetAt) {
                            Text(reset)
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        Text(String(format: "%.0f%%", b.remainingPercent))
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(quotaTextColor(b.remainingPercent))
                            .frame(width: 32, alignment: .trailing)
                    }
                }
            }
        case .idle, .loading:
            Text("正在读取本地 \(snapshot.shortCode) 额度…")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        case .unavailable(let msg), .error(let msg):
            Text(msg)
                .font(.system(size: 10))
                .foregroundStyle(.orange)
        }
    }

    // MARK: - Compact Settings Drawer

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            settingRow("状态栏") {
                Picker("", selection: $store.menuBarStyle) {
                    ForEach(MenuBarStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 106, alignment: .trailing)
            }

            settingRow("内存") {
                Picker("", selection: $store.memoryUnit) {
                    ForEach(MemoryDisplayUnit.allCases) { unit in
                        Text(unit.displayName).tag(unit)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 96)
            }

            settingRow("刷新") {
                Picker("", selection: $store.quotaInterval) {
                    ForEach(QuotaRefreshInterval.allCases) { interval in
                        Text(interval.label).tag(interval)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 146)
            }

            HStack {
                Text("开机自启")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { store.launchAtLogin },
                    set: { store.setLaunchAtLogin($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
            }

            if let err = store.launchAtLoginError {
                Text(err)
                    .font(.system(size: 9))
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(glassDrawerBackground)
    }

    private func settingRow<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Spacer()
            control()
        }
    }

    // MARK: - Subtitles & Colors

    private var agySubtitle: String {
        guard let tightest = store.agy.buckets.min(by: { $0.remainingPercent < $1.remainingPercent }) else {
            return statusShortLabel(store.agy.status)
        }
        if let reset = PulseFormatting.formatResetCountdown(to: tightest.resetAt) {
            return compactCountdown(reset)
        }
        return shortWindow(tightest.label)
    }

    private var codexSubtitle: String {
        guard let tightest = store.codex.buckets.min(by: { $0.remainingPercent < $1.remainingPercent }) else {
            return statusShortLabel(store.codex.status)
        }
        if let reset = PulseFormatting.formatResetCountdown(to: tightest.resetAt) {
            return compactCountdown(reset)
        }
        return store.codex.planBadge ?? shortWindow(tightest.label)
    }

    private func statusShortLabel(_ status: QuotaProviderStatus) -> String {
        switch status {
        case .idle, .loading: return "读取中"
        case .unavailable: return "未就绪"
        case .error: return "异常"
        case .ok: return "正常"
        }
    }

    private func quotaValueText(_ snapshot: ProviderQuotaSnapshot) -> String {
        if let pct = snapshot.headlineRemainingPercent {
            return "\(pct)%"
        }
        return snapshot.status == .loading ? "…" : "--"
    }

    private func shortWindow(_ label: String) -> String {
        switch label.lowercased() {
        case "weekly": return "周"
        case "daily": return "日"
        default: return label
        }
    }

    private func compactCountdown(_ raw: String) -> String {
        let parts = raw.split(separator: " ")
        if parts.count == 2 {
            return String(parts[0])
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

    private func quotaRingColor(_ snapshot: ProviderQuotaSnapshot) -> Color {
        guard let pct = snapshot.headlineRemainingPercent else {
            return Color.secondary.opacity(0.4)
        }
        if pct <= 10 { return Color(nsColor: .systemRed) }
        if pct <= 25 { return Color(nsColor: .systemOrange) }
        return Color(nsColor: .systemGreen)
    }

    private func quotaTextColor(_ pct: Double) -> Color {
        if pct <= 10 { return Color(nsColor: .systemRed) }
        if pct <= 25 { return Color(nsColor: .systemOrange) }
        return .primary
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
            .fill(colorScheme == .dark ? Color.white.opacity(0.065) : Color.white.opacity(0.68))
            .overlay(
                shape.strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.07),
                    lineWidth: 0.6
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
    let onTap: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    private let ringSize: CGFloat = 48
    private let lineWidth: CGFloat = 4.6

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 5) {
                ZStack {
                    // Subtle hover/selected backdrop circle
                    Circle()
                        .fill(
                            isSelected
                                ? tint.opacity(0.12)
                                : (isHovering ? Color.primary.opacity(0.05) : Color.clear)
                        )
                        .frame(width: ringSize + 6, height: ringSize + 6)

                    // Track ring
                    Circle()
                        .stroke(
                            Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.08),
                            lineWidth: lineWidth
                        )
                        .frame(width: ringSize, height: ringSize)

                    // Progress arc (starts at 12 o'clock, rounded Apple caps)
                    Circle()
                        .trim(from: 0, to: clampedProgress)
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

                    // Center percentage (static text, zero spinner animation)
                    Text(valueText)
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                VStack(spacing: 1) {
                    Text(title)
                        .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .lineLimit(1)

                    Text(subtitle)
                        .font(.system(size: 8.5, weight: .regular).monospacedDigit())
                        .foregroundStyle(.tertiary)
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

private struct PopoverContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - Minimalist Ring & Dot Brand Mark

private struct BrandMarkView: View {
    let size: CGFloat

    var body: some View {
        let stroke = max(1.4, size * 0.145)
        let radius = (size - stroke) / 2.0
        ZStack {
            Circle()
                .trim(from: 0.0, to: 0.772)
                .stroke(style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                .rotationEffect(.degrees(-4))
                .frame(width: radius * 2, height: radius * 2)

            Circle()
                .frame(width: stroke * 1.45, height: stroke * 1.45)
                .offset(
                    x: cos(-Double.pi / 4.0) * radius,
                    y: sin(-Double.pi / 4.0) * radius
                )
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Apple-Style Circular Header Icon Button

private struct HeaderIconButton: View {
    let systemName: String
    let helpText: String
    var isActive: Bool = false
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(isActive ? Color.accentColor : (isHovering ? .primary : .secondary))
                .frame(width: 19, height: 19)
                .background(
                    Circle()
                        .fill(
                            isActive
                                ? Color.accentColor.opacity(0.16)
                                : (isHovering ? Color.primary.opacity(0.10) : Color.primary.opacity(0.05))
                        )
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovering = hovering
        }
        .help(helpText)
    }
}
