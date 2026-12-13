import XCTest
@testable import ParkingCore

final class DetectionTests: XCTestCase {
    func runDetection(target: String, garage: Garage, drift: Double = 0, noise: Double = 0.08,
                      seed: UInt64 = 7, includeGPS: Bool = true) -> (DetectionAnalyzer.Result, ParkDetector.Conclusion?) {
        let height = FloorReferenceModel.references(for: garage).first { $0.floorName == target }!.height
        let sim = Fixtures.simulateArrival(targetHeight: height, weatherDriftPerMinute: drift, noise: noise,
                                           seed: seed, includeGPS: includeGPS)
        let conclusion = ParkDetector.conclusion(for: sim.readings, now: sim.readings.last!.timestamp, assumeDriving: true)
        let checkpoint = DetectionCheckpoint(sessionID: UUID(), garageID: garage.id,
                                             startedAt: sim.readings.first!.timestamp, readings: sim.readings)
        let result = DetectionAnalyzer.analyze(checkpoint: checkpoint, garage: garage, conclusion: conclusion, history: [])
        return (result, conclusion)
    }

    func testDetectsEveryCalibratedFloor() {
        let garage = Fixtures.calibratedGarage()
        for floor in garage.sortedFloors {
            let (result, conclusion) = runDetection(target: floor.displayName, garage: garage)
            XCTAssertNotNil(conclusion)
            XCTAssertEqual(conclusion?.reason, .walkedAway)
            XCTAssertEqual(result.estimate?.floorName, floor.displayName, "wrong floor for \(floor.displayName)")
            XCTAssertGreaterThanOrEqual(result.estimate?.confidence ?? 0, 0.8, "low confidence on \(floor.displayName)")
            XCTAssertEqual(result.baseline?.quality, .entrance)
        }
    }

    func testElevatorAfterParkingDoesNotChangeFloor() {
        let garage = Fixtures.calibratedGarage()
        let (result, _) = runDetection(target: "P5", garage: garage)
        XCTAssertEqual(result.estimate?.floorName, "P5")
        XCTAssertTrue(result.segments.contains { $0.looksLikeElevator }, "elevator ride should be recognised")
        XCTAssertTrue(result.segments.contains { $0.looksLikeRamp }, "ramps should be recognised")
    }

    func testModerateWeatherDriftStillWorks() {
        let garage = Fixtures.calibratedGarage()
        let (result, _) = runDetection(target: "P4", garage: garage, drift: 0.05)
        XCTAssertEqual(result.estimate?.floorName, "P4")
    }

    func testWithoutGPSBaselineFallsBackWithLowerConfidence() {
        let garage = Fixtures.calibratedGarage()
        let (result, _) = runDetection(target: "P3", garage: garage, includeGPS: false)
        XCTAssertEqual(result.baseline?.quality, .geofenceEdge)
        // Baseline is 1.5 m off (approach road), so the estimate must not be
        // over-confident; it may still pick the right floor.
        let estimate = try! XCTUnwrap(result.estimate)
        XCTAssertLessThan(estimate.confidence, 0.95)
    }

    func testSplitLevelGivesLowConfidence() {
        var garage = Fixtures.calibratedGarage()
        // Make P2 and P3 almost the same height (split-level design).
        let p3 = garage.floors.firstIndex { $0.displayName == "P3" }!
        garage.floors[p3].calibrationSamples = [CalibrationSample(relativeHeight: 3.9), CalibrationSample(relativeHeight: 4.0)]
        let engine = FloorDetectionEngine()
        let estimate = engine.estimate(garage: garage,
                                       measurement: FloorMeasurement(barometricHeight: 3.6, barometricSigma: 0.6),
                                       history: [])!
        XCTAssertLessThan(estimate.confidence, 0.8)
        XCTAssertEqual(Set(estimate.candidates.prefix(2).map(\.floorName)), ["P2", "P3"])
    }

