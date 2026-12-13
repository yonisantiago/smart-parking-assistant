import Foundation
@testable import ParkingCore

/// Deterministic noise source.
struct SeededRandom {
    var state: UInt64
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }
    /// Approximately normal (sum of uniforms).
    mutating func gaussian(sigma: Double) -> Double {
        (0..<6).reduce(0.0) { acc, _ in acc + next() } .advanced(by: -3) * sigma * 1.41
    }
}

enum Fixtures {
    static let garageLat = 25.7617
    static let garageLon = -80.1918

    /// 5 floors with deliberately uneven spacing, P1 is the entrance.
    static func calibratedGarage() -> Garage {
        var garage = Garage(name: "Daily Garage", latitude: garageLat, longitude: garageLon)
        garage.regenerateFloors(count: 5, belowEntrance: 0, scheme: .p)
        let heights = [0.0, 3.3, 6.1, 9.6, 12.4]
        for (i, h) in heights.enumerated() {
            garage.floors[i].calibrationSamples = [
                CalibrationSample(relativeHeight: h + 0.15),
                CalibrationSample(relativeHeight: h - 0.1),
            ]
        }
        FloorReferenceModel.refreshDerivedValues(&garage)
        return garage
    }

    static func floor(_ name: String, in garage: Garage) -> GarageFloor {
        garage.floors.first { $0.displayName == name }!
    }

    /// Point `metres` north of the garage.
    static func coordinate(northOf metres: Double) -> (Double, Double) {
        (garageLat + metres / 111_320, garageLon)
    }

    /// Simulated arrival: approach on the road, drive into the garage, climb the
    /// ramps to `targetHeight`, park, sit, walk away, then ride an elevator down.
    static func simulateArrival(
        targetHeight: Double,
        start: Date = Date(timeIntervalSince1970: 1_800_000_000),
        altimeterOffset: Double = 4.2,
        weatherDriftPerMinute: Double = 0,
        noise: Double = 0.08,
        seed: UInt64 = 7,
        approachHeightAtEdge: Double = 1.5,
        includeGPS: Bool = true
    ) -> (readings: [SensorReading], stoppedAt: Date) {
        var rng = SeededRandom(state: seed)
        var readings: [SensorReading] = []
        var t = 0.0
        var height = approachHeightAtEdge // relative to entrance floor
        func emit(distance: Double?, hAcc: Double?, speed: Double?, motion: MotionState, gpsVAcc: Double? = nil) {
            let drift = weatherDriftPerMinute * t / 60
            var r = SensorReading(timestamp: start.addingTimeInterval(t),
                                  pressure: 101.0 - height / 83.0,
                                  relativeAltitude: height + altimeterOffset + drift + rng.gaussian(sigma: noise),
                                  speed: speed, motionState: motion)
            if includeGPS, let distance, let hAcc {
                let c = coordinate(northOf: distance)
                r.latitude = c.0; r.longitude = c.1; r.horizontalAccuracy = hAcc
                r.gpsAltitude = 10 + height + rng.gaussian(sigma: gpsVAcc ?? 15)
                r.gpsVerticalAccuracy = gpsVAcc ?? 15
            }
            readings.append(r)
            t += 1
        }
        // Approach: 150 m at 8 m/s, road descends 1.5 m to entrance level.
        var d = 150.0
        while d > 0 {
            height = approachHeightAtEdge * d / 150
            emit(distance: d, hAcc: 8, speed: 8, motion: .automotive, gpsVAcc: 6)
            d -= 8
        }
        height = 0
        // Inside: GPS degrades, drive around then climb ramps at 0.3 m/s.
        for _ in 0..<15 { emit(distance: 20, hAcc: 80, speed: 3, motion: .automotive) }
        while height < targetHeight - 0.05 {
            height = min(targetHeight, height + 0.3)
            emit(distance: 30, hAcc: 120, speed: 3, motion: .automotive)
            if Int(height * 10) % 30 == 0 {
                for _ in 0..<10 { emit(distance: 30, hAcc: 120, speed: 3, motion: .automotive) }
            }
        }
        for _ in 0..<12 { emit(distance: 30, hAcc: 120, speed: 2, motion: .automotive) }
        let stoppedAt = start.addingTimeInterval(t)
        for _ in 0..<15 { emit(distance: 30, hAcc: 120, speed: 0, motion: .stationary) }
        for _ in 0..<40 { emit(distance: 30, hAcc: 120, speed: 1.2, motion: .walking) }
        // Elevator down to the entrance level at 1.5 m/s.
        while height > 0.05 {
            height = max(0, height - 1.5)
            emit(distance: 30, hAcc: 120, speed: 0, motion: .stationary)
        }
        for _ in 0..<30 { emit(distance: 40, hAcc: 60, speed: 1.3, motion: .walking) }
        return (readings, stoppedAt)
    }
}
