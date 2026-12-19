import QuotaPulseCore
import SwiftUI

struct PopoverView: View {
    @ObservedObject var store: MonitorStore
    var onQuit: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var showSettings = false

    var body: some View {
        VStack(spacing: 7) {
            headerBar

            // Compact dual hardware tiles (CPU + Memory)
            HStack(spacing: 7) {
                cpuTile
                memoryTile
            }

            // Unified Apple Control Center style AI Quota glass card
            unifiedQuotaCard

            if showSettings {
                settingsCard
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
        .padding(9)
        .frame(width: 276)
    }

    // MARK: - Compact Header (Zero wasted vertical space)

    private var headerBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            Text("QuotaPulse")
                .font(.system(size: 12, weight: .semibold))
                .tracking(-0.2)

            Text("· \(PulseFormatting.formatAge(since: store.lastQuotaUpdate))")
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(.tertiary)
                .lineLimit(1)

            Spacer(minLength: 4)

            HeaderIconButton(
                systemName: "arrow.clockwise",
                helpText: "刷新额度",
                isSpinning: store.isRefreshingQuotas
            ) {
                store.refreshQuotasNow()
            }

            HeaderIconButton(
                systemName: "slider.horizontal.3",
                helpText: "偏好设置",
                isActive: showSettings
            ) {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    showSettings.toggle()
                }
            }

            HeaderIconButton(
                systemName: "power",
                helpText: "退出 QuotaPulse"
            ) {
                onQuit()
            }
        }
        .padding(.horizontal, 2)
    }

    // MARK: - Compact Hardware Tiles (74pt tall)

    private var cpuTile: some View {
        let cpu = store.system.cpu
        let tint = usageColor(percent: cpu.totalPercent, warnAt: 78, critAt: 92)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 4) {
                Text("CPU")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(cpu.coreCount)C")
                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }

            HStack(alignment: .bottom, spacing: 6) {
                Text(String(format: "%.0f%%", cpu.totalPercent))
                    .font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .fixedSize()

                SmoothSparklineView(
                    samples: store.cpuHistory,
                    tint: tint == .primary ? .accentColor : tint
                )
                .frame(height: 18)
            }

            HStack(spacing: 0) {
                Text(String(format: "U %.0f · S %.0f%%", cpu.userPercent, cpu.systemPercent))
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(String(format: "L %.1f", cpu.loadAvg1m))
                    .lineLimit(1)
            }
            .font(.system(size: 9, weight: .regular).monospacedDigit())
            .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(glassTileBackground)
    }

    private var memoryTile: some View {
        let mem = store.system.memory
        let tint = memoryColor(mem)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 4) {
                Circle()
                    .fill(pressureColor(mem.pressure))
                    .frame(width: 5.5, height: 5.5)
                    .help("内存压力: \(mem.pressure.label)")
                Text("内存")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(PulseFormatting.formatMemoryRatio(usedBytes: mem.usedBytes, totalBytes: mem.totalBytes))
                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }

            HStack(alignment: .bottom, spacing: 6) {
                Text(String(format: "%.0f%%", mem.usedPercent))
                    .font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .fixedSize()

                SmoothSparklineView(
                    samples: store.memoryHistory,
                    tint: tint == .primary ? .teal : tint
                )
                .frame(height: 18)
            }

            HStack(spacing: 0) {
                Text("App \(PulseFormatting.formatGB(mem.appBytes, compact: true))")
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text("压 \(PulseFormatting.formatGB(mem.compressedBytes, compact: true))")
                    .lineLimit(1)
            }
            .font(.system(size: 9, weight: .regular).monospacedDigit())
            .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(glassTileBackground)
    }

    // MARK: - Unified AI Quota Glass Card

    private var unifiedQuotaCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            providerSection(snapshot: store.agy, icon: "sparkles")

            Rectangle()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.07))
                .frame(height: 0.5)
                .padding(.vertical, 8)

            providerSection(snapshot: store.codex, icon: "terminal")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(glassTileBackground)
    }

    @ViewBuilder
    private func providerSection(snapshot: ProviderQuotaSnapshot, icon: String) -> some View {
        let singleBucket = (snapshot.status == .ok && snapshot.buckets.count == 1) ? snapshot.buckets.first : nil

        VStack(alignment: .leading, spacing: 6) {
            // Provider title row
            HStack(alignment: .center, spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                Text(snapshot.providerName)
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(-0.15)

                if let plan = snapshot.planBadge {
                    Text(plan)
                        .font(.system(size: 8, weight: .bold))
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(
                            Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.07))
                        )
                        .foregroundStyle(.secondary)
                }

                if let single = singleBucket {
                    Text("· \(shortWindowLabel(single.label))")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                }

                Spacer(minLength: 4)

                if let single = singleBucket {
                    if let reset = PulseFormatting.formatResetCountdown(to: single.resetAt) {
                        Text(reset)
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                    Text(String(format: "%.0f%%", single.remainingPercent))
                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(quotaTextColor(remainingPercent: single.remainingPercent))
                } else if let credits = snapshot.creditsNote {
                    Text(credits)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }

            // Content area
            switch snapshot.status {
            case .idle, .loading:
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("读取 \(snapshot.shortCode) 额度…")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 2)

            case .unavailable(let message):
                compactStatusRow(icon: "minus.circle", color: .secondary, text: message)

            case .error(let message):
                compactStatusRow(icon: "exclamationmark.triangle.fill", color: .orange, text: message)

            case .ok:
                if let single = singleBucket {
                    AppleThinBar(
                        percent: single.remainingPercent,
                        tint: quotaBarColor(remainingPercent: single.remainingPercent)
                    )
                    .frame(height: 3.5)
                } else {
                    groupedBucketsView(snapshot.buckets)
                }
            }
        }
    }

    /// Renders multi-bucket providers as compact 2-column Apple micro-meters grouped by model family.
    @ViewBuilder
    private func groupedBucketsView(_ buckets: [QuotaBucket]) -> some View {
        let groups = orderedGroups(from: buckets)
        let showGroupLabel = groups.count > 1

        VStack(alignment: .leading, spacing: 6) {
            ForEach(groups, id: \.name) { grp in
                VStack(alignment: .leading, spacing: 3.5) {
                    if showGroupLabel {
                        Text(grp.name)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.tertiary)
                    }

                    HStack(spacing: 10) {
                        ForEach(grp.buckets) { bucket in
                            microBucketMeter(bucket)
                        }
                    }
                }
            }
        }
    }

    private func microBucketMeter(_ bucket: QuotaBucket) -> some View {
        let pct = bucket.remainingPercent
        let reset = PulseFormatting.formatResetCountdown(to: bucket.resetAt)

        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(shortWindowLabel(bucket.label))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if let reset {
                    Text(shortCountdown(reset))
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                Text(String(format: "%.0f%%", pct))
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(quotaTextColor(remainingPercent: pct))
                    .lineLimit(1)
            }

            AppleThinBar(
                percent: pct,
                tint: quotaBarColor(remainingPercent: pct)
            )
            .frame(height: 3)
        }
        .frame(maxWidth: .infinity)
    }

    private func compactStatusRow(icon: String, color: Color, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    // MARK: - Compact Collapsible Settings Drawer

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
                .frame(width: 100)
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
        .background(glassTileBackground)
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

    // MARK: - Apple Control Center Glass Surface

    private var glassTileBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return shape
            .fill(
                colorScheme == .dark
                    ? Color.white.opacity(0.065)
                    : Color.white.opacity(0.68)
            )
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color.white.opacity(0.16), Color.white.opacity(0.04)]
                            : [Color.black.opacity(0.06), Color.black.opacity(0.10)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.6
                )
            )
    }

    // MARK: - Helpers

    private struct BucketGroup {
        let name: String
        let buckets: [QuotaBucket]
    }

    private func orderedGroups(from buckets: [QuotaBucket]) -> [BucketGroup] {
        var order: [String] = []
        for b in buckets where !order.contains(b.group) {
            order.append(b.group)
        }
        return order.map { name in
            BucketGroup(name: name, buckets: buckets.filter { $0.group == name })
        }
    }

    private func shortWindowLabel(_ label: String) -> String {
        switch label.lowercased() {
        case "weekly": return "周"
        case "daily": return "日"
        default: return label
        }
    }

    private func shortCountdown(_ raw: String) -> String {
        // Keep compact inside 2-column meters: "21h 17m" -> "21h", "32m" -> "32m", "2d 11h" -> "2d 11h"
        let parts = raw.split(separator: " ")
        if parts.count == 2, parts[0].hasSuffix("h") {
            return String(parts[0])
        }
        return raw
    }

    private func usageColor(percent: Double, warnAt: Double, critAt: Double) -> Color {
        if percent >= critAt { return Color(nsColor: .systemRed) }
        if percent >= warnAt { return Color(nsColor: .systemOrange) }
        return .primary
    }

    private func memoryColor(_ mem: MemoryMetrics) -> Color {
        switch mem.pressure {
        case .critical: return Color(nsColor: .systemRed)
        case .warning: return Color(nsColor: .systemOrange)
        case .normal: return usageColor(percent: mem.usedPercent, warnAt: 85, critAt: 94)
        }
    }

    private func pressureColor(_ pressure: MemoryPressureLevel) -> Color {
        switch pressure {
        case .normal: return Color(nsColor: .systemGreen)
        case .warning: return Color(nsColor: .systemOrange)
        case .critical: return Color(nsColor: .systemRed)
        }
    }

    private func quotaBarColor(remainingPercent: Double) -> Color {
        if remainingPercent <= 10 { return Color(nsColor: .systemRed) }
        if remainingPercent <= 25 { return Color(nsColor: .systemOrange) }
        return Color(nsColor: .systemGreen)
    }

    private func quotaTextColor(remainingPercent: Double) -> Color {
        if remainingPercent <= 10 { return Color(nsColor: .systemRed) }
        if remainingPercent <= 25 { return Color(nsColor: .systemOrange) }
        return .primary
    }
}

