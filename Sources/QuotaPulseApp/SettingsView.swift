import AppKit
import QuotaPulseCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    static let preferredWidth: CGFloat = 516

    @ObservedObject var store: MonitorStore
    var versionOverride: String? = nil
    var onQuit: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var showLaunchAtLoginError = false

    private var lang: ResolvedLanguage {
        store.resolvedLanguage
    }

    private var appVersion: String? {
        if let versionOverride, !versionOverride.isEmpty {
            return versionOverride
        }
        if let bundleVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           !bundleVersion.isEmpty {
            return bundleVersion
        }
        return nil
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { store.launchAtLoginStatus == .enabled || store.launchAtLoginStatus == .requiresApproval },
            set: { enabled in
                let ok = store.setLaunchAtLogin(enabled)
                withAnimation(.easeInOut(duration: 0.16)) {
                    showLaunchAtLoginError = !ok
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            generalSection
            menuBarSection
            pollingSection
            aboutFooter
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(width: Self.preferredWidth, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(windowCanvasColor)
        .onChange(of: store.launchAtLoginStatus) { _, newStatus in
            if newStatus == .enabled || newStatus == .notRegistered {
                showLaunchAtLoginError = false
            }
        }
    }

    // MARK: - Section 1: General

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            sectionHeader(L10n.settingsSectionGeneral(lang))

            groupedCard {
                VStack(spacing: 0) {
                    // Launch at Login
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            iconBadge("power", tint: Color(nsColor: .systemBlue))

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(L10n.launchAtLoginTitle(lang))
                                        .font(.system(size: 13))
                                        .foregroundStyle(.primary)

                                    if store.launchAtLoginStatus == .enabled {
                                        statusPill(
                                            text: L10n.launchAtLoginEnabledBadge(lang),
                                            tint: .green
                                        )
                                    } else if store.launchAtLoginStatus == .requiresApproval {
                                        statusPill(
                                            text: L10n.launchAtLoginApprovalBadge(lang),
                                            tint: .orange
                                        )
                                    }
                                }

                                Text(L10n.launchAtLoginSubtitle(lang))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 10)

                            Toggle("", isOn: launchAtLoginBinding)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .accessibilityLabel(L10n.launchAtLoginTitle(lang))
                        }

                        if store.launchAtLoginStatus == .requiresApproval || showLaunchAtLoginError {
                            loginItemsNoticeBanner
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    insetDivider

                    // Language
                    HStack(spacing: 10) {
                        iconBadge("globe", tint: Color(nsColor: .systemIndigo))

                        Text(L10n.languageMenuTitle(lang))
                            .font(.system(size: 13))
                            .foregroundStyle(.primary)

                        Spacer(minLength: 10)

                        Picker("", selection: $store.appLanguage) {
                            ForEach(AppLanguage.allCases) { option in
                                Text(L10n.languageOption(option, lang)).tag(option)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 142, alignment: .trailing)
                        .accessibilityLabel(L10n.languageMenuTitle(lang))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)

                    insetDivider

                    // Appearance
                    HStack(spacing: 10) {
                        iconBadge("circle.lefthalf.filled", tint: Color(nsColor: .systemPurple))

                        Text(L10n.appearanceTitle(lang))
                            .font(.system(size: 13))
                            .foregroundStyle(.primary)

                        Spacer(minLength: 10)

                        Picker("", selection: $store.appAppearance) {
                            ForEach(AppAppearance.allCases) { option in
                                Text(L10n.appearanceOption(option, lang)).tag(option)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 214)
                        .accessibilityLabel(L10n.appearanceTitle(lang))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
            }
        }
    }

    private var loginItemsNoticeBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(semanticTextColor(.orange))

            Text(L10n.launchAtLoginErrorAlertBody(lang))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 6)

            Button(L10n.openLoginItemsTitle(lang)) {
                SMAppService.openSystemSettingsLoginItems()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(nsColor: .systemOrange).opacity(colorScheme == .dark ? 0.13 : 0.09))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            Color(nsColor: .systemOrange).opacity(colorScheme == .dark ? 0.28 : 0.24),
                            lineWidth: 0.75
                        )
                )
        )
    }

    // MARK: - Section 2: Menu Bar

    private var menuBarSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            sectionHeader(L10n.settingsSectionMenuBar(lang))

            groupedCard {
                VStack(spacing: 0) {
                    // Menu Bar Style
                    HStack(spacing: 10) {
                        iconBadge("menubar.rectangle", tint: Color(nsColor: .systemTeal))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.menuBarStyleTitle(lang))
                                .font(.system(size: 13))
                                .foregroundStyle(.primary)

                            Text(L10n.menuBarStyleSubtitle(store.menuBarStyle, lang))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 8)

                        Picker("", selection: $store.menuBarStyle) {
                            ForEach(MenuBarStyle.allCases) { style in
                                Text(L10n.menuBarStyleOption(style, lang)).tag(style)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 142, alignment: .trailing)
                        .accessibilityLabel(L10n.menuBarStyleTitle(lang))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    insetDivider

                    // Memory Display Unit
                    HStack(spacing: 10) {
                        iconBadge("memorychip", tint: Color(nsColor: .systemCyan))

                        Text(L10n.memoryUnitTitle(lang))
                            .font(.system(size: 13))
                            .foregroundStyle(.primary)

                        Spacer(minLength: 10)

                        Picker("", selection: $store.memoryUnit) {
                            ForEach(MemoryDisplayUnit.allCases) { unit in
                                Text(unit.displayName).tag(unit)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 116)
                        .accessibilityLabel(L10n.memoryUnitTitle(lang))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
            }
        }
    }

    // MARK: - Section 3: Quota Polling & Providers

    private var pollingSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            sectionHeader(L10n.settingsSectionPolling(lang))

            groupedCard {
                VStack(spacing: 0) {
                    // Refresh Interval
                    HStack(spacing: 10) {
                        iconBadge("clock.arrow.circlepath", tint: Color(nsColor: .systemOrange))

                        Text(L10n.refreshIntervalSettingsTitle(lang))
                            .font(.system(size: 13))
                            .foregroundStyle(.primary)

                        Spacer(minLength: 10)

                        Picker("", selection: $store.quotaInterval) {
                            ForEach(QuotaRefreshInterval.allCases) { interval in
                                Text(L10n.refreshIntervalShort(interval, lang)).tag(interval)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 244)
                        .accessibilityLabel(L10n.refreshIntervalSettingsTitle(lang))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)

                    fullDivider

                    // Providers Sub-Header & Compact List
                    VStack(alignment: .leading, spacing: 0) {
                        Text(L10n.providersTitle(lang))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 14)
                            .padding(.top, 9)
                            .padding(.bottom, 5)

                        providerRow(snapshot: store.agy, cliCommand: "agy")
                        providerDivider
                        providerRow(snapshot: store.codex, cliCommand: "codex")
                        providerDivider
                        providerRow(snapshot: store.claude, cliCommand: "claude")
                    }
                    .padding(.bottom, 4)

                    fullDivider

                    // Last updated + Refresh Now
                    HStack(spacing: 8) {
                        TimelineView(.periodic(from: .now, by: 15)) { context in
                            HStack(spacing: 5) {
                                Image(systemName: "clock")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)

                                Text(
                                    L10n.lastUpdatedLabel(
                                        PulseFormatting.formatAge(
                                            since: store.lastQuotaUpdate,
                                            now: context.date,
                                            language: lang
                                        ),
                                        lang
                                    )
                                )
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.secondary)
                            }
                        }

                        Spacer(minLength: 8)

                        Button {
                            store.refreshQuotasNow()
                        } label: {
                            HStack(spacing: 5) {
                                if store.isRefreshingQuotas {
                                    ProgressView()
                                        .controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 10.5, weight: .medium))
                                }
                                Text(store.isRefreshingQuotas ? L10n.refreshingTitle(lang) : L10n.refreshNowTitle(lang))
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(store.isRefreshingQuotas)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
            }
        }
    }

    private func providerRow(snapshot: ProviderQuotaSnapshot, cliCommand: String) -> some View {
        let info = providerStatusPresentation(snapshot.status)

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Circle()
                    .fill(info.dotColor)
                    .frame(width: 7, height: 7)

                Text(snapshot.providerName)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)

                Text(cliCommand)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(subtleTagBackground)
                    )

                if snapshot.status == .ok, let plan = snapshot.planBadge, !plan.isEmpty {
                    Text(plan)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(semanticTextColor(.blue))
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule()
                                .fill(Color(nsColor: .systemBlue).opacity(colorScheme == .dark ? 0.18 : 0.11))
                        )
                }

                Spacer(minLength: 8)

                statusPill(text: info.label, tint: info.tone)
            }

            if let hint = info.hint {
                Text(hint)
                    .font(.system(size: 10.5))
                    .foregroundStyle(info.isError ? semanticTextColor(.red) : .secondary)
                    .padding(.leading, 15)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    // MARK: - Section 4: About Footer

    private var aboutFooter: some View {
        HStack(spacing: 11) {
            BrandAppIconView(size: 32)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("QuotaPulse")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)

                    if let version = appVersion {
                        Text("v\(version)")
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1)
                            .background(
                                Capsule()
                                    .fill(subtleTagBackground)
                            )
                    }
                }

                Text(L10n.aboutSubtitle(lang))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button(L10n.quitTitle(lang)) {
                onQuit?()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }

    // MARK: - Reusable Apple Settings Chrome

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(
                colorScheme == .dark
                    ? Color.white.opacity(0.60)
                    : Color.black.opacity(0.56)
            )
            .padding(.leading, 6)
    }

    private func groupedCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                shape
                    .fill(
                        colorScheme == .dark
                            ? Color.white.opacity(0.055)
                            : Color.white.opacity(0.88)
                    )
                    .shadow(
                        color: colorScheme == .dark ? .clear : Color.black.opacity(0.04),
                        radius: 2,
                        x: 0,
                        y: 0.75
                    )
            )
            .overlay(
                shape.strokeBorder(
                    colorScheme == .dark
                        ? Color.white.opacity(0.095)
                        : Color.black.opacity(0.085),
                    lineWidth: 0.75
                )
            )
    }

    private func iconBadge(_ systemName: String, tint: Color) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(tint.opacity(colorScheme == .dark ? 0.20 : 0.12))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        tint.opacity(colorScheme == .dark ? 0.25 : 0.16),
                        lineWidth: 0.5
                    )
            )
            .frame(width: 24, height: 24)
            .overlay(
                Image(systemName: systemName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
            )
    }

    private enum SemanticTone {
        case green
        case orange
        case red
        case blue
        case muted
    }

    private struct ProviderPresentation {
        let dotColor: Color
        let label: String
        let tone: SemanticTone
        let hint: String?
        let isError: Bool
    }

    private func providerStatusPresentation(_ status: QuotaProviderStatus) -> ProviderPresentation {
        switch status {
        case .ok:
            return ProviderPresentation(
                dotColor: Color(nsColor: .systemGreen),
                label: L10n.providerStatusConnected(lang),
                tone: .green,
                hint: nil,
                isError: false
            )
        case .loading:
            return ProviderPresentation(
                dotColor: Color(nsColor: .systemBlue),
                label: L10n.providerStatusSyncing(lang),
                tone: .blue,
                hint: nil,
                isError: false
            )
        case .idle:
            return ProviderPresentation(
                dotColor: Color.secondary.opacity(0.5),
                label: L10n.providerStatusIdle(lang),
                tone: .muted,
                hint: nil,
                isError: false
            )
        case .unavailable(let reason):
            return ProviderPresentation(
                dotColor: Color(nsColor: .systemOrange),
                label: L10n.providerStatusSetup(lang),
                tone: .orange,
                hint: L10n.statusReason(reason, lang),
                isError: false
            )
        case .notInstalled:
            return ProviderPresentation(
                dotColor: Color.secondary.opacity(colorScheme == .dark ? 0.42 : 0.38),
                label: L10n.providerStatusNotInstalled(lang),
                tone: .muted,
                hint: nil,
                isError: false
            )
        case .error(let reason):
            return ProviderPresentation(
                dotColor: Color(nsColor: .systemRed),
                label: L10n.providerStatusError(lang),
                tone: .red,
                hint: L10n.statusReason(reason, lang),
                isError: true
            )
        }
    }

    private func statusPill(text: String, tint: SemanticTone) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(semanticTextColor(tint))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(semanticPillFill(tint))
            )
    }

    private func semanticTextColor(_ tone: SemanticTone) -> Color {
        switch tone {
        case .green:
            return colorScheme == .dark
                ? Color(nsColor: .systemGreen)
                : Color(red: 0.08, green: 0.50, blue: 0.22)
        case .orange:
            return colorScheme == .dark
                ? Color(nsColor: .systemOrange)
                : Color(red: 0.74, green: 0.39, blue: 0.0)
        case .red:
            return colorScheme == .dark
                ? Color(nsColor: .systemRed)
                : Color(red: 0.78, green: 0.14, blue: 0.16)
        case .blue:
            return colorScheme == .dark
                ? Color(nsColor: .systemBlue)
                : Color(red: 0.0, green: 0.40, blue: 0.84)
        case .muted:
            return .secondary
        }
    }

    private func semanticPillFill(_ tone: SemanticTone) -> Color {
        switch tone {
        case .green:
            return Color(nsColor: .systemGreen).opacity(colorScheme == .dark ? 0.16 : 0.12)
        case .orange:
            return Color(nsColor: .systemOrange).opacity(colorScheme == .dark ? 0.16 : 0.12)
        case .red:
            return Color(nsColor: .systemRed).opacity(colorScheme == .dark ? 0.16 : 0.11)
        case .blue:
            return Color(nsColor: .systemBlue).opacity(colorScheme == .dark ? 0.16 : 0.11)
        case .muted:
            return subtleTagBackground
        }
    }

    private var windowCanvasColor: Color {
        Color(nsColor: .windowBackgroundColor)
    }

    private var subtleTagBackground: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.085)
            : Color.black.opacity(0.055)
    }

    private var dividerColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.085)
            : Color.black.opacity(0.075)
    }

    private var insetDivider: some View {
        Rectangle()
            .fill(dividerColor)
            .frame(height: 0.5)
            .padding(.leading, 48)
    }

    private var providerDivider: some View {
        Rectangle()
            .fill(dividerColor)
            .frame(height: 0.5)
            .padding(.leading, 29)
            .padding(.trailing, 14)
    }

    private var fullDivider: some View {
        Rectangle()
            .fill(dividerColor)
            .frame(height: 0.5)
    }
}

