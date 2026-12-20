import Foundation
import QuotaPulseCore
import ServiceManagement
import SwiftUI

@MainActor
final class MonitorStore: ObservableObject {
    @Published private(set) var system: SystemSnapshot = .empty
    @Published private(set) var agy: ProviderQuotaSnapshot = .initial(name: "Antigravity", shortCode: "AGY")
    @Published private(set) var codex: ProviderQuotaSnapshot = .initial(name: "Codex", shortCode: "CDX")
    @Published private(set) var claude: ProviderQuotaSnapshot = ProviderQuotaSnapshot(
        providerName: "Claude Code",
        shortCode: "CLD",
        status: .notInstalled
    )
    @Published private(set) var isRefreshingQuotas: Bool = false
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var memoryHistory: [Double] = []
    @Published var launchAtLogin: Bool = false
    @Published var launchAtLoginError: String?

    @Published var menuBarStyle: MenuBarStyle {
        didSet {
            if persistPreferences {
                UserDefaults.standard.set(menuBarStyle.rawValue, forKey: Keys.menuBarStyle)
            }
            rescheduleSystemTimer()
            notifyStatusBar()
        }
    }

    @Published var memoryUnit: MemoryDisplayUnit {
        didSet {
            if persistPreferences {
                UserDefaults.standard.set(memoryUnit.rawValue, forKey: Keys.memoryUnit)
            }
            notifyStatusBar()
        }
    }

    @Published var quotaInterval: QuotaRefreshInterval {
        didSet {
            if persistPreferences {
                UserDefaults.standard.set(quotaInterval.rawValue, forKey: Keys.quotaInterval)
            }
            rescheduleQuotaTimer()
        }
    }

    @Published var appLanguage: AppLanguage {
        didSet {
            if persistPreferences {
                UserDefaults.standard.set(appLanguage.rawValue, forKey: Keys.appLanguage)
            }
            notifyStatusBar()
        }
    }

    var resolvedLanguage: ResolvedLanguage {
        appLanguage.resolved()
    }

    var onStatusBarNeedsUpdate: (() -> Void)?

    private enum Keys {
        static let menuBarStyle = "quotapulse.menuBarStyle"
        static let memoryUnit = "quotapulse.memoryUnit"
        static let quotaInterval = "quotapulse.quotaInterval"
        static let appLanguage = "quotapulse.appLanguage"
    }

    private let persistPreferences: Bool
    private let systemMonitor = SystemMonitor()
    private let agyProvider = AntigravityQuotaProvider()
    private let codexProvider = CodexQuotaProvider()
    private let claudeProvider = ClaudeCodeQuotaProvider()
    private let maxHistoryCount = 30

    private var systemTimer: DispatchSourceTimer?
    private var quotaTimer: DispatchSourceTimer?
    private var isPopoverOpen: Bool = false
    private let samplerQueue = DispatchQueue(label: "io.github.sumingcheng.quotapulse.sampler", qos: .utility)

    init(persistPreferences: Bool = true) {
        self.persistPreferences = persistPreferences
        let defaults = UserDefaults.standard
        if let rawStyle = defaults.string(forKey: Keys.menuBarStyle),
           let parsed = MenuBarStyle(rawValue: rawStyle) {
            self.menuBarStyle = parsed
        } else {
            self.menuBarStyle = .icon
        }

        if let rawUnit = defaults.string(forKey: Keys.memoryUnit),
           let parsed = MemoryDisplayUnit(rawValue: rawUnit) {
            self.memoryUnit = parsed
        } else {
            self.memoryUnit = .percent
        }

        let rawInterval = defaults.integer(forKey: Keys.quotaInterval)
        if let parsed = QuotaRefreshInterval(rawValue: rawInterval) {
            self.quotaInterval = parsed
        } else {
            self.quotaInterval = .threeMinutes
        }

        if let rawLang = defaults.string(forKey: Keys.appLanguage),
           let parsed = AppLanguage(rawValue: rawLang) {
            self.appLanguage = parsed
        } else {
            self.appLanguage = .system
        }

        syncLaunchAtLoginState()
    }

    func start() {
        sampleSystemAsync()
        refreshQuotasNow()
        rescheduleSystemTimer()
        rescheduleQuotaTimer()
    }

    func setPopoverOpen(_ open: Bool) {
        isPopoverOpen = open
        rescheduleSystemTimer()
        if open {
            sampleSystemAsync()
            // Silently refresh quotas every time the user opens the popover (5s debounce prevents double-click spam)
            refreshQuotasIfStale(maxAge: 5)
        }
    }

    func stop() {
        systemTimer?.cancel()
        systemTimer = nil
        quotaTimer?.cancel()
        quotaTimer = nil
    }

    func handleSystemWake() {
        sampleSystemAsync()
        refreshQuotasIfStale(maxAge: 60)
    }

