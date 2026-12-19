import QuotaPulseCore
import SwiftUI

struct PopoverView: View {
    @ObservedObject var store: MonitorStore
    var onQuit: () -> Void

    @State private var showSettings = false

    var body: some View {
        VStack(spacing: 10) {
            headerBar

            // System Telemetry: CPU + Memory side by side
            HStack(spacing: 8) {
                cpuCard
                memoryCard
            }

            // AI Quotas
            quotaCard(
                snapshot: store.agy,
                icon: "sparkles",
                accent: Color.blue
            )

            quotaCard(
                snapshot: store.codex,
                icon: "terminal",
                accent: Color.teal
            )

            if showSettings {
                settingsPanel
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            footerBar
        }
        .padding(12)
        .frame(width: 344)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.65))
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.tint)

            VStack(alignment: .leading, spacing: 1) {
                Text("QuotaPulse")
                    .font(.system(size: 13, weight: .semibold))
                Text("额度更新: \(PulseFormatting.formatAge(since: store.lastQuotaUpdate))")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                store.refreshQuotasNow()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .medium))
                    .rotationEffect(.degrees(store.isRefreshingQuotas ? 360 : 0))
                    .animation(
                        store.isRefreshingQuotas
                            ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                            : .default,
                        value: store.isRefreshingQuotas
                    )
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .help("立即刷新 agy & codex 额度")

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    showSettings.toggle()
                }
            } label: {
                Image(systemName: showSettings ? "gearshape.fill" : "gearshape")
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .help("偏好设置")
        }
    }

    // MARK: - CPU Card

    private var cpuCard: some View {
        let cpu = store.system.cpu
        let tint = usageColor(percent: cpu.totalPercent, warnAt: 78, critAt: 92)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Label("CPU", systemImage: "cpu")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(cpu.coreCount)核")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.tertiary)
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(String(format: "%.0f%%", cpu.totalPercent))
                    .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(tint)
                Spacer()
            }

            SparklineView(samples: store.cpuHistory, tint: tint)
                .frame(height: 22)

            HStack {
                Text(String(format: "用户 %.0f%% · 系统 %.0f%%", cpu.userPercent, cpu.systemPercent))
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Text(String(format: "负载 %.2f / %.2f", cpu.loadAvg1m, cpu.loadAvg5m))
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(.tertiary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    // MARK: - Memory Card

    private var memoryCard: some View {
        let mem = store.system.memory
        let tint = memoryColor(mem)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Label("内存", systemImage: "memorychip")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(mem.pressure.label)
                    .font(.system(size: 9, weight: .semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(pressureColor(mem.pressure).opacity(0.16), in: Capsule())
                    .foregroundStyle(pressureColor(mem.pressure))
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(String(format: "%.0f%%", mem.usedPercent))
                    .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(tint)
                Spacer()
                Text("\(PulseFormatting.formatGB(mem.usedBytes, compact: true))/\(PulseFormatting.formatGB(mem.totalBytes, compact: true))")
                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            SparklineView(samples: store.memoryHistory, tint: tint)
                .frame(height: 22)

            Text("App \(PulseFormatting.formatGB(mem.appBytes, compact: true)) · 联动 \(PulseFormatting.formatGB(mem.wiredBytes, compact: true))")
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text("压缩 \(PulseFormatting.formatGB(mem.compressedBytes, compact: true)) · 缓存 \(PulseFormatting.formatGB(mem.cachedBytes, compact: true))")
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    // MARK: - Quota Card

    private func quotaCard(snapshot: ProviderQuotaSnapshot, icon: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)

                Text(snapshot.providerName)
                    .font(.system(size: 12, weight: .semibold))

                if let plan = snapshot.planBadge {
                    Text(plan)
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(accent.opacity(0.15), in: Capsule())
                        .foregroundStyle(accent)
                }

                Spacer()

                if let credits = snapshot.creditsNote {
                    Text(credits)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                } else if let headline = snapshot.headlineRemainingPercent {
                    Text("最低余量 \(headline)%")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            switch snapshot.status {
            case .idle, .loading:
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在读取本地 \(snapshot.shortCode) 额度…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)

            case .unavailable(let message):
                statusMessageRow(icon: "minus.circle", color: .secondary, text: message)

            case .error(let message):
                statusMessageRow(icon: "exclamationmark.triangle.fill", color: .orange, text: message)

            case .ok:
                VStack(spacing: 7) {
                    ForEach(snapshot.buckets) { bucket in
                        quotaBucketRow(bucket: bucket, showGroup: hasMultipleGroups(snapshot.buckets))
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func quotaBucketRow(bucket: QuotaBucket, showGroup: Bool) -> some View {
        let pct = bucket.remainingPercent
        let barColor = quotaColor(remainingPercent: pct)
        let title = showGroup ? "\(bucket.group) · \(bucket.label)" : bucket.label
        let resetText = PulseFormatting.formatResetCountdown(to: bucket.resetAt)

        return VStack(alignment: .leading, spacing: 3.5) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                if let resetText {
                    Text("重置 \(resetText)")
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                Text(String(format: "%.0f%%", pct))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(barColor)
                    .frame(width: 34, alignment: .trailing)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(2, geo.size.width * CGFloat(pct / 100.0)))
                }
            }
            .frame(height: 4.5)
        }
    }

    private func statusMessageRow(icon: String, color: Color, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.vertical, 2)
    }

    // MARK: - Settings

    private var settingsPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("菜单栏样式")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $store.menuBarStyle) {
                    ForEach(MenuBarStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 120)
            }

            HStack {
                Text("内存显示")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $store.memoryUnit) {
                    ForEach(MemoryDisplayUnit.allCases) { unit in
                        Text(unit.displayName).tag(unit)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 120)
            }

            HStack {
                Text("额度轮询周期")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $store.quotaInterval) {
                    ForEach(QuotaRefreshInterval.allCases) { interval in
                        Text(interval.label).tag(interval)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
            }

            Toggle(isOn: Binding(
                get: { store.launchAtLogin },
                set: { store.setLaunchAtLogin($0) }
            )) {
                Text("开机自动启动")
                    .font(.system(size: 11))
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            if let err = store.launchAtLoginError {
                Text(err)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
            }
        }
        .padding(10)
        .background(cardBackground)
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            Text("左键详情 · 右键菜单")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)

            Spacer()

            Button("退出") {
                onQuit()
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
        }
        .padding(.top, 2)
    }

    // MARK: - Helpers

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
            )
    }

    private func hasMultipleGroups(_ buckets: [QuotaBucket]) -> Bool {
        Set(buckets.map(\.group)).count > 1
    }

    private func usageColor(percent: Double, warnAt: Double, critAt: Double) -> Color {
        if percent >= critAt { return .red }
        if percent >= warnAt { return .orange }
        return .primary
    }

    private func memoryColor(_ mem: MemoryMetrics) -> Color {
        switch mem.pressure {
        case .critical: return .red
        case .warning: return .orange
        case .normal: return usageColor(percent: mem.usedPercent, warnAt: 85, critAt: 94)
        }
    }

    private func pressureColor(_ pressure: MemoryPressureLevel) -> Color {
        switch pressure {
        case .normal: return .green
        case .warning: return .orange
        case .critical: return .red
        }
    }

    private func quotaColor(remainingPercent: Double) -> Color {
        if remainingPercent <= 10 { return .red }
        if remainingPercent <= 25 { return .orange }
        return .green
    }
}

// MARK: - Lightweight Sparkline

struct SparklineView: View {
    let samples: [Double]
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let points = normalizedPoints(in: geo.size)
            ZStack {
                if points.count >= 2 {
                    Path { path in
                        path.move(to: CGPoint(x: points.first!.x, y: geo.size.height))
                        for pt in points {
                            path.addLine(to: pt)
                        }
                        path.addLine(to: CGPoint(x: points.last!.x, y: geo.size.height))
                        path.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.24), tint.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    Path { path in
                        path.move(to: points[0])
                        for pt in points.dropFirst() {
                            path.addLine(to: pt)
                        }
                    }
                    .stroke(tint.opacity(0.85), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                } else {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: geo.size.height - 1))
                        path.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height - 1))
                    }
                    .stroke(Color.primary.opacity(0.1), lineWidth: 1)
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
            let x = CGFloat(idx) * step
            let y = padY + usableH * (1.0 - CGFloat(clamped))
            return CGPoint(x: x, y: y)
        }
    }
}
