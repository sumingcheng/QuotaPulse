<p align="center">
  <img src="assets/icon.png" width="112" height="112" alt="QuotaPulse Icon" />
</p>

<h1 align="center">QuotaPulse</h1>

<p align="center">
  <strong>Ultra-lightweight native macOS menu bar monitor for CPU, Memory, Antigravity (<code>agy</code>), Codex, and Claude Code quotas.</strong>
</p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.0%2B%20(Apple%20Silicon)-000000?style=flat-square&logo=apple" alt="macOS 14+ Apple Silicon" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/Dependencies-0-2ea44f?style=flat-square" alt="Zero Dependencies" />
  <img src="https://img.shields.io/badge/DMG%20Size-~1.8%20MB-0ea5e9?style=flat-square" alt="DMG Size ~1.8 MB" />
  <img src="https://img.shields.io/badge/License-MIT-6366f1?style=flat-square" alt="MIT License" />
</p>

---

## Preview

<p align="center">
  <img src="assets/preview.png" width="380" alt="QuotaPulse Dark Mode Preview" />
  &nbsp;
  <img src="assets/preview_light.png" width="380" alt="QuotaPulse Light Mode Preview" />
</p>

```text
Icon Only (Default, ~26pt — zero menu bar clutter; hover shows live summary, subtle dot on low quota/alert)
Stacked   (Optional, ~98pt):   CPU 8% | AGY 96%  /  MEM 82% | CDX 56%
Standard  (Optional, ~222pt):  CPU 8%  MEM 82%  AGY 96%  CDX 56%
Compact   (Optional, ~181pt):  C 8% · M 82% · A 96% · X 56%
```

- **Monospaced tabular digits** prevent menu bar width jitter as values change.
- **Automatic semantic tinting** shifts values to amber/red only when CPU/Memory spikes, memory pressure elevates, or remaining AI quota drops below 25% / 10%.
- **Lowest-headroom headline**: `AGY` and `CDX` display the tightest remaining quota across active rolling windows in the menu bar, while clicking reveals every model group, progress bar, and reset countdown.

---

## Why QuotaPulse?

Most developer status bar utilities either wrap a Chromium runtime (Electron) or only track one side of your workflow—hardware **or** AI quotas. **QuotaPulse** unifies both in a single pure-Swift native macOS binary:

| Metric | QuotaPulse | Typical Electron Bar App |
| :--- | :--- | :--- |
| **Runtime** | Pure Swift 6 (`AppKit` + lazy `SwiftUI`) | Node.js + Chromium |
| **Bundle Size** | **~2.4 MB** | 150–300 MB |
| **Physical Memory** | **~23.3 MB** (`sample` measured) | 180–350 MB |
| **Idle CPU** | **0.00%** (100% kernel sleep) | 1–5% |
| **Third-Party Packages** | **0** | Hundreds |
| **Dock Icon** | None (`LSUIElement = true`) | Optional |

---

## Features

- **Bilingual UI (English & 简体中文)**: Automatically follows your macOS system language by default, with instant switching (`Follow System` / `English` / `简体中文`) from the right-click menu—no restart required.
- **Zero-Chrome Dynamic Apple Ring Popover**: Shows `CPU`, `Memory` | `AGY 5h` & `AGY 7d` | `Codex 5h` & `Codex 7d` | `Claude 5h` & `Claude 7d` as pure circular gauges with no header chrome or buttons. Uninstalled CLIs and absent 5-hour caps are hidden automatically; tap any ring to smoothly inspect details, and right-click the menu bar icon for settings or quit.
- **Direct Mach Kernel Telemetry (Zero Subprocesses)**
  - **CPU**: Reads kernel ticks directly via `host_processor_info` (total, user, system, core count, and 1m/5m load averages). Never spawns `top` or `ps`.
  - **Memory**: Matches macOS Activity Monitor (`App + Wired + Compressed`) via `host_statistics64` plus real-time kernel memory pressure (`kern.memorystatus_vm_pressure_level`).
