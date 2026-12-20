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

    public static func agyGroupPrefix(_ group: String, _ lang: ResolvedLanguage) -> String {
        let lower = group.lowercased()
        if lower.contains("gemini") {
            return "Gemini"
        }
        if lower.contains("claude") || lower.contains("gpt") || lower.contains("3p") || lower.contains("partner") {
            return lang == .chinese ? "第三方" : "Partner"
        }
        return group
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

    public static func creditsLabel(_ credits: QuotaCredits, _ lang: ResolvedLanguage) -> String {
        switch credits {
        case .unlimited:
            return lang == .chinese ? "额外额度: 无限" : "Credits: Unlimited"
        case .balance(let bal):
            return lang == .chinese ? "额外余额: \(bal)" : "Credits: \(bal)"
        case .extraUsage(let used, let limit):
            if let used, let limit, limit > 0 {
                return lang == .chinese
                    ? String(format: "超额用量 %.0f/%.0f", used, limit)
                    : String(format: "Extra %.0f/%.0f", used, limit)
            }
            return lang == .chinese ? "已开启超额用量" : "Extra Usage On"
        }
    }

    public static func statusReason(_ reason: QuotaStatusReason, _ lang: ResolvedLanguage) -> String {
        switch reason {
        case .claudeNeedsStatusLine:
            return lang == .chinese
                ? "请在 ~/.claude/settings.json 配置 statusLine"
                : "Configure statusLine in ~/.claude/settings.json"
        case .claudeWaitingForSession:
            return lang == .chinese
                ? "等待下一次 Claude Code 对话同步额度"
                : "Waiting for next Claude Code session"
        case .claudeCacheCorrupt:
            return lang == .chinese ? "Claude 额度缓存解析失败" : "Failed to parse Claude cache"
        case .claudeNoRateLimits:
            return lang == .chinese ? "当前会话暂无额度字段" : "No rate limits in session yet"
        case .agyParseFailed:
            return lang == .chinese ? "未能解析 agy 额度字段" : "Unable to parse agy usage"
        case .agyNoActiveGroups:
            return lang == .chinese ? "暂无可用额度分组" : "No active quota groups"
        case .agyNotSignedIn:
            return lang == .chinese
                ? "请先在终端运行 agy login（CLI 与桌面版登录态独立）"
                : "Run agy login in Terminal (CLI sign-in is separate from desktop app)"
        case .agyUnsupportedVersion:
            return lang == .chinese
                ? "agy 版本过旧，请升级至 v1.5.22+（运行 agy update）"
                : "agy CLI is too old — update to v1.5.22+ (run agy update)"
        case .codexEmptyResponse:
            return lang == .chinese ? "Codex 返回结果为空" : "Empty response from Codex"
        case .codexNotSignedIn:
            return lang == .chinese ? "未登录或无限额数据" : "Not signed in or no quota data"
        case .cliTimedOut(let tool):
            return lang == .chinese ? "\(tool) 查询超时" : "\(tool) timed out"
        case .cliNotFound(let tool):
            return lang == .chinese ? "\(tool) 未安装" : "\(tool) not installed"
        case .cliFailed(let tool, let code):
            return lang == .chinese ? "\(tool) 返回错误码 \(code)" : "\(tool) exited with code \(code)"
        case .cliLaunchFailed(let tool):
            return lang == .chinese ? "无法启动 \(tool)" : "Unable to launch \(tool)"
        case .cliOutputLimitExceeded(let tool):
            return lang == .chinese ? "\(tool) 输出超出限制" : "\(tool) output exceeded limit"
        case .cliIncompleteOutput(let tool):
            return lang == .chinese ? "\(tool) 响应不完整" : "\(tool) returned incomplete output"
        case .cliBrokenPipe(let tool):
            return lang == .chinese ? "\(tool) 管道意外断开" : "\(tool) pipe closed unexpectedly"
        case .rpcInitFailed(let code):
            if let code {
                return lang == .chinese ? "Codex 初始化失败 (\(code))" : "Codex init failed (\(code))"
            }
            return lang == .chinese ? "Codex 初始化失败" : "Codex init failed"
        case .rpcError(let code):
            if let code {
                return lang == .chinese ? "Codex RPC 错误 (\(code))" : "Codex RPC error (\(code))"
            }
            return lang == .chinese ? "Codex RPC 错误" : "Codex RPC error"
        case .cancelled:
            return lang == .chinese ? "已取消" : "Cancelled"
        }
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

    // MARK: - Right-Click Menu & Appearance

    public static func settingsMenuTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "设置…" : "Settings…"
    }

    public static func settingsTooltip(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "设置" : "Settings"
    }

    public static func settingsWindowTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "QuotaPulse 设置" : "QuotaPulse Settings"
    }

    public static func appearanceTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "外观主题" : "Appearance"
    }

    public static func appearanceOption(_ appearance: AppAppearance, _ lang: ResolvedLanguage) -> String {
        switch (appearance, lang) {
        case (.system, .chinese): return "跟随系统"
        case (.light, .chinese): return "浅色"
        case (.dark, .chinese): return "深色"
        case (.system, .english): return "System"
        case (.light, .english): return "Light"
        case (.dark, .english): return "Dark"
        }
    }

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

    public static func launchAtLoginApprovalTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "开机自启（需系统设置批准）" : "Launch at Login (Approval Required)"
    }

    public static func launchAtLoginErrorAlertTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "无法切换开机自启" : "Unable to Update Launch at Login"
    }

    public static func launchAtLoginErrorAlertBody(_ lang: ResolvedLanguage) -> String {
        lang == .chinese
            ? "请确保 QuotaPulse 位于 /Applications 目录，或在「系统设置 → 通用 → 登录项」中管理自启动状态。"
            : "Make sure QuotaPulse is in /Applications, or manage its login status in System Settings → General → Login Items."
    }

    public static func openLoginItemsTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "打开登录项设置" : "Open Login Items"
    }

    public static func okButtonTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "好" : "OK"
    }

    public static func quitTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "退出" : "Quit"
    }

    // MARK: - Settings Window

    public static func settingsSectionGeneral(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "常规" : "General"
    }

    public static func settingsSectionMenuBar(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "菜单栏" : "Menu Bar"
    }

    public static func settingsSectionPolling(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "额度查询与刷新" : "Quota Polling"
    }

    public static func launchAtLoginSubtitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "登录 macOS 时自动在菜单栏启动" : "Start automatically in the menu bar at login"
    }

    public static func launchAtLoginEnabledBadge(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "已开启" : "Enabled"
    }

    public static func launchAtLoginApprovalBadge(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "需系统批准" : "Approval Required"
    }

    public static func menuBarStyleSubtitle(_ style: MenuBarStyle, _ lang: ResolvedLanguage) -> String {
        switch (style, lang) {
        case (.icon, .chinese):
            return "极简圆环图标，告警时圆点自动变色"
        case (.stacked, .chinese):
            return "双行紧凑显示 CPU、内存与 AI 额度"
        case (.standard, .chinese):
            return "单行完整显示 CPU、内存与各服务余量"
        case (.compact, .chinese):
            return "超紧凑单行缩略数值，节省菜单栏空间"
        case (.icon, .english):
            return "Minimalist ring icon; pulse dot tints on alerts"
        case (.stacked, .english):
            return "Two-row readout of CPU, memory & AI quotas"
        case (.standard, .english):
            return "Full single-line CPU, memory & provider quotas"
        case (.compact, .english):
            return "Ultra-compact abbreviated values to save space"
        }
    }

    public static func memoryUnitTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "内存显示单位" : "Memory Display Unit"
    }

    public static func refreshIntervalSettingsTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "自动刷新频率" : "Refresh Interval"
    }

    public static func refreshIntervalShort(_ interval: QuotaRefreshInterval, _ lang: ResolvedLanguage) -> String {
        let mins = interval.rawValue / 60
        return lang == .chinese ? "\(mins) 分钟" : "\(mins) min"
    }

    public static func providersTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "AI 数据源状态" : "Providers"
    }

    public static func providerStatusConnected(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "已连接" : "Connected"
    }

    public static func providerStatusSetup(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "待配置" : "Setup"
    }

    public static func providerStatusNotInstalled(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "未安装" : "Not Installed"
    }

    public static func providerStatusError(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "异常" : "Error"
    }

    public static func providerStatusSyncing(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "读取中" : "Syncing"
    }

    public static func providerStatusIdle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "等待中" : "Idle"
    }

    public static func refreshNowTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "立即刷新" : "Refresh Now"
    }

    public static func refreshingTitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "刷新中…" : "Refreshing…"
    }

    public static func lastUpdatedLabel(_ age: String, _ lang: ResolvedLanguage) -> String {
        lang == .chinese ? "上次更新：\(age)" : "Last updated: \(age)"
    }

    public static func aboutSubtitle(_ lang: ResolvedLanguage) -> String {
        lang == .chinese
            ? "MIT 开源协议 · 零第三方依赖 · Apple Silicon"
            : "MIT License · Zero Dependencies · Apple Silicon"
    }
}
