import Darwin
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
/// If Claude Code is not installed locally, returns `.notInstalled` so the UI stays spotless.
public struct ClaudeCodeQuotaProvider: Sendable {
    /// Maximum age for cached windows that carry no explicit `resetAt` timestamp (6 hours).
    public static let maxUndatedCacheAgeSeconds: TimeInterval = 6 * 3600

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
        // Respect uninstalled state strictly — stale cache files from a previous install must never linger.
        guard detectInstalledCLI() else {
            return ProviderQuotaSnapshot(
                providerName: "Claude Code",
                shortCode: "CLD",
                status: .notInstalled,
                updatedAt: now
            )
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: snapshotURL.path) {
            do {
                let data = try Data(contentsOf: snapshotURL)
                let parsed = try Self.parseSanitizedCache(jsonData: data, now: now)
                if parsed.status == .ok {
                    return parsed
                }
                return ProviderQuotaSnapshot(
                    providerName: "Claude Code",
                    shortCode: "CLD",
                    status: .unavailable(.claudeWaitingForSession),
                    updatedAt: now
                )
            } catch {
                return ProviderQuotaSnapshot(
                    providerName: "Claude Code",
                    shortCode: "CLD",
                    status: .error(.claudeCacheCorrupt),
                    updatedAt: now
                )
            }
        }

