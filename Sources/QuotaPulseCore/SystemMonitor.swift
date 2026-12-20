import Darwin
import Foundation

/// High-performance, allocation-minimal macOS CPU & Memory monitor using Mach kernel C APIs directly.
/// Acquires one Mach host port send-right for the lifetime of the monitor and releases it cleanly in `deinit`.
public final class SystemMonitor: @unchecked Sendable {
    private typealias RawCPUTicks = (user: UInt32, system: UInt32, nice: UInt32, idle: UInt32)

    private let lock = NSLock()
    private let hostPort: host_t
    private var previousTicks: RawCPUTicks?
    private var lastCPUUsage: (total: Double, user: Double, system: Double, idle: Double)?
    private let totalPhysicalMemory: UInt64
    private let pageSize: UInt64
    private let coreCount: Int
    private let pressureMIB: [Int32]

    public init() {
        self.hostPort = mach_host_self()
        self.totalPhysicalMemory = ProcessInfo.processInfo.physicalMemory
        self.coreCount = ProcessInfo.processInfo.processorCount

        var vmPageSize: vm_size_t = 0
        if host_page_size(self.hostPort, &vmPageSize) == KERN_SUCCESS, vmPageSize > 0 {
            self.pageSize = UInt64(vmPageSize)
        } else {
            self.pageSize = 16384 // Apple Silicon default fallback
        }

        // Pre-resolve sysctl MIB OID once to skip kernel name-tree lookup on every sample.
        var mibBuffer = [Int32](repeating: 0, count: 8)
        var mibLen = mibBuffer.count
        if sysctlnametomib("kern.memorystatus_vm_pressure_level", &mibBuffer, &mibLen) == 0, mibLen > 0 {
            self.pressureMIB = Array(mibBuffer.prefix(mibLen))
        } else {
            self.pressureMIB = []
        }

        // Prime CPU tick baseline under lock
        lock.lock()
        self.previousTicks = readRawCPUTicksLocked()
        lock.unlock()
    }

    deinit {
        if hostPort != MACH_PORT_NULL {
            mach_port_deallocate(mach_task_self_, hostPort)
        }
    }

    public func sample() -> SystemSnapshot {
        let cpu = sampleCPU()
        let memory = sampleMemory()
        return SystemSnapshot(cpu: cpu, memory: memory, timestamp: Date())
    }

    // MARK: - CPU (Mach host_statistics HOST_CPU_LOAD_INFO — zero VM page allocations per sample)

    private func sampleCPU() -> CPUMetrics {
        let loads = readLoadAverages()

        lock.lock()
        let current = readRawCPUTicksLocked()
        let prev = previousTicks
        if let current {
            previousTicks = current
        }
        let cachedUsage = lastCPUUsage
        lock.unlock()

        guard let current, let prev else {
            return CPUMetrics(
                totalPercent: cachedUsage?.total ?? 0,
                userPercent: cachedUsage?.user ?? 0,
                systemPercent: cachedUsage?.system ?? 0,
                idlePercent: cachedUsage?.idle ?? 100,
                coreCount: coreCount,
                loadAvg1m: loads.0,
                loadAvg5m: loads.1
            )
        }

        // 32-bit wrapping subtraction handles uptime counter rollover seamlessly across 2–15s intervals.
        let userDelta = UInt64(current.user &- prev.user)
        let sysDelta = UInt64(current.system &- prev.system)
        let niceDelta = UInt64(current.nice &- prev.nice)
        let idleDelta = UInt64(current.idle &- prev.idle)

        let totalDelta = userDelta + sysDelta + niceDelta + idleDelta
        guard totalDelta > 0 else {
            // XNU caches HOST_CPU_LOAD_INFO for ~1s on non-platform binaries; preserve last valid CPU reading
            // instead of flashing 0% when sampled twice within 1 second (e.g. popover click right after a tick).
            return CPUMetrics(
                totalPercent: cachedUsage?.total ?? 0,
                userPercent: cachedUsage?.user ?? 0,
                systemPercent: cachedUsage?.system ?? 0,
                idlePercent: cachedUsage?.idle ?? 100,
                coreCount: coreCount,
                loadAvg1m: loads.0,
                loadAvg5m: loads.1
            )
        }

        let dTotal = Double(totalDelta)
        let userPct = (Double(userDelta + niceDelta) / dTotal) * 100.0
        let sysPct = (Double(sysDelta) / dTotal) * 100.0
        let idlePct = (Double(idleDelta) / dTotal) * 100.0
        let activePct = min(100.0, max(0.0, userPct + sysPct))

        lock.lock()
        lastCPUUsage = (total: activePct, user: userPct, system: sysPct, idle: idlePct)
        lock.unlock()

        return CPUMetrics(
            totalPercent: activePct,
            userPercent: userPct,
            systemPercent: sysPct,
            idlePercent: idlePct,
            coreCount: coreCount,
            loadAvg1m: loads.0,
            loadAvg5m: loads.1
        )
    }

