//
//  WorkoutExporterTests.swift
//  HealthExportTests
//

import Foundation
import HealthKit
import Testing
@testable import HealthExport

@Suite("WorkoutExporter & WorkoutModels")
struct WorkoutExporterTests {
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let baseDate = Date(timeIntervalSince1970: 1_767_000_000)

    // MARK: - Mappers

    @Test("WorkoutActivityTypeMapper maps activity types, display names, SF symbols, events, sex, and VO2 test types")
    func activityTypeMapper() {
        #expect(WorkoutActivityTypeMapper.name(for: .running) == "running")
        #expect(WorkoutActivityTypeMapper.name(for: .cycling) == "cycling")
        #expect(WorkoutActivityTypeMapper.name(for: .swimming) == "swimming")
        #expect(WorkoutActivityTypeMapper.name(for: .highIntensityIntervalTraining) == "highIntensityIntervalTraining")
        #expect(WorkoutActivityTypeMapper.name(for: .traditionalStrengthTraining) == "traditionalStrengthTraining")
        #expect(WorkoutActivityTypeMapper.name(for: .other) == "other")

        #expect(WorkoutActivityTypeMapper.displayName(for: "highIntensityIntervalTraining") == "HIIT")
        #expect(WorkoutActivityTypeMapper.displayName(for: "running") == "Running")
        #expect(WorkoutActivityTypeMapper.displayName(for: "custom_sport") == "Custom Sport")

        #expect(WorkoutActivityTypeMapper.sfSymbol(for: "running") == "figure.run")
        #expect(WorkoutActivityTypeMapper.sfSymbol(for: "cycling") == "figure.outdoor.cycle")
        #expect(WorkoutActivityTypeMapper.sfSymbol(for: "swimming") == "figure.pool.swim")
        #expect(WorkoutActivityTypeMapper.sfSymbol(for: "unknown_sport") == "figure.mixed.cardio")

        #expect(WorkoutActivityTypeMapper.eventTypeName(for: .pause) == "pause")
        #expect(WorkoutActivityTypeMapper.eventTypeName(for: .resume) == "resume")
        #expect(WorkoutActivityTypeMapper.eventTypeName(for: .motionPaused) == "motion_paused")
        #expect(WorkoutActivityTypeMapper.eventTypeName(for: .motionResumed) == "motion_resumed")
        #expect(WorkoutActivityTypeMapper.eventTypeName(for: .lap) == "lap")

        #expect(WorkoutActivityTypeMapper.biologicalSexName(for: .female) == "female")
        #expect(WorkoutActivityTypeMapper.biologicalSexName(for: .male) == "male")
        #expect(WorkoutActivityTypeMapper.biologicalSexName(for: .other) == "other")
        #expect(WorkoutActivityTypeMapper.biologicalSexName(for: .notSet) == nil)

        #expect(WorkoutActivityTypeMapper.vo2MaxTestTypeName(for: HKVO2MaxTestType.maxExercise.rawValue) == "max_exercise")
        #expect(WorkoutActivityTypeMapper.vo2MaxTestTypeName(for: HKVO2MaxTestType.predictionSubMaxExercise.rawValue) == "prediction_sub_max_exercise")
        #expect(WorkoutActivityTypeMapper.vo2MaxTestTypeName(for: HKVO2MaxTestType.predictionNonExercise.rawValue) == "prediction_non_exercise")
        #expect(WorkoutActivityTypeMapper.vo2MaxTestTypeName(for: 999) == "unknown(999)")
    }

    // MARK: - Pace Formatting

    @Test("formatPace formats valid seconds per km and rejects non-finite or non-positive inputs")
    func paceFormatting() {
        #expect(WorkoutExporter.formatPace(secondsPerKm: 335.3) == "5:35/km")
        #expect(WorkoutExporter.formatPace(secondsPerKm: 300.0) == "5:00/km")
        #expect(WorkoutExporter.formatPace(secondsPerKm: nil) == nil)
        #expect(WorkoutExporter.formatPace(secondsPerKm: 0) == nil)
        #expect(WorkoutExporter.formatPace(secondsPerKm: .nan) == nil)
        #expect(WorkoutExporter.formatPace(secondsPerKm: .infinity) == nil)
    }

    // MARK: - Pause Interval Extraction

