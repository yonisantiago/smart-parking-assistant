import Foundation

/// One calibration walk or drive through the garage.
///
/// The run starts on an anchor floor whose height is known: the entrance floor
/// (height 0 by definition) or a floor that is already calibrated. Every floor
/// recorded afterwards gets a sample whose height is the anchor height plus the
/// barometric change since the anchor. Because the run takes minutes, weather
/// drift is negligible, unlike comparing absolute pressure across days.
public struct CalibrationRun: Hashable, Sendable {
    public struct Recorded: Hashable, Sendable {
        public var floorID: UUID
        public var sample: CalibrationSample
    }

    public let garageID: UUID
    public let anchorFloorID: UUID
    public let anchorHeight: Double
    public let anchorRelativeAltitude: Double
    public let startedAt: Date
    public private(set) var recorded: [Recorded] = []

    public enum StartError: Error, Equatable {
        case unknownFloor
        case anchorNotKnown
    }

    /// Floors that can be used to start a run.
    public static func possibleAnchors(in garage: Garage) -> [GarageFloor] {
        garage.sortedFloors.filter { $0.id == garage.entranceFloor?.id || $0.referenceAltitude != nil && $0.isCalibrated }
    }

    public init(garage: Garage, anchorFloorID: UUID, relativeAltitude: Double, at date: Date = Date()) throws {
        guard let floor = garage.floor(id: anchorFloorID) else { throw StartError.unknownFloor }
        let height: Double
        if floor.id == garage.entranceFloor?.id {
            height = 0
        } else if floor.isCalibrated, let ref = floor.referenceAltitude {
            height = ref
        } else {
            throw StartError.anchorNotKnown
        }
        self.garageID = garage.id
        self.anchorFloorID = anchorFloorID
        self.anchorHeight = height
        self.anchorRelativeAltitude = relativeAltitude
        self.startedAt = date
    }

    /// Records the current floor. `relativeAltitude` must be an average over a
    /// few seconds of standing still, in the same altimeter session as the anchor.
    /// - Parameter addSpot: keep earlier recordings of this floor from this run
    ///   (another spot on a sloped deck) instead of replacing them.
    @discardableResult
    public mutating func record(floorID: UUID, relativeAltitude: Double, pressure: Double?,
                                absoluteAltitude: Double? = nil, at date: Date = Date(),
                                addSpot: Bool = false) -> CalibrationSample {
        let sample = CalibrationSample(
            timestamp: date,
            relativeHeight: anchorHeight + (relativeAltitude - anchorRelativeAltitude),
            pressure: pressure,
            absoluteAltitude: absoluteAltitude,
            source: .calibration,
            weight: 1
        )
        // Re-recording a floor in the same run replaces the earlier samples,
        // unless this is an additional spot.
        if !addSpot { recorded.removeAll { $0.floorID == floorID } }
        recorded.append(Recorded(floorID: floorID, sample: sample))
        return sample
    }

    public func height(for floorID: UUID) -> Double? {
        recorded.last { $0.floorID == floorID }?.sample.relativeHeight
    }

    /// Heights of every spot recorded on a floor in this run.
    public func spots(for floorID: UUID) -> [Double] {
        recorded.filter { $0.floorID == floorID }.map(\.sample.relativeHeight)
    }

    /// Writes the run into the garage. The anchor floor also gets a sample when
    /// it is the entrance (height 0), which pins the zero point.
    public func apply(to garage: Garage, at date: Date = Date()) -> Garage {
        var garage = garage
        for item in recorded {
            guard let i = garage.floors.firstIndex(where: { $0.id == item.floorID }) else { continue }
            garage.floors[i].calibrationSamples.append(item.sample)
            FloorLearning.trim(&garage.floors[i])
        }
        garage.calibrationProfiles.append(
            CalibrationProfile(createdAt: date, anchorFloorID: anchorFloorID, recordedFloorIDs: recorded.map(\.floorID))
        )
        FloorReferenceModel.refreshDerivedValues(&garage)
        garage.updatedAt = date
        return garage
    }

    /// Removes all samples (calibrated and learned) from one floor or the garage.
    public static func reset(_ garage: Garage, floorID: UUID? = nil) -> Garage {
        var garage = garage
        for i in garage.floors.indices where floorID == nil || garage.floors[i].id == floorID {
            garage.floors[i].calibrationSamples.removeAll()
        }
        if floorID == nil { garage.calibrationProfiles.removeAll() }
        FloorReferenceModel.refreshDerivedValues(&garage)
        garage.updatedAt = Date()
        return garage
    }
}