- **Native Local AI Quota Tracking**
  - **Antigravity (`agy`)**: Queries the official `agy usage --json` CLI across model groups (Gemini, Claude/GPT) and rolling windows (`5h` & `Weekly`) with live reset countdowns.
  - **Codex (`codex`)**: Speaks the official `codex app-server --stdio` JSON-RPC 2.0 protocol (`account/rateLimits/read`), surfacing plan tier, remaining window percentages, credits, and reset timers—then immediately terminates the ephemeral process.
  - **Claude Code (`claude`)**: Integrates cleanly with Claude Code's official `statusLine` `rate_limits` JSON via the built-in `--claude-statusline` bridge (`5h` & `Weekly` limits, zero Keychain prompts, zero credential reads, auto-hidden when Claude Code is not installed).
- **Designed for Apple Silicon & Battery Life**
  - **Two-tier polling**: 2-second coalesced Mach sampling (`500ms` leeway) + configurable low-frequency quota polling (`1m` / `3m` / `5m` / `10m`, `15s` leeway) + instant refresh on click/wake.
  - **AppKit-first status bar**: Renders `NSAttributedString` directly onto `NSStatusBarButton`; the SwiftUI `NSPopover` is constructed lazily on first click.
  - **One-click Launch at Login**: Native `SMAppService.mainApp` integration.

---

## Architecture

```mermaid
flowchart LR
    subgraph HighFreq["High-Frequency (2s · Mach C APIs)"]
        M1["host_processor_info"] --> SM["SystemMonitor"]
        M2["host_statistics64 + sysctl"] --> SM
    end

    subgraph LowFreq["Low-Frequency (1m–10m · Official CLIs & Hooks)"]
        A1["agy usage --json"] --> AP["AntigravityQuotaProvider"]
        C1["codex app-server --stdio\n(account/rateLimits/read)"] --> CP["CodexQuotaProvider"]
        L1["Claude Code statusLine\n(--claude-statusline)"] --> LP["ClaudeCodeQuotaProvider"]
    end

    SM --> Store["MonitorStore (@MainActor)"]
    AP --> Store
    CP --> Store
    LP --> Store

    Store --> Bar["StatusBarRenderer\n(NSStatusItem · NSAttributedString)"]
    Store -. "Lazy on click" .-> Pop["PopoverView\n(NSPopover · SwiftUI)"]
```

### Privacy & Security Model
- **100% local execution** — QuotaPulse never calls third-party tracking endpoints and bundles no analytics SDKs.
- **Zero credential handling** — It delegates authentication completely to your existing local `agy` and `codex` CLIs. It never reads `~/.codex/auth.json`, browser cookies, keychain secrets, API keys, or OAuth tokens, and never logs account IDs.

---

## Requirements

