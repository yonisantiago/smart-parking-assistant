import XCTest
@testable import ParkingCore

final class StoreAndStateTests: XCTestCase {
    var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    func testStoreRoundTripAndConfirmLearns() {
        let store = ParkingStore(directory: directory)
        let garage = Fixtures.calibratedGarage()
        store.upsert(garage: garage)
        let p3 = Fixtures.floor("P3", in: garage)
        let session = ParkingSession(garageID: garage.id, garageName: garage.name, floorID: p3.id, floorName: "P3",
                                     estimatedAltitude: 6.3, altitudeSigma: 0.7, confidence: 0.6,
                                     detectionMethod: .barometric, status: .uncertain)
        store.upsert(session: session)

        let reloaded = ParkingStore(directory: directory).load()
        XCTAssertEqual(reloaded.garages.count, 1)
        XCTAssertEqual(reloaded.sessions.first?.floorName, "P3")

        let confirmed = store.update { db in db.confirm(sessionID: session.id, floorID: p3.id) }
        XCTAssertEqual(confirmed?.status, .confirmed)
        let learnedFloor = store.load().garages[0].floor(id: p3.id)!
        XCTAssertTrue(learnedFloor.calibrationSamples.contains { $0.source == .confirmedSession && $0.id == session.id })

        // Correcting to another floor moves the learned sample.
        let p4 = Fixtures.floor("P4", in: garage)
        _ = store.update { db in db.confirm(sessionID: session.id, floorID: p4.id) }
        let g = store.load().garages[0]
        XCTAssertFalse(g.floor(id: p3.id)!.calibrationSamples.contains { $0.id == session.id })
        XCTAssertEqual(store.load().session(id: session.id)?.floorName, "P4")
    }

    func testCorruptFileIsBackedUp() throws {
        let store = ParkingStore(directory: directory)
        try Data("not json".utf8).write(to: store.fileURL)
        XCTAssertEqual(store.load().garages.count, 0)
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertTrue(files.contains { $0.contains("corrupt") })
    }

    func testDisplayStates() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let gid = UUID()
        XCTAssertEqual(ParkingDisplayState.resolve(sessions: [], now: now), .noParking)

        let detecting = ParkingSession(garageID: gid, garageName: "G", timestamp: now.addingTimeInterval(-60),
                                       detectionStartedAt: now.addingTimeInterval(-60), status: .detecting)
        if case .detecting = ParkingDisplayState.resolve(sessions: [detecting], now: now) {} else { XCTFail() }

        var parked = ParkingSession(garageID: gid, garageName: "G", floorID: UUID(), floorName: "P3",
                                    timestamp: now.addingTimeInterval(-3600), confidence: 0.94, status: .detected)
        XCTAssertEqual(ParkingDisplayState.resolve(sessions: [parked], now: now), .parked(parked))

        var uncertain = parked
        uncertain.status = .uncertain
        XCTAssertEqual(ParkingDisplayState.resolve(sessions: [uncertain], now: now), .uncertain(uncertain))
        XCTAssertEqual(ParkingDisplayState.uncertain(uncertain).headline, "Floor uncertain — tap to confirm.")

        parked.departedAt = now
        XCTAssertEqual(ParkingDisplayState.resolve(sessions: [parked], now: now), .lastKnown(parked))

        parked.departedAt = nil
        XCTAssertEqual(ParkingDisplayState.resolve(sessions: [parked], now: now.addingTimeInterval(20 * 3600)), .lastKnown(parked))

