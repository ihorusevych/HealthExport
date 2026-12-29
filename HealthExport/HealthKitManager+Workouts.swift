//
//  HealthKitManager+Workouts.swift
//  HealthExport
//
//  Read-only HealthKit authorization and queries for workouts, heart rate zones,
//  cardio time-series, VO2 max, effort scores, recovery, and readiness context.
//

import CoreLocation
import Foundation
import HealthKit
import OSLog

extension HealthKitManager {
    private static let heartRateType = HKQuantityType(.heartRate)
    private static let workoutType = HKObjectType.workoutType()

    /// Complete set of read-only HealthKit types needed for workout and VO2 max export.
    static var workoutReadTypes: Set<HKObjectType> {
        var types: Set<HKObjectType> = [
            HKObjectType.workoutType(),
            HKSeriesType.workoutRoute(),
            HKCategoryType(.lowCardioFitnessEvent),
            HKCharacteristicType(.dateOfBirth),
            HKCharacteristicType(.biologicalSex)
        ]

        let quantityIdentifiers: [HKQuantityTypeIdentifier] = [
            .heartRate,
            .restingHeartRate,
            .heartRateVariabilitySDNN,
            .heartRateRecoveryOneMinute,
            .vo2Max,
            .activeEnergyBurned,
            .basalEnergyBurned,
            .distanceWalkingRunning,
            .distanceCycling,
            .distanceSwimming,
            .distanceCrossCountrySkiing,
            .distanceRowing,
            .distancePaddleSports,
            .runningSpeed,
            .runningPower,
            .runningStrideLength,
            .runningVerticalOscillation,
            .runningGroundContactTime,
            .cyclingSpeed,
            .cyclingPower,
            .cyclingCadence,
            .cyclingFunctionalThresholdPower,
            .stepCount,
            .appleExerciseTime,
            .bodyMass,
            .respiratoryRate,
            .oxygenSaturation,
            .workoutEffortScore,
            .estimatedWorkoutEffortScore,
            .physicalEffort
        ]

        for identifier in quantityIdentifiers {
            types.insert(HKQuantityType(identifier))
        }

        return types
    }

    // MARK: - Workout Authorization

    /// Checks whether the workout HealthKit authorization sheet has already been presented
    /// and refreshes iOS 27+ limited-history metadata for workouts.
    func refreshWorkoutAuthorizationStatus() async {
        guard let healthStore else {
            workoutAuthorizationState = .unavailable
            workoutEarliestAuthorizedSampleDate = nil
            return
        }

        do {
            let status = try await healthStore.statusForAuthorizationRequest(
                toShare: [],
                read: Self.workoutReadTypes
            )
            switch status {
            case .unnecessary:
                workoutAuthorizationState = .authorized
                await refreshWorkoutEarliestAuthorizedSampleDate()
            case .shouldRequest:
                if workoutAuthorizationState != .denied {
                    workoutAuthorizationState = .notRequested
                }
                workoutEarliestAuthorizedSampleDate = nil
            case .unknown:
                break
            @unknown default:
                break
            }
        } catch {
            Self.logger.debug("Unable to refresh workout HealthKit authorization status: \(Self.errorDetails(error), privacy: .public)")
        }
    }

    /// Requests read-only authorization for workout, heart rate, VO2 max, and readiness types.
    func requestWorkoutReadAuthorization() async {
        guard hasRequiredUsageDescription() else {
            workoutLastErrorMessage = "Missing NSHealthShareUsageDescription in Info.plist. Add: \"This app reads sleep, workout, heart rate, and fitness data from Apple Health to export it for my personal Health OS.\""
            workoutAuthorizationState = .denied
            Self.logger.error("Aborting workout authorization request: NSHealthShareUsageDescription missing in Info.plist")
            return
        }

        guard let healthStore else {
            workoutLastErrorMessage = "Health data is unavailable on this device."
            workoutAuthorizationState = .unavailable
            return
        }

        do {
            try await healthStore.requestAuthorization(toShare: [], read: Self.workoutReadTypes)
            workoutAuthorizationState = .authorized
            workoutLastErrorMessage = nil
            await refreshWorkoutEarliestAuthorizedSampleDate()
        } catch {
            Self.logger.error("Workout authorization error: \(Self.errorDetails(error), privacy: .public)")
            workoutAuthorizationState = .denied
            workoutEarliestAuthorizedSampleDate = nil

            if (error as? HKError)?.code == .errorAuthorizationDenied {
                workoutLastErrorMessage = "Health access was not granted. You can change this in the Health app > Apps > Health Export."
            } else {
                workoutLastErrorMessage = error.localizedDescription
            }
        }
    }

