# Changelog

All notable changes to **QuotaPulse** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.5.1] - 2026-12-21

### Changed
- **Clear Antigravity `Claude/GPT` Pool Naming**: Renamed Antigravity's third-party model pool prefix in `L10n.agyGroupPrefix` from `第三方` / `Partner` to `Claude/GPT` across both English and Simplified Chinese so the ring reads `Claude/GPT 周` / `Claude/GPT 7d`—matching `agy`'s `"Claude and GPT models"` without colliding with standalone Claude Code rings (`Claude 周` / `Claude 7d`).
- **Crisp Single-Line Ring Labels & Explicit Provider Attribution**: Added `.minimumScaleFactor(0.82)` and fixed `13pt` title height on `RingGaugeTile` so `Claude/GPT 周` and `Claude/GPT 7d` fit cleanly inside 66pt tiles without truncation while locking all subtitle baselines across neighboring rings, and included the provider name in single-bucket detail rows without a plan badge (e.g., `Antigravity · Claude / GPT · 周`).
- **Apple-Native `0%` Exhausted Quota Ring State**: Quota rings at `0%` remaining (`.ok` status only; never applied to CPU or Memory) now render a soft crimson track with high-contrast semantic red `0%` center text in both Dark and Light Mode while keeping the reset countdown subtitle in muted secondary.

## [0.5.0] - 2026-12-20

### Added
- **Native macOS Settings Window**: Added an Apple System Settings–style grouped-card preferences window (`SettingsWindowController` + `SettingsView`) organized into **General** (Launch at Login with `.requiresApproval` inline banner and direct System Settings link, Language, Appearance), **Menu Bar** (Menu Bar Style with live subtitle, Memory Display Unit), **Quota Polling** (Refresh Interval, live provider status rows for `agy`, `codex`, and `claude` with plan badge and setup hints, last-updated timestamp, and **Refresh Now**), and an **About** footer showing app version and **Quit**. Releases its SwiftUI `NSHostingController` on close to preserve minimal idle memory.
- **Appearance Theme Switching (`System` / `Light` / `Dark`)**: Added live theme switching (`AppAppearance`: `System` / `Light` / `Dark`, localized as `跟随系统` / `浅色` / `深色`) persisted in `UserDefaults`, accessible from both the Settings window and the right-click context menu, and synchronized live across both `NSApp.appearance` and `NSPopover.appearance`.
- **Keyboard Shortcuts (`⌘,` & `⌘W`) & Popover Settings Entry**:
  - Added a subtle top-right gear button (`gearshape`) inside the ring popover to open Settings directly (closing the popover cleanly before presenting Settings) alongside **Settings… (`⌘,`)** in the right-click menu.
  - Added `⌘,` support from the popover (silently consumed when Settings is already key) and reliable `⌘W` window closing in `SettingsWindow` even in `LSUIElement` accessory mode and when Caps Lock is active.
- **Settings Preview Renderer (`--render-settings-preview`)**: Added 2× Retina Settings window preview generation across Dark/Light × EN/ZH themes (`assets/settings_{dark,light}_{en,zh}.png`).

### Changed
- **Light Mode Contrast & Accessibility Polish**: Tuned Light Mode semantic status pill text colors, grouped card borders/shadows, subtle tags, and popover gear contrast (plus trailing horizontal-scroll clearance for 9+ rings), and added localized `.accessibilityLabel` annotations across all hidden-label Settings controls (`Toggle` and `Picker`s).
- **Mutually Exclusive CLI Flag Parsing**: Replaced ad-hoc `CommandLine.arguments` checks with `LaunchMode.parse(arguments:)`, enforcing mutual exclusion across `--probe`, `--claude-statusline`, `--render-preview`, and `--render-settings-preview` while cleanly ignoring macOS GUI launch flags (covered by expanded unit tests, 33 total tests).

### Fixed
- **Status Bar Tooltip Detachment**: Switched `NSStatusBarButton` hover tooltips to a lazy `NSViewToolTipOwner` tracking rect (`statusItem.autosaveName` + pointer bounds check) so background timer ticks never trigger AppKit's `NSToolTipManager` floating/cursor-following tooltip bug.
- **Launch at Login State Sync & `.requiresApproval` Edge Cases**: Verified post-sync `SMAppService.mainApp.status` against toggle intent, kept the Settings switch ON in `.requiresApproval` so users can cleanly unregister without leaving Settings, and automatically cleared error notices when status settles to `.enabled` or `.notRegistered`.

## [0.4.0] - 2026-12-20

### Added
- **Independent Antigravity (`agy`) Quota Pool Rings**: Automatically splits Antigravity's independent model groups (`Gemini` vs. `Partner` / `第三方` Claude & GPT) into separate popover rings and Icon Only hover tooltips when multiple active pools exist, so an exhausted partner pool never masks healthy Gemini headroom.
- **Multi-Location `agy` Auto-Discovery & Version Validation**: Automatically discovers `agy` binaries across standard `PATH`, Homebrew, latest `nvm` Node installs, Antigravity/Gemini desktop app helpers, `~/.gemini/bin`, and `~/.antigravity/bin`, skipping outdated `< v1.5.22` copies when a newer candidate is available.
- **Actionable `agy` Sign-In & Version Diagnostics**: Distinguishes unsupported CLI versions (`< v1.5.22`) from signed-out CLIs (`agy login --status`) via allowlisted, localized `QuotaStatusReason` codes—never capturing or surfacing raw `stderr`.
- **Open-Source Repository & CI/CD Infrastructure**:
  - Added SHA-pinned `.github/workflows/ci.yml` (`macos-15` Apple Silicon `swift test`, `swift build -c release --arch arm64`, per-script `zsh -n` validation, and `arm64` binary verification) and two-job `.github/workflows/release.yml` (isolated `contents: read` build/test/package job + `contents: write` publish job verifying tag commit == HEAD, `VERSION` parity, SemVer prerelease detection, and `overwrite_files: false`), replacing the legacy templates previously kept in `docs/`.
  - Added `SECURITY.md`, `CODE_OF_CONDUCT.md`, `.github/dependabot.yml`, `.github/PULL_REQUEST_TEMPLATE.md`, and `.github/ISSUE_TEMPLATE/config.yml`, and expanded `CONTRIBUTING.md`, `README.md`, and `README.zh-CN.md` with badges and FAQ/troubleshooting guides.
