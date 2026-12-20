import Darwin
import Foundation
import XCTest
@testable import QuotaPulseCore

final class SubprocessAndResourceTests: XCTestCase {
    private func makeFakeScript(body: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("quotapulse-fakecli-\(UUID().uuidString).sh")
        let content = "#!/bin/sh\n\(body)\n"
        try content.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    func testSystemMonitorDoesNotLeakMachHostPortSendRights() {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        func currentRefs() -> mach_port_urefs_t {
            var refs: mach_port_urefs_t = 0
            let kr = mach_port_get_refs(mach_task_self_, host, MACH_PORT_RIGHT_SEND, &refs)
            XCTAssertEqual(kr, KERN_SUCCESS)
            return refs
        }

        let refsBeforeInit = currentRefs()
        do {
            let monitor = SystemMonitor()
            withExtendedLifetime(monitor) {
                let refsAfterInit = currentRefs()
                // SystemMonitor acquires exactly 1 host port send-right in init
                XCTAssertEqual(refsAfterInit, refsBeforeInit + 1)

                for _ in 0..<25 {
                    let snap = monitor.sample()
                    XCTAssertGreaterThan(snap.memory.totalBytes, 0)
                }
                // Zero send-right growth across 25 samples
                XCTAssertEqual(currentRefs(), refsAfterInit)
            }
        }
        // Released cleanly in deinit
        XCTAssertEqual(currentRefs(), refsBeforeInit)
    }

    func testCLIResolverLaunchFailureDoesNotCrash() async {
        let nonexistent = URL(fileURLWithPath: "/nonexistent/quotapulse-binary-\(UUID().uuidString)")
        do {
            _ = try await CLIResolver.run(executable: nonexistent, arguments: [], toolName: "fake", timeoutSeconds: 2)
            XCTFail("Expected launchFailed error")
        } catch let err as CLIExecutionError {
            XCTAssertEqual(err, .launchFailed("fake"))
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testCLIResolverEnforcesStdoutMemoryCap() async throws {
        // Streams >64 KB to stdout; cap at 16 KB
        let script = try makeFakeScript(body: "dd if=/dev/zero bs=4096 count=32 2>/dev/null | tr '\\0' 'A'")
        defer { try? FileManager.default.removeItem(at: script) }

        do {
            _ = try await CLIResolver.run(
                executable: script,
                arguments: [],
                toolName: "noisy",
                timeoutSeconds: 5,
                maxStdoutBytes: 16_384
            )
            XCTFail("Expected outputLimitExceeded")
        } catch let err as CLIExecutionError {
            XCTAssertEqual(err, .outputLimitExceeded("noisy"))
        }
    }

    func testCLIResolverDetectsInheritedPipeHeldByDescendant() async throws {
        // Parent prints data and exits immediately while a background child inherits stdout for 3s
        let script = try makeFakeScript(body: """
        printf '{"ok":true}'
        (sleep 3) &
        exit 0
        """)
        defer { try? FileManager.default.removeItem(at: script) }

        let start = ContinuousClock.now
        do {
            _ = try await CLIResolver.run(
                executable: script,
                arguments: [],
                toolName: "wrapper",
                timeoutSeconds: 5,
                postExitDrainSeconds: 0.25
            )
            XCTFail("Expected incompleteOutput when descendant holds stdout open")
        } catch let err as CLIExecutionError {
            XCTAssertEqual(err, .incompleteOutput("wrapper"))
            XCTAssertLessThan(start.duration(to: .now), .seconds(2), "Must not block waiting for sleeping descendant")
        }
    }

    func testCodexInitErrorIsPropagatedDirectly() async throws {
        let script = try makeFakeScript(body: """
        read _line
        echo '{"jsonrpc":"2.0","id":1,"error":{"code":-32001,"message":"secret-token-should-not-leak"}}'
        sleep 2
        """)
        defer { try? FileManager.default.removeItem(at: script) }

        let provider = CodexQuotaProvider(resolveBinary: { script }, timeoutSeconds: 5)
        let snap = await provider.fetch()
        XCTAssertEqual(snap.status, .error(.rpcInitFailed(code: -32001)))
    }

    func testCodexClosedStdinDoesNotKillParentWithSIGPIPE() async throws {
        // Replies to id=1 and immediately closes stdin + exits before receiving id=2
        let script = try makeFakeScript(body: """
        read _line
        exec 0<&-
        echo '{"jsonrpc":"2.0","id":1,"result":{"ok":true}}'
        exit 0
        """)
        defer { try? FileManager.default.removeItem(at: script) }

        let provider = CodexQuotaProvider(resolveBinary: { script }, timeoutSeconds: 5)
        let snap = await provider.fetch()
        switch snap.status {
        case .error(let reason):
            // Must cleanly report brokenPipe or incompleteOutput without killing test process via SIGPIPE
            XCTAssertTrue(
                reason == .cliBrokenPipe(tool: "codex") || reason == .cliIncompleteOutput(tool: "codex"),
                "Unexpected reason: \(reason)"
            )
        default:
            XCTFail("Expected clean error status, got \(snap.status)")
        }
    }

    func testCodexEarlyStdoutEOFWhileStillRunningDoesNotCrashOnTerminationStatus() async throws {
        // Closes stdout immediately while continuing to sleep for 2s
        let script = try makeFakeScript(body: """
        exec 1>&-
        sleep 2
        """)
        defer { try? FileManager.default.removeItem(at: script) }

        let provider = CodexQuotaProvider(resolveBinary: { script }, timeoutSeconds: 5)
        let snap = await provider.fetch()
        if case .error = snap.status {
            // Cleanly reaped without NSInvalidArgumentException
        } else {
            XCTFail("Expected error status, got \(snap.status)")
        }
    }

    func testCLIResolverIgnoresDirectoriesAndDeduplicatesSymlinks() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("quotapulse-resolver-\(UUID().uuidString)")
        let dir1 = root.appendingPathComponent("dir1")
        let dir2 = root.appendingPathComponent("dir2")
        let dir3 = root.appendingPathComponent("dir3")
        try fm.createDirectory(at: dir1.appendingPathComponent("agy"), withIntermediateDirectories: true)
        try fm.createDirectory(at: dir2, withIntermediateDirectories: true)
        try fm.createDirectory(at: dir3, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let realBin = dir2.appendingPathComponent("agy")
        try "#!/bin/sh\necho 1.6.1\n".write(to: realBin, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: realBin.path)

        let symlinkBin = dir3.appendingPathComponent("agy")
        try fm.createSymbolicLink(at: symlinkBin, withDestinationURL: realBin)

        let found = CLIResolver.resolveAllExecutables(
            named: "agy",
            baseSearchPaths: [dir1.path, dir2.path, dir3.path]
        )
        // dir1/agy is a directory (must be skipped); dir3/agy symlinks to dir2/agy (must be deduplicated)
        XCTAssertEqual(found.map(\.path), [realBin.path])
    }

    func testAntigravitySkipsOlderCLIVersionAndFallsBackToNewerCandidate() async throws {
        let oldCLI = try makeFakeScript(body: """
        if [ "$1" = "--version" ]; then
          echo "1.5.21"
          exit 0
        fi
        echo "Error: unexpected argument \\"usage\\"." >&2
        exit 1
        """)
        let newCLI = try makeFakeScript(body: """
        if [ "$1" = "usage" ]; then
          cat <<'JSON'
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"g-5h","window":"5h","remaining_fraction":0.88}]}]}}}
        JSON
          exit 0
        fi
        exit 1
        """)
        defer {
            try? FileManager.default.removeItem(at: oldCLI)
            try? FileManager.default.removeItem(at: newCLI)
        }

        let provider = AntigravityQuotaProvider(resolveCandidates: { [oldCLI, newCLI] }, timeoutSeconds: 5)
        let snap = await provider.fetch()
        XCTAssertEqual(snap.status, .ok)
        XCTAssertEqual(snap.headlineRemainingPercent, 88)
    }

    func testAntigravityReportsNotSignedInWhenLoginStatusFails() async throws {
        let signedOutCLI = try makeFakeScript(body: """
        if [ "$1" = "--version" ]; then
          echo "1.6.1"
          exit 0
        fi
        if [ "$1" = "login" ] && [ "$2" = "--status" ]; then
          echo "Error: not signed in" >&2
          exit 1
        fi
        echo "Error: Please sign in to view account usage." >&2
        exit 1
        """)
        defer { try? FileManager.default.removeItem(at: signedOutCLI) }

        let provider = AntigravityQuotaProvider(resolveBinary: { signedOutCLI }, timeoutSeconds: 5)
        let snap = await provider.fetch()
        XCTAssertEqual(snap.status, .unavailable(.agyNotSignedIn))
    }

    func testAntigravityReportsUnsupportedVersionWhenOnlyOldCLIInstalled() async throws {
        let oldCLI = try makeFakeScript(body: """
        if [ "$1" = "--version" ]; then
          echo "1.5.21"
          exit 0
        fi
        exit 1
        """)
        defer { try? FileManager.default.removeItem(at: oldCLI) }

        let provider = AntigravityQuotaProvider(resolveBinary: { oldCLI }, timeoutSeconds: 5)
        let snap = await provider.fetch()
        XCTAssertEqual(snap.status, .unavailable(.agyUnsupportedVersion))
    }

    func testAntigravityReportsRuntimeErrorWhenSignedInButUsageFails() async throws {
        let failingCLI = try makeFakeScript(body: """
        if [ "$1" = "--version" ]; then
          echo "1.6.1"
          exit 0
        fi
        if [ "$1" = "login" ] && [ "$2" = "--status" ]; then
          exit 0
        fi
        exit 2
        """)
        defer { try? FileManager.default.removeItem(at: failingCLI) }

        let provider = AntigravityQuotaProvider(resolveBinary: { failingCLI }, timeoutSeconds: 5)
        let snap = await provider.fetch()
        XCTAssertEqual(snap.status, .error(.cliFailed(tool: "agy", code: 2)))
    }

    func testCLIResolverNvmCacheInvalidatesDynamicallyOnNewVersion() throws {
        let fm = FileManager.default
        let fakeHome = fm.temporaryDirectory.appendingPathComponent("quotapulse-nvm-\(UUID().uuidString)")
        let versionsDir = fakeHome.appendingPathComponent(".nvm/versions/node")
        let v20Bin = versionsDir.appendingPathComponent("v20.10.0/bin")
        try fm.createDirectory(at: v20Bin, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: fakeHome) }

        // First lookup populates mtime-validated cache; second lookup hits cache
        XCTAssertEqual(CLIResolver.latestNvmNodeBin(home: fakeHome.path), v20Bin.path)
        XCTAssertEqual(CLIResolver.latestNvmNodeBin(home: fakeHome.path), v20Bin.path)

        // Malformed directory name like v99.invalid.1 must be ignored (never treated as v99.1.0)
        let bogusBin = versionsDir.appendingPathComponent("v99.invalid.1/bin")
        try fm.createDirectory(at: bogusBin, withIntermediateDirectories: true)

        // Adding a newer node version + explicit mtime bump invalidates cache reliably even on coarse FS clocks
        let v22Bin = versionsDir.appendingPathComponent("v22.5.0/bin")
        try fm.createDirectory(at: v22Bin, withIntermediateDirectories: true)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(2)], ofItemAtPath: versionsDir.path)
        XCTAssertEqual(CLIResolver.latestNvmNodeBin(home: fakeHome.path), v22Bin.path)

        // Removing cached v22.5.0/bin (without modifying versionsDir mtime) must fall back to v20.10.0/bin
        try fm.removeItem(at: v22Bin)
        XCTAssertEqual(CLIResolver.latestNvmNodeBin(home: fakeHome.path), v20Bin.path)
    }

