//
//  IntervalMergeTests.swift
//  HealthExportTests
//

import Foundation
import Testing
@testable import HealthExport

@Suite("IntervalMerge")
struct IntervalMergeTests {
    private let baseDate = Date(timeIntervalSince1970: 1_767_000_000)

    private func interval(_ startOffset: TimeInterval, _ endOffset: TimeInterval) -> DateInterval {
        DateInterval(
            start: baseDate.addingTimeInterval(startOffset),
            end: baseDate.addingTimeInterval(endOffset)
        )
    }

    @Test("Empty input returns empty array and zero total seconds")
    func emptyInput() {
        let merged = mergeIntervals([])
        #expect(merged.isEmpty)
        #expect(totalSeconds(merged) == 0)
    }

    @Test("Single interval is preserved verbatim")
    func singleInterval() {
        let single = interval(100, 460)
        let merged = mergeIntervals([single])
        #expect(merged == [single])
        #expect(totalSeconds(merged) == 360)
    }

    @Test("Unsorted disjoint intervals are sorted chronologically")
    func unsortedDisjointIntervals() {
        let late = interval(600, 900)
        let early = interval(0, 200)
        let middle = interval(300, 500)

        let merged = mergeIntervals([late, early, middle])
        #expect(merged == [early, middle, late])
        #expect(totalSeconds(merged) == 700)
    }

    @Test("Overlapping intervals merge into a single union interval")
    func overlappingIntervalsMerge() {
        let merged = mergeIntervals([
            interval(100, 400),
            interval(0, 250),
            interval(350, 500)
        ])

        #expect(merged == [interval(0, 500)])
        #expect(totalSeconds(merged) == 500)
    }

    @Test("Adjacent touching intervals merge seamlessly")
    func touchingIntervalsMerge() {
        let merged = mergeIntervals([
            interval(0, 300),
            interval(300, 600)
        ])

        #expect(merged == [interval(0, 600)])
        #expect(totalSeconds(merged) == 600)
    }

    @Test("Contained interval does not shrink outer interval")
    func containedIntervalPreservesOuterEnd() {
        let merged = mergeIntervals([
            interval(0, 1000),
            interval(200, 400),
            interval(300, 600)
        ])

        #expect(merged == [interval(0, 1000)])
        #expect(totalSeconds(merged) == 1000)
    }

    @Test("Mixed overlapping and disjoint intervals deduplicate accurately")
    func mixedIntervals() {
        let merged = mergeIntervals([
            interval(0, 1800),
            interval(900, 2400),
            interval(3600, 5400),
            interval(5400, 7200),
            interval(8000, 8600)
        ])

        #expect(merged == [
            interval(0, 2400),
            interval(3600, 7200),
            interval(8000, 8600)
        ])
        #expect(totalSeconds(merged) == 2400 + 3600 + 600)
    }
}
