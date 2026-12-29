//
//  SleepExporterTests.swift
//  HealthExportTests
//

import Foundation
import HealthKit
import Testing
@testable import HealthExport

@Suite("SleepExporter & SleepModels")
struct SleepExporterTests {
    private let utc = TimeZone(secondsFromGMT: 0)!

    private func utcDate(_ iso: String) throws -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return try #require(formatter.date(from: iso))
    }

    private func makeSample(
        start: String,
        end: String,
        value: HKCategoryValueSleepAnalysis,
        sourceName: String = "Apple Watch",
        bundleID: String = "com.apple.health.watch"
    ) throws -> RawSleepSample {
        let startDate = try utcDate(start)
        let endDate = try utcDate(end)
        let uuid = UUID().uuidString
        return RawSleepSample(
            id: uuid,
            uuid: uuid,
            startDate: startDate,
            endDate: endDate,
            durationSeconds: endDate.timeIntervalSince(startDate),
            valueRaw: value.rawValue,
            valueName: SleepValueNameMapper.name(for: value.rawValue),
            sourceName: sourceName,
            sourceBundleIdentifier: bundleID,
            deviceName: "Apple Watch"
        )
    }

    // MARK: - SleepValueNameMapper

    @Test("SleepValueNameMapper maps every known HKCategoryValueSleepAnalysis case and unknown fallback")
    func sleepValueNameMapper() {
        #expect(SleepValueNameMapper.name(for: HKCategoryValueSleepAnalysis.inBed.rawValue) == "inBed")
        #expect(SleepValueNameMapper.name(for: HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue) == "asleepUnspecified")
        #expect(SleepValueNameMapper.name(for: HKCategoryValueSleepAnalysis.awake.rawValue) == "awake")
        #expect(SleepValueNameMapper.name(for: HKCategoryValueSleepAnalysis.asleepCore.rawValue) == "asleepCore")
        #expect(SleepValueNameMapper.name(for: HKCategoryValueSleepAnalysis.asleepDeep.rawValue) == "asleepDeep")
        #expect(SleepValueNameMapper.name(for: HKCategoryValueSleepAnalysis.asleepREM.rawValue) == "asleepREM")
        #expect(SleepValueNameMapper.name(for: 999) == "unknown(999)")
    }

    // MARK: - Grouping & Calculations

    @Test("Normal 8-hour night groups into noon-to-noon sleep day with zero diagnostic flags")
    func normalNightExportAndSummary() throws {
        // Window for 2026-12-28: 2026-12-27T12:00:00Z ... 2026-12-28T12:00:00Z
        // Sleep: 4.5h Core + 1.5h Deep + 2.0h REM = 8h (28800s), 15m Awake (900s)
        let samples = try [
            makeSample(start: "2026-12-27T22:45:00Z", end: "2026-12-28T03:15:00Z", value: .asleepCore),
            makeSample(start: "2026-12-28T03:15:00Z", end: "2026-12-28T04:45:00Z", value: .asleepDeep),
            makeSample(start: "2026-12-28T04:45:00Z", end: "2026-12-28T05:00:00Z", value: .awake),
            makeSample(start: "2026-12-28T05:00:00Z", end: "2026-12-28T07:00:00Z", value: .asleepREM)
        ]

        let json = SleepExporter.makeJSON(samples: samples, rangeDays: 7, timeZone: utc)
        let root = try parseJSON(json)
        #expect(root["export_version"] as? String == "1.0")

        let nights = try #require(root["nights"] as? [[String: Any]])
        #expect(nights.count == 1)

        let night = try #require(nights.first)
        #expect(night["sleep_day"] as? String == "2026-12-28")
        #expect(night["window_start"] as? String == "2026-12-27T12:00:00Z")
        #expect(night["window_end"] as? String == "2026-12-28T12:00:00Z")

        let totals = try #require(night["totals"] as? [String: Any])
        #expect(totals["raw_sleep_seconds"] as? Int == 28800)
        #expect(totals["raw_awake_seconds"] as? Int == 900)
        #expect(totals["total_sleep_hhmm_raw"] as? String == "8:00")
        #expect(totals["wake_bout_count"] as? Int == 1)

        let dedupedTotals = try #require(night["deduped_totals"] as? [String: Any])
        #expect(dedupedTotals["deduped_sleep_seconds"] as? Int == 28800)
        #expect(dedupedTotals["total_sleep_hhmm_deduped"] as? String == "8:00")

        let flags = try #require(night["diagnostics_flags"] as? [String])
        #expect(flags.isEmpty)

        let notes = try #require(night["diagnostics_notes"] as? [String])
        #expect(notes == ["Sleep duration looks normal."])

        let summary = try #require(SleepExporter.latestNightSummary(samples: samples, timeZone: utc))
        #expect(summary.sleepDay == "2026-12-28")
        #expect(summary.dedupedSleepSeconds == 28800)
        #expect(summary.dedupedSleepDuration == "8:00")
        #expect(summary.awakeSeconds == 900)
        #expect(summary.diagnosticsFlags.isEmpty)
    }

    @Test("Overlapping multi-source samples deduplicate sleep totals and emit diagnostic flags")
    func overlappingMultiSourceDeduplication() throws {
        // Source 1 (Watch): 23:00 -> 06:00 (7h Core = 25200s)
        // Source 2 (Ring):  00:00 -> 05:00 (5h Deep = 18000s, completely overlapping Source 1)
        let samples = try [
            makeSample(
                start: "2026-12-27T23:00:00Z",
                end: "2026-12-28T06:00:00Z",
                value: .asleepCore,
                sourceName: "Apple Watch",
                bundleID: "com.apple.health.watch"
            ),
            makeSample(
                start: "2026-12-28T00:00:00Z",
                end: "2026-12-28T05:00:00Z",
                value: .asleepDeep,
                sourceName: "Oura",
                bundleID: "com.ouraring.oura"
            )
        ]

        let summary = try #require(SleepExporter.latestNightSummary(samples: samples, timeZone: utc))
        #expect(summary.rawSleepSeconds == 43200)
        #expect(summary.dedupedSleepSeconds == 25200)
        #expect(summary.diagnosticsFlags.contains("overlapping_samples_detected"))
        #expect(summary.diagnosticsFlags.contains("multiple_sources_detected"))
        #expect(summary.diagnosticsFlags.contains("deduped_sleep_differs_from_raw_sleep"))
    }

    @Test("Sample crossing noon boundary is clipped across both adjacent sleep days")
    func sampleCrossingNoonBoundary() throws {
        // 11:30 -> 12:30 UTC on 2026-12-28 spans end of 2026-12-28 window (30m) and start of 2026-12-29 window (30m)
        let samples = try [
            makeSample(start: "2026-12-28T11:30:00Z", end: "2026-12-28T12:30:00Z", value: .asleepCore)
        ]

        let json = SleepExporter.makeJSON(samples: samples, rangeDays: 7, timeZone: utc)
        let root = try parseJSON(json)
        let nights = try #require(root["nights"] as? [[String: Any]])
        try #require(nights.count == 2)

        #expect(nights[0]["sleep_day"] as? String == "2026-12-28")
        #expect((nights[0]["deduped_totals"] as? [String: Any])?["deduped_sleep_seconds"] as? Int == 1800)

        #expect(nights[1]["sleep_day"] as? String == "2026-12-29")
        #expect((nights[1]["deduped_totals"] as? [String: Any])?["deduped_sleep_seconds"] as? Int == 1800)
    }

    @Test("makeWebhookJSON respects includeRawSamples toggle and produces filterable notion_records")
    func webhookPayloadCompactVsFull() throws {
        let samples = try [
            makeSample(start: "2026-12-26T23:00:00Z", end: "2026-12-27T06:30:00Z", value: .asleepCore),
            makeSample(start: "2026-12-27T23:00:00Z", end: "2026-12-28T07:00:00Z", value: .asleepCore)
        ]

        let compactJSON = SleepExporter.makeWebhookJSON(
            samples: samples,
            rangeDays: 7,
            timeZone: utc,
            includeRawSamples: false
        )
        let compactRoot = try parseJSON(compactJSON)
        let compactNights = try #require(compactRoot["nights"] as? [[String: Any]])
        try #require(compactNights.count == 2)
        #expect(compactNights[0]["raw_samples"] == nil)

        let fullJSON = SleepExporter.makeWebhookJSON(
            samples: samples,
            rangeDays: 7,
            timeZone: utc,
            includeRawSamples: true
        )
        let fullRoot = try parseJSON(fullJSON)
        let fullNights = try #require(fullRoot["nights"] as? [[String: Any]])
        try #require(fullNights.count == 2)
        #expect((fullNights[0]["raw_samples"] as? [[String: Any]])?.count == 1)

        // End-to-end compatibility with WebhookPayloadProcessor
        let keys = WebhookPayloadProcessor.importKeys(in: compactJSON)
        try #require(keys.count == 2)
        let filtered = try WebhookPayloadProcessor.filteredPayload(
            from: compactJSON,
            sentImportKeys: Set([keys[0]])
        )
        #expect(filtered.stats.generated == 2)
        #expect(filtered.stats.skipped == 1)
        #expect(filtered.stats.unsent == 1)
        #expect(filtered.stats.unsentImportKeys == [keys[1]])
    }

    // MARK: - Helpers

    private func parseJSON(_ json: String) throws -> [String: Any] {
        let data = Data(json.utf8)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
