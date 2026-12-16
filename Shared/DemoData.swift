import Foundation
import ParkingCore

/// Sample data for design screenshots and the in-app widget gallery.
/// Activated only by the `-demoMode` launch argument (used by the screenshot
/// CI job); it then uses a throwaway store and never touches real data.
enum DemoData {
    enum Scenario: String { case parked, uncertain, detecting, empty }

    static var arguments: [String] { ProcessInfo.processInfo.arguments }

    static func value(after flag: String) -> String? {
        guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    static var scenario: Scenario { value(after: "-demoScenario").flatMap(Scenario.init(rawValue:)) ?? .parked }
    static var screen: String? { value(after: "-demoScreen") }

    static let garageID = UUID(uuidString: "6B1F3A52-1C7E-4E43-9C21-6C0F4F5D2A10")!
    static let heights = [0.0, 3.1, 6.4, 9.3, 12.5, 15.4]

    static var garage: Garage {
        var g = Garage(id: garageID, name: "Daily Garage", latitude: 37.33478, longitude: -122.00894)
        g.regenerateFloors(count: 6, belowEntrance: 0, scheme: .p)
        for (i, h) in heights.enumerated() {
            g.floors[i].calibrationSamples = [CalibrationSample(relativeHeight: h + 0.1), CalibrationSample(relativeHeight: h - 0.08)]
        }
        g.floors[5].calibrationSamples = [] // P6 not calibrated yet
        g.floors[5].configuredHeight = 15.5
        FloorReferenceModel.refreshDerivedValues(&g)
        return g
    }

    /// Today at 8:42, the time used in the product spec.
    static var parkedTime: Date {
        Calendar.current.date(bySettingHour: 8, minute: 42, second: 0, of: Date()) ?? Date()
    }

    static func database(_ scenario: Scenario) -> ParkingDatabase {
        let g = garage
        let f = g.sortedFloors
        func cand(_ items: [(Int, Double)]) -> [FloorCandidate] {
            items.map { FloorCandidate(floorID: f[$0.0].id, floorName: f[$0.0].displayName, probability: $0.1) }
        }
        var sessions: [ParkingSession] = []
        // History: previous days.
        let history: [(days: Int, hour: Int, minute: Int, floor: Int, conf: Double, status: SessionStatus)] = [
            (1, 8, 37, 3, 0.96, .confirmed), (2, 8, 51, 2, 0.93, .detected), (3, 9, 4, 2, 0.88, .detected),
            (4, 8, 29, 4, 0.97, .confirmed), (7, 8, 45, 1, 0.91, .detected), (8, 8, 40, 2, 0.62, .confirmed),
        ]
        let cal = Calendar.current
        for h in history {
            let day = cal.date(byAdding: .day, value: -h.days, to: parkedTime)!
            let t = cal.date(bySettingHour: h.hour, minute: h.minute, second: 0, of: day)!
            sessions.append(ParkingSession(
                garageID: g.id, garageName: g.name, floorID: f[h.floor].id, floorName: f[h.floor].displayName,
                timestamp: t, detectionStartedAt: t.addingTimeInterval(-150), latitude: g.latitude, longitude: g.longitude,
                estimatedAltitude: heights[h.floor] + 0.2, altitudeSigma: 0.7, pressure: 101.21 - heights[h.floor] / 83,
                confidence: h.conf, detectionMethod: .barometric, status: h.status,
                candidates: cand([(h.floor, h.conf)]), departedAt: t.addingTimeInterval(9 * 3600)))
        }
        switch scenario {
        case .parked:
            sessions.append(ParkingSession(
                garageID: g.id, garageName: g.name, floorID: f[2].id, floorName: "P3", timestamp: parkedTime,
                detectionStartedAt: parkedTime.addingTimeInterval(-140), latitude: 37.33461, longitude: -122.00871,
                estimatedAltitude: 6.52, altitudeSigma: 0.62, pressure: 101.132, confidence: 0.94,
                detectionMethod: .barometric, status: .detected, spotNumber: "214",
                candidates: cand([(2, 0.94), (3, 0.04), (1, 0.02)])))
        case .uncertain:
            sessions.append(ParkingSession(
                garageID: g.id, garageName: g.name, floorID: f[2].id, floorName: "P3", timestamp: parkedTime,
                detectionStartedAt: parkedTime.addingTimeInterval(-140), latitude: 37.33461, longitude: -122.00871,
                estimatedAltitude: 7.9, altitudeSigma: 2.1, pressure: 101.115, confidence: 0.58,
                detectionMethod: .barometric, status: .uncertain,
                candidates: cand([(2, 0.58), (3, 0.33), (1, 0.06)])))
        case .detecting:
            let now = Date()
            sessions.append(ParkingSession(garageID: g.id, garageName: g.name, timestamp: now.addingTimeInterval(-70),
                                           detectionStartedAt: now.addingTimeInterval(-70), status: .detecting))
        case .empty:
            sessions = []
        }
        var settings = AppSettings()
        settings.hasCompletedOnboarding = screen != "onboarding"
        return ParkingDatabase(garages: scenario == .empty ? [] : [g], sessions: sessions, settings: settings)
    }

    static func makeStore() -> ParkingStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("demo-\(UUID().uuidString)")
        let store = ParkingStore(directory: dir)
        let db = database(scenario)
        store.update { $0 = db }
        if let today = db.sessions.first(where: { $0.timestamp == parkedTime }), let height = today.estimatedAltitude {
            store.traces.save(trace(for: today, height: height))
        }
        return store
    }

    /// A plausible recording: approach, ramps, a short manoeuvre, rest, walk,
    /// elevator down.
    static func trace(for session: ParkingSession, height target: Double) -> DetectionTrace {
        var readings: [SensorReading] = []
        var t = session.timestamp.addingTimeInterval(-150)
        var h = 0.6
        var wobble = 0.0
        func emit(_ motion: MotionState, stepping: Bool? = nil) {
            wobble = (wobble * 13 + 7).truncatingRemainder(dividingBy: 10)
            readings.append(SensorReading(timestamp: t, pressure: 101.2 - h / 83, relativeAltitude: h + (wobble - 5) / 60,
                                          motionState: motion, stepping: stepping))
            t = t.addingTimeInterval(1)
        }
        for _ in 0..<15 { h = max(0, h - 0.04); emit(.automotive) }
        while h < target - 0.05 {
            h = min(target, h + 0.28)
            emit(.automotive)
            if Int(h * 10) % 31 == 0 { for _ in 0..<12 { emit(.automotive) } }
        }
        for _ in 0..<10 { h -= 0.02; emit(.automotive) }
        let restStart = t
        for _ in 0..<18 { emit(.stationary) }
        let restEnd = t.addingTimeInterval(-1)
        let walk = t
        for _ in 0..<25 { h -= 0.03; emit(.walking, stepping: true) }
        while h > 0.05 { h = max(0, h - 1.5); emit(.stationary) }
        for _ in 0..<15 { emit(.walking, stepping: true) }
        return DetectionTrace(sessionID: session.id, garageID: session.garageID, baselineRelativeAltitude: 0,
                              readings: readings, stoppedAt: restStart, walkStartedAt: walk,
                              plateauStart: restStart, plateauEnd: restEnd, parkedHeight: target)
    }
}
