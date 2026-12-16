import Foundation

// MARK: - Motion

/// Coarse activity state derived from CMMotionActivity (or from GPS speed when
/// motion activity is unavailable).
public enum MotionState: String, Codable, Sendable, CaseIterable {
    case unknown
    case stationary
    case walking
    case running
    case cycling
    case automotive

    public var isOnFoot: Bool { self == .walking || self == .running }
}

// MARK: - Sensor reading

/// One fused sensor snapshot. The recorder emits one reading per altimeter update
/// (about 1 Hz), stamped with the latest known location and motion state, or one
/// per location update when no barometer is available.
public struct SensorReading: Codable, Hashable, Sendable {
    public var timestamp: Date
    /// Barometric pressure in kilopascals (CMAltimeter reports kPa).
    public var pressure: Double?
    /// Barometric altitude change in metres since the altimeter session started.
    public var relativeAltitude: Double?
    /// CMAbsoluteAltitudeData altitude (GPS + barometer fused by iOS), metres.
    public var absoluteAltitude: Double?
    /// CLLocation.altitude, metres. Supplementary only: poor inside structures.
    public var gpsAltitude: Double?
    public var gpsVerticalAccuracy: Double?
    public var horizontalAccuracy: Double?
    public var latitude: Double?
    public var longitude: Double?
    /// CLLocation.speed in m/s, nil when invalid.
    public var speed: Double?
    public var motionState: MotionState
    /// Step counter state (CMPedometer events): true while steps are being
    /// detected. Reacts within ~1-2 s, much faster than the activity label.
    /// nil when unknown.
    public var stepping: Bool?

    /// On foot by either the activity label or the step counter.
    public var isOnFoot: Bool { stepping == true || motionState.isOnFoot }

    public init(
        timestamp: Date,
        pressure: Double? = nil,
        relativeAltitude: Double? = nil,
        absoluteAltitude: Double? = nil,
        gpsAltitude: Double? = nil,
        gpsVerticalAccuracy: Double? = nil,
        horizontalAccuracy: Double? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        speed: Double? = nil,
        motionState: MotionState = .unknown,
        stepping: Bool? = nil
    ) {
        self.timestamp = timestamp
        self.pressure = pressure
        self.relativeAltitude = relativeAltitude
        self.absoluteAltitude = absoluteAltitude
        self.gpsAltitude = gpsAltitude
        self.gpsVerticalAccuracy = gpsVerticalAccuracy
        self.horizontalAccuracy = horizontalAccuracy
        self.latitude = latitude
        self.longitude = longitude
        self.speed = speed
        self.motionState = motionState
        self.stepping = stepping
    }
}

// MARK: - Garage

public struct CalibrationSample: Codable, Hashable, Identifiable, Sendable {
    public enum Source: String, Codable, Sendable {
        /// Recorded in the calibration workflow.
        case calibration
        /// Learned from a parking session the user confirmed.
        case confirmedSession
    }

    public var id: UUID
    public var timestamp: Date
    /// Height in metres relative to the garage's entrance floor (entrance = 0).
    public var relativeHeight: Double
    /// Pressure at the moment of the sample, kPa. Informational: absolute pressure
    /// varies with weather, so it is never compared across days.
    public var pressure: Double?
    public var absoluteAltitude: Double?
    public var source: Source
    public var weight: Double

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        relativeHeight: Double,
        pressure: Double? = nil,
        absoluteAltitude: Double? = nil,
        source: Source = .calibration,
        weight: Double = 1.0
    ) {
        self.id = id
        self.timestamp = timestamp
        self.relativeHeight = relativeHeight
        self.pressure = pressure
        self.absoluteAltitude = absoluteAltitude
        self.source = source
        self.weight = weight
    }
}

public struct GarageFloor: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var displayName: String
    /// Ordering index, increasing upwards. Basements are negative, the entrance
    /// floor is usually 0, but any integers work.
    public var floorIndex: Int
    /// User-configured height in metres relative to the entrance floor. Used when
    /// the floor has no calibration samples yet.
    public var configuredHeight: Double?
    /// Calibrated height relative to the entrance floor (derived from samples).
    public var referenceAltitude: Double?
    /// Spread (1 sigma, metres) of the calibrated height.
    public var referenceSigma: Double?
    /// Most recent pressure recorded on this floor (kPa), informational.
    public var referencePressure: Double?
    public var calibrationSamples: [CalibrationSample]

    public init(
        id: UUID = UUID(),
        displayName: String,
        floorIndex: Int,
        configuredHeight: Double? = nil,
        referenceAltitude: Double? = nil,
        referenceSigma: Double? = nil,
        referencePressure: Double? = nil,
        calibrationSamples: [CalibrationSample] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.floorIndex = floorIndex
        self.configuredHeight = configuredHeight
        self.referenceAltitude = referenceAltitude
        self.referenceSigma = referenceSigma
        self.referencePressure = referencePressure
        self.calibrationSamples = calibrationSamples
    }

    public var isCalibrated: Bool { calibrationSamples.contains { $0.source == .calibration } }
}

