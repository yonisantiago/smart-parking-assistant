import XCTest
@testable import ParkingCore

/// Reproduces field reports: sloped decks, ramps that the activity label
/// misses, lagging "walking" labels, phone placement, stairs and elevators.
final class FieldScenarioTests: XCTestCase {

    /// Small trace builder. Heights are relative to the entrance floor.
    struct Trace {
        var readings: [SensorReading] = []
        var t = 0.0
        var h = 0.0
        var rng = SeededRandom(state: 11)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let altimeterOffset = 3.7

        mutating func emit(_ motion: MotionState, stepping: Bool? = nil, speed: Double? = nil,
                           distance: Double? = 30, hAcc: Double = 120) {
            var r = SensorReading(timestamp: start.addingTimeInterval(t), pressure: 101.0 - h / 83,
                                  relativeAltitude: h + altimeterOffset + rng.gaussian(sigma: 0.08),
                                  speed: speed, motionState: motion, stepping: stepping)
            if let distance {
                let c = Fixtures.coordinate(northOf: distance)
                r.latitude = c.0; r.longitude = c.1; r.horizontalAccuracy = hAcc
            }
            readings.append(r)
            t += 1
        }

        /// Drive from the geofence edge to the entrance (GPS still good).
        mutating func approach() {
            var d = 150.0
            while d > 0 {
                h = 1.0 * d / 150
                emit(.automotive, speed: 8, distance: d, hAcc: 8)
                d -= 8
            }
            h = 0
            for _ in 0..<8 { emit(.automotive, speed: 3, distance: 15, hAcc: 70) }
        }

        /// Drive up or down ramps to `target` at `rate` m/s with `label`.
        mutating func ramp(to target: Double, rate: Double = 0.3, label: MotionState = .automotive) {
            while abs(h - target) > 0.01 {
                h += max(-rate, min(rate, target - h))
                emit(label)
            }
        }

        /// Slow crawl along the deck looking for a spot.
        mutating func crawl(seconds: Int, drift: Double = 0, label: MotionState) {
            for _ in 0..<seconds { h += drift; emit(label) }
        }

        mutating func hold(seconds: Int, label: MotionState = .stationary, stepping: Bool? = nil) {
            for _ in 0..<seconds { emit(label, stepping: stepping) }
        }

        mutating func walk(seconds: Int, slope: Double = 0, label: MotionState = .walking, stepping: Bool? = true) {
            for _ in 0..<seconds { h += slope; emit(label, stepping: stepping, speed: 1.3) }
        }

        mutating func elevator(to target: Double, rate: Double = 1.5, label: MotionState = .stationary) {
            ramp(to: target, rate: rate, label: label)
        }
    }

    /// Continuous-ramp garage: each deck slopes, so each floor spans ~1.6 m.
    /// Calibrated with two spots per floor (near each ramp).
    func slopedGarage() -> Garage {
        var g = Garage(name: "Sloped Garage", latitude: Fixtures.garageLat, longitude: Fixtures.garageLon)
        g.regenerateFloors(count: 5, belowEntrance: 0, scheme: .p)
        let bands: [(Double, Double)] = [(0, 0.9), (2.6, 4.2), (5.6, 7.2), (8.6, 10.2), (11.6, 13.2)]
        for (i, b) in bands.enumerated() {
            g.floors[i].calibrationSamples = [CalibrationSample(relativeHeight: b.0), CalibrationSample(relativeHeight: b.1)]
        }
        FloorReferenceModel.refreshDerivedValues(&g)
        return g
    }

    func analyze(_ trace: Trace, garage: Garage) -> DetectionAnalyzer.Result {
        let readings = trace.readings
        let conclusion = ParkDetector.conclusion(for: readings, now: readings.last!.timestamp, assumeDriving: true)
        XCTAssertNotNil(conclusion, "park not detected")
        let cp = DetectionCheckpoint(sessionID: UUID(), garageID: garage.id, startedAt: readings[0].timestamp, readings: readings)
        return DetectionAnalyzer.analyze(checkpoint: cp, garage: garage, conclusion: conclusion, history: [])
    }

    func assertFloor(_ result: DetectionAnalyzer.Result, _ name: String, minConfidence: Double = 0.8,
                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(result.estimate?.floorName, name, "height \(result.parkedHeight ?? .nan)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(result.estimate?.confidence ?? 0, minConfidence,
                                    "height \(result.parkedHeight ?? .nan)", file: file, line: line)
    }

    // Activity label says "stationary" while crawling up the ramps (field
    // report). The old detector froze the height at the bottom of the ramps.
    func testRampsMislabelledAsStationary() {
        let garage = slopedGarage()
        var tr = Trace()
        tr.approach()
        tr.ramp(to: 3.0)
        tr.ramp(to: 9.1, rate: 0.25, label: .stationary)
        tr.crawl(seconds: 40, drift: 0.01, label: .stationary)   // looking for a spot
        tr.hold(seconds: 12)                                     // parked, gathering things
        tr.walk(seconds: 10, label: .stationary, stepping: true) // label lags, steps don't
        tr.walk(seconds: 30, slope: -0.12)                       // down the sloped deck
        tr.walk(seconds: 20, slope: -0.35)                       // stairs
        assertFloor(analyze(tr, garage: garage), "P4")
    }

