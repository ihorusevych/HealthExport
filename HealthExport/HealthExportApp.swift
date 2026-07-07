import AppIntents
import Foundation
import HealthKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@main
struct HealthExportApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ExportUnsentSleepToMakeIntent: AppIntent {
    static var title: LocalizedStringResource = "Export Weekly Sleep to Make"
    static var description = IntentDescription("Sends the latest 7 completed sleep nights to Make, excluding records already sent.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = await WeeklySleepExportService.run(trigger: .appIntent)
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

struct HealthExportShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ExportUnsentSleepToMakeIntent(),
            phrases: [
                "Export weekly sleep with \(.applicationName)",
                "Export sleep with \(.applicationName)"
            ],
            shortTitle: "Weekly Sleep Export",
            systemImageName: "bed.double"
        )
    }
}

struct WeeklySleepExportResult {
    let message: String
    let didPost: Bool
    let recordsSent: Int

    static let busy = WeeklySleepExportResult(
        message: "Weekly sleep export is already running.",
        didPost: false,
        recordsSent: 0
    )
}

@MainActor
enum WeeklySleepExportService {
    enum Trigger: String {
        case appIntent
        case foregroundRetry
    }

    private static let queryRangeDays = 8
    private static var exportInProgress = false

    static var isExportInProgress: Bool {
        exportInProgress
    }

    static func beginManualExportIfPossible() -> Bool {
        guard exportInProgress == false else { return false }
        exportInProgress = true
        return true
    }

    static func endManualExport() {
        exportInProgress = false
    }

    static func runPendingIfNeeded() async -> WeeklySleepExportResult? {
        guard isPendingWeeklySleepExport else { return nil }
        return await run(trigger: .foregroundRetry)
    }

    static func run(trigger: Trigger) async -> WeeklySleepExportResult {
        guard exportInProgress == false else {
            print("[WeeklyExport] skipped: export already in progress")
            return .busy
        }

        exportInProgress = true
        defer { exportInProgress = false }

        print("[WeeklyExport] App Intent started: \(trigger.rawValue)")
        print("[WeeklyExport] protected data available: \(isProtectedDataAvailable())")

        let webhookURL = HealthExportSettings.storedWebhookURL()
        guard WebhookClient.isValidWebhookURL(webhookURL) else {
            print("[WeeklyExport] missing webhook URL")
            return WeeklySleepExportResult(
                message: "Make webhook URL is not configured. Open Health Export and set the webhook URL.",
                didPost: false,
                recordsSent: 0
            )
        }

        do {
            let status = try await healthAuthorizationRequestStatus()
            print("[WeeklyExport] HealthKit authorization state: \(statusLogValue(status))")
            if status == .shouldRequest {
                return WeeklySleepExportResult(
                    message: "Health access is not authorized. Open Health Export and grant Health access.",
                    didPost: false,
                    recordsSent: 0
                )
            }
        } catch {
            print("[WeeklyExport] HealthKit authorization state error: \(HealthKitManager.errorDetails(error))")
            return WeeklySleepExportResult(
                message: "Health access is not authorized. Open Health Export and grant Health access.",
                didPost: false,
                recordsSent: 0
            )
        }

        guard isProtectedDataAvailable() else {
            markPendingWeeklySleepExport()
            return WeeklySleepExportResult(
                message: "Apple Health data is locked. Unlock your iPhone to complete the weekly sleep export.",
                didPost: false,
                recordsSent: 0
            )
        }

        let healthKitManager = HealthKitManager()
        guard healthKitManager.authorizationState != .unavailable else {
            return WeeklySleepExportResult(
                message: "Health access is not authorized. Open Health Export and grant Health access.",
                didPost: false,
                recordsSent: 0
            )
        }

        print("[WeeklyExport] HealthKit query started")
        let (samples, _) = await healthKitManager.loadSleepSamples(rangeDays: queryRangeDays)
        if let error = healthKitManager.lastError {
            print("[WeeklyExport] HealthKit query failed: \(HealthKitManager.errorDetails(error))")
            if isProtectedDataError(error) {
                markPendingWeeklySleepExport()
                return WeeklySleepExportResult(
                    message: "Apple Health data is locked. Unlock your iPhone to complete the weekly sleep export.",
                    didPost: false,
                    recordsSent: 0
                )
            }
            return WeeklySleepExportResult(
                message: "HealthKit error: \(error.localizedDescription)",
                didPost: false,
                recordsSent: 0
            )
        }

        let payload = SleepExporter.makeWebhookJSON(
            samples: samples,
            rangeDays: queryRangeDays,
            timeZone: .current,
            includeRawSamples: false
        )
        let completedNightCount = WebhookPayloadProcessor.completedNightCount(in: payload)
        print("[WeeklyExport] completed nights found: \(completedNightCount)")

        do {
            let sentImportKeys = SentImportKeyStore.load()
            print("[WeeklyExport] sent import keys count: \(sentImportKeys.count)")
            let filteredPayload = try WebhookPayloadProcessor.weeklyPayload(
                from: payload,
                sentImportKeys: sentImportKeys
            )
            print("[WeeklyExport] unsent records found: \(filteredPayload.stats.unsent)")

            guard filteredPayload.stats.unsent > 0 else {
                clearPendingWeeklySleepExport()
                return WeeklySleepExportResult(
                    message: "No new sleep records to send.",
                    didPost: false,
                    recordsSent: 0
                )
            }

            let result = try await WebhookClient.postJSON(webhookURL: webhookURL, json: filteredPayload.json)
            print("[WeeklyExport] POST HTTP status: \(result.statusCode)")
            guard (200..<300).contains(result.statusCode) else {
                return WeeklySleepExportResult(
                    message: "POST failed. HTTP status: \(result.statusCode).",
                    didPost: false,
                    recordsSent: 0
                )
            }

            let updatedKeys = SentImportKeyStore.add(filteredPayload.stats.unsentImportKeys)
            print("[WeeklyExport] sent import keys count: \(updatedKeys.count)")
            clearPendingWeeklySleepExport()
            return WeeklySleepExportResult(
                message: "Weekly sleep export sent. Records: \(filteredPayload.stats.unsent).",
                didPost: true,
                recordsSent: filteredPayload.stats.unsent
            )
        } catch {
            print("[WeeklyExport] export error: \(error.localizedDescription)")
            return WeeklySleepExportResult(
                message: "POST failed. \(error.localizedDescription)",
                didPost: false,
                recordsSent: 0
            )
        }
    }

