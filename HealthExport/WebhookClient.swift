//
//  WebhookClient.swift
//  HealthExport
//
//  Created by Assistant on 01.07.2026.
//

import Foundation

enum HealthExportSettings {
    nonisolated static let makeWebhookURLKey = "makeWebhookURL"
    nonisolated static let defaultMakeWebhookURL = "https://hook.eu1.make.com/cvz9g7s91b2aul8ov0a1ycmpgyg09tdz"
    nonisolated static let sentImportKeysKey = "sent_sleep_import_keys"
    nonisolated static let respectSentImportGuardKey = "respectSentImportGuard"
    nonisolated static let pendingWeeklySleepExportKey = "pendingWeeklySleepExport"

    static func storedWebhookURL(defaults: UserDefaults = .standard) -> String {
        if defaults.object(forKey: makeWebhookURLKey) == nil {
            return defaultMakeWebhookURL
        }
        return defaults.string(forKey: makeWebhookURLKey) ?? ""
    }
}

struct WebhookPostResult {
    let statusCode: Int
    let responseBody: String
}

enum WebhookClient {
    nonisolated static func postJSON(webhookURL: String, json: String) async throws -> WebhookPostResult {
        let trimmedURL = webhookURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidWebhookURL(trimmedURL), let url = URL(string: trimmedURL) else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(json.utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }

        let body = String(data: data, encoding: .utf8) ?? "\(data.count) byte response"
        return WebhookPostResult(statusCode: httpResponse.statusCode, responseBody: body)
    }

    nonisolated static func isValidWebhookURL(_ value: String) -> Bool {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            let components = URLComponents(string: trimmedValue),
            let scheme = components.scheme?.lowercased(),
            ["http", "https"].contains(scheme),
            components.host?.isEmpty == false
        else {
            return false
        }
        return true
    }
}

enum SentImportKeyStore {
    nonisolated static func load(defaults: UserDefaults = .standard) -> Set<String> {
        keys(from: defaults.string(forKey: HealthExportSettings.sentImportKeysKey) ?? "")
    }

    nonisolated static func save(_ keys: Set<String>, defaults: UserDefaults = .standard) {
        defaults.set(encoded(keys), forKey: HealthExportSettings.sentImportKeysKey)
    }

    @discardableResult
    nonisolated static func add(_ keys: [String], defaults: UserDefaults = .standard) -> Set<String> {
        var storedKeys = load(defaults: defaults)
        storedKeys.formUnion(keys.filter { $0.isEmpty == false })
        save(storedKeys, defaults: defaults)
        return storedKeys
    }

    nonisolated static func keys(from storageValue: String) -> Set<String> {
        guard storageValue.isEmpty == false else { return [] }
        if
            let data = storageValue.data(using: .utf8),
            let decoded = try? JSONDecoder().decode([String].self, from: data)
        {
            return Set(decoded)
        }
        return Set(storageValue.split(whereSeparator: { $0 == "\n" || $0 == "," }).map(String.init))
    }

    nonisolated static func encoded(_ keys: Set<String>) -> String {
        let sortedKeys = keys.sorted()
        guard let data = try? JSONEncoder().encode(sortedKeys) else {
            return sortedKeys.joined(separator: "\n")
        }
        return String(data: data, encoding: .utf8) ?? sortedKeys.joined(separator: "\n")
    }
}

struct WebhookRecordStats {
    let generated: Int
    let unsent: Int
    let skipped: Int
    let unsentImportKeys: [String]
    let generatedImportKeys: [String]

    nonisolated static let empty = WebhookRecordStats(
        generated: 0,
        unsent: 0,
        skipped: 0,
        unsentImportKeys: [],
        generatedImportKeys: []
    )
}

struct FilteredWebhookPayload {
    let json: String
    let stats: WebhookRecordStats
}

enum WebhookPayloadProcessor {
    nonisolated static let weeklyCompletedNightCount = 7

    nonisolated static func recordStats(in json: String, sentImportKeys: Set<String>) -> WebhookRecordStats {
        guard let records = notionRecords(from: json) else {
            return .empty
        }
        return recordStats(records: records, sentImportKeys: sentImportKeys)
    }