// MARK: - Crisp Vector Brand App Icon (Matches AppIcon.icns)

private struct BrandAppIconView: View {
    let size: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let cornerRadius = size * 0.225
        let ringSize = size * 0.58
        let ringRadius = ringSize * 0.5
        let strokeWidth = max(2.2, size * 0.095)
        let dotSize = strokeWidth * 1.25
        let angle = -45.0 * Double.pi / 180.0

        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.15, green: 0.17, blue: 0.22),
                            Color(red: 0.06, green: 0.07, blue: 0.10)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            Circle()
                .stroke(Color.white.opacity(0.10), lineWidth: strokeWidth)
                .frame(width: ringSize, height: ringSize)

            Circle()
                .trim(from: 0, to: 275.0 / 360.0)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color(red: 0.25, green: 0.65, blue: 1.0),
                            Color(red: 0.19, green: 0.86, blue: 0.50)
                        ],
                        startPoint: .bottomLeading,
                        endPoint: .topTrailing
                    ),
                    style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-2.5))
                .frame(width: ringSize, height: ringSize)

            Circle()
                .fill(Color(red: 0.24, green: 0.90, blue: 0.54))
                .frame(width: dotSize, height: dotSize)
                .shadow(color: Color(red: 0.20, green: 0.90, blue: 0.55).opacity(0.7), radius: 2)
                .offset(
                    x: CGFloat(cos(angle)) * ringRadius,
                    y: CGFloat(sin(angle)) * ringRadius
                )
        }
        .frame(width: size, height: size)
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6)
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.38 : 0.18),
            radius: 3,
            x: 0,
            y: 1.5
        )
    }
}
