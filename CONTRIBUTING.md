# Contributing to QuotaPulse

Thank you for your interest in contributing to **QuotaPulse**! This project aims to stay ultra-lightweight, native, fast, and privacy-first.

By participating in this project, you agree to abide by the [Code of Conduct](CODE_OF_CONDUCT.md).

---

## Engineering Principles

1. **Zero Bloat**: Keep third-party dependencies at **0** (Apple system frameworks only: `AppKit`, `SwiftUI`, `Darwin`, `QuartzCore`, `ServiceManagement`, `Foundation`).
2. **Low Energy & Memory Footprint**:
   - Read CPU and Memory directly via zero-VM-allocation Darwin/Mach APIs (`host_statistics` with `HOST_CPU_LOAD_INFO`, `host_statistics64`, and pre-resolved `sysctl` MIB) — never spawn `top` or `ps` on a timer.
   - Render `NSStatusItem` directly in AppKit using cached vector `NSImage`s and diffed `NSAttributedString`s (`RenderSignature` avoids redundant redraws); construct the SwiftUI `NSPopover` lazily on click and release it on close to minimize idle RSS.
   - Avoid per-poll allocations on hot paths (reuse `TimestampGuard.parseISO8601`, static regexes, `stat(2)`-validated path caching, and shared dispatch queues).
   - Use coalesced `DispatchSourceTimer` instances with generous leeway and back off sampling rates when idle.
3. **Strict Privacy & Security**:
   - Read quota data only from official local CLI interfaces or hooks (`agy usage --json`, `codex app-server --stdio`, Claude Code `statusLine`).
   - Never read, store, transmit, or log credentials, OAuth tokens, API keys, Keychain items, cookies, or account IDs.
   - Discard child `stderr` to `/dev/null` (`FileHandle.nullDevice`) and map all surfaced errors through allowlisted `QuotaStatusReason` cases — never expose raw CLI stderr or upstream error strings.

---

## Development Environment

- **Apple Silicon Mac (`arm64`)** running **macOS 14.0 (Sonoma)** or later
- **Swift 6.0+** (full **Xcode 16+** is required to run `swift test` with `XCTest`; Swift Command Line Tools alone can compile release binaries via `swift build`)

### Common Commands

```bash
# Run the full unit & fake-CLI subprocess test suite
swift test

# Run a one-shot live diagnostic probe (CPU, Memory, AGY, Codex, Claude Code)
swift run QuotaPulse --probe

# Build optimized arm64 release binary
swift build -c release --arch arm64

# Validate shell & icon helper scripts
for s in scripts/*.sh; do zsh -n "$s"; done
swiftc -parse scripts/generate_icon.swift

# Build release .app bundle, generate icon, strip & ad-hoc sign, and install to /Applications with rollback protection
./scripts/build_and_install.sh

# Package a distributable Apple Silicon .dmg + SHA256SUMS into ./dist/
./scripts/package_dmg.sh
```

To regenerate live Dark/Light EN & ZH popover screenshots locally (only if editing UI):

```bash
/Applications/QuotaPulse.app/Contents/MacOS/QuotaPulse --render-preview /tmp/quotapulse-previews
```

---

## Swift 6 Concurrency & Safety Rules

`Package.swift` uses `swift-tools-version: 6.0` with strict concurrency checking enabled:

- **Main-actor UI isolation**: `AppDelegate`, `MonitorStore`, `StatusBarRenderer`, and `PreviewRenderer` are `@MainActor`.
- **Background timer factory**: Create `DispatchSourceTimer` instances inside a `nonisolated` `@Sendable` helper (see `MonitorStore.makeBackgroundTimer`) so background queue callbacks never inherit `@MainActor` executor assertions.
- **`Sendable` core types**: All public models, providers, and errors in `QuotaPulseCore` must conform to `Sendable`. Any `@unchecked Sendable` type (`SystemMonitor`, `ProcessCancelFlag`) must guard all mutable state behind an internal lock and release Mach/OS resources cleanly in `deinit`.
- **Subprocess hygiene**: Follow `CLIResolver.run` and `CodexQuotaProvider` — no shell interpolation, `F_SETNOSIGPIPE` on stdin writes, bounded stdout/RPC/stdin caps (`1 MiB`), monotonic `ContinuousClock` deadlines, bounded post-exit drain deadlines, cooperative `Task` cancellation, and deterministic `SIGTERM` → `SIGKILL` (`pid > 0` guarded) → `waitUntilExit()` reaping.
- **Timestamp & numeric safety**: Parse RFC 3339 / ISO 8601 strings via `TimestampGuard.parseISO8601` and validate external timestamps through `TimestampGuard` before converting deltas to `Int` so malformed epochs cannot trap.

---

## Adding a New AI Quota Provider

1. Create `Sources/QuotaPulseCore/<Name>QuotaProvider.swift` returning `ProviderQuotaSnapshot`.
2. Reuse `CLIResolver` so binaries in `~/.local/bin`, `/opt/homebrew/bin`, version managers (`nvm`, `volta`, `asdf`, `mise`, etc.), and app helpers are discovered reliably when launched from Finder/LaunchServices.
3. Return `.notInstalled` when the CLI is absent and `.unavailable(<QuotaStatusReason>)` when installed but unconfigured/signed out so `isVisibleInUI` hides it automatically until ready.
4. Add any new allowlisted error/status reasons to `QuotaStatusReason` and localize them in both English and Simplified Chinese in `Sources/QuotaPulseCore/Localization.swift`.
5. Add unit tests (and fake-CLI subprocess tests if applicable) in `Tests/QuotaPulseCoreTests/`.
6. Wire the provider into `MonitorStore`, `PopoverView`, and `Sources/QuotaPulseApp/main.swift` (`--probe`).

---

## Pull Request Guidelines

- Keep PRs focused on a single bug fix, feature, or optimization.
- Ensure `swift test`, `swift build -c release --arch arm64`, and `for s in scripts/*.sh; do zsh -n "$s"; done` pass before requesting review.
- Keep English and Simplified Chinese UI strings (`Localization.swift`) and documentation (`README.md` / `README.zh-CN.md`) in sync when modifying user-facing behavior.
- For UI changes, attach before/after screenshots in both Dark and Light mode.
- Follow the checklist in `.github/PULL_REQUEST_TEMPLATE.md`.