    @Test("extractPauseIntervals pairs independent pause and motion_paused events and merges overlaps")
    func pauseIntervalExtraction() {
        let events: [RawWorkoutEvent] = [
            // Instantaneous manual pause at t+100 .. resume at t+160
            makeEvent(type: "pause", startOffset: 100, endOffset: 100),
            // Interleaved motion pause at t+140 .. motion_resumed at t+200 (overlaps manual pause -> merges to [100, 200])
            makeEvent(type: "motion_paused", startOffset: 140, endOffset: 140),
            makeEvent(type: "resume", startOffset: 160, endOffset: 160),
            makeEvent(type: "motion_resumed", startOffset: 200, endOffset: 200),
            // Unclosed pause at t+500 -> runs until workout end (t+600)
            makeEvent(type: "pause", startOffset: 500, endOffset: 500)
        ]

        let workout = makeWorkout(durationSeconds: 400, elapsedSeconds: 600, events: events)
        let pauses = WorkoutExporter.extractPauseIntervals(from: workout)

        #expect(pauses == [
            DateInterval(start: baseDate.addingTimeInterval(100), end: baseDate.addingTimeInterval(200)),
            DateInterval(start: baseDate.addingTimeInterval(500), end: baseDate.addingTimeInterval(600))
        ])
    }

    // MARK: - Heart Rate Zones (Native & Fallback)

    @Test("resolveHeartRateZones prefers iOS 27+ native zones when non-zero")
    func nativeHeartRateZonesPreferred() throws {
        let native = RawWorkoutZoneGroup(
            source: "apple_native",
            zones: [
                RawWorkoutZone(zone: 1, minBPM: nil, maxBPM: 135, durationSeconds: 100),
                RawWorkoutZone(zone: 2, minBPM: 135, maxBPM: 148, durationSeconds: 600),
                RawWorkoutZone(zone: 3, minBPM: 148, maxBPM: 161, durationSeconds: 200),
                RawWorkoutZone(zone: 4, minBPM: 161, maxBPM: 174, durationSeconds: 100),
                RawWorkoutZone(zone: 5, minBPM: 174, maxBPM: nil, durationSeconds: 0)
            ]
        )

        let workout = makeWorkout(
            durationSeconds: 1000,
            elapsedSeconds: 1000,
            nativeZones: native
        )
        let resolved = try #require(
            WorkoutExporter.resolveHeartRateZones(
                for: workout,
                profile: AthleteProfileContext(ageYears: 32, latestRestingHeartRateBPM: 52),
                observedMaxHR: 180
            )
        )

        #expect(resolved.source == "apple_native")
        try #require(resolved.zones.count == 5)
        #expect(resolved.zones[1].seconds == 600)
        #expect(resolved.zones[1].percent == 60.0)
        #expect(resolved.zones[4].seconds == 0)
    }

    @Test("resolveHeartRateZones computes Karvonen HRR zones, excludes pauses, caps 15s gaps, and never exceeds active duration")
    func karvonenFallbackExcludesPausesAndCapsGaps() throws {
        // Age 32 -> Tanaka maxHR = 208 - 0.7 * 32 = 185.6, RHR = 52 -> HRR = 133.6
        // Thresholds: Z1 < 132.2, Z2 [132.2, 145.5), Z3 [145.5, 158.9), Z4 [158.9, 172.2), Z5 >= 172.2
        let profile = AthleteProfileContext(ageYears: 32, latestRestingHeartRateBPM: 52.0)

        // Active duration 60s, elapsed 120s with a 60s pause in [30, 90]:
        // t=0:   120 bpm (Z1) -> runs 10s until t=10
        // t=10:  140 bpm (Z2) -> runs 10s until t=20
        // t=20:  140 bpm (Z2) -> truncated at pause start t=30 (10s)
        // t=50:  175 bpm (Z5) -> inside pause [30, 90] -> 0s attributed!
        // t=90:  150 bpm (Z3) -> next sample at t=115 (gap 25s -> capped at 15s!)
        // t=115: 165 bpm (Z4) -> last sample runs 5s until endDate t=120
        // Total active attributed = 10 + 10 + 10 + 0 + 15 + 5 = 50s <= active duration 60s.
        let hrSeries = [
            RawHeartRatePoint(timestamp: baseDate.addingTimeInterval(0), bpm: 120),
            RawHeartRatePoint(timestamp: baseDate.addingTimeInterval(10), bpm: 140),
            RawHeartRatePoint(timestamp: baseDate.addingTimeInterval(20), bpm: 140),
            RawHeartRatePoint(timestamp: baseDate.addingTimeInterval(50), bpm: 175),
            RawHeartRatePoint(timestamp: baseDate.addingTimeInterval(90), bpm: 150),
            RawHeartRatePoint(timestamp: baseDate.addingTimeInterval(115), bpm: 165)
        ]
        let pauses = [
            makeEvent(type: "pause", startOffset: 30, endOffset: 30),
            makeEvent(type: "resume", startOffset: 90, endOffset: 90)
        ]
        let workout = makeWorkout(
            durationSeconds: 60,
            elapsedSeconds: 120,
            maxHeartRateBPM: 175,
            events: pauses,
            heartRateSeries: hrSeries
        )

        let resolved = try #require(
            WorkoutExporter.resolveHeartRateZones(
                for: workout,
                profile: profile,
                observedMaxHR: 175
            )
        )

        #expect(resolved.source == "karvonen_hrr")
        try #require(resolved.zones.count == 5)
        #expect(resolved.zones[0].min_bpm == nil)
        #expect(resolved.zones[0].max_bpm == 132.2)
        #expect(resolved.zones[1].min_bpm == 132.2)
        #expect(resolved.zones[1].max_bpm == 145.5)
        #expect(resolved.zones[2].min_bpm == 145.5)
        #expect(resolved.zones[2].max_bpm == 158.9)
        #expect(resolved.zones[3].min_bpm == 158.9)
        #expect(resolved.zones[3].max_bpm == 172.2)
        #expect(resolved.zones[4].min_bpm == 172.2)
        #expect(resolved.zones[4].max_bpm == nil)

        #expect(resolved.zones[0].seconds == 10)
        #expect(resolved.zones[1].seconds == 20)
        #expect(resolved.zones[2].seconds == 15)
        #expect(resolved.zones[3].seconds == 5)
        #expect(resolved.zones[4].seconds == 0)

        let totalZoneSeconds = resolved.zones.reduce(0) { $0 + $1.seconds }
        #expect(totalZoneSeconds == 50)
        #expect(totalZoneSeconds <= Int(workout.durationSeconds))
    }

    @Test("resolveHeartRateZones falls back to percent_max_hr when resting HR is unavailable")
    func percentMaxHRFallback() throws {
        // Age 40 -> Tanaka maxHR = 208 - 28 = 180.0
        // 60%=108, 70%=126, 80%=144, 90%=162
        let profile = AthleteProfileContext(ageYears: 40, latestRestingHeartRateBPM: nil)
        let hrSeries = [
            RawHeartRatePoint(timestamp: baseDate.addingTimeInterval(0), bpm: 130),
            RawHeartRatePoint(timestamp: baseDate.addingTimeInterval(10), bpm: 135)
        ]
        let workout = makeWorkout(
            durationSeconds: 15,
            elapsedSeconds: 15,
            maxHeartRateBPM: 135,
            heartRateSeries: hrSeries
        )

        let resolved = try #require(
            WorkoutExporter.resolveHeartRateZones(for: workout, profile: profile, observedMaxHR: 135)
        )
        #expect(resolved.source == "percent_max_hr")
        try #require(resolved.zones.count == 5)
        #expect(resolved.zones[1].min_bpm == 108.0)
        #expect(resolved.zones[1].max_bpm == 126.0)
        #expect(resolved.zones[2].seconds == 15)
    }

    @Test("Fallback heart rate zones preserve rounded active time across fractional buckets")
    func fallbackZoneRoundingPreservesTotal() throws {
        let readings = [100.0, 120.0, 140.0, 160.0, 180.0]
        let series = readings.enumerated().map { index, bpm in
            RawHeartRatePoint(timestamp: baseDate.addingTimeInterval(0.7 * Double(index)), bpm: bpm)
        }
        let workout = makeWorkout(
            durationSeconds: 1.4,
            elapsedSeconds: 4,
            heartRateSeries: series
        )

        let resolved = try #require(
            WorkoutExporter.resolveHeartRateZones(
                for: workout,
                profile: AthleteProfileContext(),
                observedMaxHR: 200
            )
        )
        #expect(resolved.zones.map(\.seconds).reduce(0, +) == 1)
    }

    // MARK: - Aerobic Decoupling

    @Test("computeAerobicDecouplingPercent returns nil for workouts shorter than 20 minutes")
    func decouplingSkippedForShortWorkouts() {
        let hrSeries = (0..<10).map { idx in
            RawHeartRatePoint(timestamp: baseDate.addingTimeInterval(Double(idx * 60)), bpm: 150)
        }
        let speedSeries = (0..<10).map { idx in
            RawSpeedPoint(timestamp: baseDate.addingTimeInterval(Double(idx * 60)), speedMetersPerSecond: 3.0)
        }
        let workout = makeWorkout(
            durationSeconds: 15 * 60,
            elapsedSeconds: 15 * 60,
            heartRateSeries: hrSeries,
            speedSeries: speedSeries
        )
        #expect(WorkoutExporter.computeAerobicDecouplingPercent(workout: workout) == nil)
    }

    @Test("computeAerobicDecouplingPercent detects first-half vs second-half cardiac drift on steady-state run")
    func decouplingMatchesExpectedFormula() throws {
        // 30-minute steady run at 3.0 m/s.
        // First half (0..14 min): HR 145 bpm -> EF1 = 3.0 / 145
        // Second half (15..29 min): HR 152 bpm -> EF2 = 3.0 / 152
        // Expected decoupling = ((EF1 - EF2) / EF1) * 100 = (1 - 145/152) * 100 = 4.6%
        var hrSeries: [RawHeartRatePoint] = []
        var speedSeries: [RawSpeedPoint] = []
        for minute in 0..<30 {
            let timestamp = baseDate.addingTimeInterval(Double(minute * 60))
            let bpm: Double = minute < 15 ? 145.0 : 152.0
            hrSeries.append(RawHeartRatePoint(timestamp: timestamp, bpm: bpm))
            speedSeries.append(RawSpeedPoint(timestamp: timestamp, speedMetersPerSecond: 3.0))
        }

        let workout = makeWorkout(
            durationSeconds: 30 * 60,
            elapsedSeconds: 30 * 60,
            heartRateSeries: hrSeries,
            speedSeries: speedSeries
        )

        let decoupling = try #require(WorkoutExporter.computeAerobicDecouplingPercent(workout: workout))
        #expect(decoupling == 4.6)
    }

    // MARK: - Full JSON Serialization, Toggles & Safety

    @Test("makeJSON produces valid workouts_cardio v1.0 JSON, honors blind VO2 max & route/series toggles, aggregates daily context, and sanitizes NaN/Infinity")
    func fullJSONExportTogglesAndSanitization() throws {
        let day1Morning = try utcDate("2026-12-27T08:00:00Z")
        let day1Evening = try utcDate("2026-12-27T18:00:00Z")
        let day2Morning = try utcDate("2026-12-28T07:30:00Z")

        let workout = makeWorkout(
            startDate: day2Morning,
            durationSeconds: 30 * 60,
            elapsedSeconds: 30 * 60,
            distanceMeters: 6000,
            activeEnergyKcal: 450,
            averageSpeedMetersPerSecond: 3.33,
            averageHeartRateBPM: 150,
            minHeartRateBPM: 120,
            maxHeartRateBPM: 170,
            elevationAscendedMeters: .nan, // Must be sanitized, never crash JSONEncoder
            weatherTemperatureCelsius: .infinity, // Must be sanitized
            nativeZones: RawWorkoutZoneGroup(
                source: "apple_native",
                zones: [
                    RawWorkoutZone(zone: 1, minBPM: nil, maxBPM: 130, durationSeconds: 180),
                    RawWorkoutZone(zone: 2, minBPM: 130, maxBPM: 145, durationSeconds: 1080),
                    RawWorkoutZone(zone: 3, minBPM: 145, maxBPM: 160, durationSeconds: 360),
                    RawWorkoutZone(zone: 4, minBPM: 160, maxBPM: 175, durationSeconds: 180),
                    RawWorkoutZone(zone: 5, minBPM: 175, maxBPM: nil, durationSeconds: 0)
                ]
            ),
            heartRateSeries: [
                RawHeartRatePoint(timestamp: day2Morning, bpm: 135),
                RawHeartRatePoint(timestamp: day2Morning.addingTimeInterval(60), bpm: .nan)
            ],
            speedSeries: [
                RawSpeedPoint(timestamp: day2Morning, speedMetersPerSecond: 3.3)
            ],
            powerSeries: [
                RawPowerPoint(timestamp: day2Morning, watts: 260)
            ],
            routePoints: [
                RawRoutePoint(timestamp: day2Morning, latitude: 59.437, longitude: 24.7536, altitudeMeters: 12.0, speedMetersPerSecond: 3.3, horizontalAccuracyMeters: 5.0),
                RawRoutePoint(timestamp: day2Morning.addingTimeInterval(5), latitude: .nan, longitude: 24.754, altitudeMeters: nil, speedMetersPerSecond: nil, horizontalAccuracyMeters: nil)
            ]
        )

        let bundle = WorkoutLoadBundle(
            workouts: [workout],
            vo2MaxSamples: [
                RawVO2MaxSample(
                    uuid: "vo2-1",
                    date: day1Morning,
                    valueMlKgMin: 48.2,
                    sourceName: "Apple Watch",
                    testType: "prediction_sub_max_exercise"
                )
            ],
            lowCardioFitnessEvents: [
                RawLowCardioFitnessEvent(
                    uuid: "low-1",
                    startDate: day1Morning,
                    endDate: day1Morning,
                    valueRaw: 1,
                    sourceName: "Apple Watch"
                )
            ],
            dailyContext: RawDailyContextCollection(
                restingHeartRate: [
                    RawDailyContextSample(date: day1Morning, value: 50),
                    RawDailyContextSample(date: day1Evening, value: 54)
                ],
                hrvSDNN: [
                    RawDailyContextSample(date: day1Morning, value: 60),
                    RawDailyContextSample(date: day1Evening, value: 70)
                ],
                exerciseMinutes: [
                    RawDailyContextSample(date: day1Morning, value: 20),
                    RawDailyContextSample(date: day1Evening, value: 25)
                ],
                bodyMassKg: [
                    RawDailyContextSample(date: day1Morning, value: 76.0),
                    RawDailyContextSample(date: day1Evening, value: 76.4)
                ]
            ),
            athleteProfile: AthleteProfileContext(
                ageYears: 32,
                biologicalSex: "male",
                latestBodyMassKg: 76.4,
                latestRestingHeartRateBPM: 52.0,
                latestVO2MaxMlKgMin: 48.2
            ),
            loadedRangeDays: 30,
            loadedAt: day2Morning
        )

        // 1. Blind VO2 max mode + time series disabled + routes disabled
        let blindJSON = try WorkoutExporter.makeJSON(
            bundle: bundle,
            includeTimeSeries: false,
            includeVO2Max: false,
            includeRoutePoints: false,
            timeZone: utc
        )
        let blindRoot = try parseJSON(blindJSON)
        #expect(blindRoot["export_version"] as? String == "1.0")
        #expect(blindRoot["export_type"] as? String == "workouts_cardio")
        #expect(blindRoot["generated_at"] as? String == "2026-12-28T07:30:00Z")

        let blindProfile = try #require(blindRoot["athlete_profile"] as? [String: Any])
        #expect(blindProfile["latest_vo2_max_ml_kg_min"] is NSNull)
        #expect((blindRoot["vo2_max_samples"] as? [Any])?.isEmpty == true)
        #expect((blindRoot["low_cardio_fitness_events"] as? [Any])?.isEmpty == true)

        let blindWorkouts = try #require(blindRoot["workouts"] as? [[String: Any]])
        let firstWorkout = try #require(blindWorkouts.first)
        #expect(firstWorkout["heart_rate_series"] is NSNull)
        #expect(firstWorkout["speed_series"] is NSNull)
        #expect(firstWorkout["power_series"] is NSNull)
        #expect(firstWorkout["route_points"] is NSNull)

        // Verify derived metrics (Edwards TRIMP = 3*1 + 18*2 + 6*3 + 3*4 = 3 + 36 + 18 + 12 = 69.0)
        let derived = try #require(firstWorkout["derived"] as? [String: Any])
        #expect(derived["edwards_trimp"] as? Double == 69.0)
        #expect(derived["zone_1_2_percent"] as? Double == 70.0)
        #expect(derived["zone_3_percent"] as? Double == 20.0)
        #expect(derived["zone_4_5_percent"] as? Double == 10.0)

        // Verify daily context aggregation on 2026-12-27 (mean RHR=52, mean HRV=65, SUM exercise_minutes=45, latest body_mass=76.4)
        let dailyContext = try #require(blindRoot["daily_context"] as? [[String: Any]])
        try #require(dailyContext.count == 1)
        #expect(dailyContext[0]["date"] as? String == "2026-12-27")
        #expect(dailyContext[0]["resting_hr_bpm"] as? Double == 52.0)
        #expect(dailyContext[0]["hrv_sdnn_ms"] as? Double == 65.0)
        #expect(dailyContext[0]["exercise_minutes"] as? Int == 45)
        #expect(dailyContext[0]["body_mass_kg"] as? Double == 76.4)

        // 2. Full mode (VO2 max + time series + GPS route enabled)
        let fullJSON = try WorkoutExporter.makeJSON(
            bundle: bundle,
            includeTimeSeries: true,
            includeVO2Max: true,
            includeRoutePoints: true,
            timeZone: utc
        )
        let fullRoot = try parseJSON(fullJSON)
        let fullProfile = try #require(fullRoot["athlete_profile"] as? [String: Any])
        #expect(fullProfile["latest_vo2_max_ml_kg_min"] as? Double == 48.2)
        #expect((fullRoot["vo2_max_samples"] as? [[String: Any]])?.count == 1)
        #expect((fullRoot["low_cardio_fitness_events"] as? [[String: Any]])?.count == 1)

        let fullWorkouts = try #require(fullRoot["workouts"] as? [[String: Any]])
        let fullWorkout = try #require(fullWorkouts.first)
        // NaN HR point and NaN route point are filtered out cleanly
        #expect((fullWorkout["heart_rate_series"] as? [[String: Any]])?.count == 1)
        #expect((fullWorkout["speed_series"] as? [[String: Any]])?.count == 1)
        #expect((fullWorkout["power_series"] as? [[String: Any]])?.count == 1)
        #expect((fullWorkout["route_points"] as? [[String: Any]])?.count == 1)
    }

    // MARK: - UI Summary Stats

    @Test("summaryStats aggregates period totals, 5-zone percentages, and sorts workouts newest-first")
    func summaryStatsAggregationAndSorting() {
        let older = makeWorkout(
            uuid: "w-older",
            startDate: baseDate,
            durationSeconds: 1800,
            elapsedSeconds: 1800,
            distanceMeters: 5000,
            activeEnergyKcal: 350,
            nativeZones: RawWorkoutZoneGroup(
                source: "apple_native",
                zones: [
                    RawWorkoutZone(zone: 1, minBPM: nil, maxBPM: 130, durationSeconds: 0),
                    RawWorkoutZone(zone: 2, minBPM: 130, maxBPM: 145, durationSeconds: 1500),
                    RawWorkoutZone(zone: 3, minBPM: 145, maxBPM: 160, durationSeconds: 300),
                    RawWorkoutZone(zone: 4, minBPM: 160, maxBPM: 175, durationSeconds: 0),
                    RawWorkoutZone(zone: 5, minBPM: 175, maxBPM: nil, durationSeconds: 0)
                ]
            )
        )
        let newer = makeWorkout(
            uuid: "w-newer",
            startDate: baseDate.addingTimeInterval(86_400),
            durationSeconds: 1200,
            elapsedSeconds: 1200,
            distanceMeters: 3000,
            activeEnergyKcal: 250,
            effortScore: 7.5,
            nativeZones: RawWorkoutZoneGroup(
                source: "apple_native",
                zones: [
                    RawWorkoutZone(zone: 1, minBPM: nil, maxBPM: 130, durationSeconds: 0),
                    RawWorkoutZone(zone: 2, minBPM: 130, maxBPM: 145, durationSeconds: 600),
                    RawWorkoutZone(zone: 3, minBPM: 145, maxBPM: 160, durationSeconds: 0),
                    RawWorkoutZone(zone: 4, minBPM: 160, maxBPM: 175, durationSeconds: 600),
                    RawWorkoutZone(zone: 5, minBPM: 175, maxBPM: nil, durationSeconds: 0)
                ]
            )
        )

        let bundle = WorkoutLoadBundle(
            workouts: [older, newer],
            athleteProfile: AthleteProfileContext(latestVO2MaxMlKgMin: 49.6)
        )
        let summary = WorkoutExporter.summaryStats(bundle: bundle)

        #expect(summary.workoutCount == 2)
        #expect(summary.totalDurationSeconds == 3000)
        #expect(summary.totalDistanceMeters == 8000)
        #expect(summary.totalActiveEnergyKcal == 600)
        #expect(summary.latestVO2MaxMlKgMin == 49.6)
        #expect(summary.items.map(\.id) == ["w-newer", "w-older"])
        #expect(summary.items.first?.effortScore == 7.5)

        // Z2 = 2100/3000 = 70%, Z4+Z5 = 600/3000 = 20%
        #expect(summary.zoneTotals.totalSeconds == 3000)
        #expect(summary.zoneTotals.z2Percent == 70.0)
        #expect(summary.zoneTotals.z45Percent == 20.0)
        #expect(WorkoutZoneTotals.empty.z2Percent == nil)
        #expect(WorkoutZoneTotals.empty.z45Percent == nil)
    }

    // MARK: - Helpers

    private func utcDate(_ iso: String) throws -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return try #require(formatter.date(from: iso))
    }

    private func makeEvent(type: String, startOffset: TimeInterval, endOffset: TimeInterval) -> RawWorkoutEvent {
        RawWorkoutEvent(
            typeName: type,
            typeRaw: 0,
            startDate: baseDate.addingTimeInterval(startOffset),
            endDate: baseDate.addingTimeInterval(endOffset),
            durationSeconds: max(0, endOffset - startOffset),
            metadataSummary: nil
        )
    }

    private func makeWorkout(
        uuid: String = UUID().uuidString,
        activityTypeName: String = "running",
        startDate: Date? = nil,
        durationSeconds: TimeInterval,
        elapsedSeconds: TimeInterval,
        distanceMeters: Double? = nil,
        activeEnergyKcal: Double? = nil,
        averageSpeedMetersPerSecond: Double? = nil,
        averageHeartRateBPM: Double? = nil,
        minHeartRateBPM: Double? = nil,
        maxHeartRateBPM: Double? = nil,
        effortScore: Double? = nil,
        elevationAscendedMeters: Double? = nil,
        weatherTemperatureCelsius: Double? = nil,
        nativeZones: RawWorkoutZoneGroup? = nil,
        events: [RawWorkoutEvent] = [],
        heartRateSeries: [RawHeartRatePoint] = [],
        speedSeries: [RawSpeedPoint] = [],
        powerSeries: [RawPowerPoint] = [],
        routePoints: [RawRoutePoint]? = nil
    ) -> RawWorkoutSample {
        let start = startDate ?? baseDate
        return RawWorkoutSample(
            uuid: uuid,
            activityTypeRaw: HKWorkoutActivityType.running.rawValue,
            activityTypeName: activityTypeName,
            isIndoor: false,
            startDate: start,
            endDate: start.addingTimeInterval(elapsedSeconds),
            durationSeconds: durationSeconds,
            elapsedSeconds: elapsedSeconds,
            sourceName: "Apple Watch",
            sourceBundleIdentifier: "com.apple.workout",
            sourceVersion: "1.0",
            deviceName: "Apple Watch",
            deviceModel: "Watch",
            distanceMeters: distanceMeters,
            activeEnergyKcal: activeEnergyKcal,
            basalEnergyKcal: nil,
            elevationAscendedMeters: elevationAscendedMeters,
            elevationDescendedMeters: nil,
            averageSpeedMetersPerSecond: averageSpeedMetersPerSecond,
            maximumSpeedMetersPerSecond: nil,
            averageHeartRateBPM: averageHeartRateBPM,
            minHeartRateBPM: minHeartRateBPM,
            maxHeartRateBPM: maxHeartRateBPM,
            heartRateRecoveryOneMinuteBPM: nil,
            effortScore: effortScore,
            estimatedEffortScore: nil,
            averageMETs: nil,
            runningPowerAvgWatts: nil,
            runningStrideLengthAvgMeters: nil,
            runningVerticalOscillationAvgCm: nil,
            runningGroundContactTimeAvgMs: nil,
            stepCount: nil,
            cadenceAvgSPM: nil,
            cyclingPowerAvgWatts: nil,
            cyclingCadenceAvgRPM: nil,
            weatherTemperatureCelsius: weatherTemperatureCelsius,
            weatherHumidityPercent: nil,
            nativeHeartRateZoneGroup: nativeZones,
            activities: [],
            events: events,
            heartRateSeries: heartRateSeries,
            speedSeries: speedSeries,
            powerSeries: powerSeries,
            routePoints: routePoints
        )
    }

    private func parseJSON(_ json: String) throws -> [String: Any] {
        let data = Data(json.utf8)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
