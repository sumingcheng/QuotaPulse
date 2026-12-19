import AppKit
import Foundation
import QuotaPulseCore

if CommandLine.arguments.contains("--probe") {
    let semaphore = DispatchSemaphore(value: 0)
    Task.detached {
        let monitor = SystemMonitor()
        try? await Task.sleep(for: .milliseconds(300))
        let sys = monitor.sample()

        async let agyFetch = AntigravityQuotaProvider().fetch()
        async let codexFetch = CodexQuotaProvider().fetch()
        let (agy, codex) = await (agyFetch, codexFetch)

        let summary = PulseFormatting.menuBarSummaryText(
            system: sys,
            agy: agy,
            codex: codex,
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

        print("AGY status: \(agy.status)")
        for b in agy.buckets {
            let reset = PulseFormatting.formatResetCountdown(to: b.resetAt) ?? "-"
            print(String(format: "  - [%@] %@: %.0f%% (reset: %@)", b.group, b.label, b.remainingPercent, reset))
        }

        print("Codex status: \(codex.status) plan: \(codex.planBadge ?? "-")")
        for b in codex.buckets {
            let reset = PulseFormatting.formatResetCountdown(to: b.resetAt) ?? "-"
            print(String(format: "  - [%@] %@: %.0f%% (reset: %@)", b.group, b.label, b.remainingPercent, reset))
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
