import Foundation
import ParkingCore

/// Drives the calibration workflow: start on a known floor, move to each floor,
/// hold still for a few seconds, record. Foreground only.
@MainActor
final class GarageCalibrationManager: ObservableObject {
    enum Phase: Equatable {
        case idle
        case starting
        case ready
        case sampling(UUID)
    }

    static let sampleDuration: TimeInterval = 6

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var run: CalibrationRun?
    /// Height relative to the entrance floor, live.
    @Published private(set) var liveHeight: Double?
    @Published private(set) var progress: Double = 0
    @Published var errorMessage: String?

    private let barometer: BarometerManager
    private let garages: GarageManager
    private var token: UUID?
    private var samples: [BarometerManager.Sample] = []
    private var garage: Garage?

    init(barometer: BarometerManager, garages: GarageManager) {
        self.barometer = barometer
        self.garages = garages
    }

    var isBarometerAvailable: Bool { AppConfig.isDemoMode || barometer.isAvailable }

    /// Design screenshots only: a calibration run in progress with a few
    /// floors recorded (the simulator has no barometer).
    func loadDemoRun(garage: Garage) {
        guard let entrance = garage.entranceFloor,
              var demo = try? CalibrationRun(garage: garage, anchorFloorID: entrance.id, relativeAltitude: 0) else { return }
        for (floor, height) in zip(garage.sortedFloors.prefix(4), [0.0, 3.08, 6.41, 9.27]) {
            demo.record(floorID: floor.id, relativeAltitude: height, pressure: 101.3 - height / 83)
        }
        if garage.sortedFloors.count > 2 {
            demo.record(floorID: garage.sortedFloors[2].id, relativeAltitude: 7.62, pressure: 101.21, addSpot: true)
        }
        self.garage = garage
        run = demo
        liveHeight = 9.31
        phase = .ready
    }

    func start(garage: Garage, anchorFloorID: UUID) async {
        guard barometer.isAvailable else {
            errorMessage = "This device has no barometer."
            return
        }
        cancel()
        self.garage = garage
        phase = .starting
        token = barometer.subscribe { [weak self] sample in self?.receive(sample) }
        guard let average = await averageSample(duration: 3) else {
            errorMessage = "No barometer readings. Check Motion & Fitness permission."
            cancel()
            return
        }
        do {
            var newRun = try CalibrationRun(garage: garage, anchorFloorID: anchorFloorID, relativeAltitude: average.relativeAltitude)
            if anchorFloorID == garage.entranceFloor?.id {
                newRun.record(floorID: anchorFloorID, relativeAltitude: average.relativeAltitude, pressure: average.pressure,
                              absoluteAltitude: barometer.latestAbsoluteAltitude)
            }
            run = newRun
            phase = .ready
        } catch {
            errorMessage = "Start on the entrance floor or on a floor that is already calibrated."
            cancel()
        }
    }

    /// - Parameter addSpot: record another spot on the same floor (sloped
    ///   decks) instead of replacing the earlier one.
    func record(floorID: UUID, addSpot: Bool = false) async {
        guard phase == .ready, run != nil else { return }
        phase = .sampling(floorID)
        guard let average = await averageSample(duration: Self.sampleDuration) else {
            errorMessage = "No barometer readings were received."
            phase = .ready
            return
        }
        run?.record(floorID: floorID, relativeAltitude: average.relativeAltitude, pressure: average.pressure,
                    absoluteAltitude: barometer.latestAbsoluteAltitude, addSpot: addSpot)
        phase = .ready
    }

    /// Saves the run into the garage.
    @discardableResult
    func finish() -> Garage? {
        guard let run, let garage, !run.recorded.isEmpty else {
            cancel()
            return nil
        }
        let updated = run.apply(to: garage)
        garages.save(updated)
        cancel()
        return updated
    }

    func cancel() {
        barometer.unsubscribe(token)
        token = nil
        samples.removeAll()
        run = nil
        garage = nil
        liveHeight = nil
        progress = 0
        phase = .idle
    }

    private func receive(_ sample: BarometerManager.Sample) {
        samples.append(sample)
        if samples.count > 120 { samples.removeFirst(samples.count - 120) }
        if let run {
            liveHeight = run.anchorHeight + (sample.relativeAltitude - run.anchorRelativeAltitude)
        }
    }

    private func averageSample(duration: TimeInterval) async -> BarometerManager.Sample? {
        let start = Date()
        progress = 0
        let steps = 20
        for i in 1...steps {
            try? await Task.sleep(nanoseconds: UInt64(duration / Double(steps) * 1_000_000_000))
            progress = Double(i) / Double(steps)
        }
        let window = samples.filter { $0.timestamp >= start }
        guard !window.isEmpty else { return nil }
        let rel = window.map(\.relativeAltitude).reduce(0, +) / Double(window.count)
        let p = window.map(\.pressure).reduce(0, +) / Double(window.count)
        return .init(timestamp: Date(), relativeAltitude: rel, pressure: p)
    }
}
