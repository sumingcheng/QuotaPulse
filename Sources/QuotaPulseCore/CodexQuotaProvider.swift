import Darwin
import Foundation

/// Fetches live Codex rate limits via the official `codex app-server --stdio` JSON-RPC 2.0 protocol
/// (`initialize` -> `initialized` -> `account/rateLimits/read`), then immediately shuts down the ephemeral process.
/// Never reads, stores, or logs credentials or account identifiers.
public struct CodexQuotaProvider: Sendable {
    public init() {}

    public func fetch() async -> ProviderQuotaSnapshot {
        guard let codexURL = CLIResolver.resolveExecutable(named: "codex") else {
            return ProviderQuotaSnapshot(
                providerName: "Codex",
                shortCode: "CDX",
                status: .notInstalled,
                updatedAt: Date()
            )
        }

        do {
            let responseLine = try await queryRateLimitsRPC(codexURL: codexURL, timeoutSeconds: 12)
            return try Self.parseRateLimitsRPC(jsonLine: responseLine, now: Date())
        } catch {
            return ProviderQuotaSnapshot(
                providerName: "Codex",
                shortCode: "CDX",
                status: .error(error.localizedDescription),
                updatedAt: Date()
            )
        }
    }

    private func queryRateLimitsRPC(codexURL: URL, timeoutSeconds: TimeInterval) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let queue = DispatchQueue(label: "io.github.sumingcheng.quotapulse.codex.rpc", qos: .utility)
            queue.async {
                let process = Process()
                process.executableURL = codexURL
                process.arguments = ["app-server", "--stdio"]
                process.environment = CLIResolver.buildEnvironment()

                let stdinPipe = Pipe()
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardInput = stdinPipe
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: CLIExecutionError.launchFailed("codex", error.localizedDescription))
                    return
                }

                // Drain stderr in background so buffer never stalls
                DispatchQueue.global(qos: .utility).async {
                    _ = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                }

                final class RPCState: @unchecked Sendable {
                    var completed = false
                    var timedOut = false
                    let lock = NSLock()
                }
                let state = RPCState()

                let finish: (Result<Data, Error>) -> Void = { result in
                    state.lock.lock()
                    let already = state.completed
                    state.completed = true
                    state.lock.unlock()
                    guard !already else { return }

                    try? stdinPipe.fileHandleForWriting.close()
                    if process.isRunning {
                        process.terminate()
                        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                            if process.isRunning {
                                kill(process.processIdentifier, SIGKILL)
                            }
                        }
                    }
                    continuation.resume(with: result)
                }

                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                timer.schedule(deadline: .now() + timeoutSeconds)
                timer.setEventHandler {
                    state.lock.lock()
                    state.timedOut = true
                    state.lock.unlock()
                    finish(.failure(CLIExecutionError.timeout("codex")))
                }
                timer.resume()

                func sendJSONLine(_ dict: [String: Any]) throws {
                    let data = try JSONSerialization.data(withJSONObject: dict)
                    var line = data
                    line.append(0x0A)
                    try stdinPipe.fileHandleForWriting.write(contentsOf: line)
                }

                do {
                    try sendJSONLine([
                        "jsonrpc": "2.0",
                        "id": 1,
                        "method": "initialize",
                        "params": [
                            "clientInfo": [
                                "name": "quotapulse",
                                "version": "1.0.0"
                            ]
                        ]
                    ])
                } catch {
                    timer.cancel()
                    finish(.failure(error))
                    return
                }

                let readHandle = stdoutPipe.fileHandleForReading
                let fd = readHandle.fileDescriptor
                var buffer = Data()
                var readBuf = [UInt8](repeating: 0, count: 4096)
                var sentRateLimitsRequest = false

                while true {
                    state.lock.lock()
                    let done = state.completed || state.timedOut
                    state.lock.unlock()
                    if done { break }

                    var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                    let pollRet = Darwin.poll(&pfd, 1, 250)
                    if pollRet == 0 {
                        continue // Timeout slice; loop re-checks completion/timeout flag
                    }
                    if pollRet < 0 {
                        if errno == EINTR { continue }
                        break
                    }

                    let bytesRead = Darwin.read(fd, &readBuf, readBuf.count)
                    if bytesRead <= 0 {
                        break
                    }
                    buffer.append(contentsOf: readBuf[0..<bytesRead])

                    while let newlineIndex = buffer.firstIndex(of: 0x0A) {
                        let lineData = buffer[..<newlineIndex]
                        buffer.removeSubrange(...newlineIndex)

                        guard !lineData.isEmpty,
                              let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                            continue
                        }

                        if let idNum = obj["id"] as? Int {
                            if idNum == 1 && !sentRateLimitsRequest {
                                sentRateLimitsRequest = true
                                do {
                                    try sendJSONLine([
                                        "jsonrpc": "2.0",
                                        "method": "initialized"
                                    ])
                                    try sendJSONLine([
                                        "jsonrpc": "2.0",
                                        "id": 2,
                                        "method": "account/rateLimits/read",
                                        "params": [String: Any]()
                                    ])
                                } catch {
                                    timer.cancel()
                                    finish(.failure(error))
                                    return
                                }
                            } else if idNum == 2 {
                                timer.cancel()
                                finish(.success(Data(lineData)))
                                return
                            }
                        }
                    }
                }

                timer.cancel()
                finish(.failure(CLIExecutionError.nonZeroExit("codex", process.terminationStatus, "")))
            }
        }
    }

    // MARK: - JSON-RPC Response Decoding (Strictly Non-Sensitive Quota Fields Only)

    struct RPCEnvelope: Decodable {
        let result: RateLimitsResult?
        let error: RPCErrorPayload?
    }

    struct RPCErrorPayload: Decodable {
        let code: Int?
        let message: String?
    }

    struct RateLimitsResult: Decodable {
        let rateLimits: RateLimitEntry?
        let rateLimitsByLimitId: [String: RateLimitEntry]?
    }

    struct RateLimitEntry: Decodable {
        let limitId: String?
        let limitName: String?
        let planType: String?
        let primary: RateLimitWindow?
        let secondary: RateLimitWindow?
        let credits: CreditsInfo?
    }

    struct RateLimitWindow: Decodable {
        let usedPercent: Double
        let windowDurationMins: Int?
        let resetsAt: Double?
    }

    struct CreditsInfo: Decodable {
        let hasCredits: Bool?
        let unlimited: Bool?
        let balance: String?
    }

    public static func parseRateLimitsRPC(jsonLine: Data, now: Date = Date()) throws -> ProviderQuotaSnapshot {
        let envelope = try JSONDecoder().decode(RPCEnvelope.self, from: jsonLine)

        if let rpcErr = envelope.error {
            return ProviderQuotaSnapshot(
                providerName: "Codex",
                shortCode: "CDX",
                status: .error(rpcErr.message ?? "RPC 错误 (\(rpcErr.code ?? -1))"),
                updatedAt: now
            )
        }

        guard let result = envelope.result else {
            return ProviderQuotaSnapshot(
                providerName: "Codex",
                shortCode: "CDX",
                status: .error(L10n.codexEmptyResult(.currentSystem())),
                updatedAt: now
            )
        }

        // Collect unique limit entries, preferring the primary `rateLimits` first
        var entries: [RateLimitEntry] = []
        var seenIds = Set<String>()

        if let main = result.rateLimits {
            let key = main.limitId ?? "codex"
            seenIds.insert(key)
            entries.append(main)
        }

        if let byId = result.rateLimitsByLimitId {
            for key in byId.keys.sorted() {
                guard let entry = byId[key] else { continue }
                let id = entry.limitId ?? key
                if !seenIds.contains(id) {
                    seenIds.insert(id)
                    entries.append(entry)
                }
            }
        }

        var buckets: [QuotaBucket] = []
        var planBadge: String?
        var creditsNote: String?

        for entry in entries {
            if planBadge == nil, let plan = entry.planType, !plan.isEmpty {
                planBadge = plan.uppercased()
            }

            if creditsNote == nil, let credits = entry.credits {
                if credits.unlimited == true {
                    creditsNote = "Credits: Unlimited"
                } else if credits.hasCredits == true, let bal = credits.balance, !bal.isEmpty, bal != "0" {
                    creditsNote = "Credits: \(bal)"
                }
            }

            let groupName = formatEntryGroupName(entry)
            let baseId = entry.limitId ?? "codex"

            if let primary = entry.primary {
                let remaining = max(0.0, min(100.0, 100.0 - primary.usedPercent))
                buckets.append(
                    QuotaBucket(
                        id: "\(baseId)-primary",
                        group: groupName,
                        label: formatDurationLabel(mins: primary.windowDurationMins, fallback: "Primary"),
                        remainingPercent: remaining,
                        resetAt: primary.resetsAt.map { Date(timeIntervalSince1970: $0) }
                    )
                )
            }

            if let secondary = entry.secondary {
                let remaining = max(0.0, min(100.0, 100.0 - secondary.usedPercent))
                buckets.append(
                    QuotaBucket(
                        id: "\(baseId)-secondary",
                        group: groupName,
                        label: formatDurationLabel(mins: secondary.windowDurationMins, fallback: "Secondary"),
                        remainingPercent: remaining,
                        resetAt: secondary.resetsAt.map { Date(timeIntervalSince1970: $0) }
                    )
                )
            }
        }

        return ProviderQuotaSnapshot(
            providerName: "Codex",
            shortCode: "CDX",
            planBadge: planBadge,
            buckets: buckets,
            creditsNote: creditsNote,
            status: buckets.isEmpty ? .unavailable(L10n.codexUnavailable(.currentSystem())) : .ok,
            updatedAt: now
        )
    }

    private static func formatEntryGroupName(_ entry: RateLimitEntry) -> String {
        if let name = entry.limitName, !name.isEmpty {
            return name
        }
        if let id = entry.limitId, !id.isEmpty, id.lowercased() != "codex" {
            return id
        }
        return "Codex"
    }

    public static func formatDurationLabel(mins: Int?, fallback: String) -> String {
        guard let mins, mins > 0 else { return fallback }
        if mins == 300 { return "5h" }
        if mins == 1440 { return "Daily" }
        if mins == 10080 { return "Weekly" }
        if mins % 1440 == 0 { return "\(mins / 1440)d" }
        if mins % 60 == 0 { return "\(mins / 60)h" }
        return "\(mins)m"
    }
}