    func testCLIResolverSearchPathsRejectsRelativeEntries() {
        let paths = CLIResolver.searchPaths(
            home: "/tmp/nonexistent-home-quotapulse",
            envPath: ".:./bin:relative/path:/custom/abs/bin"
        )
        XCTAssertTrue(paths.contains("/custom/abs/bin"))
        XCTAssertFalse(paths.contains("."))
        XCTAssertFalse(paths.contains("./bin"))
        XCTAssertFalse(paths.contains("relative/path"))
    }

    func testCLIResolverSkipsDanglingSymlinkAndNonExecutableFiles() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("quotapulse-symlinks-\(UUID().uuidString)")
        let dir1 = root.appendingPathComponent("dir1")
        let dir2 = root.appendingPathComponent("dir2")
        let dir3 = root.appendingPathComponent("dir3")
        try fm.createDirectory(at: dir1, withIntermediateDirectories: true)
        try fm.createDirectory(at: dir2, withIntermediateDirectories: true)
        try fm.createDirectory(at: dir3, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // Dangling symlink in dir1
        try fm.createSymbolicLink(
            at: dir1.appendingPathComponent("tool"),
            withDestinationURL: root.appendingPathComponent("does-not-exist")
        )
        // Non-executable regular file in dir2
        let nonExec = dir2.appendingPathComponent("tool")
        try "not executable".write(to: nonExec, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: nonExec.path)

        // Valid executable in dir3
        let validExec = dir3.appendingPathComponent("tool")
        try "#!/bin/sh\necho ok\n".write(to: validExec, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: validExec.path)

        let found = CLIResolver.resolveAllExecutables(
            named: "tool",
            baseSearchPaths: [dir1.path, dir2.path, dir3.path]
        )
        XCTAssertEqual(found.map(\.path), [validExec.path])
    }