- **Apple Silicon Mac (`arm64`, M1 or later)** running **macOS 14.0 (Sonoma)** or later *(Intel Macs are not targeted)*
- Optional local CLIs (uninstalled tools are hidden automatically):
  - [Antigravity CLI](https://antigravity.google) (`agy` v1.5.22+ supporting `agy usage --json`; auto-discovered from standard `PATH`, desktop app helpers, and `~/.gemini/bin` — note that `agy` CLI sign-in is separate from the desktop app, so run `agy login` once if prompted)
  - [Codex CLI](https://github.com/openai/codex) (`codex` supporting `codex app-server --stdio`)
  - [Claude Code](https://code.claude.com) (`claude` with official `statusLine` `rate_limits` hook)

---

## Install

### Option 1: Download Pre-Built macOS DMG (Recommended)

1. Download **`QuotaPulse-v0.3.1-macos-arm64.dmg`** from [GitHub Releases](https://github.com/sumingcheng/QuotaPulse/releases/latest) (~1.9 MB, Apple Silicon only).
2. Open the `.dmg` and drag **QuotaPulse** into **Applications**.
3. Since pre-release builds are ad-hoc signed, if macOS blocks the first launch, run once in Terminal:
   ```bash
   xattr -cr /Applications/QuotaPulse.app
   ```
   Then launch **QuotaPulse** from Applications or Spotlight.

### Optional: Enable Claude Code Sync (Zero Keychain Prompts)

If you use **Claude Code**, add this single `statusLine` entry to `~/.claude/settings.json`:

```json
{
  "statusLine": {
    "type": "command",
    "command": "/Applications/QuotaPulse.app/Contents/MacOS/QuotaPulse --claude-statusline"
  }
}
```

Whenever Claude Code runs, it pipes official `rate_limits` (`five_hour` & `seven_day`) to QuotaPulse, which stores only sanitized percentages & reset times in `~/Library/Caches/io.github.sumingcheng.QuotaPulse/claude-usage.json` (`0600`) and displays `Claude 5h` / `Claude 周` rings automatically.

### Option 2: Build from Source (Xcode / Swift 6.0+)

```bash
git clone https://github.com/sumingcheng/QuotaPulse.git
cd QuotaPulse

# Run unit tests
swift test

# Build optimized release bundle, generate app icon, ad-hoc sign, and install to /Applications/QuotaPulse.app
./scripts/build_and_install.sh

# Or package a distributable Apple Silicon .dmg into ./dist/ (reads ./VERSION by default)
./scripts/package_dmg.sh

# Launch QuotaPulse
open -a QuotaPulse
```

### One-Shot CLI Diagnostic Mode

Verify CPU, Memory, `agy`, and `codex` collection right from your terminal:

```bash
/Applications/QuotaPulse.app/Contents/MacOS/QuotaPulse --probe
```

Example output:

```text
MenuBar: CPU 18%  MEM 64%  AGY 96%  CDX 56%
CPU: 18.2% (user 11.4%, sys 6.8%, cores 10, load 1.87/1.86)
Memory: 64.1% (10.3 GB / 16.0 GB, pressure: Normal)
AGY status: ok
  - [Gemini] 5h: 97% (reset: 52m)
  - [Gemini] Weekly: 96% (reset: 21h 36m)
  - [Claude / GPT] 5h: 100% (reset: -)
  - [Claude / GPT] Weekly: 100% (reset: -)
Codex status: ok plan: PRO
  - [Codex] Weekly: 56% (reset: 2d 11h)
```

---

## Usage & Shortcuts

- **Left-click menu bar icon**: Open the pure zero-chrome 4-ring glass popover and automatically refresh CPU, Memory, `agy`, and `codex` quotas silently (with a 5s debounce). Tap any ring to smoothly reveal its detailed breakdown.
- **Right-click (or Ctrl-click) menu bar icon**: Native macOS menu for all preferences (Menu bar style, Memory `%`/`GB`, Background polling interval `1m`/`3m`/`5m`/`10m`, Language `Follow System`/`English`/`简体中文`, Launch at Login, Quit).

---

## Roadmap

- [x] Claude Code quota provider (`5h` & `Weekly` via official `statusLine` hook)
- [ ] Additional AI quota providers (Gemini CLI, Cursor)
- [ ] Customizable menu bar item visibility & ordering (e.g., hide CPU or swap order)
- [ ] macOS low-quota native notifications (optional alert threshold)
- [ ] Automated signed & notarized `.dmg` releases + Homebrew Cask formula

---

## Project Structure

```text
QuotaPulse/
├── Package.swift
├── Sources/
│   ├── QuotaPulseCore/              # Pure logic & collectors (fully unit-tested)
│   │   ├── Models.swift
│   │   ├── SystemMonitor.swift      # Mach host_processor_info & host_statistics64
│   │   ├── CLIResolver.swift        # LaunchServices-safe PATH lookup & timeout runner
│   │   ├── AntigravityQuotaProvider.swift
│   │   ├── CodexQuotaProvider.swift
│   │   └── Formatting.swift
│   └── QuotaPulseApp/               # Native macOS menu bar UI
│       ├── main.swift               # GUI entrypoint + --probe CLI mode
│       ├── AppDelegate.swift        # NSStatusItem, lazy NSPopover, wake observer
│       ├── MonitorStore.swift       # Coalesced timers & SMAppService integration
│       ├── StatusBarRenderer.swift  # Direct NSAttributedString menu bar renderer
│       └── PopoverView.swift        # Native SwiftUI popover + sparklines + settings
├── Tests/QuotaPulseCoreTests/
├── scripts/
│   ├── generate_icon.swift          # Procedural CoreGraphics .iconset generator
│   ├── build_and_install.sh         # Release build + bundle + ad-hoc sign + install
│   └── package_dmg.sh               # Apple Silicon arm64 .dmg + SHA256SUMS packager
└── assets/icon.png
```

---

## License

Released under the [MIT License](LICENSE).
