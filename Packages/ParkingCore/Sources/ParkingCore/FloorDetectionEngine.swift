import Foundation

/// Height measurements available for one parking event.
public struct FloorMeasurement: Hashable, Sendable {
    /// Barometric height relative to the entrance floor (metres).
    public var barometricHeight: Double?
    /// Total 1-sigma uncertainty of `barometricHeight` (noise + baseline + drift).
    public var barometricSigma: Double?
    /// GPS-derived height relative to the entrance floor. Supplementary.
    public var gpsHeight: Double?
    public var gpsSigma: Double?

    public init(barometricHeight: Double? = nil, barometricSigma: Double? = nil,
                gpsHeight: Double? = nil, gpsSigma: Double? = nil) {
        self.barometricHeight = barometricHeight
        self.barometricSigma = barometricSigma
        self.gpsHeight = gpsHeight
        self.gpsSigma = gpsSigma
    }
}

public struct FloorEstimate: Hashable, Sendable {
    public var floorID: UUID
    public var floorName: String
    /// Posterior probability of the chosen floor, possibly reduced for
    /// inconsistent data. 0...1.
    public var confidence: Double
    /// Top floors, most likely first.
    public var candidates: [FloorCandidate]
    public var fusedHeight: Double?
    public var fusedSigma: Double?
    public var method: DetectionMethod
    /// True when the measured height is far from every known floor.
    public var isOutlier: Bool
}

/// Bayesian floor classifier.
///
/// Each floor has a reference height (calibrated, learned or configured) with
/// its own uncertainty. The measured height (barometer first, GPS altitude only
/// as a weak supplement) gives a Gaussian likelihood per floor. A weak prior from
/// the user's parking history breaks ties. Confidence is the posterior
/// probability of the best floor, so close or overlapping floors (split levels)
/// naturally produce low confidence instead of a wrong "confirmed" floor.
public struct FloorDetectionEngine: Sendable {
    /// Weight of the history prior (0 disables it, 1 is a full Bayesian prior).
    public var priorWeight: Double = 0.35
    /// Dirichlet smoothing for the history prior.
    public var priorSmoothing: Double = 2
    /// GPS altitude is ignored when its sigma exceeds this.
    public var maximumUsefulGPSSigma: Double = 12
    /// Barometric drift (weather, temperature) in metres per minute since the
    /// baseline. A 1 hPa/3 h weather change is about 0.05 m/min.
    public var driftPerMinute: Double = 0.06

    public init() {}

    /// Total barometric uncertainty from its components.
    public func barometricSigma(noise: Double, baseline: Double, minutesSinceBaseline: Double) -> Double {
        let drift = driftPerMinute * max(0, minutesSinceBaseline)
        return sqrt(noise * noise + baseline * baseline + drift * drift)
    }

    /// Log-likelihood of measuring `h` on a floor. A single-spot floor is a
    /// Gaussian; a sloped floor is a uniform band blurred by the measurement
    /// noise, so every spot on the deck is equally likely and only the edges
    /// are uncertain.
    static func logLikelihood(_ h: Double, ref: FloorReference, sigma: Double) -> Double {
        if ref.span < 0.05 {
            let z = (h - ref.height) / sigma
            return -0.5 * z * z - log(sigma)
        }
        let phi = { (x: Double) in 0.5 * (1 + erf(x / 2.0.squareRoot())) }
        let mass = phi((h - ref.low) / sigma) - phi((h - ref.high) / sigma)
        // Density of a uniform band convolved with a Gaussian; floor at a tiny
        // value (in Gaussian-tail form) so far-away floors keep a finite score.
        // Same scale as the Gaussian branch, which drops the -log(sqrt(2*pi))
        // constant.
        if mass > 1e-12 { return log(mass / ref.span) + 0.5 * log(2 * Double.pi) }
        let z = ref.distance(to: h) / sigma
        return -0.5 * z * z - log(sigma) - log(ref.span / sigma + 1)
    }

