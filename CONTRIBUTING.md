# Contributing to QuotaPulse

Thank you for your interest in contributing to **QuotaPulse**! This project aims to stay ultra-lightweight, native, fast, and privacy-first.

## Engineering Principles

1. **Zero Bloat**: Keep dependencies at zero (Apple system frameworks only: `AppKit`, `SwiftUI`, `Darwin`, `ServiceManagement`, `Foundation`).
2. **Low Energy & Memory Footprint**:
   - Use Mach/Darwin APIs for system metrics — never spawn `top` or `ps` on a timer.
   - Keep `NSStatusItem` updates purely in AppKit (`NSAttributedString`), and instantiate SwiftUI views lazily inside `NSPopover`.
   - Use coalesced `DispatchSourceTimer` with generous leeway for Apple Silicon efficiency.
3. **Strict Privacy & Security**:
   - Only read quota data from official local CLI interfaces (`agy usage --json`, `codex app-server --stdio`, etc.).
   - Never read, store, transmit, or log user credentials, OAuth tokens, API keys, cookies, or account IDs.

## Local Development

```bash
# Run unit tests
swift test

# Run a single-shot live probe (CPU, Memory, AGY, Codex)
swift run QuotaPulse --probe

# Build release bundle, sign ad-hoc, and install to /Applications/QuotaPulse.app
./scripts/build_and_install.sh
```

## Adding a New AI Quota Provider

1. Create a new provider in `Sources/QuotaPulseCore/<Name>QuotaProvider.swift` returning `ProviderQuotaSnapshot`.
2. Reuse `CLIResolver` so binaries in `~/.local/bin` and `/opt/homebrew/bin` are discovered reliably when launched from Finder/LaunchServices.
3. Add unit tests for the response parser in `Tests/QuotaPulseCoreTests/`.
4. Wire the provider into `MonitorStore` and `PopoverView`.
