import Foundation

/// A run of the barometric trace with a consistent vertical direction.
public struct VerticalSegment: Hashable, Sendable {
    public enum Kind: String, Sendable { case level, climbing, descending }
    public var kind: Kind
    public var start: Date
    public var end: Date
    public var startAltitude: Double
    public var endAltitude: Double
    /// Dominant motion state during the segment.
    public var motionState: MotionState

    public var duration: TimeInterval { end.timeIntervalSince(start) }
    public var heightChange: Double { endAltitude - startAltitude }
    public var verticalSpeed: Double { duration > 0 ? heightChange / duration : 0 }

    /// Fast vertical movement while not driving: an elevator ride.
    public var looksLikeElevator: Bool {
        kind != .level && abs(verticalSpeed) >= AltitudeTrace.elevatorMinSpeed
            && abs(heightChange) >= 2.0 && motionState != .automotive
    }

    /// Height change while driving: a ramp between floors.
    public var looksLikeRamp: Bool {
        kind != .level && motionState == .automotive && abs(heightChange) >= 1.5
    }
}

/// Signal processing on the barometric altitude trace.
public enum AltitudeTrace {
    public static let slopeThreshold = 0.1 // m/s
    public static let elevatorMinSpeed = 0.7 // m/s
    public static let minimumSegmentDuration: TimeInterval = 4

