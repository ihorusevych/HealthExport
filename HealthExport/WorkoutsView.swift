//
//  WorkoutsView.swift
//  HealthExport
//
//  SwiftUI interface for loading workouts, inspecting cardio & VO2 max metrics,
//  and exporting deterministic JSON via iOS Files or clipboard.
//

import CoreTransferable
import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

struct WorkoutsView: View {
    private enum RangePreset: String, CaseIterable, Identifiable {
        case days7 = "7d"
        case days14 = "14d"
        case days30 = "30d"
        case days90 = "90d"
        case custom = "Custom"

        var id: String { rawValue }
    }

    @Environment(\.scenePhase) private var scenePhase
    @State private var healthKitManager = HealthKitManager()
    @State private var selectedPreset: RangePreset = .days30
    @State private var customDays: Int = 60
    @State private var includeTimeSeries = true
    @State private var includeVO2Max = true
    @State private var includeRoutePoints = false
    @State private var loadedWithRoutePoints = false
    @State private var isLoading = false
    @State private var loadedBundle: WorkoutLoadBundle?
    @State private var uiSummary: WorkoutUISummary = .empty
    @State private var jsonPreview: String = ""
    @State private var isExportingJSONFile = false
    @State private var exportResultMessage: String?
    @State private var exportResultIsError = false
    @State private var isWorkoutsListExpanded = false
    @State private var isSourceDetailsExpanded = false
    @State private var isExportOptionsExpanded = false
    @State private var isJSONPreviewExpanded = false

    private var effectiveRangeDays: Int {
        switch selectedPreset {
        case .days7: return 7
        case .days14: return 14
        case .days30: return 30
        case .days90: return 90
        case .custom: return max(1, min(365, customDays))
        }
    }

