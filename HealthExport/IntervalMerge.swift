//
//  IntervalMerge.swift
//  HealthExport
//
//  Created by Assistant on 01.07.2026.
//

import Foundation

nonisolated func mergeIntervals(_ intervals: [DateInterval]) -> [DateInterval] {
    guard intervals.isEmpty == false else { return [] }

    let sorted = intervals.sorted { lhs, rhs in
        if lhs.start == rhs.start { return lhs.end < rhs.end }
        return lhs.start < rhs.start
    }

    var merged: [DateInterval] = []
    merged.reserveCapacity(sorted.count)
    for interval in sorted {
        guard let last = merged.last else {
            merged.append(interval)
            continue
        }

        if interval.start <= last.end {
            let mergedEnd = max(last.end, interval.end)
            merged[merged.count - 1] = DateInterval(start: last.start, end: mergedEnd)
        } else {
            merged.append(interval)
        }
    }

    return merged
}

nonisolated func totalSeconds(_ intervals: [DateInterval]) -> TimeInterval {
    intervals.reduce(0) { total, interval in
        total + interval.duration
    }
}
