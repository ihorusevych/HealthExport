//
//  WorkoutExporter.swift
//  HealthExport
//
//  Deterministic JSON exporter for workouts, heart rate zones, VO2 max,
//  readiness context, and derived cardio metrics.
//

import Foundation
import OSLog

nonisolated enum WorkoutExporter {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.podillya.HealthExport",
        category: "WorkoutExport"
    )

    /// Maximum time interval attributed to a single heart rate sample in fallback zone calculation.
    private static let maxHeartRateSampleGapSeconds: TimeInterval = 15.0
    /// Minimum active workout duration (20 minutes) required to compute aerobic decoupling.
    private static let minDecouplingDurationSeconds: TimeInterval = 20 * 60

    // MARK: - Public API

    /// Serializes a loaded workout bundle to pretty-printed UTF-8 JSON matching the `workouts_cardio` v1.0 schema.
    static func makeJSON(
        bundle: WorkoutLoadBundle,
        rangeDays: Int,
        includeTimeSeries: Bool,
        includeVO2Max: Bool,
        includeRoutePoints: Bool,
        timeZone: TimeZone = .current
    ) -> String {
        let now = Date()
        let utcFormatter = makeUTCISOFormatter()

        let observedMaxHR = bundle.workouts.compactMap(\.maxHeartRateBPM).filter(\.isFinite).max()
        let fallbackZoneSpec = buildFallbackZoneSpec(
            profile: bundle.athleteProfile,
            observedMaxHR: observedMaxHR
        )

        // Determine athlete profile preferred HR zones (native iOS 27 config preferred, fallback otherwise).
        let preferredZonesSource: String?
        let preferredZonesOut: [PreferredZoneOut]
        if bundle.athleteProfile.preferredHeartRateZones.isEmpty == false {
            preferredZonesSource = bundle.athleteProfile.preferredHeartRateZonesSource ?? "apple_native"
            preferredZonesOut = bundle.athleteProfile.preferredHeartRateZones.map { zone in
                PreferredZoneOut(
                    zone: zone.zone,
                    min_bpm: rounded1(zone.minBPM),
                    max_bpm: rounded1(zone.maxBPM)
                )
            }
        } else if let fallbackZoneSpec {
            preferredZonesSource = fallbackZoneSpec.source
            preferredZonesOut = fallbackZoneSpec.zones.map { zone in
                PreferredZoneOut(
                    zone: zone.zone,
                    min_bpm: rounded1(zone.minBPM),
                    max_bpm: rounded1(zone.maxBPM)
                )
            }
        } else {
            preferredZonesSource = nil
            preferredZonesOut = []
        }

        let athleteProfileOut = AthleteProfileOut(
            age_years: bundle.athleteProfile.ageYears,
            biological_sex: bundle.athleteProfile.biologicalSex,
            latest_body_mass_kg: rounded1(bundle.athleteProfile.latestBodyMassKg),
            latest_resting_hr_bpm: rounded1(bundle.athleteProfile.latestRestingHeartRateBPM),
            latest_vo2_max_ml_kg_min: includeVO2Max ? rounded1(bundle.athleteProfile.latestVO2MaxMlKgMin) : nil,
            latest_cycling_ftp_w: rounded1(bundle.athleteProfile.latestCyclingFTPWatts),
            preferred_hr_zones_source: preferredZonesSource,
            preferred_hr_zones: preferredZonesOut
        )

        let vo2SamplesOut: [VO2MaxSampleOut] = includeVO2Max
            ? bundle.vo2MaxSamples.compactMap { sample in
                guard let value = rounded1(sample.valueMlKgMin) else { return nil }
                return VO2MaxSampleOut(
                    uuid: sample.uuid,
                    date: utcFormatter.string(from: sample.date),
                    value_ml_kg_min: value,
                    source_name: sample.sourceName,
                    test_type: sample.testType
                )
            }
            : []

        let lowCardioEventsOut: [LowCardioFitnessEventOut] = includeVO2Max
            ? bundle.lowCardioFitnessEvents.map { event in
                LowCardioFitnessEventOut(
                    uuid: event.uuid,
                    start_date: utcFormatter.string(from: event.startDate),
                    end_date: utcFormatter.string(from: event.endDate),
                    value_raw: event.valueRaw,
                    source_name: event.sourceName
                )
            }
            : []

        let dailyContextOut = buildDailyContext(
            from: bundle.dailyContext,
            timeZone: timeZone
        )

        var totalDurationSeconds = 0
        var totalDistanceMeters = 0.0
        var totalActiveEnergyKcal = 0.0
        var zoneTotals = [1: 0, 2: 0, 3: 0, 4: 0, 5: 0]

        var workoutsOut: [WorkoutOut] = []
        workoutsOut.reserveCapacity(bundle.workouts.count)

        for workout in bundle.workouts {
            let resolvedZones = resolveHeartRateZones(
                for: workout,
                profile: bundle.athleteProfile,
                observedMaxHR: observedMaxHR
            )

            let durationSec = max(0, Int(workout.durationSeconds.rounded()))
            let elapsedSec = max(0, Int(workout.elapsedSeconds.rounded()))
            totalDurationSeconds += durationSec
            if let dist = finitePositive(workout.distanceMeters) {
                totalDistanceMeters += dist
            }
            if let kcal = finitePositive(workout.activeEnergyKcal) {
                totalActiveEnergyKcal += kcal
            }

            if let resolvedZones {
                for zone in resolvedZones.zones where (1...5).contains(zone.zone) {
                    zoneTotals[zone.zone, default: 0] += zone.seconds
                }
            }

            let speed = effectiveAverageSpeed(for: workout)
            let paceSecPerKm = paceSecondsPerKm(speedMetersPerSecond: speed)
            let paceFormatted = formatPace(secondsPerKm: paceSecPerKm)

            let metricsOut = WorkoutMetricsOut(
                distance_meters: rounded1(workout.distanceMeters),
                active_energy_kcal: rounded1(workout.activeEnergyKcal),
                basal_energy_kcal: rounded1(workout.basalEnergyKcal),
                elevation_ascended_meters: rounded1(workout.elevationAscendedMeters),
                elevation_descended_meters: rounded1(workout.elevationDescendedMeters),
                average_speed_m_s: rounded2(speed),
                average_pace_sec_per_km: rounded1(paceSecPerKm),
                average_pace_formatted: paceFormatted,
                average_hr_bpm: rounded1(workout.averageHeartRateBPM),
                min_hr_bpm: rounded1(workout.minHeartRateBPM),
                max_hr_bpm: rounded1(workout.maxHeartRateBPM),
                hr_recovery_1min_bpm: rounded1(workout.heartRateRecoveryOneMinuteBPM),
                effort_score: rounded1(workout.effortScore),
                estimated_effort_score: rounded1(workout.estimatedEffortScore),
                average_mets: rounded1(workout.averageMETs),
                running_power_avg_w: rounded1(workout.runningPowerAvgWatts),
                running_stride_length_avg_m: rounded2(workout.runningStrideLengthAvgMeters),
                running_vertical_oscillation_avg_cm: rounded1(workout.runningVerticalOscillationAvgCm),
                running_ground_contact_time_avg_ms: rounded1(workout.runningGroundContactTimeAvgMs),
                cadence_avg_spm: rounded1(workout.cadenceAvgSPM),
                cycling_power_avg_w: rounded1(workout.cyclingPowerAvgWatts),
                cycling_cadence_avg_rpm: rounded1(workout.cyclingCadenceAvgRPM),
                weather_temp_c: rounded1(workout.weatherTemperatureCelsius),
                weather_humidity_percent: rounded1(workout.weatherHumidityPercent)
            )

            let derivedOut = computeDerivedMetrics(
                workout: workout,
                effectiveSpeed: speed,
                heartRateZones: resolvedZones
            )

            let activitiesOut = workout.activities.map { activity -> WorkoutActivityOut in
                let activityZones = activity.nativeHeartRateZoneGroup.flatMap { group in
                    convertNativeZoneGroupOut(group)
                }
                return WorkoutActivityOut(
                    uuid: activity.uuid,
                    activity_type: activity.activityTypeName,
                    activity_type_raw: activity.activityTypeRaw,
                    start_date: utcFormatter.string(from: activity.startDate),
                    end_date: activity.endDate.map { utcFormatter.string(from: $0) },
                    duration_seconds: max(0, Int(activity.durationSeconds.rounded())),
                    distance_meters: rounded1(activity.distanceMeters),
                    active_energy_kcal: rounded1(activity.activeEnergyKcal),
                    average_hr_bpm: rounded1(activity.averageHeartRateBPM),
                    min_hr_bpm: rounded1(activity.minHeartRateBPM),
                    max_hr_bpm: rounded1(activity.maxHeartRateBPM),
                    average_speed_m_s: rounded2(activity.averageSpeedMetersPerSecond),
                    average_power_w: rounded1(activity.averagePowerWatts),
                    heart_rate_zones: activityZones
                )
            }

            let eventsOut = workout.events.map { event in
                WorkoutEventOut(
                    type: event.typeName,
                    type_raw: event.typeRaw,
                    start_date: utcFormatter.string(from: event.startDate),
                    end_date: utcFormatter.string(from: event.endDate),
                    duration_seconds: max(0, Int(event.durationSeconds.rounded())),
                    metadata: event.metadataSummary
                )
            }

            let hrSeriesOut: [HeartRatePointOut]? = includeTimeSeries
                ? workout.heartRateSeries.compactMap { point in
                    guard let bpm = rounded1(point.bpm) else { return nil }
                    let elapsed = max(0, Int(point.timestamp.timeIntervalSince(workout.startDate).rounded()))
                    return HeartRatePointOut(
                        elapsed_seconds: elapsed,
                        timestamp: utcFormatter.string(from: point.timestamp),
                        bpm: bpm
                    )
                }
                : nil

            let speedSeriesOut: [SpeedPointOut]? = includeTimeSeries
                ? workout.speedSeries.compactMap { point in
                    guard let speedVal = rounded2(point.speedMetersPerSecond) else { return nil }
                    let elapsed = max(0, Int(point.timestamp.timeIntervalSince(workout.startDate).rounded()))
                    return SpeedPointOut(
                        elapsed_seconds: elapsed,
                        timestamp: utcFormatter.string(from: point.timestamp),
                        speed_m_s: speedVal
                    )
                }
                : nil

            let powerSeriesOut: [PowerPointOut]? = includeTimeSeries
                ? workout.powerSeries.compactMap { point in
                    guard let wattsVal = rounded1(point.watts) else { return nil }
                    let elapsed = max(0, Int(point.timestamp.timeIntervalSince(workout.startDate).rounded()))
                    return PowerPointOut(
                        elapsed_seconds: elapsed,
                        timestamp: utcFormatter.string(from: point.timestamp),
                        watts: wattsVal
                    )
                }
                : nil

            let routePointsOut: [RoutePointOut]? = {
                guard includeRoutePoints, let routePoints = workout.routePoints else { return nil }
                let mapped: [RoutePointOut] = routePoints.compactMap { point in
                    guard point.latitude.isFinite, point.longitude.isFinite else { return nil }
                    let elapsed = max(0, Int(point.timestamp.timeIntervalSince(workout.startDate).rounded()))
                    return RoutePointOut(
                        elapsed_seconds: elapsed,
                        timestamp: utcFormatter.string(from: point.timestamp),
                        latitude: roundTo(point.latitude, decimals: 6),
                        longitude: roundTo(point.longitude, decimals: 6),
                        altitude_m: rounded1(point.altitudeMeters),
                        speed_m_s: rounded2(point.speedMetersPerSecond),
                        horizontal_accuracy_m: rounded1(point.horizontalAccuracyMeters)
                    )
                }
                return mapped.isEmpty ? nil : mapped
            }()

            workoutsOut.append(
                WorkoutOut(
                    uuid: workout.uuid,
                    activity_type: workout.activityTypeName,
                    activity_type_raw: workout.activityTypeRaw,
                    is_indoor: workout.isIndoor,
                    start_date: utcFormatter.string(from: workout.startDate),
                    end_date: utcFormatter.string(from: workout.endDate),
                    duration_seconds: durationSec,
                    elapsed_seconds: elapsedSec,
                    source_name: workout.sourceName,
                    source_bundle_identifier: workout.sourceBundleIdentifier,
                    device_name: workout.deviceName,
                    metrics: metricsOut,
                    derived: derivedOut,
                    heart_rate_zones: resolvedZones,
                    activities: activitiesOut,
                    events: eventsOut,
                    heart_rate_series: hrSeriesOut,
                    speed_series: speedSeriesOut,
                    power_series: powerSeriesOut,
                    route_points: routePointsOut
                )
            )
        }

        let summaryOut = WorkoutPeriodSummaryOut(
            workout_count: workoutsOut.count,
            total_duration_seconds: totalDurationSeconds,
            total_distance_meters: roundTo(totalDistanceMeters, decimals: 1),
            total_active_energy_kcal: roundTo(totalActiveEnergyKcal, decimals: 1),
            zone_seconds_totals: ZoneSecondsTotalsOut(
                z1: zoneTotals[1, default: 0],
                z2: zoneTotals[2, default: 0],
                z3: zoneTotals[3, default: 0],
                z4: zoneTotals[4, default: 0],
                z5: zoneTotals[5, default: 0]
            )
        )

        let document = WorkoutExportDocument(
            export_version: "1.0",
            export_type: "workouts_cardio",
            generated_at: utcFormatter.string(from: now),
            settings: WorkoutExportSettingsOut(
                calendar_timezone: timeZone.identifier,
                range_days: max(1, rangeDays),
                include_time_series: includeTimeSeries,
                include_vo2_max: includeVO2Max,
                include_route_points: includeRoutePoints
            ),
            athlete_profile: athleteProfileOut,
            vo2_max_samples: vo2SamplesOut,
            low_cardio_fitness_events: lowCardioEventsOut,
            daily_context: dailyContextOut,
            summary: summaryOut,
            workouts: workoutsOut
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            let data = try encoder.encode(document)
            return String(decoding: data, as: UTF8.self)
        } catch {
            logger.error("Failed to encode workout JSON: \(error.localizedDescription, privacy: .public)")
            return "{}"
        }
    }

    /// Computes summary metrics, 5-zone totals, and display rows for `WorkoutsView`.
    static func summaryStats(bundle: WorkoutLoadBundle) -> WorkoutUISummary {
        let observedMaxHR = bundle.workouts.compactMap(\.maxHeartRateBPM).filter(\.isFinite).max()

        var totalDuration = 0
        var totalDistance = 0.0
        var totalEnergy = 0.0
        var z1 = 0
        var z2 = 0
        var z3 = 0
        var z4 = 0
        var z5 = 0

        var items: [WorkoutDisplayItem] = []
        items.reserveCapacity(bundle.workouts.count)

        for workout in bundle.workouts {
            let durationSec = max(0, Int(workout.durationSeconds.rounded()))
            totalDuration += durationSec
            if let dist = finitePositive(workout.distanceMeters) {
                totalDistance += dist
            }
            if let kcal = finitePositive(workout.activeEnergyKcal) {
                totalEnergy += kcal
            }

            if let resolvedZones = resolveHeartRateZones(
                for: workout,
                profile: bundle.athleteProfile,
                observedMaxHR: observedMaxHR
            ) {
                for zone in resolvedZones.zones {
                    switch zone.zone {
                    case 1: z1 += zone.seconds
                    case 2: z2 += zone.seconds
                    case 3: z3 += zone.seconds
                    case 4: z4 += zone.seconds
                    case 5: z5 += zone.seconds
                    default: break
                    }
                }
            }

            let speed = effectiveAverageSpeed(for: workout)
            let paceFormatted = formatPace(secondsPerKm: paceSecondsPerKm(speedMetersPerSecond: speed))
            let displayEffort = workout.effortScore ?? workout.estimatedEffortScore

            items.append(
                WorkoutDisplayItem(
                    id: workout.uuid,
                    activityTypeName: workout.activityTypeName,
                    displayName: WorkoutActivityTypeMapper.displayName(for: workout.activityTypeName),
                    sfSymbol: WorkoutActivityTypeMapper.sfSymbol(for: workout.activityTypeName),
                    startDate: workout.startDate,
                    durationSeconds: durationSec,
                    distanceMeters: finitePositive(workout.distanceMeters),
                    averagePaceFormatted: paceFormatted,
                    averageHeartRateBPM: rounded1(workout.averageHeartRateBPM),
                    heartRateRecovery1MinBPM: rounded1(workout.heartRateRecoveryOneMinuteBPM),
                    effortScore: rounded1(displayEffort),
                    isIndoor: workout.isIndoor
                )
            )
        }

        // Show newest workouts first in the UI list.
        items.sort { $0.startDate > $1.startDate }

        return WorkoutUISummary(
            workoutCount: bundle.workouts.count,
            totalDurationSeconds: totalDuration,
            totalDistanceMeters: totalDistance,
            totalActiveEnergyKcal: totalEnergy,
            latestVO2MaxMlKgMin: rounded1(bundle.athleteProfile.latestVO2MaxMlKgMin),
            zoneTotals: WorkoutZoneTotals(
                z1Seconds: z1,
                z2Seconds: z2,
                z3Seconds: z3,
                z4Seconds: z4,
                z5Seconds: z5
            ),
            items: items
        )
    }

    // MARK: - Heart Rate Zones (Native + Fallback)

    private struct ZoneBoundary {
        let zone: Int
        let minBPM: Double?
        let maxBPM: Double?
    }

    private struct ZoneSpec {
        let source: String
        let zones: [ZoneBoundary]
    }

    static func resolveHeartRateZones(
        for workout: RawWorkoutSample,
        profile: AthleteProfileContext,
        observedMaxHR: Double?
    ) -> WorkoutHeartRateZonesOut? {
        // 1. Prefer Apple iOS 27+ native workout zone durations when available.
        if let nativeGroup = workout.nativeHeartRateZoneGroup,
           let converted = convertNativeZoneGroupOut(nativeGroup) {
            return converted
        }

        // 2. Fallback: interval-weighted zone durations from heartRateSeries.
        guard workout.heartRateSeries.isEmpty == false else {
            return nil
        }

        let spec: ZoneSpec
        if profile.preferredHeartRateZones.isEmpty == false {
            spec = ZoneSpec(
                source: profile.preferredHeartRateZonesSource ?? "apple_native",
                zones: profile.preferredHeartRateZones.map {
                    ZoneBoundary(zone: $0.zone, minBPM: $0.minBPM, maxBPM: $0.maxBPM)
                }
            )
        } else {
            let effectiveObservedMax = max(observedMaxHR ?? 0, workout.maxHeartRateBPM ?? 0)
            guard let built = buildFallbackZoneSpec(
                profile: profile,
                observedMaxHR: effectiveObservedMax > 0 ? effectiveObservedMax : nil
            ) else {
                return nil
            }
            spec = built
        }

        return computeFallbackHeartRateZones(
            workout: workout,
            spec: spec
        )
    }

    private static func convertNativeZoneGroupOut(_ group: RawWorkoutZoneGroup) -> WorkoutHeartRateZonesOut? {
        guard group.zones.isEmpty == false else { return nil }
        let total = group.zones.reduce(0.0) { $0 + max(0, $1.durationSeconds) }
        let zonesOut: [WorkoutZoneOut] = group.zones.sorted { $0.zone < $1.zone }.map { z in
            let sec = max(0, Int(z.durationSeconds.rounded()))
            let pct = total > 0 ? roundTo((max(0, z.durationSeconds) / total) * 100.0, decimals: 1) : 0.0
            return WorkoutZoneOut(
                zone: z.zone,
                min_bpm: rounded1(z.minBPM),
                max_bpm: rounded1(z.maxBPM),
                seconds: sec,
                percent: pct
            )
        }
        return WorkoutHeartRateZonesOut(source: group.source, zones: zonesOut)
    }

    private static func buildFallbackZoneSpec(
        profile: AthleteProfileContext,
        observedMaxHR: Double?
    ) -> ZoneSpec? {
        let maxHR: Double
        if let age = profile.ageYears, age > 0, age < 130 {
            let tanaka = 208.0 - 0.7 * Double(age)
            maxHR = max(tanaka, observedMaxHR ?? 0)
        } else if let observedMaxHR, observedMaxHR.isFinite, observedMaxHR > 0 {
            maxHR = max(observedMaxHR, 150.0)
        } else {
            return nil
        }

        guard maxHR.isFinite, maxHR > 80 else { return nil }

        // Use Karvonen Heart Rate Reserve when resting HR is available and physiologically valid.
        if let rhr = profile.latestRestingHeartRateBPM,
           rhr.isFinite,
           rhr >= 30,
           rhr < maxHR - 30 {
            let hrr = maxHR - rhr
            let t1 = roundTo(rhr + 0.60 * hrr, decimals: 1)
            let t2 = roundTo(rhr + 0.70 * hrr, decimals: 1)
            let t3 = roundTo(rhr + 0.80 * hrr, decimals: 1)
            let t4 = roundTo(rhr + 0.90 * hrr, decimals: 1)
            return ZoneSpec(
                source: "karvonen_hrr",
                zones: [
                    ZoneBoundary(zone: 1, minBPM: nil, maxBPM: t1),
                    ZoneBoundary(zone: 2, minBPM: t1, maxBPM: t2),
                    ZoneBoundary(zone: 3, minBPM: t2, maxBPM: t3),
                    ZoneBoundary(zone: 4, minBPM: t3, maxBPM: t4),
                    ZoneBoundary(zone: 5, minBPM: t4, maxBPM: nil)
                ]
            )
        }

        // Otherwise use % of Max HR.
        let t1 = roundTo(0.60 * maxHR, decimals: 1)
        let t2 = roundTo(0.70 * maxHR, decimals: 1)
        let t3 = roundTo(0.80 * maxHR, decimals: 1)
        let t4 = roundTo(0.90 * maxHR, decimals: 1)
        return ZoneSpec(
            source: "percent_max_hr",
            zones: [
                ZoneBoundary(zone: 1, minBPM: nil, maxBPM: t1),
                ZoneBoundary(zone: 2, minBPM: t1, maxBPM: t2),
                ZoneBoundary(zone: 3, minBPM: t2, maxBPM: t3),
                ZoneBoundary(zone: 4, minBPM: t3, maxBPM: t4),
                ZoneBoundary(zone: 5, minBPM: t4, maxBPM: nil)
            ]
        )
    }

    private static func computeFallbackHeartRateZones(
        workout: RawWorkoutSample,
        spec: ZoneSpec
    ) -> WorkoutHeartRateZonesOut? {
        let sortedHR = workout.heartRateSeries
            .filter { $0.bpm.isFinite && $0.bpm > 0 }
            .sorted { $0.timestamp < $1.timestamp }
        guard sortedHR.isEmpty == false else { return nil }

        let pauseIntervals = extractPauseIntervals(from: workout)
        var rawSecondsByZone = Array(repeating: 0.0, count: spec.zones.count)

        for idx in 0..<sortedHR.count {
            let current = sortedHR[idx]
            let rawStart = max(workout.startDate, current.timestamp)
            let nextTimestamp: Date
            if idx + 1 < sortedHR.count {
                nextTimestamp = sortedHR[idx + 1].timestamp
            } else {
                nextTimestamp = min(workout.endDate, rawStart.addingTimeInterval(5.0))
            }
            let rawEnd = min(workout.endDate, nextTimestamp)
            guard rawEnd > rawStart else { continue }

            let activeDuration = activeDurationExcludingPauses(
                start: rawStart,
                end: rawEnd,
                pauses: pauseIntervals
            )
            let cappedDuration = min(activeDuration, maxHeartRateSampleGapSeconds)
            guard cappedDuration > 0 else { continue }

            let zoneIndex = classifyZoneIndex(bpm: current.bpm, zones: spec.zones)
            rawSecondsByZone[zoneIndex] += cappedDuration
        }

        // Clamp total attributed zone seconds so they never exceed the workout's active duration.
        let rawTotal = rawSecondsByZone.reduce(0.0, +)
        guard rawTotal > 0 else { return nil }

        let activeCap = workout.durationSeconds > 0 ? workout.durationSeconds : rawTotal
        let scale = rawTotal > activeCap ? (activeCap / rawTotal) : 1.0
        let scaledDurations = rawSecondsByZone.map { $0 * scale }
        let finalTotal = scaledDurations.reduce(0.0, +)

        // Ensure integer seconds sum <= Int(activeCap.rounded(.down)) when capped.
        var intSeconds = scaledDurations.map { max(0, Int($0.rounded())) }
        let maxAllowedIntSeconds = max(0, Int(activeCap.rounded()))
        if maxAllowedIntSeconds > 0 {
            let intSum = intSeconds.reduce(0, +)
            if intSum > maxAllowedIntSeconds {
                let overflow = intSum - maxAllowedIntSeconds
                if let largestIndex = intSeconds.indices.max(by: { intSeconds[$0] < intSeconds[$1] }) {
                    intSeconds[largestIndex] = max(0, intSeconds[largestIndex] - overflow)
                }
            }
        }

        let zonesOut: [WorkoutZoneOut] = spec.zones.enumerated().map { idx, boundary in
            let pct = finalTotal > 0
                ? roundTo((scaledDurations[idx] / finalTotal) * 100.0, decimals: 1)
                : 0.0
            return WorkoutZoneOut(
                zone: boundary.zone,
                min_bpm: rounded1(boundary.minBPM),
                max_bpm: rounded1(boundary.maxBPM),
                seconds: intSeconds[idx],
                percent: pct
            )
        }

        return WorkoutHeartRateZonesOut(source: spec.source, zones: zonesOut)
    }

    private static func classifyZoneIndex(bpm: Double, zones: [ZoneBoundary]) -> Int {
        for (idx, zone) in zones.enumerated() {
            let meetsMin = zone.minBPM.map { bpm >= $0 } ?? true
            let meetsMax = zone.maxBPM.map { bpm < $0 } ?? true
            if meetsMin && meetsMax {
                return idx
            }
        }
        if let firstMax = zones.first?.maxBPM, bpm < firstMax {
            return 0
        }
        return max(0, zones.count - 1)
    }

    /// Extracts merged pause intervals from `.pause`/`.resume` and `.motionPaused`/`.motionResumed` workout events.
    static func extractPauseIntervals(from workout: RawWorkoutSample) -> [DateInterval] {
        let sortedEvents = workout.events.sorted { $0.startDate < $1.startDate }
        var intervals: [DateInterval] = []
        var openPauseStart: Date?

        for event in sortedEvents {
            switch event.typeName {
            case "pause", "motion_paused":
                if event.endDate > event.startDate {
                    intervals.append(DateInterval(start: event.startDate, end: event.endDate))
                } else if openPauseStart == nil {
                    openPauseStart = event.startDate
                }
            case "resume", "motion_resumed":
                if let pauseStart = openPauseStart, event.startDate > pauseStart {
                    intervals.append(DateInterval(start: pauseStart, end: event.startDate))
                }
                openPauseStart = nil
            default:
                break
            }
        }

        if let pauseStart = openPauseStart, workout.endDate > pauseStart {
            intervals.append(DateInterval(start: pauseStart, end: workout.endDate))
        }

        return mergeIntervals(intervals)
    }

    private static func activeDurationExcludingPauses(
        start: Date,
        end: Date,
        pauses: [DateInterval]
    ) -> TimeInterval {
        guard end > start else { return 0 }
        let total = end.timeIntervalSince(start)
        guard pauses.isEmpty == false else { return total }

        var pausedOverlap: TimeInterval = 0
        for pause in pauses {
            if pause.end <= start { continue }
            if pause.start >= end { break }
            let overlapStart = max(start, pause.start)
            let overlapEnd = min(end, pause.end)
            if overlapEnd > overlapStart {
                pausedOverlap += overlapEnd.timeIntervalSince(overlapStart)
            }
        }

        return max(0, total - pausedOverlap)
    }

    // MARK: - Derived Cardio Metrics

    private static func computeDerivedMetrics(
        workout: RawWorkoutSample,
        effectiveSpeed: Double?,
        heartRateZones: WorkoutHeartRateZonesOut?
    ) -> WorkoutDerivedMetricsOut {
        // 1. Edwards TRIMP & Polarized Zone Distribution
        var edwardsTrimp: Double?
        var zone12Percent: Double?
        var zone3Percent: Double?
        var zone45Percent: Double?

        if let zones = heartRateZones?.zones, zones.isEmpty == false {
            let totalSec = zones.reduce(0) { $0 + $1.seconds }
            if totalSec > 0 {
                let trimp = zones.reduce(0.0) { acc, z in
                    acc + (Double(z.seconds) / 60.0) * Double(z.zone)
                }
                edwardsTrimp = rounded1(trimp)

                let z12 = zones.filter { $0.zone == 1 || $0.zone == 2 }.reduce(0) { $0 + $1.seconds }
                let z3 = zones.filter { $0.zone == 3 }.reduce(0) { $0 + $1.seconds }
                let z45 = zones.filter { $0.zone >= 4 }.reduce(0) { $0 + $1.seconds }

                zone12Percent = roundTo((Double(z12) / Double(totalSec)) * 100.0, decimals: 1)
                zone3Percent = roundTo((Double(z3) / Double(totalSec)) * 100.0, decimals: 1)
                zone45Percent = roundTo((Double(z45) / Double(totalSec)) * 100.0, decimals: 1)
            }
        }

        // 2. Efficiency Factor (Speed/HR or Power/HR)
        let efficiencyFactor: Double? = {
            guard let avgHR = finitePositive(workout.averageHeartRateBPM) else { return nil }
            if workout.activityTypeName == "cycling" {
                if let power = finitePositive(workout.cyclingPowerAvgWatts) {
                    return rounded4(power / avgHR)
                }
                if let speed = finitePositive(effectiveSpeed) {
                    return rounded4(speed / avgHR)
                }
                return nil
            } else {
                if let speed = finitePositive(effectiveSpeed) {
                    return rounded4(speed / avgHR)
                }
                if let power = finitePositive(workout.runningPowerAvgWatts) {
                    return rounded4(power / avgHR)
                }
                return nil
            }
        }()

        // 3. Aerobic Decoupling % (Pa:HR / Pw:HR drift between first and second half)
        let aerobicDecoupling = computeAerobicDecouplingPercent(workout: workout)

        return WorkoutDerivedMetricsOut(
            edwards_trimp: edwardsTrimp,
            efficiency_factor: efficiencyFactor,
            aerobic_decoupling_percent: aerobicDecoupling,
            zone_1_2_percent: zone12Percent,
            zone_3_percent: zone3Percent,
            zone_4_5_percent: zone45Percent
        )
    }

    /// Computes Joe Friel aerobic decoupling % between first half and second half of a workout >= 20 min.
    static func computeAerobicDecouplingPercent(workout: RawWorkoutSample) -> Double? {
        guard workout.durationSeconds >= minDecouplingDurationSeconds else { return nil }

        let pauses = extractPauseIntervals(from: workout)
        let activeHR = workout.heartRateSeries
            .filter { $0.bpm.isFinite && $0.bpm > 0 && isTimestampPaused($0.timestamp, pauses: pauses) == false }
            .sorted { $0.timestamp < $1.timestamp }
        guard activeHR.count >= 4,
              let firstHRTime = activeHR.first?.timestamp,
              let lastHRTime = activeHR.last?.timestamp,
              lastHRTime > firstHRTime else {
            return nil
        }

        let midpoint = firstHRTime.addingTimeInterval(lastHRTime.timeIntervalSince(firstHRTime) / 2.0)

        let hrFirst = activeHR.filter { $0.timestamp < midpoint }.map(\.bpm)
        let hrSecond = activeHR.filter { $0.timestamp >= midpoint }.map(\.bpm)
        guard hrFirst.count >= 2, hrSecond.count >= 2 else { return nil }

        let avgHR1 = hrFirst.reduce(0, +) / Double(hrFirst.count)
        let avgHR2 = hrSecond.reduce(0, +) / Double(hrSecond.count)
        guard avgHR1 > 0, avgHR2 > 0 else { return nil }

        // Select output stream: power for cycling (if available), speed for running/cardio (fallback to power).
        let outputSamples: [(timestamp: Date, value: Double)]
        if workout.activityTypeName == "cycling", workout.powerSeries.count >= 4 {
            outputSamples = workout.powerSeries.map { ($0.timestamp, $0.watts) }
        } else if workout.speedSeries.count >= 4 {
            outputSamples = workout.speedSeries.map { ($0.timestamp, $0.speedMetersPerSecond) }
        } else if workout.powerSeries.count >= 4 {
            outputSamples = workout.powerSeries.map { ($0.timestamp, $0.watts) }
        } else {
            return nil
        }

        let activeOutput = outputSamples.filter {
            $0.value.isFinite && $0.value > 0 && isTimestampPaused($0.timestamp, pauses: pauses) == false
        }
        let outFirst = activeOutput.filter { $0.timestamp < midpoint }.map(\.value)
        let outSecond = activeOutput.filter { $0.timestamp >= midpoint }.map(\.value)
        guard outFirst.count >= 2, outSecond.count >= 2 else { return nil }

        let avgOut1 = outFirst.reduce(0, +) / Double(outFirst.count)
        let avgOut2 = outSecond.reduce(0, +) / Double(outSecond.count)
        guard avgOut1 > 0, avgOut2 > 0 else { return nil }

        let ef1 = avgOut1 / avgHR1
        let ef2 = avgOut2 / avgHR2
        guard ef1.isFinite, ef2.isFinite, ef1 > 0 else { return nil }

        let decoupling = ((ef1 - ef2) / ef1) * 100.0
        return rounded1(decoupling)
    }

    private static func isTimestampPaused(_ timestamp: Date, pauses: [DateInterval]) -> Bool {
        for pause in pauses {
            if pause.contains(timestamp) {
                return true
            }
        }
        return false
    }

    // MARK: - Daily Context Aggregation

    private static func buildDailyContext(
        from collection: RawDailyContextCollection,
        timeZone: TimeZone
    ) -> [DailyContextOut] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        struct DayAccumulator {
            var restingHR: [Double] = []
            var hrv: [Double] = []
            var respRate: [Double] = []
            var oxygenSat: [Double] = []
            var exerciseMinSum: Double = 0
            var hasExerciseMin: Bool = false
            var bodyMass: [Double] = []
        }

        var byDay: [String: DayAccumulator] = [:]

        func dayKey(for date: Date) -> String {
            let comps = calendar.dateComponents([.year, .month, .day], from: date)
            return String(
                format: "%04d-%02d-%02d",
                comps.year ?? 1970,
                comps.month ?? 1,
                comps.day ?? 1
            )
        }

        for sample in collection.restingHeartRate where sample.value.isFinite {
            byDay[dayKey(for: sample.date), default: DayAccumulator()].restingHR.append(sample.value)
        }
        for sample in collection.hrvSDNN where sample.value.isFinite {
            byDay[dayKey(for: sample.date), default: DayAccumulator()].hrv.append(sample.value)
        }
        for sample in collection.respiratoryRate where sample.value.isFinite {
            byDay[dayKey(for: sample.date), default: DayAccumulator()].respRate.append(sample.value)
        }
        for sample in collection.oxygenSaturation where sample.value.isFinite {
            byDay[dayKey(for: sample.date), default: DayAccumulator()].oxygenSat.append(sample.value)
        }
        for sample in collection.exerciseMinutes where sample.value.isFinite {
            var acc = byDay[dayKey(for: sample.date), default: DayAccumulator()]
            acc.exerciseMinSum += max(0, sample.value)
            acc.hasExerciseMin = true
            byDay[dayKey(for: sample.date)] = acc
        }
        for sample in collection.bodyMassKg where sample.value.isFinite {
            byDay[dayKey(for: sample.date), default: DayAccumulator()].bodyMass.append(sample.value)
        }

        return byDay.keys.sorted().map { day in
            let acc = byDay[day] ?? DayAccumulator()
            return DailyContextOut(
                date: day,
                resting_hr_bpm: rounded1(mean(acc.restingHR)),
                hrv_sdnn_ms: rounded1(mean(acc.hrv)),
                respiratory_rate_bpm: rounded1(mean(acc.respRate)),
                oxygen_saturation_percent: rounded1(mean(acc.oxygenSat)),
                exercise_minutes: acc.hasExerciseMin ? Int(acc.exerciseMinSum.rounded()) : nil,
                body_mass_kg: rounded1(acc.bodyMass.last)
            )
        }
    }

    // MARK: - Formatting & Numeric Helpers

    private static func effectiveAverageSpeed(for workout: RawWorkoutSample) -> Double? {
        if let speed = finitePositive(workout.averageSpeedMetersPerSecond) {
            return speed
        }
        if let dist = finitePositive(workout.distanceMeters), workout.durationSeconds > 0 {
            let speed = dist / workout.durationSeconds
            return speed.isFinite && speed > 0 ? speed : nil
        }
        return nil
    }

    private static func paceSecondsPerKm(speedMetersPerSecond: Double?) -> Double? {
        guard let speed = finitePositive(speedMetersPerSecond) else { return nil }
        let secPerKm = 1000.0 / speed
        // Filter out unrealistic paces (faster than 1:00/km or slower than 60:00/km)
        guard secPerKm.isFinite, secPerKm >= 60.0, secPerKm <= 3600.0 else { return nil }
        return secPerKm
    }

    static func formatPace(secondsPerKm: Double?) -> String? {
        guard let secondsPerKm, secondsPerKm.isFinite, secondsPerKm > 0 else { return nil }
        let totalSeconds = Int(secondsPerKm.rounded())
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%d:%02d/km", minutes, seconds)
    }

    private static func makeUTCISOFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }

    private static func finitePositive(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }

    private static func mean(_ values: [Double]) -> Double? {
        guard values.isEmpty == false else { return nil }
        let avg = values.reduce(0.0, +) / Double(values.count)
        return avg.isFinite ? avg : nil
    }

    private static func rounded1(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return roundTo(value, decimals: 1)
    }

    private static func rounded2(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return roundTo(value, decimals: 2)
    }

    private static func rounded4(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return roundTo(value, decimals: 4)
    }

    private static func roundTo(_ value: Double, decimals: Int) -> Double {
        let factor = pow(10.0, Double(decimals))
        return (value * factor).rounded() / factor
    }
}