    private func refreshWorkoutEarliestAuthorizedSampleDate() async {
        #if compiler(>=6.4)
        guard let healthStore else {
            workoutEarliestAuthorizedSampleDate = nil
            return
        }
        if #available(iOS 27.0, *) {
            do {
                let earliestDates = try await healthStore.earliestAuthorizedSampleDate(for: [Self.workoutType])
                workoutEarliestAuthorizedSampleDate = earliestDates[Self.workoutType]
            } catch {
                Self.logger.debug("Unable to read workout earliestAuthorizedSampleDate: \(Self.errorDetails(error), privacy: .public)")
            }
        }
        #endif
    }

    // MARK: - Workout & Context Loading

    /// Loads workouts, heart rate/speed/power time-series, VO2 max, effort scores,
    /// recovery, readiness baselines, and optional GPS routes for the last `rangeDays` days.
    func loadWorkouts(
        rangeDays: Int,
        includeRoutePoints: Bool
    ) async -> WorkoutLoadBundle? {
        let days = max(1, rangeDays)
        let now = Date()
        Self.logger.info("Loading workouts for last \(days) day(s) (routes=\(includeRoutePoints))")
        workoutLastErrorMessage = nil

        guard let healthStore else {
            workoutLastErrorMessage = "Health data is unavailable on this device."
            return nil
        }

        let startDate = Calendar.current.date(byAdding: .day, value: -days, to: now)
            ?? now.addingTimeInterval(-Double(days) * 24 * 3600)
        let windowPredicate = HKQuery.predicateForSamples(withStart: startDate, end: now, options: [])

        let workoutDescriptor = HKSampleQueryDescriptor(
            predicates: [.workout(windowPredicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .forward)]
        )

        let hkWorkouts: [HKWorkout]
        do {
            hkWorkouts = try await workoutDescriptor.result(for: healthStore)
        } catch {
            Self.logger.error("Workout query error: \(Self.errorDetails(error), privacy: .public)")
            workoutLastErrorMessage = error.localizedDescription
            return nil
        }

        await refreshWorkoutEarliestAuthorizedSampleDate()
        Self.logger.info("Workout query returned \(hkWorkouts.count) HKWorkout items")

        // Fetch athlete context, VO2 max, low cardio fitness events, daily readiness, and effort scores concurrently.
        async let vo2MaxTask = fetchVO2MaxSamples(in: healthStore, startDate: startDate, endDate: now)
        async let lowCardioTask = fetchLowCardioFitnessEvents(in: healthStore, startDate: startDate, endDate: now)
        async let dailyContextTask = fetchDailyContext(in: healthStore, startDate: startDate, endDate: now)
        async let effortMapTask = fetchEffortScores(in: healthStore, workouts: hkWorkouts)
        async let preferredZonesTask = fetchPreferredHeartRateZones(in: healthStore)

        let vo2MaxSamples = await vo2MaxTask
        let lowCardioFitnessEvents = await lowCardioTask
        let dailyContext = await dailyContextTask
        let effortScoresByWorkoutID = await effortMapTask
        let preferredZones = await preferredZonesTask

        // Build athlete profile using characteristics + latest known baseline values.
        let athleteProfile = await buildAthleteProfile(
            in: healthStore,
            now: now,
            vo2MaxSamples: vo2MaxSamples,
            dailyContext: dailyContext,
            preferredZones: preferredZones
        )

        // Enrich each workout with HR/speed/power series, HRR 1min, effort scores, native zones, and optional GPS route.
        var rawWorkouts: [RawWorkoutSample] = []
        rawWorkouts.reserveCapacity(hkWorkouts.count)

        for workout in hkWorkouts {
            let effort = effortScoresByWorkoutID[workout.uuid]
            let rawWorkout = await buildRawWorkoutSample(
                from: workout,
                in: healthStore,
                effort: effort,
                includeRoutePoints: includeRoutePoints
            )
            rawWorkouts.append(rawWorkout)
        }

        let debugSummary = buildWorkoutDebugSummary(from: rawWorkouts)

        return WorkoutLoadBundle(
            workouts: rawWorkouts,
            vo2MaxSamples: vo2MaxSamples,
            lowCardioFitnessEvents: lowCardioFitnessEvents,
            dailyContext: dailyContext,
            athleteProfile: athleteProfile,
            debugSummary: debugSummary,
            loadedRangeDays: days,
            loadedAt: now
        )
    }

    // MARK: - Per-Workout Enrichment

    private struct EffortScorePair {
        var effortScore: Double?
        var estimatedEffortScore: Double?
    }

    private func buildRawWorkoutSample(
        from workout: HKWorkout,
        in healthStore: HKHealthStore,
        effort: EffortScorePair?,
        includeRoutePoints: Bool
    ) async -> RawWorkoutSample {
        let activityTypeName = WorkoutActivityTypeMapper.name(for: workout.workoutActivityType)
        let metadata = workout.metadata
        let stats = workout.allStatistics

        // Always fetch HR samples so WorkoutExporter can compute interval-weighted HR zones (fallback),
        // aerobic decoupling, and support instant toggling of includeTimeSeries without re-querying.
        let nativeZones = extractNativeHeartRateZoneGroup(from: workout)

        async let heartRateSeriesTask: [RawHeartRatePoint] = fetchHeartRateSeries(for: workout, in: healthStore)
        async let speedSeriesTask: [RawSpeedPoint] = fetchSpeedSeries(for: workout, in: healthStore)
        async let powerSeriesTask: [RawPowerPoint] = fetchPowerSeries(for: workout, in: healthStore)
        async let hrrTask: Double? = fetchHeartRateRecoveryOneMinute(for: workout, in: healthStore)
        async let routeTask: [RawRoutePoint]? = includeRoutePoints
            ? fetchRoutePoints(for: workout, in: healthStore)
            : nil

        let heartRateSeries = await heartRateSeriesTask
        let speedSeries = await speedSeriesTask
        let powerSeries = await powerSeriesTask
        let hrr1Min = await hrrTask
        let routePoints = await routeTask

        // Extract aggregated statistics safely.
        let bpmUnit = HKUnit.count().unitDivided(by: .minute())
        let speedUnit = HKUnit.meter().unitDivided(by: .second())
        let wattUnit = HKUnit.watt()
        let meterUnit = HKUnit.meter()
        let kcalUnit = HKUnit.kilocalorie()
        let metsUnit = HKUnit.kilocalorie().unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .hour()))

        // Workouts created with the legacy initializers can have totals without builder statistics.
        let distanceMeters = extractDistanceMeters(from: stats, activityType: workout.workoutActivityType)
            ?? safeDoubleValue(from: workout.totalDistance, unit: meterUnit)
        let activeEnergyKcal = sumDouble(from: stats, identifier: .activeEnergyBurned, unit: kcalUnit)
            ?? safeDoubleValue(from: workout.totalEnergyBurned, unit: kcalUnit)
        let basalEnergyKcal = sumDouble(from: stats, identifier: .basalEnergyBurned, unit: kcalUnit)

        let avgHR = averageDouble(from: stats, identifier: .heartRate, unit: bpmUnit)
            ?? averageFromSeries(heartRateSeries.map(\.bpm))
        let minHR = minDouble(from: stats, identifier: .heartRate, unit: bpmUnit)
            ?? heartRateSeries.map(\.bpm).min()
        let maxHR = maxDouble(from: stats, identifier: .heartRate, unit: bpmUnit)
            ?? heartRateSeries.map(\.bpm).max()

        let runningSpeedAvg = averageDouble(from: stats, identifier: .runningSpeed, unit: speedUnit)
        let cyclingSpeedAvg = averageDouble(from: stats, identifier: .cyclingSpeed, unit: speedUnit)
        let metadataAvgSpeed = quantityDouble(from: metadata, key: HKMetadataKeyAverageSpeed, unit: speedUnit)
        let metadataMaxSpeed = quantityDouble(from: metadata, key: HKMetadataKeyMaximumSpeed, unit: speedUnit)
        let computedAvgSpeed: Double? = {
            if let runningSpeedAvg { return runningSpeedAvg }
            if let cyclingSpeedAvg { return cyclingSpeedAvg }
            if let metadataAvgSpeed { return metadataAvgSpeed }
            if let distanceMeters, distanceMeters > 0, workout.duration > 0 {
                return distanceMeters / workout.duration
            }
            return nil
        }()

        let runningPowerAvg = averageDouble(from: stats, identifier: .runningPower, unit: wattUnit)
        let runningStrideAvg = averageDouble(from: stats, identifier: .runningStrideLength, unit: meterUnit)
        let runningVertOscAvg = averageDouble(from: stats, identifier: .runningVerticalOscillation, unit: HKUnit.meterUnit(with: .centi))
        let runningGCTAvg = averageDouble(from: stats, identifier: .runningGroundContactTime, unit: HKUnit.secondUnit(with: .milli))
        let stepCount = sumDouble(from: stats, identifier: .stepCount, unit: .count())
        let cadenceAvgSPM: Double? = {
            guard let stepCount, stepCount > 0, workout.duration > 0 else { return nil }
            let minutes = workout.duration / 60.0
            guard minutes > 0 else { return nil }
            let spm = stepCount / minutes
            return spm.isFinite ? spm : nil
        }()

        let cyclingPowerAvg = averageDouble(from: stats, identifier: .cyclingPower, unit: wattUnit)
        let cyclingCadenceAvg = averageDouble(from: stats, identifier: .cyclingCadence, unit: bpmUnit)

        let elevationAscended = quantityDouble(from: metadata, key: HKMetadataKeyElevationAscended, unit: meterUnit)
        let elevationDescended = quantityDouble(from: metadata, key: HKMetadataKeyElevationDescended, unit: meterUnit)
        let averageMETs = quantityDouble(from: metadata, key: HKMetadataKeyAverageMETs, unit: metsUnit)
            ?? averageDouble(from: stats, identifier: .physicalEffort, unit: metsUnit)
        let weatherTempC = quantityDouble(from: metadata, key: HKMetadataKeyWeatherTemperature, unit: .degreeCelsius())
        let weatherHumidityPercent = extractHumidityPercent(from: metadata)
        let isIndoor = metadata?[HKMetadataKeyIndoorWorkout] as? Bool

        let activities = extractWorkoutActivities(from: workout)
        let events = extractWorkoutEvents(from: workout)

        let elapsed = max(0, workout.endDate.timeIntervalSince(workout.startDate))

        return RawWorkoutSample(
            uuid: workout.uuid.uuidString,
            activityTypeRaw: workout.workoutActivityType.rawValue,
            activityTypeName: activityTypeName,
            isIndoor: isIndoor,
            startDate: workout.startDate,
            endDate: workout.endDate,
            durationSeconds: max(0, workout.duration),
            elapsedSeconds: elapsed,
            sourceName: workout.sourceRevision.source.name,
            sourceBundleIdentifier: workout.sourceRevision.source.bundleIdentifier,
            sourceVersion: workout.sourceRevision.version,
            deviceName: workout.device?.name,
            deviceModel: workout.device?.model,
            distanceMeters: distanceMeters,
            activeEnergyKcal: activeEnergyKcal,
            basalEnergyKcal: basalEnergyKcal,
            elevationAscendedMeters: elevationAscended,
            elevationDescendedMeters: elevationDescended,
            averageSpeedMetersPerSecond: computedAvgSpeed,
            maximumSpeedMetersPerSecond: metadataMaxSpeed,
            averageHeartRateBPM: avgHR,
            minHeartRateBPM: minHR,
            maxHeartRateBPM: maxHR,
            heartRateRecoveryOneMinuteBPM: hrr1Min,
            effortScore: effort?.effortScore,
            estimatedEffortScore: effort?.estimatedEffortScore,
            averageMETs: averageMETs,
            runningPowerAvgWatts: runningPowerAvg,
            runningStrideLengthAvgMeters: runningStrideAvg,
            runningVerticalOscillationAvgCm: runningVertOscAvg,
            runningGroundContactTimeAvgMs: runningGCTAvg,
            stepCount: stepCount,
            cadenceAvgSPM: cadenceAvgSPM,
            cyclingPowerAvgWatts: cyclingPowerAvg,
            cyclingCadenceAvgRPM: cyclingCadenceAvg,
            weatherTemperatureCelsius: weatherTempC,
            weatherHumidityPercent: weatherHumidityPercent,
            nativeHeartRateZoneGroup: nativeZones,
            activities: activities,
            events: events,
            heartRateSeries: heartRateSeries,
            speedSeries: speedSeries,
            powerSeries: powerSeries,
            routePoints: routePoints
        )
    }

    private func extractWorkoutActivities(from workout: HKWorkout) -> [RawWorkoutActivity] {
        let bpmUnit = HKUnit.count().unitDivided(by: .minute())
        let speedUnit = HKUnit.meter().unitDivided(by: .second())
        let wattUnit = HKUnit.watt()
        let kcalUnit = HKUnit.kilocalorie()

        return workout.workoutActivities.map { activity in
            let stats = activity.allStatistics
            let activityType = activity.workoutConfiguration.activityType
            let activityName = WorkoutActivityTypeMapper.name(for: activityType)
            let distance = extractDistanceMeters(from: stats, activityType: activityType)
            let activeEnergy = sumDouble(from: stats, identifier: .activeEnergyBurned, unit: kcalUnit)
            let avgHR = averageDouble(from: stats, identifier: .heartRate, unit: bpmUnit)
            let minHR = minDouble(from: stats, identifier: .heartRate, unit: bpmUnit)
            let maxHR = maxDouble(from: stats, identifier: .heartRate, unit: bpmUnit)
            let avgSpeed = averageDouble(from: stats, identifier: .runningSpeed, unit: speedUnit)
                ?? averageDouble(from: stats, identifier: .cyclingSpeed, unit: speedUnit)
            let avgPower = averageDouble(from: stats, identifier: .runningPower, unit: wattUnit)
                ?? averageDouble(from: stats, identifier: .cyclingPower, unit: wattUnit)
            let nativeZones = extractNativeHeartRateZoneGroup(from: activity)

            return RawWorkoutActivity(
                uuid: activity.uuid.uuidString,
                activityTypeRaw: activityType.rawValue,
                activityTypeName: activityName,
                startDate: activity.startDate,
                endDate: activity.endDate,
                durationSeconds: max(0, activity.duration),
                distanceMeters: distance,
                activeEnergyKcal: activeEnergy,
                averageHeartRateBPM: avgHR,
                minHeartRateBPM: minHR,
                maxHeartRateBPM: maxHR,
                averageSpeedMetersPerSecond: avgSpeed,
                averagePowerWatts: avgPower,
                nativeHeartRateZoneGroup: nativeZones
            )
        }
    }

    private func extractWorkoutEvents(from workout: HKWorkout) -> [RawWorkoutEvent] {
        guard let events = workout.workoutEvents else { return [] }
        return events.map { event in
            var summary: [String: String] = [:]
            if let metadata = event.metadata {
                for (key, value) in metadata {
                    if let quantity = value as? HKQuantity {
                        summary[key] = quantity.description
                    } else if let stringValue = value as? String {
                        summary[key] = stringValue
                    } else if let numberValue = value as? NSNumber {
                        summary[key] = numberValue.stringValue
                    }
                }
            }
            return RawWorkoutEvent(
                typeName: WorkoutActivityTypeMapper.eventTypeName(for: event.type),
                typeRaw: event.type.rawValue,
                startDate: event.dateInterval.start,
                endDate: event.dateInterval.end,
                durationSeconds: max(0, event.dateInterval.duration),
                metadataSummary: summary.isEmpty ? nil : summary
            )
        }
    }

    // MARK: - iOS 27+ Native Workout Zones

    private func extractNativeHeartRateZoneGroup(from workout: HKWorkout) -> RawWorkoutZoneGroup? {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            guard let zoneGroup = workout.zoneGroupsByType?[Self.heartRateType] else {
                return nil
            }
            return convertNativeHeartRateZoneGroup(zoneGroup)
        }
        #endif
        return nil
    }

    private func extractNativeHeartRateZoneGroup(from activity: HKWorkoutActivity) -> RawWorkoutZoneGroup? {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            guard let zoneGroup = activity.zoneGroupsByType?[Self.heartRateType] else {
                return nil
            }
            return convertNativeHeartRateZoneGroup(zoneGroup)
        }
        #endif
        return nil
    }

    #if compiler(>=6.4)
    @available(iOS 27.0, *)
    private func convertNativeHeartRateZoneGroup(_ zoneGroup: HKWorkoutZoneGroup) -> RawWorkoutZoneGroup? {
        let bpmUnit = HKUnit.count().unitDivided(by: .minute())
        let durations = Dictionary(uniqueKeysWithValues: zoneGroup.zoneDurations.map { ($0.zone.index, $0.duration) })
        let zones = zoneGroup.configuration.zones.enumerated().map { index, zone in
            RawWorkoutZone(
                zone: index + 1,
                minBPM: safeDoubleValue(from: zone.minimum, unit: bpmUnit),
                maxBPM: safeDoubleValue(from: zone.maximum, unit: bpmUnit),
                durationSeconds: max(0, durations[zone.index, default: 0])
            )
        }
        guard zones.isEmpty == false else { return nil }
        return RawWorkoutZoneGroup(source: "apple_native", zones: zones)
    }
    #endif

    private func fetchPreferredHeartRateZones(in healthStore: HKHealthStore) async -> (source: String, zones: [RawWorkoutZone])? {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            do {
                guard let config = try await healthStore.preferredWorkoutZoneConfiguration(for: Self.heartRateType) else {
                    return nil
                }
                let bpmUnit = HKUnit.count().unitDivided(by: .minute())
                let zones = config.zones.enumerated()
                    .map { index, zone in
                        RawWorkoutZone(
                            zone: index + 1,
                            minBPM: safeDoubleValue(from: zone.minimum, unit: bpmUnit),
                            maxBPM: safeDoubleValue(from: zone.maximum, unit: bpmUnit),
                            durationSeconds: 0
                        )
                    }
                guard zones.isEmpty == false else { return nil }
                return ("apple_native", zones)
            } catch {
                Self.logger.debug("Unable to read preferredWorkoutZoneConfiguration: \(Self.errorDetails(error), privacy: .public)")
            }
        }
        #endif
        return nil
    }

    // MARK: - Associated Series & Per-Workout Queries

    private func fetchHeartRateSeries(
        for workout: HKWorkout,
        in healthStore: HKHealthStore
    ) async -> [RawHeartRatePoint] {
        let bpmUnit = HKUnit.count().unitDivided(by: .minute())
        let samples = await fetchWorkoutSeriesSamples(
            identifiers: [.heartRate],
            fallbackIdentifier: .heartRate,
            for: workout,
            in: healthStore
        )

        return samples.compactMap { sample in
            let bpm = sample.quantity.doubleValue(for: bpmUnit)
            guard bpm.isFinite, bpm > 0 else { return nil }
            return RawHeartRatePoint(timestamp: sample.startDate, bpm: bpm)
        }
    }

    private func fetchSpeedSeries(
        for workout: HKWorkout,
        in healthStore: HKHealthStore
    ) async -> [RawSpeedPoint] {
        let speedUnit = HKUnit.meter().unitDivided(by: .second())
        let samples = await fetchWorkoutDynamicsSamples(
            running: .runningSpeed, cycling: .cyclingSpeed, for: workout, in: healthStore
        )
        return samples.compactMap { sample in
            let speed = sample.quantity.doubleValue(for: speedUnit)
            guard speed.isFinite, speed >= 0 else { return nil }
            return RawSpeedPoint(timestamp: sample.startDate, speedMetersPerSecond: speed)
        }
    }

    private func fetchPowerSeries(
        for workout: HKWorkout,
        in healthStore: HKHealthStore
    ) async -> [RawPowerPoint] {
        let wattUnit = HKUnit.watt()
        let samples = await fetchWorkoutDynamicsSamples(
            running: .runningPower, cycling: .cyclingPower, for: workout, in: healthStore
        )
        return samples.compactMap { sample in
            let watts = sample.quantity.doubleValue(for: wattUnit)
            guard watts.isFinite, watts >= 0 else { return nil }
            return RawPowerPoint(timestamp: sample.startDate, watts: watts)
        }
    }

    private func fetchWorkoutDynamicsSamples(
        running: HKQuantityTypeIdentifier,
        cycling: HKQuantityTypeIdentifier,
        for workout: HKWorkout,
        in healthStore: HKHealthStore
    ) async -> [HKQuantitySample] {
        let identifiers: [HKQuantityTypeIdentifier]
        let fallback: HKQuantityTypeIdentifier?
        switch workout.workoutActivityType {
        case .running:
            identifiers = [running]
            fallback = running
        case .cycling, .handCycling:
            identifiers = [cycling]
            fallback = cycling
        default:
            identifiers = [running, cycling]
            fallback = nil
        }
        return await fetchWorkoutSeriesSamples(
            identifiers: identifiers, fallbackIdentifier: fallback, for: workout, in: healthStore
        )
    }

    private func fetchWorkoutSeriesSamples(
        identifiers: [HKQuantityTypeIdentifier],
        fallbackIdentifier: HKQuantityTypeIdentifier?,
        for workout: HKWorkout,
        in healthStore: HKHealthStore
    ) async -> [HKQuantitySample] {
        let window = HKQuery.predicateForSamples(
            withStart: workout.startDate, end: workout.endDate, options: [.strictStartDate]
        )
        let associatedPredicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: workout),
            window
        ])
        for identifier in identifiers {
            let samples = await queryQuantitySamples(
                identifier: identifier, predicate: associatedPredicate, in: healthStore
            )
            if !samples.isEmpty { return samples }
        }

        guard let fallbackIdentifier else { return [] }
        // Some workout writers save samples independently. Keep the fallback within the same source.
        let sourcePredicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: workout.sourceRevision.source),
            window
        ])
        return await queryQuantitySamples(
            identifier: fallbackIdentifier, predicate: sourcePredicate, in: healthStore
        )
    }

    private func fetchHeartRateRecoveryOneMinute(
        for workout: HKWorkout,
        in healthStore: HKHealthStore
    ) async -> Double? {
        let bpmUnit = HKUnit.count().unitDivided(by: .minute())
        let associated = await queryQuantitySamples(
            identifier: .heartRateRecoveryOneMinute,
            predicate: HKQuery.predicateForObjects(from: workout),
            in: healthStore
        )
        if let value = safeDoubleValue(from: associated.last?.quantity, unit: bpmUnit) {
            return value
        }

        let windowEnd = workout.endDate.addingTimeInterval(15 * 60)
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: workout.sourceRevision.source),
            HKQuery.predicateForSamples(withStart: workout.endDate, end: windowEnd, options: [.strictStartDate])
        ])
        let samples = await queryQuantitySamples(
            identifier: .heartRateRecoveryOneMinute,
            predicate: predicate,
            in: healthStore
        )
        let matchingSample = samples.first { sample in
            let activityType = sample.metadata?[HKMetadataKeyHeartRateRecoveryActivityType] as? NSNumber
            let duration = quantityDouble(from: sample.metadata, key: HKMetadataKeyHeartRateRecoveryActivityDuration, unit: .second())
            return (activityType == nil || activityType?.uintValue == workout.workoutActivityType.rawValue)
                && (duration.map { abs($0 - workout.duration) < 60 } ?? true)
        }
        return safeDoubleValue(from: matchingSample?.quantity, unit: bpmUnit)
    }

    private func fetchEffortScores(
        in healthStore: HKHealthStore,
        workouts: [HKWorkout]
    ) async -> [UUID: EffortScorePair] {
        guard workouts.isEmpty == false else { return [:] }

        let workoutUUIDs = Set(workouts.map(\.uuid))
        let predicate = HKQuery.predicateForObjects(with: workoutUUIDs)
        let descriptor = HKWorkoutEffortRelationshipQueryDescriptor(
            predicate: predicate,
            anchor: nil,
            option: .default
        )

        do {
            let result = try await descriptor.result(for: healthStore)
            let effortUnit = HKUnit.appleEffortScore()
            let userEffortType = HKQuantityType(.workoutEffortScore)
            let estimatedEffortType = HKQuantityType(.estimatedWorkoutEffortScore)

            var map: [UUID: EffortScorePair] = [:]
            for relationship in result.relationships {
                let workoutID = relationship.workout.uuid
                var pair = map[workoutID] ?? EffortScorePair()
                for sample in relationship.samples ?? [] {
                    guard let quantitySample = sample as? HKQuantitySample else { continue }
                    let value = quantitySample.quantity.doubleValue(for: effortUnit)
                    guard value.isFinite else { continue }
                    if quantitySample.quantityType == userEffortType {
                        pair.effortScore = value
                    } else if quantitySample.quantityType == estimatedEffortType {
                        pair.estimatedEffortScore = value
                    }
                }
                map[workoutID] = pair
            }
            return map
        } catch {
            Self.logger.debug("Effort relationship query unavailable or failed: \(Self.errorDetails(error), privacy: .public)")
            return [:]
        }
    }

    private func fetchRoutePoints(
        for workout: HKWorkout,
        in healthStore: HKHealthStore
    ) async -> [RawRoutePoint]? {
        let routePredicate = HKQuery.predicateForObjects(from: workout)
        let routeDescriptor = HKSampleQueryDescriptor(
            predicates: [.workoutRoute(routePredicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .forward)]
        )

        let routes: [HKWorkoutRoute]
        do {
            routes = try await routeDescriptor.result(for: healthStore)
        } catch {
            Self.logger.debug("Workout route query failed for \(workout.uuid.uuidString, privacy: .public): \(Self.errorDetails(error), privacy: .public)")
            return nil
        }

        guard routes.isEmpty == false else { return nil }

        var points: [RawRoutePoint] = []
        for route in routes {
            let locationDescriptor = HKWorkoutRouteQueryDescriptor(route)
            do {
                for try await location in locationDescriptor.results(for: healthStore) {
                    let lat = location.coordinate.latitude
                    let lon = location.coordinate.longitude
                    guard lat.isFinite, lon.isFinite else { continue }
                    let alt = location.verticalAccuracy >= 0 && location.altitude.isFinite ? location.altitude : nil
                    let speed = location.speed >= 0 && location.speed.isFinite ? location.speed : nil
                    let hAcc = location.horizontalAccuracy >= 0 && location.horizontalAccuracy.isFinite ? location.horizontalAccuracy : nil
                    points.append(
                        RawRoutePoint(
                            timestamp: location.timestamp,
                            latitude: lat,
                            longitude: lon,
                            altitudeMeters: alt,
                            speedMetersPerSecond: speed,
                            horizontalAccuracyMeters: hAcc
                        )
                    )
                }
            } catch {
                Self.logger.debug("Route locations query failed: \(Self.errorDetails(error), privacy: .public)")
            }
        }

        return points.isEmpty ? nil : points.sorted { $0.timestamp < $1.timestamp }
    }

    // MARK: - VO2 Max, Readiness & Athlete Profile Queries

    private func fetchVO2MaxSamples(
        in healthStore: HKHealthStore,
        startDate: Date,
        endDate: Date
    ) async -> [RawVO2MaxSample] {
        let vo2Unit = HKUnit.literUnit(with: .milli)
            .unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .minute()))
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: endDate, options: [])
        var hkSamples = await queryQuantitySamples(
            identifier: .vo2Max,
            predicate: predicate,
            in: healthStore
        )

        // If no VO2 max samples fell inside the window, fetch the latest known sample for baseline context.
        if hkSamples.isEmpty {
            if let latest = await queryLatestQuantitySample(identifier: .vo2Max, in: healthStore) {
                hkSamples = [latest]
            }
        }

        return hkSamples.compactMap { sample in
            let value = sample.quantity.doubleValue(for: vo2Unit)
            guard value.isFinite, value > 0 else { return nil }
            let testTypeRaw = (sample.metadata?[HKMetadataKeyVO2MaxTestType] as? NSNumber)?.intValue
            let testType = testTypeRaw.flatMap { WorkoutActivityTypeMapper.vo2MaxTestTypeName(for: $0) }
            return RawVO2MaxSample(
                uuid: sample.uuid.uuidString,
                date: sample.startDate,
                valueMlKgMin: value,
                sourceName: sample.sourceRevision.source.name,
                testType: testType
            )
        }
    }

    private func fetchLowCardioFitnessEvents(
        in healthStore: HKHealthStore,
        startDate: Date,
        endDate: Date
    ) async -> [RawLowCardioFitnessEvent] {
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: endDate, options: [])
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.lowCardioFitnessEvent), predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .forward)]
        )
        do {
            let samples = try await descriptor.result(for: healthStore)
            return samples.map { sample in
                RawLowCardioFitnessEvent(
                    uuid: sample.uuid.uuidString,
                    startDate: sample.startDate,
                    endDate: sample.endDate,
                    valueRaw: sample.value,
                    sourceName: sample.sourceRevision.source.name
                )
            }
        } catch {
            Self.logger.debug("Low cardio fitness event query failed: \(Self.errorDetails(error), privacy: .public)")
            return []
        }
    }

    private func fetchDailyContext(
        in healthStore: HKHealthStore,
        startDate: Date,
        endDate: Date
    ) async -> RawDailyContextCollection {
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: endDate, options: [])
        let bpmUnit = HKUnit.count().unitDivided(by: .minute())
        let msUnit = HKUnit.secondUnit(with: .milli)
        let kgUnit = HKUnit.gramUnit(with: .kilo)

        async let rhrTask = queryDailySamples(identifier: .restingHeartRate, predicate: predicate, unit: bpmUnit, scale: 1.0, in: healthStore)
        async let hrvTask = queryDailySamples(identifier: .heartRateVariabilitySDNN, predicate: predicate, unit: msUnit, scale: 1.0, in: healthStore)
        async let respTask = queryDailySamples(identifier: .respiratoryRate, predicate: predicate, unit: bpmUnit, scale: 1.0, in: healthStore)
        async let spo2Task = queryDailySamples(identifier: .oxygenSaturation, predicate: predicate, unit: .percent(), scale: 100.0, in: healthStore)
        async let exTask = queryDailySamples(identifier: .appleExerciseTime, predicate: predicate, unit: .minute(), scale: 1.0, in: healthStore)
        async let massTask = queryDailySamples(identifier: .bodyMass, predicate: predicate, unit: kgUnit, scale: 1.0, in: healthStore)
        async let ftpTask = queryDailySamples(identifier: .cyclingFunctionalThresholdPower, predicate: predicate, unit: .watt(), scale: 1.0, in: healthStore)

        return RawDailyContextCollection(
            restingHeartRate: await rhrTask,
            hrvSDNN: await hrvTask,
            respiratoryRate: await respTask,
            oxygenSaturation: await spo2Task,
            exerciseMinutes: await exTask,
            bodyMassKg: await massTask,
            cyclingFTPWatts: await ftpTask
        )
    }

    private func buildAthleteProfile(
        in healthStore: HKHealthStore,
        now: Date,
        vo2MaxSamples: [RawVO2MaxSample],
        dailyContext: RawDailyContextCollection,
        preferredZones: (source: String, zones: [RawWorkoutZone])?
    ) async -> AthleteProfileContext {
        var ageYears: Int?
        if let dobComponents = try? healthStore.dateOfBirthComponents(),
           let dobDate = Calendar.current.date(from: dobComponents) {
            let years = Calendar.current.dateComponents([.year], from: dobDate, to: now).year
            if let years, years > 0, years < 130 {
                ageYears = years
            }
        }

        var biologicalSex: String?
        if let sexObj = try? healthStore.biologicalSex() {
            biologicalSex = WorkoutActivityTypeMapper.biologicalSexName(for: sexObj.biologicalSex)
        }

        var latestBodyMass = dailyContext.bodyMassKg.last?.value
        if latestBodyMass == nil,
           let sample = await queryLatestQuantitySample(identifier: .bodyMass, in: healthStore) {
            let value = sample.quantity.doubleValue(for: HKUnit.gramUnit(with: .kilo))
            if value.isFinite, value > 0 { latestBodyMass = value }
        }

        var latestRHR = dailyContext.restingHeartRate.last?.value
        if latestRHR == nil,
           let sample = await queryLatestQuantitySample(identifier: .restingHeartRate, in: healthStore) {
            let value = sample.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
            if value.isFinite, value > 0 { latestRHR = value }
        }

        var latestFTP = dailyContext.cyclingFTPWatts.last?.value
        if latestFTP == nil,
           let sample = await queryLatestQuantitySample(identifier: .cyclingFunctionalThresholdPower, in: healthStore) {
            let value = sample.quantity.doubleValue(for: .watt())
            if value.isFinite, value > 0 { latestFTP = value }
        }

        let latestVO2Max = vo2MaxSamples.last?.valueMlKgMin

        return AthleteProfileContext(
            ageYears: ageYears,
            biologicalSex: biologicalSex,
            latestBodyMassKg: latestBodyMass,
            latestRestingHeartRateBPM: latestRHR,
            latestVO2MaxMlKgMin: latestVO2Max,
            latestCyclingFTPWatts: latestFTP,
            preferredHeartRateZonesSource: preferredZones?.source,
            preferredHeartRateZones: preferredZones?.zones ?? []
        )
    }

    // MARK: - Low-Level Query & Extraction Helpers

    private func queryQuantitySamples(
        identifier: HKQuantityTypeIdentifier,
        predicate: NSPredicate?,
        in healthStore: HKHealthStore
    ) async -> [HKQuantitySample] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(identifier), predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .forward)]
        )
        do {
            return try await descriptor.result(for: healthStore)
        } catch {
            Self.logger.debug("Quantity query failed for \(identifier.rawValue, privacy: .public): \(Self.errorDetails(error), privacy: .public)")
            return []
        }
    }

    private func queryLatestQuantitySample(
        identifier: HKQuantityTypeIdentifier,
        in healthStore: HKHealthStore
    ) async -> HKQuantitySample? {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(identifier), predicate: nil)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)],
            limit: 1
        )
        do {
            return try await descriptor.result(for: healthStore).first
        } catch {
            Self.logger.debug("Latest quantity query failed for \(identifier.rawValue, privacy: .public): \(Self.errorDetails(error), privacy: .public)")
            return nil
        }
    }

    private func queryDailySamples(
        identifier: HKQuantityTypeIdentifier,
        predicate: NSPredicate?,
        unit: HKUnit,
        scale: Double,
        in healthStore: HKHealthStore
    ) async -> [RawDailyContextSample] {
        let samples = await queryQuantitySamples(identifier: identifier, predicate: predicate, in: healthStore)
        return samples.compactMap { sample in
            let raw = sample.quantity.doubleValue(for: unit) * scale
            guard raw.isFinite else { return nil }
            return RawDailyContextSample(date: sample.startDate, value: raw)
        }
    }

    private func extractDistanceMeters(
        from stats: [HKQuantityType: HKStatistics],
        activityType: HKWorkoutActivityType
    ) -> Double? {
        let preferredIdentifiers: [HKQuantityTypeIdentifier]
        switch activityType {
        case .cycling, .handCycling:
            preferredIdentifiers = [.distanceCycling, .distanceWalkingRunning, .distanceSwimming, .distanceRowing, .distancePaddleSports, .distanceCrossCountrySkiing]
        case .swimming:
            preferredIdentifiers = [.distanceSwimming, .distanceWalkingRunning, .distanceCycling, .distanceRowing, .distancePaddleSports, .distanceCrossCountrySkiing]
        case .rowing:
            preferredIdentifiers = [.distanceRowing, .distancePaddleSports, .distanceWalkingRunning, .distanceCycling, .distanceSwimming, .distanceCrossCountrySkiing]
        case .paddleSports:
            preferredIdentifiers = [.distancePaddleSports, .distanceRowing, .distanceWalkingRunning, .distanceCycling, .distanceSwimming, .distanceCrossCountrySkiing]
        case .crossCountrySkiing:
            preferredIdentifiers = [.distanceCrossCountrySkiing, .distanceWalkingRunning, .distanceCycling, .distanceSwimming, .distanceRowing, .distancePaddleSports]
        default:
            preferredIdentifiers = [.distanceWalkingRunning, .distanceCycling, .distanceSwimming, .distanceRowing, .distancePaddleSports, .distanceCrossCountrySkiing]
        }

        let meterUnit = HKUnit.meter()
        for identifier in preferredIdentifiers {
            if let value = sumDouble(from: stats, identifier: identifier, unit: meterUnit), value > 0 {
                return value
            }
        }
        return nil
    }

    private func sumDouble(
        from stats: [HKQuantityType: HKStatistics],
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit
    ) -> Double? {
        guard let quantity = stats[HKQuantityType(identifier)]?.sumQuantity() else { return nil }
        return safeDoubleValue(from: quantity, unit: unit)
    }

    private func averageDouble(
        from stats: [HKQuantityType: HKStatistics],
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit
    ) -> Double? {
        guard let quantity = stats[HKQuantityType(identifier)]?.averageQuantity() else { return nil }
        return safeDoubleValue(from: quantity, unit: unit)
    }

    private func minDouble(
        from stats: [HKQuantityType: HKStatistics],
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit
    ) -> Double? {
        guard let quantity = stats[HKQuantityType(identifier)]?.minimumQuantity() else { return nil }
        return safeDoubleValue(from: quantity, unit: unit)
    }

    private func maxDouble(
        from stats: [HKQuantityType: HKStatistics],
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit
    ) -> Double? {
        guard let quantity = stats[HKQuantityType(identifier)]?.maximumQuantity() else { return nil }
        return safeDoubleValue(from: quantity, unit: unit)
    }

    private func quantityDouble(
        from metadata: [String: Any]?,
        key: String,
        unit: HKUnit
    ) -> Double? {
        guard let quantity = metadata?[key] as? HKQuantity else { return nil }
        return safeDoubleValue(from: quantity, unit: unit)
    }

    private func extractHumidityPercent(from metadata: [String: Any]?) -> Double? {
        guard let raw = quantityDouble(from: metadata, key: HKMetadataKeyWeatherHumidity, unit: .percent()),
              (0...1).contains(raw) else {
            return nil
        }
        return raw * 100
    }

    private func safeDoubleValue(from quantity: HKQuantity?, unit: HKUnit) -> Double? {
        guard let quantity, quantity.is(compatibleWith: unit) else { return nil }
        let value = quantity.doubleValue(for: unit)
        return value.isFinite ? value : nil
    }

    private func averageFromSeries(_ values: [Double]) -> Double? {
        guard values.isEmpty == false else { return nil }
        let sum = values.reduce(0.0, +)
        let avg = sum / Double(values.count)
        return avg.isFinite ? avg : nil
    }

    private func buildWorkoutDebugSummary(from workouts: [RawWorkoutSample]) -> WorkoutDebugSummary {
        var summary = WorkoutDebugSummary()
        summary.workoutCount = workouts.count
        summary.earliestStartDate = workouts.first?.startDate
        summary.latestEndDate = workouts.last?.endDate

        var grouped: [String: (name: String, bundle: String, count: Int)] = [:]
        for workout in workouts {
            let key = "\(workout.sourceBundleIdentifier)|\(workout.sourceName)"
            if var existing = grouped[key] {
                existing.count += 1
                grouped[key] = existing
            } else {
                grouped[key] = (name: workout.sourceName, bundle: workout.sourceBundleIdentifier, count: 1)
            }
        }

        summary.sources = grouped.values.map {
            WorkoutSourceSummary(
                sourceName: $0.name,
                sourceBundleIdentifier: $0.bundle,
                workoutCount: $0.count
            )
        }
        .sorted { lhs, rhs in
            if lhs.workoutCount == rhs.workoutCount { return lhs.sourceName < rhs.sourceName }
            return lhs.workoutCount > rhs.workoutCount
        }

        return summary
    }
}
