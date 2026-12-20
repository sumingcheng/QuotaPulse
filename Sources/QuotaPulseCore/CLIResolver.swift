import Darwin
import Foundation

public enum CLIExecutionError: Error, Sendable, Equatable {
    case binaryNotFound(String)
    case timeout(String)
    case nonZeroExit(String, Int32)
    case launchFailed(String)
    case outputLimitExceeded(String)
    case incompleteOutput(String)
    case brokenPipe(String)
    case cancelled

    public var statusReason: QuotaStatusReason {
        switch self {
        case .binaryNotFound(let name): return .cliNotFound(tool: name)
        case .timeout(let name): return .cliTimedOut(tool: name)
        case .nonZeroExit(let name, let code): return .cliFailed(tool: name, code: code)
        case .launchFailed(let name): return .cliLaunchFailed(tool: name)
        case .outputLimitExceeded(let name): return .cliOutputLimitExceeded(tool: name)
        case .incompleteOutput(let name): return .cliIncompleteOutput(tool: name)
        case .brokenPipe(let name): return .cliBrokenPipe(tool: name)
        case .cancelled: return .cancelled
        }
    }
}

public struct CLIProcessResult: Sendable {
    public let exitCode: Int32
    public let stdout: Data
}

/// Thread-safe cooperative cancellation flag shared between `withTaskCancellationHandler` and blocking I/O loops.
public final class ProcessCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

public enum CLIResolver {
    public static let defaultMaxStdoutBytes = 1_048_576 // 1 MiB cap against runaway CLI output

    /// Shared concurrent utility queue for subprocess execution (avoids per-call DispatchQueue allocation).
    internal static let processQueue = DispatchQueue(
        label: "io.github.sumingcheng.quotapulse.cli",
        qos: .utility,
        attributes: .concurrent
    )

    private final class NvmBinCache: @unchecked Sendable {
        private struct Entry {
            let home: String
            let mtimeSec: Int
            let mtimeNsec: Int
            let cachedAt: ContinuousClock.Instant
            let result: String?
        }

        private let lock = NSLock()
        private var entry: Entry?

        func lookup(home: String, mtimeSec: Int, mtimeNsec: Int, now: ContinuousClock.Instant) -> String?? {
            lock.lock()
            defer { lock.unlock() }
            guard let entry,
                  entry.home == home,
                  entry.mtimeSec == mtimeSec,
                  entry.mtimeNsec == mtimeNsec,
                  entry.cachedAt.duration(to: now) < .seconds(60) else {
                return nil
            }
            return .some(entry.result)
        }

        func store(home: String, mtimeSec: Int, mtimeNsec: Int, now: ContinuousClock.Instant, result: String?) {
            lock.lock()
            entry = Entry(home: home, mtimeSec: mtimeSec, mtimeNsec: mtimeNsec, cachedAt: now, result: result)
            lock.unlock()
        }
    }

    private static let nvmCache = NvmBinCache()

    /// GUI macOS apps launched via Finder/LaunchServices receive a minimal PATH (`/usr/bin:/bin`).
    /// Always search common user, Homebrew, and version-manager tool locations explicitly.
    public static func searchPaths(
        home: String = FileManager.default.homeDirectoryForCurrentUser.path,
        envPath: String? = ProcessInfo.processInfo.environment["PATH"]
    ) -> [String] {
        var paths: [String] = []
        paths.reserveCapacity(20)
        paths.append(contentsOf: [
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.cargo/bin",
            "\(home)/.bun/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.volta/bin",
            "\(home)/.asdf/shims",
            "\(home)/.mise/shims",
            "\(home)/Library/pnpm",
            "\(home)/bin"
        ])

        if let nvmBin = latestNvmNodeBin(home: home) {
            paths.append(nvmBin)
        }

        paths.append(contentsOf: [
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ])

        if let envPath, !envPath.isEmpty {
            var seen = Set(paths)
            // Only accept absolute directories from PATH (reject `.` / relative paths to prevent CWD hijacking).
            for rawComponent in envPath.split(separator: ":") where rawComponent.first == "/" {
                let component = String(rawComponent)
                if seen.insert(component).inserted {
                    paths.append(component)
                }
            }
        }
        return paths
    }

