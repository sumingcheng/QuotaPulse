# Security Policy

## Supported Versions

Security fixes are released on the `main` branch and included in the latest tagged release.

| Version | Supported |
| :--- | :--- |
| Latest release | Yes |
| Older releases | No (please upgrade to the latest release) |

## Reporting a Vulnerability

**Please do not report security or privacy vulnerabilities through public GitHub issues.**

Instead, report them privately via **GitHub Security Advisories**:

- [Report a vulnerability privately](https://github.com/sumingcheng/QuotaPulse/security/advisories/new)

Please include as much of the following as you can:
- A clear description of the vulnerability or privacy concern
- Reproduction steps or a minimal proof of concept
- Affected QuotaPulse version and macOS version
- Suggested mitigation (if known)

### Response Expectations
- Maintainer review is best-effort, with a target initial acknowledgement within **72 hours**.
- Once confirmed, we will coordinate a fix, test coverage, and a patched release before public disclosure.

---

## Security & Privacy Model

QuotaPulse is engineered to be **100% local, zero-dependency, and zero-credential**:

1. **Zero Credential Access**
   - QuotaPulse **never reads, stores, transmits, or logs** OAuth tokens, API keys, Keychain items, browser cookies, `~/.codex/auth.json`, `~/.claude/.credentials.json`, or account identifiers.
   - Authentication stays exclusively inside the official local CLIs you already use (`agy`, `codex`) or Claude Code's own `statusLine` hook.

2. **Zero Telemetry & Zero Network Calls**
   - QuotaPulse links **zero third-party packages** (Apple system frameworks only: `AppKit`, `SwiftUI`, `Darwin`, `QuartzCore`, `ServiceManagement`, `Foundation`).
   - It bundles no analytics, crash reporting, or update-check network clients. CPU and Memory metrics are read directly from Darwin/Mach kernel APIs (`host_statistics` with `HOST_CPU_LOAD_INFO`, `host_statistics64`, and pre-resolved `sysctl` MIB).

3. **Zero Raw `stderr` Leakage**
   - Every child CLI process routes `stderr` directly to `/dev/null` (`FileHandle.nullDevice`), preventing both unbounded pipe buffering and accidental leakage of sensitive upstream error text.
   - All UI labels and `--probe` status lines map errors strictly through an allowlisted `QuotaStatusReason` enum — raw CLI error messages and account details are never surfaced.

4. **Hardened Subprocess Lifecycle**
   - CLIs are invoked directly via `Foundation.Process` (`executableURL` + `arguments`) with **no shell interpolation**.
   - Stdin pipes enable `F_SETNOSIGPIPE` to prevent `SIGPIPE` termination on unexpected child exit.
   - Stdout / JSON-RPC buffers and `--claude-statusline` stdin reads are strictly capped at **1 MiB** (`1,048,576` bytes), with monotonic `ContinuousClock` timeouts, bounded post-exit pipe drain deadlines, cooperative Swift `Task` cancellation, and deterministic `SIGTERM` → `SIGKILL` (`pid > 0` guarded) → `waitUntilExit()` reaping.

5. **Restrictive Local Cache (`0700` dir / `0600` file)**
   - The optional Claude Code `--claude-statusline` bridge stores **only** sanitized quota percentages, reset timestamps, and extra-usage counters for an allowlisted set of bucket IDs (`claude-5h`, `claude-weekly`, `claude-weekly-opus`, `claude-weekly-sonnet`).
   - External `statusLine` decoding is isolated from internal cache decoding (`SanitizedCachePayload`), undated windows track per-bucket `observedAt` with a 6-hour TTL (rejecting future-skewed timestamps), and timestamps are bounded by `TimestampGuard` (2000–2100).
   - The dedicated cache directory (`~/Library/Caches/io.github.sumingcheng.QuotaPulse/`) is opened with `O_DIRECTORY | O_NOFOLLOW` and locked to `0700` via `fchmod(2)`; read-merge-write cycles are serialized with advisory `flock(2)`, cache reads enforce `O_NOFOLLOW` + regular-file `fstat` + a 1 MiB cap, and `claude-usage.json` is written via directory-pinned `openat(O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600)`, checked `fsync(2)`/`close(2)`, and atomic `renameat(2)`.

6. **Release & Binary Privacy Hygiene**
   - Release scripts run `strip -S -x` on the compiled binary **before** code signing, stripping Mach-O debug-map symbols (`N_SO`/`N_OSO`/`N_AST`) so local build workspace paths are never embedded in distributed `.app` or `.dmg` binaries.
   - Pre-built `.dmg` releases ship with `SHA256SUMS.txt` and per-version `.sha256` manifests generated in CI so you can verify downloads locally via `shasum -a 256 -c SHA256SUMS.txt`.
   - Releases are currently **ad-hoc signed** (not notarized with a paid Apple Developer ID); see the [README FAQ](README.md#faq--troubleshooting) for details.
