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
import Combine
import HealthKit

/// Represents the current HealthKit authorization / availability state for sleep data.
@MainActor
final class HealthKitManager: ObservableObject {
    enum AuthorizationState: String {
        case notRequested
        case authorized
        case denied
        case unavailable
    }

    /// Shared HealthKit store instance (nil when Health data is unavailable on this device).
    private let healthStore: HKHealthStore? = HKHealthStore.isHealthDataAvailable() ? HKHealthStore() : nil

    /// Published state to reflect in the UI.
    @Published var authorizationState: AuthorizationState = .notRequested
    @Published var lastErrorMessage: String? = nil
    @Published var lastError: Error? = nil

    init() {
        // If Health data isn't available on this device (e.g., some iPad models or simulators), mark as unavailable.
        if HKHealthStore.isHealthDataAvailable() == false {
            authorizationState = .unavailable
        }
    }

    private func hasRequiredUsageDescription() -> Bool {
        // HealthKit requires NSHealthShareUsageDescription to be present in the app target's Info.plist
        // when requesting READ access to Health data. If it's missing, calling requestAuthorization will crash.
        if let value = Bundle.main.object(forInfoDictionaryKey: "NSHealthShareUsageDescription") as? String {
            return value.isEmpty == false
        }
        return false
    }

    /// Requests read authorization for sleep analysis only.
    /// - Note: HealthKit does not expose a direct API to query the current "read" authorization state.
    ///         We update our state using the `success` flag from the authorization request.
    func requestSleepReadAuthorization() async {
        // Preflight check to avoid crash if Info.plist is missing the required privacy key.
        guard hasRequiredUsageDescription() else {
            lastErrorMessage = "Missing NSHealthShareUsageDescription in Info.plist. Add: \"This app reads sleep data from Apple Health to export it for my personal Health OS.\""
            lastError = nil
            authorizationState = .denied
            print("[HealthKit] Aborting authorization request: NSHealthShareUsageDescription missing in Info.plist")
            return
        }

        guard let healthStore else {
            lastErrorMessage = "Health data is unavailable on this device."
            lastError = nil
            authorizationState = .unavailable
            return
        }

        guard let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
            lastErrorMessage = "Sleep Analysis type is unavailable on this device/SDK."
            lastError = nil
            authorizationState = .unavailable
            return
        }

        // We only request READ access to sleep analysis.
        let toRead: Set<HKObjectType> = [sleepType]

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            healthStore.requestAuthorization(toShare: [], read: toRead) { [weak self] success, error in
                // Switch back to the main actor to update published state.
                Task { @MainActor in
                    if let error {
                        print("[HealthKit] Authorization error: \(error.localizedDescription)")
                        print("[HealthKit] Authorization error details: \(Self.errorDetails(error))")
                        self?.lastError = error
                        self?.lastErrorMessage = error.localizedDescription
                    }
                    if success {
                        self?.authorizationState = .authorized
                        self?.lastError = nil
                        self?.lastErrorMessage = nil
                    } else {
                        self?.authorizationState = .denied
                        self?.lastErrorMessage = "Health access was not granted. You can change this in the Health app > Data Access & Devices."
                    }
                    continuation.resume()
                }
            }
        }
    }
    
    /// Loads raw sleep samples within the last `rangeDays` days and returns converted samples and a debug summary.
    /// - Parameter rangeDays: The number of days back from now to include.
    /// - Returns: A tuple of converted raw samples and a debug summary.
    func loadSleepSamples(rangeDays: Int) async -> ([RawSleepSample], SleepDebugSummary) {
        let days = max(0, rangeDays)
        print("[HealthKit] Loading sleep samples for last \(days) day(s)")
        lastError = nil

        guard let healthStore else {
            lastErrorMessage = "Health data is unavailable on this device."
            return ([], SleepDebugSummary())
        }

        guard let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
            lastErrorMessage = "Sleep Analysis type is unavailable on this device/SDK."
            return ([], SleepDebugSummary())
        }

        let now = Date()
        let startDate = Calendar.current.date(byAdding: .day, value: -days, to: now) ?? now.addingTimeInterval(-Double(days) * 24 * 3600)
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: now, options: [])
        let sortDescriptors = [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]

        let hkSamples: [HKCategorySample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: sleepType,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: sortDescriptors
            ) { [weak self] _, results, error in
                if let error {
                    print("[HealthKit] Sleep query error: \(error.localizedDescription)")
                    print("[HealthKit] Sleep query error details: \(Self.errorDetails(error))")
                    Task { @MainActor in
                        self?.lastError = error
                        self?.lastErrorMessage = error.localizedDescription
                    }
                    continuation.resume(returning: [])
                    return
                }
                guard let results = results as? [HKCategorySample] else {
                    continuation.resume(returning: [])
                    return
                }
                continuation.resume(returning: results)
            }
            healthStore.execute(query)
        }

        print("[HealthKit] Sleep query returned \(hkSamples.count) HKCategorySample items")
        lastError = nil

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
        for s in samples {
            let key = s.sourceBundleIdentifier + "|" + s.sourceName
            if var existing = grouped[key] {
                existing.count += 1
                grouped[key] = existing
            } else {
                grouped[key] = (name: s.sourceName, bundle: s.sourceBundleIdentifier, count: 1)
            }
        }
        summary.sources = grouped.values.map { SleepSourceSummary(sourceName: $0.name, sourceBundleIdentifier: $0.bundle, sampleCount: $0.count) }
            .sorted { lhs, rhs in
                if lhs.sampleCount == rhs.sampleCount { return lhs.sourceName < rhs.sourceName }
                return lhs.sampleCount > rhs.sampleCount
            }

        if summary.sources.isEmpty {
            print("[HealthKit] Sources found: none")
        } else {
            let sourcesDesc = summary.sources.map { "\($0.sourceName) (\($0.sourceBundleIdentifier)): \($0.sampleCount)" }.joined(separator: ", ")
            print("[HealthKit] Sources found: \(sourcesDesc)")
        }

        return (samples, summary)
    }

    nonisolated static func errorDetails(_ error: Error) -> String {
        let nsError = error as NSError
        return "domain=\(nsError.domain) code=\(nsError.code) description=\(nsError.localizedDescription)"
    }
}