        // Abandoned detection falls back to the previous session as last known.
        let oldDetecting = ParkingSession(garageID: gid, garageName: "G", timestamp: now.addingTimeInterval(-7200),
                                          detectionStartedAt: now.addingTimeInterval(-3000), status: .detecting)
        var previous = parked
        previous.timestamp = now.addingTimeInterval(-90000)
        XCTAssertEqual(ParkingDisplayState.resolve(sessions: [oldDetecting, previous], now: now), .lastKnown(previous))
    }

    func testDeepLinks() {
        let id = UUID()
        for link in [DeepLink.dashboard, .session(id), .confirm(id), .garages, .settings] {
            XCTAssertEqual(DeepLink(url: link.url), link)
        }
        XCTAssertNil(DeepLink(url: URL(string: "https://example.com")!))
        XCTAssertNil(DeepLink(url: URL(string: "smartparking://session/not-a-uuid")!))
    }

    func testArrivalPolicyPreventsDuplicates() {
        let garage = Fixtures.calibratedGarage()
        var db = ParkingDatabase(garages: [garage])
        let now = Date()
        XCTAssertEqual(SessionPolicy.arrivalDecision(garage: garage, database: db, recentlyDriving: true, now: now), .start)
        XCTAssertEqual(SessionPolicy.arrivalDecision(garage: garage, database: db, recentlyDriving: false, now: now), .ignoreOnFoot)
        XCTAssertEqual(SessionPolicy.arrivalDecision(garage: garage, database: db, recentlyDriving: nil, now: now), .start)

        db.sessions = [ParkingSession(garageID: garage.id, garageName: garage.name, timestamp: now.addingTimeInterval(-300),
                                      detectionStartedAt: now.addingTimeInterval(-300), status: .detected)]
        XCTAssertEqual(SessionPolicy.arrivalDecision(garage: garage, database: db, recentlyDriving: true, now: now), .ignoreDuplicate)

        SessionPolicy.markDeparture(garageID: garage.id, in: &db, now: now)
        XCTAssertNotNil(db.sessions[0].departedAt)
        XCTAssertEqual(SessionPolicy.arrivalDecision(garage: garage, database: db, recentlyDriving: true, now: now), .start)

        db.activeDetection = DetectionCheckpoint(sessionID: UUID(), garageID: garage.id, startedAt: now, updatedAt: now)
        XCTAssertEqual(SessionPolicy.arrivalDecision(garage: garage, database: db, recentlyDriving: true, now: now), .ignoreDetectionInProgress)
    }

    func testDriveThroughDepartureRemovesDetectingSession() {
        let garage = Fixtures.calibratedGarage()
        let s = ParkingSession(garageID: garage.id, garageName: garage.name, status: .detecting)
        var db = ParkingDatabase(garages: [garage], sessions: [s],
                                 activeDetection: DetectionCheckpoint(sessionID: s.id, garageID: garage.id, startedAt: Date()))
        SessionPolicy.markDeparture(garageID: garage.id, in: &db)
        XCTAssertTrue(db.sessions.isEmpty)
        XCTAssertNil(db.activeDetection)
    }

    func testCalibrationRun() throws {
        var garage = Garage(name: "G", latitude: 0, longitude: 0)
        garage.regenerateFloors(count: 3, belowEntrance: 0, scheme: .level)
        let l1 = garage.sortedFloors[0], l2 = garage.sortedFloors[1], l3 = garage.sortedFloors[2]
        XCTAssertThrowsError(try CalibrationRun(garage: garage, anchorFloorID: l2.id, relativeAltitude: 0))

        var run = try CalibrationRun(garage: garage, anchorFloorID: l1.id, relativeAltitude: 10)
        run.record(floorID: l1.id, relativeAltitude: 10, pressure: 101)
        run.record(floorID: l2.id, relativeAltitude: 13.4, pressure: 100.96)
        run.record(floorID: l3.id, relativeAltitude: 16.0, pressure: 100.93)
        garage = run.apply(to: garage)
        XCTAssertEqual(garage.floor(id: l2.id)!.referenceAltitude!, 3.4, accuracy: 0.001)
        XCTAssertEqual(garage.floor(id: l3.id)!.referenceAltitude!, 6.0, accuracy: 0.001)
        XCTAssertEqual(garage.calibrationProfiles.count, 1)

        // A later run can start from a calibrated floor.
        var run2 = try CalibrationRun(garage: garage, anchorFloorID: l3.id, relativeAltitude: -50)
        run2.record(floorID: l2.id, relativeAltitude: -52.4, pressure: nil)
        garage = run2.apply(to: garage)
        XCTAssertEqual(garage.floor(id: l2.id)!.referenceAltitude!, (3.4 + 3.6) / 2, accuracy: 0.001)

        garage = CalibrationRun.reset(garage)
        XCTAssertNil(garage.floor(id: l2.id)!.referenceAltitude)
    }

    func testNamingSchemes() {
        XCTAssertEqual(FloorNamingScheme.p.makeFloors(count: 3).map(\.displayName), ["P1", "P2", "P3"])
        XCTAssertEqual(FloorNamingScheme.basement.makeFloors(count: 4, belowEntrance: 2).map(\.displayName), ["B2", "B1", "G", "L1"])
        XCTAssertEqual(FloorNamingScheme.level.makeFloors(count: 2).map(\.displayName), ["L1", "L2"])
        XCTAssertEqual(FloorNamingScheme.basement.makeFloors(count: 3, belowEntrance: 3).map(\.floorIndex), [-2, -1, 0])
    }
}

final class TraceStoreTests: XCTestCase {
    func testTraceRoundTripCapAndCSV() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ParkingStore(directory: dir)
        let sim = Fixtures.simulateArrival(targetHeight: 6.1)
        let ids = (0..<12).map { _ in UUID() }
        for (i, id) in ids.enumerated() {
            store.traces.save(DetectionTrace(sessionID: id, garageID: UUID(), createdAt: Date(timeIntervalSince1970: Double(i)),
                                             baselineRelativeAltitude: 4.2, readings: sim.readings, stoppedAt: sim.stoppedAt,
                                             walkStartedAt: nil, plateauStart: sim.stoppedAt, plateauEnd: nil, parkedHeight: 6.1))
        }
        XCTAssertEqual(store.traces.load().count, TraceStore.keep)
        XCTAssertNil(store.traces.trace(for: ids[0]), "oldest traces are dropped")
        let latest = try XCTUnwrap(store.traces.trace(for: ids[11]))
        XCTAssertFalse(latest.heightSeries.isEmpty)
        let csv = latest.csv()
        XCTAssertTrue(csv.hasPrefix("time,seconds,height_m"))
        XCTAssertTrue(csv.contains("rest_start"))
        store.traces.remove(sessionID: ids[11])
        XCTAssertNil(store.traces.trace(for: ids[11]))
    }
}
