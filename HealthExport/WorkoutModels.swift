//
//  WorkoutModels.swift
//  HealthExport
//
//  Models, activity mappers, and JSON export types for workouts and cardio context.
//

import Foundation
import HealthKit

// MARK: - Raw HealthKit Domain Models

public nonisolated struct RawHeartRatePoint: Sendable {
    public let timestamp: Date
    public let bpm: Double
}

public nonisolated struct RawSpeedPoint: Sendable {
    public let timestamp: Date
    public let speedMetersPerSecond: Double
}

public nonisolated struct RawPowerPoint: Sendable {
    public let timestamp: Date
    public let watts: Double
}

public nonisolated struct RawRoutePoint: Sendable {
    public let timestamp: Date
    public let latitude: Double
    public let longitude: Double
    public let altitudeMeters: Double?
    public let speedMetersPerSecond: Double?
    public let horizontalAccuracyMeters: Double?
}

public nonisolated struct RawWorkoutZone: Sendable {
    public let zone: Int
    public let minBPM: Double?
    public let maxBPM: Double?
    public let durationSeconds: TimeInterval
}

public nonisolated struct RawWorkoutZoneGroup: Sendable {
    public let source: String
    public let zones: [RawWorkoutZone]
}

public nonisolated struct RawWorkoutEvent: Sendable {
    public let typeName: String
    public let typeRaw: Int
    public let startDate: Date
    public let endDate: Date
    public let durationSeconds: TimeInterval
    public let metadataSummary: [String: String]?
}

public nonisolated struct RawWorkoutActivity: Identifiable, Sendable {
    public var id: String { uuid }
    public let uuid: String
    public let activityTypeRaw: UInt
    public let activityTypeName: String
    public let startDate: Date
    public let endDate: Date?
    public let durationSeconds: TimeInterval
    public let distanceMeters: Double?
    public let activeEnergyKcal: Double?
    public let averageHeartRateBPM: Double?
    public let minHeartRateBPM: Double?
    public let maxHeartRateBPM: Double?
    public let averageSpeedMetersPerSecond: Double?
    public let averagePowerWatts: Double?
    public let nativeHeartRateZoneGroup: RawWorkoutZoneGroup?
}

public nonisolated struct RawWorkoutSample: Identifiable, Sendable {
    public var id: String { uuid }
    public let uuid: String
    public let activityTypeRaw: UInt
    public let activityTypeName: String
    public let isIndoor: Bool?
    public let startDate: Date
    public let endDate: Date
    public let durationSeconds: TimeInterval
    public let elapsedSeconds: TimeInterval
    public let sourceName: String
    public let sourceBundleIdentifier: String
    public let sourceVersion: String?
    public let deviceName: String?
    public let deviceModel: String?

    public let distanceMeters: Double?
    public let activeEnergyKcal: Double?
    public let basalEnergyKcal: Double?
    public let elevationAscendedMeters: Double?
    public let elevationDescendedMeters: Double?
    public let averageSpeedMetersPerSecond: Double?
    public let maximumSpeedMetersPerSecond: Double?
    public let averageHeartRateBPM: Double?
    public let minHeartRateBPM: Double?
    public let maxHeartRateBPM: Double?
    public let heartRateRecoveryOneMinuteBPM: Double?
    public let effortScore: Double?
    public let estimatedEffortScore: Double?
    public let averageMETs: Double?
    public let runningPowerAvgWatts: Double?
    public let runningStrideLengthAvgMeters: Double?
    public let runningVerticalOscillationAvgCm: Double?
    public let runningGroundContactTimeAvgMs: Double?
    public let stepCount: Double?
    public let cadenceAvgSPM: Double?
    public let cyclingPowerAvgWatts: Double?
    public let cyclingCadenceAvgRPM: Double?
    public let weatherTemperatureCelsius: Double?
    public let weatherHumidityPercent: Double?

    public let nativeHeartRateZoneGroup: RawWorkoutZoneGroup?
    public let activities: [RawWorkoutActivity]
    public let events: [RawWorkoutEvent]
    public let heartRateSeries: [RawHeartRatePoint]
    public let speedSeries: [RawSpeedPoint]
    public let powerSeries: [RawPowerPoint]
    public let routePoints: [RawRoutePoint]?
}

