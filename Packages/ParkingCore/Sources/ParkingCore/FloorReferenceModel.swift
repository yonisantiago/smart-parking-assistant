import Foundation

/// The expected height of a floor and how sure we are about it.
public struct FloorReference: Hashable, Sendable {
    public var floorID: UUID
    public var floorName: String
    public var floorIndex: Int
    /// Metres relative to the entrance floor (centre of the band).
    public var height: Double
    /// 1 sigma, metres: measurement repeatability at the band's edges.
    public var sigma: Double
    public var source: Source
    /// Height range of the floor. Sloped decks span a range: a spot near the
    /// up-ramp can be 1-2 m higher than one near the down-ramp. Equal to
    /// `height` for a floor measured at a single spot.
    public var low: Double
    public var high: Double

    public init(floorID: UUID, floorName: String, floorIndex: Int, height: Double, sigma: Double,
                source: Source, low: Double? = nil, high: Double? = nil) {
        self.floorID = floorID
        self.floorName = floorName
        self.floorIndex = floorIndex
        self.height = height
        self.sigma = sigma
        self.source = source
        self.low = low ?? height
        self.high = high ?? height
    }

    public var span: Double { high - low }

    /// Distance from a height to the band (0 inside).
    public func distance(to h: Double) -> Double {
        h < low ? low - h : (h > high ? h - high : 0)
    }

    public enum Source: String, Sendable {
        case calibrated
        case learned
        case configured
        case spacingEstimate
    }
}

/// Builds floor references from calibration samples, configured heights or, as
/// a last resort, the default spacing. Floors are never assumed to be evenly
/// spaced once real data exists.
public enum FloorReferenceModel {
    public static let minimumCalibratedSigma = 0.45
    public static let singleSampleSigma = 0.8
    public static let configuredSigma = 1.2
    public static let spacingBaseSigma = 1.0

    public static func references(for garage: Garage) -> [FloorReference] {
        let entranceIndex = garage.entranceFloor?.floorIndex ?? 0
        return garage.sortedFloors.map { reference(for: $0, entranceIndex: entranceIndex, garage: garage) }
    }

    public static func reference(for floor: GarageFloor, entranceIndex: Int, garage: Garage) -> FloorReference {
        if floor.id == garage.entranceFloor?.id && floor.calibrationSamples.isEmpty {
            // The entrance floor is the zero point by definition.
            return FloorReference(floorID: floor.id, floorName: floor.displayName, floorIndex: floor.floorIndex,
                                  height: 0, sigma: minimumCalibratedSigma, source: .calibrated)
        }
        if let stats = weightedStats(floor.calibrationSamples) {
            let onlyLearned = !floor.calibrationSamples.contains { $0.source == .calibration }
            let source: FloorReference.Source = onlyLearned ? .learned : .calibrated
            if let band = band(floor.calibrationSamples) {
                return FloorReference(floorID: floor.id, floorName: floor.displayName, floorIndex: floor.floorIndex,
                                      height: (band.low + band.high) / 2, sigma: minimumCalibratedSigma,
                                      source: source, low: band.low, high: band.high)
            }
            return FloorReference(floorID: floor.id, floorName: floor.displayName, floorIndex: floor.floorIndex,
                                  height: stats.mean, sigma: stats.sigma, source: source)
        }
        if let configured = floor.configuredHeight {
            return FloorReference(floorID: floor.id, floorName: floor.displayName, floorIndex: floor.floorIndex,
                                  height: configured, sigma: configuredSigma, source: .configured)
        }
        let steps = Double(floor.floorIndex - entranceIndex)
        // Spacing errors accumulate with distance from the entrance.
        let sigma = spacingBaseSigma + 0.35 * abs(steps)
        return FloorReference(floorID: floor.id, floorName: floor.displayName, floorIndex: floor.floorIndex,
                              height: steps * garage.defaultFloorHeight, sigma: sigma, source: .spacingEstimate)
    }

    /// Spread above which samples describe a sloped floor (a band) rather than
    /// repeated measurements of one spot.
    public static let bandThreshold = 0.6

    /// Height band covered by the samples, or nil for a single-spot floor.
    /// With many samples the extreme 10% on each side are ignored as noise.
    static func band(_ samples: [CalibrationSample]) -> (low: Double, high: Double)? {
        let heights = samples.filter { $0.weight > 0 && $0.relativeHeight.isFinite }.map(\.relativeHeight).sorted()
        guard heights.count >= 2 else { return nil }
        let trim = heights.count >= 6 ? heights.count / 10 : 0
        let low = heights[trim], high = heights[heights.count - 1 - trim]
        return high - low >= bandThreshold ? (low, high) : nil
    }

