# Workout & Cardio JSON Export — Research & Implementation Plan

> **Purpose:** Context and step-by-step implementation specification for coding agents adding **Workout / Cardio JSON Export (last N days)** to `HealthExport`, with a focus on **VO2 max improvement** and **cardio training analysis**.

---

## 1. Current Codebase Context

`HealthExport` is an iOS SwiftUI app (`IPHONEOS_DEPLOYMENT_TARGET = 26.2`, `SWIFT_VERSION = 5.0`, Swift Concurrency with `nonisolated` / `Sendable` / `@MainActor` `@Observable`). Currently it only reads Apple Health **sleep analysis** data and exports/posts it to Make.com/Notion.

Existing files:
- `HealthExport/HealthExportApp.swift` — App entry point + `ExportUnsentSleepToMakeIntent` (`AppIntent`) + `WeeklySleepExportService`.
- `HealthExport/HealthKitManager.swift` — Read-only `HKHealthStore` wrapper for `HKCategoryType(.sleepAnalysis)`, including iOS 27+ `earliestAuthorizedSampleDate(for:)` guarded by `#if compiler(>=6.4)` and `if #available(iOS 27.0, *)`.
- `HealthExport/SleepModels.swift` — `RawSleepSample`, `SleepDebugSummary`, `SleepValueNameMapper`.
- `HealthExport/SleepExporter.swift` — Deterministic JSON builder (`Encodable` structs, `ISO8601DateFormatter`, `nonisolated`).
- `HealthExport/IntervalMerge.swift` — Interval merging helpers.
- `HealthExport/WebhookClient.swift` — Make.com webhook client & `HealthExportSettings`.
- `HealthExport/ContentView.swift` — SwiftUI interface with `fileExporter` (`JSONExportFile: Transferable`), clipboard copy, and webhook controls.
- `HealthExport/HealthExport.entitlements` — `com.apple.developer.healthkit = true`.
- `HealthExport.xcodeproj/project.pbxproj` — `INFOPLIST_KEY_NSHealthShareUsageDescription` currently mentions sleep data only.

### Key Requirement Differences vs. Sleep Export
- **No webhook / Notion / Make.com integration** for workouts: export is **JSON file (`fileExporter`) + clipboard copy + JSON preview** only.
- **Last `N` days** configurable range (segmented presets e.g. `7`, `14`, `30`, `90` days + custom `N` days stepper/input).
- **All workouts** (`HKWorkout`) in range, with rich cardio, heart rate zone, running dynamics, recovery, and VO2 max context.
- **Sleep functionality and `ExportUnsentSleepToMakeIntent` must remain completely intact.**

---

## 2. HealthKit Research: Available Data for Cardio & VO2 Max

### 2.1 Workout Core (`HKWorkout`)
Every workout in Apple Health is an `HKWorkout` sample:
- **Identity & Timing:** `uuid`, `workoutActivityType` (map `HKWorkoutActivityType` enum to readable string e.g. `running`, `cycling`, `swimming`, `highIntensityIntervalTraining`, `walking`, `hiking`, `rowing`, `elliptical`, `traditionalStrengthTraining`, plus raw `UInt`), `startDate`, `endDate`, `duration` (active duration excluding pauses), `totalElapsedTime` (`endDate.timeIntervalSince(startDate)`).
- **Source & Device:** `sourceRevision.source.name`, `sourceRevision.source.bundleIdentifier`, `sourceRevision.version`, `device?.name`, `device?.model`.
- **Aggregated Statistics (`workout.allStatistics` — iOS 16+):** `[HKQuantityType: HKStatistics]` containing `sumQuantity()`, `averageQuantity()`, `minimumQuantity()`, `maximumQuantity()` for types associated with the workout:
  - Energy: `activeEnergyBurned`, `basalEnergyBurned` (`kcal`)
  - Distance: `distanceWalkingRunning`, `distanceCycling`, `distanceSwimming`, `distanceCrossCountrySkiing`, `distanceRowing`, `distancePaddleSports` (`m`)
  - Heart Rate: `heartRate` (`count/min` = `bpm` — avg, min, max)
  - Running Dynamics: `runningSpeed` (`m/s`), `runningPower` (`W`), `runningStrideLength` (`m`), `runningVerticalOscillation` (`cm`), `runningGroundContactTime` (`ms`), `stepCount` (`count`)
  - Cycling Dynamics: `cyclingSpeed` (`m/s`), `cyclingPower` (`W`), `cyclingCadence` (`count/min`)