public nonisolated struct RawVO2MaxSample: Identifiable, Sendable {
    public var id: String { uuid }
    public let uuid: String
    public let date: Date
    public let valueMlKgMin: Double
    public let sourceName: String
    public let testType: String?
}

public nonisolated struct RawLowCardioFitnessEvent: Identifiable, Sendable {
    public var id: String { uuid }
    public let uuid: String
    public let startDate: Date
    public let endDate: Date
    public let valueRaw: Int
    public let sourceName: String
}

public nonisolated struct RawDailyContextSample: Sendable {
    public let date: Date
    public let value: Double
}

public nonisolated struct RawDailyContextCollection: Sendable {
    public var restingHeartRate: [RawDailyContextSample]
    public var hrvSDNN: [RawDailyContextSample]
    public var respiratoryRate: [RawDailyContextSample]
    public var oxygenSaturation: [RawDailyContextSample]
    public var exerciseMinutes: [RawDailyContextSample]
    public var bodyMassKg: [RawDailyContextSample]
    public var cyclingFTPWatts: [RawDailyContextSample]

    public init(
        restingHeartRate: [RawDailyContextSample] = [],
        hrvSDNN: [RawDailyContextSample] = [],
        respiratoryRate: [RawDailyContextSample] = [],
        oxygenSaturation: [RawDailyContextSample] = [],
        exerciseMinutes: [RawDailyContextSample] = [],
        bodyMassKg: [RawDailyContextSample] = [],
        cyclingFTPWatts: [RawDailyContextSample] = []
    ) {
        self.restingHeartRate = restingHeartRate
        self.hrvSDNN = hrvSDNN
        self.respiratoryRate = respiratoryRate
        self.oxygenSaturation = oxygenSaturation
        self.exerciseMinutes = exerciseMinutes
        self.bodyMassKg = bodyMassKg
        self.cyclingFTPWatts = cyclingFTPWatts
    }
}

public nonisolated struct AthleteProfileContext: Sendable {
    public var ageYears: Int?
    public var biologicalSex: String?
    public var latestBodyMassKg: Double?
    public var latestRestingHeartRateBPM: Double?
    public var latestVO2MaxMlKgMin: Double?
    public var latestCyclingFTPWatts: Double?
    public var preferredHeartRateZonesSource: String?
    public var preferredHeartRateZones: [RawWorkoutZone]

    public init(
        ageYears: Int? = nil,
        biologicalSex: String? = nil,
        latestBodyMassKg: Double? = nil,
        latestRestingHeartRateBPM: Double? = nil,
        latestVO2MaxMlKgMin: Double? = nil,
        latestCyclingFTPWatts: Double? = nil,
        preferredHeartRateZonesSource: String? = nil,
        preferredHeartRateZones: [RawWorkoutZone] = []
    ) {
        self.ageYears = ageYears
        self.biologicalSex = biologicalSex
        self.latestBodyMassKg = latestBodyMassKg
        self.latestRestingHeartRateBPM = latestRestingHeartRateBPM
        self.latestVO2MaxMlKgMin = latestVO2MaxMlKgMin
        self.latestCyclingFTPWatts = latestCyclingFTPWatts
        self.preferredHeartRateZonesSource = preferredHeartRateZonesSource
        self.preferredHeartRateZones = preferredHeartRateZones
    }
}

public nonisolated struct WorkoutSourceSummary: Identifiable, Sendable {
    public var id: String { "\(sourceBundleIdentifier)|\(sourceName)" }
    public let sourceName: String
    public let sourceBundleIdentifier: String
    public let workoutCount: Int
}

