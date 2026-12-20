import Foundation

// MARK: - System Metrics

public enum MemoryPressureLevel: Int, Sendable, Codable, Equatable {
    case normal = 1
    case warning = 2
    case critical = 4

    public var label: String {
        switch self {
        case .normal: return "Normal"
        case .warning: return "Elevated"
        case .critical: return "Critical"
        }
    }
}

public struct CPUMetrics: Sendable, Equatable {
    public let totalPercent: Double
    public let userPercent: Double
    public let systemPercent: Double
    public let idlePercent: Double
    public let coreCount: Int
    public let loadAvg1m: Double
    public let loadAvg5m: Double

    public static let empty = CPUMetrics(
        totalPercent: 0,
        userPercent: 0,
        systemPercent: 0,
        idlePercent: 100,
        coreCount: ProcessInfo.processInfo.processorCount,
        loadAvg1m: 0,
        loadAvg5m: 0
    )

    public init(
        totalPercent: Double,
        userPercent: Double,
        systemPercent: Double,
        idlePercent: Double,
        coreCount: Int,
        loadAvg1m: Double,
        loadAvg5m: Double
    ) {
        self.totalPercent = totalPercent
        self.userPercent = userPercent
        self.systemPercent = systemPercent
        self.idlePercent = idlePercent
        self.coreCount = coreCount
        self.loadAvg1m = loadAvg1m
        self.loadAvg5m = loadAvg5m
    }
}

public struct MemoryMetrics: Sendable, Equatable {
    public let totalBytes: UInt64
    public let usedBytes: UInt64
    public let appBytes: UInt64
    public let wiredBytes: UInt64
    public let compressedBytes: UInt64
    public let cachedBytes: UInt64
    public let pressure: MemoryPressureLevel

    public var usedPercent: Double {
        guard totalBytes > 0 else { return 0 }
        return min(100, max(0, (Double(usedBytes) / Double(totalBytes)) * 100.0))
    }

    public var freeBytes: UInt64 {
        totalBytes > usedBytes ? totalBytes - usedBytes : 0
    }

    public static let empty = MemoryMetrics(
        totalBytes: ProcessInfo.processInfo.physicalMemory,
        usedBytes: 0,
        appBytes: 0,
        wiredBytes: 0,
        compressedBytes: 0,
        cachedBytes: 0,
        pressure: .normal
    )

    public init(
        totalBytes: UInt64,
        usedBytes: UInt64,
        appBytes: UInt64,
        wiredBytes: UInt64,
        compressedBytes: UInt64,
        cachedBytes: UInt64,
        pressure: MemoryPressureLevel
    ) {
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.appBytes = appBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.cachedBytes = cachedBytes
        self.pressure = pressure
    }
}

public struct SystemSnapshot: Sendable, Equatable {
    public let cpu: CPUMetrics
    public let memory: MemoryMetrics
    public let timestamp: Date

    public static let empty = SystemSnapshot(
        cpu: .empty,
        memory: .empty,
        timestamp: .distantPast
    )

    public init(cpu: CPUMetrics, memory: MemoryMetrics, timestamp: Date) {
        self.cpu = cpu
        self.memory = memory
        self.timestamp = timestamp
    }
}

// MARK: - AI Quotas

public struct QuotaBucket: Sendable, Identifiable, Equatable {
    public let id: String
    public let group: String
    public let label: String
    public let remainingPercent: Double
    public let resetAt: Date?

    public init(
        id: String,
        group: String,
        label: String,
        remainingPercent: Double,
        resetAt: Date?
    ) {
        self.id = id
        self.group = group
        self.label = label
        self.remainingPercent = min(100, max(0, remainingPercent))
        self.resetAt = resetAt
    }

    public func isExpired(asOf now: Date) -> Bool {
        guard let resetAt else { return false }
        return resetAt <= now
    }
}

/// Strictly allowlisted, sanitized status reasons (never stores raw CLI stderr or upstream error strings)
/// and localized lazily at display time using the user's selected `AppLanguage`.
public enum QuotaStatusReason: Sendable, Equatable {
    case claudeNeedsStatusLine
    case claudeWaitingForSession
    case claudeCacheCorrupt
    case claudeNoRateLimits
    case agyParseFailed
    case agyNoActiveGroups
    case agyNotSignedIn
    case agyUnsupportedVersion
    case codexEmptyResponse
    case codexNotSignedIn
    case cliTimedOut(tool: String)
    case cliNotFound(tool: String)
    case cliFailed(tool: String, code: Int32)
    case cliLaunchFailed(tool: String)
    case cliOutputLimitExceeded(tool: String)
    case cliIncompleteOutput(tool: String)
    case cliBrokenPipe(tool: String)
    case rpcInitFailed(code: Int?)
    case rpcError(code: Int?)
    case cancelled
}

public enum QuotaCredits: Sendable, Equatable {
    case unlimited
    case balance(String)
    case extraUsage(used: Double?, limit: Double?)
}

