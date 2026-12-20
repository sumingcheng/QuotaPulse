import Foundation

public struct AntigravityQuotaProvider: Sendable {
    private let resolveBinary: @Sendable () -> URL?
    private let timeoutSeconds: TimeInterval

    public init(
        resolveBinary: @escaping @Sendable () -> URL? = { CLIResolver.resolveExecutable(named: "agy") },
        timeoutSeconds: TimeInterval = 15
    ) {
        self.resolveBinary = resolveBinary
        self.timeoutSeconds = timeoutSeconds
    }

    public func fetch(now: Date = Date()) async -> ProviderQuotaSnapshot {
        guard let agyURL = resolveBinary() else {
            return ProviderQuotaSnapshot(
                providerName: "Antigravity",
                shortCode: "AGY",
                status: .notInstalled,
                updatedAt: now
            )
        }

        do {
            let result = try await CLIResolver.run(
                executable: agyURL,
                arguments: ["usage", "--json"],
                toolName: "agy",
                timeoutSeconds: timeoutSeconds
            )

            guard result.exitCode == 0 else {
                return ProviderQuotaSnapshot(
                    providerName: "Antigravity",
                    shortCode: "AGY",
                    status: .error(.cliFailed(tool: "agy", code: result.exitCode)),
                    updatedAt: Date()
                )
            }

            return try Self.parse(jsonData: result.stdout, now: Date())
        } catch let cliError as CLIExecutionError {
            return ProviderQuotaSnapshot(
                providerName: "Antigravity",
                shortCode: "AGY",
                status: .error(cliError.statusReason),
                updatedAt: Date()
            )
        } catch {
            return ProviderQuotaSnapshot(
                providerName: "Antigravity",
                shortCode: "AGY",
                status: .error(.agyParseFailed),
                updatedAt: Date()
            )
        }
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
        let remainingFraction: Double?
        let resetTime: String?

        enum CodingKeys: String, CodingKey {
            case id, name, window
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