    public static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let m = s.count / 2
        return s.count % 2 == 0 ? (s[m - 1] + s[m]) / 2 : s[m]
    }

    /// Median absolute deviation scaled to be comparable to a standard deviation.
    public static func robustSigma(_ values: [Double]) -> Double? {
        guard let med = median(values) else { return nil }
        return median(values.map { abs($0 - med) }).map { $0 * 1.4826 }
    }

    public struct ParkedHeight: Hashable, Sendable {
        /// Metres relative to the baseline.
        public var height: Double
        /// Measurement noise only (no baseline / drift terms), metres.
        public var noiseSigma: Double
        public var pressure: Double?
        public var sampleCount: Int
    }

    /// Height of the car at the moment it stopped, relative to `baseline`.
    /// Uses the readings just before the stop and up to when walking started,
    /// so a walk to stairs or an elevator afterwards does not pollute it.
    public static func parkedHeight(
        readings: [SensorReading],
        stoppedAt: Date,
        walkStartedAt: Date?,
        baseline: Double,
        lookBack: TimeInterval = 20,
        lookAhead: TimeInterval = 10
    ) -> ParkedHeight? {
        let withAltitude = readings.filter { $0.relativeAltitude != nil }
        guard !withAltitude.isEmpty else { return nil }
        var upper = stoppedAt.addingTimeInterval(lookAhead)
        if let walk = walkStartedAt, walk < upper { upper = max(walk, stoppedAt) }
        var window = withAltitude.filter {
            $0.timestamp >= stoppedAt.addingTimeInterval(-lookBack) && $0.timestamp <= upper
                && !($0.timestamp > stoppedAt && $0.motionState.isOnFoot)
        }
        if window.count < 3 {
            // Sparse data: fall back to the last few readings before the stop.
            let before = withAltitude.filter {
                $0.timestamp <= upper && $0.timestamp >= stoppedAt.addingTimeInterval(-180)
            }
            window = Array(before.suffix(5))
        }
        guard !window.isEmpty else { return nil }
        let heights = window.compactMap(\.relativeAltitude).map { $0 - baseline }
        guard let h = median(heights) else { return nil }
        let noise = max(0.25, robustSigma(heights) ?? 0.25) / (heights.count >= 3 ? 1 : 0.5)
        let pressure = median(window.compactMap(\.pressure))
        return ParkedHeight(height: h, noiseSigma: noise, pressure: pressure, sampleCount: heights.count)
    }

    /// A stretch where the barometric height stayed flat: the car at rest.
    public struct Plateau: Hashable, Sendable {
        public var start: Date
        public var end: Date
        /// Median relativeAltitude over the plateau (altimeter frame).
        public var altitude: Double
        public var noiseSigma: Double
        public var pressure: Double?
        public var sampleCount: Int
    }

    public static let plateauMinDuration: TimeInterval = 6
    public static let plateauTolerance = 0.35
    public static let plateauSearchWindow: TimeInterval = 300
    /// Faster than any car on a ramp: an elevator (whatever the activity label).
    public static let elevatorCutSpeed = 0.9

    /// Rolling median, to remove door-slam and HVAC pressure spikes.
    static func medianSmoothed(_ values: [Double], radius: Int = 2) -> [Double] {
        values.indices.map { i in
            let lo = max(0, i - radius), hi = min(values.count - 1, i + radius)
            return median(Array(values[lo...hi]))!
        }
    }

    /// Finds the height at which the car came to rest: the last flat stretch
    /// before you started walking. Ramps (sloped) and walking (excluded) never
    /// qualify, so neither a late "parked" signal nor a walk down a sloped deck
    /// to the elevator shifts the result.
    public static func parkedPlateau(
        readings: [SensorReading],
        conclusion: ParkDetector.Conclusion,
        notBefore: Date? = nil
    ) -> Plateau? {
        let points = readings
            .filter { $0.relativeAltitude != nil }
            .sorted { $0.timestamp < $1.timestamp }
        guard let lastTime = points.last?.timestamp else { return nil }

        var end: Date
        if let walk = conclusion.walkStartedAt {
            // The activity label lags real walking by 5-15 s; the step counter
            // by about a second.
            end = walk.addingTimeInterval(conclusion.walkTimeIsPrecise ? -1 : -10)
            end = max(end, conclusion.stoppedAt.addingTimeInterval(-60))
        } else {
            end = lastTime
        }
        // A short walk straight into an elevator (or the activity label
        // lagging past the ride) would otherwise let the lobby level look like
        // the resting car. Anything faster than a car on a ramp after the car
        // stopped marks the cut-off.
        let afterStop = points.filter {
            $0.timestamp >= conclusion.stoppedAt.addingTimeInterval(-30) && $0.timestamp <= end
        }
        if let ride = segments(afterStop).first(where: {
            $0.kind != .level && abs($0.verticalSpeed) >= elevatorCutSpeed && abs($0.heightChange) >= 2
        }) {
            end = min(end, ride.start.addingTimeInterval(-1))
        }
        var start = end.addingTimeInterval(-plateauSearchWindow)
        if let notBefore, notBefore > start { start = notBefore }

        let window = points.filter { $0.timestamp >= start && $0.timestamp <= end && !$0.isOnFoot }
        guard window.count >= 4 else { return nil }
        let smooth = medianSmoothed(window.map { $0.relativeAltitude! })
        let times = window.map(\.timestamp)

        var i = window.count - 1
        while i >= 3 {
            // Smallest window ending at i that spans the minimum duration.
            var j = i
            while j > 0 && times[i].timeIntervalSince(times[j]) < plateauMinDuration { j -= 1 }
            if times[i].timeIntervalSince(times[j]) >= plateauMinDuration && i - j + 1 >= 4 {
                let slice = smooth[j...i]
                if slice.max()! - slice.min()! <= plateauTolerance {
                    // Extend backwards while the height stays on the plateau.
                    let core = median(Array(slice))!
                    while j > 0 && abs(smooth[j - 1] - core) <= plateauTolerance
                        && times[i].timeIntervalSince(times[j - 1]) <= 90 {
                        j -= 1
                    }
                    let raw = window[j...i].compactMap(\.relativeAltitude)
                    let altitude = median(raw)!
                    let noise = max(0.2, robustSigma(raw) ?? 0.2)
                    return Plateau(start: times[j], end: times[i], altitude: altitude, noiseSigma: noise,
                                   pressure: median(window[j...i].compactMap(\.pressure)), sampleCount: raw.count)
                }
            }
            i -= 1
        }
        return nil
    }

    /// Splits the trace into level / climbing / descending segments.
    public static func segments(_ readings: [SensorReading]) -> [VerticalSegment] {
        let points = readings.filter { $0.relativeAltitude != nil }.sorted { $0.timestamp < $1.timestamp }
        guard points.count >= 3 else { return [] }

        // Central-difference slope over roughly +/-5 s.
        func slope(at i: Int) -> Double {
            let t = points[i].timestamp
            var lo = i, hi = i
            while lo > 0 && t.timeIntervalSince(points[lo - 1].timestamp) <= 5 { lo -= 1 }
            while hi < points.count - 1 && points[hi + 1].timestamp.timeIntervalSince(t) <= 5 { hi += 1 }
            let dt = points[hi].timestamp.timeIntervalSince(points[lo].timestamp)
            guard dt > 0.5 else { return 0 }
            return (points[hi].relativeAltitude! - points[lo].relativeAltitude!) / dt
        }

        func kind(_ s: Double) -> VerticalSegment.Kind {
            s > slopeThreshold ? .climbing : (s < -slopeThreshold ? .descending : .level)
        }

        var runs: [(kind: VerticalSegment.Kind, from: Int, to: Int)] = []
        for i in points.indices {
            let k = kind(slope(at: i))
            if let last = runs.last, last.kind == k {
                runs[runs.count - 1].to = i
            } else {
                runs.append((k, i, i))
            }
        }

        // Merge runs that are too short into their predecessor.
        var merged: [(kind: VerticalSegment.Kind, from: Int, to: Int)] = []
        for run in runs {
            let duration = points[run.to].timestamp.timeIntervalSince(points[run.from].timestamp)
            if duration < minimumSegmentDuration, !merged.isEmpty {
                merged[merged.count - 1].to = run.to
            } else if let last = merged.last, last.kind == run.kind {
                merged[merged.count - 1].to = run.to
            } else {
                merged.append(run)
            }
        }

        return merged.map { run in
            let slice = points[run.from...run.to]
            return VerticalSegment(
                kind: run.kind,
                start: points[run.from].timestamp,
                end: points[run.to].timestamp,
                startAltitude: points[run.from].relativeAltitude!,
                endAltitude: points[run.to].relativeAltitude!,
                motionState: dominantMotion(Array(slice))
            )
        }
    }

    static func dominantMotion(_ readings: [SensorReading]) -> MotionState {
        var counts: [MotionState: Int] = [:]
        for r in readings where r.motionState != .unknown { counts[r.motionState, default: 0] += 1 }
        return counts.max { $0.value < $1.value }?.key ?? .unknown
    }

    /// Number of floor-sized vertical transitions made while driving.
    public static func rampTransitions(_ readings: [SensorReading]) -> Int {
        segments(readings).filter(\.looksLikeRamp).count
    }
}