        return ProviderQuotaSnapshot(
            providerName: "Claude Code",
            shortCode: "CLD",
            status: .unavailable(.claudeNeedsStatusLine),
            updatedAt: now
        )
    }

    // MARK: - Sanitized StatusLine Bridge (`--claude-statusline`)

    public enum CacheWriteError: Error, Sendable {
        case openFailed(Int32)
        case writeFailed(Int32)
        case renameFailed(Int32)
    }

    /// Accepts ONLY external Claude Code `statusLine` stdin JSON (never decodes internal cache schema),
    /// merges fresh windows with any still-unexpired cached windows so partial/empty session ticks
    /// never wipe valid quotas, writes atomically with `0600` permissions from creation, and returns
    /// a concise statusline string to echo back to Claude Code.
    public static func ingestStatusLineStdin(
        _ rawData: Data,
        to snapshotURL: URL = defaultSnapshotURL,
        now: Date = Date()
    ) throws -> String {
        let incoming = try parseExternalStatusLine(jsonData: rawData, now: now)

        // Load existing still-valid cached buckets so partial/empty statusLine updates preserve them.
        var existingBuckets: [QuotaBucket] = []
        var existingCredits: QuotaCredits?
        if let existingData = try? Data(contentsOf: snapshotURL),
           let existingSnap = try? parseSanitizedCache(jsonData: existingData, now: now) {
            existingBuckets = existingSnap.activeBuckets(asOf: now)
            existingCredits = existingSnap.credits
        }

        // Merge by bucket id: fresh incoming buckets override matching ids; unexpired existing ones survive.
        var mergedById: [String: QuotaBucket] = [:]
        var orderedIds: [String] = []
        for b in existingBuckets {
            mergedById[b.id] = b
            orderedIds.append(b.id)
        }
        for b in incoming.activeBuckets(asOf: now) {
            if mergedById[b.id] == nil {
                orderedIds.append(b.id)
            }
            mergedById[b.id] = b
        }

        let mergedBuckets = orderedIds.compactMap { mergedById[$0] }
        let mergedCredits = incoming.credits ?? existingCredits

        // If neither incoming nor existing has any valid bucket, avoid overwriting with an empty file.
        if !mergedBuckets.isEmpty || mergedCredits != nil {
            let persisted = SanitizedCachePayload(
                updatedAt: now.timeIntervalSince1970,
                credits: mergedCredits.map(PersistedCredits.init),
                buckets: mergedBuckets.map {
                    SanitizedCachePayload.Bucket(
                        id: $0.id,
                        group: $0.group,
                        label: $0.label,
                        remainingPercent: $0.remainingPercent,
                        resetAt: $0.resetAt?.timeIntervalSince1970
                    )
                }
            )
            let encoded = try JSONEncoder().encode(persisted)
            try writeAtomicRestrictive(data: encoded, to: snapshotURL)
        }

        let mergedSnapshot = ProviderQuotaSnapshot(
            providerName: "Claude Code",
            shortCode: "CLD",
            buckets: mergedBuckets,
            credits: mergedCredits,
            status: mergedBuckets.isEmpty ? .unavailable(.claudeNoRateLimits) : .ok,
            updatedAt: now
        )

        let rings = mergedSnapshot.windowRings(displayPrefix: "Claude", language: .english, asOf: now)
        if mergedSnapshot.status == .ok, !rings.isEmpty {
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

    /// Creates a unique sibling temp file with strict `0600` mode from birth, writes all bytes,
    /// `fsync`s, and atomically replaces `destination` via `rename(2)`.
    private static func writeAtomicRestrictive(data: Data, to destination: URL) throws {
        let dir = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let tmpURL = dir.appendingPathComponent(".claude-usage-\(UUID().uuidString).tmp")
        let fd = Darwin.open(tmpURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard fd >= 0 else {
            throw CacheWriteError.openFailed(errno)
        }

        var moved = false
        defer {
            if !moved {
                _ = Darwin.unlink(tmpURL.path)
            }
        }

        do {
            try data.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return }
                var offset = 0
                while offset < rawBuf.count {
                    let written = Darwin.write(fd, base.advanced(by: offset), rawBuf.count - offset)
                    if written > 0 {
                        offset += written
                    } else if written < 0 && errno == EINTR {
                        continue
                    } else {
                        throw CacheWriteError.writeFailed(errno)
                    }
                }
            }
            _ = Darwin.fsync(fd)
            _ = Darwin.close(fd)
        } catch {
            _ = Darwin.close(fd)
            throw error
        }

        if Darwin.rename(tmpURL.path, destination.path) != 0 {
            throw CacheWriteError.renameFailed(errno)
        }
        moved = true
    }

    // MARK: - Internal Sanitized Cache Schema (Strictly Allowlisted)

    struct PersistedCredits: Codable {
        let kind: String
        let used: Double?
        let limit: Double?

        init(_ credits: QuotaCredits) {
            switch credits {
            case .extraUsage(let used, let limit):
                self.kind = "extra"
                self.used = used
                self.limit = limit
            case .unlimited:
                self.kind = "unlimited"
                self.used = nil
                self.limit = nil
            case .balance:
                self.kind = "extra"
                self.used = nil
                self.limit = nil
            }
        }

        var domainValue: QuotaCredits? {
            switch kind {
            case "extra": return .extraUsage(used: used, limit: limit)
            case "unlimited": return .unlimited
            default: return nil
            }
        }
    }

    struct SanitizedCachePayload: Codable {
        struct Bucket: Codable {
            let id: String
            let group: String
            let label: String
            let remainingPercent: Double
            let resetAt: Double?
        }

        let updatedAt: Double
        let credits: PersistedCredits?
        let buckets: [Bucket]
    }

    private static let allowedBucketIDs: Set<String> = [
        "claude-5h",
        "claude-weekly",
        "claude-weekly-opus",
        "claude-weekly-sonnet"
    ]

    public static func parseSanitizedCache(jsonData: Data, now: Date = Date()) throws -> ProviderQuotaSnapshot {
        let cached = try JSONDecoder().decode(SanitizedCachePayload.self, from: jsonData)
        guard let updatedDate = TimestampGuard.validatedDate(fromEpoch: cached.updatedAt) else {
            return ProviderQuotaSnapshot(
                providerName: "Claude Code",
                shortCode: "CLD",
                status: .unavailable(.claudeWaitingForSession),
                updatedAt: now
            )
        }

        let cacheAge = now.timeIntervalSince(updatedDate)
        let activeBuckets = cached.buckets.compactMap { b -> QuotaBucket? in
            guard allowedBucketIDs.contains(b.id), b.remainingPercent.isFinite else { return nil }
            let resetDate = b.resetAt.flatMap(TimestampGuard.validatedDate(fromEpoch:))
            if let resetDate {
                if resetDate <= now { return nil }
            } else if cacheAge > maxUndatedCacheAgeSeconds {
                // Enforce bounded TTL when no reset timestamp was supplied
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
            buckets: activeBuckets,
            credits: cached.credits?.domainValue,
            status: activeBuckets.isEmpty ? .unavailable(.claudeWaitingForSession) : .ok,
            updatedAt: updatedDate
        )
    }

    // MARK: - External StatusLine & Usage Schema (Never Decodes Internal Cache)

    struct StatusLineEnvelope: Decodable {
        let rateLimits: RateLimitsBlock?
        let fiveHour: WindowMetric?
        let sevenDay: WindowMetric?
        let sevenDayOpus: WindowMetric?
        let sevenDaySonnet: WindowMetric?
        let extraUsage: ExtraUsageBlock?

        enum CodingKeys: String, CodingKey {
            case rateLimits = "rate_limits"
            case fiveHour = "five_hour"
            case sevenDay = "seven_day"
            case sevenDayOpus = "seven_day_opus"
            case sevenDaySonnet = "seven_day_sonnet"
            case extraUsage = "extra_usage"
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
            let val = usedPercentage ?? utilization
            guard let val, val.isFinite else { return nil }
            return val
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
        case date(Date)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let num = try? container.decode(Double.self) {
                if let valid = TimestampGuard.validatedDate(fromEpoch: num) {
                    self = .date(valid)
                    return
                }
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Out-of-range epoch timestamp")
            }
            if let str = try? container.decode(String.self),
               let parsed = Self.parseISO(str),
               let valid = TimestampGuard.validatedDate(parsed) {
                self = .date(valid)
                return
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported resets_at format")
        }

        var value: Date {
            switch self {
            case .date(let d): return d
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

    public static func parseExternalStatusLine(jsonData: Data, now: Date = Date()) throws -> ProviderQuotaSnapshot {
        let payload = try JSONDecoder().decode(StatusLineEnvelope.self, from: jsonData)
        let fiveHour = payload.rateLimits?.fiveHour ?? payload.fiveHour
        let sevenDay = payload.rateLimits?.sevenDay ?? payload.sevenDay
        let sevenDayOpus = payload.rateLimits?.sevenDayOpus ?? payload.sevenDayOpus
        let sevenDaySonnet = payload.rateLimits?.sevenDaySonnet ?? payload.sevenDaySonnet

        var buckets: [QuotaBucket] = []

        func appendWindow(id: String, group: String, label: String, metric: WindowMetric?) {
            guard let metric, let used = metric.usedPercentValue else { return }
            let resetDate = metric.resetsAt?.value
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

        var creditsValue: QuotaCredits?
        if let extra = payload.extraUsage, extra.isEnabled == true {
            let used = extra.usedCredits.flatMap { $0.isFinite ? $0 : nil }
            let limit = extra.monthlyLimit.flatMap { $0.isFinite ? $0 : nil }
            creditsValue = .extraUsage(used: used, limit: limit)
        }

        return ProviderQuotaSnapshot(
            providerName: "Claude Code",
            shortCode: "CLD",
            buckets: buckets,
            credits: creditsValue,
            status: buckets.isEmpty ? .unavailable(.claudeNoRateLimits) : .ok,
            updatedAt: now
        )
    }
}