public nonisolated struct WorkoutDebugSummary: Sendable {
    public var workoutCount: Int
    public var earliestStartDate: Date?
    public var latestEndDate: Date?
    public var sources: [WorkoutSourceSummary]

    public init(
        workoutCount: Int = 0,
        earliestStartDate: Date? = nil,
        latestEndDate: Date? = nil,
        sources: [WorkoutSourceSummary] = []
    ) {
        self.workoutCount = workoutCount
        self.earliestStartDate = earliestStartDate
        self.latestEndDate = latestEndDate
        self.sources = sources
    }
}

public nonisolated struct WorkoutLoadBundle: Sendable {
    public var workouts: [RawWorkoutSample]
    public var vo2MaxSamples: [RawVO2MaxSample]
    public var lowCardioFitnessEvents: [RawLowCardioFitnessEvent]
    public var dailyContext: RawDailyContextCollection
    public var athleteProfile: AthleteProfileContext
    public var debugSummary: WorkoutDebugSummary
    public var loadedRangeDays: Int
    public var loadedAt: Date

    public init(
        workouts: [RawWorkoutSample] = [],
        vo2MaxSamples: [RawVO2MaxSample] = [],
        lowCardioFitnessEvents: [RawLowCardioFitnessEvent] = [],
        dailyContext: RawDailyContextCollection = RawDailyContextCollection(),
        athleteProfile: AthleteProfileContext = AthleteProfileContext(),
        debugSummary: WorkoutDebugSummary = WorkoutDebugSummary(),
        loadedRangeDays: Int = 30,
        loadedAt: Date = Date()
    ) {
        self.workouts = workouts
        self.vo2MaxSamples = vo2MaxSamples
        self.lowCardioFitnessEvents = lowCardioFitnessEvents
        self.dailyContext = dailyContext
        self.athleteProfile = athleteProfile
        self.debugSummary = debugSummary
        self.loadedRangeDays = loadedRangeDays
        self.loadedAt = loadedAt
    }
}

// MARK: - UI Summary Models

public nonisolated struct WorkoutZoneTotals: Sendable {
    public let z1Seconds: Int
    public let z2Seconds: Int
    public let z3Seconds: Int
    public let z4Seconds: Int
    public let z5Seconds: Int

    public var totalSeconds: Int {
        z1Seconds + z2Seconds + z3Seconds + z4Seconds + z5Seconds
    }

    public var z2Percent: Double? {
        guard totalSeconds > 0 else { return nil }
        return (Double(z2Seconds) / Double(totalSeconds)) * 100.0
    }

    public var z45Percent: Double? {
        guard totalSeconds > 0 else { return nil }
        return (Double(z4Seconds + z5Seconds) / Double(totalSeconds)) * 100.0
    }

    public static let empty = WorkoutZoneTotals(
        z1Seconds: 0,
        z2Seconds: 0,
        z3Seconds: 0,
        z4Seconds: 0,
        z5Seconds: 0
    )
}

public nonisolated struct WorkoutDisplayItem: Identifiable, Sendable {
    public let id: String
    public let activityTypeName: String
    public let displayName: String
    public let sfSymbol: String
    public let startDate: Date
    public let durationSeconds: Int
    public let distanceMeters: Double?
    public let averagePaceFormatted: String?
    public let averageHeartRateBPM: Double?
    public let heartRateRecovery1MinBPM: Double?
    public let effortScore: Double?
    public let isIndoor: Bool?
}

public nonisolated struct WorkoutUISummary: Sendable {
    public let workoutCount: Int
    public let totalDurationSeconds: Int
    public let totalDistanceMeters: Double
    public let totalActiveEnergyKcal: Double
    public let latestVO2MaxMlKgMin: Double?
    public let zoneTotals: WorkoutZoneTotals
    public let items: [WorkoutDisplayItem]

    public static let empty = WorkoutUISummary(
        workoutCount: 0,
        totalDurationSeconds: 0,
        totalDistanceMeters: 0,
        totalActiveEnergyKcal: 0,
        latestVO2MaxMlKgMin: nil,
        zoneTotals: .empty,
        items: []
    )
}

