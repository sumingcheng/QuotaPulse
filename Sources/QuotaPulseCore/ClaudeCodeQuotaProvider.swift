import Foundation

/// Reads Claude Code 5-hour and 7-day (`Weekly`) quotas via Claude Code's official `statusLine` JSON hook.
///
/// Users enable it with one line in `~/.claude/settings.json`:
/// ```json
/// {
///   "statusLine": {
///     "type": "command",
///     "command": "/Applications/QuotaPulse.app/Contents/MacOS/QuotaPulse --claude-statusline"
///   }
/// }
/// ```
/// Zero Keychain prompts, zero credential/token access, zero external rate-limit requests.
/// If Claude Code is not installed locally and no snapshot exists, returns `.notInstalled` so the UI stays spotless.
public struct ClaudeCodeQuotaProvider: Sendable {
    public let snapshotURL: URL
    private let detectInstalledCLI: @Sendable () -> Bool

    public static var defaultSnapshotURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches")
        return caches
            .appendingPathComponent("io.github.sumingcheng.QuotaPulse", isDirectory: true)
            .appendingPathComponent("claude-usage.json")
    }

    public init(
        snapshotURL: URL = ClaudeCodeQuotaProvider.defaultSnapshotURL,
        detectInstalledCLI: @escaping @Sendable () -> Bool = {
            CLIResolver.resolveExecutable(named: "claude") != nil
        }
    ) {
        self.snapshotURL = snapshotURL
        self.detectInstalledCLI = detectInstalledCLI
    }

    public func fetch(now: Date = Date()) async -> ProviderQuotaSnapshot {
        let fm = FileManager.default
        if fm.fileExists(atPath: snapshotURL.path) {
            do {
                let data = try Data(contentsOf: snapshotURL)
                let parsed = try Self.parse(jsonData: data, now: now)
                if parsed.status == .ok {
                    return parsed
                }
                // Snapshot exists but all windows expired — keep waiting hint if claude is installed
                if detectInstalledCLI() {
                    return ProviderQuotaSnapshot(
                        providerName: "Claude Code",
                        shortCode: "CLD",
                        status: .unavailable(L10n.claudeWaitingSession(.currentSystem())),
                        updatedAt: now
                    )
                }
                return ProviderQuotaSnapshot(
                    providerName: "Claude Code",
                    shortCode: "CLD",
                    status: .notInstalled,
                    updatedAt: now
                )
            } catch {
                if detectInstalledCLI() {
                    return ProviderQuotaSnapshot(
                        providerName: "Claude Code",
                        shortCode: "CLD",
                        status: .error(L10n.claudeParseError(.currentSystem())),
                        updatedAt: now
                    )
                }
            }
        }

        if detectInstalledCLI() {
            return ProviderQuotaSnapshot(
                providerName: "Claude Code",
                shortCode: "CLD",
                status: .unavailable(L10n.claudeSetupHint(.currentSystem())),
                updatedAt: now
            )
        }

        return ProviderQuotaSnapshot(
            providerName: "Claude Code",
            shortCode: "CLD",
            status: .notInstalled,
            updatedAt: now
        )
    }

    // MARK: - Sanitized StatusLine Bridge (`--claude-statusline`)

    /// Accepts Claude Code's official `statusLine` stdin JSON, persists ONLY sanitized non-sensitive
    /// rate-limit percentages & reset timestamps to `snapshotURL` (`0600`), and returns a concise
    /// terminal statusline string to echo back to Claude Code.
    public static func ingestStatusLineStdin(
        _ rawData: Data,
        to snapshotURL: URL = defaultSnapshotURL,
        now: Date = Date()
    ) throws -> String {
        let snapshot = try parse(jsonData: rawData, now: now)

        // Persist a minimal, strictly non-sensitive cache file (never keeps cwd, prompts, or tokens)
        let persisted = SanitizedCachePayload(
            updatedAt: now.timeIntervalSince1970,
            planBadge: snapshot.planBadge,
            creditsNote: snapshot.creditsNote,
            buckets: snapshot.buckets.map {
                SanitizedCachePayload.Bucket(
                    id: $0.id,
                    group: $0.group,
                    label: $0.label,
                    remainingPercent: $0.remainingPercent,
                    resetAt: $0.resetAt?.timeIntervalSince1970
                )
            }
        )

        let dir = snapshotURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let encoded = try JSONEncoder().encode(persisted)
        try encoded.write(to: snapshotURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: snapshotURL.path)

        let rings = snapshot.windowRings(displayPrefix: "Claude")
        if snapshot.status == .ok, !rings.isEmpty {
            let parts = rings.compactMap { ring -> String? in
                guard let pct = ring.remainingPercent else { return nil }
                let label = ring.windowKey == "5h" ? "5h" : (ring.windowKey == "weekly" ? "7d" : ring.windowKey)
                return "\(label) \(Int(pct.rounded()))%"
            }
            if !parts.isEmpty {
                return "QuotaPulse · \(parts.joined(separator: " · "))"
            }
        }
        return "QuotaPulse"
    }

    // MARK: - Unified JSON Parsing (Official statusLine + Sanitized Cache + Usage API Shape)

    struct SanitizedCachePayload: Codable {
        struct Bucket: Codable {
            let id: String
            let group: String
            let label: String
            let remainingPercent: Double
            let resetAt: Double?
        }

        let updatedAt: Double
        let planBadge: String?
        let creditsNote: String?
        let buckets: [Bucket]
    }

    struct StatusLineEnvelope: Decodable {
        let model: ModelInfo?
        let rateLimits: RateLimitsBlock?
        // Also accept flat top-level five_hour / seven_day shape
        let fiveHour: WindowMetric?
        let sevenDay: WindowMetric?
        let sevenDayOpus: WindowMetric?
        let sevenDaySonnet: WindowMetric?
        let extraUsage: ExtraUsageBlock?

        enum CodingKeys: String, CodingKey {
            case model
            case rateLimits = "rate_limits"
            case fiveHour = "five_hour"
            case sevenDay = "seven_day"
            case sevenDayOpus = "seven_day_opus"
            case sevenDaySonnet = "seven_day_sonnet"
            case extraUsage = "extra_usage"
        }
    }

    struct ModelInfo: Decodable {
        let displayName: String?

        enum CodingKeys: String, CodingKey {
            case displayName = "display_name"
        }
    }

    struct RateLimitsBlock: Decodable {
        let fiveHour: WindowMetric?
        let sevenDay: WindowMetric?
        let sevenDayOpus: WindowMetric?
        let sevenDaySonnet: WindowMetric?

        enum CodingKeys: String, CodingKey {
            case fiveHour = "five_hour"
            case sevenDay = "seven_day"
            case sevenDayOpus = "seven_day_opus"
            case sevenDaySonnet = "seven_day_sonnet"
        }
    }

    struct WindowMetric: Decodable {
        let usedPercentage: Double?
        let utilization: Double?
        let resetsAt: FlexibleTimestamp?

        enum CodingKeys: String, CodingKey {
            case usedPercentage = "used_percentage"
            case utilization
            case resetsAt = "resets_at"
        }

        var usedPercentValue: Double? {
            usedPercentage ?? utilization
        }
    }

    struct ExtraUsageBlock: Decodable {
        let isEnabled: Bool?
        let usedCredits: Double?
        let monthlyLimit: Double?

        enum CodingKeys: String, CodingKey {
            case isEnabled = "is_enabled"
            case usedCredits = "used_credits"
            case monthlyLimit = "monthly_limit"
        }
    }

    enum FlexibleTimestamp: Decodable {
        case epoch(Double)
        case iso8601(Date)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let num = try? container.decode(Double.self) {
                self = .epoch(num)
                return
            }
            if let str = try? container.decode(String.self), let date = Self.parseISO(str) {
                self = .iso8601(date)
                return
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported resets_at format")
        }

        var date: Date {
            switch self {
            case .epoch(let sec):
                // Guard against millisecond epochs just in case
                return sec > 10_000_000_000 ? Date(timeIntervalSince1970: sec / 1000.0) : Date(timeIntervalSince1970: sec)
            case .iso8601(let d):
                return d
            }
        }

        private static func parseISO(_ str: String) -> Date? {
            let withFrac = ISO8601DateFormatter()
            withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = withFrac.date(from: str) { return d }
            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            return plain.date(from: str)
        }
    }

    public static func parse(jsonData: Data, now: Date = Date()) throws -> ProviderQuotaSnapshot {
        // 1. Check our own sanitized cache format first
        if let cached = try? JSONDecoder().decode(SanitizedCachePayload.self, from: jsonData) {
            let activeBuckets = cached.buckets.compactMap { b -> QuotaBucket? in
                let resetDate = b.resetAt.map { Date(timeIntervalSince1970: $0) }
                // Drop windows whose reset time already passed
                if let resetDate, resetDate <= now {
                    return nil
                }
                return QuotaBucket(
                    id: b.id,
                    group: b.group,
                    label: b.label,
                    remainingPercent: b.remainingPercent,
                    resetAt: resetDate
                )
            }
            return ProviderQuotaSnapshot(
                providerName: "Claude Code",
                shortCode: "CLD",
                planBadge: cached.planBadge,
                buckets: activeBuckets,
                creditsNote: cached.creditsNote,
                status: activeBuckets.isEmpty ? .unavailable(L10n.claudeWaitingSession(.currentSystem())) : .ok,
                updatedAt: Date(timeIntervalSince1970: cached.updatedAt)
            )
        }

        // 2. Decode official Claude Code statusLine JSON (or flat usage JSON)
        let payload = try JSONDecoder().decode(StatusLineEnvelope.self, from: jsonData)
        let fiveHour = payload.rateLimits?.fiveHour ?? payload.fiveHour
        let sevenDay = payload.rateLimits?.sevenDay ?? payload.sevenDay
        let sevenDayOpus = payload.rateLimits?.sevenDayOpus ?? payload.sevenDayOpus
        let sevenDaySonnet = payload.rateLimits?.sevenDaySonnet ?? payload.sevenDaySonnet

        var buckets: [QuotaBucket] = []

        func appendWindow(id: String, group: String, label: String, metric: WindowMetric?) {
            guard let metric, let used = metric.usedPercentValue else { return }
            let resetDate = metric.resetsAt?.date
            if let resetDate, resetDate <= now {
                return
            }
            let remaining = max(0.0, min(100.0, 100.0 - used))
            buckets.append(
                QuotaBucket(
                    id: id,
                    group: group,
                    label: label,
                    remainingPercent: remaining,
                    resetAt: resetDate
                )
            )
        }

        appendWindow(id: "claude-5h", group: "Claude", label: "5h", metric: fiveHour)
        appendWindow(id: "claude-weekly", group: "Claude", label: "Weekly", metric: sevenDay)
        appendWindow(id: "claude-weekly-opus", group: "Opus", label: "Weekly", metric: sevenDayOpus)
        appendWindow(id: "claude-weekly-sonnet", group: "Sonnet", label: "Weekly", metric: sevenDaySonnet)

        var creditsNote: String?
        if let extra = payload.extraUsage, extra.isEnabled == true {
            if let used = extra.usedCredits, let limit = extra.monthlyLimit, limit > 0 {
                creditsNote = String(format: "Extra %.0f/%.0f", used, limit)
            } else {
                creditsNote = "Extra Usage On"
            }
        }

        return ProviderQuotaSnapshot(
            providerName: "Claude Code",
            shortCode: "CLD",
            planBadge: nil,
            buckets: buckets,
            creditsNote: creditsNote,
            status: buckets.isEmpty ? .unavailable(L10n.claudeNoRateLimits(.currentSystem())) : .ok,
            updatedAt: now
        )
    }
}