    func testOutlierIsNeverConfident() {
        let garage = Fixtures.calibratedGarage()
        let estimate = FloorDetectionEngine().estimate(
            garage: garage, measurement: FloorMeasurement(barometricHeight: 30, barometricSigma: 0.6), history: [])!
        XCTAssertTrue(estimate.isOutlier)
        XCTAssertLessThanOrEqual(estimate.confidence, 0.5)
    }

    func testHistoryOnlyIsNeverDetected() {
        let garage = Fixtures.calibratedGarage()
        let p3 = Fixtures.floor("P3", in: garage)
        let history = (0..<20).map { _ in
            ParkingSession(garageID: garage.id, garageName: garage.name, floorID: p3.id, floorName: "P3", status: .confirmed)
        }
        let estimate = FloorDetectionEngine().estimate(garage: garage, measurement: FloorMeasurement(), history: history)!
        XCTAssertEqual(estimate.floorName, "P3")
        XCTAssertEqual(estimate.method, .historyPrior)
        XCTAssertLessThanOrEqual(estimate.confidence, 0.5)
        var session = ParkingSession(garageID: garage.id, garageName: garage.name)
        let result = DetectionAnalyzer.Result(estimate: estimate, parkedAt: Date(), segments: [])
        DetectionAnalyzer.apply(result, to: &session, threshold: 0.8)
        XCTAssertEqual(session.status, .uncertain)
    }

    func testUncalibratedGarageUsesConfiguredHeights() {
        var garage = Garage(name: "New", latitude: 0, longitude: 0)
        garage.regenerateFloors(count: 4, belowEntrance: 1, scheme: .basement)
        XCTAssertEqual(garage.sortedFloors.map(\.displayName), ["B1", "G", "L1", "L2"])
        let estimate = FloorDetectionEngine().estimate(
            garage: garage, measurement: FloorMeasurement(barometricHeight: -2.9, barometricSigma: 0.6), history: [])!
        XCTAssertEqual(estimate.floorName, "B1")
    }

    func testStationaryParkWithoutWalking() {
        let start = Date(timeIntervalSince1970: 0)
        var readings: [SensorReading] = []
        for i in 0..<60 { readings.append(SensorReading(timestamp: start.addingTimeInterval(Double(i)), relativeAltitude: 0, motionState: .automotive)) }
        for i in 60..<300 { readings.append(SensorReading(timestamp: start.addingTimeInterval(Double(i)), relativeAltitude: 0, motionState: .stationary)) }
        let c = ParkDetector.conclusion(for: readings, now: readings.last!.timestamp, assumeDriving: false)
        XCTAssertEqual(c?.reason, .stationary)
        XCTAssertEqual(c?.stoppedAt, start.addingTimeInterval(60))
    }

    func testShortStopAtBarrierDoesNotConclude() {
        let start = Date(timeIntervalSince1970: 0)
        var detector = ParkDetector()
        for i in 0..<30 { _ = detector.ingest(SensorReading(timestamp: start.addingTimeInterval(Double(i)), motionState: .automotive)) }
        for i in 30..<90 { XCTAssertNil(detector.ingest(SensorReading(timestamp: start.addingTimeInterval(Double(i)), motionState: .stationary))) }
        for i in 90..<120 { XCTAssertNil(detector.ingest(SensorReading(timestamp: start.addingTimeInterval(Double(i)), motionState: .automotive))) }
        XCTAssertNil(detector.stoppedSince)
    }

    func testWalkingWithoutDrivingNeverConcludes() {
        let start = Date(timeIntervalSince1970: 0)
        let readings = (0..<300).map { SensorReading(timestamp: start.addingTimeInterval(Double($0)), speed: 1.3, motionState: .walking) }
        XCTAssertNil(ParkDetector.conclusion(for: readings, now: readings.last!.timestamp, assumeDriving: false))
    }

    func testBarometricFormula() {
        // ~8.3 m per hPa near sea level.
        let h = Barometric.heightDifference(from: 101.325, to: 101.225)
        XCTAssertEqual(h, 8.3, accuracy: 0.3)
    }
}
