//
//  SleepExporter.swift
//  HealthExport
//
//  Created by Assistant on 01.07.2026.
//
//  Pretty-printed JSON export grouped into noon-to-noon sleep nights.
//

import Foundation

enum SleepExporter {
    private enum StageKey: String, CaseIterable {
        case asleepCore
        case asleepDeep
        case asleepREM
        case asleepUnspecified
        case asleep
        case awake
        case inBed
        case unknown
    }

    private struct AppInfo: Encodable {
        let name: String
        let platform: String
    }

    private struct Settings: Encodable {
        let calendar_timezone: String
        let range_days: Int
    }

    private struct RawSampleOut: Encodable {
        let uuid: String
        let start_date: String
        let end_date: String
        let duration_seconds: Int
        let value_raw: Int
        let value_name: String
        let source_name: String
        let source_bundle_identifier: String
        let device_name: String?
    }

    private struct RawStageSeconds: Encodable {
        let asleepCore: Int
        let asleepDeep: Int
        let asleepREM: Int
        let asleepUnspecified: Int
        let asleep: Int
        let awake: Int
        let inBed: Int
        let unknown: Int
    }

    private struct StagePercentages: Encodable {
        let core_percent: Double
        let deep_percent: Double
        let rem_percent: Double
        let asleep_unspecified_percent: Double
    }

    private struct Totals: Encodable {
        let raw_sleep_seconds: Int
        let raw_awake_seconds: Int
        let raw_total_seconds: Int
        let total_sleep_hhmm_raw: String
        let sleep_window_seconds: Int
        let sleep_efficiency_percent: Double
        let wake_bout_count: Int
        let longest_wake_bout_seconds: Int
        let longest_wake_bout_hhmm: String
    }

    private struct DedupedTotals: Encodable {
        let deduped_sleep_seconds: Int
        let total_sleep_hhmm_deduped: String
        let deduped_awake_seconds: Int
        let deduped_in_bed_seconds: Int
        let sleep_efficiency_percent_deduped: Double
    }

    private struct SourceSummaryOut: Encodable {
        let source_name: String
        let source_bundle_identifier: String
        let sample_count: Int
    }

    private struct NightOut: Encodable {
        let sleep_day: String
        let window_start: String
        let window_end: String
        let first_sample_start: String?
        let last_sample_end: String?
        let first_sleep_start: String?
        let final_sleep_end: String?
        let raw_stage_seconds: RawStageSeconds
        let deduped_stage_seconds: RawStageSeconds
        let stage_percentages: StagePercentages
        let totals: Totals
        let deduped_totals: DedupedTotals
        let sources_summary: [SourceSummaryOut]
        let diagnostics_flags: [String]
        let diagnostics_notes: [String]
        let raw_samples: [RawSampleOut]
    }

    private struct CompactNightOut: Encodable {
        let sleep_day: String
        let window_start: String
        let window_end: String
        let first_sleep_start: String?
        let final_sleep_end: String?
        let last_sample_end: String?
        let sources_summary: [SourceSummaryOut]
        let totals: Totals
        let deduped_totals: DedupedTotals
        let raw_stage_seconds: RawStageSeconds
        let deduped_stage_seconds: RawStageSeconds
        let stage_percentages: StagePercentages
        let diagnostics_flags: [String]
        let diagnostics_notes: [String]
    }

    private struct NotionPayload: Encodable {
        let entry: String
        let source: String
        let debug_status: String
        let received_timestamp: String
        let sleep_day: String
        let duration_raw: Int
        let notes: String
        let webhook_raw: String
    }

    private struct NotionRecord: Encodable {
        let entry: String
        let source: String
        let debug_status: String
        let received_timestamp: String
        let sleep_day: String
        let duration_raw: Int
        let total_sleep_hhmm: String
        let awake_seconds: Int
        let in_bed_seconds: Int
        let sleep_efficiency_percent: Double
        let core_seconds: Int
        let deep_seconds: Int
        let rem_seconds: Int
        let asleep_unspecified_seconds: Int
        let core_percent: Double
        let deep_percent: Double
        let rem_percent: Double
        let raw_sleep_seconds: Int
        let raw_awake_seconds: Int
        let sleep_window_seconds: Int
        let wake_bout_count: Int
        let longest_wake_bout_seconds: Int
        let sample_count: Int
        let source_name: String
        let source_bundle_id: String
        let first_sleep_start: String?
        let final_sleep_end: String?
        let window_start: String
        let window_end: String
        let timezone: String
        let export_version: String
        let diagnostics_flags: String
        let diagnostics_notes: String
        let import_key: String
        let webhook_raw: String