    private func readRawCPUTicksLocked() -> RawCPUTicks? {
        var cpuLoad = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride
        )

        let result = withUnsafeMutablePointer(to: &cpuLoad) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(hostPort, HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }

        guard result == KERN_SUCCESS else {
            return nil
        }

        return withUnsafePointer(to: &cpuLoad.cpu_ticks) { ptr in
            ptr.withMemoryRebound(to: natural_t.self, capacity: Int(CPU_STATE_MAX)) { ticks in
                (
                    user: ticks[Int(CPU_STATE_USER)],
                    system: ticks[Int(CPU_STATE_SYSTEM)],
                    nice: ticks[Int(CPU_STATE_NICE)],
                    idle: ticks[Int(CPU_STATE_IDLE)]
                )
            }
        }
    }

    private func readLoadAverages() -> (Double, Double) {
        var averages: (Double, Double, Double) = (0.0, 0.0, 0.0)
        let count = withUnsafeMutablePointer(to: &averages) { ptr in
            ptr.withMemoryRebound(to: Double.self, capacity: 3) { buf in
                getloadavg(buf, 3)
            }
        }
        return count >= 2 ? (averages.0, averages.1) : (0, 0)
    }

    // MARK: - Memory (Mach host_statistics64 — Activity Monitor formula)

    private func sampleMemory() -> MemoryMetrics {
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)

        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(hostPort, HOST_VM_INFO64, intPtr, &count)
            }
        }

        guard kr == KERN_SUCCESS else {
            return .empty
        }

        let internalPages = UInt64(vmStats.internal_page_count)
        let purgeablePages = UInt64(vmStats.purgeable_count)
        let appPages = internalPages > purgeablePages ? (internalPages - purgeablePages) : 0
        let wiredPages = UInt64(vmStats.wire_count)
        let compressedPages = UInt64(vmStats.compressor_page_count)
        let cachedPages = UInt64(vmStats.external_page_count) + purgeablePages

        let appBytes = appPages * pageSize
        let wiredBytes = wiredPages * pageSize
        let compressedBytes = compressedPages * pageSize
        let cachedBytes = cachedPages * pageSize
        let usedBytes = min(totalPhysicalMemory, appBytes + wiredBytes + compressedBytes)

        let pressure = readMemoryPressureLevel()

        return MemoryMetrics(
            totalBytes: totalPhysicalMemory,
            usedBytes: usedBytes,
            appBytes: appBytes,
            wiredBytes: wiredBytes,
            compressedBytes: compressedBytes,
            cachedBytes: cachedBytes,
            pressure: pressure
        )
    }

    private func readMemoryPressureLevel() -> MemoryPressureLevel {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        let status: Int32
        if !pressureMIB.isEmpty {
            status = pressureMIB.withUnsafeBufferPointer { buf in
                guard let base = buf.baseAddress else { return -1 }
                return sysctl(UnsafeMutablePointer(mutating: base), u_int(buf.count), &level, &size, nil, 0)
            }
        } else {
            status = sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
        }
        if status == 0, let parsed = MemoryPressureLevel(rawValue: Int(level)) {
            return parsed
        }
        return .normal
    }
}
