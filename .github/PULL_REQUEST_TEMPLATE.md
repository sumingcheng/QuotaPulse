## Summary
<!-- Briefly describe what this PR changes and why. -->

<!-- Fixes #123 -->

## Type of Change
- [ ] Bug fix
- [ ] Feature / new quota provider
- [ ] Performance or energy optimization
- [ ] Documentation / localization
- [ ] Build / CI / chore

## Verification
- [ ] `swift test` passes with zero errors
- [ ] `swift build -c release --arch arm64` succeeds cleanly
- [ ] Tested locally on macOS Apple Silicon (specify version & chip: `macOS __ / M__`)
- [ ] Verified `--probe` output (if touching telemetry or quota providers)

## Privacy & Architecture Checklist
- [ ] **Zero credentials touched**: does not read, store, transmit, or log tokens, cookies, API keys, Keychain items, or account IDs
- [ ] **Zero raw stderr leakage**: child stderr stays discarded to `/dev/null` and user-visible errors map to allowlisted `QuotaStatusReason` cases
- [ ] **Zero third-party dependencies**: uses Apple system frameworks only
- [ ] **Bilingual strings updated**: English & Simplified Chinese strings in `Localization.swift` stay in sync (if UI copy changed)

## Screenshots (UI changes only)
<!-- Attach Dark & Light mode (and EN / ZH if applicable) before/after screenshots. -->
