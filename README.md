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
  <a href="https://github.com/sumingcheng/QuotaPulse/actions/workflows/ci.yml">
    <img src="https://img.shields.io/github/actions/workflow/status/sumingcheng/QuotaPulse/ci.yml?branch=main&style=flat-square&logo=githubactions&logoColor=white&label=CI" alt="CI Status" />
  </a>
  <a href="https://github.com/sumingcheng/QuotaPulse/releases/latest">
    <img src="https://img.shields.io/github/v/release/sumingcheng/QuotaPulse?style=flat-square&color=0ea5e9" alt="Latest Release" />
  </a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B%20(Apple%20Silicon)-000000?style=flat-square&logo=apple" alt="macOS 14+ Apple Silicon" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/Dependencies-0-2ea44f?style=flat-square" alt="Zero Dependencies" />
  <img src="https://img.shields.io/badge/DMG%20Size-~2%20MB-0ea5e9?style=flat-square" alt="DMG Size ~2 MB" />
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-MIT-6366f1?style=flat-square" alt="MIT License" />
  </a>
</p>

---

## Preview

### Popover (Dark & Light)

<p align="center">
  <img src="assets/preview.png" width="380" alt="QuotaPulse Dark Mode Preview" />
  &nbsp;
  <img src="assets/preview_light.png" width="380" alt="QuotaPulse Light Mode Preview" />
</p>

### Native macOS Settings (Dark & Light)

<p align="center">
  <img src="assets/settings_dark_en.png" width="380" alt="QuotaPulse Settings Dark Mode" />
  &nbsp;
  <img src="assets/settings_light_en.png" width="380" alt="QuotaPulse Settings Light Mode" />
</p>

```text
Icon Only (Default, ~26pt — monochrome open-ring + pulse dot; hover shows live summary, dot tints on low quota/load)
Stacked   (Optional, ~98pt):   CPU 8% | AGY 96%  /  MEM 64% | CDX 56%
Standard  (Optional, ~222pt):  CPU 8%  MEM 64%  AGY 96%  CDX 56%
Compact   (Optional, ~181pt):  C 8% · M 64% · A 96% · X 56%
```

- **Monospaced tabular digits** prevent menu bar width jitter as values change.
- **Automatic semantic tinting** keeps the menu bar monochrome when healthy, shifting to orange/red only when CPU/Memory spikes, memory pressure elevates, or remaining AI quota drops below 25% / 10% (20% / 10% for the Icon Only pulse dot).
- **Independent AGY pool visibility**: In Icon Only hover tooltips and the ring popover, Antigravity splits independent `Gemini` and `Partner` (Claude/GPT) pools automatically so an exhausted partner pool never masks healthy Gemini headroom.

---

## Why QuotaPulse?

Most developer status bar utilities either embed a Chromium runtime (Electron) or only track one half of your workflow—hardware **or** AI quotas. **QuotaPulse** unifies both in a single pure-Swift native macOS binary:

| Metric | QuotaPulse | Typical Electron Bar App |
| :--- | :--- | :--- |
| **Runtime** | Pure Swift 6 (`AppKit` + lazy `SwiftUI`) | Node.js + Chromium |
| **Binary / Bundle / DMG** | **~1.0 MB** stripped binary · **~2.4 MB** `.app` · **~2 MB** DMG | 150–300 MB |
| **Physical Memory** | **~23.3 MB** (`sample` measured) | 180–350 MB |
| **Idle CPU** | **0.00%** sampled idle CPU | 1–5% |
| **Third-Party Packages** | **0** | Hundreds |
| **Dock Icon** | None (`LSUIElement = true`) | Optional |

---

## Features

