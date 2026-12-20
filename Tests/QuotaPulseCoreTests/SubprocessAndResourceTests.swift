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

        let start = Date()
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
            XCTAssertLessThan(Date().timeIntervalSince(start), 2.0, "Must not block waiting for sleeping descendant")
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
}
