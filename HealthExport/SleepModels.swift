//
//  SleepModels.swift
//  HealthExport
//
//  Created by Assistant on 01.07.2026.
//
//  Models and helpers for raw sleep samples.
//

import Foundation
import HealthKit

public nonisolated struct RawSleepSample: Identifiable, Sendable {
    public let id: String
    public let uuid: String
    public let startDate: Date
    public let endDate: Date
    public let durationSeconds: TimeInterval
    public let valueRaw: Int
    public let valueName: String
    public let sourceName: String
    public let sourceBundleIdentifier: String
    public let deviceName: String?
}

public nonisolated struct SleepSourceSummary: Identifiable, Sendable {
    public var id: String { "\(sourceBundleIdentifier)|\(sourceName)" }
    public let sourceName: String
    public let sourceBundleIdentifier: String
    public let sampleCount: Int
}

public nonisolated struct SleepDebugSummary: Sendable {
    public var sampleCount: Int
    public var earliestStartDate: Date?
    public var latestEndDate: Date?
    public var sources: [SleepSourceSummary]

    public init(sampleCount: Int = 0, earliestStartDate: Date? = nil, latestEndDate: Date? = nil, sources: [SleepSourceSummary] = []) {
        self.sampleCount = sampleCount
        self.earliestStartDate = earliestStartDate
        self.latestEndDate = latestEndDate
        self.sources = sources
    }
}

public nonisolated enum SleepValueNameMapper {
    /// Returns a human-readable name for a given raw HKCategoryValueSleepAnalysis value.
    public static func name(for rawValue: Int) -> String {
        guard let value = HKCategoryValueSleepAnalysis(rawValue: rawValue) else {
            return "unknown(\(rawValue))"
        }

        switch value {
        case .inBed: return "inBed"
        case .asleepUnspecified: return "asleepUnspecified"
        case .asleepCore: return "asleepCore"
        case .asleepDeep: return "asleepDeep"
        case .asleepREM: return "asleepREM"
        case .awake: return "awake"
        @unknown default:
            return "unknown(\(rawValue))"
        }
    }
}
