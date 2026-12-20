import Foundation

public enum PulseFormatting {
    /// Formats bytes as gigabytes with 1 decimal place (e.g. "18.4 GB").
    public static func formatGB(_ bytes: UInt64, compact: Bool = false) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        if compact {
            return String(format: "%.1fG", gb)
        }
        return String(format: "%.1f GB", gb)
    }

    /// Compact "used/totalG" ratio for tight tiles (e.g. "12.5/16G"), omitting ".0" on whole totals.
    public static func formatMemoryRatio(usedBytes: UInt64, totalBytes: UInt64) -> String {
        let usedGB = Double(usedBytes) / 1_073_741_824.0
        let totalGB = Double(totalBytes) / 1_073_741_824.0
        let totalStr: String
        if abs(totalGB - totalGB.rounded()) < 0.05 {
            totalStr = "\(Int(totalGB.rounded()))G"
        } else {
            totalStr = String(format: "%.1fG", totalGB)
        }
        return String(format: "%.1f/%@", usedGB, totalStr)
    }

    /// Formats a future reset timestamp as a concise relative countdown (e.g. "2h 54m", "4d 18h").
    public static func formatResetCountdown(
        to date: Date?,
        from now: Date = Date(),
        language: ResolvedLanguage = .currentSystem()
    ) -> String? {
        guard let date else { return nil }
        let delta = Int(date.timeIntervalSince(now))
        if delta <= 0 {
            return L10n.resetSoon(language)
        }
        if delta < 60 {
            return "<1m"
        }
        let minutes = delta / 60
        let hours = minutes / 60
        let days = hours / 24

        if days > 0 {
            let remHours = hours % 24
            return remHours > 0 ? "\(days)d \(remHours)h" : "\(days)d"
        }
        if hours > 0 {
            let remMinutes = minutes % 60
            return remMinutes > 0 ? "\(hours)h \(remMinutes)m" : "\(hours)h"
        }
        return "\(minutes)m"
    }

    /// Formats elapsed time since last update.
    public static func formatAge(
        since date: Date?,
        now: Date = Date(),
        language: ResolvedLanguage = .currentSystem()
    ) -> String {
        guard let date, date != .distantPast else { return L10n.neverUpdated(language) }
        let delta = max(0, Int(now.timeIntervalSince(date)))
        if delta < 5 { return L10n.justNow(language) }
        if delta < 60 { return L10n.secondsAgo(delta, language) }
        let mins = delta / 60
        if mins < 60 { return L10n.minutesAgo(mins, language) }
        return L10n.hoursAgo(mins / 60, language)
    }

    /// Plain-text summary string used for tooltips, diagnostics, and accessibility labels.
    public static func menuBarSummaryText(
        system: SystemSnapshot,
        providers: [ProviderQuotaSnapshot],
        style: MenuBarStyle,
        memoryUnit: MemoryDisplayUnit,
        language: ResolvedLanguage = .currentSystem()
    ) -> String {
        let cpuText = "\(Int(system.cpu.totalPercent.rounded()))%"
        let memText: String
        switch memoryUnit {
        case .percent:
            memText = "\(Int(system.memory.usedPercent.rounded()))%"
        case .gigabytes:
            memText = formatGB(system.memory.usedBytes, compact: true)
        }

        let visible = providers.filter(\.isVisibleInUI)
        let providerParts: [String] = visible.map { p in
            let val = p.headlineRemainingPercent.map { "\($0)%" } ?? "--"
            switch style {
            case .compact:
                let initial = p.shortCode == "CDX" ? "X" : String(p.shortCode.prefix(1))
                return "\(initial) \(val)"
            default:
                return "\(p.shortCode) \(val)"
            }
        }

        switch style {
        case .icon:
            let base = ["CPU \(cpuText)", "\(L10n.memoryTitle(language)) \(memText)"] + providerParts
            return base.joined(separator: " · ")
        case .stacked:
            let right = providerParts.joined(separator: " ")
            return right.isEmpty ? "CPU \(cpuText) / MEM \(memText)" : "CPU \(cpuText) / MEM \(memText) | \(right)"
        case .standard:
            let base = ["CPU \(cpuText)", "MEM \(memText)"] + providerParts
            return base.joined(separator: "  ")
        case .compact:
            let base = ["C \(cpuText)", "M \(memText)"] + providerParts
            return base.joined(separator: " · ")
        }
    }
}