    nonisolated static func importKeys(in json: String) -> [String] {
        guard let records = notionRecords(from: json) else {
            return []
        }
        return sortedRecords(records).compactMap { $0["import_key"] as? String }.filter { $0.isEmpty == false }
    }

    nonisolated static func filteredPayload(from json: String, sentImportKeys: Set<String>) throws -> FilteredWebhookPayload {
        guard
            var root = rootObject(from: json),
            let records = root["notion_records"] as? [[String: Any]]
        else {
            throw WebhookPayloadError.missingNotionRecords
        }

        let sortedRecords = sortedRecords(records)
        let unsentRecords = sortedRecords.filter { record in
            guard let importKey = record["import_key"] as? String, importKey.isEmpty == false else {
                return true
            }
            return sentImportKeys.contains(importKey) == false
        }
        let unsentSleepDays = Set(unsentRecords.compactMap { $0["sleep_day"] as? String })
        root["notion_records"] = unsentRecords

        if let nights = root["nights"] as? [[String: Any]] {
            root["nights"] = sortedRecordsBySleepDay(
                nights.filter { night in
                    guard let sleepDay = night["sleep_day"] as? String else { return false }
                    return unsentSleepDays.contains(sleepDay)
                }
            )
        }

        if let latestRecord = unsentRecords.last {
            root["notion_payload"] = notionPayload(from: latestRecord, existing: root["notion_payload"] as? [String: Any])
        }

        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted])
        let filteredJSON = String(data: data, encoding: .utf8) ?? "{}"
        return FilteredWebhookPayload(
            json: filteredJSON,
            stats: recordStats(records: sortedRecords, sentImportKeys: sentImportKeys)
        )
    }

    nonisolated static func weeklyPayload(
        from json: String,
        now: Date = Date(),
        sentImportKeys: Set<String>
    ) throws -> FilteredWebhookPayload {
        guard
            var root = rootObject(from: json),
            let records = root["notion_records"] as? [[String: Any]],
            let nights = root["nights"] as? [[String: Any]]
        else {
            throw WebhookPayloadError.missingNotionRecords
        }

        let selectedSleepDays = Set(
            completedNights(from: nights, now: now)
                .prefix(weeklyCompletedNightCount)
                .compactMap { $0["sleep_day"] as? String }
        )
        let selectedRecords = sortedRecords(records).filter { record in
            guard
                let sleepDay = record["sleep_day"] as? String,
                selectedSleepDays.contains(sleepDay)
            else {
                return false
            }
            return durationRaw(from: record) > 0
        }
        let unsentRecords = selectedRecords.filter { record in
            guard let importKey = record["import_key"] as? String, importKey.isEmpty == false else {
                return true
            }
            return sentImportKeys.contains(importKey) == false
        }
        let unsentSleepDays = Set(unsentRecords.compactMap { $0["sleep_day"] as? String })

        root["notion_records"] = unsentRecords
        root["nights"] = sortedRecordsBySleepDay(
            nights.filter { night in
                guard let sleepDay = night["sleep_day"] as? String else { return false }
                return unsentSleepDays.contains(sleepDay)
            }
        )

        if let latestRecord = unsentRecords.last {
            root["notion_payload"] = notionPayload(from: latestRecord, existing: root["notion_payload"] as? [String: Any])
        }

        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted])
        let filteredJSON = String(data: data, encoding: .utf8) ?? "{}"
        return FilteredWebhookPayload(
            json: filteredJSON,
            stats: recordStats(records: selectedRecords, sentImportKeys: sentImportKeys)
        )
    }

    nonisolated static func completedNightCount(in json: String, now: Date = Date()) -> Int {
        guard
            let root = rootObject(from: json),
            let nights = root["nights"] as? [[String: Any]]
        else {
            return 0
        }
        return completedNights(from: nights, now: now).count
    }

    private nonisolated static func rootObject(from json: String) -> [String: Any]? {
        guard
            let data = json.data(using: .utf8),
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }
        return root
    }

    private nonisolated static func notionRecords(from json: String) -> [[String: Any]]? {
        rootObject(from: json)?["notion_records"] as? [[String: Any]]
    }

    private nonisolated static func sortedRecords(_ records: [[String: Any]]) -> [[String: Any]] {
        records.sorted { lhs, rhs in
            (lhs["sleep_day"] as? String ?? "") < (rhs["sleep_day"] as? String ?? "")
        }
    }

    private nonisolated static func sortedRecordsBySleepDay(_ records: [[String: Any]]) -> [[String: Any]] {
        sortedRecords(records)
    }

    private nonisolated static func completedNights(from nights: [[String: Any]], now: Date) -> [[String: Any]] {
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]

        return nights.filter { night in
            guard
                let windowEndString = night["window_end"] as? String,
                let windowEnd = isoFormatter.date(from: windowEndString),
                windowEnd <= now
            else {
                return false
            }
            return dedupedSleepSeconds(from: night) > 0
        }
        .sorted { lhs, rhs in
            (lhs["sleep_day"] as? String ?? "") > (rhs["sleep_day"] as? String ?? "")
        }
    }

    private nonisolated static func dedupedSleepSeconds(from night: [String: Any]) -> Int {
        guard let dedupedTotals = night["deduped_totals"] as? [String: Any] else {
            return 0
        }
        return intValue(dedupedTotals["deduped_sleep_seconds"])
    }

    private nonisolated static func durationRaw(from record: [String: Any]) -> Int {
        intValue(record["duration_raw"])
    }

    private nonisolated static func intValue(_ value: Any?) -> Int {
        if let intValue = value as? Int { return intValue }
        if let doubleValue = value as? Double { return Int(doubleValue) }
        if let numberValue = value as? NSNumber { return numberValue.intValue }
        if let stringValue = value as? String { return Int(stringValue) ?? 0 }
        return 0
    }

    private nonisolated static func recordStats(records: [[String: Any]], sentImportKeys: Set<String>) -> WebhookRecordStats {
        let sortedRecords = sortedRecords(records)
        let generatedImportKeys = sortedRecords.compactMap { $0["import_key"] as? String }.filter { $0.isEmpty == false }
        let unsentImportKeys = generatedImportKeys.filter { sentImportKeys.contains($0) == false }
        let skipped = generatedImportKeys.count - unsentImportKeys.count
        return WebhookRecordStats(
            generated: sortedRecords.count,
            unsent: unsentImportKeys.count,
            skipped: max(0, skipped),
            unsentImportKeys: unsentImportKeys,
            generatedImportKeys: generatedImportKeys
        )
    }

    private nonisolated static func notionPayload(from record: [String: Any], existing: [String: Any]?) -> [String: Any] {
        var payload = existing ?? [:]
        payload["entry"] = record["entry"] ?? ""
        payload["source"] = record["source"] ?? "Apple Health"
        payload["debug_status"] = record["debug_status"] ?? "Parsed OK"
        payload["received_timestamp"] = record["received_timestamp"] ?? ""
        payload["sleep_day"] = record["sleep_day"] ?? ""
        payload["duration_raw"] = record["duration_raw"] ?? 0
        payload["webhook_raw"] = record["webhook_raw"] ?? "{}"

        let existingSleepDay = existing?["sleep_day"] as? String
        let recordSleepDay = record["sleep_day"] as? String
        if existingSleepDay != recordSleepDay {
            payload["notes"] = recordNotes(from: record)
        }

        return payload
    }

    private nonisolated static func recordNotes(from record: [String: Any]) -> String {
        let totalSleep = record["total_sleep_hhmm"] as? String ?? "0:00"
        let duration = record["duration_raw"] as? Int ?? 0
        let awake = record["awake_seconds"] as? Int ?? 0
        let efficiency = record["sleep_efficiency_percent"] as? Double ?? 0
        let flags = record["diagnostics_flags"] as? String ?? "none"
        return """
        Deduped sleep: \(totalSleep)
        Deduped sleep seconds: \(duration)
        Awake: \(awake) sec
        Efficiency: \(String(format: "%.1f%%", efficiency))
        Diagnostics flags: \(flags)
        """
    }

    enum WebhookPayloadError: LocalizedError {
        case missingNotionRecords

        var errorDescription: String? {
            switch self {
            case .missingNotionRecords:
                return "Generated payload does not contain notion_records."
            }
        }
    }
}