    // Phone in a pocket without step events: the walking label lags ~12 s.
    func testLaggingWalkLabelWithoutStepCounter() {
        let garage = slopedGarage()
        var tr = Trace()
        tr.approach()
        tr.ramp(to: 7.0)
        tr.hold(seconds: 4, label: .automotive)
        tr.walk(seconds: 12, slope: -0.1, label: .automotive, stepping: nil)
        tr.walk(seconds: 25, slope: -0.1, label: .walking, stepping: nil)
        tr.elevator(to: 0)
        tr.walk(seconds: 20, label: .walking, stepping: nil)
        assertFloor(analyze(tr, garage: garage), "P3")
    }

    // Phone on the stand or charger: sits still for a while, then picked up.
    func testPhoneOnStandPickedUpLater() {
        let garage = slopedGarage()
        var tr = Trace()
        tr.approach()
        tr.ramp(to: 12.1)
        tr.hold(seconds: 45)
        tr.walk(seconds: 30, slope: -0.05)
        tr.elevator(to: 0)
        assertFloor(analyze(tr, garage: garage), "P5")
    }

    // Short walk straight into the elevator; the label never says walking
    // until the lobby.
    func testShortWalkIntoElevator() {
        let garage = slopedGarage()
        var tr = Trace()
        tr.approach()
        tr.ramp(to: 9.4)
        tr.hold(seconds: 5)
        tr.walk(seconds: 6, label: .stationary, stepping: nil)
        tr.elevator(to: 0)
        tr.hold(seconds: 10)
        tr.walk(seconds: 30, label: .walking, stepping: nil)
        assertFloor(analyze(tr, garage: garage), "P4")
    }

    // Parking at either end of a sloped deck is still that floor, confidently.
    func testSpotsAtBothEndsOfSlopedDeck() {
        let garage = slopedGarage()
        for spot in [5.65, 6.4, 7.15] {
            var tr = Trace()
            tr.approach()
            tr.ramp(to: spot)
            tr.hold(seconds: 8)
            tr.walk(seconds: 30)
            assertFloor(analyze(tr, garage: garage), "P3")
        }
    }

    // Halfway between two decks (on a ramp) is genuinely ambiguous: ask.
    func testBetweenDecksAsksForConfirmation() {
        let garage = slopedGarage()
        let estimate = FloorDetectionEngine().estimate(
            garage: garage, measurement: FloorMeasurement(barometricHeight: 7.9, barometricSigma: 0.5), history: [])!
        XCTAssertLessThan(estimate.confidence, 0.8)
        XCTAssertEqual(Set(estimate.candidates.prefix(2).map(\.floorName)), ["P3", "P4"])
    }

    // Stairs down right after parking, with step counter.
    func testStairsAfterParking() {
        let garage = slopedGarage()
        var tr = Trace()
        tr.approach()
        tr.ramp(to: 3.4)
        tr.hold(seconds: 6)
        tr.walk(seconds: 8)
        tr.walk(seconds: 12, slope: -0.3)
        tr.walk(seconds: 20)
        assertFloor(analyze(tr, garage: garage), "P2")
    }

    // Phone on the seat, slow parking manoeuvre with a couple of short stops.
    func testManoeuvringWithShortStops() {
        let garage = slopedGarage()
        var tr = Trace()
        tr.approach()
        tr.ramp(to: 9.0)
        tr.hold(seconds: 4, label: .automotive)
        tr.crawl(seconds: 6, drift: -0.05, label: .automotive) // reversing into the spot
        tr.hold(seconds: 15)
        tr.walk(seconds: 30)
        assertFloor(analyze(tr, garage: garage), "P4")
    }

    func testMultiSpotCalibrationBuildsBand() throws {
        var g = Garage(name: "G", latitude: 0, longitude: 0)
        g.regenerateFloors(count: 2, belowEntrance: 0, scheme: .p)
        var run = try CalibrationRun(garage: g, anchorFloorID: g.sortedFloors[0].id, relativeAltitude: 0)
        run.record(floorID: g.sortedFloors[1].id, relativeAltitude: 2.7, pressure: nil)
        run.record(floorID: g.sortedFloors[1].id, relativeAltitude: 4.3, pressure: nil, addSpot: true)
        XCTAssertEqual(run.spots(for: g.sortedFloors[1].id).count, 2)
        g = run.apply(to: g)
        let ref = FloorReferenceModel.references(for: g).first { $0.floorName == "P2" }!
        XCTAssertEqual(ref.low, 2.7, accuracy: 0.001)
        XCTAssertEqual(ref.high, 4.3, accuracy: 0.001)
        XCTAssertEqual(ref.distance(to: 3.5), 0)
    }
}