    var visibleQuotaProviders: [ProviderQuotaSnapshot] {
        [agy, codex, claude].filter(\.isVisibleInUI)
    }

    func refreshQuotasIfStale(maxAge: TimeInterval = 45) {
        let now = Date()
        let active = [agy, codex, claude].filter { $0.status != .notInstalled }
        if active.isEmpty {
            refreshQuotasNow()
            return
        }
        let anyStale = active.contains { snap in
            snap.updatedAt.map { now.timeIntervalSince($0) > maxAge } ?? true
        }
        if anyStale {
            refreshQuotasNow()
        }
    }

    func refreshQuotasNow() {
        guard !isRefreshingQuotas else { return }
        isRefreshingQuotas = true

        if agy.status == .idle {
            agy = ProviderQuotaSnapshot(providerName: "Antigravity", shortCode: "AGY", status: .loading)
        }
        if codex.status == .idle {
            codex = ProviderQuotaSnapshot(providerName: "Codex", shortCode: "CDX", status: .loading)
        }
        notifyStatusBar()

        let agyProv = self.agyProvider
        let codexProv = self.codexProvider
        let claudeProv = self.claudeProvider

        Task.detached(priority: .utility) {
            async let agyResult = agyProv.fetch()
            async let codexResult = codexProv.fetch()
            async let claudeResult = claudeProv.fetch()
            let (newAgy, newCodex, newClaude) = await (agyResult, codexResult, claudeResult)

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.agy = newAgy
                self.codex = newCodex
                self.claude = newClaude
                self.isRefreshingQuotas = false
                self.notifyStatusBar()
            }
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            syncLaunchAtLoginState()
        } catch {
            launchAtLoginError = "仅从 /Applications 运行时支持开机自启"
            syncLaunchAtLoginState()
        }
    }

    func syncLaunchAtLoginState() {
        let status = SMAppService.mainApp.status
        launchAtLogin = (status == .enabled)
    }

    var lastQuotaUpdate: Date? {
        [agy.updatedAt, codex.updatedAt, claude.updatedAt].compactMap { $0 }.max()
    }

    func applyPreviewData(
        system: SystemSnapshot,
        agy: ProviderQuotaSnapshot,
        codex: ProviderQuotaSnapshot,
        claude: ProviderQuotaSnapshot = ProviderQuotaSnapshot(providerName: "Claude Code", shortCode: "CLD", status: .notInstalled),
        cpuHistory: [Double],
        memoryHistory: [Double]
    ) {
        self.system = system
        self.agy = agy
        self.codex = codex
        self.claude = claude
        self.cpuHistory = cpuHistory
        self.memoryHistory = memoryHistory
    }

    private func sampleSystemAsync() {
        samplerQueue.async { [weak self] in
            guard let self else { return }
            let snapshot = self.systemMonitor.sample()
            Task { @MainActor [weak self] in
                self?.applySystemSnapshot(snapshot)
            }
        }
    }

    private func applySystemSnapshot(_ snapshot: SystemSnapshot) {
        self.system = snapshot

        cpuHistory.append(snapshot.cpu.totalPercent)
        if cpuHistory.count > maxHistoryCount {
            cpuHistory.removeFirst(cpuHistory.count - maxHistoryCount)
        }

        memoryHistory.append(snapshot.memory.usedPercent)
        if memoryHistory.count > maxHistoryCount {
            memoryHistory.removeFirst(memoryHistory.count - maxHistoryCount)
        }

        notifyStatusBar()
    }

    private func rescheduleSystemTimer() {
        systemTimer?.cancel()

        // High-frequency 2s sampling only when popover is visible or numbers are rendered in the menu bar.
        // When icon-only and closed, drop to 15s ultra-low-power background sampling for alert-dot detection.
        let needsLiveRate = isPopoverOpen || (menuBarStyle != .icon)
        let intervalSeconds = needsLiveRate ? 2 : 15
        let leeway: DispatchTimeInterval = needsLiveRate ? .milliseconds(500) : .seconds(3)

        let timer = DispatchSource.makeTimerSource(queue: samplerQueue)
        timer.schedule(deadline: .now() + .seconds(intervalSeconds), repeating: .seconds(intervalSeconds), leeway: leeway)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let snapshot = self.systemMonitor.sample()
            Task { @MainActor [weak self] in
                self?.applySystemSnapshot(snapshot)
            }
        }
        timer.resume()
        self.systemTimer = timer
    }

    private func rescheduleQuotaTimer() {
        quotaTimer?.cancel()
        let seconds = quotaInterval.rawValue
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(
            deadline: .now() + .seconds(seconds),
            repeating: .seconds(seconds),
            leeway: .seconds(15)
        )
        timer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshQuotasNow()
            }
        }
        timer.resume()
        self.quotaTimer = timer
    }

    private func notifyStatusBar() {
        onStatusBarNeedsUpdate?()
    }
}
