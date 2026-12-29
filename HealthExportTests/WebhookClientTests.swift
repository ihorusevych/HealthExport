//
//  WebhookClientTests.swift
//  HealthExportTests
//

import Foundation
import Testing
@testable import HealthExport

@Suite("WebhookClient & Payload Processing")
struct WebhookClientTests {
    // MARK: - URL Validation

    @Test("isValidWebhookURL accepts valid HTTP and HTTPS URLs")
    func acceptsValidURLs() {
        #expect(WebhookClient.isValidWebhookURL("https://hook.eu1.make.com/abc123"))
        #expect(WebhookClient.isValidWebhookURL("http://example.com/webhook"))
        #expect(WebhookClient.isValidWebhookURL("  https://example.org/path?token=1  \n"))
        #expect(WebhookClient.isValidWebhookURL("HTTPS://HOOK.MAKE.COM/UPPER"))
    }

    @Test("isValidWebhookURL rejects invalid or non-HTTP URLs")
    func rejectsInvalidURLs() {
        #expect(WebhookClient.isValidWebhookURL("") == false)
        #expect(WebhookClient.isValidWebhookURL("   ") == false)
        #expect(WebhookClient.isValidWebhookURL("ftp://example.com/hook") == false)
        #expect(WebhookClient.isValidWebhookURL("mailto:test@example.com") == false)
        #expect(WebhookClient.isValidWebhookURL("https://") == false)
        #expect(WebhookClient.isValidWebhookURL("not a url") == false)
    }

    // MARK: - Settings & SentImportKeyStore

    @Test("HealthExportSettings.storedWebhookURL returns default when unset and respects stored values")
    func storedWebhookURLDefaults() throws {
        let suiteName = "com.podillya.HealthExportTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(HealthExportSettings.storedWebhookURL(defaults: defaults) == HealthExportSettings.defaultMakeWebhookURL)

        defaults.set("https://example.com/custom", forKey: HealthExportSettings.makeWebhookURLKey)
        #expect(HealthExportSettings.storedWebhookURL(defaults: defaults) == "https://example.com/custom")

        defaults.set("", forKey: HealthExportSettings.makeWebhookURLKey)
        #expect(HealthExportSettings.storedWebhookURL(defaults: defaults) == "")
    }

    @Test("SentImportKeyStore parses JSON, newline, and comma storage formats and round-trips cleanly")
    func sentImportKeyStoreFormats() throws {
        #expect(SentImportKeyStore.keys(from: "").isEmpty)
        #expect(SentImportKeyStore.keys(from: "[\"k2\",\"k1\"]") == Set(["k1", "k2"]))
        #expect(SentImportKeyStore.keys(from: "k1\nk2\nk3") == Set(["k1", "k2", "k3"]))
        #expect(SentImportKeyStore.keys(from: "a,b,c") == Set(["a", "b", "c"]))

        let encoded = SentImportKeyStore.encoded(Set(["z_key", "a_key", "m_key"]))
        #expect(encoded == "[\"a_key\",\"m_key\",\"z_key\"]")
        #expect(SentImportKeyStore.keys(from: encoded) == Set(["a_key", "m_key", "z_key"]))

        let suiteName = "com.podillya.HealthExportTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(SentImportKeyStore.load(defaults: defaults).isEmpty)
        let afterFirst = SentImportKeyStore.add(["k1", "", "k2"], defaults: defaults)
        #expect(afterFirst == Set(["k1", "k2"]))
        let afterSecond = SentImportKeyStore.add(["k2", "k3"], defaults: defaults)
        #expect(afterSecond == Set(["k1", "k2", "k3"]))
        #expect(SentImportKeyStore.load(defaults: defaults) == Set(["k1", "k2", "k3"]))
    }

    // MARK: - WebhookPayloadProcessor

    @Test("recordStats returns empty for malformed JSON or missing notion_records")
    func recordStatsInvalidPayload() {
        let malformed = WebhookPayloadProcessor.recordStats(in: "not json", sentImportKeys: [])
        #expect(malformed.generated == 0)
        #expect(malformed.unsent == 0)
        #expect(malformed.skipped == 0)

        let missing = WebhookPayloadProcessor.recordStats(in: "{\"nights\":[]}", sentImportKeys: ["k1"])
        #expect(missing.generated == 0)
        #expect(WebhookPayloadProcessor.importKeys(in: "{\"nights\":[]}").isEmpty)
    }