    func testCodexHandlesBurstNotificationsAndDynamicClientVersion() async throws {
        XCTAssertFalse(CodexQuotaProvider.clientVersion.isEmpty)
        let futureReset = Int(Date().addingTimeInterval(3 * 86400).timeIntervalSince1970)
        let script = try makeFakeScript(body: """
        read init_line
        case "$init_line" in
          *'"method":"initialize"'*) ;;
          *) exit 9 ;;
        esac
        case "$init_line" in
          *'"name":"quotapulse"'*) ;;
          *) exit 9 ;;
        esac
        printf '{"jsonrpc":"2.0","method":"log","params":{"msg":"warmup"}}\\n{"jsonrpc":"2.0","id":1,"result":{"serverInfo":{"name":"fake"}}}\\n'
        read notif_line
        read req_line
        printf '{"jsonrpc":"2.0","method":"heartbeat"}\\n{"jsonrpc":"2.0","id":2,"result":{"rateLimits":{"limitId":"codex","planType":"pro","primary":{"usedPercent":25,"windowDurationMins":10080,"resetsAt":\(futureReset)}}}}\\n'
        """)
        defer { try? FileManager.default.removeItem(at: script) }

        let provider = CodexQuotaProvider(resolveBinary: { script }, timeoutSeconds: 10)
        let snap = await provider.fetch()
        XCTAssertEqual(snap.status, .ok)
        XCTAssertEqual(snap.planBadge, "PRO")
        XCTAssertEqual(snap.headlineRemainingPercent, 75)
    }