public enum QuotaProviderStatus: Sendable, Equatable {
    case idle
    case loading
    case ok
    case notInstalled
    case unavailable(QuotaStatusReason)
    case error(QuotaStatusReason)
}

public struct QuotaWindowRing: Sendable, Identifiable, Equatable {
    public let id: String
    public let windowKey: String
    public let title: String
    public let remainingPercent: Double?
    public let resetAt: Date?
    public let detailBuckets: [QuotaBucket]
    public let status: QuotaProviderStatus

    public init(
        id: String,
        windowKey: String,
        title: String,
        remainingPercent: Double?,
        resetAt: Date?,
        detailBuckets: [QuotaBucket],
        status: QuotaProviderStatus
    ) {
        self.id = id
        self.windowKey = windowKey
        self.title = title
        self.remainingPercent = remainingPercent
        self.resetAt = resetAt
        self.detailBuckets = detailBuckets
        self.status = status
    }
}

public struct ProviderQuotaSnapshot: Sendable, Equatable {
    public let providerName: String
    public let shortCode: String
    public let planBadge: String?
    public let buckets: [QuotaBucket]
    public let credits: QuotaCredits?
    public let status: QuotaProviderStatus
    public let updatedAt: Date?

    /// Returns only unexpired buckets as of `now` so expired low-quota windows never linger as false alerts.
    public func activeBuckets(asOf now: Date = Date()) -> [QuotaBucket] {
        buckets.filter { !$0.isExpired(asOf: now) }
    }

    /// Headline remaining percentage shown in the menu bar and alert evaluation:
    /// lowest remaining percentage across currently active (unexpired) buckets.
    public func headlineRemainingPercent(asOf now: Date = Date()) -> Int? {
        let active = activeBuckets(asOf: now)
        guard !active.isEmpty, let minVal = active.map(\.remainingPercent).min() else { return nil }
        return Int(minVal.rounded())
    }

    public var headlineRemainingPercent: Int? {
        headlineRemainingPercent(asOf: Date())
    }

    /// True when this provider should be shown in the UI (hides providers that are not installed locally).
    public var isVisibleInUI: Bool {
        status != .notInstalled
    }

    /// Builds one ring per active (unexpired) rolling window (e.g., `5h` and `7d` / `周`).
    /// Windows that the provider does not enforce (e.g., Codex PRO without a 5h cap) are omitted automatically.
    public func windowRings(
        displayPrefix: String? = nil,
        language: ResolvedLanguage = .currentSystem(),
        asOf now: Date = Date()
    ) -> [QuotaWindowRing] {
        guard status != .notInstalled else { return [] }
        let prefix = displayPrefix ?? shortCode

        let active = activeBuckets(asOf: now)
        guard status == .ok, !active.isEmpty else {
            let effectiveStatus: QuotaProviderStatus
            if status == .ok {
                effectiveStatus = .unavailable(shortCode == "CLD" ? .claudeWaitingForSession : .agyNoActiveGroups)
            } else {
                effectiveStatus = status
            }
            return [
                QuotaWindowRing(
                    id: "\(shortCode.lowercased())-status",
                    windowKey: "status",
                    title: prefix,
                    remainingPercent: nil,
                    resetAt: nil,
                    detailBuckets: [],
                    status: effectiveStatus
                )
            ]
        }

        // Antigravity maintains independent quota pools per model group (e.g., Gemini vs. Claude / GPT partner models).
        // When multiple active groups exist, render separate rings per pool so a 0% partner pool never hides a 95% Gemini pool.
        var groupOrder: [String] = []
        for bucket in active where !groupOrder.contains(bucket.group) {
            groupOrder.append(bucket.group)
        }

        if shortCode == "AGY", groupOrder.count > 1 {
            var rings: [QuotaWindowRing] = []
            for group in groupOrder {
                let groupBuckets = active.filter { $0.group == group }
                let groupPrefix = L10n.agyGroupPrefix(group, language)
                let groupSlug = Self.slugify(group)

                var grouped: [String: [QuotaBucket]] = [:]
                var keyOrder: [String] = []
                for bucket in groupBuckets {
                    let key = Self.normalizedWindowKey(bucket.label)
                    if grouped[key] == nil {
                        keyOrder.append(key)
                    }
                    grouped[key, default: []].append(bucket)
                }

                let sortedKeys = keyOrder.sorted { lhs, rhs in
                    let lr = Self.windowSortRank(lhs)
                    let rr = Self.windowSortRank(rhs)
                    if lr != rr { return lr < rr }
                    return lhs < rhs
                }

                for key in sortedKeys {
                    guard let items = grouped[key], !items.isEmpty else { continue }
                    let tightest = Self.tightestBucket(in: items)
                    let suffix = L10n.shortWindow(key, language)
                    rings.append(
                        QuotaWindowRing(
                            id: "\(shortCode.lowercased())-\(groupSlug)-\(key)",
                            windowKey: key,
                            title: "\(groupPrefix) \(suffix)",
                            remainingPercent: tightest?.remainingPercent,
                            resetAt: tightest?.resetAt,
                            detailBuckets: items,
                            status: .ok
                        )
                    )
                }
            }
            return rings
        }

        var grouped: [String: [QuotaBucket]] = [:]
        var keyOrder: [String] = []

        for bucket in active {
            let key = Self.normalizedWindowKey(bucket.label)
            if grouped[key] == nil {
                keyOrder.append(key)
            }
            grouped[key, default: []].append(bucket)
        }

        let sortedKeys = keyOrder.sorted { lhs, rhs in
            let lr = Self.windowSortRank(lhs)
            let rr = Self.windowSortRank(rhs)
            if lr != rr { return lr < rr }
            return lhs < rhs
        }

        return sortedKeys.compactMap { key -> QuotaWindowRing? in
            guard let items = grouped[key], !items.isEmpty else { return nil }
            let tightest = Self.tightestBucket(in: items)
            let suffix = L10n.shortWindow(key, language)
            return QuotaWindowRing(
                id: "\(shortCode.lowercased())-\(key)",
                windowKey: key,
                title: "\(prefix) \(suffix)",
                remainingPercent: tightest?.remainingPercent,
                resetAt: tightest?.resetAt,
                detailBuckets: items,
                status: .ok
            )
        }
    }