        private enum CodingKeys: String, CodingKey {
            case entry
            case source
            case debug_status
            case received_timestamp
            case sleep_day
            case duration_raw
            case total_sleep_hhmm
            case awake_seconds
            case in_bed_seconds
            case sleep_efficiency_percent
            case core_seconds
            case deep_seconds
            case rem_seconds
            case asleep_unspecified_seconds
            case core_percent
            case deep_percent
            case rem_percent
            case raw_sleep_seconds
            case raw_awake_seconds
            case sleep_window_seconds
            case wake_bout_count
            case longest_wake_bout_seconds
            case sample_count
            case source_name
            case source_bundle_id
            case first_sleep_start
            case final_sleep_end
            case window_start
            case window_end
            case timezone
            case export_version
            case diagnostics_flags
            case diagnostics_notes
            case import_key
            case sleep_score
            case webhook_raw
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(entry, forKey: .entry)
            try container.encode(source, forKey: .source)
            try container.encode(debug_status, forKey: .debug_status)
            try container.encode(received_timestamp, forKey: .received_timestamp)
            try container.encode(sleep_day, forKey: .sleep_day)
            try container.encode(duration_raw, forKey: .duration_raw)
            try container.encode(total_sleep_hhmm, forKey: .total_sleep_hhmm)
            try container.encode(awake_seconds, forKey: .awake_seconds)
            try container.encode(in_bed_seconds, forKey: .in_bed_seconds)
            try container.encode(sleep_efficiency_percent, forKey: .sleep_efficiency_percent)
            try container.encode(core_seconds, forKey: .core_seconds)
            try container.encode(deep_seconds, forKey: .deep_seconds)
            try container.encode(rem_seconds, forKey: .rem_seconds)
            try container.encode(asleep_unspecified_seconds, forKey: .asleep_unspecified_seconds)
            try container.encode(core_percent, forKey: .core_percent)
            try container.encode(deep_percent, forKey: .deep_percent)
            try container.encode(rem_percent, forKey: .rem_percent)
            try container.encode(raw_sleep_seconds, forKey: .raw_sleep_seconds)
            try container.encode(raw_awake_seconds, forKey: .raw_awake_seconds)
            try container.encode(sleep_window_seconds, forKey: .sleep_window_seconds)
            try container.encode(wake_bout_count, forKey: .wake_bout_count)
            try container.encode(longest_wake_bout_seconds, forKey: .longest_wake_bout_seconds)
            try container.encode(sample_count, forKey: .sample_count)
            try container.encode(source_name, forKey: .source_name)
            try container.encode(source_bundle_id, forKey: .source_bundle_id)
            if let first_sleep_start {
                try container.encode(first_sleep_start, forKey: .first_sleep_start)
            } else {
                try container.encodeNil(forKey: .first_sleep_start)
            }
            if let final_sleep_end {
                try container.encode(final_sleep_end, forKey: .final_sleep_end)
            } else {
                try container.encodeNil(forKey: .final_sleep_end)
            }
            try container.encode(window_start, forKey: .window_start)
            try container.encode(window_end, forKey: .window_end)
            try container.encode(timezone, forKey: .timezone)
            try container.encode(export_version, forKey: .export_version)
            try container.encode(diagnostics_flags, forKey: .diagnostics_flags)
            try container.encode(diagnostics_notes, forKey: .diagnostics_notes)
            try container.encode(import_key, forKey: .import_key)
            try container.encodeNil(forKey: .sleep_score)
            try container.encode(webhook_raw, forKey: .webhook_raw)
        }
    }

    private struct Export: Encodable {
        let export_version: String
        let generated_at: String
        let app: AppInfo
        let settings: Settings
        let nights: [NightOut]
    }

    private struct WebhookExport<NightPayload: Encodable>: Encodable {
        let export_version: String
        let generated_at: String
        let app: AppInfo
        let settings: Settings
        let nights: [NightPayload]
        let notion_payload: NotionPayload
        let notion_records: [NotionRecord]
    }

    struct LatestNightSummary {
        let sleepDay: String
        let rawSleepSeconds: Int
        let rawSleepDuration: String
        let dedupedSleepSeconds: Int
        let dedupedSleepDuration: String
        let awakeSeconds: Int
        let awakeDuration: String
        let sleepEfficiencyPercent: Double
        let diagnosticsFlags: [String]
    }

    private struct SleepDay: Hashable, Comparable {
        let year: Int
        let month: Int
        let day: Int

        static func < (lhs: SleepDay, rhs: SleepDay) -> Bool {
            if lhs.year != rhs.year { return lhs.year < rhs.year }
            if lhs.month != rhs.month { return lhs.month < rhs.month }
            return lhs.day < rhs.day
        }
    }

    private struct WindowedSample {
        let raw: RawSleepSample
        let clippedStart: Date
        let clippedEnd: Date
        let clippedDurationSeconds: Int
    }

    /// Builds a pretty-printed JSON string for the provided raw sleep samples grouped by local sleep day.
    /// - Parameters:
    ///   - samples: Raw sleep samples to export.
    ///   - rangeDays: The selected range in days.
    ///   - timeZone: The current calendar time zone.
    /// - Returns: A pretty-printed JSON string.
    static func makeJSON(samples: [RawSleepSample], rangeDays: Int, timeZone: TimeZone) -> String {
        makeFullJSON(samples: samples, rangeDays: rangeDays, timeZone: timeZone, shouldLogSummary: true)
    }

    static func makeWebhookJSON(samples: [RawSleepSample], rangeDays: Int, timeZone: TimeZone, includeRawSamples: Bool) -> String {
        makeWebhookJSONPayload(samples: samples, rangeDays: rangeDays, timeZone: timeZone, includeRawSamples: includeRawSamples)
    }

    private static func makeFullJSON(samples: [RawSleepSample], rangeDays: Int, timeZone: TimeZone, shouldLogSummary: Bool) -> String {
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.timeZone = timeZone
        isoFormatter.formatOptions = [.withInternetDateTime]

        let appInfo = AppInfo(name: "Health Export", platform: "iOS")
        let settings = Settings(calendar_timezone: timeZone.identifier, range_days: rangeDays)
        let nights = makeNights(from: samples, timeZone: timeZone, isoFormatter: isoFormatter)

        let export = Export(
            export_version: "1.0",
            generated_at: isoFormatter.string(from: Date()),
            app: appInfo,
            settings: settings,
            nights: nights
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]

        do {
            let data = try encoder.encode(export)
            let json = String(data: data, encoding: .utf8) ?? "{}"
            if shouldLogSummary {
                logExportSummary(nights: nights)
            }
            return json
        } catch {
            print("[Export] JSON encoding error: \(error)")
            return "{}"
        }
    }

