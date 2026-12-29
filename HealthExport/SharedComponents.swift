//
//  SharedComponents.swift
//  HealthExport
//
//  Shared SwiftUI design system components, formatting helpers, and Transferable JSON file wrapper.
//

import CoreTransferable
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Transferable JSON File

nonisolated struct JSONExportFile: Transferable, Sendable {
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { file in
            Data(file.text.utf8)
        }
    }
}

// MARK: - Shared Layout & Card Components

struct ExportPanelCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct SectionHeader: View {
    let title: String
    let systemImage: String
    var tint: Color? = nil

    var body: some View {
        Label {
            Text(title)
                .font(.headline)
        } icon: {
            Image(systemName: systemImage)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint ?? .primary)
        }
    }
}

struct MetricTile: View {
    let title: String
    let value: String
    let systemImage: String
    var iconTint: Color = .secondary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            } icon: {
                Image(systemName: systemImage)
                    .font(.caption)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(iconTint)
            }

            Text(value)
                .font(.headline.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct StatusBadge: View {
    let state: HealthKitManager.AuthorizationState
    var authorizedLabel: String = "authorized"
    var accessibilityID: String = "authorizationStatusText"

    private var statusText: String {
        switch state {
        case .notRequested: return "not requested"
        case .authorized: return authorizedLabel
        case .denied: return "denied"
        case .unavailable: return "unavailable"
        }
    }

    private var color: Color {
        switch state {
        case .authorized: return .green
        case .denied: return .red
        case .unavailable: return .orange
        case .notRequested: return .secondary
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(statusText.capitalized)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
                .accessibilityIdentifier(accessibilityID)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(color.opacity(0.12))
        .clipShape(Capsule())
    }
}

struct JSONPreviewBox: View {
    let text: String
    var height: CGFloat = 220

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(.caption, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(10)
        }
        .frame(height: height)
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct FeedbackBanner: View {
    let message: String
    let isError: Bool

    var body: some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(isError ? .red : .green)
            .textSelection(.enabled)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((isError ? Color.red : Color.green).opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct SummaryRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text("\(title):")
            Spacer()
            Text(value)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Formatting Helpers

enum ExportFormatting {
    static let twoColumnMetricGrid: [GridItem] = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    static func currentFileDateString(date: Date = .now, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 1970,
            components.month ?? 1,
            components.day ?? 1
        )
    }

    static func byteCountText(_ json: String) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(json.utf8.count), countStyle: .file)
    }

    static func kilobytesText(_ json: String) -> String {
        let kilobytes = Double(json.utf8.count) / 1024.0
        return String(format: "%.1f KB", kilobytes)
    }

    static func formatDurationHHMM(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        if hours > 0 {
            return String(format: "%dh %02dm", hours, minutes)
        }
        return "\(minutes)m"
    }

    static func formatCompactZoneDuration(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        if minutes > 0 {
            return "\(minutes)m"
        }
        return "\(clamped)s"
    }

    static func formatDistance(meters: Double) -> String {
        if meters >= 1000 {
            return String(format: "%.2f km", meters / 1000.0)
        }
        return "\(Int(meters.rounded())) m"
    }
}
