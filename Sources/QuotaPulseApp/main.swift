import AppKit
import Foundation
import QuotaPulseCore

// Official Claude Code `statusLine` command bridge:
// Reads official statusLine JSON from stdin, saves sanitized rate_limits to cache,
// and prints a compact status string back to Claude Code.
if CommandLine.arguments.contains("--claude-statusline") {
    let stdinData = FileHandle.standardInput.readDataToEndOfFile()
    if let line = try? ClaudeCodeQuotaProvider.ingestStatusLineStdin(stdinData) {
        print(line)
    } else {
        print("QuotaPulse")
    }
    exit(0)
}

if CommandLine.arguments.contains("--probe") {
    let semaphore = DispatchSemaphore(value: 0)
    Task.detached {
        let monitor = SystemMonitor()
        try? await Task.sleep(for: .milliseconds(300))
        let sys = monitor.sample()

        async let agyFetch = AntigravityQuotaProvider().fetch()
        async let codexFetch = CodexQuotaProvider().fetch()
        async let claudeFetch = ClaudeCodeQuotaProvider().fetch()
        let (agy, codex, claude) = await (agyFetch, codexFetch, claudeFetch)
        let providers = [agy, codex, claude]

        let summary = PulseFormatting.menuBarSummaryText(
            system: sys,
            providers: providers,
            style: .standard,
            memoryUnit: .percent
        )
        print("MenuBar: \(summary)")
        print(String(
            format: "CPU: %.1f%% (user %.1f%%, sys %.1f%%, cores %d, load %.2f/%.2f)",
            sys.cpu.totalPercent,
            sys.cpu.userPercent,
            sys.cpu.systemPercent,
            sys.cpu.coreCount,
            sys.cpu.loadAvg1m,
            sys.cpu.loadAvg5m
        ))
        print(String(
            format: "Memory: %.1f%% (%@ / %@, pressure: %@)",
            sys.memory.usedPercent,
            PulseFormatting.formatGB(sys.memory.usedBytes),
            PulseFormatting.formatGB(sys.memory.totalBytes),
            sys.memory.pressure.label
        ))

        let now = Date()
        for snap in providers {
            let planText = snap.planBadge.map { " plan: \($0)" } ?? ""
            let statusDesc: String
            switch snap.status {
            case .idle: statusDesc = "idle"
            case .loading: statusDesc = "loading"
            case .ok: statusDesc = "ok"
            case .notInstalled: statusDesc = "notInstalled"
            case .unavailable(let reason):
                statusDesc = "unavailable(\(L10n.statusReason(reason, .english)))"
            case .error(let reason):
                statusDesc = "error(\(L10n.statusReason(reason, .english)))"
            }
            print("\(snap.providerName) status: \(statusDesc)\(planText)")
            for b in snap.activeBuckets(asOf: now) {
                let reset = PulseFormatting.formatResetCountdown(to: b.resetAt, from: now, language: .english) ?? "-"
                print(String(format: "  - [%@] %@: %.0f%% (reset: %@)", b.group, b.label, b.remainingPercent, reset))
            }
        }

        semaphore.signal()
    }
    semaphore.wait()
    exit(0)
}

if let idx = CommandLine.arguments.firstIndex(of: "--render-preview"),
   idx + 1 < CommandLine.arguments.count {
    let outDir = URL(fileURLWithPath: CommandLine.arguments[idx + 1])
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    Task { @MainActor in
        do {
            try await PreviewRenderer.renderLiveShowcase(to: outDir)
            exit(0)
        } catch {
            fputs("Preview render error: \(error)\n", stderr)
            exit(1)
        }
    }
    app.run()
}

@MainActor
func launchApp() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
}

launchApp()