// MARK: - HealthKit Enum Mappers

public nonisolated enum WorkoutActivityTypeMapper {
    public static func name(for activityType: HKWorkoutActivityType) -> String {
        switch activityType {
        case .running: return "running"
        case .cycling: return "cycling"
        case .swimming: return "swimming"
        case .walking: return "walking"
        case .hiking: return "hiking"
        case .highIntensityIntervalTraining: return "highIntensityIntervalTraining"
        case .rowing: return "rowing"
        case .elliptical: return "elliptical"
        case .stairClimbing: return "stairClimbing"
        case .stairs: return "stairs"
        case .traditionalStrengthTraining: return "traditionalStrengthTraining"
        case .functionalStrengthTraining: return "functionalStrengthTraining"
        case .coreTraining: return "coreTraining"
        case .crossTraining: return "crossTraining"
        case .mixedCardio: return "mixedCardio"
        case .yoga: return "yoga"
        case .pilates: return "pilates"
        case .jumpRope: return "jumpRope"
        case .kickboxing: return "kickboxing"
        case .boxing: return "boxing"
        case .curling: return "curling"
        case .martialArts: return "martialArts"
        case .taiChi: return "taiChi"
        case .crossCountrySkiing: return "crossCountrySkiing"
        case .downhillSkiing: return "downhillSkiing"
        case .snowboarding: return "snowboarding"
        case .skatingSports: return "skatingSports"
        case .paddleSports: return "paddleSports"
        case .swimBikeRun: return "swimBikeRun"
        case .transition: return "transition"
        case .cooldown: return "cooldown"
        case .flexibility: return "flexibility"
        case .mindAndBody: return "mindAndBody"
        case .tennis: return "tennis"
        case .tableTennis: return "tableTennis"
        case .badminton: return "badminton"
        case .pickleball: return "pickleball"
        case .squash: return "squash"
        case .racquetball: return "racquetball"
        case .basketball: return "basketball"
        case .soccer: return "soccer"
        case .americanFootball: return "americanFootball"
        case .volleyball: return "volleyball"
        case .baseball: return "baseball"
        case .softball: return "softball"
        case .hockey: return "hockey"
        case .golf: return "golf"
        case .climbing: return "climbing"
        case .cardioDance: return "cardioDance"
        case .socialDance: return "socialDance"
        case .barre: return "barre"
        case .stepTraining: return "stepTraining"
        case .handCycling: return "handCycling"
        case .wheelchairRunPace: return "wheelchairRunPace"
        case .wheelchairWalkPace: return "wheelchairWalkPace"
        case .surfingSports: return "surfingSports"
        case .waterFitness: return "waterFitness"
        case .waterPolo: return "waterPolo"
        case .waterSports: return "waterSports"
        case .sailing: return "sailing"
        case .underwaterDiving: return "underwaterDiving"
        case .snowSports: return "snowSports"
        case .trackAndField: return "trackAndField"
        case .gymnastics: return "gymnastics"
        case .wrestling: return "wrestling"
        case .fencing: return "fencing"
        case .equestrianSports: return "equestrianSports"
        case .rugby: return "rugby"
        case .lacrosse: return "lacrosse"
        case .cricket: return "cricket"
        case .handball: return "handball"
        case .australianFootball: return "australianFootball"
        case .bowling: return "bowling"
        case .archery: return "archery"
        case .fishing: return "fishing"
        case .hunting: return "hunting"
        case .play: return "play"
        case .preparationAndRecovery: return "preparationAndRecovery"
        case .discSports: return "discSports"
        case .fitnessGaming: return "fitnessGaming"
        case .other: return "other"
        default:
            return "activity_\(activityType.rawValue)"
        }
    }

    public static func displayName(for activityTypeName: String) -> String {
        switch activityTypeName {
        case "running": return "Running"
        case "cycling": return "Cycling"
        case "swimming": return "Swimming"
        case "walking": return "Walking"
        case "hiking": return "Hiking"
        case "highIntensityIntervalTraining": return "HIIT"
        case "rowing": return "Rowing"
        case "elliptical": return "Elliptical"
        case "stairClimbing", "stairs": return "Stair Climbing"
        case "traditionalStrengthTraining": return "Strength Training"
        case "functionalStrengthTraining": return "Functional Strength"
        case "coreTraining": return "Core Training"
        case "crossTraining": return "Cross Training"
        case "mixedCardio": return "Mixed Cardio"
        case "yoga": return "Yoga"
        case "pilates": return "Pilates"
        case "jumpRope": return "Jump Rope"
        case "kickboxing": return "Kickboxing"
        case "boxing": return "Boxing"
        case "crossCountrySkiing": return "XC Skiing"
        case "downhillSkiing": return "Downhill Skiing"
        case "snowboarding": return "Snowboarding"
        case "paddleSports": return "Paddle Sports"
        case "swimBikeRun": return "Multisport"
        case "cooldown": return "Cooldown"
        case "flexibility": return "Flexibility"
        case "tennis": return "Tennis"
        case "pickleball": return "Pickleball"
        case "basketball": return "Basketball"
        case "soccer": return "Soccer"
        case "climbing": return "Climbing"
        case "other": return "Workout"
        default:
            return activityTypeName
                .replacingOccurrences(of: "_", with: " ")
                .capitalized
        }
    }

    public static func sfSymbol(for activityTypeName: String) -> String {
        switch activityTypeName {
        case "running", "trackAndField": return "figure.run"
        case "cycling", "handCycling": return "figure.outdoor.cycle"
        case "swimming", "waterFitness", "waterPolo", "waterSports": return "figure.pool.swim"
        case "walking": return "figure.walk"
        case "hiking": return "figure.hiking"
        case "highIntensityIntervalTraining": return "figure.highintensity.intervaltraining"
        case "rowing": return "figure.rower"
        case "elliptical": return "figure.elliptical"
        case "stairClimbing", "stairs", "stepTraining": return "figure.stair.stepper"
        case "traditionalStrengthTraining": return "figure.strengthtraining.traditional"
        case "functionalStrengthTraining": return "figure.strengthtraining.functional"
        case "coreTraining": return "figure.core.training"
        case "crossTraining": return "figure.cross.training"
        case "mixedCardio": return "figure.mixed.cardio"
        case "yoga": return "figure.yoga"
        case "pilates": return "figure.pilates"
        case "jumpRope": return "figure.jumprope"
        case "kickboxing": return "figure.kickboxing"
        case "boxing": return "figure.boxing"
        case "martialArts": return "figure.martial.arts"
        case "crossCountrySkiing": return "figure.skiing.crosscountry"
        case "downhillSkiing": return "figure.skiing.downhill"
        case "snowboarding": return "figure.snowboarding"
        case "skatingSports": return "figure.skating"
        case "paddleSports": return "figure.outdoor.rowing"
        case "cooldown": return "figure.cooldown"
        case "flexibility": return "figure.flexibility"
        case "mindAndBody": return "figure.mind.and.body"
        case "tennis": return "figure.tennis"
        case "tableTennis": return "figure.table.tennis"
        case "badminton": return "figure.badminton"
        case "pickleball": return "figure.pickleball"
        case "squash": return "figure.squash"
        case "racquetball": return "figure.racquetball"
        case "basketball": return "figure.basketball"
        case "soccer": return "figure.soccer"
        case "volleyball": return "figure.volleyball"
        case "golf": return "figure.golf"
        case "climbing": return "figure.climbing"
        case "cardioDance", "socialDance": return "figure.dance"
        case "barre": return "figure.barre"
        default: return "figure.mixed.cardio"
        }
    }

    public static func eventTypeName(for eventType: HKWorkoutEventType) -> String {
        switch eventType {
        case .pause: return "pause"
        case .resume: return "resume"
        case .lap: return "lap"
        case .marker: return "marker"
        case .motionPaused: return "motion_paused"
        case .motionResumed: return "motion_resumed"
        case .segment: return "segment"
        case .pauseOrResumeRequest: return "pause_or_resume_request"
        @unknown default:
            return "unknown(\(eventType.rawValue))"
        }
    }

    public static func biologicalSexName(for sex: HKBiologicalSex) -> String? {
        switch sex {
        case .female: return "female"
        case .male: return "male"
        case .other: return "other"
        case .notSet: return nil
        @unknown default: return nil
        }
    }

    public static func vo2MaxTestTypeName(for rawValue: Int) -> String? {
        guard let testType = HKVO2MaxTestType(rawValue: rawValue) else {
            return "unknown(\(rawValue))"
        }
        switch testType {
        case .maxExercise: return "max_exercise"
        case .predictionSubMaxExercise: return "prediction_sub_max_exercise"
        case .predictionNonExercise: return "prediction_non_exercise"
        case .predictionStepTest: return "prediction_step_test"
        @unknown default:
            return "unknown(\(rawValue))"
        }
    }
}

