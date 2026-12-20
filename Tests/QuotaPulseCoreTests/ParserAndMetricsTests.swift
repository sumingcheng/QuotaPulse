import Foundation
import XCTest
@testable import QuotaPulseCore

final class ParserAndMetricsTests: XCTestCase {
    func testAntigravityJSONParsingAndExpiryFiltering() throws {
        let now = ISO8601DateFormatter().date(from: "2026-12-19T14:00:00Z")!
        let sample = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {
                      "id": "gemini-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0.9636,
                      "reset_time": "2026-12-20T12:20:11Z"
                    },
                    {
                      "id": "gemini-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 0.9905,
                      "reset_time": "2026-12-19T15:35:31Z"
                    }
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "buckets": [
                    {
                      "id": "3p-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 1.0
                    }
                  ]
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!

        let snapshot = try AntigravityQuotaProvider.parse(jsonData: sample, now: now)
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertEqual(snapshot.buckets.count, 3)
        XCTAssertEqual(snapshot.buckets[0].group, "Gemini")
        XCTAssertEqual(snapshot.buckets[0].label, "5h")
        XCTAssertEqual(snapshot.buckets[1].label, "Weekly")
        XCTAssertEqual(snapshot.buckets[2].group, "Claude / GPT")
        XCTAssertEqual(snapshot.headlineRemainingPercent(asOf: now), 96)

        // After gemini-5h expires (16:00Z), headline and rings must exclude expired 5h bucket
        // and split independent AGY pools (Gemini vs Claude/GPT) cleanly.
        let after5h = ISO8601DateFormatter().date(from: "2026-12-19T16:00:00Z")!
        let ringsAfter5h = snapshot.windowRings(displayPrefix: "AGY", language: .english, asOf: after5h)
        XCTAssertEqual(ringsAfter5h.map(\.title), ["Gemini 7d", "Claude/GPT 7d"])
        let ringsAfter5hZH = snapshot.windowRings(displayPrefix: "AGY", language: .chinese, asOf: after5h)
        XCTAssertEqual(ringsAfter5hZH.map(\.title), ["Gemini 周", "Claude/GPT 周"])
    }

    func testAntigravityFiltersDisabledBucketsAndSplitsIndependentGroups() throws {
        let now = ISO8601DateFormatter().date(from: "2026-12-20T13:12:00Z")!
        let sample = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {
                      "id": "gemini-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0.9484,
                      "reset_time": "2026-12-26T21:52:15Z"
                    },
                    {
                      "id": "gemini-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 0.9319,
                      "reset_time": "2026-12-20T14:26:21Z"
                    }
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "buckets": [
                    {
                      "id": "3p-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0,
                      "reset_time": "2026-12-25T05:26:23Z"
                    },
                    {
                      "id": "3p-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "disabled": true,
                      "remaining_fraction": 0.9261
                    }
                  ]
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!

        let snapshot = try AntigravityQuotaProvider.parse(jsonData: sample, now: now)
        XCTAssertEqual(snapshot.status, .ok)
        // Disabled 3p-5h bucket must be omitted so it never replaces Gemini's live 5h countdown
        XCTAssertEqual(snapshot.buckets.count, 3)
        XCTAssertFalse(snapshot.buckets.contains { $0.id == "3p-5h" })

        let ringsZH = snapshot.windowRings(displayPrefix: "AGY", language: .chinese, asOf: now)
        XCTAssertEqual(ringsZH.map(\.title), ["Gemini 5h", "Gemini 周", "Claude/GPT 周"])
        XCTAssertEqual(Int((ringsZH[0].remainingPercent ?? -1).rounded()), 93)
        XCTAssertNotNil(ringsZH[0].resetAt)
        XCTAssertEqual(Int((ringsZH[1].remainingPercent ?? -1).rounded()), 95)
        XCTAssertEqual(Int((ringsZH[2].remainingPercent ?? -1).rounded()), 0)

        let ringsEN = snapshot.windowRings(displayPrefix: "AGY", language: .english, asOf: now)
        XCTAssertEqual(ringsEN.map(\.title), ["Gemini 5h", "Gemini 7d", "Claude/GPT 7d"])

        let tooltipZH = PulseFormatting.menuBarSummaryText(
            system: .empty,
            providers: [snapshot],
            style: .icon,
            memoryUnit: .percent,
            language: .chinese,
            asOf: now
        )
        XCTAssertTrue(tooltipZH.contains("Gemini 93%"))
        XCTAssertTrue(tooltipZH.contains("Claude/GPT 0%"))

        let tooltipEN = PulseFormatting.menuBarSummaryText(
            system: .empty,
            providers: [snapshot],
            style: .icon,
            memoryUnit: .percent,
            language: .english,
            asOf: now
        )
        XCTAssertTrue(tooltipEN.contains("Gemini 93%"))
        XCTAssertTrue(tooltipEN.contains("Claude/GPT 0%"))
    }