- **Minimal Dynamic Apple Ring Popover**: Shows `CPU` & `Memory` alongside active AI quota rings (`AGY`, `Codex`, `Claude`) as pure circular gauges with only a subtle top-right settings gear (`gearshape`). Tap any ring to expand its frosted detail drawer (CPU user/sys + load, Memory breakdown + pressure, or per-model/window percentages, reset countdowns, and credits), or click the gear / press `⌘,` to open Settings.
- **Native macOS Settings Window & Live Appearance Themes**: Apple System Settings–style grouped-card preferences window organizing **General** (Launch at Login, Language, Appearance), **Menu Bar** (Style, Memory unit), **Quota Polling** (interval, live `agy` / `codex` / `claude` connection status & hints, Refresh Now), and **About**. Switch between **System**, **Light**, and **Dark** themes live across both the popover and Settings window—and the Settings `NSHostingController` tears down automatically when closed to keep idle memory minimal.
- **Independent AGY `Gemini` & `Partner` Pools**: Parses `agy usage --json`, filters disabled and expired buckets, and splits independent Antigravity model pools (`Gemini` vs. `Partner` Claude/GPT) into separate rings automatically. Auto-discovers `agy` v1.5.22+ from standard `PATH`, Homebrew, `nvm`, desktop app helpers (`/Applications/Antigravity.app`, `/Applications/Gemini.app`), and `~/.gemini/bin`, skipping older `< v1.5.22` copies.
- **Auto-Hide Uninstalled & Unconfigured Providers**: Providers whose CLI is not installed or not yet signed in/configured resolve to `.notInstalled` / `.unavailable` and stay completely hidden in both the menu bar and popover. Absent windows (such as weekly-only Codex plans without a 5-hour cap) are omitted automatically.
- **Bilingual UI (English & 简体中文)**: Automatically follows your macOS system language by default (`CFBundleLocalizations = ["en", "zh_CN"]`), with instant live switching (`Follow System` / `English` / `简体中文`) from either the Settings window or the right-click menu—no restart required.
- **Direct Mach Kernel Telemetry (Zero Subprocesses)**
  - **CPU**: Reads kernel ticks directly via `host_statistics` (`HOST_CPU_LOAD_INFO`) plus `getloadavg` with zero VM page allocations per sample (total, user, system, core count, 1m/5m load averages). Never spawns `top` or `ps`.
  - **Memory**: Matches macOS Activity Monitor (`App + Wired + Compressed`) via `host_statistics64` plus real-time kernel memory pressure via pre-resolved sysctl MIB (`kern.memorystatus_vm_pressure_level`).
- **Official Local AI Quota Protocols**
  - **Antigravity (`agy`)**: Runs `agy usage --json` across active model groups and rolling windows (`5h`, `Weekly`) with live reset countdowns.
  - **Codex (`codex`)**: Speaks `codex app-server --stdio` JSON-RPC 2.0 (`initialize` → `initialized` → `account/rateLimits/read`), surfacing plan tier, remaining window percentages, credits, and reset timers—then immediately terminates and reaps the ephemeral process.
  - **Claude Code (`claude`)**: Zero-Keychain integration via Claude Code's official `statusLine` `rate_limits` hook using the built-in `--claude-statusline` bridge (1 MiB stdin cap, `5h` & `7d` limits, `0700` cache directory + `0600` atomic sanitized cache, zero credential reads).
- **Designed for Apple Silicon & Battery Life**
  - **Adaptive two-tier polling**: CPU/Memory samples every **2s** (`500ms` leeway) while the popover is open or text styles are active, and backs off to **15s** (`3s` leeway) in default Icon Only mode when idle. AI quotas poll every `1m` / `3m` (default) / `5m` / `10m` (`15s` leeway), plus silent refresh on click (5s monotonic debounce) and system wake.
  - **AppKit-first status bar & zero-idle-RSS popover**: Renders cached vector icons and diffed `NSAttributedString` directly on `NSStatusBarButton` (0 redraws when unchanged), constructs the SwiftUI `NSPopover` lazily on first click, and releases it on close to keep idle memory minimal.
  - **Zero-allocation hot paths**: Custom UTF-8 RFC 3339 / ISO 8601 parser, `stat(2)`-validated CLI discovery cache, and stripped release binaries (`strip -S -x`).
  - **Native Launch at Login**: Powered by `SMAppService.mainApp` with `.requiresApproval` guidance.

---

## Architecture

