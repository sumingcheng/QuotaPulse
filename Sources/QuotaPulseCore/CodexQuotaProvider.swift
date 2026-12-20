import Darwin
import Foundation

/// Fetches live Codex rate limits via the official `codex app-server --stdio` JSON-RPC 2.0 protocol
/// (`initialize` -> `initialized` -> `account/rateLimits/read`), then immediately terminates and reaps the child.
/// Never reads, stores, or logs credentials, account identifiers, or raw upstream error strings.
public struct CodexQuotaProvider: Sendable {
    public static let maxRPCBufferBytes = 1_048_576 // 1 MiB frame cap

    private let resolveBinary: @Sendable () -> URL?
    private let timeoutSeconds: TimeInterval
    private let maxBufferBytes: Int

    public init(
        resolveBinary: @escaping @Sendable () -> URL? = { CLIResolver.resolveExecutable(named: "codex") },
        timeoutSeconds: TimeInterval = 12,
        maxBufferBytes: Int = CodexQuotaProvider.maxRPCBufferBytes
    ) {
        self.resolveBinary = resolveBinary
        self.timeoutSeconds = timeoutSeconds
        self.maxBufferBytes = maxBufferBytes
    }

    public func fetch(now: Date = Date()) async -> ProviderQuotaSnapshot {
        guard let codexURL = resolveBinary() else {
            return ProviderQuotaSnapshot(
                providerName: "Codex",
                shortCode: "CDX",
                status: .notInstalled,
                updatedAt: now
            )
        }

        do {
            let responseLine = try await queryRateLimitsRPC(codexURL: codexURL)
            return try Self.parseRateLimitsRPC(jsonLine: responseLine, now: Date())
        } catch let initErr as CodexInitError {
            return ProviderQuotaSnapshot(
                providerName: "Codex",
                shortCode: "CDX",
                status: .error(.rpcInitFailed(code: initErr.code)),
                updatedAt: Date()
            )
        } catch let cliErr as CLIExecutionError {
            return ProviderQuotaSnapshot(
                providerName: "Codex",
                shortCode: "CDX",
                status: .error(cliErr.statusReason),
                updatedAt: Date()
            )
        } catch {
            return ProviderQuotaSnapshot(
                providerName: "Codex",
                shortCode: "CDX",
                status: .error(.codexEmptyResponse),
                updatedAt: Date()
            )
        }
    }

    private struct CodexInitError: Error {
        let code: Int?
    }