    @Test("filteredPayload throws when notion_records is absent")
    func filteredPayloadThrowsWithoutNotionRecords() {
        #expect(throws: WebhookPayloadProcessor.WebhookPayloadError.self) {
            _ = try WebhookPayloadProcessor.filteredPayload(from: "{\"nights\":[]}", sentImportKeys: [])
        }
    }

    @Test("filteredPayload excludes sent import keys, filters nights, and updates notion_payload")
    func filteredPayloadFiltersSentRecords() throws {
        let payload = makeSyntheticSleepWebhookJSON(days: [
            (day: "2026-12-26", windowEnd: "2026-12-26T12:00:00Z", sleepSeconds: 25200, key: "sleep|2026-12-26"),
            (day: "2026-12-27", windowEnd: "2026-12-27T12:00:00Z", sleepSeconds: 27000, key: "sleep|2026-12-27"),
            (day: "2026-12-28", windowEnd: "2026-12-28T12:00:00Z", sleepSeconds: 28800, key: "sleep|2026-12-28")
        ])

        let sent: Set<String> = ["sleep|2026-12-28"]
        let stats = WebhookPayloadProcessor.recordStats(in: payload, sentImportKeys: sent)
        #expect(stats.generated == 3)
        #expect(stats.unsent == 2)
        #expect(stats.skipped == 1)
        #expect(stats.unsentImportKeys == ["sleep|2026-12-26", "sleep|2026-12-27"])

        let filtered = try WebhookPayloadProcessor.filteredPayload(from: payload, sentImportKeys: sent)
        #expect(filtered.stats.unsent == 2)

        let root = try parseJSON(filtered.json)
        let records = try #require(root["notion_records"] as? [[String: Any]])
        let nights = try #require(root["nights"] as? [[String: Any]])
        let notionPayload = try #require(root["notion_payload"] as? [String: Any])

        #expect(records.compactMap { $0["sleep_day"] as? String } == ["2026-12-26", "2026-12-27"])
        #expect(nights.compactMap { $0["sleep_day"] as? String } == ["2026-12-26", "2026-12-27"])
        #expect(notionPayload["sleep_day"] as? String == "2026-12-27")
        #expect((notionPayload["notes"] as? String)?.contains("Deduped sleep:") == true)
    }

    @Test("weeklyPayload selects at most latest 7 completed non-zero nights and excludes already-sent keys")
    func weeklyPayloadSelectsLatestSevenCompletedNights() throws {
        // 9 days: 8 completed with sleep, 1 completed with 0 sleep, 1 incomplete (window_end > now)
        let days: [(day: String, windowEnd: String, sleepSeconds: Int, key: String)] = [
            ("2026-12-19", "2026-12-19T12:00:00Z", 25000, "sleep|2026-12-19"),
            ("2026-12-20", "2026-12-20T12:00:00Z", 25500, "sleep|2026-12-20"),
            ("2026-12-21", "2026-12-21T12:00:00Z", 26000, "sleep|2026-12-21"),
            ("2026-12-22", "2026-12-22T12:00:00Z", 0, "sleep|2026-12-22"),
            ("2026-12-23", "2026-12-23T12:00:00Z", 26500, "sleep|2026-12-23"),
            ("2026-12-24", "2026-12-24T12:00:00Z", 27000, "sleep|2026-12-24"),
            ("2026-12-25", "2026-12-25T12:00:00Z", 27500, "sleep|2026-12-25"),
            ("2026-12-26", "2026-12-26T12:00:00Z", 28000, "sleep|2026-12-26"),
            ("2026-12-27", "2026-12-27T12:00:00Z", 28500, "sleep|2026-12-27"),
            ("2026-12-28", "2026-12-28T12:00:00Z", 29000, "sleep|2026-12-28")
        ]

        let payload = makeSyntheticSleepWebhookJSON(days: days)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        // now is 2026-12-28 08:00 UTC -> 2026-12-28 window_end (12:00 UTC) is NOT complete yet!
        let now = try #require(formatter.date(from: "2026-12-28T08:00:00Z"))

        // Completed non-zero nights <= now: Dec 19, 20, 21, 23, 24, 25, 26, 27 (8 nights total)
        #expect(WebhookPayloadProcessor.completedNightCount(in: payload, now: now) == 8)

        // Latest 7 completed nights: Dec 20, 21, 23, 24, 25, 26, 27. Mark Dec 20 and Dec 21 as already sent.
        let sent: Set<String> = ["sleep|2026-12-20", "sleep|2026-12-21"]
        let weekly = try WebhookPayloadProcessor.weeklyPayload(from: payload, now: now, sentImportKeys: sent)

        #expect(weekly.stats.generated == 7)
        #expect(weekly.stats.skipped == 2)
        #expect(weekly.stats.unsent == 5)
        #expect(weekly.stats.unsentImportKeys == [
            "sleep|2026-12-23",
            "sleep|2026-12-24",
            "sleep|2026-12-25",
            "sleep|2026-12-26",
            "sleep|2026-12-27"
        ])

        let root = try parseJSON(weekly.json)
        let records = try #require(root["notion_records"] as? [[String: Any]])
        #expect(records.count == 5)
        #expect(records.compactMap { $0["sleep_day"] as? String } == [
            "2026-12-23",
            "2026-12-24",
            "2026-12-25",
            "2026-12-26",
            "2026-12-27"
        ])
    }

    // MARK: - Helpers

    private func makeSyntheticSleepWebhookJSON(
        days: [(day: String, windowEnd: String, sleepSeconds: Int, key: String)]
    ) -> String {
        let nights: [[String: Any]] = days.map { item in
            [
                "sleep_day": item.day,
                "window_end": item.windowEnd,
                "deduped_totals": [
                    "deduped_sleep_seconds": item.sleepSeconds
                ]
            ]
        }
        let records: [[String: Any]] = days.map { item in
            [
                "entry": "Sleep \(item.day)",
                "source": "Apple Health",
                "debug_status": "Parsed OK",
                "received_timestamp": "2026-12-28T07:00:00Z",
                "sleep_day": item.day,
                "duration_raw": item.sleepSeconds,
                "total_sleep_hhmm": "7:30",
                "awake_seconds": 600,
                "sleep_efficiency_percent": 92.5,
                "diagnostics_flags": "none",
                "import_key": item.key,
                "webhook_raw": "{}"
            ]
        }
        let latest = records.last ?? [:]
        let root: [String: Any] = [
            "nights": nights,
            "notion_records": records,
            "notion_payload": [
                "sleep_day": latest["sleep_day"] ?? "",
                "notes": "Initial notes"
            ]
        ]
        let data = (try? JSONSerialization.data(withJSONObject: root)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private func parseJSON(_ json: String) throws -> [String: Any] {
        let data = Data(json.utf8)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
