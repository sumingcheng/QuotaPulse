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
    @Published private(set) var launchAtLoginStatus: SMAppService.Status = .notRegistered
    @Published private(set) var isRefreshingQuotas: Bool = false

    @Published var menuBarStyle: MenuBarStyle {
        didSet {
            guard oldValue != menuBarStyle else { return }
            if persistPreferences {
                UserDefaults.standard.set(menuBarStyle.rawValue, forKey: Keys.menuBarStyle)
            }
            rescheduleSystemTimer()
            notifyStatusBar()
        }
    }

    @Published var memoryUnit: MemoryDisplayUnit {
        didSet {
            guard oldValue != memoryUnit else { return }
            if persistPreferences {
                UserDefaults.standard.set(memoryUnit.rawValue, forKey: Keys.memoryUnit)
            }
            notifyStatusBar()
        }
    }

    @Published var quotaInterval: QuotaRefreshInterval {
        didSet {
            guard oldValue != quotaInterval else { return }
            if persistPreferences {
                UserDefaults.standard.set(quotaInterval.rawValue, forKey: Keys.quotaInterval)
            }
            rescheduleQuotaTimer()
        }
    }

    @Published var appLanguage: AppLanguage {
        didSet {
            guard oldValue != appLanguage else { return }
            if persistPreferences {
                UserDefaults.standard.set(appLanguage.rawValue, forKey: Keys.appLanguage)
            }
            notifyStatusBar()
            onLanguageDidChange?(resolvedLanguage)
        }
    }

    @Published var appAppearance: AppAppearance {
        didSet {
            guard oldValue != appAppearance else { return }
            if persistPreferences {
                UserDefaults.standard.set(appAppearance.rawValue, forKey: Keys.appAppearance)
            }
            onAppearanceNeedsUpdate?(appAppearance)
        }
    }

    var resolvedLanguage: ResolvedLanguage {
        appLanguage.resolved()
    }

    var onStatusBarNeedsUpdate: (() -> Void)?
    var onAppearanceNeedsUpdate: ((AppAppearance) -> Void)?
    var onLanguageDidChange: ((ResolvedLanguage) -> Void)?

    private enum Keys {
        static let menuBarStyle = "quotapulse.menuBarStyle"
        static let memoryUnit = "quotapulse.memoryUnit"
        static let quotaInterval = "quotapulse.quotaInterval"
        static let appLanguage = "quotapulse.appLanguage"
        static let appAppearance = "quotapulse.appAppearance"
    }

    private let persistPreferences: Bool
    private let systemMonitor = SystemMonitor()
    private let agyProvider = AntigravityQuotaProvider()
    private let codexProvider = CodexQuotaProvider()
    private let claudeProvider = ClaudeCodeQuotaProvider()

    private var isRunning: Bool = false
    private var refreshGeneration: UInt64 = 0
    private var systemTimer: DispatchSourceTimer?
    private var quotaTimer: DispatchSourceTimer?
    private var refreshTask: Task<Void, Never>?
    private var lastQuotaPollCompleted: ContinuousClock.Instant?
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

        if let rawAppearance = defaults.string(forKey: Keys.appAppearance),
           let parsed = AppAppearance(rawValue: rawAppearance) {
            self.appAppearance = parsed
        } else {
            self.appAppearance = .system
        }

        syncLaunchAtLoginState()
    }

    func start() {
        isRunning = true
        sampleSystemAsync()
        refreshQuotasNow()
        rescheduleSystemTimer()
        rescheduleQuotaTimer()
    }

    func stop() {
        isRunning = false
        refreshGeneration &+= 1
        systemTimer?.cancel()
        systemTimer = nil
        quotaTimer?.cancel()
        quotaTimer = nil
        refreshTask?.cancel()
        refreshTask = nil
        isRefreshingQuotas = false
    }

    func setPopoverOpen(_ open: Bool) {
        guard isPopoverOpen != open else { return }
        isPopoverOpen = open
        rescheduleSystemTimer()
        if open {
            sampleSystemAsync()
            // Monotonic 5-second debounce independent of Claude's underlying session timestamp
            refreshQuotasIfStale(minInterval: .seconds(5))
        }
    }

    func handleSystemWake() {
        sampleSystemAsync()
        refreshQuotasIfStale(minInterval: .seconds(60))
    }

    var visibleQuotaProviders: [ProviderQuotaSnapshot] {
        [agy, codex, claude].filter(\.isVisibleInUI)
    }

    func refreshQuotasIfStale(minInterval: Duration = .seconds(45)) {
        let now = Date()
        // Only bypass debounce when a currently displayed bucket newly crossed its reset boundary
        // AFTER the snapshot was recorded (never loop on already-expired buckets).
        let anyNewlyExpired = [agy, codex, claude].contains { snap in
            let snapTime = snap.updatedAt ?? .distantPast
            return snap.status == .ok && snap.buckets.contains { bucket in
                guard let resetAt = bucket.resetAt else { return false }
                return resetAt <= now && resetAt > snapTime
            }
        }
        if anyNewlyExpired {
            refreshQuotasNow()
            return
        }

        if let lastPoll = lastQuotaPollCompleted {
            let elapsed = lastPoll.duration(to: ContinuousClock.now)
            if elapsed < minInterval {
                return
            }
        }
        refreshQuotasNow()
    }

    func refreshQuotasNow() {
        guard isRunning, !isRefreshingQuotas else { return }
        isRefreshingQuotas = true
        refreshGeneration &+= 1
        let gen = refreshGeneration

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

        refreshTask?.cancel()
        refreshTask = Task.detached(priority: .utility) { [weak self] in
            async let agyResult = agyProv.fetch()
            async let codexResult = codexProv.fetch()
            async let claudeResult = claudeProv.fetch()
            let (newAgy, newCodex, newClaude) = await (agyResult, codexResult, claudeResult)

            guard !Task.isCancelled else { return }

            await MainActor.run { [weak self] in
                guard let self, self.isRunning, self.refreshGeneration == gen else { return }
                self.agy = newAgy
                self.codex = newCodex
                self.claude = newClaude
                self.lastQuotaPollCompleted = ContinuousClock.now
                self.isRefreshingQuotas = false
                self.refreshTask = nil
                self.notifyStatusBar()
            }
        }
    }

    func syncLaunchAtLoginState() {
        launchAtLoginStatus = SMAppService.mainApp.status
    }

    /// Sets Launch at Login explicitly for Toggle controls in Settings.
    /// Returns `true` on success, `false` if macOS rejected registration/unregistration.
    @discardableResult
    func setLaunchAtLogin(_ enabled: Bool) -> Bool {
        syncLaunchAtLoginState()
        if enabled {
            switch launchAtLoginStatus {
            case .enabled:
                return true
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
                return true
            case .notRegistered, .notFound:
                do {
                    try SMAppService.mainApp.register()
                    syncLaunchAtLoginState()
                    if launchAtLoginStatus == .requiresApproval {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                    return launchAtLoginStatus == .enabled || launchAtLoginStatus == .requiresApproval
                } catch {
                    syncLaunchAtLoginState()
                    return false
                }
            @unknown default:
                syncLaunchAtLoginState()
                return false
            }
        } else {
            switch launchAtLoginStatus {
            case .notRegistered, .notFound:
                return true
            case .enabled, .requiresApproval:
                do {
                    try SMAppService.mainApp.unregister()
                    syncLaunchAtLoginState()
                    return launchAtLoginStatus != .enabled && launchAtLoginStatus != .requiresApproval
                } catch {
                    syncLaunchAtLoginState()
                    return false
                }
            @unknown default:
                syncLaunchAtLoginState()
                return false
            }
        }
    }

    /// Toggles Launch at Login and returns `true` on success, `false` if macOS rejected registration.
    /// If the service requires user approval in System Settings, opens Login Items directly.
    @discardableResult
    func toggleLaunchAtLogin() -> Bool {
        syncLaunchAtLoginState()
        switch launchAtLoginStatus {
        case .requiresApproval:
            SMAppService.openSystemSettingsLoginItems()
            return true
        case .enabled:
            return setLaunchAtLogin(false)
        case .notRegistered, .notFound:
            return setLaunchAtLogin(true)
        @unknown default:
            syncLaunchAtLoginState()
            return false
        }
    }

    var lastQuotaUpdate: Date? {
        [agy.updatedAt, codex.updatedAt, claude.updatedAt].compactMap { $0 }.max()
    }

    func applyPreviewData(
        system: SystemSnapshot,
        agy: ProviderQuotaSnapshot,
        codex: ProviderQuotaSnapshot,
        claude: ProviderQuotaSnapshot = ProviderQuotaSnapshot(providerName: "Claude Code", shortCode: "CLD", status: .notInstalled)
    ) {
        self.system = system
        self.agy = agy
        self.codex = codex
        self.claude = claude
    }

    // MARK: - Nonisolated Background Timer Factory (Zero Swift 6 @MainActor Executor Assertions)

    /// Creates a `DispatchSourceTimer` outside `@MainActor` isolation so its event handler closure
    /// NEVER inherits main-actor executor assertions when dispatched on background queues.
    nonisolated static func makeBackgroundTimer(
        queue: DispatchQueue,
        intervalSeconds: Int,
        leeway: DispatchTimeInterval,
        handler: @escaping @Sendable () -> Void
    ) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(
            deadline: .now() + .seconds(intervalSeconds),
            repeating: .seconds(intervalSeconds),
            leeway: leeway
        )
        timer.setEventHandler(handler: handler)
        timer.resume()
        return timer
    }

    private func sampleSystemAsync() {
        let monitor = self.systemMonitor
        let queue = self.samplerQueue
        Self.dispatchSample(on: queue, monitor: monitor) { [weak self] snapshot in
            Task { @MainActor [weak self] in
                self?.applySystemSnapshot(snapshot)
            }
        }
    }

    private nonisolated static func dispatchSample(
        on queue: DispatchQueue,
        monitor: SystemMonitor,
        completion: @escaping @Sendable (SystemSnapshot) -> Void
    ) {
        queue.async {
            completion(monitor.sample())
        }
    }

    private func applySystemSnapshot(_ snapshot: SystemSnapshot) {
        guard isRunning else { return }
        self.system = snapshot
        notifyStatusBar()
    }

    private func rescheduleSystemTimer() {
        systemTimer?.cancel()
        systemTimer = nil
        guard isRunning else { return }

        let needsLiveRate = isPopoverOpen || (menuBarStyle != .icon)
        let intervalSeconds = needsLiveRate ? 2 : 15
        let leeway: DispatchTimeInterval = needsLiveRate ? .milliseconds(500) : .seconds(3)
        let monitor = self.systemMonitor

        systemTimer = Self.makeBackgroundTimer(
            queue: samplerQueue,
            intervalSeconds: intervalSeconds,
            leeway: leeway
        ) { [weak self] in
            let snapshot = monitor.sample()
            Task { @MainActor [weak self] in
                self?.applySystemSnapshot(snapshot)
            }
        }
    }

    private func rescheduleQuotaTimer() {
        quotaTimer?.cancel()
        quotaTimer = nil
        guard isRunning else { return }

        let seconds = quotaInterval.rawValue

        quotaTimer = Self.makeBackgroundTimer(
            queue: DispatchQueue.global(qos: .utility),
            intervalSeconds: seconds,
            leeway: .seconds(15)
        ) { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshQuotasNow()
            }
        }
    }

    private func notifyStatusBar() {
        onStatusBarNeedsUpdate?()
    }
}