- **Expanded Unit & Subprocess Test Coverage**: Added tests covering zero-allocation ISO 8601 parsing parity and edge cases, zero-copy JSON extraction, `0700` cache directory permissions, non-blocking FIFO cache rejection, per-bucket undated TTL & lenient timestamp parsing, `extra_usage` disable clearing, `agy` multi-candidate fallback & shared deadline, Codex RPC `id==2` same-chunk guards, relative `PATH` rejection, `nvm` mtime cache invalidation, dangling symlinks, and burst notifications (31 total tests).

### Changed
- **Auto-Hide Unconfigured Providers**: Providers in `.unavailable` state (e.g., installed CLI not yet signed in, Claude Code awaiting its first `statusLine` update, or no active quota groups) now stay hidden in both the menu bar and popover UI alongside `.notInstalled` providers, while `--probe` continues to report clear diagnostic reasons.
- **Zero-VM-Allocation Mach Telemetry & Hot-Path Performance**:
  - Switched CPU tick sampling from `host_processor_info` to `host_statistics` (`HOST_CPU_LOAD_INFO`) with 32-bit wrapping deltas, stack-allocated `getloadavg`, and a pre-resolved `sysctl` MIB OID for kernel memory pressure (`~1.85 µs/sample`, zero VM page allocations per tick).
  - Replaced per-bucket `ISO8601DateFormatter` instances with a shared zero-allocation UTF-8 RFC 3339 / ISO 8601 parser (`TimestampGuard.parseISO8601`, ~36× faster), compiled `AntigravityQuotaProvider` version regex once statically, and switched JSON extraction to zero-copy `Data` brace slicing.
  - Added `stat(2)` `st_mtimespec`-validated caching to `CLIResolver.latestNvmNodeBin`, lightweight `stat(2)` + `access(2)` executable resolution, shared concurrent `CLIResolver.processQueue`, monotonic `ContinuousClock` subprocess deadlines, stack-allocated read buffers, and pre-encoded Codex JSON-RPC wire frames with dynamic `Bundle.main` client version.
  - Cached the 3 menu bar brand-mark `NSImage`s and added `RenderSignature` + tooltip diffing in `StatusBarRenderer` (0 redraws when unchanged), removed unused `@Published` history/loading broadcasts in `MonitorStore`, computed `PopoverView` sections once per render, released hidden `NSPopover`/`NSHostingController` on close to minimize idle RSS, and parallelized the 300ms CPU warmup with provider fetches in `--probe` and `--render-preview`.

### Security & Hardening
- **Stripped Release Binaries (`strip -S -x`)**: Added `strip -S -x` prior to `codesign` in `scripts/build_and_install.sh` and `scripts/package_dmg.sh`, removing Mach-O debug-map local workspace paths (`0` `/Users/` strings) and reducing binary size by ~43% (`~787 KB` stripped binary, `~2.2 MB` `.app` bundle, `~1.9 MB` `.dmg`).
- **Hardened Claude Cache & Bounded `--claude-statusline`**: Capped `--claude-statusline` stdin and cache reads at 1 MiB (`O_NOFOLLOW` regular-file check), pinned cache operations to an `O_DIRECTORY | O_NOFOLLOW` `dirFd` (`fchmod` `0700`, advisory `flock`, `openat` `0600`, checked `fsync`/`close`, atomic `renameat`), persisted per-bucket `observedAt` TTLs, and filtered relative `PATH` components in `CLIResolver`.
- **Subprocess & Packaging Hardening**: Guarded `kill(pid, SIGKILL)` with `pid > 0`, added `POLLNVAL` handling and strict JSON-RPC `id==2` validation in `CLIResolver`/`CodexQuotaProvider`, validated `.iconset` targets safely in `scripts/generate_icon.swift`, hardened `VERSION` regexes and `mktemp -d` staging in packaging scripts, and sanitized `--probe` output strings.

### Fixed
- **Antigravity Disabled Buckets**: Filtered out `disabled: true` buckets returned by `agy usage --json` so disabled models never distort remaining quota percentages or render phantom rings.
- **Preview & Timer Lifecycle**: Prevented timer creation when mutating non-running `MonitorStore` instances (e.g., `--render-preview`) and replaced force-unwraps in `PreviewRenderer` with typed error handling.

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

[Unreleased]: https://github.com/sumingcheng/QuotaPulse/compare/v0.5.1...HEAD
[0.5.1]: https://github.com/sumingcheng/QuotaPulse/compare/v0.5.0...v0.5.1
[0.5.0]: https://github.com/sumingcheng/QuotaPulse/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/sumingcheng/QuotaPulse/compare/v0.3.1...v0.4.0
[0.3.1]: https://github.com/sumingcheng/QuotaPulse/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/sumingcheng/QuotaPulse/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/sumingcheng/QuotaPulse/compare/v0.1.1...v0.2.0
[0.1.1]: https://github.com/sumingcheng/QuotaPulse/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/sumingcheng/QuotaPulse/releases/tag/v0.1.0