    func testCodexRateLimitsParsingAndDistinctDictKeys() throws {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        let sample = """
        {
          "id": 2,
          "result": {
            "rateLimits": {
              "limitId": "codex",
              "planType": "pro",
              "primary": {
                "usedPercent": 43,
                "windowDurationMins": 10080,
                "resetsAt": 1797905193
              },
              "secondary": {
                "usedPercent": 12,
                "windowDurationMins": 300,
                "resetsAt": 1797310000
              },
              "credits": {
                "hasCredits": false,
                "unlimited": false,
                "balance": "0"
              }
            },
            "rateLimitsByLimitId": {
              "model-a": {
                "primary": { "usedPercent": 20, "windowDurationMins": 10080, "resetsAt": 1797905193 }
              },
              "model-b": {
                "primary": { "usedPercent": 10, "windowDurationMins": 10080, "resetsAt": 1797905193 }
              }
            }
          }
        }
        """.data(using: .utf8)!

        let snapshot = try CodexQuotaProvider.parseRateLimitsRPC(jsonLine: sample, now: now)
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertEqual(snapshot.planBadge, "PRO")
        // Verify dictionary keys are preserved as unique IDs & distinct group names
        let ids = snapshot.buckets.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertTrue(ids.contains("model-a-primary"))
        XCTAssertTrue(ids.contains("model-b-primary"))
        XCTAssertTrue(snapshot.buckets.contains { $0.id == "model-a-primary" && $0.group == "model-a" })
        XCTAssertTrue(snapshot.buckets.contains { $0.id == "model-b-primary" && $0.group == "model-b" })

        let ringsZH = snapshot.windowRings(displayPrefix: "Codex", language: .chinese, asOf: now)
        XCTAssertEqual(ringsZH.map(\.title), ["Codex 5h", "Codex 周"])
        XCTAssertEqual(Int(ringsZH[0].remainingPercent ?? -1), 88)
        XCTAssertEqual(Int(ringsZH[1].remainingPercent ?? -1), 57)

        let ringsEN = snapshot.windowRings(displayPrefix: "Codex", language: .english, asOf: now)
        XCTAssertEqual(ringsEN.map(\.title), ["Codex 5h", "Codex 7d"])
    }

    func testWindowRingsOmitsMissingFiveHourLimitAndRejectsOverflowTimestamp() throws {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        // Includes extreme out-of-range timestamp 1e30 — must NOT crash Double->Int conversion
        let weeklyOnly = """
        {
          "id": 2,
          "result": {
            "rateLimits": {
              "limitId": "codex",
              "planType": "pro",
              "primary": {
                "usedPercent": 1,
                "windowDurationMins": 10080,
                "resetsAt": 1e30
              },
              "secondary": null
            }
          }
        }
        """.data(using: .utf8)!

        let codexSnap = try CodexQuotaProvider.parseRateLimitsRPC(jsonLine: weeklyOnly, now: now)
        let codexRings = codexSnap.windowRings(displayPrefix: "Codex", language: .chinese, asOf: now)
        XCTAssertEqual(codexRings.count, 1)
        XCTAssertEqual(codexRings[0].title, "Codex 周")
        XCTAssertNil(codexRings[0].resetAt)
        XCTAssertNil(PulseFormatting.formatResetCountdown(to: Date(timeIntervalSince1970: 1e30), from: now))
    }