    /// Antigravity-specific install locations (desktop app helpers auto-update and are preferred over stale standalone copies).
    public static func antigravitySearchPaths(
        home: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> [String] {
        [
            "/Applications/Gemini.app/Contents/Helpers",
            "/Applications/Antigravity.app/Contents/Helpers",
            "\(home)/Applications/Gemini.app/Contents/Helpers",
            "\(home)/Applications/Antigravity.app/Contents/Helpers",
            "\(home)/.gemini/bin",
            "\(home)/.antigravity/bin"
        ]
    }

    public static func latestNvmNodeBin(
        home: String = FileManager.default.homeDirectoryForCurrentUser.path,
        fileManager: FileManager = .default
    ) -> String? {
        let versionsDir = "\(home)/.nvm/versions/node"
        let useCache = (fileManager === FileManager.default)
        var dirMtimeSec = 0
        var dirMtimeNsec = 0
        let now = ContinuousClock.now

        if useCache {
            var st = stat()
            guard stat(versionsDir, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
                return nil
            }
            dirMtimeSec = st.st_mtimespec.tv_sec
            dirMtimeNsec = st.st_mtimespec.tv_nsec
            if let cached = nvmCache.lookup(home: home, mtimeSec: dirMtimeSec, mtimeNsec: dirMtimeNsec, now: now) {
                if let binPath = cached {
                    var binSt = stat()
                    if stat(binPath, &binSt) == 0, (binSt.st_mode & S_IFMT) == S_IFDIR {
                        return binPath
                    }
                    // Cached version's `bin` disappeared without updating parent mtime -> rescan.
                } else {
                    return nil
                }
            }
        }

        guard let entries = try? fileManager.contentsOfDirectory(atPath: versionsDir) else {
            return nil
        }

        let sorted = entries.compactMap { entry -> (name: String, ver: (Int, Int, Int))? in
            let trimmed = entry.hasPrefix("v") ? entry.dropFirst() : entry[...]
            let rawParts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
            guard rawParts.count == 2 || rawParts.count == 3 else { return nil }
            guard let major = Int(rawParts[0]), major >= 0,
                  let minor = Int(rawParts[1]), minor >= 0 else {
                return nil
            }
            let patch: Int
            if rawParts.count == 3 {
                guard let parsedPatch = Int(rawParts[2]), parsedPatch >= 0 else { return nil }
                patch = parsedPatch
            } else {
                patch = 0
            }
            return (entry, (major, minor, patch))
        }.sorted { lhs, rhs in
            if lhs.ver.0 != rhs.ver.0 { return lhs.ver.0 > rhs.ver.0 }
            if lhs.ver.1 != rhs.ver.1 { return lhs.ver.1 > rhs.ver.1 }
            return lhs.ver.2 > rhs.ver.2
        }

        var resolved: String?
        for candidate in sorted {
            let binPath = "\(versionsDir)/\(candidate.name)/bin"
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: binPath, isDirectory: &isDir), isDir.boolValue {
                resolved = binPath
                break
            }
        }

        if useCache {
            nvmCache.store(home: home, mtimeSec: dirMtimeSec, mtimeNsec: dirMtimeNsec, now: now, result: resolved)
        }
        return resolved
    }