    private func queryRateLimitsRPC(codexURL: URL) async throws -> Data {
        if Task.isCancelled {
            throw CLIExecutionError.cancelled
        }

        let cancelFlag = ProcessCancelFlag()
        let timeout = self.timeoutSeconds
        let bufferCap = self.maxBufferBytes

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let queue = DispatchQueue(label: "io.github.sumingcheng.quotapulse.codex.rpc", qos: .utility)
                queue.async {
                    let process = Process()
                    process.executableURL = codexURL
                    process.arguments = ["app-server", "--stdio"]
                    process.environment = CLIResolver.buildEnvironment()

                    let stdinPipe = Pipe()
                    let stdoutPipe = Pipe()
                    process.standardInput = stdinPipe
                    process.standardOutput = stdoutPipe
                    // Discard stderr directly at kernel level — zero unbounded pipe buffering or leaks
                    process.standardError = FileHandle.nullDevice

                    let writeHandle = stdinPipe.fileHandleForWriting
                    let readHandle = stdoutPipe.fileHandleForReading

                    do {
                        try process.run()
                    } catch {
                        try? writeHandle.close()
                        try? readHandle.close()
                        try? stdinPipe.fileHandleForReading.close()
                        try? stdoutPipe.fileHandleForWriting.close()
                        continuation.resume(throwing: CLIExecutionError.launchFailed("codex"))
                        return
                    }

                    // Prevent SIGPIPE from killing QuotaPulse if child closes stdin early
                    let writeFd = writeHandle.fileDescriptor
                    _ = Darwin.fcntl(writeFd, F_SETNOSIGPIPE, 1)

                    var stdinClosed = false
                    func closeStdinOnce() {
                        if !stdinClosed {
                            stdinClosed = true
                            try? writeHandle.close()
                        }
                    }

                    func cleanupAndResume(_ result: Result<Data, Error>) {
                        closeStdinOnce()
                        CLIResolver.terminateAndReap(process)
                        try? readHandle.close()
                        continuation.resume(with: result)
                    }

                    func writeAllJSONLine(_ dict: [String: Any]) throws {
                        guard !stdinClosed else {
                            throw CLIExecutionError.brokenPipe("codex")
                        }
                        var line = try JSONSerialization.data(withJSONObject: dict)
                        line.append(0x0A)
                        try line.withUnsafeBytes { rawBuf in
                            guard let base = rawBuf.baseAddress else { return }
                            var offset = 0
                            while offset < rawBuf.count {
                                let written = Darwin.write(writeFd, base.advanced(by: offset), rawBuf.count - offset)
                                if written > 0 {
                                    offset += written
                                } else if written < 0 && errno == EINTR {
                                    continue
                                } else {
                                    throw CLIExecutionError.brokenPipe("codex")
                                }
                            }
                        }
                    }

                    do {
                        try writeAllJSONLine([
                            "jsonrpc": "2.0",
                            "id": 1,
                            "method": "initialize",
                            "params": [
                                "clientInfo": [
                                    "name": "quotapulse",
                                    "version": "0.3.1"
                                ]
                            ]
                        ])
                    } catch {
                        cleanupAndResume(.failure(error))
                        return
                    }

                    let readFd = readHandle.fileDescriptor
                    let deadline = Date().addingTimeInterval(timeout)
                    var buffer = Data()
                    var readBuf = [UInt8](repeating: 0, count: 4096)
                    var sentRateLimitsRequest = false

                    while true {
                        if cancelFlag.isCancelled {
                            cleanupAndResume(.failure(CLIExecutionError.cancelled))
                            return
                        }
                        if Date() >= deadline {
                            cleanupAndResume(.failure(CLIExecutionError.timeout("codex")))
                            return
                        }

                        var pfd = pollfd(fd: readFd, events: Int16(POLLIN), revents: 0)
                        let pollRet = Darwin.poll(&pfd, 1, 100)
                        if pollRet == 0 {
                            continue
                        }
                        if pollRet < 0 {
                            if errno == EINTR { continue }
                            cleanupAndResume(.failure(CLIExecutionError.incompleteOutput("codex")))
                            return
                        }

                        let bytesRead = Darwin.read(readFd, &readBuf, readBuf.count)
                        if bytesRead < 0 {
                            if errno == EINTR || errno == EAGAIN { continue }
                            cleanupAndResume(.failure(CLIExecutionError.incompleteOutput("codex")))
                            return
                        }
                        if bytesRead == 0 {
                            // Unexpected EOF before receiving id=2 response:
                            // Reap child BEFORE ever inspecting terminationStatus.
                            closeStdinOnce()
                            CLIResolver.terminateAndReap(process)
                            try? readHandle.close()
                            let code = process.terminationStatus
                            if code != 0 {
                                continuation.resume(throwing: CLIExecutionError.nonZeroExit("codex", code))
                            } else {
                                continuation.resume(throwing: CLIExecutionError.incompleteOutput("codex"))
                            }
                            return
                        }

                        if buffer.count + bytesRead > bufferCap {
                            cleanupAndResume(.failure(CLIExecutionError.outputLimitExceeded("codex")))
                            return
                        }
                        buffer.append(contentsOf: readBuf[0..<bytesRead])

                        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
                            let lineData = Data(buffer[..<newlineIndex])
                            buffer.removeSubrange(...newlineIndex)

                            guard !lineData.isEmpty,
                                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                                  let idNum = obj["id"] as? Int else {
                                continue
                            }

                            if idNum == 1 && !sentRateLimitsRequest {
                                // Validate initialize response before proceeding
                                if let errObj = obj["error"] as? [String: Any] {
                                    let code = errObj["code"] as? Int
                                    cleanupAndResume(.failure(CodexInitError(code: code)))
                                    return
                                }
                                guard obj["result"] != nil else {
                                    cleanupAndResume(.failure(CodexInitError(code: nil)))
                                    return
                                }

                                sentRateLimitsRequest = true
                                do {
                                    try writeAllJSONLine([
                                        "jsonrpc": "2.0",
                                        "method": "initialized"
                                    ])
                                    try writeAllJSONLine([
                                        "jsonrpc": "2.0",
                                        "id": 2,
                                        "method": "account/rateLimits/read",
                                        "params": [String: Any]()
                                    ])
                                } catch {
                                    cleanupAndResume(.failure(error))
                                    return
                                }
                            } else if idNum == 2 {
                                cleanupAndResume(.success(lineData))
                                return
                            }
                        }
                    }
                }
            }
        } onCancel: {
            cancelFlag.cancel()
        }
    }

    // MARK: - JSON-RPC Response Decoding (Strictly Non-Sensitive Quota Fields Only)

    struct RPCEnvelope: Decodable {
        let result: RateLimitsResult?
        let error: RPCErrorPayload?
    }

    struct RPCErrorPayload: Decodable {
        let code: Int?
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
                status: .error(.rpcError(code: rpcErr.code)),
                updatedAt: now
            )
        }

        guard let result = envelope.result else {
            return ProviderQuotaSnapshot(
                providerName: "Codex",
                shortCode: "CDX",
                status: .error(.codexEmptyResponse),
                updatedAt: now
            )
        }

        // Preserve resolved dictionary keys alongside each entry so entries missing embedded `limitId`
        // still receive unique bucket IDs and distinct group labels.
        var keyedEntries: [(key: String, entry: RateLimitEntry)] = []
        var seenIds = Set<String>()

        if let main = result.rateLimits {
            let key = main.limitId.flatMap { $0.isEmpty ? nil : $0 } ?? "codex"
            seenIds.insert(key)
            keyedEntries.append((key: key, entry: main))
        }

        if let byId = result.rateLimitsByLimitId {
            for dictKey in byId.keys.sorted() {
                guard let entry = byId[dictKey] else { continue }
                let resolvedKey = entry.limitId.flatMap { $0.isEmpty ? nil : $0 } ?? dictKey
                if !seenIds.contains(resolvedKey) {
                    seenIds.insert(resolvedKey)
                    keyedEntries.append((key: resolvedKey, entry: entry))
                }
            }
        }

        var buckets: [QuotaBucket] = []
        var planBadge: String?
        var creditsValue: QuotaCredits?

        for (resolvedKey, entry) in keyedEntries {
            if planBadge == nil, let plan = entry.planType, !plan.isEmpty {
                planBadge = plan.uppercased()
            }

            if creditsValue == nil, let credits = entry.credits {
                if credits.unlimited == true {
                    creditsValue = .unlimited
                } else if credits.hasCredits == true, let bal = credits.balance, !bal.isEmpty, bal != "0" {
                    creditsValue = .balance(bal)
                }
            }

            let groupName = formatEntryGroupName(entry, resolvedKey: resolvedKey)

            if let primary = entry.primary, primary.usedPercent.isFinite {
                let remaining = max(0.0, min(100.0, 100.0 - primary.usedPercent))
                buckets.append(
                    QuotaBucket(
                        id: "\(resolvedKey)-primary",
                        group: groupName,
                        label: formatDurationLabel(mins: primary.windowDurationMins, fallback: "Primary"),
                        remainingPercent: remaining,
                        resetAt: primary.resetsAt.flatMap(TimestampGuard.validatedDate(fromEpoch:))
                    )
                )
            }

            if let secondary = entry.secondary, secondary.usedPercent.isFinite {
                let remaining = max(0.0, min(100.0, 100.0 - secondary.usedPercent))
                buckets.append(
                    QuotaBucket(
                        id: "\(resolvedKey)-secondary",
                        group: groupName,
                        label: formatDurationLabel(mins: secondary.windowDurationMins, fallback: "Secondary"),
                        remainingPercent: remaining,
                        resetAt: secondary.resetsAt.flatMap(TimestampGuard.validatedDate(fromEpoch:))
                    )
                )
            }
        }

        let activeCount = buckets.filter { !$0.isExpired(asOf: now) }.count

        return ProviderQuotaSnapshot(
            providerName: "Codex",
            shortCode: "CDX",
            planBadge: planBadge,
            buckets: buckets,
            credits: creditsValue,
            status: activeCount == 0 ? .unavailable(.codexNotSignedIn) : .ok,
            updatedAt: now
        )
    }

    private static func formatEntryGroupName(_ entry: RateLimitEntry, resolvedKey: String) -> String {
        if let name = entry.limitName, !name.isEmpty {
            return name
        }
        if !resolvedKey.isEmpty, resolvedKey.lowercased() != "codex" {
            return resolvedKey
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