- **Sub-activities (`workout.workoutActivities` — iOS 16+):** `[HKWorkoutActivity]` for multisport or structured interval segments (`startDate`, `endDate`, `duration`, `workoutConfiguration.activityType`, `allStatistics`, and iOS 27+ `zoneGroupsByType`).
- **Events (`workout.workoutEvents`):** `[HKWorkoutEvent]` for `.pause`, `.resume`, `.lap`, `.segment`, `.marker`, `.motionPaused`, `.motionResumed` (with `dateInterval` and `metadata` such as lap/split info).
- **Metadata (`workout.metadata`):**
  - `HKMetadataKeyIndoorWorkout` (`Bool`)
  - `HKMetadataKeyElevationAscended` (`HKQuantity` in `m`)
  - `HKMetadataKeyElevationDescended` (`HKQuantity` in `m`)
  - `HKMetadataKeyWeatherTemperature` (`HKQuantity` in `degC`)
  - `HKMetadataKeyWeatherHumidity` (`HKQuantity` in `%`)
  - `HKMetadataKeyAverageMETs` (`HKQuantity` in `kcal/(kg*hr)`)
  - `HKMetadataKeyAverageSpeed` / `HKMetadataKeyMaximumSpeed` (`HKQuantity` in `m/s`)
  - `HKMetadataKeySwimmingLocationType`, `HKMetadataKeyCoachedWorkout`, `HKMetadataKeyWorkoutBrandName`

### 2.2 Heart Rate Zones & Time-in-Zone
1. **iOS 27.0+ Native Workout Zones (Primary when available):**
   - `HKWorkout.zoneGroupsByType: [HKQuantityType: HKWorkoutZoneGroup]?` (and `HKWorkoutActivity.zoneGroupsByType` / `zoneGroup(for:)`).
   - `HKHealthStore.preferredWorkoutZoneConfiguration(for: HKQuantityType(.heartRate))` returns the user's Health Settings zone configuration (`source`: `.system`, `.user`, or `.app`; `zones`: `[HKWorkoutZone]` with `index`, `minimum`, `maximum`).
   - Each `HKWorkoutZoneDuration` in `zoneGroup.zoneDurations` gives `zone` and `duration` (seconds).
   - **Important:** Guard all iOS 27+ zone APIs with `#if compiler(>=6.4)` and `if #available(iOS 27.0, *)` (same pattern as `earliestAuthorizedSampleDate(for:)` in `HealthKitManager.swift`).
