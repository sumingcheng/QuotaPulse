import Darwin
import Foundation

/// Fetches live Codex rate limits via the official `codex app-server --stdio` JSON-RPC 2.0 protocol
/// (`initialize` -> `initialized` -> `account/rateLimits/read`), then immediately terminates and reaps the child.
/// Never reads, stores, or logs credentials, account identifiers, or raw upstream error strings.
public struct CodexQuotaProvider: Sendable {
    public static let maxRPCBufferBytes = 1_048_576 // 1 MiB frame cap
    private static let fallbackClientVersion = "0.4.0"

    /// Resolves the app bundle's short version string once for JSON-RPC `clientInfo.version`.
    public static let clientVersion: String = {
        if let ver = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           !ver.isEmpty {
            return ver
        }
        return fallbackClientVersion
    }()

    /// Pre-encoded static JSON-RPC 2.0 wire frames (zero per-poll dictionary / JSONSerialization overhead).
    private static let initializeFrame: Data = {
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": [
                "clientInfo": [
                    "name": "quotapulse",
                    "version": clientVersion
                ]
            ]
        ]
        var data = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]))
            ?? Data("{\"id\":1,\"jsonrpc\":\"2.0\",\"method\":\"initialize\",\"params\":{\"clientInfo\":{\"name\":\"quotapulse\",\"version\":\"\(fallbackClientVersion)\"}}}".utf8)
        data.append(0x0A)
        return data
    }()

    private static let initializedFrame = Data("{\"jsonrpc\":\"2.0\",\"method\":\"initialized\"}\n".utf8)
    private static let rateLimitsReadFrame = Data("{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"account/rateLimits/read\",\"params\":{}}\n".utf8)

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
                CLIResolver.processQueue.async {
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
                    var stdinClosed = false
                    var reaped = false

                    func closeStdinOnce() {
                        if !stdinClosed {
                            stdinClosed = true
                            try? writeHandle.close()
                        }
                    }

                    func reapOnce() {
                        if !reaped {
                            reaped = true
                            CLIResolver.terminateAndReap(process)
                        }
                    }

                    func cleanupAndResume(_ result: Result<Data, Error>) {
                        closeStdinOnce()
                        reapOnce()
                        try? readHandle.close()
                        continuation.resume(with: result)
                    }

                    guard Darwin.fcntl(writeFd, F_SETNOSIGPIPE, 1) != -1 else {
                        cleanupAndResume(.failure(CLIExecutionError.brokenPipe("codex")))
                        return
                    }

                    func writeAllBytes(_ line: Data) throws {
                        guard !stdinClosed else {
                            throw CLIExecutionError.brokenPipe("codex")
                        }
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
                        try writeAllBytes(Self.initializeFrame)
                    } catch {
                        cleanupAndResume(.failure(error))
                        return
                    }

                    let readFd = readHandle.fileDescriptor
                    let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
                    var buffer = Data()
                    buffer.reserveCapacity(min(bufferCap, 4096))
                    var sentRateLimitsRequest = false

                    let outcome: Result<Data, Error> = withUnsafeTemporaryAllocation(
                        of: UInt8.self,
                        capacity: 4096
                    ) { readBuf in
                        guard let readBase = readBuf.baseAddress else {
                            return .failure(CLIExecutionError.incompleteOutput("codex"))
                        }

                        while true {
                            if cancelFlag.isCancelled {
                                return .failure(CLIExecutionError.cancelled)
                            }
                            let now = ContinuousClock.now
                            if now >= deadline {
                                return .failure(CLIExecutionError.timeout("codex"))
                            }

                            let pollTimeoutMs = min(Int32(100), CLIResolver.remainingMilliseconds(until: deadline, now: now))
                            var pfd = pollfd(fd: readFd, events: Int16(POLLIN), revents: 0)
                            let pollRet = Darwin.poll(&pfd, 1, pollTimeoutMs)
                            if pollRet == 0 {
                                continue
                            }
                            if pollRet < 0 {
                                if errno == EINTR { continue }
                                return .failure(CLIExecutionError.incompleteOutput("codex"))
                            }
                            if (pfd.revents & Int16(POLLNVAL)) != 0 {
                                return .failure(CLIExecutionError.incompleteOutput("codex"))
                            }

                            let bytesRead = Darwin.read(readFd, readBase, readBuf.count)
                            if bytesRead < 0 {
                                if errno == EINTR || errno == EAGAIN { continue }
                                return .failure(CLIExecutionError.incompleteOutput("codex"))
                            }
                            if bytesRead == 0 {
                                // Unexpected EOF before receiving id=2 response:
                                // Check whether child exited on its own BEFORE reaping so our own SIGTERM
                                // is never misreported as `.nonZeroExit`.
                                let wasRunning = process.isRunning
                                closeStdinOnce()
                                reapOnce()
                                if !wasRunning, process.terminationReason == .exit, process.terminationStatus != 0 {
                                    return .failure(CLIExecutionError.nonZeroExit("codex", process.terminationStatus))
                                } else {
                                    return .failure(CLIExecutionError.incompleteOutput("codex"))
                                }
                            }

                            if buffer.count + bytesRead > bufferCap {
                                return .failure(CLIExecutionError.outputLimitExceeded("codex"))
                            }
                            buffer.append(readBase, count: bytesRead)

                            // Snapshot request state before scanning this read chunk so a premature `id=2`
                            // buffered in the same chunk as `id=1` is never accepted before `rateLimitsReadFrame` is sent.
                            let awaitingRateLimits = sentRateLimitsRequest
                            var scanPos = buffer.startIndex
                            while let newlineIndex = buffer[scanPos...].firstIndex(of: 0x0A) {
                                let lineSlice = buffer[scanPos..<newlineIndex]
                                scanPos = buffer.index(after: newlineIndex)

                                if lineSlice.count > bufferCap {
                                    return .failure(CLIExecutionError.outputLimitExceeded("codex"))
                                }

                                // Ignore notifications and server-initiated requests (anything carrying `"method"`).
                                guard !lineSlice.isEmpty,
                                      let obj = try? JSONSerialization.jsonObject(with: lineSlice) as? [String: Any],
                                      obj["method"] == nil,
                                      let idNum = obj["id"] as? Int else {
                                    continue
                                }

                                if idNum == 1 && !sentRateLimitsRequest {
                                    // Validate initialize response before proceeding
                                    if let errObj = obj["error"] as? [String: Any] {
                                        let code = errObj["code"] as? Int
                                        return .failure(CodexInitError(code: code))
                                    }
                                    guard obj["result"] != nil else {
                                        return .failure(CodexInitError(code: nil))
                                    }

                                    do {
                                        try writeAllBytes(Self.initializedFrame)
                                        try writeAllBytes(Self.rateLimitsReadFrame)
                                    } catch {
                                        return .failure(error)
                                    }
                                    sentRateLimitsRequest = true
                                } else if idNum == 2 && awaitingRateLimits && (obj["result"] != nil || obj["error"] != nil) {
                                    return .success(Data(lineSlice))
                                }
                            }

                            if scanPos == buffer.endIndex {
                                buffer.removeAll(keepingCapacity: true)
                            } else if scanPos > buffer.startIndex {
                                buffer.removeSubrange(buffer.startIndex..<scanPos)
                            }
                        }
                    }

                    cleanupAndResume(outcome)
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
                let resetAt = primary.resetsAt.flatMap(TimestampGuard.validatedDate(fromEpoch:))
                if resetAt == nil || resetAt! > now {
                    let remaining = max(0.0, min(100.0, 100.0 - primary.usedPercent))
                    buckets.append(
                        QuotaBucket(
                            id: "\(resolvedKey)-primary",
                            group: groupName,
                            label: formatDurationLabel(mins: primary.windowDurationMins, fallback: "Primary"),
                            remainingPercent: remaining,
                            resetAt: resetAt
                        )
                    )
                }
            }

            if let secondary = entry.secondary, secondary.usedPercent.isFinite {
                let resetAt = secondary.resetsAt.flatMap(TimestampGuard.validatedDate(fromEpoch:))
                if resetAt == nil || resetAt! > now {
                    let remaining = max(0.0, min(100.0, 100.0 - secondary.usedPercent))
                    buckets.append(
                        QuotaBucket(
                            id: "\(resolvedKey)-secondary",
                            group: groupName,
                            label: formatDurationLabel(mins: secondary.windowDurationMins, fallback: "Secondary"),
                            remainingPercent: remaining,
                            resetAt: resetAt
                        )
                    )
                }
            }
        }

        let hasActive = buckets.contains { !$0.isExpired(asOf: now) }

        return ProviderQuotaSnapshot(
            providerName: "Codex",
            shortCode: "CDX",
            planBadge: planBadge,
            buckets: buckets,
            credits: creditsValue,
            status: hasActive ? .ok : .unavailable(.codexNotSignedIn),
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
