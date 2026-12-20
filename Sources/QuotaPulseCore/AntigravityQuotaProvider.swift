import Foundation

public struct AntigravityQuotaProvider: Sendable {
    public struct CLIVersion: Sendable, Equatable, Comparable {
        public let major: Int
        public let minor: Int
        public let patch: Int

        public init(major: Int, minor: Int, patch: Int) {
            self.major = major
            self.minor = minor
            self.patch = patch
        }

        public static func < (lhs: CLIVersion, rhs: CLIVersion) -> Bool {
            if lhs.major != rhs.major { return lhs.major < rhs.major }
            if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
            return lhs.patch < rhs.patch
        }
    }

    /// Official `agy usage --json` support was introduced in Antigravity CLI v1.5.22.
    public static let minimumSupportedVersion = CLIVersion(major: 1, minor: 5, patch: 22)

    private static let versionRegex: NSRegularExpression = {
        do {
            return try NSRegularExpression(pattern: #"(?:^|[^0-9])v?([0-9]+)\.([0-9]+)\.([0-9]+)(?:[^0-9]|$)"#)
        } catch {
            preconditionFailure("Invalid static version regex pattern: \(error)")
        }
    }()

    private let resolveCandidates: @Sendable () -> [URL]
    private let timeoutSeconds: TimeInterval

    public init(
        resolveCandidates: @escaping @Sendable () -> [URL] = {
            CLIResolver.resolveAllExecutables(
                named: "agy",
                extraSearchPaths: CLIResolver.antigravitySearchPaths()
            )
        },
        timeoutSeconds: TimeInterval = 15
    ) {
        self.resolveCandidates = resolveCandidates
        self.timeoutSeconds = timeoutSeconds
    }

    public init(
        resolveBinary: @escaping @Sendable () -> URL?,
        timeoutSeconds: TimeInterval = 15
    ) {
        self.resolveCandidates = { resolveBinary().map { [$0] } ?? [] }
        self.timeoutSeconds = timeoutSeconds
    }

    public static func parseCLIVersion(_ text: String) -> CLIVersion? {
        guard let match = versionRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let majorRange = Range(match.range(at: 1), in: text),
              let minorRange = Range(match.range(at: 2), in: text),
              let patchRange = Range(match.range(at: 3), in: text),
              let major = Int(text[majorRange]),
              let minor = Int(text[minorRange]),
              let patch = Int(text[patchRange]) else {
            return nil
        }
        return CLIVersion(major: major, minor: minor, patch: patch)
    }

    public func fetch(now: Date = Date()) async -> ProviderQuotaSnapshot {
        let candidates = resolveCandidates()
        guard !candidates.isEmpty else {
            return ProviderQuotaSnapshot(
                providerName: "Antigravity",
                shortCode: "AGY",
                status: .notInstalled,
                updatedAt: now
            )
        }

        let overallDeadline = ContinuousClock.now.advanced(by: .seconds(max(0.1, timeoutSeconds)))
        var sawNotSignedIn = false
        var sawNoActiveGroups = false
        var sawUnsupportedVersion = false
        var firstRuntimeError: QuotaStatusReason?

        func remainingTimeoutSeconds(cappedAt cap: TimeInterval? = nil) -> TimeInterval? {
            let remMs = CLIResolver.remainingMilliseconds(until: overallDeadline)
            guard remMs > 0 else { return nil }
            let secs = TimeInterval(remMs) / 1000.0
            return cap.map { min(secs, $0) } ?? secs
        }

        for agyURL in candidates {
            if Task.isCancelled {
                return ProviderQuotaSnapshot(
                    providerName: "Antigravity",
                    shortCode: "AGY",
                    status: .error(.cancelled),
                    updatedAt: Date()
                )
            }

            guard let usageTimeout = remainingTimeoutSeconds() else {
                if firstRuntimeError == nil {
                    firstRuntimeError = .cliTimedOut(tool: "agy")
                }
                break
            }

            do {
                let result = try await CLIResolver.run(
                    executable: agyURL,
                    arguments: ["usage", "--json"],
                    toolName: "agy",
                    timeoutSeconds: usageTimeout
                )

                if result.exitCode == 0 {
                    do {
                        let parsed = try Self.parse(jsonData: result.stdout, now: Date())
                        switch parsed.status {
                        case .ok:
                            return parsed
                        case .unavailable(.agyNoActiveGroups):
                            sawNoActiveGroups = true
                            continue
                        case .unavailable(.agyNotSignedIn):
                            sawNotSignedIn = true
                            continue
                        case .unavailable(.agyUnsupportedVersion):
                            sawUnsupportedVersion = true
                            continue
                        case .error(let reason):
                            if firstRuntimeError == nil {
                                firstRuntimeError = reason
                            }
                            continue
                        default:
                            continue
                        }
                    } catch {
                        if firstRuntimeError == nil {
                            firstRuntimeError = .agyParseFailed
                        }
                        continue
                    }
                }

                // Non-zero exit: distinguish unsupported CLI (< v1.5.22), signed-out CLI, and runtime errors
                // without ever capturing or surfacing raw CLI stderr.
                if let probeTimeout = remainingTimeoutSeconds(cappedAt: 5),
                   let verResult = try? await CLIResolver.run(
                    executable: agyURL,
                    arguments: ["--version"],
                    toolName: "agy",
                    timeoutSeconds: probeTimeout
                ),
                   verResult.exitCode == 0,
                   let verStr = String(data: verResult.stdout, encoding: .utf8),
                   let version = Self.parseCLIVersion(verStr),
                   version < Self.minimumSupportedVersion {
                    sawUnsupportedVersion = true
                    continue
                }

                if Task.isCancelled {
                    return ProviderQuotaSnapshot(
                        providerName: "Antigravity",
                        shortCode: "AGY",
                        status: .error(.cancelled),
                        updatedAt: Date()
                    )
                }

                if let probeTimeout = remainingTimeoutSeconds(cappedAt: 5),
                   let loginResult = try? await CLIResolver.run(
                    executable: agyURL,
                    arguments: ["login", "--status"],
                    toolName: "agy",
                    timeoutSeconds: probeTimeout
                ),
                   loginResult.exitCode != 0 {
                    sawNotSignedIn = true
                    continue
                }

                if Task.isCancelled {
                    return ProviderQuotaSnapshot(
                        providerName: "Antigravity",
                        shortCode: "AGY",
                        status: .error(.cancelled),
                        updatedAt: Date()
                    )
                }

                if firstRuntimeError == nil {
                    firstRuntimeError = .cliFailed(tool: "agy", code: result.exitCode)
                }
            } catch let cliError as CLIExecutionError {
                if cliError == .cancelled {
                    return ProviderQuotaSnapshot(
                        providerName: "Antigravity",
                        shortCode: "AGY",
                        status: .error(.cancelled),
                        updatedAt: Date()
                    )
                }
                if firstRuntimeError == nil {
                    firstRuntimeError = cliError.statusReason
                }
            } catch {
                if firstRuntimeError == nil {
                    firstRuntimeError = .agyParseFailed
                }
            }
        }

        let finalStatus: QuotaProviderStatus
        if let runtimeError = firstRuntimeError {
            finalStatus = .error(runtimeError)
        } else if sawNotSignedIn {
            finalStatus = .unavailable(.agyNotSignedIn)
        } else if sawNoActiveGroups {
            finalStatus = .unavailable(.agyNoActiveGroups)
        } else if sawUnsupportedVersion {
            finalStatus = .unavailable(.agyUnsupportedVersion)
        } else {
            finalStatus = .error(.agyParseFailed)
        }

        return ProviderQuotaSnapshot(
            providerName: "Antigravity",
            shortCode: "AGY",
            status: finalStatus,
            updatedAt: Date()
        )
    }

    // MARK: - JSON Parsing

    struct RootPayload: Decodable {
        let status: String?
        let command: CommandPayload?
    }

    struct CommandPayload: Decodable {
        let name: String?
        let data: UsageDataPayload?
    }

    struct UsageDataPayload: Decodable {
        let groups: [GroupPayload]?
    }

    struct GroupPayload: Decodable {
        let name: String
        let buckets: [BucketPayload]?
    }

    struct BucketPayload: Decodable {
        let id: String?
        let name: String?
        let window: String?
        let disabled: Bool?
        let remainingFraction: Double?
        let resetTime: String?

        enum CodingKeys: String, CodingKey {
            case id, name, window, disabled
            case remainingFraction = "remaining_fraction"
            case resetTime = "reset_time"
        }
    }

    public static func parse(jsonData: Data, now: Date = Date()) throws -> ProviderQuotaSnapshot {
        let cleanedData = extractJSONObject(from: jsonData) ?? jsonData
        let payload = try JSONDecoder().decode(RootPayload.self, from: cleanedData)

        guard let groups = payload.command?.data?.groups else {
            return ProviderQuotaSnapshot(
                providerName: "Antigravity",
                shortCode: "AGY",
                status: .error(.agyParseFailed),
                updatedAt: now
            )
        }

        var buckets: [QuotaBucket] = []

        for (groupIdx, group) in groups.enumerated() {
            let groupTitle = shortGroupName(group.name)
            for (bucketIdx, raw) in (group.buckets ?? []).enumerated() {
                if raw.disabled == true { continue }
                guard let fraction = raw.remainingFraction, fraction.isFinite else { continue }
                let resetDate = raw.resetTime.flatMap(TimestampGuard.parseISO8601).flatMap(TimestampGuard.validatedDate)
                if let resetDate, resetDate <= now { continue }
                let id = raw.id ?? "\(groupTitle)-\(groupIdx)-\(raw.window ?? "bucket")-\(bucketIdx)"
                let windowLabel = formatWindowLabel(window: raw.window, fallbackName: raw.name)
                buckets.append(
                    QuotaBucket(
                        id: id,
                        group: groupTitle,
                        label: windowLabel,
                        remainingPercent: fraction * 100.0,
                        resetAt: resetDate
                    )
                )
            }
        }

        let sortedBuckets = sortBuckets(buckets)
        let hasActive = sortedBuckets.contains { !$0.isExpired(asOf: now) }

        return ProviderQuotaSnapshot(
            providerName: "Antigravity",
            shortCode: "AGY",
            buckets: sortedBuckets,
            status: hasActive ? .ok : .unavailable(.agyNoActiveGroups),
            updatedAt: now
        )
    }

    private static func shortGroupName(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("gemini") {
            return "Gemini"
        }
        if lower.contains("claude") || lower.contains("gpt") {
            return "Claude / GPT"
        }
        return name
    }

    private static func formatWindowLabel(window: String?, fallbackName: String?) -> String {
        switch window?.lowercased() {
        case "5h": return "5h"
        case "weekly", "7d", "week": return "Weekly"
        case "daily", "1d", "24h": return "Daily"
        default:
            if let w = window, !w.isEmpty { return w }
            if let fallback = fallbackName, !fallback.isEmpty {
                return fallback
                    .replacingOccurrences(of: " Limit Remaining", with: "")
                    .replacingOccurrences(of: "Five Hour", with: "5h")
            }
            return "Quota"
        }
    }

    private static func sortBuckets(_ buckets: [QuotaBucket]) -> [QuotaBucket] {
        guard buckets.count > 1 else { return buckets }
        var groupRank: [String: Int] = [:]
        groupRank.reserveCapacity(buckets.count)
        for b in buckets where groupRank[b.group] == nil {
            groupRank[b.group] = groupRank.count
        }
        return buckets.sorted { lhs, rhs in
            let lg = groupRank[lhs.group] ?? Int.max
            let rg = groupRank[rhs.group] ?? Int.max
            if lg != rg { return lg < rg }
            return windowRank(lhs.label) < windowRank(rhs.label)
        }
    }

    private static func windowRank(_ label: String) -> Int {
        switch label.lowercased() {
        case "5h": return 0
        case "daily": return 1
        case "weekly": return 2
        default: return 3
        }
    }

    /// Zero-copy slice between the first `{` and last `}` UTF-8 bytes to defend against any leading log line.
    /// ASCII `{` (0x7B) and `}` (0x7D) never occur inside multi-byte UTF-8 sequences.
    private static func extractJSONObject(from data: Data) -> Data? {
        guard let firstBrace = data.firstIndex(of: 0x7B),
              let lastBrace = data.lastIndex(of: 0x7D),
              firstBrace <= lastBrace else {
            return nil
        }
        if firstBrace == data.startIndex && lastBrace == data.index(before: data.endIndex) {
            return data
        }
        return data[firstBrace...lastBrace]
    }
}
