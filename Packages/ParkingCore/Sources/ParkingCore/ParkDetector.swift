import Foundation

/// Decides when the car has been parked, from motion activity and GPS speed.
///
/// A park is concluded when, after driving, the user has been on foot for a
/// short while (the strongest signal: you get out and walk), or when the phone
/// has been still for several minutes (sitting in the parked car).
public struct ParkDetector: Sendable {
    public struct Configuration: Sendable {
        /// GPS speed above which we consider the phone to be in a moving car.
        public var drivingSpeed: Double = 2.5
        /// Walking this long after driving concludes a park.
        public var walkingConfirmation: TimeInterval = 20
        /// Being still this long after driving concludes a park.
        public var stationaryConfirmation: TimeInterval = 180
        public init() {}
    }

    public struct Conclusion: Hashable, Sendable {
        /// When driving ended (the car stopped).
        public var stoppedAt: Date
        /// When walking started, if it did.
        public var walkStartedAt: Date?
        public var reason: Reason

        public enum Reason: String, Sendable { case walkedAway, stationary }

        public init(stoppedAt: Date, walkStartedAt: Date?, reason: Reason) {
            self.stoppedAt = stoppedAt
            self.walkStartedAt = walkStartedAt
            self.reason = reason
        }
    }

    public var configuration: Configuration
    public private(set) var hasDriven = false
    public private(set) var lastDrivingAt: Date?
    public private(set) var stoppedSince: Date?
    public private(set) var onFootSince: Date?
    private var lastTimestamp: Date?

    public init(configuration: Configuration = Configuration(), assumeDriving: Bool = false, at start: Date = Date()) {
        self.configuration = configuration
        if assumeDriving {
            hasDriven = true
            lastDrivingAt = start
        }
    }

    public func isDriving(_ r: SensorReading) -> Bool {
        if r.motionState == .automotive { return true }
        if let speed = r.speed, speed >= configuration.drivingSpeed, !r.motionState.isOnFoot { return true }
        return false
    }

    /// Feeds one reading (in time order). Returns a conclusion once parked.
    public mutating func ingest(_ r: SensorReading) -> Conclusion? {
        if let last = lastTimestamp, r.timestamp < last { return nil }
        lastTimestamp = r.timestamp

        if isDriving(r) {
            hasDriven = true
            lastDrivingAt = r.timestamp
            stoppedSince = nil
            onFootSince = nil
            return nil
        }
        guard hasDriven else { return nil }
        if stoppedSince == nil { stoppedSince = r.timestamp }
        if r.motionState.isOnFoot {
            if onFootSince == nil { onFootSince = r.timestamp }
        } else if r.motionState == .cycling {
            onFootSince = nil
        }
        return evaluate(now: r.timestamp)
    }

    /// Re-evaluates without a new reading (call from a timer).
    public func evaluate(now: Date) -> Conclusion? {
        guard hasDriven, let stopped = stoppedSince else { return nil }
        if let foot = onFootSince, now.timeIntervalSince(foot) >= configuration.walkingConfirmation {
            return Conclusion(stoppedAt: stopped, walkStartedAt: foot, reason: .walkedAway)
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