// MARK: - JSON Export Output Structs (Section 3 Schema)

nonisolated struct WorkoutExportDocument: Encodable {
    let export_version: String
    let export_type: String
    let generated_at: String
    let settings: WorkoutExportSettingsOut
    let athlete_profile: AthleteProfileOut
    let vo2_max_samples: [VO2MaxSampleOut]
    let low_cardio_fitness_events: [LowCardioFitnessEventOut]
    let daily_context: [DailyContextOut]
    let summary: WorkoutPeriodSummaryOut
    let workouts: [WorkoutOut]
}

nonisolated struct WorkoutExportSettingsOut: Encodable {
    let calendar_timezone: String
    let range_days: Int
    let include_time_series: Bool
    let include_vo2_max: Bool
    let include_route_points: Bool
}

nonisolated struct PreferredZoneOut: Encodable {
    let zone: Int
    let min_bpm: Double?
    let max_bpm: Double?

    private enum CodingKeys: String, CodingKey {
        case zone
        case min_bpm
        case max_bpm
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(zone, forKey: .zone)
        if let min_bpm {
            try container.encode(min_bpm, forKey: .min_bpm)
        } else {
            try container.encodeNil(forKey: .min_bpm)
        }
        if let max_bpm {
            try container.encode(max_bpm, forKey: .max_bpm)
        } else {
            try container.encodeNil(forKey: .max_bpm)
        }
    }
}

