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

    /// GUI macOS apps launched via Finder/LaunchServices receive a minimal PATH (`/usr/bin:/bin`).
    /// Always search common user and Homebrew tool locations explicitly.
    public static func searchPaths() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var paths = [
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.cargo/bin",
            "\(home)/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]

        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for component in envPath.split(separator: ":").map(String.init) where !component.isEmpty {
                if !paths.contains(component) {
                    paths.append(component)
                }
            }
        }
        return paths
    }

    public static func resolveExecutable(named name: String) -> URL? {
        let fm = FileManager.default
        for dir in searchPaths() {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    public static func buildEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["HOME"] = env["HOME"] ?? home
        env["PATH"] = searchPaths().joined(separator: ":")
        env["NO_COLOR"] = "1"
        return env
    }

    /// Terminates a running child process with SIGTERM, waits up to `graceMilliseconds`,
    /// escalates to SIGKILL if still alive, and always reaps via `waitUntilExit()`.
    public static func terminateAndReap(_ process: Process, graceMilliseconds: Int = 300) {
        if process.isRunning {
            process.terminate()
            let deadline = Date().addingTimeInterval(Double(graceMilliseconds) / 1000.0)
            while process.isRunning && Date() < deadline {
                usleep(15_000) // 15 ms
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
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
                let queue = DispatchQueue(label: "io.github.sumingcheng.quotapulse.cli.\(toolName)", qos: .utility)
                queue.async {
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
                    let startTime = Date()
                    let hardDeadline = startTime.addingTimeInterval(timeoutSeconds)
                    var exitDetectedAt: Date?
                    var stdout = Data()
                    var chunk = [UInt8](repeating: 0, count: 8192)
                    var reachedEOF = false

                    while !reachedEOF {
                        if cancelFlag.isCancelled {
                            terminateAndReap(process)
                            continuation.resume(throwing: CLIExecutionError.cancelled)
                            return
                        }

                        let now = Date()
                        if now >= hardDeadline {
                            terminateAndReap(process)
                            continuation.resume(throwing: CLIExecutionError.timeout(toolName))
                            return
                        }

                        if !process.isRunning {
                            if exitDetectedAt == nil {
                                exitDetectedAt = now
                            } else if let exitAt = exitDetectedAt, now.timeIntervalSince(exitAt) >= postExitDrainSeconds {
                                // Child exited, yet an inherited descendant still holds stdout open.
                                process.waitUntilExit()
                                continuation.resume(throwing: CLIExecutionError.incompleteOutput(toolName))
                                return
                            }
                        }

                        var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                        let pollRet = Darwin.poll(&pfd, 1, 80)
                        if pollRet < 0 {
                            if errno == EINTR { continue }
                            terminateAndReap(process)
                            continuation.resume(throwing: CLIExecutionError.incompleteOutput(toolName))
                            return
                        }
                        if pollRet == 0 {
                            continue
                        }

                        if (pfd.revents & Int16(POLLIN | POLLHUP | POLLERR)) != 0 {
                            let n = Darwin.read(fd, &chunk, chunk.count)
                            if n > 0 {
                                if stdout.count + n > maxStdoutBytes {
                                    terminateAndReap(process)
                                    continuation.resume(throwing: CLIExecutionError.outputLimitExceeded(toolName))
                                    return
                                }
                                stdout.append(contentsOf: chunk[0..<n])
                            } else if n == 0 {
                                reachedEOF = true
                            } else if errno != EINTR && errno != EAGAIN {
                                terminateAndReap(process)
                                continuation.resume(throwing: CLIExecutionError.incompleteOutput(toolName))
                                return
                            }
                        }
                    }

                    // Stdout hit EOF; wait up to remaining deadline for process exit before reading terminationStatus.
                    while process.isRunning {
                        if cancelFlag.isCancelled {
                            terminateAndReap(process)
                            continuation.resume(throwing: CLIExecutionError.cancelled)
                            return
                        }
                        if Date() >= hardDeadline {
                            terminateAndReap(process)
                            continuation.resume(throwing: CLIExecutionError.timeout(toolName))
                            return
                        }
                        usleep(15_000)
                    }

                    process.waitUntilExit()
                    let exitCode = process.terminationStatus

                    continuation.resume(returning: CLIProcessResult(
                        exitCode: exitCode,
                        stdout: stdout
                    ))
                }
            }
        } onCancel: {
            cancelFlag.cancel()
        }
    }
}
