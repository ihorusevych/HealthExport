//
//  ExportFormattingTests.swift
//  HealthExportTests
//

import Foundation
import Testing
@testable import HealthExport

@Suite("ExportFormatting")
struct ExportFormattingTests {
    @Test("currentFileDateString formats YYYY-MM-DD in the specified timezone")
    func currentFileDateStringTimeZone() throws {
        // 2026-12-29T23:30:00Z is Dec 29 in UTC and Dec 30 in Europe/Tallinn (UTC+2)
        let formatter = ISO8601DateFormatter()
        let date = try #require(formatter.date(from: "2026-12-29T23:30:00Z"))
        let utc = try #require(TimeZone(secondsFromGMT: 0))
        let utcPlus2 = try #require(TimeZone(secondsFromGMT: 2 * 3600))

        #expect(ExportFormatting.currentFileDateString(date: date, timeZone: utc) == "2026-12-29")
        #expect(ExportFormatting.currentFileDateString(date: date, timeZone: utcPlus2) == "2026-12-30")
    }

    @Test("formatDurationHHMM handles hours, minutes, zero, and negative inputs")
    func formatDurationHHMM() {
        #expect(ExportFormatting.formatDurationHHMM(seconds: -60) == "0m")
        #expect(ExportFormatting.formatDurationHHMM(seconds: 0) == "0m")
        #expect(ExportFormatting.formatDurationHHMM(seconds: 45 * 60) == "45m")
        #expect(ExportFormatting.formatDurationHHMM(seconds: 3600) == "1h 00m")
        #expect(ExportFormatting.formatDurationHHMM(seconds: 2 * 3600 + 5 * 60) == "2h 05m")
    }

    @Test("formatCompactZoneDuration formats hours, minutes, and sub-minute seconds")
    func formatCompactZoneDuration() {
        #expect(ExportFormatting.formatCompactZoneDuration(seconds: -5) == "0s")
        #expect(ExportFormatting.formatCompactZoneDuration(seconds: 42) == "42s")
        #expect(ExportFormatting.formatCompactZoneDuration(seconds: 12 * 60) == "12m")
        #expect(ExportFormatting.formatCompactZoneDuration(seconds: 2 * 3600 + 15 * 60) == "2h 15m")
    }

    @Test("formatDistance formats meters below 1 km and kilometers at or above 1 km")
    func formatDistance() {
        #expect(ExportFormatting.formatDistance(meters: 450.4) == "450 m")
        #expect(ExportFormatting.formatDistance(meters: 1000) == "1.00 km")
        #expect(ExportFormatting.formatDistance(meters: 8540) == "8.54 km")
    }

    @Test("kilobytesText calculates UTF-8 payload size in KB")
    func kilobytesText() {
        let payload = String(repeating: "a", count: 1536) // 1.5 KB
        #expect(ExportFormatting.kilobytesText(payload) == "1.5 KB")
    }
}