2. **iOS 26.2 Fallback / Custom Zone Calculation (When `zoneGroupsByType` is nil or on iOS < 27):**
   - Query `HKQuantityType(.heartRate)` samples associated with the workout (`HKQuery.predicateForObjects(from: workout)` — fallback to `[workout.startDate, workout.endDate]` if associated query returns 0 samples, e.g., some third-party apps).
   - Compute time-in-zone using **interval-weighted duration** between consecutive HR samples (capping individual sample gaps at e.g. `15` seconds so paused/dropped readings don't inflate a zone, and respecting `.pause`/`.resume` `workoutEvents`).
   - **Reference Max HR & Zones:**
     - If user has `dateOfBirthComponents()` in HealthKit: `tanakaMaxHR = 208.0 - 0.7 * Double(age)` (or `max(tanakaMaxHR, observedWorkoutMaxHR)`).
     - If `restingHeartRate` is available: **Karvonen HRR** zones (`50–60%`, `60–70%`, `70–80%`, `80–90%`, `90–100%` of `HRR = MaxHR - RHR`).
     - Otherwise: **% of MaxHR** (`<60%`, `60–70%`, `70–80%`, `80–90%`, `90–100%`).
   - Always include `zone_source` (`"apple_native"`, `"karvonen_hrr"`, `"percent_max_hr"`) and exact `min_bpm` / `max_bpm` bounds in the JSON so downstream analysis knows how zones were derived.
3. **Raw Cardio Time-Series (`heart_rate_series`, `speed_series`, `power_series`):**
   - Include timestamped HR samples (`timestamp`, `elapsed_seconds`, `bpm`), speed samples (`runningSpeed` / `cyclingSpeed` in `m/s`), and power samples (`runningPower` / `cyclingPower` in `W`) per workout (behind an `includeTimeSeries` toggle defaulting to `true`).
   - Exporting time-aligned HR + speed/power series enables any external AI or script to re-bucket HR zones, isolate steady-state segments (excluding warmups/intervals), compute cardiac drift, and independently estimate VO2 max even without Apple's `vo2Max` field.

### 2.3 VO2 Max, Recovery, Effort & Readiness Context
Essential for VO2 max progression analysis across the `N`-day window:
- **VO2 Max (`HKQuantityTypeIdentifier.vo2Max`):** Unit `mL/(kg·min)`. Export all samples in `[now - N days, now]`, plus the latest known sample if none fell inside the window, with `timestamp`, `value`, `source_name`, and `test_type` metadata (`HKMetadataKeyVO2MaxTestType`). Include an `includeVO2Max` toggle (default `true`) so users can optionally omit Apple's VO2 max values when running blind/independent AI estimations.
- **Low Cardio Fitness Events (`HKCategoryTypeIdentifier.lowCardioFitnessEvent`):** Any threshold alerts.
- **Heart Rate Recovery (`HKQuantityTypeIdentifier.heartRateRecoveryOneMinute`):** Unit `bpm` (drop 1 min post-exercise). Query in `[workout.endDate, workout.endDate + 15 min]` to attach directly to each workout.
- **Workout Effort Score (iOS 18+ / iOS 26.2+):**
  - `HKQuantityTypeIdentifier.workoutEffortScore` (user-rated) and `HKQuantityTypeIdentifier.estimatedWorkoutEffortScore` (Apple Watch Training Load estimate), unit `.appleEffortScore()` (1–10).
  - Query via `HKWorkoutEffortRelationshipQueryDescriptor` (with `HKQuery.predicateForObjects(from: workout)` or date-range predicate).
  - Also `HKQuantityTypeIdentifier.physicalEffort` (METs).
- **Daily Readiness / Recovery Baseline (in `[now - N days, now]`):**
  - `restingHeartRate` (`bpm`)
  - `heartRateVariabilitySDNN` (`ms`)
  - `respiratoryRate` (`count/min`)
  - `oxygenSaturation` (`%`)
  - `appleExerciseTime` (`min`)
  - `bodyMass` (`kg`) — important for relative VO2 max and W/kg
  - Characteristics (read once): `dateOfBirthComponents()` (export `age_years`, not raw DOB if preferred) and `biologicalSex()`.

### 2.4 Optional GPS Route (`HKWorkoutRoute`)
- `HKSeriesType.workoutRoute()` + `HKWorkoutRouteQueryDescriptor`.
- Only query/include coordinates if user enables `includeRoutePoints` (default `false` to keep JSON compact and fast; elevation gain/loss from `HKMetadataKeyElevationAscended`/`Descended` is already included without reading route points).

### 2.5 Derived Metrics Computed in `WorkoutExporter`
For each cardio workout, compute:
- `average_pace_sec_per_km` and `average_pace_formatted` (`"5:12/km"`) when distance > 0.
- `efficiency_factor` (`average_speed_m_s / average_hr_bpm` or `average_power_w / average_hr_bpm`).
- `aerobic_decoupling_percent` (Pa:HR drift between first half and second half of workout when HR + speed/power series are available and duration >= 20 min — key indicator of aerobic base fitness).
- `edwards_trimp` (sum of `minutes_in_zone_i * i` for zones 1..5).
- `polarized_distribution` (% time in Zone 1–2 vs Zone 3 vs Zone 4–5).

---

## 3. Target JSON Schema (`export_type: "workouts_cardio"`)

```json
{
  "export_version": "1.0",
  "export_type": "workouts_cardio",
  "generated_at": "2026-12-29T16:00:00Z",
  "settings": {
    "calendar_timezone": "Europe/Tallinn",
    "range_days": 30,
    "include_time_series": true,
    "include_vo2_max": true,
    "include_route_points": false
  },
  "athlete_profile": {
    "age_years": 32,
    "biological_sex": "male",
    "latest_body_mass_kg": 76.4,
    "latest_resting_hr_bpm": 52.0,
    "latest_vo2_max_ml_kg_min": 48.2,
    "preferred_hr_zones_source": "apple_native",
    "preferred_hr_zones": [
      { "zone": 1, "min_bpm": null, "max_bpm": 135.0 },
      { "zone": 2, "min_bpm": 135.0, "max_bpm": 148.0 }
    ]
  },
  "vo2_max_samples": [
    {
      "uuid": "...",
      "date": "2026-12-27T09:15:00Z",
      "value_ml_kg_min": 48.2,
      "source_name": "Apple Watch"
    }
  ],
  "daily_context": [
    {
      "date": "2026-12-28",
      "resting_hr_bpm": 51.0,
      "hrv_sdnn_ms": 62.4,
      "respiratory_rate_bpm": 14.2,
      "exercise_minutes": 45,
      "body_mass_kg": 76.4
    }
  ],
  "summary": {
    "workout_count": 12,
    "total_duration_seconds": 28800,
    "total_distance_meters": 64200.0,
    "total_active_energy_kcal": 6150.0,
    "zone_seconds_totals": { "z1": 1800, "z2": 16200, "z3": 5400, "z4": 3600, "z5": 1800 }
  },
  "workouts": [
    {
      "uuid": "...",
      "activity_type": "running",
      "activity_type_raw": 37,
      "is_indoor": false,
      "start_date": "2026-12-28T07:30:00Z",
      "end_date": "2026-12-28T08:18:20Z",
      "duration_seconds": 2850,
      "elapsed_seconds": 2900,
      "source_name": "Apple Watch",
      "source_bundle_identifier": "com.apple.workout",
      "device_name": "Apple Watch",
      "metrics": {
        "distance_meters": 8500.0,
        "active_energy_kcal": 620.0,
        "basal_energy_kcal": 65.0,
        "elevation_ascended_meters": 74.0,
        "elevation_descended_meters": 72.0,
        "average_speed_m_s": 2.98,
        "average_pace_sec_per_km": 335.3,
        "average_pace_formatted": "5:35/km",
        "average_hr_bpm": 151.2,
        "min_hr_bpm": 112.0,
        "max_hr_bpm": 176.0,
        "hr_recovery_1min_bpm": 34.0,
        "effort_score": 7.0,
        "estimated_effort_score": 6.8,
        "average_mets": 9.4,
        "running_power_avg_w": 268.0,
        "running_stride_length_avg_m": 1.12,
        "running_vertical_oscillation_avg_cm": 8.6,
        "running_ground_contact_time_avg_ms": 248.0,
        "cadence_avg_spm": 174.0,
        "weather_temp_c": 4.0,
        "weather_humidity_percent": 78.0
      },
      "derived": {
        "edwards_trimp": 142.5,
        "efficiency_factor": 0.0197,
        "aerobic_decoupling_percent": 3.4,
        "zone_1_2_percent": 72.0,
        "zone_3_percent": 18.0,
        "zone_4_5_percent": 10.0
      },
      "heart_rate_zones": {
        "source": "apple_native",
        "zones": [
          { "zone": 1, "min_bpm": null, "max_bpm": 135.0, "seconds": 180, "percent": 6.3 },
          { "zone": 2, "min_bpm": 135.0, "max_bpm": 148.0, "seconds": 1872, "percent": 65.7 },
          { "zone": 3, "min_bpm": 148.0, "max_bpm": 161.0, "seconds": 513, "percent": 18.0 },
          { "zone": 4, "min_bpm": 161.0, "max_bpm": 174.0, "seconds": 255, "percent": 8.9 },
          { "zone": 5, "min_bpm": 174.0, "max_bpm": null, "seconds": 30, "percent": 1.1 }
        ]
      },
      "activities": [],
      "events": [],
      "heart_rate_series": [
        { "elapsed_seconds": 0, "timestamp": "2026-12-28T07:30:00Z", "bpm": 112.0 }
      ],
      "speed_series": [
        { "elapsed_seconds": 0, "timestamp": "2026-12-28T07:30:00Z", "speed_m_s": 2.95 }
      ],
      "power_series": [
        { "elapsed_seconds": 0, "timestamp": "2026-12-28T07:30:00Z", "watts": 265.0 }
      ],
      "route_points": null
    }
  ]
}
```

---

## 4. UI/UX & Visual Design Specification

The app must support **two distinct export workflows** — **Sleep** (webhook + file) and **Workouts / Cardio** (JSON file + clipboard) — in a modern, comfortable iOS 26+ interface without feeling crowded or mixing unrelated controls.

### 4.1 Navigation Architecture: Native `TabView`
Use a two-tab `TabView` as the root of `ContentView.swift`:
1. **Tab 1 — `Sleep`** (`Label("Sleep", systemImage: "moon.stars.fill")`)
   - Hosts the existing Sleep view inside its own `NavigationStack` (navigation title: `"Sleep Export"`).
   - Preserves all existing Sleep controls, Make.com webhook integration, sent-import history, and Shortcut foreground retry (`onChange(of: scenePhase)` + `protectedDataDidBecomeAvailableNotification`).
2. **Tab 2 — `Workouts`** (`Label("Workouts", systemImage: "figure.run")`)
   - Hosts `WorkoutsView` inside its own `NavigationStack` (navigation title: `"Workout Export"`).
   - Independent HealthKit authorization badge, range state, loaded bundle, and JSON export state.

**Why `TabView` over a single-page segmented toggle:**
- Thumb-friendly one-handed switching at the bottom of the screen.
- Independent scroll positions and independent `NavigationStack` headers.
- Clean separation between Sleep's webhook-centric UI and Workouts' file-export UI.

### 4.2 Visual Language & Shared Design System (`SharedComponents.swift`)
Extract reusable UI primitives from `ContentView.swift` into `HealthExport/SharedComponents.swift` so both tabs share a cohesive, modern iOS 26+ aesthetic:
- **Cards (`ExportPanelCard`):** `Color(.secondarySystemGroupedBackground)` on `Color(.systemGroupedBackground)` canvas, `RoundedRectangle(cornerRadius: 18, style: .continuous)`, `16pt` internal padding, `14pt` vertical spacing between cards.
- **Typography & Numbers:** `.headline` section headers with hierarchical SF Symbols (`.symbolRenderingMode(.hierarchical)`), `.monospacedDigit()` on all durations, BPMs, paces, and byte counts.
- **Domain Accent Colors:**
  - **Sleep tab:** `.indigo` accent for primary actions and badges.
  - **Workouts tab:** `.orange` (or `.teal`) accent for primary actions, plus standard 5-zone HR colors:
    - **Zone 1 (Recovery):** `.blue` / `.gray`
    - **Zone 2 (Aerobic Base):** `.green`
    - **Zone 3 (Tempo):** `.yellow`
    - **Zone 4 (Threshold):** `.orange`
    - **Zone 5 (VO2 Max):** `.red`
- **Status Badges (`StatusBadge`):** Capsule pill with colored status dot (`authorized` green, `denied` red, `unavailable` orange, `not requested` secondary).

### 4.3 `WorkoutsView` Layout (Top-to-Bottom Comfort Flow)
1. **Health Access & Range Card:**
   - Header with `Health Access` + `StatusBadge` + inline `ProgressView()` while loading.
   - iOS 27+ limited-history banner if `workoutEarliestAuthorizedSampleDate != nil`.
   - **Range Selector:** Segmented `Picker` for quick presets (`7d`, `14d`, `30d`, `90d`, `Custom`), revealing a compact `Stepper("Last \(customDays) days", value: $customDays, in: 1...365)` only when `Custom` is selected.
   - Prominent full-width `Load Workouts` button (`.buttonStyle(.borderedProminent)`).
2. **Cardio & VO2 Max Summary Card:**
   - 2×2 `LazyVGrid` of `MetricTile`s:
     - `Workouts` (count)
     - `Cardio Time` (`hh:mm`)
     - `Latest VO2 Max` (`48.2` mL/kg/min or `—`)
     - `Zone 2 / Z4–5` (`68% / 14%`)
   - **Heart Rate Zone Distribution Bar:** A horizontal stacked capsule bar (`GeometryReader` / proportional `HStack`, height `10pt`, `cornerRadius: 5`) colored Z1→Z5 across the loaded period, with a compact 1-line legend below (`Z1 12m · Z2 2h 15m · Z3 40m · Z4 28m · Z5 8m`).
   - **Loaded Workouts Disclosure / List:** Shows the most recent workouts (or expandable list) with activity SF Symbol (`figure.run`, `figure.outdoor.cycle`, `figure.pool.swim`, `figure.highintensity.intervaltraining`, etc.), date, duration, distance + pace, avg HR, and optional `HRR` / `Effort` pill.
3. **JSON Export Card (Primary Action Area):**
   - **Primary Action Row:** Large prominent **Save JSON** button (`square.and.arrow.down`) paired with a secondary **Copy** button (`doc.on.doc`), plus payload size badge (`e.g. 142.4 KB`).
   - Inline success/error feedback banner (`Saved: health-workouts-2026-12-29-30d.json` / `Copied JSON to clipboard`).
   - **Export Options (`DisclosureGroup`):**
     - `Include HR/speed/power time-series` (default `true`)
     - `Include Apple VO2 Max` (default `true` — turn off for blind AI VO2 max estimation)
     - `Include GPS route points` (default `false`)
     - Changing any toggle automatically regenerates the JSON preview.
4. **JSON Preview Card:**
   - Collapsed-by-default `DisclosureGroup("Full JSON Preview")` with monospaced scrollable `JSONPreviewBox`.

---

## 5. Step-by-Step Implementation Plan

### Step 1: Update Entitlements, Info.plist Description & Project Files
- **File:** `HealthExport.xcodeproj/project.pbxproj`
  - Update `INFOPLIST_KEY_NSHealthShareUsageDescription` (both Debug & Release build configurations) to:
    `"This app reads sleep, workout, heart rate, and fitness data from Apple Health to export it for my personal Health OS."`
- **File:** `HealthExport/ContentView.swift` (Setup Checklist section)
  - Update the checklist copy to reflect the expanded `NSHealthShareUsageDescription`.

### Step 2: Create `HealthExport/WorkoutModels.swift`
- Define `nonisolated` + `Sendable` raw/intermediate structs populated by HealthKit queries:
  - `RawWorkoutSample`, `RawWorkoutActivity`, `RawWorkoutEvent`, `RawHeartRatePoint`, `RawWorkoutZoneGroup`, `RawWorkoutZone`, `RawRoutePoint`
  - `RawVO2MaxSample`, `RawDailyContextSample`, `AthleteProfileContext`
  - `WorkoutLoadBundle` (all loaded workouts + context + `WorkoutDebugSummary`)
- Define `HKWorkoutActivityType` -> readable `String` mapper (`WorkoutActivityTypeMapper`).
- Define `nonisolated` `Encodable` output structs matching the JSON schema in Section 3.

### Step 3: Extend `HealthKitManager.swift` (or add `WorkoutHealthKitExtension.swift`)
- Keep all existing sleep methods (`requestSleepReadAuthorization`, `loadSleepSamples`, `sleepAuthorizationRequestStatus`) untouched so `WeeklySleepExportService` and `Sleep` tab work identically.
- Add separate workout authorization tracking:
  - `workoutAuthorizationState: AuthorizationState`
  - `workoutEarliestAuthorizedSampleDate: Date?` (iOS 27+ check on `HKObjectType.workoutType()`)
  - `workoutReadTypes: Set<HKObjectType>`:
    - `HKObjectType.workoutType()`
    - `HKSeriesType.workoutRoute()`
    - Quantity types: `.heartRate`, `.restingHeartRate`, `.heartRateVariabilitySDNN`, `.heartRateRecoveryOneMinute`, `.vo2Max`, `.activeEnergyBurned`, `.basalEnergyBurned`, `.distanceWalkingRunning`, `.distanceCycling`, `.distanceSwimming`, `.runningSpeed`, `.runningPower`, `.runningStrideLength`, `.runningVerticalOscillation`, `.runningGroundContactTime`, `.cyclingSpeed`, `.cyclingPower`, `.cyclingCadence`, `.cyclingFunctionalThresholdPower`, `.stepCount`, `.appleExerciseTime`, `.bodyMass`, `.respiratoryRate`, `.oxygenSaturation`, `.workoutEffortScore`, `.estimatedWorkoutEffortScore`, `.physicalEffort`
    - Category types: `.lowCardioFitnessEvent`
    - Characteristic types: `.dateOfBirth`, `.biologicalSex`
  - Implement `refreshWorkoutAuthorizationStatus()` and `requestWorkoutReadAuthorization()`.
- Implement `loadWorkouts(rangeDays: Int, includeTimeSeries: Bool, includeRoutePoints: Bool) async -> WorkoutLoadBundle`:
  1. Query `HKWorkout` samples in `[now - rangeDays, now]` sorted by `startDate` ascending.
  2. For each workout (using `TaskGroup` or sequential async calls with care for HealthKit concurrency):
     - Extract `allStatistics`, `workoutActivities`, `workoutEvents`, `metadata`.
     - On iOS 27+ (`#if compiler(>=6.4)` / `if #available(iOS 27.0, *)`), read `workout.zoneGroupsByType` and `healthStore.preferredWorkoutZoneConfiguration(for: heartRateType)`.
     - Query associated `heartRate` samples via `HKQuery.predicateForObjects(from: workout)` (fallback to date interval `[workout.startDate, workout.endDate]` if empty).
     - Query `runningSpeed` / `cyclingSpeed` and `runningPower` / `cyclingPower` samples (used for aerobic decoupling and exported as `speed_series` / `power_series` when `includeTimeSeries == true`).
     - Query `heartRateRecoveryOneMinute` in `[workout.endDate, workout.endDate + 15 * 60]`.
     - Query `HKWorkoutEffortRelationshipQueryDescriptor` for `workoutEffortScore` and `estimatedWorkoutEffortScore`.
     - Optionally query `HKWorkoutRouteQueryDescriptor` if `includeRoutePoints == true`.
  3. Query context data in `[now - rangeDays, now]`: `vo2Max`, `restingHeartRate`, `heartRateVariabilitySDNN`, `respiratoryRate`, `appleExerciseTime`, `bodyMass`, plus `dateOfBirthComponents()` and `biologicalSex()`.

### Step 4: Create `HealthExport/WorkoutExporter.swift`
- Implement `nonisolated enum WorkoutExporter`:
  - `static func makeJSON(bundle: WorkoutLoadBundle, rangeDays: Int, includeTimeSeries: Bool, includeVO2Max: Bool, includeRoutePoints: Bool, timeZone: TimeZone) -> String`
  - `static func summaryStats(bundle: WorkoutLoadBundle) -> WorkoutUISummary` (for UI tiles).
  - When `includeVO2Max == false`, omit `vo2_max_samples` and `latest_vo2_max_ml_kg_min` (or encode `null`/`[]`) so the export can be used for blind/independent VO2 max estimation.
  - Implement **interval-weighted HR zone fallback** when native iOS 27+ `zoneGroupsByType` is unavailable:
    - Respect `.pause`/`.resume` intervals.
    - Cap gap between consecutive HR samples at 15s.
    - Support Karvonen HRR (if `restingHeartRate` + `maxHR` known) and `%MaxHR` fallback.
  - Implement **derived cardio metrics**:
    - Pace (`sec/km` and `mm:ss/km`), Edwards TRIMP, Efficiency Factor, Aerobic Decoupling % (first-half vs second-half EF drift for workouts >= 20 min with speed/power + HR).
  - Implement **daily context aggregation** grouped by local calendar day (`YYYY-MM-DD`).

### Step 5: Refactor UI into `TabView` (`ContentView.swift`, `SharedComponents.swift`, `WorkoutsView.swift`)
- Extract shared UI helpers (`ExportPanelCard`, `MetricTile`, `StatusBadge`, `JSONPreviewBox`, `JSONExportFile`) into `HealthExport/SharedComponents.swift`.
- Update `HealthExport/ContentView.swift` to wrap the existing Sleep view (renamed `SleepExportView`) and `WorkoutsView` in a native two-tab `TabView` (`Sleep` with `moon.stars.fill`, `Workouts` with `figure.run`), each with its own `NavigationStack`.
- Create `HealthExport/WorkoutsView.swift` following Section 4.3:
  - **Health Access & Range Card:** `StatusBadge`, iOS 27+ limited-history warning, preset range picker (`7d`, `14d`, `30d`, `90d`, `Custom` with `Stepper` `1...365`), and `Load Workouts` button.
  - **Cardio & VO2 Max Summary Card:** 2×2 `MetricTile` grid, 5-zone color-coded distribution bar + legend, and expandable loaded workouts list.
  - **JSON Export Card (File + Clipboard only, NO webhook):**
    - Prominent `Save JSON` (`fileExporter` -> `health-workouts-\(date)-\(rangeDays)d.json`) + `Copy` buttons and payload size badge.
    - `Export Options` disclosure group: `Include HR/speed/power time-series` (default `true`), `Include Apple VO2 Max` (default `true`), `Include GPS route points` (default `false`).
  - **JSON Preview Card:** Expandable `Full JSON Preview` (`JSONPreviewBox`).

### Step 6: Register New Files in `HealthExport.xcodeproj`
- Ensure `WorkoutModels.swift`, `WorkoutExporter.swift`, `SharedComponents.swift`, and `WorkoutsView.swift` are included in the `HealthExport` target in `HealthExport.xcodeproj/project.pbxproj`.
  - *Note for implementing agent:* Check if `project.pbxproj` uses `PBXFileSystemSynchronizedRootGroup` (Xcode 16+ default); if so, files placed under `HealthExport/` are automatically included in the target. If not, add them to `PBXBuildFile` and `PBXSourcesBuildPhase`.

---

## 6. Verification Plan

1. **Build Verification:**
   - Build for iOS 26.2+ (`xcodebuild -project HealthExport.xcodeproj -scheme HealthExport -destination 'generic/platform=iOS' build`).
   - Verify no Swift 6 concurrency warnings/errors (`nonisolated`, `Sendable`, `@MainActor`).
2. **Logic Verification (Unit Tests / Playground):**
   - Test `WorkoutExporter` HR zone fallback calculation (verify total zone seconds <= active workout duration, pause gaps excluded, boundaries match).
   - Test Aerobic Decoupling calculation on synthetic first-half vs second-half HR/speed series.
   - Test JSON serialization produces valid UTF-8 JSON with expected snake_case keys and no `NaN`/`Infinity` values (guard `Double.isFinite` before encoding!).
3. **Real-Device Verification (iPhone + Apple Watch):**
   - Grant HealthKit workout + heart rate + VO2 max read permissions.
   - Load last 7 / 30 days of workouts (e.g., an outdoor run and an indoor cardio session).
   - Verify `heart_rate_zones` matches Apple Fitness app (when on iOS 27+) or closely aligns (via fallback).
   - Verify `vo2_max_samples`, `hr_recovery_1min_bpm`, `effort_score`, and running dynamics populate when present in Apple Health.
   - Save `.json` via iOS Files (`fileExporter`) and inspect output.
   - Regression check: Switch to `Sleep` tab and verify Sleep load/export/webhook still works unchanged.
