import CoreLocation
import Foundation
import ParkingCore

/// Orchestrates automatic parking detection:
///
/// 1. A geofence entry (or a significant-location-change wake-up near a garage)
///    relaunches/wakes the app in the background.
/// 2. If the phone was recently in a car, a "detecting" session is created and
///    location updates start, which keeps the app alive in the background so
///    the barometer and activity recognition keep delivering data.
/// 3. Every reading is fed to the ParkDetector. When the user walks away from
///    the car (or sits still for minutes), the trace is analysed, the floor is
///    estimated and the session saved; then every sensor is switched off.
/// 4. The in-flight trace is checkpointed to the shared store, so if iOS
///    terminates the app mid-detection the next launch finishes the job.
@MainActor
final class ParkingDetectionCoordinator: ObservableObject {
    @Published private(set) var isDetecting = false
    @Published private(set) var activeGarageName: String?
    /// Live height above the entrance floor while detecting (metres).
    @Published private(set) var liveHeight: Double?
    @Published private(set) var lastEvent: String?

    /// Hard stop for a detection, to protect the battery.
    static let maxDuration: TimeInterval = 30 * 60
    static let persistInterval: TimeInterval = 15
    static let maxReadings = 2400

    private let store: ParkingStore
    private let location: LocationManager
    private let motion: MotionSensorManager
    private let barometer: BarometerManager
    private let notifications: NotificationManager
    private let widgets: WidgetDataManager

    private var checkpoint: DetectionCheckpoint?
    private var garage: Garage?
    private var detector = ParkDetector()
    private var latestLocation: CLLocation?
    private var latestMotion: MotionState = .unknown
    private var latestStepping: Bool?
    private var barometerToken: UUID?
    private var timer: Timer?
    private var lastPersist = Date.distantPast
    private var frameOffset: Double = 0
    private var needsFrameAlignment = false

    init(store: ParkingStore, location: LocationManager, motion: MotionSensorManager,
         barometer: BarometerManager, notifications: NotificationManager, widgets: WidgetDataManager) {
        self.store = store
        self.location = location
        self.motion = motion
        self.barometer = barometer
        self.notifications = notifications
        self.widgets = widgets

        location.onRegionEvent = { [weak self] garageID, event in
            guard let self else { return }
            Task {
                switch event {
                case .entered: await self.handleArrival(garageID: garageID, source: "geofence")
                case .exited: await self.handleDeparture(garageID: garageID)
                }
            }
        }
        location.onLocation = { [weak self] loc in self?.ingest(location: loc) }
        location.onSignificantChange = { [weak self] loc in
            guard let self else { return }
            Task { await self.handleSignificantChange(loc) }
        }
        motion.onStateChange = { [weak self] state, date in self?.ingest(motion: state, at: date) }
        motion.onSteppingChange = { [weak self] stepping, date in self?.ingest(stepping: stepping, at: date) }
    }

    // MARK: Arrival / departure

    func handleArrival(garageID: UUID, source: String) async {
        guard !isDetecting else { return }
        // Start location updates first: a background relaunch only has seconds
        // of runtime, and active location updates are what extend it.
        location.startDetectionTracking()

        var driving = await motion.recentlyDriving()
        if driving == nil, let loc = location.lastLocation, Date().timeIntervalSince(loc.timestamp) < 120, loc.speed > 3 {
            driving = true
        }
        let now = Date()
        typealias Outcome = (SessionPolicy.ArrivalDecision, Garage?, DetectionCheckpoint?, AppSettings)
        let outcome: Outcome = store.update { (db: inout ParkingDatabase) -> Outcome in
            guard let garage = db.garage(id: garageID) else {
                return (SessionPolicy.ArrivalDecision.ignoreDisabled, nil, nil, db.settings)
            }
            let decision = SessionPolicy.arrivalDecision(garage: garage, database: db, recentlyDriving: driving, now: now)
            guard decision == .start else { return (decision, garage, nil, db.settings) }
            let session = ParkingSession(garageID: garage.id, garageName: garage.name, timestamp: now,
                                         detectionStartedAt: now, latitude: garage.latitude, longitude: garage.longitude,
                                         status: .detecting)
            let cp = DetectionCheckpoint(sessionID: session.id, garageID: garage.id, startedAt: now)
            db.upsert(session: session)
            db.activeDetection = cp
            return (SessionPolicy.ArrivalDecision.start, garage, cp, db.settings)
        }
        lastEvent = "Arrival via \(source): \(outcome.0)"
        guard outcome.0 == .start, let garage = outcome.1, let cp = outcome.2 else {
            location.stopDetectionTracking()
            return
        }
        begin(cp, garage: garage, resumed: false, assumeDriving: driving ?? true)
        widgets.reload()
        NotificationCenter.default.post(name: AppConfig.storeDidChange, object: nil)
        if outcome.3.notifyOnGarageArrival {
            notifications.notifyArrival(garageName: garage.name, sessionID: cp.sessionID)
        }
    }