nonisolated struct AthleteProfileOut: Encodable {
    let age_years: Int?
    let biological_sex: String?
    let latest_body_mass_kg: Double?
    let latest_resting_hr_bpm: Double?
    let latest_vo2_max_ml_kg_min: Double?
    let latest_cycling_ftp_w: Double?
    let preferred_hr_zones_source: String?
    let preferred_hr_zones: [PreferredZoneOut]

    private enum CodingKeys: String, CodingKey {
        case age_years
        case biological_sex
        case latest_body_mass_kg
        case latest_resting_hr_bpm
        case latest_vo2_max_ml_kg_min
        case latest_cycling_ftp_w
        case preferred_hr_zones_source
        case preferred_hr_zones
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(age_years, forKey: .age_years)
        try container.encode(biological_sex, forKey: .biological_sex)
        try container.encode(latest_body_mass_kg, forKey: .latest_body_mass_kg)
        try container.encode(latest_resting_hr_bpm, forKey: .latest_resting_hr_bpm)
        try container.encode(latest_vo2_max_ml_kg_min, forKey: .latest_vo2_max_ml_kg_min)
        try container.encode(latest_cycling_ftp_w, forKey: .latest_cycling_ftp_w)
        try container.encode(preferred_hr_zones_source, forKey: .preferred_hr_zones_source)
        try container.encode(preferred_hr_zones, forKey: .preferred_hr_zones)
    }
}

