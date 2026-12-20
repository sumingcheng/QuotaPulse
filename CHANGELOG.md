# Changelog

All notable changes to **QuotaPulse** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.3.1] - 2026-12-20

### Fixed (Full Codex Code Review Hardening)
- **P0 Swift 6 Timer Isolation**: Moved `DispatchSourceTimer` creation into a `nonisolated` `@Sendable` factory so background timer callbacks never inherit `@MainActor` executor assertions.
- **P1 Subprocess & Pipe Safety**:
  - Added `F_SETNOSIGPIPE` + safe `Darwin.write` handling in `CodexQuotaProvider` to prevent `SIGPIPE` exits on closed stdin.
  - Reaped children via bounded `SIGTERM` -> `SIGKILL` -> `waitUntilExit()` before ever reading `terminationStatus`.
  - Started stdout readers strictly after successful launch, discarded unused stderr to `/dev/null`, capped stdout/RPC buffers at 1 MiB, added bounded post-exit drain deadlines for inherited pipes, and propagated Swift Task cancellation.
  - Replaced raw upstream stderr / RPC error text with strictly allowlisted, localized `QuotaStatusReason` codes so `--probe` and UI never leak account details.
  - Hardened `scripts/build_and_install.sh` with pre-verified staging, targeted process shutdown, and atomic swap with rollback.
- **P2 Resource, Cache, UI & Packaging Fixes**:
  - Reused a single `mach_host_self()` port in `SystemMonitor` with `mach_port_deallocate` in `deinit` and serialized CPU tick capture under one lock.
  - Switched popover open debounce to a monotonic `ContinuousClock` independent of Claude session `updatedAt`.
  - Validated Codex `initialize` errors, preserved dictionary keys in `rateLimitsByLimitId`, and guarded timestamps against `Double`->`Int` overflow (`1e30`).
  - Separated external Claude `statusLine` decoding from internal cache decoding, enforced `0600` creation via `open(2)` before atomic `rename(2)`, preserved unexpired cached windows on empty/partial `statusLine` ticks, enforced a 6-hour TTL on undated windows, and hid uninstalled Claude even when stale caches exist.
  - Filtered expired AGY/Codex windows out of headline percentages/rings, added horizontal/vertical scroll bounds for 9+ rings or tall details, cleared disappeared ring selections, surfaced `SMAppService` `.requiresApproval` state cleanly, and unified versioning in `VERSION` + versioned `.sha256` manifests.
  - Added 13 unit & fake-CLI subprocess lifecycle tests (including Mach port send-right leak verification and recursive JSON privacy schema assertions).

## [0.3.0] - 2026-12-20

### Added
- **Bilingual Localization (English & 简体中文)**: Automatically follows macOS system language by default (`CFBundleLocalizations = ["en", "zh_CN"]`), with instant live switching (`Follow System` / `English` / `简体中文`) inside the right-click menu. All ring labels (`Mem`/`内存`, `10C`/`10核`, `7d`/`周`), detail drawers, tooltips, error states, and context menus are fully localized.
- **Language-Matched Previews**: English `README.md` showcases English UI previews (`assets/preview*.png`) and `README.zh-CN.md` showcases Chinese UI previews (`assets/preview_zh*.png`).

## [0.2.0] - 2026-12-20

### Added
- **Claude Code (`claude`) Quota Support**: Added `ClaudeCodeQuotaProvider` and built-in `--claude-statusline` bridge supporting Claude Code's official `statusLine` `rate_limits` JSON (`five_hour` & `seven_day` windows, automatic expiry pruning, zero Keychain prompts, zero credential access).
- **Auto-Hide Uninstalled Providers**: Any AI CLI (`agy`, `codex`, `claude`) not installed locally now resolves to `.notInstalled` and stays completely hidden in both the menu bar and popover until installed.

## [0.1.1] - 2026-12-20

### Changed
- **Dynamic `5h` & `Weekly` Quota Rings**: Split `AGY` and `Codex` into per-window circular gauges (`AGY 5h`, `AGY 周`, `Codex 5h`, `Codex 周`) separated by subtle hairlines, dynamically resizing the popover width. Providers without a 5-hour window (e.g., Codex PRO Weekly-only) automatically omit the `5h` ring.
- **Per-Window Detail Inspection**: Clicking `AGY 5h` or `AGY 周` reveals only that window's model-group breakdown (`Gemini` and `Claude / GPT`).

## [0.1.0] - 2026-12-20

### Added
- **Zero-Chrome Apple 4-Ring Popover (`296 × 111 pt`)**: Pure macOS frosted glass card showing four circular gauges (`CPU`, `Memory` | `AGY`, `Codex`) with no header chrome, branding, or buttons; click any ring to smoothly expand its detail drawer.
- **Minimalist Single Menu Bar Icon**: Bespoke vector open-ring + 45° pulse dot icon (`isTemplate = true` when healthy; the nested dot tints orange/red on low quota or high load), with all preferences & quit cleanly organized in the right-click context menu.
- **Direct Mach Kernel System Telemetry**:
  - Live CPU usage (total, user, system, core count, 1m/5m load averages) via `host_processor_info`.
  - Activity Monitor–accurate memory usage (`App + Wired + Compressed`) and kernel memory pressure level via `host_statistics64` & `sysctlbyname`.
  - True `0.00%` idle CPU (100% kernel sleep) and `~23.3 MB` physical memory footprint.
- **Official Local AI Quota Collectors**:
  - **Antigravity (`agy`)**: parses `agy usage --json` across model groups (`Gemini`, `Claude / GPT`) and rolling windows (`5h`, `Weekly`) with reset countdowns.
  - **Codex (`codex`)**: queries `codex app-server --stdio` via JSON-RPC `account/rateLimits/read` with automatic timeout & process cleanup.
  - Auto-refreshes silently each time the popover opens (with 5s debounce).
- **Apple Silicon (`arm64`) Packaging & Release**:
  - One-shot `--probe` diagnostic CLI mode.
  - `scripts/build_and_install.sh` for local install and `scripts/package_dmg.sh` for building compressed Apple Silicon `.dmg` installers (~1.8 MB) with `SHA256SUMS.txt`.