    public func estimate(garage: Garage, measurement: FloorMeasurement, history: [ParkingSession]) -> FloorEstimate? {
        let refs = FloorReferenceModel.references(for: garage)
        guard !refs.isEmpty else { return nil }

        // 1. Fuse barometric and GPS heights by inverse variance.
        var weightSum = 0.0, weighted = 0.0
        var method = DetectionMethod.historyPrior
        if let h = measurement.barometricHeight, let s = measurement.barometricSigma, h.isFinite, s.isFinite, s > 0 {
            weightSum += 1 / (s * s); weighted += h / (s * s)
            method = .barometric
        }
        if let h = measurement.gpsHeight, let s = measurement.gpsSigma, h.isFinite, s.isFinite, s > 0,
           s <= maximumUsefulGPSSigma {
            weightSum += 1 / (s * s); weighted += h / (s * s)
            method = method == .barometric ? .barometricAndGPS : .gpsAltitude
        }
        let fusedHeight: Double? = weightSum > 0 ? weighted / weightSum : nil
        let fusedSigma: Double? = weightSum > 0 ? sqrt(1 / weightSum) : nil

        // 2. History prior.
        let garageHistory = history.filter { $0.garageID == garage.id && $0.status == .confirmed }
        var counts: [UUID: Double] = [:]
        for s in garageHistory { if let f = s.floorID { counts[f, default: 0] += 1 } }
        let total = Double(garageHistory.count)
        let prior: [UUID: Double] = Dictionary(uniqueKeysWithValues: refs.map { ref in
            let p = (counts[ref.floorID, default: 0] + priorSmoothing) / (total + priorSmoothing * Double(refs.count))
            return (ref.floorID, pow(p, priorWeight))
        })

        // 3. Likelihoods (log space for stability).
        var logPosterior: [UUID: Double] = [:]
        var bestZ = Double.infinity
        for ref in refs {
            var lp = log(prior[ref.floorID] ?? 1)
            if let h = fusedHeight, let s = fusedSigma {
                let sigma = sqrt(s * s + ref.sigma * ref.sigma)
                bestZ = min(bestZ, ref.distance(to: h) / sigma)
                lp += Self.logLikelihood(h, ref: ref, sigma: sigma)
            }
            logPosterior[ref.floorID] = lp
        }
        let maxLog = logPosterior.values.max() ?? 0
        var posterior = logPosterior.mapValues { exp($0 - maxLog) }
        let norm = posterior.values.reduce(0, +)
        posterior = posterior.mapValues { $0 / norm }

        let ranked = refs.sorted { (posterior[$0.floorID] ?? 0) > (posterior[$1.floorID] ?? 0) }
        guard let best = ranked.first else { return nil }

        var confidence = posterior[best.floorID] ?? 0
        let isOutlier = fusedHeight != nil && bestZ > 3
        if isOutlier {
            // The car is far from every known floor: the model or the baseline is
            // wrong. Never let this look certain.
            confidence *= 0.5
        }
        if fusedHeight == nil {
            // History alone is a guess, never a detection.
            confidence = min(confidence, 0.5)
        }

        let candidates = ranked.prefix(3).map {
            FloorCandidate(floorID: $0.floorID, floorName: $0.floorName, probability: posterior[$0.floorID] ?? 0)
        }
        return FloorEstimate(floorID: best.floorID, floorName: best.floorName, confidence: confidence,
                             candidates: Array(candidates), fusedHeight: fusedHeight, fusedSigma: fusedSigma,
                             method: method, isOutlier: isOutlier)
    }
}

/// End-to-end analysis of a recorded detection: baseline, park moment, parked
/// height, floor estimate. Pure function, used live and for crash recovery.
public enum DetectionAnalyzer {
    public struct Result: Hashable, Sendable {
        public var estimate: FloorEstimate?
        public var parkedAt: Date
        public var parkedHeight: Double?
        public var heightSigma: Double?
        public var pressure: Double?
        public var latitude: Double?
        public var longitude: Double?
        public var baseline: BaselineFinder.Result?
        public var segments: [VerticalSegment]
        /// The flat stretch used as the car's resting height, if one was found.
        public var plateau: AltitudeTrace.Plateau? = nil
        public var walkStartedAt: Date? = nil
    }