    func handleDeparture(garageID: UUID) async {
        if isDetecting, let cp = checkpoint, cp.garageID == garageID {
            if detector.stoppedSince == nil {
                // Still driving when leaving: a drive-through, not a park.
                cancelDetection(removeSession: true)
            } else {
                finalize(detector.evaluate(now: Date()) ?? ParkDetector.Conclusion(
                    stoppedAt: detector.stoppedSince!, walkStartedAt: detector.onFootSince, reason: .stationary))
            }
            return
        }
        // Walking out of the geofence leaves the car where it is. Only a
        // departure by car ends the parking session.
        var driving = await motion.recentlyDriving(within: 300)
        if driving != true, let loc = location.lastLocation, Date().timeIntervalSince(loc.timestamp) < 120, loc.speed > 5 {
            driving = true
        }
        guard driving == true else {
            lastEvent = "Exit on foot ignored"
            return
        }
        store.update { db in SessionPolicy.markDeparture(garageID: garageID, in: &db) }
        lastEvent = "Departure"
        widgets.reload()
        NotificationCenter.default.post(name: AppConfig.storeDidChange, object: nil)
    }

    private func handleSignificantChange(_ loc: CLLocation) async {
        guard !isDetecting else { return }
        let db = store.load()
        guard db.settings.automaticDetectionEnabled else { return }
        let near = db.garages.first { g in
            g.isAutoDetectionEnabled &&
                Geo.distance(lat1: loc.coordinate.latitude, lon1: loc.coordinate.longitude,
                             lat2: g.latitude, lon2: g.longitude) <= g.geofenceRadius + max(loc.horizontalAccuracy, 100)
        }
        if let near { await handleArrival(garageID: near.id, source: "significant change") }
    }

    // MARK: Recovery

    /// Finishes or resumes a detection left behind by a previous process.
    func recoverIfNeeded() async {
        guard !isDetecting else { return }
        let db = store.load()
        guard let cp = db.activeDetection else { return }
        guard let garage = db.garage(id: cp.garageID),
              db.session(id: cp.sessionID)?.status == .detecting else {
            store.update { $0.activeDetection = nil }
            return
        }
        let now = Date()
        let tooOld = now.timeIntervalSince(cp.startedAt) > Self.maxDuration || now.timeIntervalSince(cp.updatedAt) > 10 * 60
        if !tooOld {
            begin(cp, garage: garage, resumed: true, assumeDriving: true)
            return
        }
        var conclusion = ParkDetector.conclusion(for: cp.readings, now: now, assumeDriving: true)
        var forceUncertain = false
        if conclusion == nil, let end = await motion.lastDrivingEnd(since: cp.startedAt) {
            conclusion = .init(stoppedAt: end, walkStartedAt: nil, reason: .stationary)
            // The recording stopped before the car did: the height is a guess.
            forceUncertain = (cp.readings.last?.timestamp ?? .distantPast) < end.addingTimeInterval(-60)
        }
        checkpoint = cp
        self.garage = garage
        finalize(conclusion, forceUncertain: forceUncertain || conclusion == nil)
    }

    // MARK: Sensor pipeline