/// Chooses the zero point (entrance floor level) of the barometric trace.
public enum BaselineFinder {
    public struct Result: Hashable, Sendable {
        public var relativeAltitude: Double
        public var quality: BaselineQuality
        public var sigma: Double
        public var timestamp: Date
    }

    /// Approach roads are rarely steeper than this (m of height per m travelled).
    static let approachGradient = 0.04

    /// Picks the reading where the car was closest to the garage entrance while
    /// GPS was still trustworthy. Inside the structure GPS degrades, so only
    /// readings with reasonable horizontal accuracy are considered.
    public static func find(readings: [SensorReading], garage: Garage) -> Result? {
        let candidates = readings.filter {
            $0.relativeAltitude != nil && ($0.horizontalAccuracy ?? .infinity) <= 65
        }
        var best: (reading: SensorReading, distance: Double)?
        for r in candidates {
            guard let d = Geo.distance(from: r, to: garage) else { continue }
            // The first reading inside the entrance radius wins: after that the car
            // may already be on a ramp.
            if d <= garage.entranceRadius {
                best = (r, d)
                break
            }
            if best == nil || d < best!.distance { best = (r, d) }
        }
        if let best {
            let excess = max(0, best.distance - garage.entranceRadius)
            let sigma = min(5, BaselineQuality.entrance.sigma + approachGradient * excess)
            return Result(relativeAltitude: best.reading.relativeAltitude!,
                          quality: excess == 0 ? .entrance : .geofenceEdge,
                          sigma: sigma, timestamp: best.reading.timestamp)
        }
        // No usable GPS at all: use the first barometric reading (taken at the
        // geofence boundary, which is still outside the structure).
        if let first = readings.first(where: { $0.relativeAltitude != nil }) {
            return Result(relativeAltitude: first.relativeAltitude!, quality: .geofenceEdge,
                          sigma: min(5, BaselineQuality.entrance.sigma + approachGradient * garage.geofenceRadius),
                          timestamp: first.timestamp)
        }
        return nil
    }
}
