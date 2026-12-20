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
        let pattern = #"(?:^|[^0-9])v?([0-9]+)\.([0-9]+)\.([0-9]+)(?:[^0-9]|$)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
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

        var sawNotSignedIn = false
        var sawUnsupportedVersion = false
        var firstRuntimeError: QuotaStatusReason?

        for agyURL in candidates {
            if Task.isCancelled {
                return ProviderQuotaSnapshot(
                    providerName: "Antigravity",
                    shortCode: "AGY",
                    status: .error(.cancelled),
                    updatedAt: Date()
                )
            }

            do {
                let result = try await CLIResolver.run(
                    executable: agyURL,
                    arguments: ["usage", "--json"],
                    toolName: "agy",
                    timeoutSeconds: timeoutSeconds
                )

                if result.exitCode == 0 {
                    do {
                        return try Self.parse(jsonData: result.stdout, now: Date())
                    } catch {
                        if firstRuntimeError == nil {
                            firstRuntimeError = .agyParseFailed
                        }
                        continue
                    }
                }

                // Non-zero exit: distinguish unsupported CLI (< v1.5.22), signed-out CLI, and runtime errors
                // without ever capturing or surfacing raw CLI stderr.
                let probeTimeout = min(timeoutSeconds, 5)
                if let verResult = try? await CLIResolver.run(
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

                if let loginResult = try? await CLIResolver.run(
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
                let id = raw.id ?? "\(groupTitle)-\(groupIdx)-\(raw.window ?? String(bucketIdx))"
                let windowLabel = formatWindowLabel(window: raw.window, fallbackName: raw.name)
                let resetDate = raw.resetTime.flatMap(parseISO8601).flatMap(TimestampGuard.validatedDate)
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
        let activeCount = sortedBuckets.filter { !$0.isExpired(asOf: now) }.count

        return ProviderQuotaSnapshot(
            providerName: "Antigravity",
            shortCode: "AGY",
            buckets: sortedBuckets,
            status: activeCount == 0 ? .unavailable(.agyNoActiveGroups) : .ok,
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
        var groupOrder: [String] = []
        for b in buckets where !groupOrder.contains(b.group) {
            groupOrder.append(b.group)
        }
        return groupOrder.flatMap { grp in
            buckets
                .filter { $0.group == grp }
                .sorted { lhs, rhs in
                    windowRank(lhs.label) < windowRank(rhs.label)
                }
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

    private static func parseISO8601(_ str: String) -> Date? {
        guard !str.isEmpty else { return nil }
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: str) {
            return d
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: str)
    }

    /// Defends against any leading log line before the JSON object.
    private static func extractJSONObject(from data: Data) -> Data? {
        guard let str = String(data: data, encoding: .utf8),
              let firstBrace = str.firstIndex(of: "{"),
              let lastBrace = str.lastIndex(of: "}"),
              firstBrace <= lastBrace else {
            return nil
        }
        return String(str[firstBrace...lastBrace]).data(using: .utf8)
    }
}
