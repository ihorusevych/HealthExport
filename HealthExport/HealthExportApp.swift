import AppIntents
import Foundation
import HealthKit
import OSLog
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

nonisolated struct ExportUnsentSleepToMakeIntent: AppIntent {
    static let title: LocalizedStringResource = "Export Weekly Sleep to Make"
    static let description = IntentDescription("Sends the latest 7 completed sleep nights to Make, excluding records already sent.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = await WeeklySleepExportService.run(trigger: .appIntent)
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

nonisolated struct HealthExportShortcuts: AppShortcutsProvider {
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

nonisolated struct WeeklySleepExportResult: Sendable {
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
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.podillya.HealthExport",
        category: "WeeklyExport"
    )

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
            logger.info("Skipped: export already in progress")
            return .busy
        }

        exportInProgress = true
        defer { exportInProgress = false }

        let protectedDataAvailable = isProtectedDataAvailable()
        logger.info("Weekly export started: \(trigger.rawValue, privacy: .public), protectedDataAvailable=\(protectedDataAvailable)")

        let webhookURL = HealthExportSettings.storedWebhookURL()
        guard WebhookClient.isValidWebhookURL(webhookURL) else {
            logger.warning("Missing or invalid webhook URL")
            return WeeklySleepExportResult(
                message: "Make webhook URL is not configured. Open Health Export and set the webhook URL.",
                didPost: false,
                recordsSent: 0
            )
        }

        do {
            let status = try await HealthKitManager.sleepAuthorizationRequestStatus()
            logger.info("HealthKit authorization state: \(statusLogValue(status), privacy: .public)")
            if status == .shouldRequest {
                return WeeklySleepExportResult(
                    message: "Health access is not authorized. Open Health Export and grant Health access.",
                    didPost: false,
                    recordsSent: 0
                )
            }
        } catch {
            logger.error("HealthKit authorization state error: \(HealthKitManager.errorDetails(error), privacy: .public)")
            return WeeklySleepExportResult(
                message: "Health access is not authorized. Open Health Export and grant Health access.",
                didPost: false,
                recordsSent: 0
            )
        }

        guard protectedDataAvailable else {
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

        logger.info("HealthKit query started")
        let (samples, _) = await healthKitManager.loadSleepSamples(rangeDays: queryRangeDays)
        if let error = healthKitManager.lastError {
            logger.error("HealthKit query failed: \(HealthKitManager.errorDetails(error), privacy: .public)")
            if HealthKitManager.isProtectedDataError(error) {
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
        logger.info("Completed nights found: \(completedNightCount)")

        do {
            let sentImportKeys = SentImportKeyStore.load()
            logger.info("Sent import keys count: \(sentImportKeys.count)")
            let filteredPayload = try WebhookPayloadProcessor.weeklyPayload(
                from: payload,
                sentImportKeys: sentImportKeys
            )
            logger.info("Unsent records found: \(filteredPayload.stats.unsent)")

            guard filteredPayload.stats.unsent > 0 else {
                clearPendingWeeklySleepExport()
                return WeeklySleepExportResult(
                    message: "No new sleep records to send.",
                    didPost: false,
                    recordsSent: 0
                )
            }

            let result = try await WebhookClient.postJSON(webhookURL: webhookURL, json: filteredPayload.json)
            logger.info("POST HTTP status: \(result.statusCode)")
            guard (200..<300).contains(result.statusCode) else {
                return WeeklySleepExportResult(
                    message: "POST failed. HTTP status: \(result.statusCode).",
                    didPost: false,
                    recordsSent: 0
                )
            }

            let updatedKeys = SentImportKeyStore.add(filteredPayload.stats.unsentImportKeys)
            logger.info("Updated sent import keys count: \(updatedKeys.count)")
            clearPendingWeeklySleepExport()
            return WeeklySleepExportResult(
                message: "Weekly sleep export sent. Records: \(filteredPayload.stats.unsent).",
                didPost: true,
                recordsSent: filteredPayload.stats.unsent
            )
        } catch {
            logger.error("Export error: \(error.localizedDescription, privacy: .public)")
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
        logger.info("Pending weekly export set: true")
    }

    private static func clearPendingWeeklySleepExport() {
        UserDefaults.standard.set(false, forKey: HealthExportSettings.pendingWeeklySleepExportKey)
        logger.info("Pending weekly export cleared")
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
}

nonisolated enum HealthExportShortcutError: LocalizedError {
    case healthKitUnavailable

    var errorDescription: String? {
        switch self {
        case .healthKitUnavailable:
            return "Health data is unavailable on this device."
        }
    }
}
