# Changelog

All notable changes to **QuotaPulse** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.0] - 2026-12-19

### Added
- **Native macOS Menu Bar Monitor** (`NSStatusItem` + lazy `NSPopover`) with zero Dock icon (`LSUIElement`) and zero third-party dependencies.
- **Direct Mach Kernel System Telemetry**:
  - Live CPU usage (total, user, system, 1m/5m load averages) via `host_processor_info`.
  - Activity Monitor–accurate memory usage (`App + Wired + Compressed`) and kernel memory pressure level via `host_statistics64` & `sysctlbyname`.
- **Official Local AI Quota Collectors**:
  - **Antigravity (`agy`)**: parses `agy usage --json` across model groups (`Gemini`, `Claude / GPT`) and rolling windows (`5h`, `Weekly`) with reset countdowns.
  - **Codex (`codex`)**: queries `codex app-server --stdio` via JSON-RPC `account/rateLimits/read` with automatic timeout & process cleanup.
- **Minimalist Native UI**:
  - Tabular monospaced menu bar rendering (`Standard` and `Compact` modes, `%` or `GB` memory toggle).
  - Lazy-loaded popover with 60-second CPU/Memory sparklines, per-bucket progress bars, and `SMAppService` Launch-at-Login support.
  - Right-click context menu for instant actions.
- **Diagnostics & Packaging**:
  - `--probe` one-shot CLI diagnostic mode for verifying telemetry and quota providers.
  - Automated `scripts/build_and_install.sh` + CoreGraphics icon generator (`scripts/generate_icon.swift`).
