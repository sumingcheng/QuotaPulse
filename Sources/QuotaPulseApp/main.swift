import AppKit
import Darwin
import Foundation
import QuotaPulseCore

/// Reads up to `maxBytes` from stdin safely so pathological input can never exhaust memory.
/// Returns `nil` if input exceeds `maxBytes`.
private func readBoundedStdin(maxBytes: Int) -> Data? {
    var data = Data()
    data.reserveCapacity(min(maxBytes, 4096))
    let fd = FileHandle.standardInput.fileDescriptor
    return withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 8192) { buf in
        guard let base = buf.baseAddress else { return nil }
        while true {
            let n = Darwin.read(fd, base, buf.count)
            if n > 0 {
                if data.count + n > maxBytes {
                    return nil
                }
                data.append(base, count: n)
            } else if n == 0 {
                return data
            } else if errno == EINTR {
                continue
            } else {
                return nil
            }
        }
    }
}

/// Strips ASCII control characters (including ANSI escapes/newlines) and bounds display length for CLI output.
private func sanitizeProbeField(_ raw: String, maxLength: Int = 64) -> String {
    var out = ""
    out.reserveCapacity(min(raw.count, maxLength))
    for scalar in raw.unicodeScalars {
        let v = scalar.value
        if v < 0x20 || v == 0x7F { continue }
        out.unicodeScalars.append(scalar)
        if out.count >= maxLength { break }
    }
    return out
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

switch LaunchMode.parse(arguments: CommandLine.arguments) {
case .failure(let err):
    fputs("\(err.usageMessage)\n", stderr)
    exit(1)

case .success(.claudeStatusLine):
    // Official Claude Code `statusLine` command bridge:
    // Reads official statusLine JSON from stdin (capped at 1 MiB), saves sanitized rate_limits to cache,
    // and prints a compact status string back to Claude Code.
    if let stdinData = readBoundedStdin(maxBytes: CLIResolver.defaultMaxStdoutBytes),
       let line = try? ClaudeCodeQuotaProvider.ingestStatusLineStdin(stdinData) {
        print(line)
    } else {
        print("QuotaPulse")
    }
    exit(0)

case .success(.probe):
    let semaphore = DispatchSemaphore(value: 0)
    Task.detached {
        let monitor = SystemMonitor()
        let probeStart = ContinuousClock.now
        // Launch provider queries immediately in parallel while the CPU delta window elapses.
        async let agyFetch = AntigravityQuotaProvider().fetch()
        async let codexFetch = CodexQuotaProvider().fetch()
        async let claudeFetch = ClaudeCodeQuotaProvider().fetch()
        let (agy, codex, claude) = await (agyFetch, codexFetch, claudeFetch)
        // Ensure >= 1.1s elapsed so XNU's 1s HOST_CPU_LOAD_INFO cache window for ad-hoc binaries always advances.
        let minSampleElapsed = Duration.milliseconds(1100)
        let elapsed = probeStart.duration(to: .now)
        if elapsed < minSampleElapsed {
            try? await Task.sleep(for: minSampleElapsed - elapsed)
        }
        let sys = monitor.sample()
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
            let planText = snap.planBadge.map { " plan: \(sanitizeProbeField($0, maxLength: 32))" } ?? ""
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
                let safeGroup = sanitizeProbeField(b.group)
                let safeLabel = sanitizeProbeField(b.label, maxLength: 32)
                print(String(format: "  - [%@] %@: %.0f%% (reset: %@)", safeGroup, safeLabel, b.remainingPercent, reset))
            }
        }

        semaphore.signal()
    }
    semaphore.wait()
    exit(0)

case .success(.renderPreview(let rawPath)):
    let outDir = URL(fileURLWithPath: rawPath)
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

case .success(.renderSettingsPreview(let rawPath)):
    let outDir = URL(fileURLWithPath: rawPath)
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    Task { @MainActor in
        do {
            try await PreviewRenderer.renderSettingsShowcase(to: outDir)
            exit(0)
        } catch {
            fputs("Settings preview render error: \(error)\n", stderr)
            exit(1)
        }
    }
    app.run()

case .success(.gui):
    launchApp()
}