    func testClaudeCodeStatusLinePrivacyMergeTTLAndUninstall() async throws {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let fiveHourReset = Int(now.addingTimeInterval(3 * 3600).timeIntervalSince1970)
        let weekReset = Int(now.addingTimeInterval(5 * 86400).timeIntervalSince1970)

        let statusLineJSON = """
        {
          "model": { "display_name": "Claude Opus 4.7" },
          "cwd": "/private/secret/project",
          "api_key": "sk-ant-should-never-persist",
          "rate_limits": {
            "five_hour": { "used_percentage": 34.0, "resets_at": \(fiveHourReset) },
            "seven_day": { "used_percentage": 12.0, "resets_at": \(weekReset) }
          }
        }
        """.data(using: .utf8)!

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quotapulse-test-claude-dir-\(UUID().uuidString)")
        let tempFile = tempDir.appendingPathComponent("claude-usage.json")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let statusOutput = try ClaudeCodeQuotaProvider.ingestStatusLineStdin(statusLineJSON, to: tempFile, now: now)
        XCTAssertEqual(statusOutput, "QuotaPulse · 5h 66% · 7d 88%")

        // Verify newly created cache directory has restrictive 0700 permissions
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: tempDir.path)
        let dirPosix = (dirAttrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(dirPosix, 0o700)

        // Strict recursive schema & privacy assertion (immune to JSON slash escaping!)
        let savedData = try Data(contentsOf: tempFile)
        let decodedObj = try XCTUnwrap(JSONSerialization.jsonObject(with: savedData) as? [String: Any])
        let allowedTopKeys: Set<String> = ["updatedAt", "credits", "buckets"]
        XCTAssertTrue(Set(decodedObj.keys).isSubset(of: allowedTopKeys), "Unexpected top keys: \(decodedObj.keys)")
        let bucketsArr = try XCTUnwrap(decodedObj["buckets"] as? [[String: Any]])
        let allowedBucketKeys: Set<String> = ["id", "group", "label", "remainingPercent", "resetAt", "observedAt"]
        for bucketDict in bucketsArr {
            XCTAssertTrue(Set(bucketDict.keys).isSubset(of: allowedBucketKeys))
            for (_, v) in bucketDict {
                if let s = v as? String {
                    XCTAssertFalse(s.contains("secret"))
                    XCTAssertFalse(s.contains("sk-ant"))
                }
            }
        }

        // Verify strict 0600 POSIX file permissions
        let attrs = try FileManager.default.attributesOfItem(atPath: tempFile.path)
        let posix = (attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(posix, 0o600)

        // Empty statusLine update (before first API turn) MUST preserve valid unexpired cached quotas
        let emptyTurnJSON = """
        { "model": { "display_name": "Claude Opus 4.7" } }
        """.data(using: .utf8)!
        let preservedOutput = try ClaudeCodeQuotaProvider.ingestStatusLineStdin(
            emptyTurnJSON,
            to: tempFile,
            now: now.addingTimeInterval(60)
        )
        XCTAssertEqual(preservedOutput, "QuotaPulse · 5h 66% · 7d 88%")

        // Partial update (only five_hour) merges while preserving seven_day
        let partialJSON = """
        { "rate_limits": { "five_hour": { "used_percentage": 50.0, "resets_at": \(fiveHourReset) } } }
        """.data(using: .utf8)!
        let mergedOutput = try ClaudeCodeQuotaProvider.ingestStatusLineStdin(
            partialJSON,
            to: tempFile,
            now: now.addingTimeInterval(120)
        )
        XCTAssertEqual(mergedOutput, "QuotaPulse · 5h 50% · 7d 88%")

        // Expired 5h window is automatically omitted while valid 7d remains
        let provider = ClaudeCodeQuotaProvider(snapshotURL: tempFile, detectInstalledCLI: { true })
        let fetchedLater = await provider.fetch(now: now.addingTimeInterval(4 * 3600))
        XCTAssertEqual(fetchedLater.windowRings(displayPrefix: "Claude", language: .chinese, asOf: now.addingTimeInterval(4 * 3600)).map(\.title), ["Claude 周"])

        // Uninstalled Claude CLI must return .notInstalled EVEN IF a leftover cache file still exists
        let uninstalledProvider = ClaudeCodeQuotaProvider(snapshotURL: tempFile, detectInstalledCLI: { false })
        let uninstalledSnap = await uninstalledProvider.fetch(now: now)
        XCTAssertEqual(uninstalledSnap.status, .notInstalled)
        XCTAssertFalse(uninstalledSnap.isVisibleInUI)
        XCTAssertTrue(uninstalledSnap.windowRings(displayPrefix: "Claude", language: .english, asOf: now).isEmpty)

        // Unconfigured providers (.unavailable) must also stay hidden from menu bar & popover UI
        let missingCache = FileManager.default.temporaryDirectory
            .appendingPathComponent("quotapulse-missing-\(UUID().uuidString).json")
        let unconfiguredProvider = ClaudeCodeQuotaProvider(snapshotURL: missingCache, detectInstalledCLI: { true })
        let unconfiguredSnap = await unconfiguredProvider.fetch(now: now)
        XCTAssertEqual(unconfiguredSnap.status, .unavailable(.claudeNeedsStatusLine))
        XCTAssertFalse(unconfiguredSnap.isVisibleInUI)
        XCTAssertTrue(unconfiguredSnap.windowRings(displayPrefix: "Claude", language: .chinese, asOf: now).isEmpty)

        let signedOutAgy = ProviderQuotaSnapshot(
            providerName: "Antigravity",
            shortCode: "AGY",
            status: .unavailable(.agyNotSignedIn)
        )
        XCTAssertFalse(signedOutAgy.isVisibleInUI)
        XCTAssertTrue(signedOutAgy.windowRings(displayPrefix: "AGY", language: .chinese, asOf: now).isEmpty)

        let errorAgy = ProviderQuotaSnapshot(
            providerName: "Antigravity",
            shortCode: "AGY",
            status: .error(.cliTimedOut(tool: "agy"))
        )
        XCTAssertTrue(errorAgy.isVisibleInUI)
        XCTAssertEqual(errorAgy.windowRings(displayPrefix: "AGY", language: .chinese, asOf: now).count, 1)

        // Undated bucket must expire after 6h maxUndatedCacheAgeSeconds
        let undatedJSON = """
        { "five_hour": { "utilization": 20.0 } }
        """.data(using: .utf8)!
        let undatedFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("quotapulse-test-undated-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: undatedFile) }
        _ = try ClaudeCodeQuotaProvider.ingestStatusLineStdin(undatedJSON, to: undatedFile, now: now)
        let undatedProvider = ClaudeCodeQuotaProvider(snapshotURL: undatedFile, detectInstalledCLI: { true })
        let staleFetch = await undatedProvider.fetch(now: now.addingTimeInterval(7 * 3600))
        XCTAssertNotEqual(staleFetch.status, .ok)
    }

    func testBilingualSystemLanguageResolutionAndStrings() {
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["zh-Hans-CN", "en-US"]), .chinese)
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["zh-Hant-TW"]), .chinese)
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["en-US"]), .english)
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["ja-JP"]), .english)
        XCTAssertEqual(AppLanguage.english.resolved(preferredLanguages: ["zh-Hans-CN"]), .english)
        XCTAssertEqual(AppLanguage.chinese.resolved(preferredLanguages: ["en-US"]), .chinese)

        XCTAssertEqual(L10n.memoryTitle(.english), "Mem")
        XCTAssertEqual(L10n.memoryTitle(.chinese), "内存")
        XCTAssertEqual(L10n.cores(10, .english), "10C")
        XCTAssertEqual(L10n.cores(10, .chinese), "10核")
        XCTAssertEqual(L10n.shortWindow("weekly", .english), "7d")
        XCTAssertEqual(L10n.shortWindow("weekly", .chinese), "周")
        XCTAssertEqual(L10n.agyGroupPrefix("Claude and GPT models", .english), "Claude/GPT")
        XCTAssertEqual(L10n.agyGroupPrefix("Claude and GPT models", .chinese), "Claude/GPT")
        XCTAssertEqual(L10n.agyGroupPrefix("Partner", .chinese), "Claude/GPT")
        XCTAssertEqual(L10n.agyGroupPrefix("3p", .english), "Claude/GPT")
        XCTAssertEqual(L10n.agyGroupPrefix("Gemini Models", .chinese), "Gemini")
        XCTAssertEqual(L10n.statusReason(.claudeNeedsStatusLine, .english), "Configure statusLine in ~/.claude/settings.json")
        XCTAssertEqual(L10n.statusReason(.claudeNeedsStatusLine, .chinese), "请在 ~/.claude/settings.json 配置 statusLine")
        XCTAssertEqual(L10n.statusReason(.agyNotSignedIn, .english), "Run agy login in Terminal (CLI sign-in is separate from desktop app)")
        XCTAssertEqual(L10n.statusReason(.agyNotSignedIn, .chinese), "请先在终端运行 agy login（CLI 与桌面版登录态独立）")
        XCTAssertEqual(L10n.statusReason(.agyUnsupportedVersion, .english), "agy CLI is too old — update to v1.5.22+ (run agy update)")
        XCTAssertEqual(L10n.statusReason(.agyUnsupportedVersion, .chinese), "agy 版本过旧，请升级至 v1.5.22+（运行 agy update）")
    }

    func testAntigravityVersionParsingAndComparison() {
        XCTAssertEqual(
            AntigravityQuotaProvider.parseCLIVersion("1.5.21\n"),
            AntigravityQuotaProvider.CLIVersion(major: 1, minor: 5, patch: 21)
        )
        XCTAssertEqual(
            AntigravityQuotaProvider.parseCLIVersion("agy version v1.5.22-rc.1 (build 99)"),
            AntigravityQuotaProvider.CLIVersion(major: 1, minor: 5, patch: 22)
        )
        XCTAssertEqual(
            AntigravityQuotaProvider.parseCLIVersion("1.6.1"),
            AntigravityQuotaProvider.CLIVersion(major: 1, minor: 6, patch: 1)
        )
        XCTAssertNil(AntigravityQuotaProvider.parseCLIVersion("unknown"))

        let oldVer = AntigravityQuotaProvider.CLIVersion(major: 1, minor: 5, patch: 21)
        let minVer = AntigravityQuotaProvider.minimumSupportedVersion
        let newVer = AntigravityQuotaProvider.CLIVersion(major: 1, minor: 6, patch: 1)
        XCTAssertTrue(oldVer < minVer)
        XCTAssertFalse(minVer < minVer)
        XCTAssertTrue(minVer < newVer)
    }

    func testFormattingHelpers() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        XCTAssertEqual(
            PulseFormatting.formatResetCountdown(to: now.addingTimeInterval(2 * 3600 + 54 * 60), from: now),
            "2h 54m"
        )
        XCTAssertEqual(
            PulseFormatting.formatResetCountdown(to: now.addingTimeInterval(4 * 86400 + 18 * 3600), from: now),
            "4d 18h"
        )
        XCTAssertEqual(PulseFormatting.formatGB(16 * 1_073_741_824), "16.0 GB")
        XCTAssertEqual(PulseFormatting.formatGB(16 * 1_073_741_824, compact: true), "16.0G")
        XCTAssertEqual(
            PulseFormatting.formatMemoryRatio(
                usedBytes: UInt64(12.5 * 1_073_741_824.0),
                totalBytes: 16 * 1_073_741_824
            ),
            "12.5/16G"
        )
        XCTAssertEqual(PulseFormatting.formatGB(0), "0.0 GB")
        XCTAssertEqual(PulseFormatting.formatGB(0, compact: true), "0.0G")
    }

    func testZeroAllocISO8601ParserParityAndEdgeCases() throws {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]

        let validSamples = [
            "2000-01-01T00:00:00Z",
            "2000-02-29T12:34:56Z",
            "2024-02-29T23:59:59Z",
            "2026-12-20T12:20:11Z",
            "2026-12-20T12:20:11.5Z",
            "2026-12-20T12:20:11.123Z",
            "2026-12-20T12:20:11.123456Z",
            "2026-12-20T20:20:11+08:00",
            "2026-12-20T07:50:11-04:30",
            "2026-12-20T20:20:11.250+08:00"
        ]

        for sample in validSamples {
            let parsed = TimestampGuard.parseISO8601(sample)
            let expected = withFrac.date(from: sample) ?? plain.date(from: sample)
            XCTAssertNotNil(parsed, "Expected valid parse for \(sample)")
            if let parsed, let expected {
                XCTAssertEqual(parsed.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.001, "Mismatch for \(sample)")
            }
        }

        // Additional RFC3339 variants: lowercase t/z, compact ±HHMM, ±HH, 9 fractional digits
        XCTAssertEqual(
            TimestampGuard.parseISO8601("2026-12-20t12:20:11z")?.timeIntervalSince1970,
            TimestampGuard.parseISO8601("2026-12-20T12:20:11Z")?.timeIntervalSince1970
        )
        XCTAssertEqual(
            TimestampGuard.parseISO8601("2026-12-20T20:20:11+0800")?.timeIntervalSince1970,
            TimestampGuard.parseISO8601("2026-12-20T12:20:11Z")?.timeIntervalSince1970
        )
        XCTAssertEqual(
            TimestampGuard.parseISO8601("2026-12-20T20:20:11+08")?.timeIntervalSince1970,
            TimestampGuard.parseISO8601("2026-12-20T12:20:11Z")?.timeIntervalSince1970
        )
        let nanoBase = try XCTUnwrap(TimestampGuard.parseISO8601("2026-12-20T12:20:11Z"))
        let nanoParsed = try XCTUnwrap(TimestampGuard.parseISO8601("2026-12-20T12:20:11.123456789Z"))
        XCTAssertEqual(nanoParsed.timeIntervalSince1970, nanoBase.timeIntervalSince1970 + 0.123456789, accuracy: 0.000001)

        let invalidSamples = [
            "",
            "not-a-date",
            "2026-12-20T12:20:11",
            "2026-12-20T12:20:11.Z",
            "2026-12-20T12:20:11Zextra",
            "2025-02-29T00:00:00Z",
            "2100-02-29T00:00:00Z",
            "2026-13-01T00:00:00Z",
            "2026-04-31T00:00:00Z",
            "2026-12-20T24:00:00Z",
            "2026-12-20T12:60:00Z",
            "2026-12-20T12:20:60Z",
            "2026-12-20T12:20:11+24:00",
            "2026-12-20T12:20:11+08:60"
        ]
        for bad in invalidSamples {
            XCTAssertNil(TimestampGuard.parseISO8601(bad), "Expected nil for \(bad)")
        }
    }

    func testAntigravityZeroCopyJSONExtractionWithLogNoiseAndUTF8() throws {
        let now = TimestampGuard.parseISO8601("2026-12-20T12:00:00Z")!
        let noisy = """
        [INFO] 正在同步配额...
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini 模型","buckets":[{"id":"g-5h","window":"5h","remaining_fraction":0.75,"reset_time":"2026-12-20T15:00:00.250Z"}]}]}}}
        [DEBUG] done
        """.data(using: .utf8)!

        let snap = try AntigravityQuotaProvider.parse(jsonData: noisy, now: now)
        XCTAssertEqual(snap.status, .ok)
        XCTAssertEqual(snap.headlineRemainingPercent(asOf: now), 75)
        XCTAssertEqual(snap.buckets.first?.group, "Gemini")
        XCTAssertNotNil(snap.buckets.first?.resetAt)
    }

    func testClaudeCodeLenientResetsAtObservedAtTTLAndCreditsDisable() async throws {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let weekReset = Int(now.addingTimeInterval(5 * 86400).timeIntervalSince1970)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quotapulse-test-claude-hardened-\(UUID().uuidString)")
        let cacheFile = tempDir.appendingPathComponent("claude-usage.json")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // P1-1: Invalid resets_at (0 and "") must NOT abort decoding valid five_hour / seven_day metrics
        let lenientJSON = """
        {
          "rate_limits": {
            "five_hour": { "used_percentage": 25.0, "resets_at": 0 },
            "seven_day": { "used_percentage": 10.0, "resets_at": "" }
          },
          "extra_usage": { "is_enabled": true, "used_credits": 12.0, "monthly_limit": 100.0 }
        }
        """.data(using: .utf8)!
        let out1 = try ClaudeCodeQuotaProvider.ingestStatusLineStdin(lenientJSON, to: cacheFile, now: now)
        XCTAssertEqual(out1, "QuotaPulse · 5h 75% · 7d 90%")

        let provider = ClaudeCodeQuotaProvider(snapshotURL: cacheFile, detectInstalledCLI: { true })
        let snap1 = await provider.fetch(now: now.addingTimeInterval(60))
        XCTAssertEqual(snap1.status, .ok)
        XCTAssertEqual(snap1.buckets.count, 2)
        XCTAssertNil(snap1.buckets[0].resetAt)
        XCTAssertEqual(snap1.credits, .extraUsage(used: 12.0, limit: 100.0))

        // P1-3: Empty tick at +5h and unrelated seven_day update at +5h30m must NOT renew undated five_hour's 6h TTL
        let emptyTick = "{}".data(using: .utf8)!
        _ = try ClaudeCodeQuotaProvider.ingestStatusLineStdin(emptyTick, to: cacheFile, now: now.addingTimeInterval(5 * 3600))
        let partialSevenDay = """
        { "rate_limits": { "seven_day": { "used_percentage": 15.0, "resets_at": \(weekReset) } } }
        """.data(using: .utf8)!
        _ = try ClaudeCodeQuotaProvider.ingestStatusLineStdin(partialSevenDay, to: cacheFile, now: now.addingTimeInterval(5.5 * 3600))

        let snapAfterTTL = await provider.fetch(now: now.addingTimeInterval(6.25 * 3600))
        XCTAssertEqual(snapAfterTTL.status, .ok)
        XCTAssertEqual(snapAfterTTL.buckets.map(\.id), ["claude-weekly"])
        // Omitted extra_usage preserves existing credits
        XCTAssertEqual(snapAfterTTL.credits, .extraUsage(used: 12.0, limit: 100.0))

        // P1-4: Explicit extra_usage.is_enabled=false clears stale cached credits
        let disabledExtra = """
        { "extra_usage": { "is_enabled": false } }
        """.data(using: .utf8)!
        _ = try ClaudeCodeQuotaProvider.ingestStatusLineStdin(disabledExtra, to: cacheFile, now: now.addingTimeInterval(6.3 * 3600))
        let snapCleared = await provider.fetch(now: now.addingTimeInterval(6.35 * 3600))
        XCTAssertEqual(snapCleared.status, .ok)
        XCTAssertNil(snapCleared.credits)

        // P1-3: Future-skewed cache updatedAt (>60s ahead of now) must be rejected
        let futureCache = """
        {
          "updatedAt": \(now.addingTimeInterval(3600).timeIntervalSince1970),
          "buckets": [{ "id": "claude-5h", "group": "Claude", "label": "5h", "remainingPercent": 80 }]
        }
        """.data(using: .utf8)!
        let futureSnap = try ClaudeCodeQuotaProvider.parseSanitizedCache(jsonData: futureCache, now: now)
        XCTAssertEqual(futureSnap.status, .unavailable(.claudeWaitingForSession))

        // P1-2: Symlink cache path must be rejected (O_NOFOLLOW)
        let symlinkCache = tempDir.appendingPathComponent("symlink-usage.json")
        try FileManager.default.createSymbolicLink(at: symlinkCache, withDestinationURL: cacheFile)
        let symlinkProvider = ClaudeCodeQuotaProvider(snapshotURL: symlinkCache, detectInstalledCLI: { true })
        let symlinkSnap = await symlinkProvider.fetch(now: now.addingTimeInterval(6.35 * 3600))
        XCTAssertEqual(symlinkSnap.status, .error(.claudeCacheCorrupt))
    }

    func testAntigravityDistinctRingIDsFallbackBucketIDsAndDropExpired() throws {
        let now = TimestampGuard.parseISO8601("2026-12-20T12:00:00Z")!
        let sample = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Foo Bar",
                  "buckets": [
                    { "window": "weekly", "remaining_fraction": 0.90, "reset_time": "2026-12-25T00:00:00Z" },
                    { "window": "weekly", "remaining_fraction": 0.80, "reset_time": "2026-12-25T00:00:00Z" },
                    { "window": "5h", "remaining_fraction": 0.10, "reset_time": "2026-12-20T11:00:00Z" }
                  ]
                },
                {
                  "name": "Foo-Bar",
                  "buckets": [
                    { "window": "weekly", "remaining_fraction": 0.70, "reset_time": "2026-12-25T00:00:00Z" }
                  ]
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!

        let snap = try AntigravityQuotaProvider.parse(jsonData: sample, now: now)
        XCTAssertEqual(snap.status, .ok)
        // Expired 5h bucket (11:00Z <= 12:00Z) must be dropped at parse time
        XCTAssertEqual(snap.buckets.count, 3)
        // All fallback bucket IDs must be unique even for id-less buckets in same group+window
        XCTAssertEqual(Set(snap.buckets.map(\.id)).count, 3)

        // Colliding slugs ("Foo Bar" vs "Foo-Bar") must still produce distinct QuotaWindowRing IDs
        let rings = snap.windowRings(displayPrefix: "AGY", language: .english, asOf: now)
        XCTAssertEqual(rings.count, 2)
        XCTAssertEqual(Set(rings.map(\.id)).count, 2)
    }

    func testAppAppearanceRawValuesAndSettingsLocalization() {
        XCTAssertEqual(AppAppearance.allCases, [.system, .light, .dark])
        XCTAssertEqual(AppAppearance.system.rawValue, "system")
        XCTAssertEqual(AppAppearance.light.rawValue, "light")
        XCTAssertEqual(AppAppearance.dark.rawValue, "dark")
        XCTAssertEqual(AppAppearance.system.id, "system")
        XCTAssertEqual(AppAppearance(rawValue: "system"), .system)
        XCTAssertEqual(AppAppearance(rawValue: "light"), .light)
        XCTAssertEqual(AppAppearance(rawValue: "dark"), .dark)
        XCTAssertNil(AppAppearance(rawValue: "sepia"))

        // Appearance labels (EN & ZH)
        XCTAssertEqual(L10n.appearanceTitle(.english), "Appearance")
        XCTAssertEqual(L10n.appearanceTitle(.chinese), "外观主题")
        XCTAssertEqual(L10n.appearanceOption(.system, .english), "System")
        XCTAssertEqual(L10n.appearanceOption(.light, .english), "Light")
        XCTAssertEqual(L10n.appearanceOption(.dark, .english), "Dark")
        XCTAssertEqual(L10n.appearanceOption(.system, .chinese), "跟随系统")
        XCTAssertEqual(L10n.appearanceOption(.light, .chinese), "浅色")
        XCTAssertEqual(L10n.appearanceOption(.dark, .chinese), "深色")

        // Settings entry points, window title, and sections (EN & ZH)
        XCTAssertEqual(L10n.settingsMenuTitle(.english), "Settings…")
        XCTAssertEqual(L10n.settingsMenuTitle(.chinese), "设置…")
        XCTAssertEqual(L10n.settingsTooltip(.english), "Settings")
        XCTAssertEqual(L10n.settingsTooltip(.chinese), "设置")
        XCTAssertEqual(L10n.settingsWindowTitle(.english), "QuotaPulse Settings")
        XCTAssertEqual(L10n.settingsWindowTitle(.chinese), "QuotaPulse 设置")
        XCTAssertEqual(L10n.settingsSectionGeneral(.english), "General")
        XCTAssertEqual(L10n.settingsSectionGeneral(.chinese), "常规")
        XCTAssertEqual(L10n.settingsSectionMenuBar(.english), "Menu Bar")
        XCTAssertEqual(L10n.settingsSectionMenuBar(.chinese), "菜单栏")
        XCTAssertEqual(L10n.settingsSectionPolling(.english), "Quota Polling")
        XCTAssertEqual(L10n.settingsSectionPolling(.chinese), "额度查询与刷新")

        // Menu Bar style subtitles & interval labels
        for style in MenuBarStyle.allCases {
            XCTAssertFalse(L10n.menuBarStyleSubtitle(style, .english).isEmpty)
            XCTAssertFalse(L10n.menuBarStyleSubtitle(style, .chinese).isEmpty)
        }
        XCTAssertEqual(L10n.memoryUnitTitle(.english), "Memory Display Unit")
        XCTAssertEqual(L10n.memoryUnitTitle(.chinese), "内存显示单位")
        XCTAssertEqual(L10n.refreshIntervalSettingsTitle(.english), "Refresh Interval")
        XCTAssertEqual(L10n.refreshIntervalSettingsTitle(.chinese), "自动刷新频率")
        XCTAssertEqual(L10n.refreshIntervalShort(.oneMinute, .english), "1 min")
        XCTAssertEqual(L10n.refreshIntervalShort(.threeMinutes, .chinese), "3 分钟")
        XCTAssertEqual(L10n.refreshIntervalShort(.tenMinutes, .chinese), "10 分钟")

        // Provider status labels & footer strings
        XCTAssertEqual(L10n.providersTitle(.english), "Providers")
        XCTAssertEqual(L10n.providersTitle(.chinese), "AI 数据源状态")
        XCTAssertEqual(L10n.providerStatusConnected(.english), "Connected")
        XCTAssertEqual(L10n.providerStatusConnected(.chinese), "已连接")
        XCTAssertEqual(L10n.providerStatusSetup(.english), "Setup")
        XCTAssertEqual(L10n.providerStatusSetup(.chinese), "待配置")
        XCTAssertEqual(L10n.providerStatusNotInstalled(.english), "Not Installed")
        XCTAssertEqual(L10n.providerStatusNotInstalled(.chinese), "未安装")
        XCTAssertEqual(L10n.providerStatusError(.english), "Error")
        XCTAssertEqual(L10n.providerStatusError(.chinese), "异常")
        XCTAssertEqual(L10n.refreshNowTitle(.english), "Refresh Now")
        XCTAssertEqual(L10n.refreshNowTitle(.chinese), "立即刷新")
        XCTAssertEqual(L10n.lastUpdatedLabel("Just now", .english), "Last updated: Just now")
        XCTAssertEqual(L10n.lastUpdatedLabel("刚刚", .chinese), "上次更新：刚刚")
        XCTAssertTrue(L10n.aboutSubtitle(.english).contains("MIT"))
        XCTAssertTrue(L10n.aboutSubtitle(.chinese).contains("MIT"))
        XCTAssertTrue(L10n.launchAtLoginErrorAlertBody(.english).contains("manage"))
        XCTAssertTrue(L10n.launchAtLoginErrorAlertBody(.chinese).contains("管理"))
    }

    func testLaunchModeParsingAndMutualExclusion() {
        XCTAssertEqual(LaunchMode.parse(arguments: ["QuotaPulse"]), .success(.gui))
        XCTAssertEqual(LaunchMode.parse(arguments: ["QuotaPulse", "-psn_0_12345"]), .success(.gui))
        XCTAssertEqual(LaunchMode.parse(arguments: ["QuotaPulse", "--show-popover"]), .success(.gui))
        XCTAssertEqual(LaunchMode.parse(arguments: ["QuotaPulse", "--probe"]), .success(.probe))
        XCTAssertEqual(LaunchMode.parse(arguments: ["QuotaPulse", "--claude-statusline"]), .success(.claudeStatusLine))
        XCTAssertEqual(
            LaunchMode.parse(arguments: ["QuotaPulse", "--render-preview", "/tmp/out"]),
            .success(.renderPreview(outputDir: "/tmp/out"))
        )
        XCTAssertEqual(
            LaunchMode.parse(arguments: ["QuotaPulse", "--render-settings-preview", "/tmp/out"]),
            .success(.renderSettingsPreview(outputDir: "/tmp/out"))
        )

        // Missing or invalid output dir
        XCTAssertEqual(
            LaunchMode.parse(arguments: ["QuotaPulse", "--render-preview"]),
            .failure(.missingOutputDir(flag: "--render-preview"))
        )
        XCTAssertEqual(
            LaunchMode.parse(arguments: ["QuotaPulse", "--render-settings-preview"]),
            .failure(.missingOutputDir(flag: "--render-settings-preview"))
        )
        XCTAssertEqual(
            LaunchMode.parse(arguments: ["QuotaPulse", "--render-settings-preview", ""]),
            .failure(.missingOutputDir(flag: "--render-settings-preview"))
        )
        XCTAssertEqual(
            LaunchMode.parse(arguments: ["QuotaPulse", "--render-settings-preview", "-bad"]),
            .failure(.missingOutputDir(flag: "--render-settings-preview"))
        )

        // Conflicting mode combinations must fail cleanly with usage
        XCTAssertEqual(
            LaunchMode.parse(arguments: ["QuotaPulse", "--render-settings-preview", "--probe"]),
            .failure(.conflictingModes)
        )
        XCTAssertEqual(
            LaunchMode.parse(arguments: ["QuotaPulse", "--probe", "--render-preview", "/tmp/out"]),
            .failure(.conflictingModes)
        )
        XCTAssertEqual(
            LaunchMode.parse(arguments: ["QuotaPulse", "--render-preview", "/tmp/a", "--render-settings-preview", "/tmp/b"]),
            .failure(.conflictingModes)
        )
        XCTAssertEqual(
            LaunchMode.parse(arguments: ["QuotaPulse", "--claude-statusline", "--probe"]),
            .failure(.conflictingModes)
        )
    }
}
