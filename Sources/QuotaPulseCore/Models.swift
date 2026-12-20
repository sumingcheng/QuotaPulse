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
}

public enum QuotaProviderStatus: Sendable, Equatable {
    case idle
    case loading
    case ok
    case notInstalled
    case unavailable(String)
    case error(String)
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
    public let creditsNote: String?
    public let status: QuotaProviderStatus
    public let updatedAt: Date?

    /// Headline remaining percentage shown in the menu bar:
    /// lowest remaining percentage across active buckets so bottlenecks surface immediately.
    public var headlineRemainingPercent: Int? {
        guard !buckets.isEmpty else { return nil }
        guard let minVal = buckets.map(\.remainingPercent).min() else { return nil }
        return Int(minVal.rounded())
    }

    /// True when this provider should be shown in the UI (hides providers that are not installed locally).
    public var isVisibleInUI: Bool {
        status != .notInstalled
    }

    /// Builds one ring per active rolling window (e.g., `5h` and `周`).
    /// Windows that the provider does not enforce (e.g., Codex PRO without a 5h cap) are omitted automatically.
    public func windowRings(displayPrefix: String? = nil) -> [QuotaWindowRing] {
        guard status != .notInstalled else { return [] }
        let prefix = displayPrefix ?? shortCode

        guard status == .ok, !buckets.isEmpty else {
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

        // Preserve canonical window order: 5h -> Daily -> Weekly -> any custom window
        var grouped: [String: [QuotaBucket]] = [:]
        var keyOrder: [String] = []

        for bucket in buckets {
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
            // Pick the tightest remaining % in this window; tie-break by earliest reset time
            let tightest = items.min { a, b in
                if abs(a.remainingPercent - b.remainingPercent) > 0.01 {
                    return a.remainingPercent < b.remainingPercent
                }
                switch (a.resetAt, b.resetAt) {
                case let (da?, db?): return da < db
                case (_?, nil): return true
                default: return false
                }
            }
            let suffix = Self.shortWindowDisplay(key)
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

    private static func shortWindowDisplay(_ key: String) -> String {
        switch key {
        case "5h": return "5h"
        case "daily": return "日"
        case "weekly": return "周"
        default: return key
        }
    }

    public init(
        providerName: String,
        shortCode: String,
        planBadge: String? = nil,
        buckets: [QuotaBucket] = [],
        creditsNote: String? = nil,
        status: QuotaProviderStatus = .idle,
        updatedAt: Date? = nil
    ) {
        self.providerName = providerName
        self.shortCode = shortCode
        self.planBadge = planBadge
        self.buckets = buckets
        self.creditsNote = creditsNote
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

// MARK: - User Preferences

public enum MenuBarStyle: String, CaseIterable, Sendable, Identifiable {
    case icon
    case stacked
    case standard
    case compact

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .icon: return "仅图标"
        case .stacked: return "双行数值"
        case .standard: return "标准单行"
        case .compact: return "紧凑单行"
        }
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