    private static var isPendingWeeklySleepExport: Bool {
        UserDefaults.standard.bool(forKey: HealthExportSettings.pendingWeeklySleepExportKey)
    }

    private static func markPendingWeeklySleepExport() {
        UserDefaults.standard.set(true, forKey: HealthExportSettings.pendingWeeklySleepExportKey)
        print("[WeeklyExport] pending weekly export set: true")
    }

    private static func clearPendingWeeklySleepExport() {
        UserDefaults.standard.set(false, forKey: HealthExportSettings.pendingWeeklySleepExportKey)
        print("[WeeklyExport] pending weekly export cleared")
    }

    private static func healthAuthorizationRequestStatus() async throws -> HKAuthorizationRequestStatus {
        guard HKHealthStore.isHealthDataAvailable() else {
            throw HealthExportShortcutError.healthKitUnavailable
        }
        guard let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
            throw HealthExportShortcutError.healthKit("Sleep Analysis type is unavailable.")
        }

        let status = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<HKAuthorizationRequestStatus, Error>) in
            HKHealthStore().getRequestStatusForAuthorization(toShare: [], read: [sleepType]) { status, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: status)
                }
            }
        }

        return status
    }

    private static func statusLogValue(_ status: HKAuthorizationRequestStatus) -> String {
        switch status {
        case .unknown:
            return "unknown"
        case .shouldRequest:
            return "shouldRequest"
        case .unnecessary:
            return "unnecessary"
        @unknown default:
            return "unknown(\(status.rawValue))"
        }
    }

    private static func isProtectedDataAvailable() -> Bool {
        #if canImport(UIKit)
        return UIApplication.shared.isProtectedDataAvailable
        #else
        return true
        #endif
    }

    private static func isProtectedDataError(_ error: Error) -> Bool {
        let nsError = error as NSError
        let description = nsError.localizedDescription.lowercased()
        return description.contains("protected")
            || description.contains("locked")
            || description.contains("inaccessible")
            || description.contains("database")
    }
}

enum HealthExportShortcutError: LocalizedError {
    case missingWebhookURL
    case healthKitUnavailable
    case healthPermissionMissing
    case noSleepSamplesOrPermission
    case healthKit(String)
    case webhookStatus(Int)

    var errorDescription: String? {
        switch self {
        case .missingWebhookURL:
            return "Enter a valid Make webhook URL in Health Export first."
        case .healthKitUnavailable:
            return "Health data is unavailable on this device."
        case .healthPermissionMissing:
            return "Health access has not been granted. Open Health Export and request Health access first."
        case .noSleepSamplesOrPermission:
            return "No sleep samples were loaded. Open Health Export and confirm Health access is authorized."
        case .healthKit(let message):
            return message
        case .webhookStatus(let statusCode):
            return "Make webhook returned HTTP \(statusCode). No import keys were marked as sent."
        }
    }
}
