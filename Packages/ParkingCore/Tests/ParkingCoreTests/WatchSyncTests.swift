import XCTest
@testable import ParkingCore

final class WatchSyncTests: XCTestCase {
    private func uncertainSession(in garage: Garage, at date: Date = Date()) -> ParkingSession {
        let p3 = Fixtures.floor("P3", in: garage)
        return ParkingSession(garageID: garage.id, garageName: garage.name, floorID: p3.id, floorName: "P3",
                              timestamp: date, estimatedAltitude: 6.3, altitudeSigma: 0.7, confidence: 0.6,
                              detectionMethod: .barometric, status: .uncertain)
    }

    func testWatchPayloadIsTrimmedAndRoundTrips() throws {
        let garage = Fixtures.calibratedGarage()
        XCTAssertTrue(garage.floors.contains { !$0.calibrationSamples.isEmpty })
        var db = ParkingDatabase(garages: [garage])
        for i in 0..<20 {
            db.upsert(session: uncertainSession(in: garage, at: Date().addingTimeInterval(Double(-i) * 86_400)))
        }

        let data = try XCTUnwrap(WatchSync.encode(db))
        let decoded = try XCTUnwrap(WatchSync.decodeDatabase(data))
        XCTAssertEqual(decoded.sessions.count, WatchSync.sessionLimit)
        XCTAssertEqual(decoded.sessions.first?.id, db.latestSession?.id)
        XCTAssertTrue(decoded.garages[0].floors.allSatisfy { $0.calibrationSamples.isEmpty })
        XCTAssertEqual(decoded.garages[0].sortedFloors.map(\.displayName), garage.sortedFloors.map(\.displayName))
        // Small enough for a WatchConnectivity application context.
        XCTAssertLessThan(data.count, 32_000)

        // The watch resolves the same display state as the phone.
        let now = Date()
        let onWatch = ParkingDisplayState.resolve(sessions: decoded.sessions, now: now)
        let onPhone = ParkingDisplayState.resolve(sessions: db.sessions, now: now)
        guard case .uncertain(let a) = onWatch, case .uncertain(let b) = onPhone else { return XCTFail("expected uncertain") }
        XCTAssertEqual(a.id, b.id)
        XCTAssertEqual(a.floorName, b.floorName)
    }

    func testConfirmCommandAppliesOnPhone() throws {
        let garage = Fixtures.calibratedGarage()
        let session = uncertainSession(in: garage)
        var db = ParkingDatabase(garages: [garage], sessions: [session])
        let p4 = Fixtures.floor("P4", in: garage)

        let command = WatchCommand.confirm(sessionID: session.id, floorID: p4.id)
        let decoded = try XCTUnwrap(WatchCommand.decode(XCTUnwrap(command.encoded())))
        XCTAssertEqual(decoded, command)

        let result = db.apply(decoded)
        XCTAssertEqual(result?.status, .confirmed)
        XCTAssertEqual(db.session(id: session.id)?.floorName, "P4")
        // Learning happens on the phone's full garage.
        XCTAssertTrue(db.garages[0].floor(id: p4.id)!.calibrationSamples.contains { $0.id == session.id })
    }

    func testManualCommandKeepsWatchIDAndIsIdempotent() {
        let garage = Fixtures.calibratedGarage()
        var db = ParkingDatabase(garages: [garage])
        let id = UUID()
        let p2 = Fixtures.floor("P2", in: garage)
        let command = WatchCommand.manual(sessionID: id, garageID: garage.id, floorID: p2.id, at: Date())

        XCTAssertEqual(db.apply(command)?.id, id)
        db.apply(command)
        XCTAssertEqual(db.sessions.count, 1)
        XCTAssertEqual(db.sessions[0].status, .confirmed)
        XCTAssertEqual(db.sessions[0].floorName, "P2")
        if case .parked(let s) = ParkingDisplayState.resolve(sessions: db.sessions) {
            XCTAssertEqual(s.id, id)
        } else {
            XCTFail("expected parked")
        }
    }

    func testMarkLeftCommand() {
        let garage = Fixtures.calibratedGarage()
        var session = uncertainSession(in: garage)
        session.status = .detected
        var db = ParkingDatabase(garages: [garage], sessions: [session])
        db.apply(.markLeft(sessionID: session.id))
        XCTAssertNotNil(db.session(id: session.id)?.departedAt)
        if case .lastKnown = ParkingDisplayState.resolve(sessions: db.sessions) {} else { XCTFail("expected lastKnown") }
        XCTAssertNil(db.apply(.markLeft(sessionID: UUID())))
    }

    func testMergeKeepsNewerWatchChanges() {
        let garage = Fixtures.calibratedGarage()
        let session = uncertainSession(in: garage)
        let phone = ParkingDatabase(garages: [garage], sessions: [session])

        // The watch confirmed P4 after the phone's copy was made.
        var watch = WatchSync.watchDatabase(from: phone)
        watch.apply(.confirm(sessionID: session.id, floorID: Fixtures.floor("P4", in: garage).id),
                    now: Date().addingTimeInterval(5))
        let merged = WatchSync.merge(phone: WatchSync.watchDatabase(from: phone), into: watch)
        XCTAssertEqual(merged.session(id: session.id)?.floorName, "P4")
        XCTAssertEqual(merged.session(id: session.id)?.status, .confirmed)

        // Once the phone has a newer version, it wins.
        var newerPhone = phone
        var s = session
        s.floorName = "P5"
        s.floorID = Fixtures.floor("P5", in: garage).id
        s.status = .confirmed
        newerPhone.sessions = [s]
        newerPhone.sessions[0].updatedAt = Date().addingTimeInterval(60)
        let merged2 = WatchSync.merge(phone: newerPhone, into: merged)
        XCTAssertEqual(merged2.session(id: session.id)?.floorName, "P5")

        // A floor saved by hand on the watch survives until the phone has it.
        var watch2 = WatchSync.watchDatabase(from: phone)
        let manualID = UUID()
        watch2.apply(.manual(sessionID: manualID, garageID: garage.id, floorID: Fixtures.floor("P2", in: garage).id,
                             at: Date().addingTimeInterval(120)))
        let merged3 = WatchSync.merge(phone: WatchSync.watchDatabase(from: phone), into: watch2)
        XCTAssertEqual(merged3.sessions.first?.id, manualID)
    }
}
