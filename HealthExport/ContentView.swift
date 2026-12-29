//
//  ContentView.swift
//  HealthExport
//
//  Created by Ihor Usevych on 01.07.2026.
//

import Combine
import CoreTransferable
import Foundation
import OSLog
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// Root navigation hosting the Sleep and Workouts export workflows in a native TabView.
struct ContentView: View {
    var body: some View {
        TabView {
            Tab("Sleep", systemImage: "moon.stars.fill") {
                SleepExportView()
            }

            Tab("Workouts", systemImage: "figure.run") {
                WorkoutsView()
            }
        }
    }
}

/// UI for requesting HealthKit access to sleep data, inspecting sleep nights, and exporting to Make.com or JSON files.
struct SleepExportView: View {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.podillya.HealthExport",
        category: "Webhook"
    )

    @Environment(\.scenePhase) private var scenePhase
    @State private var healthKitManager = HealthKitManager()
    @State private var selectedRangeDays: Int = 7
    @State private var debugSummary = SleepDebugSummary()
    @State private var isLoading = false
    @State private var samples: [RawSleepSample] = []
    @State private var jsonPreview: String = ""
    @State private var compactWebhookPayload: String = ""
    @State private var fullWebhookPayload: String = ""
    @State private var latestNightSummary: SleepExporter.LatestNightSummary?
    @State private var recordStats: WebhookRecordStats = .empty
    @State private var notionWebhookRawCharacterCount: Int?
    @AppStorage(HealthExportSettings.makeWebhookURLKey) private var makeWebhookURL: String = HealthExportSettings.defaultMakeWebhookURL
    @AppStorage("includeRawSamplesInWebhookPayload") private var includeRawSamplesInWebhookPayload = false
    @AppStorage(HealthExportSettings.respectSentImportGuardKey) private var respectSentImportGuard = true
    @AppStorage(HealthExportSettings.sentImportKeysKey) private var sentImportKeysStorage = ""
    @State private var isPostingWebhook = false
    @State private var webhookResultMessage: String?
    @State private var webhookResultIsError = false
    @State private var fileExportResultMessage: String?
    @State private var fileExportResultIsError = false
    @State private var isExportingJSONFile = false
    @State private var showResetSentHistoryConfirmation = false
    @State private var isSourceDetailsExpanded = false
    @State private var isAdvancedWebhookExpanded = false
    @State private var isJSONPreviewExpanded = false
    @State private var isWebhookPreviewExpanded = false
    @State private var isSetupChecklistExpanded = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    statusPanel
                    latestNightPanel
                    webhookPanel
                    debugPanel
                    setupPanel
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Sleep Export")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                await healthKitManager.refreshAuthorizationStatus()
            }
            .alert("Health Access", isPresented: Binding(get: { healthKitManager.lastErrorMessage != nil }, set: { newValue in
                if newValue == false { healthKitManager.lastErrorMessage = nil }
            })) {
                Button("OK", role: .cancel) { healthKitManager.lastErrorMessage = nil }
            } message: {
                Text(healthKitManager.lastErrorMessage ?? "")
            }
            .confirmationDialog("Reset sent import history?", isPresented: $showResetSentHistoryConfirmation, titleVisibility: .visible) {
                Button("Reset sent import history", role: .destructive) {
                    sentImportKeysStorage = ""
                    webhookResultIsError = false
                    webhookResultMessage = "Sent import history reset."
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("This clears the local list of import_keys that have already been sent.")
            }
            .fileExporter(
                isPresented: $isExportingJSONFile,
                item: jsonPreview.isEmpty ? nil : JSONExportFile(text: jsonPreview),
                contentTypes: [.json],
                defaultFilename: jsonExportFilename,
                onCompletion: { result in
                    switch result {
                    case .success(let url):
                        fileExportResultIsError = false
                        fileExportResultMessage = "Saved: \(url.lastPathComponent)"
                    case .failure(let error):
                        fileExportResultIsError = true
                        fileExportResultMessage = "Save failed: \(error.localizedDescription)"
                    }
                }
            )
            .onChange(of: includeRawSamplesInWebhookPayload) { _, _ in
                refreshWebhookMetrics()
            }
            .onChange(of: sentImportKeysStorage) { _, _ in
                refreshWebhookMetrics()
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    Task {
                        await healthKitManager.refreshAuthorizationStatus()
                        await runPendingWeeklyExportIfNeeded()
                    }
                }
            }
            #if canImport(UIKit)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                Task<Void, Never> { await runPendingWeeklyExportIfNeeded() }
            }
            #endif
        }
    }

    private var statusPanel: some View {
        ExportPanelCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Health Access")
                            .font(.headline)
                        StatusBadge(
                            state: healthKitManager.authorizationState,
                            accessibilityID: "authorizationStatusText"
                        )
                    }

                    Spacer()

                    if isLoading {
                        ProgressView()
                    }
                }

                if let earliestDate = healthKitManager.earliestAuthorizedSampleDate {
                    Label(
                        "Limited Health history from \(earliestDate.formatted(date: .abbreviated, time: .omitted)). Change in Health > Apps > Health Export for full history.",
                        systemImage: "clock.badge.exclamationmark"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }

                Picker("Range", selection: $selectedRangeDays) {
                    Text("1 day").tag(1)
                    Text("7 days").tag(7)
                    Text("14 days").tag(14)
                    Text("30 days").tag(30)
                }
                .pickerStyle(.segmented)

                loadSleepButton
            }
        }
    }

    private var latestNightPanel: some View {
        ExportPanelCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Latest Night", systemImage: "moon.zzz", tint: .indigo)

                if let latestNightSummary {
                    Text(latestNightSummary.sleepDay)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: ExportFormatting.twoColumnMetricGrid, spacing: 8) {
                        MetricTile(
                            title: "Deduped sleep",
                            value: latestNightSummary.dedupedSleepDuration,
                            systemImage: "checkmark.circle",
                            iconTint: .indigo
                        )
                        MetricTile(
                            title: "Raw sleep",
                            value: latestNightSummary.rawSleepDuration,
                            systemImage: "waveform.path.ecg",
                            iconTint: .indigo
                        )
                        MetricTile(
                            title: "Awake",
                            value: latestNightSummary.awakeDuration,
                            systemImage: "eye",
                            iconTint: .indigo
                        )
                        MetricTile(
                            title: "Efficiency",
                            value: String(format: "%.1f%%", latestNightSummary.sleepEfficiencyPercent),
                            systemImage: "speedometer",
                            iconTint: .indigo
                        )
                    }

                    if latestNightSummary.diagnosticsFlags.isEmpty == false {
                        Text(latestNightSummary.diagnosticsFlags.joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                    }
                } else {
                    emptyState("No sleep data loaded")
                }

                Divider()

                DisclosureGroup(isExpanded: $isSourceDetailsExpanded) {
                    VStack(alignment: .leading, spacing: 8) {
                        SummaryRow(title: "Sample count", value: "\(debugSummary.sampleCount)")
                        SummaryRow(title: "Earliest start", value: debugSummary.earliestStartDate?.formatted(date: .abbreviated, time: .shortened) ?? "-")
                        SummaryRow(title: "Latest end", value: debugSummary.latestEndDate?.formatted(date: .abbreviated, time: .shortened) ?? "-")

                        if debugSummary.sources.isEmpty {
                            Text("No sources")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(debugSummary.sources) { src in
                                HStack(alignment: .firstTextBaseline) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(src.sourceName)
                                            .font(.subheadline)
                                        Text(src.sourceBundleIdentifier)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text("\(src.sampleCount)")
                                        .font(.subheadline.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    Label("Source details", systemImage: "list.bullet.rectangle")
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    private var webhookPanel: some View {
        ExportPanelCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    SectionHeader(title: "Export", systemImage: "square.and.arrow.up", tint: .indigo)
                    Spacer()
                    Button {
                        regenerateJSON()
                    } label: {
                        Label("Generate", systemImage: "doc.badge.gearshape")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        exportJSONToFile()
                    } label: {
                        Label("Save", systemImage: "folder.badge.plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(jsonPreview.isEmpty)

                    Button {
                        copyJSONToClipboard()
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(jsonPreview.isEmpty)
                }

                LazyVGrid(columns: ExportFormatting.twoColumnMetricGrid, spacing: 8) {
                    MetricTile(title: "Generated", value: "\(recordStats.generated)", systemImage: "tray.full", iconTint: .indigo)
                    MetricTile(title: "Unsent", value: "\(recordStats.unsent)", systemImage: "paperplane", iconTint: .indigo)
                    MetricTile(title: "Skipped", value: "\(respectSentImportGuard ? recordStats.skipped : 0)", systemImage: "checkmark.seal", iconTint: .indigo)
                    MetricTile(title: "Payload", value: webhookPayloadSizeKilobytesText, systemImage: "shippingbox", iconTint: .indigo)
                }

                Text(webhookPayloadLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextField("Make webhook URL", text: $makeWebhookURL)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .textContentType(.URL)

                Toggle("Respect sent/imported guard", isOn: $respectSentImportGuard)
                    .toggleStyle(.switch)
                    .tint(.indigo)

                Button {
                    Task { await postJSONToWebhook() }
                } label: {
                    HStack {
                        if isPostingWebhook {
                            ProgressView()
                        } else {
                            Image(systemName: "paperplane.fill")
                        }
                        Text(isPostingWebhook ? "Posting..." : "POST JSON to Webhook")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.indigo)
                .disabled(canPostJSONToWebhook == false)

                if let webhookResultMessage {
                    FeedbackBanner(message: webhookResultMessage, isError: webhookResultIsError)
                }

                if let fileExportResultMessage {
                    FeedbackBanner(message: fileExportResultMessage, isError: fileExportResultIsError)
                }

                Divider()

                DisclosureGroup(isExpanded: $isAdvancedWebhookExpanded) {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Include raw samples in webhook payload", isOn: $includeRawSamplesInWebhookPayload)
                            .toggleStyle(.switch)
                            .tint(.indigo)

                        SummaryRow(title: "JSON preview size", value: ExportFormatting.byteCountText(jsonPreview))
                        SummaryRow(title: "Webhook payload size", value: webhookPayloadSizeKilobytesText)
                        SummaryRow(title: "Notion Webhook Raw size", value: notionWebhookRawSizeValueText)

                        Button("Reset sent import history", role: .destructive) {
                            showResetSentHistoryConfirmation = true
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.top, 8)
                } label: {
                    Label("Advanced webhook options", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    private var debugPanel: some View {
        ExportPanelCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Debug Previews", systemImage: "curlybraces", tint: .indigo)

                DisclosureGroup(isExpanded: $isJSONPreviewExpanded) {
                    JSONPreviewBox(text: jsonPreview.isEmpty ? "(No JSON yet)" : jsonPreview)
                        .padding(.top, 8)
                } label: {
                    Label("Full JSON Preview", systemImage: "doc.text.magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                }

                DisclosureGroup(isExpanded: $isWebhookPreviewExpanded) {
                    JSONPreviewBox(text: webhookPayloadJSON.isEmpty ? "(No webhook payload yet)" : webhookPayloadJSON)
                        .padding(.top, 8)
                } label: {
                    Label("Webhook Payload Preview", systemImage: "network")
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    private var setupPanel: some View {
        ExportPanelCard {
            DisclosureGroup(isExpanded: $isSetupChecklistExpanded) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("- In Signing & Capabilities, add the HealthKit capability.")
                    Text("- In Info.plist, set NSHealthShareUsageDescription = \"This app reads sleep, workout, heart rate, and fitness data from Apple Health to export it for my personal Health OS.\"")
                    Text("- NSHealthUpdateUsageDescription is not required because the app does not write health data.")
                    Text("- On iOS 27+, Health asks whether to share the Past 30 Days or All Recorded Data. Choose All Recorded Data if you want full history.")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.top, 8)
            } label: {
                Label("Setup Checklist", systemImage: "checklist")
                    .font(.subheadline.weight(.semibold))
            }
        }
    }

    private var loadSleepButton: some View {
        Button {
            Task { await loadSleepData() }
        } label: {
            Label(isLoading ? "Loading Sleep Data" : "Load Sleep Data", systemImage: "arrow.down.heart")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(.indigo)
        .disabled(healthKitManager.authorizationState == .unavailable || isLoading)
    }

    // MARK: - Helpers

    private func emptyState(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var canPostJSONToWebhook: Bool {
        isPostingWebhook == false
    }

    private var webhookPayloadJSON: String {
        includeRawSamplesInWebhookPayload ? fullWebhookPayload : compactWebhookPayload
    }

    private var webhookPayloadLabel: String {
        includeRawSamplesInWebhookPayload ? "Webhook payload: Full debug JSON" : "Webhook payload: Summary only"
    }

    private var notionWebhookRawSizeValueText: String {
        guard let characterCount = notionWebhookRawCharacterCount else {
            return "—"
        }
        return "\(characterCount) chars"
    }

    private var webhookPayloadSizeKilobytesText: String {
        ExportFormatting.kilobytesText(webhookPayloadJSON)
    }

    private var sentImportKeys: Set<String> {
        SentImportKeyStore.keys(from: sentImportKeysStorage)
    }

    private var jsonExportFilename: String {
        let day = latestNightSummary?.sleepDay ?? ExportFormatting.currentFileDateString()
        return "health-export-\(day).json"
    }

    private func loadSleepData() async {
        guard isLoading == false else { return }

        isLoading = true
        defer { isLoading = false }

        if healthKitManager.authorizationState != .authorized {
            await healthKitManager.requestSleepReadAuthorization()
            guard healthKitManager.authorizationState == .authorized else {
                return
            }
        }

        let (loadedSamples, summary) = await healthKitManager.loadSleepSamples(rangeDays: selectedRangeDays)
        samples = loadedSamples
        debugSummary = summary

        if loadedSamples.isEmpty, healthKitManager.lastErrorMessage == nil {
            healthKitManager.lastErrorMessage = "No sleep samples found in the selected range."
        }

        regenerateJSON()
    }

    private func regenerateJSON() {
        jsonPreview = SleepExporter.makeJSON(samples: samples, rangeDays: selectedRangeDays, timeZone: .current)
        compactWebhookPayload = SleepExporter.makeWebhookJSON(
            samples: samples,
            rangeDays: selectedRangeDays,
            timeZone: .current,
            includeRawSamples: false
        )
        fullWebhookPayload = SleepExporter.makeWebhookJSON(
            samples: samples,
            rangeDays: selectedRangeDays,
            timeZone: .current,
            includeRawSamples: true
        )
        latestNightSummary = SleepExporter.latestNightSummary(samples: samples, timeZone: .current)
        refreshWebhookMetrics()
        webhookResultMessage = nil
        webhookResultIsError = false
        fileExportResultMessage = nil
        fileExportResultIsError = false
    }

    private func refreshWebhookMetrics() {
        let payload = webhookPayloadJSON
        recordStats = WebhookPayloadProcessor.recordStats(in: payload, sentImportKeys: sentImportKeys)
        notionWebhookRawCharacterCount = Self.extractNotionWebhookRawCharacterCount(from: payload)
    }

    private func exportJSONToFile() {
        guard jsonPreview.isEmpty == false else {
            fileExportResultIsError = true
            fileExportResultMessage = "Generate JSON first."
            return
        }

        fileExportResultMessage = nil
        fileExportResultIsError = false
        isExportingJSONFile = true
    }

    private func copyJSONToClipboard() {
        guard jsonPreview.isEmpty == false else { return }
        #if canImport(UIKit)
        UIPasteboard.general.string = jsonPreview
        fileExportResultIsError = false
        fileExportResultMessage = "Copied JSON to clipboard."
        #endif
    }

    private func postJSONToWebhook() async {
        guard canPostJSONToWebhook else { return }
        let payload = webhookPayloadJSON
        guard payload.isEmpty == false else {
            webhookResultIsError = true
            webhookResultMessage = "Generate JSON first."
            return
        }

        guard WebhookClient.isValidWebhookURL(makeWebhookURL) else {
            webhookResultIsError = true
            webhookResultMessage = "Enter a valid webhook URL."
            return
        }

        guard WeeklySleepExportService.beginManualExportIfPossible() else {
            webhookResultIsError = true
            webhookResultMessage = "Weekly sleep export is already running."
            return
        }
        defer { WeeklySleepExportService.endManualExport() }

        let payloadToPost: String
        let importKeysToMarkSent: [String]

        do {
            if respectSentImportGuard {
                let filteredPayload = try WebhookPayloadProcessor.filteredPayload(from: payload, sentImportKeys: sentImportKeys)
                guard filteredPayload.stats.unsent > 0 else {
                    webhookResultIsError = false
                    webhookResultMessage = "No unsent Notion records to post."
                    return
                }
                payloadToPost = filteredPayload.json
                importKeysToMarkSent = filteredPayload.stats.unsentImportKeys
            } else {
                payloadToPost = payload
                importKeysToMarkSent = WebhookPayloadProcessor.importKeys(in: payload)
            }
        } catch {
            webhookResultIsError = true
            webhookResultMessage = "Error: \(error.localizedDescription)"
            return
        }

        isPostingWebhook = true
        webhookResultMessage = nil
        webhookResultIsError = false
        defer { isPostingWebhook = false }

        do {
            let payloadMode = includeRawSamplesInWebhookPayload ? "full_debug_json" : "summary_only"
            Self.logger.info("Posting webhook mode=\(payloadMode, privacy: .public) guard=\(respectSentImportGuard) generated=\(recordStats.generated) posting=\(importKeysToMarkSent.count) bytes=\(payloadToPost.utf8.count)")

            let result = try await WebhookClient.postJSON(webhookURL: makeWebhookURL, json: payloadToPost)
            Self.logger.info("Webhook response status=\(result.statusCode)")

            webhookResultIsError = (200..<300).contains(result.statusCode) == false
            let statusPrefix = webhookResultIsError ? "HTTP \(result.statusCode)" : "Success: HTTP \(result.statusCode)"
            if webhookResultIsError == false {
                let updatedKeys = SentImportKeyStore.add(importKeysToMarkSent)
                sentImportKeysStorage = SentImportKeyStore.encoded(updatedKeys)
            }
            if result.responseBody.isEmpty {
                webhookResultMessage = statusPrefix
            } else {
                let responsePreview = String(result.responseBody.prefix(300))
                webhookResultMessage = "\(statusPrefix) - \(responsePreview)"
            }
        } catch {
            webhookResultIsError = true
            webhookResultMessage = "Error: \(error.localizedDescription)"
            Self.logger.error("Webhook POST error: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func runPendingWeeklyExportIfNeeded() async {
        guard let result = await WeeklySleepExportService.runPendingIfNeeded() else {
            return
        }

        webhookResultMessage = result.message
        webhookResultIsError = result.message.hasPrefix("POST failed")
            || result.message.hasPrefix("Health")
            || result.message.hasPrefix("Make webhook")
            || result.message.hasPrefix("Apple Health data is locked")
    }

    private static func extractNotionWebhookRawCharacterCount(from json: String) -> Int? {
        guard
            let data = json.data(using: .utf8),
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }

        if
            let notionRecords = root["notion_records"] as? [[String: Any]],
            notionRecords.isEmpty == false
        {
            let counts = notionRecords.compactMap { ($0["webhook_raw"] as? String)?.count }
            return counts.max()
        }

        guard
            let notionPayload = root["notion_payload"] as? [String: Any],
            let webhookRaw = notionPayload["webhook_raw"] as? String
        else {
            return nil
        }
        return webhookRaw.count
    }
}

#Preview {
    ContentView()
}
