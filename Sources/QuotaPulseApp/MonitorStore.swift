import Foundation
import QuotaPulseCore
import ServiceManagement
import SwiftUI

@MainActor
final class MonitorStore: ObservableObject {
    @Published private(set) var system: SystemSnapshot = .empty
    @Published private(set) var agy: ProviderQuotaSnapshot = .initial(name: "Antigravity", shortCode: "AGY")
    @Published private(set) var codex: ProviderQuotaSnapshot = .initial(name: "Codex", shortCode: "CDX")
    @Published private(set) var isRefreshingQuotas: Bool = false
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var memoryHistory: [Double] = []
    @Published var launchAtLogin: Bool = false
    @Published var launchAtLoginError: String?

    @Published var menuBarStyle: MenuBarStyle {
        didSet {
            UserDefaults.standard.set(menuBarStyle.rawValue, forKey: Keys.menuBarStyle)
            notifyStatusBar()
        }
    }

    @Published var memoryUnit: MemoryDisplayUnit {
        didSet {
            UserDefaults.standard.set(memoryUnit.rawValue, forKey: Keys.memoryUnit)
            notifyStatusBar()
        }
    }

    @Published var quotaInterval: QuotaRefreshInterval {
        didSet {
            UserDefaults.standard.set(quotaInterval.rawValue, forKey: Keys.quotaInterval)
            rescheduleQuotaTimer()
        }
    }

    var onStatusBarNeedsUpdate: (() -> Void)?

    private enum Keys {
        static let menuBarStyle = "quotapulse.menuBarStyle"
        static let memoryUnit = "quotapulse.memoryUnit"
        static let quotaInterval = "quotapulse.quotaInterval"
    }

    private let systemMonitor = SystemMonitor()
    private let agyProvider = AntigravityQuotaProvider()
    private let codexProvider = CodexQuotaProvider()
    private let maxHistoryCount = 30

    private var systemTimer: DispatchSourceTimer?
    private var quotaTimer: DispatchSourceTimer?
    private let samplerQueue = DispatchQueue(label: "io.github.sumingcheng.quotapulse.sampler", qos: .utility)

    init() {
        let defaults = UserDefaults.standard
        if let rawStyle = defaults.string(forKey: Keys.menuBarStyle),
           let parsed = MenuBarStyle(rawValue: rawStyle) {
            self.menuBarStyle = parsed
        } else {
            self.menuBarStyle = .stacked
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

        syncLaunchAtLoginState()
    }

    func start() {
        // Take an initial system snapshot right away
        sampleSystemAsync()
        // Fetch quotas right away
        refreshQuotasNow()

        // 2-second coalesced Mach sampling timer (microsecond cost, zero subprocesses)
        let sysTimer = DispatchSource.makeTimerSource(queue: samplerQueue)
        sysTimer.schedule(deadline: .now() + .seconds(2), repeating: .seconds(2), leeway: .milliseconds(500))
        sysTimer.setEventHandler { [weak self] in
            guard let self else { return }
            let snapshot = self.systemMonitor.sample()
            Task { @MainActor [weak self] in
                self?.applySystemSnapshot(snapshot)
            }
        }
        sysTimer.resume()
        self.systemTimer = sysTimer

        rescheduleQuotaTimer()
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

    func refreshQuotasIfStale(maxAge: TimeInterval = 45) {
        let now = Date()
        let agyStale = agy.updatedAt.map { now.timeIntervalSince($0) > maxAge } ?? true
        let cdxStale = codex.updatedAt.map { now.timeIntervalSince($0) > maxAge } ?? true
        if agyStale || cdxStale {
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

        Task.detached(priority: .utility) {
            async let agyResult = agyProv.fetch()
            async let codexResult = codexProv.fetch()
            let (newAgy, newCodex) = await (agyResult, codexResult)

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.agy = newAgy
                self.codex = newCodex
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
        [agy.updatedAt, codex.updatedAt].compactMap { $0 }.max()
    }

    func applyPreviewData(
        system: SystemSnapshot,
        agy: ProviderQuotaSnapshot,
        codex: ProviderQuotaSnapshot,
        cpuHistory: [Double],
        memoryHistory: [Double]
    ) {
        self.system = system
        self.agy = agy
        self.codex = codex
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