    func testAntigravityFallsBackOnNonOkZeroExitAndEnforcesSharedDeadline() async throws {
        // Candidate 1 exits 0 with JSON missing `groups`; Candidate 2 returns live quota
        let brokenJSONCLI = try makeFakeScript(body: """
        echo '{"status":"SUCCESS","command":{"name":"usage","data":{}}}'
        exit 0
        """)
        let workingCLI = try makeFakeScript(body: """
        echo '{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"g-5h","window":"5h","remaining_fraction":0.82}]}]}}}'
        exit 0
        """)
        defer {
            try? FileManager.default.removeItem(at: brokenJSONCLI)
            try? FileManager.default.removeItem(at: workingCLI)
        }

        let fallbackProvider = AntigravityQuotaProvider(
            resolveCandidates: { [brokenJSONCLI, workingCLI] },
            timeoutSeconds: 5
        )
        let fallbackSnap = await fallbackProvider.fetch()
        XCTAssertEqual(fallbackSnap.status, .ok)
        XCTAssertEqual(fallbackSnap.headlineRemainingPercent, 82)

        // Shared deadline across 4 slow candidates: 4 * 0.4s = 1.6s unshared, so <1.2s proves shared budget
        let slowCLI = try makeFakeScript(body: "sleep 3")
        defer { try? FileManager.default.removeItem(at: slowCLI) }
        let start = ContinuousClock.now
        let slowProvider = AntigravityQuotaProvider(
            resolveCandidates: { [slowCLI, slowCLI, slowCLI, slowCLI] },
            timeoutSeconds: 0.4
        )
        let slowSnap = await slowProvider.fetch()
        XCTAssertEqual(slowSnap.status, .error(.cliTimedOut(tool: "agy")))
        XCTAssertLessThan(start.duration(to: .now), .milliseconds(1200))
    }