    public static func analyze(
        checkpoint: DetectionCheckpoint,
        garage: Garage,
        conclusion: ParkDetector.Conclusion?,
        history: [ParkingSession],
        engine: FloorDetectionEngine = FloorDetectionEngine(),
        now: Date = Date()
    ) -> Result {
        let readings = checkpoint.readings.sorted { $0.timestamp < $1.timestamp }
        var parkedAt = conclusion?.stoppedAt ?? readings.last?.timestamp ?? now

        // Baseline: prefer the one fixed live, else search the trace.
        var baseline: BaselineFinder.Result?
        if let rel = checkpoint.baselineRelativeAltitude, checkpoint.baselineQuality != .none {
            baseline = .init(relativeAltitude: rel, quality: checkpoint.baselineQuality,
                             sigma: checkpoint.baselineSigma ?? checkpoint.baselineQuality.sigma,
                             timestamp: checkpoint.startedAt)
        } else {
            baseline = BaselineFinder.find(readings: readings.filter { $0.timestamp <= parkedAt }, garage: garage)
        }

        var measurement = FloorMeasurement()
        var pressure: Double?
        var plateau: AltitudeTrace.Plateau?
        if let baseline {
            if let conclusion,
               let found = AltitudeTrace.parkedPlateau(readings: readings, conclusion: conclusion, notBefore: baseline.timestamp) {
                // Preferred: the flat stretch where the car came to rest.
                plateau = found
                parkedAt = found.start
                let minutes = found.start.timeIntervalSince(baseline.timestamp) / 60
                measurement.barometricHeight = found.altitude - baseline.relativeAltitude
                measurement.barometricSigma = engine.barometricSigma(noise: found.noiseSigma, baseline: baseline.sigma,
                                                                     minutesSinceBaseline: minutes)
                pressure = found.pressure
            } else if let parked = AltitudeTrace.parkedHeight(readings: readings, stoppedAt: parkedAt,
                                                              walkStartedAt: conclusion?.walkStartedAt,
                                                              baseline: baseline.relativeAltitude) {
                // No flat stretch (very short stop, noisy data): fall back to
                // the readings around the stop, with extra uncertainty.
                let minutes = parkedAt.timeIntervalSince(baseline.timestamp) / 60
                measurement.barometricHeight = parked.height
                measurement.barometricSigma = engine.barometricSigma(noise: parked.noiseSigma * 1.5 + 0.3, baseline: baseline.sigma,
                                                                     minutesSinceBaseline: minutes)
                pressure = parked.pressure
            }
        }

        // GPS altitude: difference between the outdoor fix at the baseline and
        // fixes near the park moment. Usually far too noisy indoors to matter.
        let outdoor = readings.filter { ($0.gpsVerticalAccuracy ?? .infinity) <= 10 && $0.timestamp <= parkedAt }
        let nearPark = readings.filter {
            abs($0.timestamp.timeIntervalSince(parkedAt)) <= 30 && $0.gpsAltitude != nil && $0.gpsVerticalAccuracy != nil
        }
        if let ref = outdoor.first, let refAlt = ref.gpsAltitude, let refAcc = ref.gpsVerticalAccuracy,
           let alt = AltitudeTrace.median(nearPark.compactMap(\.gpsAltitude)),
           let acc = AltitudeTrace.median(nearPark.compactMap(\.gpsVerticalAccuracy)) {
            measurement.gpsHeight = alt - refAlt
            measurement.gpsSigma = sqrt(refAcc * refAcc + acc * acc)
        }

        let estimate = engine.estimate(garage: garage, measurement: measurement, history: history)
        let lastFix = readings.last { $0.timestamp <= parkedAt && $0.latitude != nil && ($0.horizontalAccuracy ?? .infinity) <= 100 }
        return Result(estimate: estimate, parkedAt: parkedAt,
                      parkedHeight: estimate?.fusedHeight, heightSigma: estimate?.fusedSigma,
                      pressure: pressure, latitude: lastFix?.latitude ?? garage.latitude,
                      longitude: lastFix?.longitude ?? garage.longitude,
                      baseline: baseline, segments: AltitudeTrace.segments(readings),
                      plateau: plateau, walkStartedAt: conclusion?.walkStartedAt)
    }

    /// Applies an analysis result to a session.
    public static func apply(_ result: Result, to session: inout ParkingSession, threshold: Double) {
        session.timestamp = result.parkedAt
        session.latitude = result.latitude
        session.longitude = result.longitude
        session.estimatedAltitude = result.parkedHeight
        session.altitudeSigma = result.heightSigma
        session.pressure = result.pressure
        if let e = result.estimate {
            session.floorID = e.floorID
            session.floorName = e.floorName
            session.confidence = e.confidence
            session.detectionMethod = e.method
            session.candidates = e.candidates
            session.status = e.confidence >= threshold && !e.isOutlier && e.method != .historyPrior ? .detected : .uncertain
        } else {
            session.confidence = 0
            session.status = .uncertain
        }
    }
}
