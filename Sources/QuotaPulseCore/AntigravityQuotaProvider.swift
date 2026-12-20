import Foundation

public struct AntigravityQuotaProvider: Sendable {
    public init() {}

    public func fetch() async -> ProviderQuotaSnapshot {
        guard let agyURL = CLIResolver.resolveExecutable(named: "agy") else {
            return ProviderQuotaSnapshot(
                providerName: "Antigravity",
                shortCode: "AGY",
                status: .notInstalled,
                updatedAt: Date()
            )
        }

        do {
            let result = try await CLIResolver.run(
                executable: agyURL,
                arguments: ["usage", "--json"],
                toolName: "agy",
                timeoutSeconds: 15
            )

            guard result.exitCode == 0 else {
                let errText = String(data: result.stderr, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let compactErr = errText.split(separator: "\n").first.map(String.init) ?? ""
                return ProviderQuotaSnapshot(
                    providerName: "Antigravity",
                    shortCode: "AGY",
                    status: .error(compactErr.isEmpty ? L10n.cliNonZero("agy", code: result.exitCode, detail: "", .currentSystem()) : compactErr),
                    updatedAt: Date()
                )
            }

            return try Self.parse(jsonData: result.stdout, now: Date())
        } catch {
            return ProviderQuotaSnapshot(
                providerName: "Antigravity",
                shortCode: "AGY",
                status: .error(error.localizedDescription),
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
                status: .error(L10n.agyParseError(.currentSystem())),
                updatedAt: now
            )
        }

        var buckets: [QuotaBucket] = []

        for group in groups {
            let groupTitle = shortGroupName(group.name)
            for raw in (group.buckets ?? []) {
                guard let fraction = raw.remainingFraction else { continue }
                let id = raw.id ?? "\(groupTitle)-\(raw.window ?? raw.name ?? UUID().uuidString)"
                let windowLabel = formatWindowLabel(window: raw.window, fallbackName: raw.name)
                let resetDate = raw.resetTime.flatMap(parseISO8601)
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

        // Order: 5h first inside each group, then weekly, preserving group order
        let sortedBuckets = sortBuckets(buckets)

        return ProviderQuotaSnapshot(
            providerName: "Antigravity",
            shortCode: "AGY",
            buckets: sortedBuckets,
            status: sortedBuckets.isEmpty ? .unavailable(L10n.agyNoGroups(.currentSystem())) : .ok,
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
        // Keep group appearance order; within each group place 5h before Weekly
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