    func testCodexIgnoresServerInitiatedRequestsAndPrematureId2() async throws {
        let futureReset = Int(Date().addingTimeInterval(3 * 86400).timeIntervalSince1970)
        // Emit id=1 AND a bogus premature id=2 in the SAME write burst (same read chunk) before receiving id=2 request,
        // then emit a server-initiated request carrying id=2 + "method" before the real id=2 response.
        let script = try makeFakeScript(body: """
        read init_line
        printf '{"jsonrpc":"2.0","id":2,"result":{"rateLimits":{"limitId":"bogus-before"}}}\\n{"jsonrpc":"2.0","id":1,"result":{"serverInfo":{"name":"fake"}}}\\n{"jsonrpc":"2.0","id":2,"result":{"rateLimits":{"limitId":"bogus-same-chunk"}}}\\n'
        read notif_line
        read req_line
        printf '{"jsonrpc":"2.0","id":2,"method":"client/ping","params":{}}\\n'
        printf '{"jsonrpc":"2.0","id":2,"result":{"rateLimits":{"limitId":"codex","planType":"plus","primary":{"usedPercent":40,"windowDurationMins":10080,"resetsAt":\(futureReset)}}}}\\n'
        """)
        defer { try? FileManager.default.removeItem(at: script) }

        let provider = CodexQuotaProvider(resolveBinary: { script }, timeoutSeconds: 10)
        let snap = await provider.fetch()
        XCTAssertEqual(snap.status, .ok)
        XCTAssertEqual(snap.planBadge, "PLUS")
        XCTAssertEqual(snap.headlineRemainingPercent, 60)
    }

    func testClaudeCodeRejectsFIFOCacheWithoutBlocking() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quotapulse-fifo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fifoURL = tempDir.appendingPathComponent("claude-usage.json")
        XCTAssertEqual(Darwin.mkfifo(fifoURL.path, 0o600), 0)

        let start = ContinuousClock.now
        let provider = ClaudeCodeQuotaProvider(snapshotURL: fifoURL, detectInstalledCLI: { true })
        let snap = await provider.fetch()
        XCTAssertEqual(snap.status, .error(.claudeCacheCorrupt))
        XCTAssertLessThan(start.duration(to: .now), .milliseconds(500))

        // ingestStatusLineStdin must also never hang on a pre-existing FIFO and should atomically replace it via renameat
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let reset = Int(now.addingTimeInterval(3600).timeIntervalSince1970)
        let payload = """
        { "rate_limits": { "five_hour": { "used_percentage": 20.0, "resets_at": \(reset) } } }
        """.data(using: .utf8)!
        let out = try ClaudeCodeQuotaProvider.ingestStatusLineStdin(payload, to: fifoURL, now: now)
        XCTAssertEqual(out, "QuotaPulse · 5h 80%")
        XCTAssertLessThan(start.duration(to: .now), .seconds(1))
    }
}
