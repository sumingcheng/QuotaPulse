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
        var minVal: Double?
        for bucket in buckets where !bucket.isExpired(asOf: now) {
            if let current = minVal {
                if bucket.remainingPercent < current {
                    minVal = bucket.remainingPercent
                }
            } else {
                minVal = bucket.remainingPercent
            }
        }
        return minVal.map { Int($0.rounded()) }
    }

    public var headlineRemainingPercent: Int? {
        headlineRemainingPercent(asOf: Date())
    }

    /// True when this provider should be shown in the UI (hides providers that are not installed or not configured yet).
    public var isVisibleInUI: Bool {
        switch status {
        case .notInstalled, .unavailable:
            return false
        case .idle, .loading, .ok, .error:
            return true
        }
    }

    /// Builds one ring per active (unexpired) rolling window (e.g., `5h` and `7d` / `周`).
    /// Windows that the provider does not enforce (e.g., Codex PRO without a 5h cap) are omitted automatically.
    public func windowRings(
        displayPrefix: String? = nil,
        language: ResolvedLanguage = .currentSystem(),
        asOf now: Date = Date()
    ) -> [QuotaWindowRing] {
        guard isVisibleInUI else { return [] }
        let prefix = displayPrefix ?? shortCode

        let active = activeBuckets(asOf: now)
        guard status == .ok, !active.isEmpty else {
            if status == .ok {
                return []
            }
            return [
                QuotaWindowRing(
                    id: "\(shortCode.lowercased())-status",
                    windowKey: "status",
                    title: prefix,
                    remainingPercent: nil,
                    resetAt: nil,
                    detailBuckets: [],
                    status: status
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
            rings.reserveCapacity(active.count)
            let codePrefix = shortCode.lowercased()
            for (groupIndex, group) in groupOrder.enumerated() {
                let groupBuckets = active.filter { $0.group == group }
                let groupPrefix = L10n.agyGroupPrefix(group, language)
                let groupSlug = Self.slugify(group)
                Self.appendWindowRings(
                    for: groupBuckets,
                    idPrefix: "\(codePrefix)-g\(groupIndex)-\(groupSlug)",
                    titlePrefix: groupPrefix,
                    language: language,
                    into: &rings
                )
            }
            return rings
        }

        var rings: [QuotaWindowRing] = []
        rings.reserveCapacity(active.count)
        Self.appendWindowRings(
            for: active,
            idPrefix: shortCode.lowercased(),
            titlePrefix: prefix,
            language: language,
            into: &rings
        )
        return rings
    }

    private static func appendWindowRings(
        for buckets: [QuotaBucket],
        idPrefix: String,
        titlePrefix: String,
        language: ResolvedLanguage,
        into rings: inout [QuotaWindowRing]
    ) {
        var grouped: [String: [QuotaBucket]] = [:]
        var keyOrder: [String] = []
        keyOrder.reserveCapacity(buckets.count)

        for bucket in buckets {
            let key = normalizedWindowKey(bucket.label)
            if grouped[key] == nil {
                keyOrder.append(key)
            }
            grouped[key, default: []].append(bucket)
        }

        let sortedKeys = keyOrder.sorted { lhs, rhs in
            let lr = windowSortRank(lhs)
            let rr = windowSortRank(rhs)
            if lr != rr { return lr < rr }
            return lhs < rhs
        }

        for key in sortedKeys {
            guard let items = grouped[key], !items.isEmpty else { continue }
            let tightest = tightestBucket(in: items)
            let suffix = L10n.shortWindow(key, language)
            rings.append(
                QuotaWindowRing(
                    id: "\(idPrefix)-\(key)",
                    windowKey: key,
                    title: "\(titlePrefix) \(suffix)",
                    remainingPercent: tightest?.remainingPercent,
                    resetAt: tightest?.resetAt,
                    detailBuckets: items,
                    status: .ok
                )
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
        out.reserveCapacity(lower.utf8.count)
        var prevDash = false
        for scalar in lower.unicodeScalars {
            let v = scalar.value
            let isAlnum = (v >= 0x30 && v <= 0x39)
                || (v >= 0x61 && v <= 0x7A)
                || (v >= 0x80 && (scalar.properties.isAlphabetic || scalar.properties.numericType != nil))
            if isAlnum {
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

    /// Allocation-free, thread-safe RFC 3339 / ISO 8601 internet date-time parser (up to 64 UTF-8 bytes).
    /// Supports fractional seconds up to 9 digits (nanosecond precision into `Double`), `Z`/`z`, and
    /// `±HH:MM` / `±HHMM` / `±HH` offsets without instantiating `ISO8601DateFormatter` on hot paths.
    public static func parseISO8601(_ str: String) -> Date? {
        let bytes = str.utf8
        let count = bytes.count
        guard count >= 20, count <= 64 else { return nil }

        var idx = bytes.startIndex
        let end = bytes.endIndex

        @inline(__always)
        func consumeDigit() -> Int? {
            guard idx < end else { return nil }
            let b = bytes[idx]
            guard b >= 0x30, b <= 0x39 else { return nil }
            idx = bytes.index(after: idx)
            return Int(b - 0x30)
        }

        @inline(__always)
        func consume2Digits() -> Int? {
            guard let a = consumeDigit(), let b = consumeDigit() else { return nil }
            return a * 10 + b
        }

        @inline(__always)
        func consumeByte(_ expected: UInt8) -> Bool {
            guard idx < end, bytes[idx] == expected else { return false }
            idx = bytes.index(after: idx)
            return true
        }

        guard let y1 = consumeDigit(), let y2 = consumeDigit(),
              let y3 = consumeDigit(), let y4 = consumeDigit(),
              consumeByte(0x2D), // '-'
              let month = consume2Digits(),
              consumeByte(0x2D), // '-'
              let day = consume2Digits(),
              idx < end, (bytes[idx] == 0x54 || bytes[idx] == 0x74) // 'T' or 't'
        else {
            return nil
        }
        idx = bytes.index(after: idx)

        guard let hour = consume2Digits(),
              consumeByte(0x3A), // ':'
              let minute = consume2Digits(),
              consumeByte(0x3A), // ':'
              let second = consume2Digits()
        else {
            return nil
        }

        let year = y1 * 1000 + y2 * 100 + y3 * 10 + y4
        guard month >= 1, month <= 12,
              hour >= 0, hour <= 23,
              minute >= 0, minute <= 59,
              second >= 0, second <= 59 else {
            return nil
        }

        let maxDay: Int
        switch month {
        case 1, 3, 5, 7, 8, 10, 12:
            maxDay = 31
        case 4, 6, 9, 11:
            maxDay = 30
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
            maxDay = isLeap ? 29 : 28
        default:
            return nil
        }
        guard day >= 1, day <= maxDay else { return nil }

        // Optional fractional seconds (e.g. `.123`, `.123456789`)
        var fractionalSeconds = 0.0
        if idx < end, bytes[idx] == 0x2E { // '.'
            idx = bytes.index(after: idx)
            guard let firstDigit = consumeDigit() else { return nil }
            fractionalSeconds = Double(firstDigit) * 0.1
            var scale = 0.01
            var digitsRead = 1
            while idx < end {
                let b = bytes[idx]
                guard b >= 0x30, b <= 0x39 else { break }
                idx = bytes.index(after: idx)
                if digitsRead < 9 {
                    fractionalSeconds += Double(b - 0x30) * scale
                    scale *= 0.1
                }
                digitsRead += 1
            }
        }

        // Mandatory timezone designator (`Z`/`z` or `±HH:MM` / `±HHMM` / `±HH`)
        guard idx < end else { return nil }
        let tzByte = bytes[idx]
        idx = bytes.index(after: idx)

        let tzOffsetSeconds: Int
        if tzByte == 0x5A || tzByte == 0x7A { // 'Z' or 'z'
            guard idx == end else { return nil }
            tzOffsetSeconds = 0
        } else if tzByte == 0x2B || tzByte == 0x2D { // '+' or '-'
            let sign = (tzByte == 0x2B) ? 1 : -1
            guard let tzHour = consume2Digits(), tzHour <= 23 else { return nil }
            let tzMin: Int
            if idx == end {
                tzMin = 0
            } else {
                if bytes[idx] == 0x3A { // optional ':'
                    idx = bytes.index(after: idx)
                }
                guard let parsedMin = consume2Digits(), parsedMin <= 59, idx == end else {
                    return nil
                }
                tzMin = parsedMin
            }
            tzOffsetSeconds = sign * (tzHour * 3600 + tzMin * 60)
        } else {
            return nil
        }

        // Proleptic Gregorian civil date -> days since Unix epoch (1970-01-01)
        let adjYear = month <= 2 ? year - 1 : year
        let era = (adjYear >= 0 ? adjYear : adjYear - 399) / 400
        let yoe = adjYear - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146_097 + doe - 719_468

        let wholeSeconds = Double(days) * 86_400.0 + Double(hour * 3600 + minute * 60 + second - tzOffsetSeconds)
        return Date(timeIntervalSince1970: wholeSeconds + fractionalSeconds)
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

public enum AppAppearance: String, CaseIterable, Sendable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        L10n.appearanceOption(self, .currentSystem())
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

// MARK: - CLI Launch Mode Parsing

public enum LaunchModeError: Error, Equatable, Sendable {
    case missingOutputDir(flag: String)
    case conflictingModes

    public var usageMessage: String {
        switch self {
        case .missingOutputDir(let flag):
            return "Usage: QuotaPulse \(flag) <output-dir>"
        case .conflictingModes:
            return "Usage: QuotaPulse [--claude-statusline | --probe | --render-preview <output-dir> | --render-settings-preview <output-dir>]"
        }
    }
}

public enum LaunchMode: Equatable, Sendable {
    case gui
    case claudeStatusLine
    case probe
    case renderPreview(outputDir: String)
    case renderSettingsPreview(outputDir: String)

    private static let modeFlags: Set<String> = [
        "--claude-statusline",
        "--probe",
        "--render-preview",
        "--render-settings-preview"
    ]

    /// Parses process arguments (`CommandLine.arguments`, including `argv[0]`) and enforces
    /// mutual exclusion among headless CLI modes while ignoring standard macOS GUI launch flags.
    public static func parse(arguments: [String]) -> Result<LaunchMode, LaunchModeError> {
        let args = Array(arguments.dropFirst())
        var matchedIndices: [(index: Int, flag: String)] = []
        var i = 0
        while i < args.count {
            let token = args[i]
            if modeFlags.contains(token) {
                matchedIndices.append((i, token))
                if (token == "--render-preview" || token == "--render-settings-preview"),
                   i + 1 < args.count,
                   !args[i + 1].hasPrefix("-") {
                    i += 2
                    continue
                }
            }
            i += 1
        }

        if matchedIndices.isEmpty {
            return .success(.gui)
        }
        if matchedIndices.count > 1 {
            return .failure(.conflictingModes)
        }

        let match = matchedIndices[0]
        switch match.flag {
        case "--claude-statusline":
            return .success(.claudeStatusLine)
        case "--probe":
            return .success(.probe)
        case "--render-preview":
            guard match.index + 1 < args.count else {
                return .failure(.missingOutputDir(flag: "--render-preview"))
            }
            let rawPath = args[match.index + 1]
            guard !rawPath.isEmpty, !rawPath.hasPrefix("-") else {
                return .failure(.missingOutputDir(flag: "--render-preview"))
            }
            return .success(.renderPreview(outputDir: rawPath))
        case "--render-settings-preview":
            guard match.index + 1 < args.count else {
                return .failure(.missingOutputDir(flag: "--render-settings-preview"))
            }
            let rawPath = args[match.index + 1]
            guard !rawPath.isEmpty, !rawPath.hasPrefix("-") else {
                return .failure(.missingOutputDir(flag: "--render-settings-preview"))
            }
            return .success(.renderSettingsPreview(outputDir: rawPath))
        default:
            return .success(.gui)
        }
    }
}