    private func begin(_ cp: DetectionCheckpoint, garage: Garage, resumed: Bool, assumeDriving: Bool) {
        checkpoint = cp
        self.garage = garage
        detector = ParkDetector(assumeDriving: assumeDriving, at: cp.startedAt)
        if resumed {
            for r in cp.readings.sorted(by: { $0.timestamp < $1.timestamp }) { _ = detector.ingest(r) }
        }
        frameOffset = 0
        needsFrameAlignment = resumed && cp.readings.contains { $0.relativeAltitude != nil && $0.pressure != nil }
        isDetecting = true
        activeGarageName = garage.name
        liveHeight = nil

        location.startDetectionTracking()
        motion.start()
        if barometer.isAvailable {
            barometerToken = barometer.subscribe { [weak self] sample in self?.ingest(barometer: sample) }
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func stopSensors() {
        timer?.invalidate()
        timer = nil
        barometer.unsubscribe(barometerToken)
        barometerToken = nil
        motion.stop()
        location.stopDetectionTracking()
    }

    private func makeReading(at date: Date) -> SensorReading {
        var r = SensorReading(timestamp: date, motionState: latestMotion, stepping: latestStepping)
        if let loc = latestLocation, date.timeIntervalSince(loc.timestamp) < 15 {
            r.latitude = loc.coordinate.latitude
            r.longitude = loc.coordinate.longitude
            r.horizontalAccuracy = loc.horizontalAccuracy >= 0 ? loc.horizontalAccuracy : nil
            if loc.verticalAccuracy > 0 {
                r.gpsAltitude = loc.altitude
                r.gpsVerticalAccuracy = loc.verticalAccuracy
            }
            r.speed = loc.speed >= 0 ? loc.speed : nil
        }
        return r
    }

    private func ingest(barometer sample: BarometerManager.Sample) {
        guard isDetecting, let cp = checkpoint else { return }
        if needsFrameAlignment {
            // CMAltimeter restarts at 0 in a new process. Re-align using the
            // absolute pressure change since the last stored reading.
            if let last = cp.readings.last(where: { $0.relativeAltitude != nil && $0.pressure != nil }) {
                frameOffset = last.relativeAltitude!
                    + Barometric.heightDifference(from: last.pressure!, to: sample.pressure)
                    - sample.relativeAltitude
            }
            needsFrameAlignment = false
        }
        var r = makeReading(at: sample.timestamp)
        r.pressure = sample.pressure
        r.relativeAltitude = sample.relativeAltitude + frameOffset
        r.absoluteAltitude = barometer.latestAbsoluteAltitude
        record(r)
    }

    private func ingest(location loc: CLLocation) {
        latestLocation = loc
        // Without a barometer, location updates drive the pipeline.
        if isDetecting && !barometer.isAvailable { record(makeReading(at: loc.timestamp)) }
    }

    private func ingest(stepping: Bool, at date: Date) {
        latestStepping = stepping
        if isDetecting && !barometer.isAvailable { record(makeReading(at: max(date, Date()))) }
    }

    private func ingest(motion state: MotionState, at date: Date) {
        latestMotion = state
        if isDetecting && !barometer.isAvailable { record(makeReading(at: max(date, Date()))) }
    }

    private func record(_ r: SensorReading) {
        guard var cp = checkpoint, let garage else { return }
        cp.readings.append(r)
        if cp.readings.count > Self.maxReadings { cp.readings.removeFirst(cp.readings.count - Self.maxReadings) }

        if cp.baselineRelativeAltitude == nil, let rel = r.relativeAltitude,
           let distance = Geo.distance(from: r, to: garage), distance <= garage.entranceRadius,
           (r.horizontalAccuracy ?? .infinity) <= 65 {
            cp.baselineRelativeAltitude = rel
            cp.baselineQuality = .entrance
            cp.baselineSigma = BaselineQuality.entrance.sigma
        }
        let base = cp.baselineRelativeAltitude ?? cp.readings.first(where: { $0.relativeAltitude != nil })?.relativeAltitude
        if let rel = r.relativeAltitude, let base { liveHeight = rel - base }
        checkpoint = cp

        if let conclusion = detector.ingest(r) {
            finalize(conclusion)
        } else if Date().timeIntervalSince(lastPersist) >= Self.persistInterval {
            persist()
        }
    }

    private func tick() {
        guard isDetecting, let cp = checkpoint else { return }
        let now = Date()
        if let conclusion = detector.evaluate(now: now) {
            finalize(conclusion)
        } else if now.timeIntervalSince(cp.startedAt) > Self.maxDuration {
            let conclusion = detector.stoppedSince.map {
                ParkDetector.Conclusion(stoppedAt: $0, walkStartedAt: detector.onFootSince, reason: .stationary)
            }
            finalize(conclusion, forceUncertain: true)
        } else if now.timeIntervalSince(lastPersist) >= Self.persistInterval {
            persist()
        }
    }

    private func persist() {
        guard var cp = checkpoint else { return }
        cp.updatedAt = Date()
        checkpoint = cp
        lastPersist = cp.updatedAt
        let stillWanted: Bool = store.update { (db: inout ParkingDatabase) -> Bool in
            // The user may have set the floor manually (app, widget or
            // notification) while we were still detecting.
            guard db.session(id: cp.sessionID)?.status == .detecting else {
                if db.activeDetection?.sessionID == cp.sessionID { db.activeDetection = nil }
                return false
            }
            db.activeDetection = cp
            return true
        }
        if !stillWanted { cancelDetection(removeSession: false) }
    }

    private func cancelDetection(removeSession: Bool) {
        guard let cp = checkpoint else { return }
        stopSensors()
        store.update { db in
            if db.activeDetection?.sessionID == cp.sessionID { db.activeDetection = nil }
            if removeSession { db.sessions.removeAll { $0.id == cp.sessionID && $0.status == .detecting } }
        }
        notifications.clear(sessionID: cp.sessionID)
        reset()
        widgets.reload()
        NotificationCenter.default.post(name: AppConfig.storeDidChange, object: nil)
    }

    private func reset() {
        checkpoint = nil
        garage = nil
        latestStepping = nil
        isDetecting = false
        activeGarageName = nil
        liveHeight = nil
    }

    private func finalize(_ conclusion: ParkDetector.Conclusion?, forceUncertain: Bool = false) {
        guard let cp = checkpoint, let garage else { return }
        stopSensors()
        let history = store.load().sessions
        let result = DetectionAnalyzer.analyze(checkpoint: cp, garage: garage, conclusion: conclusion, history: history)
        let saved: (ParkingSession?, AppSettings) = store.update { (db: inout ParkingDatabase) -> (ParkingSession?, AppSettings) in
            db.activeDetection = nil
            guard var s = db.session(id: cp.sessionID), s.status == .detecting else { return (nil, db.settings) }
            DetectionAnalyzer.apply(result, to: &s, threshold: db.settings.autoAcceptThreshold)
            if forceUncertain && s.status == .detected { s.status = .uncertain }
            db.upsert(session: s)
            return (s, db.settings)
        }
        // Keep the recording so a wrong floor can be inspected and exported.
        store.traces.save(DetectionTrace(checkpoint: cp, result: result, conclusion: conclusion))
        reset()
        lastEvent = "Parked: \(saved.0?.floorName ?? "unknown") (\(conclusion?.reason.rawValue ?? "timeout"))"
        widgets.reload()
        NotificationCenter.default.post(name: AppConfig.storeDidChange, object: nil)

        guard let session = saved.0 else { return }
        let settings = saved.1
        switch session.status {
        case .detected where settings.notifyOnParkingSaved:
            notifications.notifyParked(session)
        case .uncertain where settings.notifyOnLowConfidence:
            notifications.notifyUncertain(session, options: correctionFloors(for: session, in: garage))
        default:
            notifications.clear(sessionID: session.id)
        }
    }

    /// Stops an in-progress detection from the UI (e.g. "I'm not parking").
    func cancelFromUI() {
        cancelDetection(removeSession: true)
    }
}