nonisolated struct VO2MaxSampleOut: Encodable {
    let uuid: String
    let date: String
    let value_ml_kg_min: Double
    let source_name: String
    let test_type: String?
}

nonisolated struct LowCardioFitnessEventOut: Encodable {
    let uuid: String
    let start_date: String
    let end_date: String
    let value_raw: Int
    let source_name: String
}

nonisolated struct DailyContextOut: Encodable {
    let date: String
    let resting_hr_bpm: Double?
    let hrv_sdnn_ms: Double?
    let respiratory_rate_bpm: Double?
    let oxygen_saturation_percent: Double?
    let exercise_minutes: Int?
    let body_mass_kg: Double?
}

nonisolated struct ZoneSecondsTotalsOut: Encodable {
    let z1: Int
    let z2: Int
    let z3: Int
    let z4: Int
    let z5: Int
}

nonisolated struct WorkoutPeriodSummaryOut: Encodable {
    let workout_count: Int
    let total_duration_seconds: Int
    let total_distance_meters: Double
    let total_active_energy_kcal: Double
    let zone_seconds_totals: ZoneSecondsTotalsOut
}

nonisolated struct WorkoutMetricsOut: Encodable {
    let distance_meters: Double?
    let active_energy_kcal: Double?
    let basal_energy_kcal: Double?
    let elevation_ascended_meters: Double?
    let elevation_descended_meters: Double?
    let average_speed_m_s: Double?
    let average_pace_sec_per_km: Double?
    let average_pace_formatted: String?
    let average_hr_bpm: Double?
    let min_hr_bpm: Double?
    let max_hr_bpm: Double?
    let hr_recovery_1min_bpm: Double?
    let effort_score: Double?
    let estimated_effort_score: Double?
    let average_mets: Double?
    let running_power_avg_w: Double?
    let running_stride_length_avg_m: Double?
    let running_vertical_oscillation_avg_cm: Double?
    let running_ground_contact_time_avg_ms: Double?
    let cadence_avg_spm: Double?
    let cycling_power_avg_w: Double?
    let cycling_cadence_avg_rpm: Double?
    let weather_temp_c: Double?
    let weather_humidity_percent: Double?
}

nonisolated struct WorkoutDerivedMetricsOut: Encodable {
    let edwards_trimp: Double?
    let efficiency_factor: Double?
    let aerobic_decoupling_percent: Double?
    let zone_1_2_percent: Double?
    let zone_3_percent: Double?
    let zone_4_5_percent: Double?
}

nonisolated struct WorkoutZoneOut: Encodable {
    let zone: Int
    let min_bpm: Double?
    let max_bpm: Double?
    let seconds: Int
    let percent: Double

    private enum CodingKeys: String, CodingKey {
        case zone
        case min_bpm
        case max_bpm
        case seconds
        case percent
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(zone, forKey: .zone)
        if let min_bpm {
            try container.encode(min_bpm, forKey: .min_bpm)
        } else {
            try container.encodeNil(forKey: .min_bpm)
        }
        if let max_bpm {
            try container.encode(max_bpm, forKey: .max_bpm)
        } else {
            try container.encodeNil(forKey: .max_bpm)
        }
        try container.encode(seconds, forKey: .seconds)
        try container.encode(percent, forKey: .percent)
    }
}

nonisolated struct WorkoutHeartRateZonesOut: Encodable {
    let source: String
    let zones: [WorkoutZoneOut]
}

