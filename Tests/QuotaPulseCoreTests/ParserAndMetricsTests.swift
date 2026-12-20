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
        // and split independent AGY pools (Gemini vs Partner) cleanly.
        let after5h = ISO8601DateFormatter().date(from: "2026-12-19T16:00:00Z")!
        let ringsAfter5h = snapshot.windowRings(displayPrefix: "AGY", language: .english, asOf: after5h)
        XCTAssertEqual(ringsAfter5h.map(\.title), ["Gemini 7d", "Partner 7d"])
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
        XCTAssertEqual(ringsZH.map(\.title), ["Gemini 5h", "Gemini 周", "第三方 周"])
        XCTAssertEqual(Int((ringsZH[0].remainingPercent ?? -1).rounded()), 93)
        XCTAssertNotNil(ringsZH[0].resetAt)
        XCTAssertEqual(Int((ringsZH[1].remainingPercent ?? -1).rounded()), 95)
        XCTAssertEqual(Int((ringsZH[2].remainingPercent ?? -1).rounded()), 0)

        let ringsEN = snapshot.windowRings(displayPrefix: "AGY", language: .english, asOf: now)
        XCTAssertEqual(ringsEN.map(\.title), ["Gemini 5h", "Gemini 7d", "Partner 7d"])

        let tooltipZH = PulseFormatting.menuBarSummaryText(
            system: .empty,
            providers: [snapshot],
            style: .icon,
            memoryUnit: .percent,
            language: .chinese,
            asOf: now
        )
        XCTAssertTrue(tooltipZH.contains("Gemini 93%"))
        XCTAssertTrue(tooltipZH.contains("第三方 0%"))

        let tooltipEN = PulseFormatting.menuBarSummaryText(
            system: .empty,
            providers: [snapshot],
            style: .icon,
            memoryUnit: .percent,
            language: .english,
            asOf: now
        )
        XCTAssertTrue(tooltipEN.contains("Gemini 93%"))
        XCTAssertTrue(tooltipEN.contains("Partner 0%"))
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

        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("quotapulse-test-claude-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let statusOutput = try ClaudeCodeQuotaProvider.ingestStatusLineStdin(statusLineJSON, to: tempFile, now: now)
        XCTAssertEqual(statusOutput, "QuotaPulse · 5h 66% · 7d 88%")

        // Strict recursive schema & privacy assertion (immune to JSON slash escaping!)
        let savedData = try Data(contentsOf: tempFile)
        let decodedObj = try XCTUnwrap(JSONSerialization.jsonObject(with: savedData) as? [String: Any])
        let allowedTopKeys: Set<String> = ["updatedAt", "credits", "buckets"]
        XCTAssertTrue(Set(decodedObj.keys).isSubset(of: allowedTopKeys), "Unexpected top keys: \(decodedObj.keys)")
        let bucketsArr = try XCTUnwrap(decodedObj["buckets"] as? [[String: Any]])
        let allowedBucketKeys: Set<String> = ["id", "group", "label", "remainingPercent", "resetAt"]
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
    }
}
