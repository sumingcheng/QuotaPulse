import Darwin
import Foundation

/// High-performance, allocation-minimal macOS CPU & Memory monitor using Mach kernel C APIs directly.
/// Zero subprocess spawning (never runs `top` or `ps`).
public final class SystemMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var previousTicks: (user: UInt64, system: UInt64, nice: UInt64, idle: UInt64)?
    private let totalPhysicalMemory: UInt64
    private let pageSize: UInt64
    private let coreCount: Int

    public init() {
        self.totalPhysicalMemory = ProcessInfo.processInfo.physicalMemory
        self.coreCount = ProcessInfo.processInfo.processorCount

        var vmPageSize: vm_size_t = 0
        if host_page_size(mach_host_self(), &vmPageSize) == KERN_SUCCESS, vmPageSize > 0 {
            self.pageSize = UInt64(vmPageSize)
        } else {
            self.pageSize = 16384 // Apple Silicon default fallback
        }

        // Prime CPU tick baseline so the first sample already has a valid delta if desired
        _ = readRawCPUTicks().map { ticks in
            self.previousTicks = ticks
        }
    }

    public func sample() -> SystemSnapshot {
        let cpu = sampleCPU()
        let memory = sampleMemory()
        return SystemSnapshot(cpu: cpu, memory: memory, timestamp: Date())
    }

    // MARK: - CPU (Mach host_processor_info)

    private func sampleCPU() -> CPUMetrics {
        let loads = readLoadAverages()
        guard let current = readRawCPUTicks() else {
            return CPUMetrics(
                totalPercent: 0,
                userPercent: 0,
                systemPercent: 0,
                idlePercent: 100,
                coreCount: coreCount,
                loadAvg1m: loads.0,
                loadAvg5m: loads.1
            )
        }

        lock.lock()
        let prev = previousTicks
        previousTicks = current
        lock.unlock()

        guard let prev else {
            return CPUMetrics(
                totalPercent: 0,
                userPercent: 0,
                systemPercent: 0,
                idlePercent: 100,
                coreCount: coreCount,
                loadAvg1m: loads.0,
                loadAvg5m: loads.1
            )
        }

        let userDelta = current.user >= prev.user ? current.user - prev.user : 0
        let sysDelta = current.system >= prev.system ? current.system - prev.system : 0
        let niceDelta = current.nice >= prev.nice ? current.nice - prev.nice : 0
        let idleDelta = current.idle >= prev.idle ? current.idle - prev.idle : 0

        let totalDelta = userDelta + sysDelta + niceDelta + idleDelta
        guard totalDelta > 0 else {
            return CPUMetrics(
                totalPercent: 0,
                userPercent: 0,
                systemPercent: 0,
                idlePercent: 100,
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

    private func readRawCPUTicks() -> (user: UInt64, system: UInt64, nice: UInt64, idle: UInt64)? {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCPUInfo
        )

        guard result == KERN_SUCCESS, let info = cpuInfo else {
            return nil
        }

        defer {
            let size = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        var user: UInt64 = 0
        var system: UInt64 = 0
        var nice: UInt64 = 0
        var idle: UInt64 = 0

        let stride = Int(CPU_STATE_MAX)
        for i in 0..<Int(numCPUs) {
            let base = i * stride
            user &+= UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            system &+= UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            nice &+= UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
            idle &+= UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
        }

        return (user, system, nice, idle)
    }

    private func readLoadAverages() -> (Double, Double) {
        var averages = [Double](repeating: 0.0, count: 3)
        let count = getloadavg(&averages, 3)
        if count >= 2 {
            return (averages[0], averages[1])
        }
        return (0, 0)
    }

    // MARK: - Memory (Mach host_statistics64 — Activity Monitor formula)

    private func sampleMemory() -> MemoryMetrics {
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)

        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }

        guard kr == KERN_SUCCESS else {
            return .empty
        }

        // Matches macOS Activity Monitor calculation:
        // App Memory = (internal - purgeable) * pageSize
        // Wired      = wire_count * pageSize
        // Compressed = compressor_page_count * pageSize
        // Memory Used = App + Wired + Compressed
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
        let status = sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
        if status == 0, let parsed = MemoryPressureLevel(rawValue: Int(level)) {
            return parsed
        }
        return .normal
    }
}