    private static func makeWebhookJSONPayload(samples: [RawSleepSample], rangeDays: Int, timeZone: TimeZone, includeRawSamples: Bool) -> String {
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.timeZone = timeZone
        isoFormatter.formatOptions = [.withInternetDateTime]

        let generatedAt = isoFormatter.string(from: Date())
        let appInfo = AppInfo(name: "Health Export", platform: "iOS")
        let settings = Settings(calendar_timezone: timeZone.identifier, range_days: rangeDays)
        let nights = makeNights(from: samples, timeZone: timeZone, isoFormatter: isoFormatter)
        let exportVersion = "1.0"
        let notionRecords = nights.map {
            makeNotionRecord(
                from: $0,
                generatedAt: generatedAt,
                settings: settings,
                exportVersion: exportVersion
            )
        }
        guard let notionNight = nights.last else {
            return "{}"
        }

        if includeRawSamples {
            let export = WebhookExport(
                export_version: exportVersion,
                generated_at: generatedAt,
                app: appInfo,
                settings: settings,
                nights: nights,
                notion_payload: makeNotionPayload(
                    from: notionNight,
                    generatedAt: generatedAt,
                    appInfo: appInfo,
                    settings: settings
                ),
                notion_records: notionRecords
            )
            return prettyJSONString(export, errorLabel: "Webhook JSON")
        }

        let compactNights = nights.map(makeCompactNight)
        let export = WebhookExport(
            export_version: exportVersion,
            generated_at: generatedAt,
            app: appInfo,
            settings: settings,
            nights: compactNights,
            notion_payload: makeNotionPayload(
                from: notionNight,
                generatedAt: generatedAt,
                appInfo: appInfo,
                settings: settings
            ),
            notion_records: notionRecords
        )
        return prettyJSONString(export, errorLabel: "Compact webhook JSON")
    }

    private static func prettyJSONString<Value: Encodable>(_ value: Value, errorLabel: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]

