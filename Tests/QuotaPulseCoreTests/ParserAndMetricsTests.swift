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
