import Foundation

public enum PulseFormatting {
    private static let maxRepresentableDeltaSeconds: Double = 365.0 * 100.0 * 86_400.0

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
    /// Guards against non-finite or out-of-range dates so `Double` -> `Int` conversion can never trap.
    public static func formatResetCountdown(
        to date: Date?,
        from now: Date = Date(),
        language: ResolvedLanguage = .currentSystem()
    ) -> String? {
        guard let date, TimestampGuard.validatedDate(date) != nil else { return nil }
        let rawDelta = date.timeIntervalSince(now)
        guard rawDelta.isFinite, rawDelta <= maxRepresentableDeltaSeconds else { return nil }
        if rawDelta <= 0 {
            return L10n.resetSoon(language)
        }
        let delta = Int(rawDelta)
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

    /// Formats elapsed time since last update safely without integer overflow traps.
    public static func formatAge(
        since date: Date?,
        now: Date = Date(),
        language: ResolvedLanguage = .currentSystem()
    ) -> String {
        guard let date, date != .distantPast else { return L10n.neverUpdated(language) }
        let rawDelta = now.timeIntervalSince(date)
        guard rawDelta.isFinite else { return L10n.neverUpdated(language) }
        if rawDelta < 5 { return L10n.justNow(language) }
        let clamped = min(rawDelta, maxRepresentableDeltaSeconds)
        let delta = Int(clamped)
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
        language: ResolvedLanguage = .currentSystem(),
        asOf now: Date = Date()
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
        let providerParts: [String] = visible.flatMap { p -> [String] in
            if style == .icon, p.shortCode == "AGY", p.status == .ok {
                let active = p.activeBuckets(asOf: now)
                var groupOrder: [String] = []
                for b in active where !groupOrder.contains(b.group) {
                    groupOrder.append(b.group)
                }
                if groupOrder.count > 1 {
                    return groupOrder.compactMap { grp in
                        guard let minPct = active.filter({ $0.group == grp }).map(\.remainingPercent).min() else {
                            return nil
                        }
                        return "\(L10n.agyGroupPrefix(grp, language)) \(Int(minPct.rounded()))%"
                    }
                }
            }
            let val = p.headlineRemainingPercent(asOf: now).map { "\($0)%" } ?? "--"
            switch style {
            case .compact:
                let initial = p.shortCode == "CDX" ? "X" : String(p.shortCode.prefix(1))
                return ["\(initial) \(val)"]
            default:
                return ["\(p.shortCode) \(val)"]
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