        do {
            let data = try encoder.encode(value)
            return String(data: data, encoding: .utf8) ?? "{}"
        } catch {
            print("[Export] \(errorLabel) encoding error: \(error)")
            return "{}"
        }
    }

    private nonisolated static func compactJSONString<Value: Encodable>(_ value: Value, errorLabel: String) -> String {
        let encoder = JSONEncoder()

        do {
            let data = try encoder.encode(value)
            return String(data: data, encoding: .utf8) ?? "{}"
        } catch {
            print("[Export] \(errorLabel) encoding error: \(error)")
            return "{}"
        }
    }

    static func latestNightSummary(samples: [RawSleepSample], timeZone: TimeZone) -> LatestNightSummary? {
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.timeZone = timeZone
        isoFormatter.formatOptions = [.withInternetDateTime]

        guard let latestNight = makeNights(from: samples, timeZone: timeZone, isoFormatter: isoFormatter).last else {
            return nil
        }
        return makeLatestNightSummary(from: latestNight)
    }

    private static func makeNights(from samples: [RawSleepSample], timeZone: TimeZone, isoFormatter: ISO8601DateFormatter) -> [NightOut] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        let sortedSamples = samples.sorted { lhs, rhs in
            if lhs.startDate == rhs.startDate { return lhs.endDate < rhs.endDate }
            return lhs.startDate < rhs.startDate
        }

        guard sortedSamples.isEmpty == false else {
            let sleepDay = sleepDay(for: Date(), calendar: calendar)
            return [makeNight(sleepDay: sleepDay, samples: [], calendar: calendar, isoFormatter: isoFormatter)]
        }

        var grouped: [SleepDay: [RawSleepSample]] = [:]
        for sample in sortedSamples {
            for sleepDay in sleepDaysOverlapping(sample: sample, calendar: calendar) {
                grouped[sleepDay, default: []].append(sample)
            }
        }

        return grouped.keys.sorted().map { sleepDay in
            makeNight(sleepDay: sleepDay, samples: grouped[sleepDay] ?? [], calendar: calendar, isoFormatter: isoFormatter)
        }
    }

    private static func makeNight(sleepDay: SleepDay, samples: [RawSleepSample], calendar: Calendar, isoFormatter: ISO8601DateFormatter) -> NightOut {
        let (windowStart, windowEnd) = window(for: sleepDay, calendar: calendar)
        let windowedSamples = samples.compactMap { sample -> WindowedSample? in
            let clippedStart = max(sample.startDate, windowStart)
            let clippedEnd = min(sample.endDate, windowEnd)
            guard clippedEnd > clippedStart else { return nil }
            return WindowedSample(
                raw: sample,
                clippedStart: clippedStart,
                clippedEnd: clippedEnd,
                clippedDurationSeconds: seconds(from: clippedEnd.timeIntervalSince(clippedStart))
            )
        }
        .sorted { lhs, rhs in
            if lhs.clippedStart == rhs.clippedStart { return lhs.clippedEnd < rhs.clippedEnd }
            return lhs.clippedStart < rhs.clippedStart
        }

        let firstSampleStart = windowedSamples.map(\.clippedStart).min()
        let lastSampleEnd = windowedSamples.map(\.clippedEnd).max()
        let sleepSamples = windowedSamples.filter { isSleepStage(stageKey(for: $0.raw.valueName)) }
        let firstSleepStart = sleepSamples.map(\.clippedStart).min()
        let finalSleepEnd = sleepSamples.map(\.clippedEnd).max()
        let stageIntervals = makeStageIntervals(from: windowedSamples)

        var stageSeconds = Dictionary(uniqueKeysWithValues: StageKey.allCases.map { ($0, 0) })
        for sample in windowedSamples {
            let key = stageKey(for: sample.raw.valueName)
            stageSeconds[key, default: 0] += sample.clippedDurationSeconds
        }

        let rawStageSeconds = RawStageSeconds(
            asleepCore: stageSeconds[.asleepCore, default: 0],
            asleepDeep: stageSeconds[.asleepDeep, default: 0],
            asleepREM: stageSeconds[.asleepREM, default: 0],
            asleepUnspecified: stageSeconds[.asleepUnspecified, default: 0],
            asleep: stageSeconds[.asleep, default: 0],
            awake: stageSeconds[.awake, default: 0],
            inBed: stageSeconds[.inBed, default: 0],
            unknown: stageSeconds[.unknown, default: 0]
        )
        let dedupedStageSeconds = makeDedupedStageSeconds(from: stageIntervals)

        let rawSleepSeconds = rawStageSeconds.asleepCore
            + rawStageSeconds.asleepDeep
            + rawStageSeconds.asleepREM
            + rawStageSeconds.asleepUnspecified
            + rawStageSeconds.asleep
        let rawAwakeSeconds = rawStageSeconds.awake
        let rawTotalSeconds = stageSeconds.values.reduce(0, +)
        let sleepWindowSeconds: Int
        if let firstSleepStart, let finalSleepEnd, finalSleepEnd > firstSleepStart {
            sleepWindowSeconds = seconds(from: finalSleepEnd.timeIntervalSince(firstSleepStart))
        } else {
            sleepWindowSeconds = 0
        }
        let sleepEfficiencyPercent = sleepWindowSeconds > 0 ? percentage(Double(rawSleepSeconds), of: Double(sleepWindowSeconds)) : 0
        let wakeBoutCount = windowedSamples.filter { stageKey(for: $0.raw.valueName) == .awake }.count
        let longestWakeBoutSeconds = windowedSamples
            .filter { stageKey(for: $0.raw.valueName) == .awake }
            .map(\.clippedDurationSeconds)
            .max() ?? 0

        let stagePercentages = StagePercentages(
            core_percent: percentage(Double(rawStageSeconds.asleepCore), of: Double(rawSleepSeconds)),
            deep_percent: percentage(Double(rawStageSeconds.asleepDeep), of: Double(rawSleepSeconds)),
            rem_percent: percentage(Double(rawStageSeconds.asleepREM), of: Double(rawSleepSeconds)),
            asleep_unspecified_percent: percentage(Double(rawStageSeconds.asleepUnspecified), of: Double(rawSleepSeconds))
        )

        let totals = Totals(
            raw_sleep_seconds: rawSleepSeconds,
            raw_awake_seconds: rawAwakeSeconds,
            raw_total_seconds: rawTotalSeconds,
            total_sleep_hhmm_raw: hhmm(fromSeconds: rawSleepSeconds),
            sleep_window_seconds: sleepWindowSeconds,
            sleep_efficiency_percent: sleepEfficiencyPercent,
            wake_bout_count: wakeBoutCount,
            longest_wake_bout_seconds: longestWakeBoutSeconds,
            longest_wake_bout_hhmm: hhmm(fromSeconds: longestWakeBoutSeconds)
        )
        let dedupedSleepSeconds = dedupedSleepSeconds(from: stageIntervals)
        let dedupedAwakeSeconds = dedupedSeconds(for: .awake, in: stageIntervals)
        let dedupedInBedSeconds = dedupedSeconds(for: .inBed, in: stageIntervals)
        let dedupedTotals = DedupedTotals(
            deduped_sleep_seconds: dedupedSleepSeconds,
            total_sleep_hhmm_deduped: hhmm(fromSeconds: dedupedSleepSeconds),
            deduped_awake_seconds: dedupedAwakeSeconds,
            deduped_in_bed_seconds: dedupedInBedSeconds,
            sleep_efficiency_percent_deduped: dedupedSleepEfficiencyPercent(
                sleepSeconds: dedupedSleepSeconds,
                awakeSeconds: dedupedAwakeSeconds,
                inBedSeconds: dedupedInBedSeconds
            )
        )

        let sourcesSummary = makeSourcesSummary(from: windowedSamples)
        let flags = diagnosticsFlags(
            rawSleepSeconds: rawSleepSeconds,
            rawAwakeSeconds: rawAwakeSeconds,
            rawTotalSeconds: rawTotalSeconds,
            longestWakeBoutSeconds: longestWakeBoutSeconds,
            sleepEfficiencyPercent: sleepEfficiencyPercent,
            sleepWindowSeconds: sleepWindowSeconds,
            dedupedSleepSeconds: dedupedSleepSeconds,
            deepPercent: stagePercentages.deep_percent,
            remPercent: stagePercentages.rem_percent,
            rawStageSeconds: rawStageSeconds,
            sourceCount: sourcesSummary.count,
            hasSleepSamples: rawSleepSeconds > 0
        )

        return NightOut(
            sleep_day: sleepDayString(sleepDay),
            window_start: isoFormatter.string(from: windowStart),
            window_end: isoFormatter.string(from: windowEnd),
            first_sample_start: firstSampleStart.map { isoFormatter.string(from: $0) },
            last_sample_end: lastSampleEnd.map { isoFormatter.string(from: $0) },
            first_sleep_start: firstSleepStart.map { isoFormatter.string(from: $0) },
            final_sleep_end: finalSleepEnd.map { isoFormatter.string(from: $0) },
            raw_stage_seconds: rawStageSeconds,
            deduped_stage_seconds: dedupedStageSeconds,
            stage_percentages: stagePercentages,
            totals: totals,
            deduped_totals: dedupedTotals,
            sources_summary: sourcesSummary,
            diagnostics_flags: flags,
            diagnostics_notes: diagnosticsNotes(for: flags),
            raw_samples: windowedSamples.map { rawSampleOut(from: $0.raw, isoFormatter: isoFormatter) }
        )
    }

    private static func makeStageIntervals(from samples: [WindowedSample]) -> [StageKey: [DateInterval]] {
        var intervals = Dictionary(uniqueKeysWithValues: StageKey.allCases.map { ($0, [DateInterval]()) })
        for sample in samples {
            let key = stageKey(for: sample.raw.valueName)
            intervals[key, default: []].append(DateInterval(start: sample.clippedStart, end: sample.clippedEnd))
        }
        return intervals
    }

    private static func makeDedupedStageSeconds(from intervals: [StageKey: [DateInterval]]) -> RawStageSeconds {
        let deduped = Dictionary(uniqueKeysWithValues: StageKey.allCases.map { stage in
            (stage, seconds(from: totalSeconds(mergeIntervals(intervals[stage, default: []]))))
        })

        return RawStageSeconds(
            asleepCore: deduped[.asleepCore, default: 0],
            asleepDeep: deduped[.asleepDeep, default: 0],
            asleepREM: deduped[.asleepREM, default: 0],
            asleepUnspecified: deduped[.asleepUnspecified, default: 0],
            asleep: deduped[.asleep, default: 0],
            awake: deduped[.awake, default: 0],
            inBed: deduped[.inBed, default: 0],
            unknown: deduped[.unknown, default: 0]
        )
    }

    private static func dedupedSleepSeconds(from intervals: [StageKey: [DateInterval]]) -> Int {
        var sleepIntervals: [DateInterval] = []
        for stage in StageKey.allCases where isSleepStage(stage) {
            sleepIntervals.append(contentsOf: intervals[stage, default: []])
        }
        return seconds(from: totalSeconds(mergeIntervals(sleepIntervals)))
    }

    private static func dedupedSeconds(for stage: StageKey, in intervals: [StageKey: [DateInterval]]) -> Int {
        seconds(from: totalSeconds(mergeIntervals(intervals[stage, default: []])))
    }

    private static func dedupedSleepEfficiencyPercent(sleepSeconds: Int, awakeSeconds: Int, inBedSeconds: Int) -> Double {
        if inBedSeconds > 0 {
            return percentage(Double(sleepSeconds), of: Double(inBedSeconds))
        }
        return percentage(Double(sleepSeconds), of: Double(sleepSeconds + awakeSeconds))
    }

    private static func makeSourcesSummary(from samples: [WindowedSample]) -> [SourceSummaryOut] {
        var grouped: [String: (sourceName: String, sourceBundleIdentifier: String, sampleCount: Int)] = [:]
        for sample in samples {
            let key = "\(sample.raw.sourceBundleIdentifier)|\(sample.raw.sourceName)"
            if var existing = grouped[key] {
                existing.sampleCount += 1
                grouped[key] = existing
            } else {
                grouped[key] = (
                    sourceName: sample.raw.sourceName,
                    sourceBundleIdentifier: sample.raw.sourceBundleIdentifier,
                    sampleCount: 1
                )
            }
        }

        return grouped.values
            .map {
                SourceSummaryOut(
                    source_name: $0.sourceName,
                    source_bundle_identifier: $0.sourceBundleIdentifier,
                    sample_count: $0.sampleCount
                )
            }
            .sorted { lhs, rhs in
                if lhs.sample_count == rhs.sample_count { return lhs.source_name < rhs.source_name }
                return lhs.sample_count > rhs.sample_count
            }
    }

    private static func diagnosticsFlags(
        rawSleepSeconds: Int,
        rawAwakeSeconds: Int,
        rawTotalSeconds: Int,
        longestWakeBoutSeconds: Int,
        sleepEfficiencyPercent: Double,
        sleepWindowSeconds: Int,
        dedupedSleepSeconds: Int,
        deepPercent: Double,
        remPercent: Double,
        rawStageSeconds: RawStageSeconds,
        sourceCount: Int,
        hasSleepSamples: Bool
    ) -> [String] {
        var flags: [String] = []

        if rawSleepSeconds - dedupedSleepSeconds > 60 { flags.append("overlapping_samples_detected") }
        if sourceCount > 1 { flags.append("multiple_sources_detected") }
        if dedupedSleepSeconds > 0 && Double(rawSleepSeconds) > Double(dedupedSleepSeconds) * 1.1 {
            flags.append("raw_sleep_much_larger_than_deduped_sleep")
        }
        if sleepWindowSeconds > 0 && Double(rawTotalSeconds) > Double(sleepWindowSeconds) * 1.1 {
            flags.append("raw_total_much_larger_than_sleep_window")
        }
        if abs(rawSleepSeconds - dedupedSleepSeconds) > 300 {
            flags.append("deduped_sleep_differs_from_raw_sleep")
        }
        if rawSleepSeconds < 6 * 3600 { flags.append("short_sleep") }
        if rawSleepSeconds > seconds(fromHours: 9.5) { flags.append("long_sleep") }
        if rawSleepSeconds > 12 * 3600 { flags.append("very_long_sleep_possible_duplicate") }
        if rawAwakeSeconds > 45 * 60 { flags.append("high_awake_time") }
        if longestWakeBoutSeconds > 20 * 60 { flags.append("long_wake_bout") }
        if sleepEfficiencyPercent < 85 { flags.append("low_sleep_efficiency") }
        if deepPercent < 8 { flags.append("low_deep_sleep") }
        if remPercent < 15 { flags.append("low_rem_sleep") }
        if rawStageSeconds.asleepCore == 0 && rawStageSeconds.asleepDeep == 0 && rawStageSeconds.asleepREM == 0 {
            flags.append("missing_stage_data")
        }
        if hasSleepSamples == false { flags.append("no_sleep_samples_found") }

        return flags
    }

    private static func diagnosticsNotes(for flags: [String]) -> [String] {
        guard flags.isEmpty == false else {
            return ["Sleep duration looks normal."]
        }

        let noteByFlag: [String: String] = [
            "overlapping_samples_detected": "Overlapping sleep samples were detected and reduced by deduping.",
            "raw_sleep_much_larger_than_deduped_sleep": "Raw sleep is more than 10% larger than deduped sleep.",
            "raw_total_much_larger_than_sleep_window": "Raw total sample duration is more than 10% larger than the sleep window.",
            "deduped_sleep_differs_from_raw_sleep": "Deduped sleep differs from raw sleep by more than 5 minutes.",
            "short_sleep": "Raw sleep duration is under 6 hours.",
            "long_sleep": "Raw sleep duration is over 9.5 hours.",
            "very_long_sleep_possible_duplicate": "Raw sleep duration is over 12 hours, which may indicate duplicate or overlapping samples.",
            "high_awake_time": "Awake time is over 45 minutes.",
            "long_wake_bout": "At least one awake sample is longer than 20 minutes.",
            "low_sleep_efficiency": "Sleep efficiency is under 85%.",
            "low_deep_sleep": "Deep sleep is under 8% of raw sleep time.",
            "low_rem_sleep": "REM sleep is under 15% of raw sleep time.",
            "missing_stage_data": "No Core, Deep, or REM stage samples were found for this night.",
            "multiple_sources_detected": "More than one sleep data source was detected for this night.",
            "no_sleep_samples_found": "No sleep samples were found for this sleep window."
        ]

        return flags.compactMap { noteByFlag[$0] }
    }

    private static func makeLatestNightSummary(from night: NightOut) -> LatestNightSummary {
        LatestNightSummary(
            sleepDay: night.sleep_day,
            rawSleepSeconds: night.totals.raw_sleep_seconds,
            rawSleepDuration: night.totals.total_sleep_hhmm_raw,
            dedupedSleepSeconds: night.deduped_totals.deduped_sleep_seconds,
            dedupedSleepDuration: night.deduped_totals.total_sleep_hhmm_deduped,
            awakeSeconds: night.deduped_totals.deduped_awake_seconds,
            awakeDuration: hhmm(fromSeconds: night.deduped_totals.deduped_awake_seconds),
            sleepEfficiencyPercent: night.deduped_totals.sleep_efficiency_percent_deduped,
            diagnosticsFlags: night.diagnostics_flags
        )
    }

    private nonisolated static func makeCompactNight(from night: NightOut) -> CompactNightOut {
        CompactNightOut(
            sleep_day: night.sleep_day,
            window_start: night.window_start,
            window_end: night.window_end,
            first_sleep_start: night.first_sleep_start,
            final_sleep_end: night.final_sleep_end,
            last_sample_end: night.last_sample_end,
            sources_summary: night.sources_summary,
            totals: night.totals,
            deduped_totals: night.deduped_totals,
            raw_stage_seconds: night.raw_stage_seconds,
            deduped_stage_seconds: night.deduped_stage_seconds,
            stage_percentages: night.stage_percentages,
            diagnostics_flags: night.diagnostics_flags,
            diagnostics_notes: night.diagnostics_notes
        )
    }

    private static func makeNotionPayload(
        from night: NightOut,
        generatedAt: String,
        appInfo: AppInfo,
        settings: Settings
    ) -> NotionPayload {
        NotionPayload(
            entry: "Sleep \(night.sleep_day) — \(night.deduped_totals.total_sleep_hhmm_deduped)",
            source: "Apple Health",
            debug_status: "Parsed OK",
            received_timestamp: generatedAt,
            sleep_day: night.sleep_day,
            duration_raw: night.deduped_totals.deduped_sleep_seconds,
            notes: makeNotionNotes(from: night, appInfo: appInfo, settings: settings),
            webhook_raw: makeNotionWebhookRaw(from: night)
        )
    }

    private nonisolated static func makeNotionRecord(
        from night: NightOut,
        generatedAt: String,
        settings: Settings,
        exportVersion: String
    ) -> NotionRecord {
        let primarySource = night.sources_summary.first
        return NotionRecord(
            entry: "Sleep \(night.sleep_day) — \(night.deduped_totals.total_sleep_hhmm_deduped)",
            source: "Apple Health",
            debug_status: night.diagnostics_flags.isEmpty ? "Parsed OK" : "Raw Captured",
            received_timestamp: generatedAt,
            sleep_day: night.sleep_day,
            duration_raw: night.deduped_totals.deduped_sleep_seconds,
            total_sleep_hhmm: night.deduped_totals.total_sleep_hhmm_deduped,
            awake_seconds: night.deduped_totals.deduped_awake_seconds,
            in_bed_seconds: night.deduped_totals.deduped_in_bed_seconds,
            sleep_efficiency_percent: night.deduped_totals.sleep_efficiency_percent_deduped,
            core_seconds: stageSeconds(deduped: night.deduped_stage_seconds.asleepCore, raw: night.raw_stage_seconds.asleepCore),
            deep_seconds: stageSeconds(deduped: night.deduped_stage_seconds.asleepDeep, raw: night.raw_stage_seconds.asleepDeep),
            rem_seconds: stageSeconds(deduped: night.deduped_stage_seconds.asleepREM, raw: night.raw_stage_seconds.asleepREM),
            asleep_unspecified_seconds: stageSeconds(
                deduped: night.deduped_stage_seconds.asleepUnspecified,
                raw: night.raw_stage_seconds.asleepUnspecified
            ),
            core_percent: night.stage_percentages.core_percent,
            deep_percent: night.stage_percentages.deep_percent,
            rem_percent: night.stage_percentages.rem_percent,
            raw_sleep_seconds: night.totals.raw_sleep_seconds,
            raw_awake_seconds: night.totals.raw_awake_seconds,
            sleep_window_seconds: night.totals.sleep_window_seconds,
            wake_bout_count: night.totals.wake_bout_count,
            longest_wake_bout_seconds: night.totals.longest_wake_bout_seconds,
            sample_count: primarySource?.sample_count ?? night.raw_samples.count,
            source_name: primarySource?.source_name ?? "",
            source_bundle_id: primarySource?.source_bundle_identifier ?? "",
            first_sleep_start: night.first_sleep_start,
            final_sleep_end: night.final_sleep_end,
            window_start: night.window_start,
            window_end: night.window_end,
            timezone: settings.calendar_timezone,
            export_version: exportVersion,
            diagnostics_flags: diagnosticsFlagsString(night.diagnostics_flags),
            diagnostics_notes: diagnosticsNotesString(night.diagnostics_notes),
            import_key: "apple-health-sleep-\(night.sleep_day)",
            webhook_raw: makeNotionWebhookRaw(from: night)
        )
    }

    private nonisolated static func makeNotionWebhookRaw(from night: NightOut) -> String {
        let primarySource = night.sources_summary.first
        let raw: [String: Any] = [
            "sleep_day": night.sleep_day,
            "duration_raw": night.deduped_totals.deduped_sleep_seconds,
            "total_sleep_hhmm": night.deduped_totals.total_sleep_hhmm_deduped,
            "awake_seconds": night.deduped_totals.deduped_awake_seconds,
            "efficiency_percent": night.deduped_totals.sleep_efficiency_percent_deduped,
            "core_seconds": stageSeconds(deduped: night.deduped_stage_seconds.asleepCore, raw: night.raw_stage_seconds.asleepCore),
            "deep_seconds": stageSeconds(deduped: night.deduped_stage_seconds.asleepDeep, raw: night.raw_stage_seconds.asleepDeep),
            "rem_seconds": stageSeconds(deduped: night.deduped_stage_seconds.asleepREM, raw: night.raw_stage_seconds.asleepREM),
            "source": primarySource?.source_name ?? "none",
            "sample_count": primarySource?.sample_count ?? night.raw_samples.count,
            "diagnostics_flags": night.diagnostics_flags
        ]

        do {
            let data = try JSONSerialization.data(withJSONObject: raw)
            let json = String(data: data, encoding: .utf8) ?? "{}"
            return safelyTruncatedNotionWebhookRaw(json)
        } catch {
            print("[Export] Notion webhook raw JSON encoding error: \(error)")
            return "{}"
        }
    }

    private nonisolated static func stageSeconds(deduped: Int, raw: Int) -> Int {
        deduped > 0 ? deduped : raw
    }

    private nonisolated static func diagnosticsFlagsString(_ flags: [String]) -> String {
        flags.isEmpty ? "none" : flags.joined(separator: ", ")
    }

    private nonisolated static func diagnosticsNotesString(_ notes: [String]) -> String {
        notes.isEmpty ? "" : notes.joined(separator: ", ")
    }

    private nonisolated static func safelyTruncatedNotionWebhookRaw(_ value: String) -> String {
        let maxCharacterCount = 1_800
        let truncationMarker = "...TRUNCATED"
        guard value.count > maxCharacterCount else {
            return value
        }

        let allowedPrefixCount = max(0, maxCharacterCount - truncationMarker.count)
        return String(value.prefix(allowedPrefixCount)) + truncationMarker
    }

    private static func makeNotionNotes(from night: NightOut, appInfo: AppInfo, settings: Settings) -> String {
        let primarySource = night.sources_summary.first
        let sourceName = primarySource?.source_name ?? "none"
        let sourceSamples = primarySource?.sample_count ?? 0
        let diagnosticsFlags = night.diagnostics_flags.isEmpty ? "none" : night.diagnostics_flags.joined(separator: ", ")
        let diagnosticsNotes = night.diagnostics_notes.isEmpty ? "none" : night.diagnostics_notes.joined(separator: "\n")
        let actualSleepStart = night.first_sleep_start ?? "unknown"
        let actualSleepEnd = night.final_sleep_end ?? "unknown"
        let efficiency = String(format: "%.1f%%", night.deduped_totals.sleep_efficiency_percent_deduped)

        return """
        Deduped sleep: \(night.deduped_totals.total_sleep_hhmm_deduped)
        Deduped sleep seconds: \(night.deduped_totals.deduped_sleep_seconds)
        Awake: \(night.deduped_totals.deduped_awake_seconds) sec
        Efficiency: \(efficiency)

        Window: \(night.window_start) → \(night.window_end)
        Actual sleep: \(actualSleepStart) → \(actualSleepEnd)

        Core: \(night.deduped_stage_seconds.asleepCore) sec
        Deep: \(night.deduped_stage_seconds.asleepDeep) sec
        REM: \(night.deduped_stage_seconds.asleepREM) sec
        Awake: \(night.deduped_stage_seconds.awake) sec

        Source: \(sourceName)
        Source samples: \(sourceSamples)

        Diagnostics flags: \(diagnosticsFlags)
        Diagnostics notes: \(diagnosticsNotes)
        Timezone: \(settings.calendar_timezone)
        App: \(appInfo.name) / \(appInfo.platform)
        """
    }

    private static func logExportSummary(nights: [NightOut]) {
        print("[Export] nights: \(nights.count)")
        guard let latestNight = nights.last else { return }
        print("[Export] latest night sleep_day: \(latestNight.sleep_day)")
        print("[Export] latest raw_sleep_seconds: \(latestNight.totals.raw_sleep_seconds)")
        print("[Export] latest deduped_sleep_seconds: \(latestNight.deduped_totals.deduped_sleep_seconds)")
        print("[Export] latest raw_total_seconds: \(latestNight.totals.raw_total_seconds)")
        print("[Export] latest sleep_window_seconds: \(latestNight.totals.sleep_window_seconds)")
        print("[Export] latest diagnostics_flags: \(latestNight.diagnostics_flags)")
    }

    private static func rawSampleOut(from sample: RawSleepSample, isoFormatter: ISO8601DateFormatter) -> RawSampleOut {
        RawSampleOut(
            uuid: sample.uuid,
            start_date: isoFormatter.string(from: sample.startDate),
            end_date: isoFormatter.string(from: sample.endDate),
            duration_seconds: seconds(from: sample.durationSeconds),
            value_raw: sample.valueRaw,
            value_name: sample.valueName,
            source_name: sample.sourceName,
            source_bundle_identifier: sample.sourceBundleIdentifier,
            device_name: sample.deviceName
        )
    }

    private static func sleepDay(for date: Date, calendar: Calendar) -> SleepDay {
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
        let sleepDayDate = date < noon ? date : (calendar.date(byAdding: .day, value: 1, to: date) ?? date)
        let components = calendar.dateComponents([.year, .month, .day], from: sleepDayDate)
        return SleepDay(
            year: components.year ?? 1970,
            month: components.month ?? 1,
            day: components.day ?? 1
        )
    }

    private static func sleepDaysOverlapping(sample: RawSleepSample, calendar: Calendar) -> [SleepDay] {
        guard sample.endDate > sample.startDate else {
            return [sleepDay(for: sample.startDate, calendar: calendar)]
        }

        let startDay = sleepDay(for: sample.startDate, calendar: calendar)
        let inclusiveEnd = max(sample.startDate, sample.endDate.addingTimeInterval(-0.001))
        let endDay = sleepDay(for: inclusiveEnd, calendar: calendar)

        var days: [SleepDay] = []
        var current = startDay
        while !(endDay < current) {
            days.append(current)
            guard let next = nextSleepDay(after: current, calendar: calendar) else { break }
            current = next
        }
        return days
    }

    private static func nextSleepDay(after sleepDay: SleepDay, calendar: Calendar) -> SleepDay? {
        guard
            let date = calendar.date(from: DateComponents(year: sleepDay.year, month: sleepDay.month, day: sleepDay.day)),
            let nextDate = calendar.date(byAdding: .day, value: 1, to: date)
        else {
            return nil
        }

        let components = calendar.dateComponents([.year, .month, .day], from: nextDate)
        return SleepDay(
            year: components.year ?? sleepDay.year,
            month: components.month ?? sleepDay.month,
            day: components.day ?? sleepDay.day
        )
    }

    private static func window(for sleepDay: SleepDay, calendar: Calendar) -> (Date, Date) {
        let sleepDayDate = calendar.date(from: DateComponents(year: sleepDay.year, month: sleepDay.month, day: sleepDay.day)) ?? Date()
        let windowEnd = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: sleepDayDate) ?? sleepDayDate
        let windowStart = calendar.date(byAdding: .day, value: -1, to: windowEnd) ?? windowEnd.addingTimeInterval(-24 * 3600)
        return (windowStart, windowEnd)
    }

    private static func sleepDayString(_ sleepDay: SleepDay) -> String {
        String(format: "%04d-%02d-%02d", sleepDay.year, sleepDay.month, sleepDay.day)
    }

    private static func stageKey(for valueName: String) -> StageKey {
        switch valueName {
        case "asleepCore": return .asleepCore
        case "asleepDeep": return .asleepDeep
        case "asleepREM": return .asleepREM
        case "asleepUnspecified": return .asleepUnspecified
        case "asleep": return .asleep
        case "awake": return .awake
        case "inBed": return .inBed
        default: return .unknown
        }
    }

    private static func isSleepStage(_ key: StageKey) -> Bool {
        switch key {
        case .asleepCore, .asleepDeep, .asleepREM, .asleepUnspecified, .asleep:
            return true
        case .awake, .inBed, .unknown:
            return false
        }
    }

    private static func percentage(_ value: Double, of total: Double) -> Double {
        guard total > 0 else { return 0 }
        return ((value / total) * 1000).rounded() / 10
    }

    private static func hhmm(fromSeconds totalSeconds: Int) -> String {
        let clampedSeconds = max(0, totalSeconds)
        let hours = clampedSeconds / 3600
        let minutes = (clampedSeconds % 3600) / 60
        return String(format: "%d:%02d", hours, minutes)
    }

    private static func seconds(from timeInterval: TimeInterval) -> Int {
        max(0, Int(timeInterval.rounded()))
    }

    private static func seconds(fromHours hours: Double) -> Int {
        seconds(from: hours * 3600)
    }
}
