# Health Export

Health Export is a small iOS SwiftUI app for reading Apple Health sleep data and exporting it in formats that are easy to inspect, save, and send to Make.com or Notion.

The app is intentionally narrow: it reads sleep analysis data, groups samples into sleep nights, calculates raw and deduped sleep totals, and prepares JSON payloads. It does not write Health data.

## Features

- Read Apple Health sleep analysis samples from a real iPhone.
- Load sleep data for 1, 7, 14, or 30 days.
- Group sleep into local noon-to-noon sleep windows.
- Export full debug JSON with raw samples.
- Export compact webhook JSON without raw samples by default.
- Calculate raw and deduped stage totals for Core, Deep, REM, Awake, In Bed, and unknown stages.
- Generate flat `notion_records` for Make.com to map into Notion.
- Manually POST the current payload to a Make.com webhook.
- Copy JSON or save it to a file through iOS Files.
- Track sent `import_key` values locally to avoid duplicate Notion rows.
- Provide a Shortcuts App Intent named `Export Weekly Sleep to Make`.

## Privacy

Health Export only asks for read access to Apple Health sleep analysis.

Uploads never happen from normal app launch. Data is sent only when:

- you tap `POST JSON to Webhook`, or
- a Shortcuts automation runs the weekly export intent.

Raw samples are not included in webhook payloads by default. The app has a manual toggle for sending full debug JSON when needed.

The Make webhook URL and sent import history are stored locally on the device. If this repository is public, avoid committing private webhook URLs or rotate the webhook after sharing code.

## Requirements

- Xcode 26.2 or later (Xcode 27.x recommended for iOS 27 SDK features)
- iPhone running iOS 26.2 or later (tested for iOS 26 & iOS 27) with Apple Health sleep data
- Apple Developer signing configured for the app target
- HealthKit capability enabled
- `NSHealthShareUsageDescription` set for the app target

The app is designed for real-device testing because HealthKit sleep data is not available in the simulator in the same way it is on an iPhone.

## Setup

1. Clone the repository.
2. Open `HealthExport.xcodeproj` in Xcode.
3. Select the `HealthExport` app target.
4. Confirm Signing and Capabilities are valid for your Apple Developer team.
5. Confirm HealthKit is enabled.
6. Build and run on your iPhone.
7. Open the app and tap `Load Sleep Data`.
8. Grant Health access when iOS asks.
   - On **iOS 27+**, HealthKit displays a second screen asking whether to share **Past 30 Days and Future Data** or **All Recorded Data and Future Data**. Choose **All Recorded Data and Future Data** if you want full sleep history; if you choose limited 30-day access, the app detects the boundary (when built with Xcode 27 / iOS 27 SDK) and shows a notice in the Health Access panel.

## Make.com Webhook

The app includes a field for a Make.com webhook URL.

Manual webhook export:

1. Load sleep data.
2. Generate JSON.
3. Confirm the webhook URL.
4. Leave `Include raw samples in webhook payload` off for normal use.
5. Tap `POST JSON to Webhook`.

By default, the app sends compact summary JSON with `notion_records`. The full debug JSON preview remains available in the app and can be copied or saved to Files.

## Weekly Shortcut Automation

The app exposes a Shortcuts action:

`Export Weekly Sleep to Make`

Suggested automation:

1. Open Shortcuts on iPhone.
2. Go to Automation.
3. Create a weekly automation for Sunday.
4. Add the Health Export action `Export Weekly Sleep to Make`.
5. Run it at a time when the phone is likely unlocked.

The weekly export:

- queries an 8-day HealthKit window,
- selects the latest 7 completed sleep nights,
- excludes records whose `import_key` was already sent,
- sends only unsent `notion_records`,
- marks records as sent only after an HTTP 2xx response,
- never sends raw samples.

If protected Health data is unavailable because the phone is locked, the app stores a pending export flag and retries when the app becomes active and protected data is available.

## JSON Outputs

Full debug JSON includes:

- app metadata
- settings
- generated timestamp
- grouped `nights`
- raw stage seconds
- deduped stage seconds
- raw totals
- deduped totals
- diagnostics
- source summaries
- raw samples

Compact webhook JSON keeps the same high-level structure but omits `raw_samples` by default and includes flat Notion-friendly records.

Each `notion_records` item includes fields such as:

- `entry`
- `sleep_day`
- `duration_raw`
- `total_sleep_hhmm`
- `awake_seconds`
- `sleep_efficiency_percent`
- `core_seconds`
- `deep_seconds`
- `rem_seconds`
- `diagnostics_flags`
- `import_key`
- `webhook_raw`

## Project Structure

- `HealthExportApp.swift` - app entry point and Shortcuts App Intent.
- `ContentView.swift` - SwiftUI interface for loading, previewing, saving, and posting data.
- `HealthKitManager.swift` - read-only HealthKit authorization and sleep sample loading.
- `SleepExporter.swift` - sleep-night grouping, calculations, diagnostics, and JSON generation.
- `SleepModels.swift` - sleep export model types and HealthKit stage mapping.
- `IntervalMerge.swift` - interval deduplication helpers.
- `WebhookClient.swift` - webhook POST client and payload filtering helpers.
- `PrivacyInfo.xcprivacy` - Apple Privacy Manifest declaring `UserDefaults` required-reason API usage (`CA92.1`).

## Notes

- Sleep nights use local noon-to-noon windows.
- `sleep_day` means the date at the end of the noon-to-noon window.
- Deduped sleep totals merge overlapping sleep intervals before summing.
- The app avoids duplicate Notion rows by storing sent `import_key` values locally.
- No sleep score or advanced scoring is implemented.
