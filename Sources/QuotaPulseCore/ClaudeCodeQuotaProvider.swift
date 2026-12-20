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
    /// Maximum tolerated forward clock skew on cached timestamps (60 seconds).
    private static let maxAllowedFutureSkewSeconds: TimeInterval = 60
    /// Bounded cache file read size cap (1 MiB, matching CLIResolver).
    public static let maxCacheFileBytes: Int = CLIResolver.defaultMaxStdoutBytes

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

        do {
            let data = try Self.readBoundedRegularFile(at: snapshotURL, maxBytes: Self.maxCacheFileBytes)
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
        } catch CacheReadError.notFound {
            return ProviderQuotaSnapshot(
                providerName: "Claude Code",
                shortCode: "CLD",
                status: .unavailable(.claudeNeedsStatusLine),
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

    // MARK: - Sanitized StatusLine Bridge (`--claude-statusline`)

    private enum CacheReadError: Error, Sendable {
        case notFound
        case notRegularFile
        case sizeLimitExceeded
        case readFailed(Int32)
    }

    public enum CacheWriteError: Error, Sendable {
        case directoryOpenFailed(Int32)
        case directoryPermissionFailed(Int32)
        case lockFailed(Int32)
        case openFailed(Int32)
        case writeFailed(Int32)
        case syncFailed(Int32)
        case closeFailed(Int32)
        case renameFailed(Int32)
    }

    private enum CreditsUpdate: Sendable, Equatable {
        case unchanged
        case disabled
        case enabled(QuotaCredits)
    }

    private struct ObservedBucket: Sendable {
        let bucket: QuotaBucket
        let observedAt: Date
    }

    /// Reads a regular file safely without following symlinks (`O_NOFOLLOW`) or blocking on FIFOs (`O_NONBLOCK`),
    /// enforcing `maxBytes`.
    private static func readBoundedRegularFile(at url: URL, maxBytes: Int) throws -> Data {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0 {
            if errno == ENOENT {
                throw CacheReadError.notFound
            }
            throw CacheReadError.readFailed(errno)
        }
        return try readBoundedRegularFile(fd: fd, maxBytes: maxBytes)
    }

    /// Reads a regular file anchored to a verified non-symlink directory descriptor (`dirFd`),
    /// avoiding parent-path TOCTOU and blocking FIFOs (`O_NOFOLLOW | O_NONBLOCK`).
    private static func readBoundedRegularFile(dirFd: Int32, fileName: String, maxBytes: Int) throws -> Data {
        let fd = Darwin.openat(dirFd, fileName, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0 {
            if errno == ENOENT {
                throw CacheReadError.notFound
            }
            throw CacheReadError.readFailed(errno)
        }
        return try readBoundedRegularFile(fd: fd, maxBytes: maxBytes)
    }

    private static func readBoundedRegularFile(fd: Int32, maxBytes: Int) throws -> Data {
        defer { _ = Darwin.close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            throw CacheReadError.notRegularFile
        }
        guard st.st_size >= 0, st.st_size <= Int64(maxBytes) else {
            throw CacheReadError.sizeLimitExceeded
        }

        var data = Data()
        data.reserveCapacity(min(Int(st.st_size), maxBytes))

        let readError: CacheReadError? = withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 8192) { buf in
            guard let base = buf.baseAddress else { return .readFailed(ENOMEM) }
            while true {
                let n = Darwin.read(fd, base, buf.count)
                if n > 0 {
                    if data.count + n > maxBytes {
                        return .sizeLimitExceeded
                    }
                    data.append(base, count: n)
                } else if n == 0 {
                    return nil
                } else if errno == EINTR {
                    continue
                } else {
                    return .readFailed(errno)
                }
            }
        }
        if let readError {
            throw readError
        }
        return data
    }

    /// Opens `dir` without following symlinks (`O_DIRECTORY | O_NOFOLLOW`) and hardens permissions via `fchmod`.
    private static func openSafeCacheDirectory(_ dir: URL) throws -> Int32 {
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let dirFd = Darwin.open(dir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard dirFd >= 0 else {
            throw CacheWriteError.directoryOpenFailed(errno)
        }

        // Harden pre-existing dedicated QuotaPulse cache directory safely via fd without altering shared dirs like /tmp.
        if dir.lastPathComponent == "io.github.sumingcheng.QuotaPulse" {
            if Darwin.fchmod(dirFd, S_IRWXU) != 0 {
                let err = errno
                _ = Darwin.close(dirFd)
                throw CacheWriteError.directoryPermissionFailed(err)
            }
        }
        return dirFd
    }

    private static func lockDirectoryExclusive(_ dirFd: Int32) throws {
        while true {
            if flock(dirFd, LOCK_EX) == 0 {
                return
            }
            if errno == EINTR {
                continue
            }
            throw CacheWriteError.lockFailed(errno)
        }
    }

    /// Accepts ONLY external Claude Code `statusLine` stdin JSON (never decodes internal cache schema),
    /// merges fresh windows with any still-unexpired cached windows so partial/empty session ticks
    /// never wipe valid quotas or extend undated TTLs, writes atomically with `0600` permissions under
    /// an advisory directory `flock`, and returns a concise statusline string to echo back to Claude Code.
    public static func ingestStatusLineStdin(
        _ rawData: Data,
        to snapshotURL: URL = defaultSnapshotURL,
        now: Date = Date()
    ) throws -> String {
        let parsedIncoming = try parseExternalStatusLineDetailed(jsonData: rawData, now: now)
        let incomingActive = parsedIncoming.snapshot.activeBuckets(asOf: now)

        let dir = snapshotURL.deletingLastPathComponent()
        let dirFd = try openSafeCacheDirectory(dir)
        defer { _ = Darwin.close(dirFd) }

        try lockDirectoryExclusive(dirFd)
        defer { _ = flock(dirFd, LOCK_UN) }

        // Load existing still-valid cached buckets anchored to `dirFd` (zero parent-path TOCTOU, non-blocking).
        var existingObserved: [ObservedBucket] = []
        var existingCredits: QuotaCredits?
        var existingUpdatedAt: Date = now
        if let existingData = try? readBoundedRegularFile(
            dirFd: dirFd,
            fileName: snapshotURL.lastPathComponent,
            maxBytes: maxCacheFileBytes
        ),
           let existingParsed = try? parseSanitizedCacheDetailed(jsonData: existingData, now: now) {
            existingObserved = existingParsed.observedBuckets
            existingCredits = existingParsed.credits
            existingUpdatedAt = existingParsed.updatedAt
        }

        // Merge by bucket id: fresh incoming buckets override matching ids with `observedAt = now`;
        // untouched unexpired existing buckets retain their original `observedAt` so undated TTLs never extend forever.
        var mergedById: [String: ObservedBucket] = [:]
        var orderedIds: [String] = []
        for entry in existingObserved {
            mergedById[entry.bucket.id] = entry
            orderedIds.append(entry.bucket.id)
        }
        for b in incomingActive {
            if mergedById[b.id] == nil {
                orderedIds.append(b.id)
            }
            mergedById[b.id] = ObservedBucket(bucket: b, observedAt: now)
        }

        let mergedEntries = orderedIds.compactMap { mergedById[$0] }
        let mergedBuckets = mergedEntries.map(\.bucket)

        let mergedCredits: QuotaCredits?
        let creditsChanged: Bool
        switch parsedIncoming.creditsUpdate {
        case .unchanged:
            mergedCredits = existingCredits
            creditsChanged = false
        case .disabled:
            mergedCredits = nil
            creditsChanged = (existingCredits != nil)
        case .enabled(let newCredits):
            mergedCredits = newCredits
            creditsChanged = (existingCredits != newCredits)
        }

        // Persist when new bucket observations arrive or credits changed (never rewrite on no-op empty turns).
        let shouldPersist = !incomingActive.isEmpty || creditsChanged
        if shouldPersist && (!mergedBuckets.isEmpty || mergedCredits != nil || creditsChanged) {
            let persistedUpdatedAt = incomingActive.isEmpty ? existingUpdatedAt : now
            let persisted = SanitizedCachePayload(
                updatedAt: persistedUpdatedAt.timeIntervalSince1970,
                credits: mergedCredits.map(PersistedCredits.init),
                buckets: mergedEntries.map { entry in
                    SanitizedCachePayload.Bucket(
                        id: entry.bucket.id,
                        group: entry.bucket.group,
                        label: entry.bucket.label,
                        remainingPercent: entry.bucket.remainingPercent,
                        resetAt: entry.bucket.resetAt?.timeIntervalSince1970,
                        observedAt: entry.observedAt.timeIntervalSince1970
                    )
                }
            )
            let encoded = try JSONEncoder().encode(persisted)
            try writeAtomicRestrictive(data: encoded, dirFd: dirFd, fileName: snapshotURL.lastPathComponent)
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

    /// Creates a unique sibling temp file inside `dirFd` with strict `0600` mode from birth, writes all bytes,
    /// verifies `fsync` and `close`, and atomically replaces `fileName` via `renameat(2)`.
    private static func writeAtomicRestrictive(data: Data, dirFd: Int32, fileName: String) throws {
        let tmpName = ".claude-usage-\(UUID().uuidString).tmp"
        let fd = Darwin.openat(dirFd, tmpName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard fd >= 0 else {
            throw CacheWriteError.openFailed(errno)
        }

        var moved = false
        var fdClosed = false
        defer {
            if !fdClosed {
                _ = Darwin.close(fd)
            }
            if !moved {
                _ = Darwin.unlinkat(dirFd, tmpName, 0)
            }
        }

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

        if Darwin.fsync(fd) != 0 {
            throw CacheWriteError.syncFailed(errno)
        }
        fdClosed = true
        if Darwin.close(fd) != 0 {
            throw CacheWriteError.closeFailed(errno)
        }

        if Darwin.renameat(dirFd, tmpName, dirFd, fileName) != 0 {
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
            let observedAt: Double?

            init(
                id: String,
                group: String,
                label: String,
                remainingPercent: Double,
                resetAt: Double?,
                observedAt: Double? = nil
            ) {
                self.id = id
                self.group = group
                self.label = label
                self.remainingPercent = remainingPercent
                self.resetAt = resetAt
                self.observedAt = observedAt
            }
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

    private struct ParsedCacheDetails {
        let updatedAt: Date
        let credits: QuotaCredits?
        let observedBuckets: [ObservedBucket]
    }

    private static func parseSanitizedCacheDetailed(jsonData: Data, now: Date) throws -> ParsedCacheDetails {
        let cached = try JSONDecoder().decode(SanitizedCachePayload.self, from: jsonData)
        guard let updatedDate = TimestampGuard.validatedDate(fromEpoch: cached.updatedAt),
              updatedDate.timeIntervalSince(now) <= maxAllowedFutureSkewSeconds else {
            return ParsedCacheDetails(updatedAt: now, credits: nil, observedBuckets: [])
        }

        let observedBuckets = cached.buckets.compactMap { b -> ObservedBucket? in
            guard allowedBucketIDs.contains(b.id), b.remainingPercent.isFinite else { return nil }
            let bucketObserved = b.observedAt.flatMap(TimestampGuard.validatedDate(fromEpoch:)) ?? updatedDate
            let resetDate = b.resetAt.flatMap(TimestampGuard.validatedDate(fromEpoch:))
            if let resetDate {
                if resetDate <= now { return nil }
            } else {
                // Reject future-skewed or expired undated observations (strict 6h TTL).
                let age = now.timeIntervalSince(bucketObserved)
                if age < -maxAllowedFutureSkewSeconds || age > maxUndatedCacheAgeSeconds {
                    return nil
                }
            }
            let bucket = QuotaBucket(
                id: b.id,
                group: b.group,
                label: b.label,
                remainingPercent: b.remainingPercent,
                resetAt: resetDate
            )
            return ObservedBucket(bucket: bucket, observedAt: bucketObserved)
        }

        return ParsedCacheDetails(
            updatedAt: updatedDate,
            credits: cached.credits?.domainValue,
            observedBuckets: observedBuckets
        )
    }

    public static func parseSanitizedCache(jsonData: Data, now: Date = Date()) throws -> ProviderQuotaSnapshot {
        let details = try parseSanitizedCacheDetailed(jsonData: jsonData, now: now)
        let activeBuckets = details.observedBuckets.map(\.bucket)
        return ProviderQuotaSnapshot(
            providerName: "Claude Code",
            shortCode: "CLD",
            buckets: activeBuckets,
            credits: details.credits,
            status: activeBuckets.isEmpty ? .unavailable(.claudeWaitingForSession) : .ok,
            updatedAt: details.updatedAt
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

    /// Lenient timestamp decoder: invalid or out-of-range `resets_at` values resolve to `nil`
    /// instead of aborting the entire `StatusLineEnvelope` decode.
    enum FlexibleTimestamp: Decodable {
        case date(Date?)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                self = .date(nil)
                return
            }
            if let num = try? container.decode(Double.self) {
                self = .date(TimestampGuard.validatedDate(fromEpoch: num))
                return
            }
            if let str = try? container.decode(String.self) {
                let parsed = TimestampGuard.parseISO8601(str).flatMap(TimestampGuard.validatedDate)
                self = .date(parsed)
                return
            }
            self = .date(nil)
        }

        var value: Date? {
            switch self {
            case .date(let d): return d
            }
        }
    }

    private struct ParsedExternalStatusLine {
        let snapshot: ProviderQuotaSnapshot
        let creditsUpdate: CreditsUpdate
    }

    private static func parseExternalStatusLineDetailed(
        jsonData: Data,
        now: Date = Date()
    ) throws -> ParsedExternalStatusLine {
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

        let creditsUpdate: CreditsUpdate
        let creditsValue: QuotaCredits?
        if let extra = payload.extraUsage {
            if extra.isEnabled == true {
                let used = extra.usedCredits.flatMap { $0.isFinite ? $0 : nil }
                let limit = extra.monthlyLimit.flatMap { $0.isFinite ? $0 : nil }
                let val = QuotaCredits.extraUsage(used: used, limit: limit)
                creditsUpdate = .enabled(val)
                creditsValue = val
            } else if extra.isEnabled == false {
                creditsUpdate = .disabled
                creditsValue = nil
            } else {
                creditsUpdate = .unchanged
                creditsValue = nil
            }
        } else {
            creditsUpdate = .unchanged
            creditsValue = nil
        }

        let snapshot = ProviderQuotaSnapshot(
            providerName: "Claude Code",
            shortCode: "CLD",
            buckets: buckets,
            credits: creditsValue,
            status: buckets.isEmpty ? .unavailable(.claudeNoRateLimits) : .ok,
            updatedAt: now
        )
        return ParsedExternalStatusLine(snapshot: snapshot, creditsUpdate: creditsUpdate)
    }

    public static func parseExternalStatusLine(jsonData: Data, now: Date = Date()) throws -> ProviderQuotaSnapshot {
        try parseExternalStatusLineDetailed(jsonData: jsonData, now: now).snapshot
    }
}