    /// Weighted mean and a sigma that shrinks with more samples but never below
    /// `minimumCalibratedSigma` (the barometer's practical repeatability).
    static func weightedStats(_ samples: [CalibrationSample]) -> (mean: Double, sigma: Double)? {
        let valid = samples.filter { $0.weight > 0 && $0.relativeHeight.isFinite }
        guard !valid.isEmpty else { return nil }
        let totalWeight = valid.reduce(0) { $0 + $1.weight }
        let mean = valid.reduce(0) { $0 + $1.weight * $1.relativeHeight } / totalWeight
        if valid.count == 1 { return (mean, singleSampleSigma) }
        let variance = valid.reduce(0) { $0 + $1.weight * pow($1.relativeHeight - mean, 2) } / totalWeight
        return (mean, max(minimumCalibratedSigma, sqrt(variance)))
    }

    /// Writes derived reference values back onto the floors (for display and for
    /// readers that do not use this model).
    public static func refreshDerivedValues(_ garage: inout Garage) {
        let entranceIndex = garage.entranceFloor?.floorIndex ?? 0
        for i in garage.floors.indices {
            let floor = garage.floors[i]
            if let stats = weightedStats(floor.calibrationSamples) {
                let b = band(floor.calibrationSamples)
                garage.floors[i].referenceAltitude = b.map { ($0.low + $0.high) / 2 } ?? stats.mean
                garage.floors[i].referenceSigma = b == nil ? stats.sigma : minimumCalibratedSigma
                garage.floors[i].referencePressure = floor.calibrationSamples.max { $0.timestamp < $1.timestamp }?.pressure
            } else {
                let ref = reference(for: floor, entranceIndex: entranceIndex, garage: garage)
                garage.floors[i].referenceAltitude = nil
                garage.floors[i].referenceSigma = ref.sigma
            }
        }
    }
}

/// Gradually improves floor references from parking sessions the user confirmed.
public enum FloorLearning {
    public static let maxSamplesPerFloor = 30
    public static let learnedSampleWeight = 0.5
    /// A confirmed height this far (in sigmas) from a calibrated floor is treated
    /// as a bad measurement and not learned.
    public static let outlierSigmas = 4.0

    public static func learn(from session: ParkingSession, in garage: Garage) -> Garage {
        guard session.status == .confirmed,
              let floorID = session.floorID,
              let height = session.estimatedAltitude, height.isFinite,
              let sigma = session.altitudeSigma, sigma.isFinite, sigma <= 1.5,
              session.detectionMethod == .barometric || session.detectionMethod == .barometricAndGPS,
              let fi = garage.floors.firstIndex(where: { $0.id == floorID })
        else { return garage }

        var garage = garage
        let floor = garage.floors[fi]
        // Do not learn the same session twice.
        if floor.calibrationSamples.contains(where: { $0.id == session.id }) { return garage }
        let entranceIndex = garage.entranceFloor?.floorIndex ?? 0
        let ref = FloorReferenceModel.reference(for: floor, entranceIndex: entranceIndex, garage: garage)
        if ref.source == .calibrated || ref.source == .learned {
            let combined = sqrt(ref.sigma * ref.sigma + sigma * sigma)
            if ref.distance(to: height) > outlierSigmas * combined { return garage }
        }
        // Also remove any sample this session left on another floor (a correction).
        for i in garage.floors.indices {
            garage.floors[i].calibrationSamples.removeAll { $0.id == session.id }
        }
        garage.floors[fi].calibrationSamples.append(
            CalibrationSample(id: session.id, timestamp: session.timestamp, relativeHeight: height,
                              pressure: session.pressure, source: .confirmedSession, weight: learnedSampleWeight)
        )
        trim(&garage.floors[fi])
        FloorReferenceModel.refreshDerivedValues(&garage)
        garage.updatedAt = Date()
        return garage
    }

    static func trim(_ floor: inout GarageFloor) {
        guard floor.calibrationSamples.count > maxSamplesPerFloor else { return }
        // Drop the oldest learned samples first; keep explicit calibrations.
        let learned = floor.calibrationSamples
            .filter { $0.source == .confirmedSession }
            .sorted { $0.timestamp < $1.timestamp }
        var excess = floor.calibrationSamples.count - maxSamplesPerFloor
        for sample in learned where excess > 0 {
            floor.calibrationSamples.removeAll { $0.id == sample.id }
            excess -= 1
        }
        if excess > 0 {
            floor.calibrationSamples.sort { $0.timestamp < $1.timestamp }
            floor.calibrationSamples.removeFirst(excess)
        }
    }
}