    /// Fast POSIX regular-file + execute-permission check (`stat` follows symlinks so directories & broken links are skipped in 1 syscall).
    private static func isRunnableRegularFile(atPath path: String) -> Bool {
        var st = stat()
        guard stat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            return false
        }
        return Darwin.access(path, X_OK) == 0
    }

    private static func findExecutables(
        named name: String,
        extraSearchPaths: [String],
        baseSearchPaths: [String]?,
        stopAfterFirst: Bool
    ) -> [URL] {
        let rawDirs = (baseSearchPaths ?? searchPaths()) + extraSearchPaths
        var seenDirs = Set<String>()
        seenDirs.reserveCapacity(rawDirs.count)

        var results: [URL] = []
        var seenCanonical = Set<String>()

        for dir in rawDirs where !dir.isEmpty {
            guard seenDirs.insert(dir).inserted else { continue }
            let candidatePath = dir.hasSuffix("/") ? "\(dir)\(name)" : "\(dir)/\(name)"
            guard isRunnableRegularFile(atPath: candidatePath) else { continue }

            let candidateURL = URL(fileURLWithPath: candidatePath)
            if stopAfterFirst {
                return [candidateURL]
            }

            let canonical = candidateURL.resolvingSymlinksInPath().standardizedFileURL.path
            if seenCanonical.insert(canonical).inserted {
                results.append(candidateURL)
            }
        }
        return results
    }

    public static func resolveAllExecutables(
        named name: String,
        extraSearchPaths: [String] = [],
        baseSearchPaths: [String]? = nil
    ) -> [URL] {
        findExecutables(
            named: name,
            extraSearchPaths: extraSearchPaths,
            baseSearchPaths: baseSearchPaths,
            stopAfterFirst: false
        )
    }

    public static func resolveExecutable(
        named name: String,
        extraSearchPaths: [String] = []
    ) -> URL? {
        findExecutables(
            named: name,
            extraSearchPaths: extraSearchPaths,
            baseSearchPaths: nil,
            stopAfterFirst: true
        ).first
    }

    public static func buildEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = env["HOME"] ?? FileManager.default.homeDirectoryForCurrentUser.path
        env["HOME"] = home
        env["PATH"] = searchPaths(home: home, envPath: env["PATH"]).joined(separator: ":")
        env["NO_COLOR"] = "1"
        return env
    }

    internal static func remainingMilliseconds(
        until deadline: ContinuousClock.Instant,
        now: ContinuousClock.Instant = .now
    ) -> Int32 {
        let remaining = now.duration(to: deadline)
        let (seconds, attoseconds) = remaining.components
        if seconds < 0 || (seconds == 0 && attoseconds <= 0) {
            return 0
        }
        let ms = seconds.multipliedReportingOverflow(by: 1_000)
        if ms.overflow { return Int32.max }
        let total = ms.partialValue + (attoseconds / 1_000_000_000_000_000)
        return Int32(min(Int64(Int32.max), max(1, total)))
    }

    /// Terminates a running child process with SIGTERM, waits up to `graceMilliseconds`,
    /// escalates to SIGKILL if still alive, and always reaps via `waitUntilExit()`.
    public static func terminateAndReap(_ process: Process, graceMilliseconds: Int = 300) {
        if process.isRunning {
            process.terminate()
            let deadline = ContinuousClock.now.advanced(by: .milliseconds(max(0, graceMilliseconds)))
            var attempt = 0
            while process.isRunning && ContinuousClock.now < deadline {
                usleep(attempt < 2 ? 5_000 : 15_000)
                attempt += 1
            }
            if process.isRunning {
                let pid = process.processIdentifier
                if pid > 0 {
                    kill(pid, SIGKILL)
                }
            }
        }
        process.waitUntilExit()
    }

    /// Runs a command without shell interpolation, enforcing:
    /// - Single-owner descriptor lifetime (readers start strictly after successful launch)
    /// - Bounded memory cap (`maxStdoutBytes`)
    /// - Bounded post-exit drain window (detects inherited pipe descriptors held by descendants)
    /// - Cooperative Swift Task cancellation + bounded SIGTERM -> SIGKILL reaping
    /// - Discarded stderr (`FileHandle.nullDevice`) to prevent stderr pipe bloat or leakage
    public static func run(
        executable: URL,
        arguments: [String],
        toolName: String,
        timeoutSeconds: TimeInterval = 12,
        maxStdoutBytes: Int = defaultMaxStdoutBytes,
        postExitDrainSeconds: TimeInterval = 0.35
    ) async throws -> CLIProcessResult {
        if Task.isCancelled {
            throw CLIExecutionError.cancelled
        }

        let cancelFlag = ProcessCancelFlag()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                processQueue.async {
                    let process = Process()
                    process.executableURL = executable
                    process.arguments = arguments
                    process.environment = buildEnvironment()

                    let stdoutPipe = Pipe()
                    process.standardOutput = stdoutPipe
                    process.standardError = FileHandle.nullDevice
                    process.standardInput = FileHandle.nullDevice

                    let readHandle = stdoutPipe.fileHandleForReading

                    do {
                        try process.run()
                    } catch {
                        try? readHandle.close()
                        try? stdoutPipe.fileHandleForWriting.close()
                        continuation.resume(throwing: CLIExecutionError.launchFailed(toolName))
                        return
                    }

                    defer {
                        try? readHandle.close()
                    }

                    let fd = readHandle.fileDescriptor
                    let startTime = ContinuousClock.now
                    let hardDeadline = startTime.advanced(by: .seconds(timeoutSeconds))
                    let postExitDrainDuration = Duration.seconds(postExitDrainSeconds)
                    var exitDrainDeadline: ContinuousClock.Instant?
                    var stdout = Data()
                    stdout.reserveCapacity(min(maxStdoutBytes, 4096))
                    var reachedEOF = false

                    let outcome: Result<CLIProcessResult, Error> = withUnsafeTemporaryAllocation(
                        of: UInt8.self,
                        capacity: 8192
                    ) { chunk in
                        guard let chunkBase = chunk.baseAddress else {
                            terminateAndReap(process)
                            return .failure(CLIExecutionError.incompleteOutput(toolName))
                        }

                        while !reachedEOF {
                            if cancelFlag.isCancelled {
                                terminateAndReap(process)
                                return .failure(CLIExecutionError.cancelled)
                            }

                            let now = ContinuousClock.now
                            if now >= hardDeadline {
                                terminateAndReap(process)
                                return .failure(CLIExecutionError.timeout(toolName))
                            }

                            var pollTimeoutMs = min(Int32(100), remainingMilliseconds(until: hardDeadline, now: now))

                            if !process.isRunning {
                                if let drainDeadline = exitDrainDeadline {
                                    if now >= drainDeadline {
                                        // Child exited, yet an inherited descendant still holds stdout open.
                                        process.waitUntilExit()
                                        return .failure(CLIExecutionError.incompleteOutput(toolName))
                                    }
                                    pollTimeoutMs = min(pollTimeoutMs, remainingMilliseconds(until: drainDeadline, now: now))
                                } else {
                                    let drainDeadline = now.advanced(by: postExitDrainDuration)
                                    exitDrainDeadline = drainDeadline
                                    pollTimeoutMs = min(pollTimeoutMs, remainingMilliseconds(until: drainDeadline, now: now))
                                }
                            }

                            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                            let pollRet = Darwin.poll(&pfd, 1, pollTimeoutMs)
                            if pollRet < 0 {
                                if errno == EINTR { continue }
                                terminateAndReap(process)
                                return .failure(CLIExecutionError.incompleteOutput(toolName))
                            }
                            if pollRet == 0 {
                                continue
                            }

                            if (pfd.revents & Int16(POLLNVAL)) != 0 {
                                terminateAndReap(process)
                                return .failure(CLIExecutionError.incompleteOutput(toolName))
                            }

                            if (pfd.revents & Int16(POLLIN | POLLHUP | POLLERR)) != 0 {
                                let n = Darwin.read(fd, chunkBase, chunk.count)
                                if n > 0 {
                                    if stdout.count + n > maxStdoutBytes {
                                        terminateAndReap(process)
                                        return .failure(CLIExecutionError.outputLimitExceeded(toolName))
                                    }
                                    stdout.append(chunkBase, count: n)
                                } else if n == 0 {
                                    reachedEOF = true
                                } else if errno != EINTR && errno != EAGAIN {
                                    terminateAndReap(process)
                                    return .failure(CLIExecutionError.incompleteOutput(toolName))
                                }
                            }
                        }

                        // Stdout hit EOF; wait up to remaining deadline for process exit before reading terminationStatus.
                        var exitPollAttempt = 0
                        while process.isRunning {
                            if cancelFlag.isCancelled {
                                terminateAndReap(process)
                                return .failure(CLIExecutionError.cancelled)
                            }
                            if ContinuousClock.now >= hardDeadline {
                                terminateAndReap(process)
                                return .failure(CLIExecutionError.timeout(toolName))
                            }
                            usleep(exitPollAttempt < 2 ? 5_000 : 15_000)
                            exitPollAttempt += 1
                        }

                        process.waitUntilExit()
                        return .success(CLIProcessResult(
                            exitCode: process.terminationStatus,
                            stdout: stdout
                        ))
                    }

                    continuation.resume(with: outcome)
                }
            }
        } onCancel: {
            cancelFlag.cancel()
        }
    }
}
