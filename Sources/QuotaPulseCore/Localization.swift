import Foundation

/// User-facing language preference: follows macOS system language by default,
/// with instant manual override to English or Simplified Chinese.
public enum AppLanguage: String, CaseIterable, Sendable, Identifiable {
    case system
    case english = "en"
    case chinese = "zh-Hans"

    public var id: String { rawValue }

    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        switch self {
        case .english:
            return .english
        case .chinese:
            return .chinese
        case .system:
            let first = preferredLanguages.first?.lowercased() ?? "en"
            return first.hasPrefix("zh") ? .chinese : .english
        }
    }
}

public enum ResolvedLanguage: String, Sendable, Equatable {
    case english = "en"
    case chinese = "zh-Hans"

    public static func currentSystem(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        AppLanguage.system.resolved(preferredLanguages: preferredLanguages)
    }
}

/// Centralized, zero-dependency bilingual strings (English & Simplified Chinese).
public enum L10n {
    // MARK: - Ring Labels & Subtitles

    public static func cpuTitle(_ lang: ResolvedLanguage) -> String { "CPU" }

    public static func memoryTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "内存" : "Mem"
    }

    public static func cores(_ count: Int, _ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "\(count)核" : "\(count)C"
    }

    public static func shortWindow(_ key: String, _ lang: ResolvedLanguage) -> String {
        switch key.lowercased() {
        case "5h", "5hr", "five hour":
            return "5h"
        case "daily", "1d", "24h":
            return lang == .chinese ? "日" : "1d"
        case "weekly", "7d", "week":
            return lang == .chinese ? "周" : "7d"
        default:
            return key
        }
    }

    public static func statusLoading(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "读取中" : "Syncing"
    }

    public static func statusSetup(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "待配置" : "Setup"
    }

    public static func statusError(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "异常" : "Error"
    }

    public static func statusFull(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "满额" : "Full"
    }

    public static func resetSoon(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "即将重置" : "Soon"
    }

    // MARK: - Detail Drawer

    public static func cpuUserSys(user: Double, sys: Double, _ lang: ResolvedLanguage) -> String {
        if lang == .chinese {
            return String(format: "用户 %.0f%% · 系统 %.0f%%", user, sys)
        }
        return String(format: "User %.0f%% · Sys %.0f%%", user, sys)
    }

    public static func cpuLoad(avg1m: Double, avg5m: Double, _ lang: ResolvedLanguage) -> String {
        if lang == .chinese {
            return String(format: "负载 %.2f / %.2f", avg1m, avg5m)
        }
        return String(format: "Load %.2f / %.2f", avg1m, avg5m)
    }

    public static func memoryBreakdown(app: String, wired: String, compressed: String, _ lang: ResolvedLanguage) -> String {
        if lang == .chinese {
            return "App \(app) · 联动 \(wired) · 压缩 \(compressed)"
        }
        return "App \(app) · Wired \(wired) · Comp \(compressed)"
    }

    public static func resetPrefix(_ countdown: String, _ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "重置 \(countdown)" : "Resets \(countdown)"
    }

    public static func loadingProvider(_ shortCode: String, _ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "正在读取本地 \(shortCode) 额度…" : "Fetching local \(shortCode) quota…"
    }

    public static func pressureLabel(_ pressure: MemoryPressureLevel, _ lang: ResolvedLanguage) -> String {
        switch (pressure, lang) {
        case (.normal, .chinese): return "正常"
        case (.warning, .chinese): return "偏高"
        case (.critical, .chinese): return "紧张"
        case (.normal, .english): return "Normal"
        case (.warning, .english): return "Elevated"
        case (.critical, .english): return "Critical"
        }
    }

    // MARK: - Relative Age

    public static func neverUpdated(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "尚未更新" : "Not updated"
    }

    public static func justNow(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "刚刚" : "Just now"
    }

    public static func secondsAgo(_ s: Int, _ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "\(s)s 前" : "\(s)s ago"
    }

    public static func minutesAgo(_ m: Int, _ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "\(m)m 前" : "\(m)m ago"
    }

    public static func hoursAgo(_ h: Int, _ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "\(h)h 前" : "\(h)h ago"
    }

    // MARK: - Right-Click Menu

    public static func menuBarStyleTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "菜单栏样式" : "Menu Bar Style"
    }

    public static func menuBarStyleOption(_ style: MenuBarStyle, _ lang: ResolvedLanguage) -> String {
        switch (style, lang) {
        case (.icon, .chinese): return "仅图标"
        case (.stacked, .chinese): return "双行数值"
        case (.standard, .chinese): return "标准单行"
        case (.compact, .chinese): return "紧凑单行"
        case (.icon, .english): return "Icon Only"
        case (.stacked, .english): return "Stacked"
        case (.standard, .english): return "Standard"
        case (.compact, .english): return "Compact"
        }
    }

    public static func toggleMemoryUnitTitle(current: MemoryDisplayUnit, _ lang: ResolvedLanguage) -> String {
        switch (current, lang) {
        case (.percent, .chinese): return "内存改为显示 GB"
        case (.gigabytes, .chinese): return "内存改为显示百分比"
        case (.percent, .english): return "Show Memory in GB"
        case (.gigabytes, .english): return "Show Memory in %"
        }
    }

    public static func refreshIntervalTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "后台刷新周期" : "Background Refresh"
    }

    public static func refreshIntervalOption(_ interval: QuotaRefreshInterval, _ lang: ResolvedLanguage) -> String {
        let mins = interval.rawValue / 60
        return lang == .chinese ? "每 \(mins) 分钟" : "Every \(mins) min"
    }

    public static func languageMenuTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "语言" : "Language"
    }

    public static func languageOption(_ option: AppLanguage, _ lang: ResolvedLanguage) -> String {
        switch option {
        case .system:
            return lang == .chinese ? "跟随系统" : "Follow System"
        case .english:
            return "English"
        case .chinese:
            return "简体中文"
        }
    }

    public static func launchAtLoginTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "开机自动启动" : "Launch at Login"
    }

    public static func quitTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "退出" : "Quit"
    }

    // MARK: - Provider & CLI Messages

    public static func claudeSetupHint(_ lang: ResolvedLanguage) -> String {
        lang == .chinese
            ? "请在 ~/.claude/settings.json 配置 statusLine"
            : "Configure statusLine in ~/.claude/settings.json"
    }

    public static func claudeWaitingSession(_ lang: ResolvedLanguage) -> String {
        lang == .chinese
            ? "等待下一次 Claude Code 对话同步额度"
            : "Waiting for next Claude Code session"
    }

    public static func claudeParseError(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "额度缓存解析失败" : "Failed to parse Claude cache"
    }

    public static func claudeNoRateLimits(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "当前会话暂无额度字段" : "No rate limits in session yet"
    }

    public static func agyParseError(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "未能解析 agy 额度字段" : "Unable to parse agy usage"
    }

    public static func agyNoGroups(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "暂无可用额度分组" : "No active quota groups"
    }

    public static func codexEmptyResult(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "Codex 返回结果为空" : "Empty response from Codex"
    }

    public static func codexUnavailable(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "未登录或无限额数据" : "Not signed in or no quota data"
    }

    public static func cliTimeout(_ tool: String, _ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "\(tool) 查询超时" : "\(tool) timed out"
    }

    public static func cliNotFound(_ tool: String, _ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "\(tool) 未安装" : "\(tool) not installed"
    }

    public static func cliNonZero(_ tool: String, code: Int32, detail: String, _ lang: ResolvedLanguage) -> String {
        if detail.isEmpty {
            return lang == .chinese ? "\(tool) 返回错误码 \(code)" : "\(tool) exited with code \(code)"
        }
        return lang == .chinese ? "\(tool) 失败 (\(code)): \(detail)" : "\(tool) failed (\(code)): \(detail)"
    }

    public static func cliLaunchFailed(_ tool: String, reason: String, _ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "无法启动 \(tool): \(reason)" : "Unable to launch \(tool): \(reason)"
    }
}
