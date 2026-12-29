//
//  HealthKitManager.swift
//  HealthExport
//
//  Created by Assistant on 01.07.2026.
//
//  A tiny wrapper around HealthKit authorization for reading sleep data only.
//  This file contains no write permissions and uses only public HealthKit APIs.
//

import Foundation
import HealthKit
import Observation
import OSLog

/// Represents the current HealthKit authorization / availability state for sleep data.
@MainActor
@Observable
final class HealthKitManager {
    enum AuthorizationState: String {
        case notRequested
        case authorized
        case denied
        case unavailable
    }

    /// Single shared HealthKit store instance per Apple's recommendation (nil when unavailable on this device).
    static let sharedStore: HKHealthStore? = HKHealthStore.isHealthDataAvailable() ? HKHealthStore() : nil

    private static let sleepType = HKCategoryType(.sleepAnalysis)
    static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.podillya.HealthExport",
        category: "HealthKit"
    )

    let healthStore: HKHealthStore?

    /// Observable state reflected in the Sleep UI.
    var authorizationState: AuthorizationState = .notRequested
    /// On iOS 27+, populated when the user granted time-limited read access (e.g., "Past 30 Days and Future Data").
    /// Nil indicates either full history access, denied access, or an earlier OS version.
    var earliestAuthorizedSampleDate: Date? = nil
    var lastErrorMessage: String? = nil
    var lastError: Error? = nil

    /// Observable state reflected in the Workouts UI.
    var workoutAuthorizationState: AuthorizationState = .notRequested
    /// On iOS 27+, populated when the user granted time-limited read access for workouts.
    var workoutEarliestAuthorizedSampleDate: Date? = nil
    var workoutLastErrorMessage: String? = nil

    convenience init() {
        self.init(healthStore: Self.sharedStore)
    }

    init(healthStore: HKHealthStore?) {
        self.healthStore = healthStore
        // If Health data isn't available on this device (e.g., some iPad models or simulators), mark as unavailable.
        if healthStore == nil {
            authorizationState = .unavailable
            workoutAuthorizationState = .unavailable
        }
    }

    func hasRequiredUsageDescription() -> Bool {
        // HealthKit requires NSHealthShareUsageDescription to be present in the app target's Info.plist
        // when requesting READ access to Health data. If it's missing, calling requestAuthorization will crash.
        if let value = Bundle.main.object(forInfoDictionaryKey: "NSHealthShareUsageDescription") as? String {
            return value.isEmpty == false
        }
        return false
    }

    /// Checks whether the HealthKit authorization sheet has already been presented and refreshes iOS 27+ limited-history metadata.
    func refreshAuthorizationStatus() async {
        guard let healthStore else {
            authorizationState = .unavailable
            earliestAuthorizedSampleDate = nil
            return
        }

        do {
            let status = try await healthStore.statusForAuthorizationRequest(
                toShare: [],
                read: [Self.sleepType]
            )
            switch status {
            case .unnecessary:
                authorizationState = .authorized
                await refreshEarliestAuthorizedSampleDate()
            case .shouldRequest:
                if authorizationState != .denied {
                    authorizationState = .notRequested
                }
                earliestAuthorizedSampleDate = nil
            case .unknown:
                break
            @unknown default:
                break
            }
        } catch {
            Self.logger.debug("Unable to refresh HealthKit authorization status: \(Self.errorDetails(error), privacy: .public)")
        }
    }

    /// Requests read authorization for sleep analysis only.
    /// - Note: HealthKit hides whether read access was denied for privacy. On iOS 27+, tapping "Don't Allow"
    ///         on the history selection step throws `HKError.Code.errorAuthorizationDenied`, and selecting
    ///         "Past 30 Days and Future Data" can be detected via `earliestAuthorizedSampleDate(for:)`.
    func requestSleepReadAuthorization() async {
        // Preflight check to avoid crash if Info.plist is missing the required privacy key.
        guard hasRequiredUsageDescription() else {
            lastErrorMessage = "Missing NSHealthShareUsageDescription in Info.plist. Add: \"This app reads sleep data from Apple Health to export it for my personal Health OS.\""
            lastError = nil
            authorizationState = .denied
            Self.logger.error("Aborting authorization request: NSHealthShareUsageDescription missing in Info.plist")
            return
        }

        guard let healthStore else {
            lastErrorMessage = "Health data is unavailable on this device."
            lastError = nil
            authorizationState = .unavailable
            return
        }

        // We only request READ access to sleep analysis.
        let toRead: Set<HKObjectType> = [Self.sleepType]

        do {
            try await healthStore.requestAuthorization(toShare: [], read: toRead)
            authorizationState = .authorized
            lastError = nil
            lastErrorMessage = nil
            await refreshEarliestAuthorizedSampleDate()
        } catch {
            Self.logger.error("Authorization error: \(Self.errorDetails(error), privacy: .public)")
            lastError = error
            authorizationState = .denied
            earliestAuthorizedSampleDate = nil

            if (error as? HKError)?.code == .errorAuthorizationDenied {
                lastErrorMessage = "Health access was not granted. You can change this in the Health app > Apps > Health Export."
            } else {
                lastErrorMessage = error.localizedDescription
            }
        }
    }

    /// Loads raw sleep samples within the last `rangeDays` days and returns converted samples and a debug summary.
    /// - Parameter rangeDays: The number of days back from now to include.
    /// - Returns: A tuple of converted raw samples and a debug summary.
    func loadSleepSamples(rangeDays: Int) async -> ([RawSleepSample], SleepDebugSummary) {
        let days = max(0, rangeDays)
        Self.logger.info("Loading sleep samples for last \(days) day(s)")
        lastError = nil
        lastErrorMessage = nil

        guard let healthStore else {
            lastErrorMessage = "Health data is unavailable on this device."
            return ([], SleepDebugSummary())
        }

        let now = Date()
        let startDate = Calendar.current.date(byAdding: .day, value: -days, to: now)
            ?? now.addingTimeInterval(-Double(days) * 24 * 3600)
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: now, options: [])
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: Self.sleepType, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .forward)]
        )

        let hkSamples: [HKCategorySample]
        do {
            hkSamples = try await descriptor.result(for: healthStore)
        } catch {
            Self.logger.error("Sleep query error: \(Self.errorDetails(error), privacy: .public)")
            lastError = error
            lastErrorMessage = error.localizedDescription
            return ([], SleepDebugSummary())
        }

        await refreshEarliestAuthorizedSampleDate()
        Self.logger.info("Sleep query returned \(hkSamples.count) HKCategorySample items")

        let samples: [RawSleepSample] = hkSamples.map { sample in
            let valueRaw = sample.value
            let source = sample.sourceRevision.source
            let sourceName = source.name
            let sourceBundleId = source.bundleIdentifier
            let deviceName = sample.device?.name
            let duration = sample.endDate.timeIntervalSince(sample.startDate)
            let valueName = SleepValueNameMapper.name(for: valueRaw)
            return RawSleepSample(
                id: sample.uuid.uuidString,
                uuid: sample.uuid.uuidString,
                startDate: sample.startDate,
                endDate: sample.endDate,
                durationSeconds: duration,
                valueRaw: valueRaw,
                valueName: valueName,
                sourceName: sourceName,
                sourceBundleIdentifier: sourceBundleId,
                deviceName: deviceName
            )
        }

        // Build debug summary
        var summary = SleepDebugSummary()
        summary.sampleCount = samples.count
        summary.earliestStartDate = samples.first?.startDate
        summary.latestEndDate = samples.last?.endDate

        // Group by source (name + bundle id)
        var grouped: [String: (name: String, bundle: String, count: Int)] = [:]
        for sample in samples {
            let key = "\(sample.sourceBundleIdentifier)|\(sample.sourceName)"
            if var existing = grouped[key] {
                existing.count += 1
                grouped[key] = existing
            } else {
                grouped[key] = (name: sample.sourceName, bundle: sample.sourceBundleIdentifier, count: 1)
            }
        }
        summary.sources = grouped.values.map {
            SleepSourceSummary(sourceName: $0.name, sourceBundleIdentifier: $0.bundle, sampleCount: $0.count)
        }
        .sorted { lhs, rhs in
            if lhs.sampleCount == rhs.sampleCount { return lhs.sourceName < rhs.sourceName }
            return lhs.sampleCount > rhs.sampleCount
        }

        if summary.sources.isEmpty {
            Self.logger.debug("Sources found: none")
        } else {
            let sourcesDesc = summary.sources
                .map { "\($0.sourceName) (\($0.sourceBundleIdentifier)): \($0.sampleCount)" }
                .joined(separator: ", ")
            Self.logger.debug("Sources found: \(sourcesDesc, privacy: .private)")
        }

        return (samples, summary)
    }

    /// Queries the iOS 27+ limited-history authorization boundary for Sleep Analysis, if supported by the current SDK and OS.
    private func refreshEarliestAuthorizedSampleDate() async {
        #if compiler(>=6.4)
        guard let healthStore else {
            earliestAuthorizedSampleDate = nil
            return
        }
        if #available(iOS 27.0, *) {
            do {
                let earliestDates = try await healthStore.earliestAuthorizedSampleDate(for: [Self.sleepType])
                earliestAuthorizedSampleDate = earliestDates[Self.sleepType]
            } catch {
                Self.logger.debug("Unable to read earliestAuthorizedSampleDate: \(Self.errorDetails(error), privacy: .public)")
            }
        }
        #endif
    }

    /// Checks whether requesting read authorization for sleep analysis would present the Health permission sheet.
    static func sleepAuthorizationRequestStatus() async throws -> HKAuthorizationRequestStatus {
        guard let healthStore = sharedStore else {
            throw HealthExportShortcutError.healthKitUnavailable
        }
        return try await healthStore.statusForAuthorizationRequest(
            toShare: [],
            read: [sleepType]
        )
    }

    /// Returns true if the error indicates that the HealthKit database is inaccessible because the device is locked.
    nonisolated static func isProtectedDataError(_ error: Error) -> Bool {
        if let hkError = error as? HKError, hkError.code == .errorDatabaseInaccessible {
            return true
        }
        let nsError = error as NSError
        if nsError.domain == HKErrorDomain, nsError.code == HKError.Code.errorDatabaseInaccessible.rawValue {
            return true
        }
        let description = nsError.localizedDescription.lowercased()
        return description.contains("protected")
            || description.contains("locked")
            || description.contains("inaccessible")
            || description.contains("database")
    }

    nonisolated static func errorDetails(_ error: Error) -> String {
        let nsError = error as NSError
        return "domain=\(nsError.domain) code=\(nsError.code) description=\(nsError.localizedDescription)"
    }
}
