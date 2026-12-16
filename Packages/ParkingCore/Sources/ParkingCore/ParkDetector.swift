import Foundation

/// Decides *that* the car has been parked, from motion activity, the step
/// counter, GPS speed and the barometer. *Where* it was parked (the height) is
/// decided afterwards by `AltitudeTrace.parkedPlateau`, which looks back from
/// the first steps for the moment the car came to rest.
///
/// Field lessons built in:
/// - CMMotionActivity often drops "automotive" while crawling up a ramp looking
///   for a spot, so a height change of more than a metre while not on foot
///   counts as driving.
/// - The "walking" label lags real walking by 5-15 s; step-counter events
///   (`SensorReading.stepping`) are used when available.
public struct ParkDetector: Sendable {
    public struct Configuration: Sendable {
        /// GPS speed above which we consider the phone to be in a moving car.
        public var drivingSpeed: Double = 2.5
        /// Walking this long after driving concludes a park.
        public var walkingConfirmation: TimeInterval = 20
        /// Being still this long after driving concludes a park.
        public var stationaryConfirmation: TimeInterval = 180
        /// A height change this large while not on foot means the car is
        /// still moving between floors.
        public var rampHeightChange: Double = 1.2
        public init() {}
    }

    public struct Conclusion: Hashable, Sendable {
        /// First moment the car may have stopped (activity/speed based). The
        /// exact rest moment is refined from the barometer trace.
        public var stoppedAt: Date
        /// When walking started, if it did.
        public var walkStartedAt: Date?
        /// True when `walkStartedAt` comes from the step counter (precise);
        /// false when it comes from the lagging activity label.
        public var walkTimeIsPrecise: Bool
        public var reason: Reason

        public enum Reason: String, Sendable { case walkedAway, stationary }

        public init(stoppedAt: Date, walkStartedAt: Date?, walkTimeIsPrecise: Bool = false, reason: Reason) {
            self.stoppedAt = stoppedAt
            self.walkStartedAt = walkStartedAt
            self.walkTimeIsPrecise = walkTimeIsPrecise
            self.reason = reason
        }
    }

    public var configuration: Configuration
    public private(set) var hasDriven = false
    public private(set) var lastDrivingAt: Date?
    public private(set) var stoppedSince: Date?
    public private(set) var onFootSince: Date?
    public private(set) var onFootFromSteps = false
    private var stillAltitude: Double?
    private var lastTimestamp: Date?

    public init(configuration: Configuration = Configuration(), assumeDriving: Bool = false, at start: Date = Date()) {
        self.configuration = configuration
        if assumeDriving {
            hasDriven = true
            lastDrivingAt = start
        }
    }

    public func isDriving(_ r: SensorReading) -> Bool {
        if r.stepping == true { return false }
        if r.motionState == .automotive { return true }
        if let speed = r.speed, speed >= configuration.drivingSpeed, !r.motionState.isOnFoot { return true }
        return false
    }

    /// Feeds one reading (in time order). Returns a conclusion once parked.
    public mutating func ingest(_ r: SensorReading) -> Conclusion? {
        if let last = lastTimestamp, r.timestamp < last { return nil }
        lastTimestamp = r.timestamp

        var driving = isDriving(r)
        // Climbing or descending a ramp while the activity label says
        // "stationary": the car is still moving.
        if !driving, !r.isOnFoot, hasDriven, let alt = r.relativeAltitude {
            if let ref = stillAltitude, abs(alt - ref) >= configuration.rampHeightChange {
                driving = true
            }
        }

        if driving {
            hasDriven = true
            lastDrivingAt = r.timestamp
            stoppedSince = nil
            onFootSince = nil
            onFootFromSteps = false
            stillAltitude = r.relativeAltitude
            return nil
        }
        guard hasDriven else { return nil }
        if stoppedSince == nil {
            stoppedSince = r.timestamp
            stillAltitude = r.relativeAltitude ?? stillAltitude
        } else if stillAltitude == nil {
            stillAltitude = r.relativeAltitude
        }
        if r.isOnFoot {
            if onFootSince == nil {
                onFootSince = r.timestamp
                onFootFromSteps = r.stepping == true
            }
        } else if r.motionState == .cycling {
            onFootSince = nil
        }
        return evaluate(now: r.timestamp)
    }

    /// Re-evaluates without a new reading (call from a timer).
    public func evaluate(now: Date) -> Conclusion? {
        guard hasDriven, let stopped = stoppedSince else { return nil }
        if let foot = onFootSince, now.timeIntervalSince(foot) >= configuration.walkingConfirmation {
            return Conclusion(stoppedAt: stopped, walkStartedAt: foot, walkTimeIsPrecise: onFootFromSteps, reason: .walkedAway)
        }
        if onFootSince == nil, now.timeIntervalSince(stopped) >= configuration.stationaryConfirmation {
            return Conclusion(stoppedAt: stopped, walkStartedAt: nil, reason: .stationary)
        }
        return nil
    }

    /// Batch version used to recover after the app was terminated mid-detection.
    public static func conclusion(
        for readings: [SensorReading],
        now: Date,
        assumeDriving: Bool,
        configuration: Configuration = Configuration()
    ) -> Conclusion? {
        let sorted = readings.sorted { $0.timestamp < $1.timestamp }
        var detector = ParkDetector(configuration: configuration, assumeDriving: assumeDriving,
                                    at: sorted.first?.timestamp ?? now)
        for r in sorted {
            if let c = detector.ingest(r) { return c }
        }
        return detector.evaluate(now: now)
    }
}
