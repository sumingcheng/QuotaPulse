import Foundation

public enum CLIExecutionError: Error, LocalizedError, Sendable {
    case binaryNotFound(String)
    case timeout(String)
    case nonZeroExit(String, Int32, String)
    case launchFailed(String, String)

    public var errorDescription: String? {
        let lang = ResolvedLanguage.currentSystem()
        switch self {
        case .binaryNotFound(let name):
            return L10n.cliNotFound(name, lang)
        case .timeout(let name):
            return L10n.cliTimeout(name, lang)
        case .nonZeroExit(let name, let code, let detail):
            return L10n.cliNonZero(name, code: code, detail: detail, lang)
        case .launchFailed(let name, let reason):
            return L10n.cliLaunchFailed(name, reason: reason, lang)
        }
    }
}

public struct CLIProcessResult: Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data
}

public enum CLIResolver {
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

    /// Runs a command without shell interpolation, draining stdout/stderr concurrently to avoid pipe deadlocks,
    /// with a strict timeout and guaranteed termination.
    public static func run(
        executable: URL,
        arguments: [String],
        toolName: String,
        timeoutSeconds: TimeInterval = 12
    ) async throws -> CLIProcessResult {
        try await withCheckedThrowingContinuation { continuation in
            let queue = DispatchQueue(label: "io.github.sumingcheng.quotapulse.cli.\(toolName)", qos: .utility)
            queue.async {
                let process = Process()
                process.executableURL = executable
                process.arguments = arguments
                process.environment = buildEnvironment()

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe
                process.standardInput = FileHandle.nullDevice

                final class Box: @unchecked Sendable {
                    var stdout = Data()
                    var stderr = Data()
                    var timedOut = false
                    var finished = false
                    let lock = NSLock()
                }
                let box = Box()

                let readGroup = DispatchGroup()

                readGroup.enter()
                DispatchQueue.global(qos: .utility).async {
                    let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    box.lock.lock()
                    box.stdout = data
                    box.lock.unlock()
                    readGroup.leave()
                }

                readGroup.enter()
                DispatchQueue.global(qos: .utility).async {
                    let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    box.lock.lock()
                    box.stderr = data
                    box.lock.unlock()
                    readGroup.leave()
                }

                do {
                    try process.run()
                } catch {
                    try? stdoutPipe.fileHandleForReading.close()
                    try? stderrPipe.fileHandleForReading.close()
                    continuation.resume(throwing: CLIExecutionError.launchFailed(toolName, error.localizedDescription))
                    return
                }

                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                timer.schedule(deadline: .now() + timeoutSeconds)
                timer.setEventHandler {
                    box.lock.lock()
                    let alreadyFinished = box.finished
                    if !alreadyFinished {
                        box.timedOut = true
                    }
                    box.lock.unlock()

                    if !alreadyFinished && process.isRunning {
                        process.terminate()
                        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                            if process.isRunning {
                                kill(process.processIdentifier, SIGKILL)
                            }
                        }
                    }
                }
                timer.resume()

                process.waitUntilExit()
                timer.cancel()

                box.lock.lock()
                box.finished = true
                let timedOut = box.timedOut
                box.lock.unlock()

                _ = readGroup.wait(timeout: .now() + 2.0)

                if timedOut {
                    continuation.resume(throwing: CLIExecutionError.timeout(toolName))
                    return
                }

                box.lock.lock()
                let outData = box.stdout
                let errData = box.stderr
                box.lock.unlock()

                continuation.resume(returning: CLIProcessResult(
                    exitCode: process.terminationStatus,
                    stdout: outData,
                    stderr: errData
                ))
            }
        }
    }
}