/// A record of one calibration run (walk or drive through the garage).
public struct CalibrationProfile: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var createdAt: Date
    public var anchorFloorID: UUID
    public var recordedFloorIDs: [UUID]

    public init(id: UUID = UUID(), createdAt: Date = Date(), anchorFloorID: UUID, recordedFloorIDs: [UUID] = []) {
        self.id = id
        self.createdAt = createdAt
        self.anchorFloorID = anchorFloorID
        self.recordedFloorIDs = recordedFloorIDs
    }
}

public struct Garage: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var latitude: Double
    public var longitude: Double
    /// Geofence radius in metres for arrival / departure. iOS needs >= ~100 m to be
    /// reliable; 150-200 m is a good default.
    public var geofenceRadius: Double
    /// Radius in metres around the coordinate considered "at the entrance". The
    /// barometric baseline is taken when the car is this close.
    public var entranceRadius: Double
    public var floors: [GarageFloor]
    /// The floor you drive in on. Heights are relative to this floor.
    public var entranceFloorID: UUID?
    public var namingScheme: FloorNamingScheme
    /// Default floor-to-floor spacing in metres used for uncalibrated floors.
    public var defaultFloorHeight: Double
    public var isAutoDetectionEnabled: Bool
    public var calibrationProfiles: [CalibrationProfile]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        latitude: Double,
        longitude: Double,
        geofenceRadius: Double = 150,
        entranceRadius: Double = 40,
        floors: [GarageFloor] = [],
        entranceFloorID: UUID? = nil,
        namingScheme: FloorNamingScheme = .p,
        defaultFloorHeight: Double = 3.0,
        isAutoDetectionEnabled: Bool = true,
        calibrationProfiles: [CalibrationProfile] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.geofenceRadius = geofenceRadius
        self.entranceRadius = entranceRadius
        self.floors = floors
        self.entranceFloorID = entranceFloorID
        self.namingScheme = namingScheme
        self.defaultFloorHeight = defaultFloorHeight
        self.isAutoDetectionEnabled = isAutoDetectionEnabled
        self.calibrationProfiles = calibrationProfiles
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var sortedFloors: [GarageFloor] { floors.sorted { $0.floorIndex < $1.floorIndex } }

    public var entranceFloor: GarageFloor? {
        if let id = entranceFloorID, let floor = floors.first(where: { $0.id == id }) { return floor }
        return floors.min { abs($0.floorIndex) < abs($1.floorIndex) }
    }

    public func floor(id: UUID?) -> GarageFloor? {
        guard let id else { return nil }
        return floors.first { $0.id == id }
    }

    public var calibratedFloorCount: Int { floors.filter(\.isCalibrated).count }
}

// MARK: - Parking session

public enum SessionStatus: String, Codable, Sendable {
    /// Garage arrival detected, floor not yet determined.
    case detecting
    /// A floor estimate exists but confidence is below the auto-accept threshold.
    case uncertain
    /// Automatically detected with high confidence, not yet confirmed by the user.
    case detected
    /// Confirmed (or manually set) by the user.
    case confirmed
}

public enum DetectionMethod: String, Codable, Sendable {
    case barometric
    case barometricAndGPS
    case gpsAltitude
    case historyPrior
    case manual

    public var label: String {
        switch self {
        case .barometric: return "Barometer"
        case .barometricAndGPS: return "Barometer + GPS"
        case .gpsAltitude: return "GPS altitude"
        case .historyPrior: return "Parking history"
        case .manual: return "Manual"
        }
    }
}

public struct FloorCandidate: Codable, Hashable, Sendable {
    public var floorID: UUID
    public var floorName: String
    public var probability: Double

    public init(floorID: UUID, floorName: String, probability: Double) {
        self.floorID = floorID
        self.floorName = floorName
        self.probability = probability
    }
}

public struct ParkingSession: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var garageID: UUID
    public var garageName: String
    public var floorID: UUID?
    public var floorName: String?
    /// When the car was parked (end of driving). For a session still detecting,
    /// this is the arrival time.
    public var timestamp: Date
    public var detectionStartedAt: Date
    public var latitude: Double?
    public var longitude: Double?
    /// Estimated height of the parking spot relative to the entrance floor, metres.
    public var estimatedAltitude: Double?
    /// 1-sigma uncertainty of `estimatedAltitude`, metres.
    public var altitudeSigma: Double?
    /// Pressure at the parking moment, kPa.
    public var pressure: Double?
    /// 0...1
    public var confidence: Double
    public var detectionMethod: DetectionMethod
    public var status: SessionStatus
    public var spotNumber: String?
    public var candidates: [FloorCandidate]
    public var departedAt: Date?
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        garageID: UUID,
        garageName: String,
        floorID: UUID? = nil,
        floorName: String? = nil,
        timestamp: Date = Date(),
        detectionStartedAt: Date = Date(),
        latitude: Double? = nil,
        longitude: Double? = nil,
        estimatedAltitude: Double? = nil,
        altitudeSigma: Double? = nil,
        pressure: Double? = nil,
        confidence: Double = 0,
        detectionMethod: DetectionMethod = .barometric,
        status: SessionStatus = .detecting,
        spotNumber: String? = nil,
        candidates: [FloorCandidate] = [],
        departedAt: Date? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.garageID = garageID
        self.garageName = garageName
        self.floorID = floorID
        self.floorName = floorName
        self.timestamp = timestamp
        self.detectionStartedAt = detectionStartedAt
        self.latitude = latitude
        self.longitude = longitude
        self.estimatedAltitude = estimatedAltitude
        self.altitudeSigma = altitudeSigma
        self.pressure = pressure
        self.confidence = confidence
        self.detectionMethod = detectionMethod
        self.status = status
        self.spotNumber = spotNumber
        self.candidates = candidates
        self.departedAt = departedAt
        self.updatedAt = updatedAt
    }

    public var isConfirmed: Bool { status == .confirmed }
    public var hasFloor: Bool { floorID != nil }
}