    private static func tightestBucket(in items: [QuotaBucket]) -> QuotaBucket? {
        items.min { a, b in
            if abs(a.remainingPercent - b.remainingPercent) > 0.01 {
                return a.remainingPercent < b.remainingPercent
            }
            switch (a.resetAt, b.resetAt) {
            case let (da?, db?): return da < db
            case (_?, nil): return true
            default: return false
            }
        }
    }

    private static func slugify(_ raw: String) -> String {
        let lower = raw.lowercased()
        var out = ""
        var prevDash = false
        for scalar in lower.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
                prevDash = false
            } else if !prevDash && !out.isEmpty {
                out.append("-")
                prevDash = true
            }
        }
        while out.hasSuffix("-") {
            out.removeLast()
        }
        return out.isEmpty ? "group" : out
    }

    private static func normalizedWindowKey(_ label: String) -> String {
        switch label.lowercased() {
        case "5h", "5hr", "five hour": return "5h"
        case "weekly", "7d", "week": return "weekly"
        case "daily", "1d", "24h": return "daily"
        default: return label.lowercased()
        }
    }

    private static func windowSortRank(_ key: String) -> Int {
        switch key {
        case "5h": return 0
        case "daily": return 1
        case "weekly": return 2
        default: return 3
        }
    }

    public init(
        providerName: String,
        shortCode: String,
        planBadge: String? = nil,
        buckets: [QuotaBucket] = [],
        credits: QuotaCredits? = nil,
        status: QuotaProviderStatus = .idle,
        updatedAt: Date? = nil
    ) {
        self.providerName = providerName
        self.shortCode = shortCode
        self.planBadge = planBadge
        self.buckets = buckets
        self.credits = credits
        self.status = status
        self.updatedAt = updatedAt
    }

    public static func initial(name: String, shortCode: String) -> ProviderQuotaSnapshot {
        ProviderQuotaSnapshot(
            providerName: name,
            shortCode: shortCode,
            status: .idle
        )
    }
}

// MARK: - Timestamp Validation

public enum TimestampGuard {
    /// Sane Unix timestamp range: 2000-01-01 to 2100-01-01 (guards against malformed `1e30` or overflow epochs).
    public static let minEpochSeconds: Double = 946_684_800
    public static let maxEpochSeconds: Double = 4_102_444_800

    public static func validatedDate(fromEpoch raw: Double) -> Date? {
        guard raw.isFinite, raw > 0 else { return nil }
        let seconds = raw > 10_000_000_000 ? raw / 1000.0 : raw
        guard seconds.isFinite, seconds >= minEpochSeconds, seconds <= maxEpochSeconds else {
            return nil
        }
        return Date(timeIntervalSince1970: seconds)
    }

    public static func validatedDate(_ date: Date) -> Date? {
        let sec = date.timeIntervalSince1970
        guard sec.isFinite, sec >= minEpochSeconds, sec <= maxEpochSeconds else {
            return nil
        }
        return date
    }
}

// MARK: - User Preferences

public enum MenuBarStyle: String, CaseIterable, Sendable, Identifiable {
    case icon
    case stacked
    case standard
    case compact

    public var id: String { rawValue }

    public var displayName: String {
        L10n.menuBarStyleOption(self, .currentSystem())
    }
}

public enum MemoryDisplayUnit: String, CaseIterable, Sendable, Identifiable {
    case percent
    case gigabytes

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .percent: return "%"
        case .gigabytes: return "GB"
        }
    }
}

public enum QuotaRefreshInterval: Int, CaseIterable, Sendable, Identifiable {
    case oneMinute = 60
    case threeMinutes = 180
    case fiveMinutes = 300
    case tenMinutes = 600

    public var id: Int { rawValue }

    public var label: String {
        "\(rawValue / 60)m"
    }
}
