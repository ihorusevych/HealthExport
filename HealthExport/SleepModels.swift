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

public struct RawSleepSample: Identifiable {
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

public struct SleepSourceSummary {
    public let sourceName: String
    public let sourceBundleIdentifier: String
    public let sampleCount: Int
}

public struct SleepDebugSummary {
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

public enum SleepValueNameMapper {
    /// Returns a human-readable name for a given raw HKCategoryValueSleepAnalysis value.
    public static func name(for rawValue: Int) -> String {
        if #available(iOS 16.0, watchOS 9.0, *) {
            if let v = HKCategoryValueSleepAnalysis(rawValue: rawValue) {
                switch v {
                case .inBed: return "inBed"
                case .asleep: return "asleep"
                case .asleepUnspecified: return "asleepUnspecified"
                case .asleepCore: return "asleepCore"
                case .asleepDeep: return "asleepDeep"
                case .asleepREM: return "asleepREM"
                case .awake: return "awake"
                @unknown default:
                    return "unknown(\(rawValue))"
                }
            } else {
                return "unknown(\(rawValue))"
            }
        } else {
            // Fallback for older OS versions with fewer cases
            switch rawValue {
            case 0: return "inBed"
            case 1: return "asleep"
            case 2: return "awake"
            default: return "unknown(\(rawValue))"
            }
        }
    }
}