```mermaid
flowchart LR
    subgraph HighFreq["System Telemetry (Mach C APIs · 2s active / 15s idle)"]
        M1["host_statistics (HOST_CPU_LOAD_INFO) + getloadavg"] --> SM["SystemMonitor"]
        M2["host_statistics64 + sysctl MIB"] --> SM
    end

    subgraph LowFreq["AI Quotas (1m–10m · Official CLIs & Hooks)"]
        A1["agy usage --json"] --> AP["AntigravityQuotaProvider"]
        C1["codex app-server --stdio\n(account/rateLimits/read)"] --> CP["CodexQuotaProvider"]
        L1["Claude Code statusLine\n(--claude-statusline)"] --> LP["ClaudeCodeQuotaProvider"]
    end

    SM --> Store["MonitorStore (@MainActor)"]
    AP --> Store
    CP --> Store
    LP --> Store

    Store --> Bar["StatusBarRenderer\n(NSStatusItem · AppKit)"]
    Store -. "Lazy on click" .-> Pop["PopoverView\n(NSPopover · SwiftUI)"]
    Store -. "Lazy on ⌘, / gear" .-> Set["SettingsView\n(NSWindow · SwiftUI)"]
```

### Privacy & Security Model

- **100% local, zero telemetry**: Zero third-party packages and zero analytics or network tracking endpoints.
- **Zero credential access**: Never reads, stores, transmits, or logs `~/.codex/auth.json`, `~/.claude/.credentials.json`, Keychain items, browser cookies, API keys, OAuth tokens, or account IDs.
- **Zero raw `stderr` leakage, hardened cache & stripped binaries**: Child `stderr` is discarded at kernel level (`/dev/null`), surfaced errors map strictly through allowlisted `QuotaStatusReason` codes, `--claude-statusline` caps stdin at 1 MiB and writes atomically (`0600`) inside a `0700` cache directory, and release binaries are stripped (`strip -S -x`) so no local build paths leak. See [SECURITY.md](SECURITY.md) for full details.

---

## Requirements