    private var jsonExportFilename: String {
        "health-workouts-\(ExportFormatting.currentFileDateString())-\(effectiveRangeDays)d.json"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    accessAndRangeCard
                    summaryCard
                    exportCard
                    previewCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Workout Export")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                await healthKitManager.refreshWorkoutAuthorizationStatus()
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    Task {
                        await healthKitManager.refreshWorkoutAuthorizationStatus()
                    }
                }
            }
            .onChange(of: includeTimeSeries) { _, _ in
                regenerateJSONIfLoaded()
            }
            .onChange(of: includeVO2Max) { _, _ in
                regenerateJSONIfLoaded()
            }
            .onChange(of: includeRoutePoints) { _, newValue in
                if newValue, loadedBundle != nil, loadedWithRoutePoints == false {
                    Task { await loadWorkoutData() }
                } else {
                    regenerateJSONIfLoaded()
                }
            }
            .alert(
                "Health Access",
                isPresented: Binding(
                    get: { healthKitManager.workoutLastErrorMessage != nil },
                    set: { isPresented in
                        if isPresented == false {
                            healthKitManager.workoutLastErrorMessage = nil
                        }
                    }
                )
            ) {
                Button("OK", role: .cancel) {
                    healthKitManager.workoutLastErrorMessage = nil
                }
            } message: {
                Text(healthKitManager.workoutLastErrorMessage ?? "")
            }
            .fileExporter(
                isPresented: $isExportingJSONFile,
                item: jsonPreview.isEmpty ? nil : JSONExportFile(text: jsonPreview),
                contentTypes: [.json],
                defaultFilename: jsonExportFilename,
                onCompletion: { result in
                    switch result {
                    case .success(let url):
                        exportResultIsError = false
                        exportResultMessage = "Saved: \(url.lastPathComponent)"
                    case .failure(let error):
                        exportResultIsError = true
                        exportResultMessage = "Save failed: \(error.localizedDescription)"
                    }
                }
            )
        }
    }

    // MARK: - 1. Health Access & Range Card

    private var accessAndRangeCard: some View {
        ExportPanelCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Health Access")
                            .font(.headline)
                        StatusBadge(
                            state: healthKitManager.workoutAuthorizationState,
                            accessibilityID: "workoutAuthorizationStatusText"
                        )
                    }

                    Spacer()

                    if isLoading {
                        ProgressView()
                    }
                }

                if let earliestDate = healthKitManager.workoutEarliestAuthorizedSampleDate {
                    Label(
                        "Limited Health history from \(earliestDate.formatted(date: .abbreviated, time: .omitted)). Change in Health > Apps > Health Export for full history.",
                        systemImage: "clock.badge.exclamationmark"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }

                Picker("Range", selection: $selectedPreset) {
                    ForEach(RangePreset.allCases) { preset in
                        Text(preset.rawValue).tag(preset)
                    }
                }
                .pickerStyle(.segmented)

                if selectedPreset == .custom {
                    Stepper(value: $customDays, in: 1...365) {
                        HStack {
                            Text("Last")
                            Text("\(customDays)")
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(.orange)
                            Text(customDays == 1 ? "day" : "days")
                        }
                        .font(.subheadline)
                    }
                    .padding(.horizontal, 4)
                }

                Button {
                    Task { await loadWorkoutData() }
                } label: {
                    Label(
                        isLoading ? "Loading Workouts..." : "Load Workouts",
                        systemImage: "figure.run"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.orange)
                .disabled(healthKitManager.workoutAuthorizationState == .unavailable || isLoading)
            }
        }
    }

    // MARK: - 2. Cardio & VO2 Max Summary Card

    private var summaryCard: some View {
        ExportPanelCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(
                    title: "Cardio & VO2 Max Summary",
                    systemImage: "heart.text.square.fill",
                    tint: .orange
                )

                LazyVGrid(columns: ExportFormatting.twoColumnMetricGrid, spacing: 8) {
                    MetricTile(
                        title: "Workouts",
                        value: loadedBundle == nil ? "—" : "\(uiSummary.workoutCount)",
                        systemImage: "flame.fill",
                        iconTint: .orange
                    )
                    MetricTile(
                        title: "Cardio Time",
                        value: loadedBundle == nil ? "—" : ExportFormatting.formatDurationHHMM(seconds: uiSummary.totalDurationSeconds),
                        systemImage: "clock.fill",
                        iconTint: .orange
                    )
                    MetricTile(
                        title: "Latest VO2 Max",
                        value: vo2MaxTileValue,
                        systemImage: "lungs.fill",
                        iconTint: .orange
                    )
                    MetricTile(
                        title: "Zone 2 / Z4–5",
                        value: zoneSplitTileValue,
                        systemImage: "waveform.path.ecg",
                        iconTint: .orange
                    )
                }

                if uiSummary.zoneTotals.totalSeconds > 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Heart Rate Zone Distribution")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        HeartRateZoneBar(totals: uiSummary.zoneTotals)

                        Text(zoneLegendText(uiSummary.zoneTotals))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }

                if loadedBundle == nil {
                    Text("Load workouts to inspect cardio totals, heart rate zones, and VO2 max context.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else if uiSummary.items.isEmpty {
                    Text("No workouts found in the last \(effectiveRangeDays) days.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else {
                    Divider()

                    DisclosureGroup(isExpanded: $isWorkoutsListExpanded) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(uiSummary.items) { item in
                                WorkoutRowView(item: item)
                                if item.id != uiSummary.items.last?.id {
                                    Divider()
                                }
                            }
                        }
                        .padding(.top, 8)
                    } label: {
                        Label("Loaded Workouts (\(uiSummary.items.count))", systemImage: "list.bullet.rectangle")
                            .font(.subheadline.weight(.semibold))
                    }
                }

                if let bundle = loadedBundle {
                    Divider()

                    DisclosureGroup(isExpanded: $isSourceDetailsExpanded) {
                        VStack(alignment: .leading, spacing: 8) {
                            SummaryRow(title: "Workout count", value: "\(bundle.debugSummary.workoutCount)")
                            SummaryRow(
                                title: "Total distance",
                                value: ExportFormatting.formatDistance(meters: uiSummary.totalDistanceMeters)
                            )
                            SummaryRow(
                                title: "Active energy",
                                value: "\(Int(uiSummary.totalActiveEnergyKcal.rounded())) kcal"
                            )
                            SummaryRow(
                                title: "Earliest start",
                                value: bundle.debugSummary.earliestStartDate?.formatted(date: .abbreviated, time: .shortened) ?? "—"
                            )
                            SummaryRow(
                                title: "Latest end",
                                value: bundle.debugSummary.latestEndDate?.formatted(date: .abbreviated, time: .shortened) ?? "—"
                            )

                            if bundle.debugSummary.sources.isEmpty == false {
                                Divider()
                                ForEach(bundle.debugSummary.sources) { src in
                                    HStack(alignment: .firstTextBaseline) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(src.sourceName)
                                                .font(.subheadline)
                                            Text(src.sourceBundleIdentifier)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text("\(src.workoutCount)")
                                            .font(.subheadline.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .padding(.top, 8)
                    } label: {
                        Label("Source details", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
        }
    }

    // MARK: - 3. JSON Export Card (File + Clipboard only, NO webhook)

    private var exportCard: some View {
        ExportPanelCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    SectionHeader(
                        title: "JSON Export",
                        systemImage: "square.and.arrow.up",
                        tint: .orange
                    )
                    Spacer()
                    if jsonPreview.isEmpty == false {
                        Text(ExportFormatting.kilobytesText(jsonPreview))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color(.tertiarySystemGroupedBackground))
                            .clipShape(Capsule())
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        exportJSONToFile()
                    } label: {
                        Label("Save JSON", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(.orange)
                    .disabled(jsonPreview.isEmpty || isLoading)

                    Button {
                        copyJSONToClipboard()
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(jsonPreview.isEmpty || isLoading)
                }

                if let exportResultMessage {
                    FeedbackBanner(message: exportResultMessage, isError: exportResultIsError)
                }

                Divider()

                DisclosureGroup(isExpanded: $isExportOptionsExpanded) {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Include HR/speed/power time-series", isOn: $includeTimeSeries)
                            .toggleStyle(.switch)

                        VStack(alignment: .leading, spacing: 2) {
                            Toggle("Include Apple VO2 Max", isOn: $includeVO2Max)
                                .toggleStyle(.switch)
                            Text("Turn off for blind AI VO2 max estimation.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Toggle("Include GPS route points", isOn: $includeRoutePoints)
                                .toggleStyle(.switch)
                            Text("Includes route coordinates and altitude; increases payload size.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(.orange)
                    .padding(.top, 8)
                } label: {
                    Label("Export Options", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    // MARK: - 4. JSON Preview Card

    private var previewCard: some View {
        ExportPanelCard {
            DisclosureGroup(isExpanded: $isJSONPreviewExpanded) {
                JSONPreviewBox(text: jsonPreview.isEmpty ? "(No JSON yet)" : jsonPreview)
                    .padding(.top, 8)
            } label: {
                SectionHeader(
                    title: "Full JSON Preview",
                    systemImage: "doc.text.magnifyingglass",
                    tint: .orange
                )
            }
        }
    }

    // MARK: - Computed Display Helpers

    private var vo2MaxTileValue: String {
        guard loadedBundle != nil, let vo2 = uiSummary.latestVO2MaxMlKgMin else {
            return "—"
        }
        return String(format: "%.1f", vo2)
    }

    private var zoneSplitTileValue: String {
        guard loadedBundle != nil,
              let z2 = uiSummary.zoneTotals.z2Percent,
              let z45 = uiSummary.zoneTotals.z45Percent else {
            return "—"
        }
        return String(format: "%.0f%% / %.0f%%", z2, z45)
    }

    private func zoneLegendText(_ totals: WorkoutZoneTotals) -> String {
        let segments: [(String, Int)] = [
            ("Z1", totals.z1Seconds),
            ("Z2", totals.z2Seconds),
            ("Z3", totals.z3Seconds),
            ("Z4", totals.z4Seconds),
            ("Z5", totals.z5Seconds)
        ]
        return segments
            .map { "\($0.0) \(ExportFormatting.formatCompactZoneDuration(seconds: $0.1))" }
            .joined(separator: " · ")
    }

    // MARK: - Actions

    private func loadWorkoutData() async {
        guard isLoading == false else { return }

        isLoading = true
        exportResultMessage = nil
        exportResultIsError = false
        defer { isLoading = false }

        if healthKitManager.workoutAuthorizationState != .authorized {
            await healthKitManager.requestWorkoutReadAuthorization()
            guard healthKitManager.workoutAuthorizationState == .authorized else {
                return
            }
        }

        let range = effectiveRangeDays
        let shouldIncludeRoutes = includeRoutePoints
        let bundle = await healthKitManager.loadWorkouts(
            rangeDays: range,
            includeTimeSeries: includeTimeSeries,
            includeRoutePoints: shouldIncludeRoutes
        )

        loadedBundle = bundle
        loadedWithRoutePoints = shouldIncludeRoutes
        uiSummary = WorkoutExporter.summaryStats(bundle: bundle)
        regenerateJSON(from: bundle)

        if bundle.workouts.isEmpty, healthKitManager.workoutLastErrorMessage == nil {
            exportResultIsError = false
            exportResultMessage = "Loaded 0 workouts for the last \(range) days."
        }
    }

    private func regenerateJSONIfLoaded() {
        guard let loadedBundle else { return }
        regenerateJSON(from: loadedBundle)
    }

    private func regenerateJSON(from bundle: WorkoutLoadBundle) {
        jsonPreview = WorkoutExporter.makeJSON(
            bundle: bundle,
            rangeDays: bundle.loadedRangeDays,
            includeTimeSeries: includeTimeSeries,
            includeVO2Max: includeVO2Max,
            includeRoutePoints: includeRoutePoints,
            timeZone: .current
        )
    }

    private func exportJSONToFile() {
        guard jsonPreview.isEmpty == false else {
            exportResultIsError = true
            exportResultMessage = "Load workouts first."
            return
        }
        exportResultMessage = nil
        exportResultIsError = false
        isExportingJSONFile = true
    }

    private func copyJSONToClipboard() {
        guard jsonPreview.isEmpty == false else { return }
        #if canImport(UIKit)
        UIPasteboard.general.string = jsonPreview
        exportResultIsError = false
        exportResultMessage = "Copied JSON to clipboard."
        #endif
    }
}

// MARK: - Heart Rate Zone Distribution Bar

private struct HeartRateZoneBar: View {
    private struct Segment: Identifiable {
        let id: Int
        let seconds: Int
        let color: Color
    }

    let totals: WorkoutZoneTotals

    private var segments: [Segment] {
        [
            Segment(id: 1, seconds: totals.z1Seconds, color: .blue),
            Segment(id: 2, seconds: totals.z2Seconds, color: .green),
            Segment(id: 3, seconds: totals.z3Seconds, color: .yellow),
            Segment(id: 4, seconds: totals.z4Seconds, color: .orange),
            Segment(id: 5, seconds: totals.z5Seconds, color: .red)
        ]
    }

    var body: some View {
        let activeSegments = segments.filter { $0.seconds > 0 }
        let total = max(1, totals.totalSeconds)
        GeometryReader { proxy in
            let spacing: CGFloat = 1
            let spacingTotal = spacing * CGFloat(max(0, activeSegments.count - 1))
            let availableWidth = max(0, proxy.size.width - spacingTotal)
            HStack(spacing: spacing) {
                ForEach(activeSegments) { segment in
                    let fraction = CGFloat(segment.seconds) / CGFloat(total)
                    Rectangle()
                        .fill(segment.color)
                        .frame(width: max(2, availableWidth * fraction))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(height: 10)
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(Capsule())
    }
}

// MARK: - Workout Row

private struct WorkoutRowView: View {
    let item: WorkoutDisplayItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.sfSymbol)
                .font(.title3)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.orange)
                .frame(width: 28, height: 28)
                .padding(6)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.displayName)
                        .font(.subheadline.weight(.semibold))
                    if item.isIndoor == true {
                        Text("Indoor")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(.tertiarySystemGroupedBackground))
                            .clipShape(Capsule())
                    }
                    Spacer()
                    Text(item.startDate.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    Text(ExportFormatting.formatDurationHHMM(seconds: item.durationSeconds))
                        .font(.caption.weight(.medium).monospacedDigit())

                    if let distance = item.distanceMeters {
                        Text(ExportFormatting.formatDistance(meters: distance))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    if let pace = item.averagePaceFormatted {
                        Text(pace)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    if let avgHR = item.averageHeartRateBPM {
                        Label("\(Int(avgHR.rounded())) bpm", systemImage: "heart.fill")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.red)
                    }
                }

                if item.heartRateRecovery1MinBPM != nil || item.effortScore != nil {
                    HStack(spacing: 6) {
                        if let hrr = item.heartRateRecovery1MinBPM {
                            pillBadge("HRR -\(Int(hrr.rounded())) bpm", tint: .green)
                        }
                        if let effort = item.effortScore {
                            pillBadge(String(format: "Effort %.1f", effort), tint: .orange)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    private func pillBadge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14))
            .clipShape(Capsule())
    }
}

#Preview {
    WorkoutsView()
}
