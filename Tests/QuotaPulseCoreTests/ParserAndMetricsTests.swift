import Foundation
import XCTest
@testable import QuotaPulseCore

final class ParserAndMetricsTests: XCTestCase {
    func testAntigravityJSONParsing() throws {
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

        let snapshot = try AntigravityQuotaProvider.parse(jsonData: sample)
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertEqual(snapshot.buckets.count, 3)
        // 5h should be sorted ahead of Weekly within Gemini group
        XCTAssertEqual(snapshot.buckets[0].group, "Gemini")
        XCTAssertEqual(snapshot.buckets[0].label, "5h")
        XCTAssertEqual(snapshot.buckets[1].label, "Weekly")
        XCTAssertEqual(snapshot.buckets[2].group, "Claude / GPT")
        XCTAssertEqual(snapshot.headlineRemainingPercent, 96)
    }

    func testCodexRateLimitsParsing() throws {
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
            }
          }
        }
        """.data(using: .utf8)!

        let snapshot = try CodexQuotaProvider.parseRateLimitsRPC(jsonLine: sample)
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertEqual(snapshot.planBadge, "PRO")
        XCTAssertEqual(snapshot.buckets.count, 2)
        XCTAssertEqual(snapshot.buckets[0].label, "Weekly")
        XCTAssertEqual(Int(snapshot.buckets[0].remainingPercent), 57)
        XCTAssertEqual(snapshot.buckets[1].label, "5h")
        XCTAssertEqual(Int(snapshot.buckets[1].remainingPercent), 88)
        XCTAssertEqual(snapshot.headlineRemainingPercent, 57)

        // Codex with BOTH 5h and Weekly should emit 2 rings ordered 5h then Weekly
        let ringsZH = snapshot.windowRings(displayPrefix: "Codex", language: .chinese)
        XCTAssertEqual(ringsZH.map(\.title), ["Codex 5h", "Codex 周"])
        XCTAssertEqual(Int(ringsZH[0].remainingPercent ?? -1), 88)
        XCTAssertEqual(Int(ringsZH[1].remainingPercent ?? -1), 57)

        let ringsEN = snapshot.windowRings(displayPrefix: "Codex", language: .english)
        XCTAssertEqual(ringsEN.map(\.title), ["Codex 5h", "Codex 7d"])
    }

    func testWindowRingsOmitsMissingFiveHourLimit() throws {
        // Codex PRO with Weekly only (secondary == null) must NOT show a 5h ring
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
                "resetsAt": 1797905193
              },
              "secondary": null
            }
          }
        }
        """.data(using: .utf8)!

        let codexSnap = try CodexQuotaProvider.parseRateLimitsRPC(jsonLine: weeklyOnly)
        let codexRings = codexSnap.windowRings(displayPrefix: "Codex", language: .chinese)
        XCTAssertEqual(codexRings.count, 1)
        XCTAssertEqual(codexRings[0].title, "Codex 周")
        XCTAssertEqual(Int(codexRings[0].remainingPercent ?? -1), 99)

        // AGY with 5h + Weekly across two model groups collapses into 2 window rings
        let agySnap = ProviderQuotaSnapshot(
            providerName: "Antigravity",
            shortCode: "AGY",
            buckets: [
                QuotaBucket(id: "g-5h", group: "Gemini", label: "5h", remainingPercent: 99, resetAt: nil),
                QuotaBucket(id: "g-wk", group: "Gemini", label: "Weekly", remainingPercent: 95, resetAt: nil),
                QuotaBucket(id: "c-5h", group: "Claude / GPT", label: "5h", remainingPercent: 100, resetAt: nil),
                QuotaBucket(id: "c-wk", group: "Claude / GPT", label: "Weekly", remainingPercent: 100, resetAt: nil)
            ],
            status: .ok
        )
        let agyRings = agySnap.windowRings(displayPrefix: "AGY", language: .chinese)
        XCTAssertEqual(agyRings.map(\.title), ["AGY 5h", "AGY 周"])
        XCTAssertEqual(agyRings[0].detailBuckets.count, 2)
        XCTAssertEqual(agyRings[1].detailBuckets.count, 2)
        XCTAssertEqual(Int(agyRings[0].remainingPercent ?? -1), 99)
        XCTAssertEqual(Int(agyRings[1].remainingPercent ?? -1), 95)
    }

    func testClaudeCodeStatusLineParsingAndRoundTrip() async throws {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let fiveHourReset = Int(now.addingTimeInterval(3 * 3600).timeIntervalSince1970)
        let weekReset = Int(now.addingTimeInterval(5 * 86400).timeIntervalSince1970)

        // 1. Official Claude Code statusLine stdin JSON (both 5h and 7d)
        let statusLineJSON = """
        {
          "model": { "display_name": "Claude Opus 4.7" },
          "cwd": "/private/secret/project",
          "rate_limits": {
            "five_hour": {
              "used_percentage": 34.0,
              "resets_at": \(fiveHourReset)
            },
            "seven_day": {
              "used_percentage": 12.0,
              "resets_at": \(weekReset)
            }
          }
        }
        """.data(using: .utf8)!

        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("quotapulse-test-claude-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let statusOutput = try ClaudeCodeQuotaProvider.ingestStatusLineStdin(statusLineJSON, to: tempFile, now: now)
        XCTAssertEqual(statusOutput, "QuotaPulse · 5h 66% · 7d 88%")

        // Verify sanitized cache never persists `cwd`
        let savedText = try String(contentsOf: tempFile, encoding: .utf8)
        XCTAssertFalse(savedText.contains("/private/secret/project"))

        // Read back via provider
        let provider = ClaudeCodeQuotaProvider(snapshotURL: tempFile, detectInstalledCLI: { true })
        let fetched = await provider.fetch(now: now)
        XCTAssertEqual(fetched.status, .ok)
        let rings = fetched.windowRings(displayPrefix: "Claude", language: .chinese)
        XCTAssertEqual(rings.map(\.title), ["Claude 5h", "Claude 周"])
        XCTAssertEqual(Int(rings[0].remainingPercent ?? -1), 66)
        XCTAssertEqual(Int(rings[1].remainingPercent ?? -1), 88)

        // 2. Expired 5h window is automatically omitted while valid 7d remains
        let later = now.addingTimeInterval(4 * 3600)
        let fetchedLater = await provider.fetch(now: later)
        let ringsLater = fetchedLater.windowRings(displayPrefix: "Claude", language: .chinese)
        XCTAssertEqual(ringsLater.map(\.title), ["Claude 周"])

        // 3. ISO-8601 flat usage format with model-specific weekly bucket
        let flatISO = """
        {
          "five_hour": { "utilization": 25.0, "resets_at": "2026-12-20T18:00:00Z" },
          "seven_day": { "utilization": 40.0, "resets_at": "2026-12-25T00:00:00Z" },
          "seven_day_sonnet": { "utilization": 10.0, "resets_at": "2026-12-25T00:00:00Z" },
          "extra_usage": { "is_enabled": true, "used_credits": 12, "monthly_limit": 100 }
        }
        """.data(using: .utf8)!
        let refNow = ISO8601DateFormatter().date(from: "2026-12-20T12:00:00Z")!
        let parsedFlat = try ClaudeCodeQuotaProvider.parse(jsonData: flatISO, now: refNow)
        XCTAssertEqual(parsedFlat.status, .ok)
        XCTAssertEqual(parsedFlat.creditsNote, "Extra 12/100")
        let flatRings = parsedFlat.windowRings(displayPrefix: "Claude", language: .english)
        XCTAssertEqual(flatRings.map(\.title), ["Claude 5h", "Claude 7d"])
        XCTAssertEqual(Int(flatRings[0].remainingPercent ?? -1), 75)
        XCTAssertEqual(Int(flatRings[1].remainingPercent ?? -1), 60) // min(60, 90)
        XCTAssertEqual(flatRings[1].detailBuckets.count, 2)

        // 4. Uninstalled Claude Code stays hidden (notInstalled -> 0 rings)
        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("nonexistent-\(UUID().uuidString).json")
        let absentProvider = ClaudeCodeQuotaProvider(snapshotURL: missingURL, detectInstalledCLI: { false })
        let absentSnap = await absentProvider.fetch(now: now)
        XCTAssertEqual(absentSnap.status, .notInstalled)
        XCTAssertFalse(absentSnap.isVisibleInUI)
        XCTAssertTrue(absentSnap.windowRings(displayPrefix: "Claude", language: .english).isEmpty)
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
        XCTAssertEqual(L10n.languageMenuTitle(.english), "Language")
        XCTAssertEqual(L10n.languageMenuTitle(.chinese), "语言")
    }

    func testSystemMonitorSamplesRealHostMetrics() {
        let monitor = SystemMonitor()
        Thread.sleep(forTimeInterval: 0.15)
        let snapshot = monitor.sample()

        XCTAssertGreaterThan(snapshot.cpu.coreCount, 0)
        XCTAssertGreaterThanOrEqual(snapshot.cpu.totalPercent, 0)
        XCTAssertLessThanOrEqual(snapshot.cpu.totalPercent, 100)

        XCTAssertGreaterThan(snapshot.memory.totalBytes, 0)
        XCTAssertGreaterThan(snapshot.memory.usedBytes, 0)
        XCTAssertLessThanOrEqual(snapshot.memory.usedBytes, snapshot.memory.totalBytes)
    }

    func testFormattingHelpers() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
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