nonisolated struct WorkoutActivityOut: Encodable {
    let uuid: String
    let activity_type: String
    let activity_type_raw: UInt
    let start_date: String
    let end_date: String?
    let duration_seconds: Int
    let distance_meters: Double?
    let active_energy_kcal: Double?
    let average_hr_bpm: Double?
    let min_hr_bpm: Double?
    let max_hr_bpm: Double?
    let average_speed_m_s: Double?
    let average_power_w: Double?
    let heart_rate_zones: WorkoutHeartRateZonesOut?
}

nonisolated struct WorkoutEventOut: Encodable {
    let type: String
    let type_raw: Int
    let start_date: String
    let end_date: String
    let duration_seconds: Int
    let metadata: [String: String]?
}

nonisolated struct HeartRatePointOut: Encodable {
    let elapsed_seconds: Int
    let timestamp: String
    let bpm: Double
}

nonisolated struct SpeedPointOut: Encodable {
    let elapsed_seconds: Int
    let timestamp: String
    let speed_m_s: Double
}

nonisolated struct PowerPointOut: Encodable {
    let elapsed_seconds: Int
    let timestamp: String
    let watts: Double
}

nonisolated struct RoutePointOut: Encodable {
    let elapsed_seconds: Int
    let timestamp: String
    let latitude: Double
    let longitude: Double
    let altitude_m: Double?
    let speed_m_s: Double?
    let horizontal_accuracy_m: Double?
}

nonisolated struct WorkoutOut: Encodable {
    let uuid: String
    let activity_type: String
    let activity_type_raw: UInt
    let is_indoor: Bool?
    let start_date: String
    let end_date: String
    let duration_seconds: Int
    let elapsed_seconds: Int
    let source_name: String
    let source_bundle_identifier: String
    let device_name: String?
    let metrics: WorkoutMetricsOut
    let derived: WorkoutDerivedMetricsOut
    let heart_rate_zones: WorkoutHeartRateZonesOut?
    let activities: [WorkoutActivityOut]
    let events: [WorkoutEventOut]
    let heart_rate_series: [HeartRatePointOut]?
    let speed_series: [SpeedPointOut]?
    let power_series: [PowerPointOut]?
    let route_points: [RoutePointOut]?

    private enum CodingKeys: String, CodingKey {
        case uuid
        case activity_type
        case activity_type_raw
        case is_indoor
        case start_date
        case end_date
        case duration_seconds
        case elapsed_seconds
        case source_name
        case source_bundle_identifier
        case device_name
        case metrics
        case derived
        case heart_rate_zones
        case activities
        case events
        case heart_rate_series
        case speed_series
        case power_series
        case route_points
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(uuid, forKey: .uuid)
        try container.encode(activity_type, forKey: .activity_type)
        try container.encode(activity_type_raw, forKey: .activity_type_raw)
        try container.encode(is_indoor, forKey: .is_indoor)
        try container.encode(start_date, forKey: .start_date)
        try container.encode(end_date, forKey: .end_date)
        try container.encode(duration_seconds, forKey: .duration_seconds)
        try container.encode(elapsed_seconds, forKey: .elapsed_seconds)
        try container.encode(source_name, forKey: .source_name)
        try container.encode(source_bundle_identifier, forKey: .source_bundle_identifier)
        try container.encode(device_name, forKey: .device_name)
        try container.encode(metrics, forKey: .metrics)
        try container.encode(derived, forKey: .derived)
        try container.encode(heart_rate_zones, forKey: .heart_rate_zones)
        try container.encode(activities, forKey: .activities)
        try container.encode(events, forKey: .events)
        try container.encode(heart_rate_series, forKey: .heart_rate_series)
        try container.encode(speed_series, forKey: .speed_series)
        try container.encode(power_series, forKey: .power_series)
        try container.encode(route_points, forKey: .route_points)
    }
}