- **Apple Silicon Mac (`arm64`, M1 or later)** running **macOS 14.0 (Sonoma)** or later *(Intel Macs are not targeted)*
- Optional local CLIs (uninstalled or unconfigured tools stay hidden automatically):
  - [Antigravity CLI](https://antigravity.google) (`agy` v1.5.22+ supporting `agy usage --json`)
  - [Codex CLI](https://github.com/openai/codex) (`codex` supporting `codex app-server --stdio`)
  - [Claude Code](https://code.claude.com) (`claude` with official `statusLine` `rate_limits` hook)

---

## Install

### Option 1: Download Pre-Built macOS DMG (Recommended)

1. Download the latest **`QuotaPulse-v*-macos-arm64.dmg`** and **`SHA256SUMS.txt`** from [GitHub Releases](https://github.com/sumingcheng/QuotaPulse/releases/latest) (~2 MB, Apple Silicon only).
2. **Verify the SHA-256 checksum** before opening:
   ```bash
   shasum -a 256 -c SHA256SUMS.txt
   ```
3. Open the `.dmg` and drag **QuotaPulse** into **Applications**.
4. Since current releases are ad-hoc signed (not yet notarized with a paid Apple Developer ID), macOS Gatekeeper (including macOS Sequoia) blocks quarantined ad-hoc apps on first launch. After verifying the checksum, remove only the quarantine attribute:
   ```bash
   xattr -d com.apple.quarantine /Applications/QuotaPulse.app
   ```
   Then open **QuotaPulse** from Applications or Spotlight.

### Optional: Enable Claude Code Sync (Zero Keychain Prompts)

If you use **Claude Code**, add this `statusLine` entry to `~/.claude/settings.json`:

```json
{
  "statusLine": {
    "type": "command",
    "command": "/Applications/QuotaPulse.app/Contents/MacOS/QuotaPulse --claude-statusline"
  }
}
```

Whenever Claude Code runs, it pipes official `rate_limits` (`five_hour` & `seven_day`) to QuotaPulse, which stores only sanitized percentages and reset times in `~/Library/Caches/io.github.sumingcheng.QuotaPulse/claude-usage.json` (`0600`) and displays `Claude 5h` / `Claude 7d` rings automatically.

### Option 2: Build from Source (Xcode / Swift 6.0+)

```bash
git clone https://github.com/sumingcheng/QuotaPulse.git
cd QuotaPulse

# Run unit & subprocess tests (requires Xcode / XCTest)
swift test

# Build release bundle, generate app icon, ad-hoc sign, and install to /Applications/QuotaPulse.app
./scripts/build_and_install.sh

# Or package a distributable Apple Silicon .dmg + SHA256SUMS into ./dist/
./scripts/package_dmg.sh

# Launch QuotaPulse
open -a QuotaPulse
```

### One-Shot CLI Diagnostic Mode (`--probe`)

Verify CPU, Memory, Antigravity, Codex, and Claude Code collection directly in Terminal:

```bash
/Applications/QuotaPulse.app/Contents/MacOS/QuotaPulse --probe
```

Example output:

```text
MenuBar: CPU 18%  MEM 64%  AGY 96%  CDX 56%
CPU: 18.2% (user 11.4%, sys 6.8%, cores 10, load 1.87/1.86)
Memory: 64.1% (10.3 GB / 16.0 GB, pressure: Normal)
Antigravity status: ok
  - [Gemini] 5h: 97% (reset: 52m)
  - [Gemini] Weekly: 96% (reset: 21h 36m)
  - [Claude / GPT] 5h: 100% (reset: -)
  - [Claude / GPT] Weekly: 100% (reset: -)
Codex status: ok plan: PRO
  - [Codex] Weekly: 56% (reset: 2d 11h)
Claude Code status: notInstalled
```

---

## Usage & Shortcuts

- **Left-click menu bar icon**: Open the dynamic ring popover and silently refresh CPU, Memory, and AI quotas (5s monotonic debounce, or immediately if any window just crossed its reset time). Tap any ring to reveal its detailed breakdown, or click the subtle top-right gear icon to open **Settings**.
- **Native Settings window (`⌘,` from popover or right-click → Settings…, `⌘W` to close)**: Manage Launch at Login, Language (`Follow System` / `English` / `简体中文`), Appearance (`System` / `Light` / `Dark`), Menu Bar Style (`Icon Only` / `Stacked` / `Standard` / `Compact`), Memory unit (`%` / `GB`), Background Refresh (`1m` / `3m` / `5m` / `10m`), live provider status (`agy`, `codex`, `claude`) with **Refresh Now**, and Quit.
- **Right-click (or Ctrl-click) menu bar icon**: Quick native macOS menu with direct access to **Settings… (`⌘,`)**, Menu Bar Style, Memory unit, Background Refresh, Language, Appearance (`System` / `Light` / `Dark`), Launch at Login, and Quit (`⌘Q`).

---

## FAQ & Troubleshooting

<details>
<summary><strong>macOS blocks the first launch (unnotarized / ad-hoc signed build)</strong></summary>

Current releases are ad-hoc signed rather than notarized with a paid Apple Developer ID, so macOS Gatekeeper (including macOS 15 Sequoia, which may report that an ad-hoc quarantined app cannot be verified or appears damaged) blocks downloaded `.dmg` builds on first launch. Verify `SHA256SUMS.txt` first (`shasum -a 256 -c SHA256SUMS.txt`), then after dragging **QuotaPulse.app** to `/Applications`, clear only the quarantine attribute:

```bash
xattr -d com.apple.quarantine /Applications/QuotaPulse.app
```

Alternatively, build and sign locally from source via `./scripts/build_and_install.sh`.
</details>

<details>
<summary><strong>Antigravity (<code>agy</code>) isn't showing up even though I'm signed into the desktop app</strong></summary>

The `agy` CLI maintains its own sign-in state separate from the Antigravity desktop app, and requires **v1.5.22+** for `agy usage --json`. Because QuotaPulse hides unconfigured (`.unavailable`) providers automatically, check your CLI status in Terminal:

```bash
agy --version
agy login --status
agy login
```

If an older copy appears earlier in your `PATH`, update it (`agy update`) and confirm QuotaPulse detects a working CLI via `--probe`.
</details>

<details>
<summary><strong>How do I diagnose missing providers or check live quota data?</strong></summary>

Run the built-in diagnostic probe:

```bash
/Applications/QuotaPulse.app/Contents/MacOS/QuotaPulse --probe
```

It prints exact status codes (`ok`, `notInstalled`, `unavailable(...)`, `error(...)`) for every provider using strictly allowlisted status strings—no credentials, tokens, or raw stderr are ever printed.
</details>

<details>
<summary><strong>How does Launch at Login work?</strong></summary>

QuotaPulse uses Apple's native `SMAppService.mainApp` API. Make sure `QuotaPulse.app` is installed inside `/Applications`, then toggle **Launch at Login** in **Settings** (`⌘,`) or from the right-click menu. If macOS requires manual confirmation, QuotaPulse highlights the approval status and provides a direct button/menu action to open **System Settings → General → Login Items**.
</details>

<details>
<summary><strong>Claude Code isn't showing up after adding <code>statusLine</code></strong></summary>

Ensure the `claude` CLI is installed and run at least one turn in Claude Code after updating `~/.claude/settings.json` so Claude Code pipes `rate_limits` into `--claude-statusline`. Until active limits arrive (and whenever `claude` is uninstalled), QuotaPulse keeps the Claude section hidden.
</details>

---

## Roadmap

- [x] Claude Code quota provider (`5h` & `7d` via official `statusLine` hook)
- [x] GitHub Actions CI & automated Apple Silicon `.dmg` releases
- [ ] Additional AI quota providers (Gemini CLI, Cursor)
- [ ] Customizable menu bar item visibility & ordering
- [ ] Optional macOS native low-quota notifications
- [ ] Apple Developer ID notarized `.dmg` releases & Homebrew Cask formula

---

## Project Structure

```text
QuotaPulse/
├── Package.swift
├── VERSION
├── .github/
│   └── workflows/                   # macOS Apple Silicon CI & tagged DMG releases
├── Sources/
│   ├── QuotaPulseCore/              # Pure Swift 6 logic & collectors (unit-tested)
│   │   ├── Models.swift
│   │   ├── SystemMonitor.swift      # Zero-VM-alloc Mach host_statistics & host_statistics64
│   │   ├── CLIResolver.swift        # LaunchServices-safe PATH lookup & timeout runner
│   │   ├── AntigravityQuotaProvider.swift
│   │   ├── CodexQuotaProvider.swift
│   │   ├── ClaudeCodeQuotaProvider.swift
│   │   ├── Formatting.swift
│   │   └── Localization.swift       # Zero-dependency EN & zh-Hans strings
│   └── QuotaPulseApp/               # Native macOS menu bar UI
│       ├── main.swift               # GUI entrypoint + --probe + --claude-statusline + preview flags
│       ├── AppDelegate.swift        # NSStatusItem, lazy/release-on-close NSPopover, appearance sync, menu, wake observer
│       ├── MonitorStore.swift       # Adaptive coalesced timers, persisted preferences & SMAppService integration
│       ├── StatusBarRenderer.swift  # Cached AppKit vector mark & diffed NSAttributedString renderer
│       ├── PopoverView.swift        # Dynamic Apple ring popover, detail drawer & subtle settings gear
│       ├── SettingsView.swift       # Native macOS grouped-card Settings UI (Dark & Light)
│       ├── SettingsWindowController.swift  # Reusable lazy/release-on-close NSWindow + ⌘W/⌘, handling
│       └── PreviewRenderer.swift    # Retina Dark/Light EN & ZH popover & settings preview generator
├── Tests/QuotaPulseCoreTests/       # Parser, privacy schema, Mach port & fake-CLI subprocess tests
├── scripts/
│   ├── generate_icon.swift          # Procedural CoreGraphics .iconset generator
│   ├── build_and_install.sh         # Release build + strip -S -x + ad-hoc sign + rollback-safe install
│   └── package_dmg.sh               # Apple Silicon arm64 stripped .dmg + SHA256SUMS packager
└── assets/
```

---

## Contributing & Security

- Contributions are welcome—see [CONTRIBUTING.md](CONTRIBUTING.md) and our [Code of Conduct](CODE_OF_CONDUCT.md).
- To report a security or privacy issue privately, see [SECURITY.md](SECURITY.md).

## License

Released under the [MIT License](LICENSE).