// MARK: - Apple-Style Circular Header Icon Button

private struct HeaderIconButton: View {
    let systemName: String
    let helpText: String
    var isActive: Bool = false
    var isSpinning: Bool = false
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isActive ? Color.accentColor : (isHovering ? .primary : .secondary))
                .rotationEffect(.degrees(isSpinning ? 360 : 0))
                .animation(
                    isSpinning
                        ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                        : .default,
                    value: isSpinning
                )
                .frame(width: 20, height: 20)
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

// MARK: - Refined 3pt Apple Progress Bar

private struct AppleThinBar: View {
    let percent: Double
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let ratio = max(0, min(1, percent / 100.0))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.09))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.75), tint],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: ratio > 0 ? max(3, geo.size.width * CGFloat(ratio)) : 0)
            }
        }
    }
}

// MARK: - Smooth Bezier Sparkline

struct SmoothSparklineView: View {
    let samples: [Double]
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let points = normalizedPoints(in: geo.size)
            ZStack {
                if points.count >= 2 {
                    let linePath = smoothPath(through: points)

                    Path { fill in
                        fill.addPath(linePath)
                        fill.addLine(to: CGPoint(x: points.last!.x, y: geo.size.height))
                        fill.addLine(to: CGPoint(x: points.first!.x, y: geo.size.height))
                        fill.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.22), tint.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    linePath
                        .stroke(
                            tint.opacity(0.85),
                            style: StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round)
                        )
                } else {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: geo.size.height - 1))
                        p.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height - 1))
                    }
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                }
            }
        }
    }

    private func normalizedPoints(in size: CGSize) -> [CGPoint] {
        guard samples.count >= 2, size.width > 0, size.height > 0 else { return [] }
        let step = size.width / CGFloat(samples.count - 1)
        let padY: CGFloat = 2
        let usableH = max(1, size.height - padY * 2)
        return samples.enumerated().map { idx, val in
            let clamped = min(100.0, max(0.0, val)) / 100.0
            return CGPoint(
                x: CGFloat(idx) * step,
                y: padY + usableH * (1.0 - CGFloat(clamped))
            )
        }
    }

    private func smoothPath(through pts: [CGPoint]) -> Path {
        var path = Path()
        guard let first = pts.first else { return path }
        path.move(to: first)
        guard pts.count > 2 else {
            if let last = pts.last { path.addLine(to: last) }
            return path
        }
        for i in 1..<pts.count {
            let prev = pts[i - 1]
            let curr = pts[i]
            let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
            path.addQuadCurve(to: mid, control: prev)
        }
        if let last = pts.last {
            path.addLine(to: last)
        }
        return path
    }
}