// MARK: - Detection checkpoint

/// How trustworthy the zero point of the barometric trace is.
public enum BaselineQuality: String, Codable, Sendable {
    /// Taken while the car was at the garage entrance.
    case entrance
    /// Taken at the geofence boundary (approach road may differ in height).
    case geofenceEdge
    /// No baseline: barometric heights cannot be trusted.
    case none

    /// Extra uncertainty (1 sigma, metres) the baseline adds to a height estimate.
    public var sigma: Double {
        switch self {
        case .entrance: return 0.5
        case .geofenceEdge: return 2.0
        case .none: return .infinity
        }
    }
}

/// Persisted state of an in-flight detection, so that if iOS terminates the app
/// mid-detection the next launch can finish the job from what was recorded.
public struct DetectionCheckpoint: Codable, Hashable, Sendable {
    public var sessionID: UUID
    public var garageID: UUID
    public var startedAt: Date
    /// relativeAltitude value (in the altimeter's own frame) that corresponds to
    /// the entrance floor.
    public var baselineRelativeAltitude: Double?
    public var baselineQuality: BaselineQuality
    /// 1-sigma uncertainty of the baseline in metres.
    public var baselineSigma: Double?
    public var readings: [SensorReading]
    public var updatedAt: Date

    public init(
        sessionID: UUID,
        garageID: UUID,
        startedAt: Date,
        baselineRelativeAltitude: Double? = nil,
        baselineQuality: BaselineQuality = .none,
        baselineSigma: Double? = nil,
        readings: [SensorReading] = [],
        updatedAt: Date = Date()
    ) {
        self.sessionID = sessionID
        self.garageID = garageID
        self.startedAt = startedAt
        self.baselineRelativeAltitude = baselineRelativeAltitude
        self.baselineQuality = baselineQuality
        self.baselineSigma = baselineSigma
        self.readings = readings
        self.updatedAt = updatedAt
    }
}

// MARK: - Settings

public struct AppSettings: Codable, Hashable, Sendable {
    public var automaticDetectionEnabled: Bool
    public var notifyOnParkingSaved: Bool
    public var notifyOnGarageArrival: Bool
    public var notifyOnLowConfidence: Bool
    /// Probability at or above which an estimate is shown as detected.
    public var autoAcceptThreshold: Double
    /// After this many hours a parked session is shown as "last known".
    public var staleAfterHours: Double
    public var hasCompletedOnboarding: Bool

    public init(
        automaticDetectionEnabled: Bool = true,
        notifyOnParkingSaved: Bool = true,
        notifyOnGarageArrival: Bool = false,
        notifyOnLowConfidence: Bool = true,
        autoAcceptThreshold: Double = 0.8,
        staleAfterHours: Double = 16,
        hasCompletedOnboarding: Bool = false
    ) {
        self.automaticDetectionEnabled = automaticDetectionEnabled
        self.notifyOnParkingSaved = notifyOnParkingSaved
        self.notifyOnGarageArrival = notifyOnGarageArrival
        self.notifyOnLowConfidence = notifyOnLowConfidence
        self.autoAcceptThreshold = autoAcceptThreshold
        self.staleAfterHours = staleAfterHours
        self.hasCompletedOnboarding = hasCompletedOnboarding
    }
}

// MARK: - Database

public struct ParkingDatabase: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var garages: [Garage]
    /// Newest first.
    public var sessions: [ParkingSession]
    public var activeDetection: DetectionCheckpoint?
    public var settings: AppSettings

    public init(
        schemaVersion: Int = ParkingDatabase.currentSchemaVersion,
        garages: [Garage] = [],
        sessions: [ParkingSession] = [],
        activeDetection: DetectionCheckpoint? = nil,
        settings: AppSettings = AppSettings()
    ) {
        self.schemaVersion = schemaVersion
        self.garages = garages
        self.sessions = sessions
        self.activeDetection = activeDetection
        self.settings = settings
    }

    public func garage(id: UUID) -> Garage? { garages.first { $0.id == id } }
    public func session(id: UUID) -> ParkingSession? { sessions.first { $0.id == id } }
    public var latestSession: ParkingSession? { sessions.max { $0.timestamp < $1.timestamp } }
}
