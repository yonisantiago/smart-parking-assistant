import CoreMotion
import Foundation

/// CMAltimeter wrapper. Relative altitude starts at 0 each time updates start;
/// pressure is absolute (kPa). Updates are delivered only while the app is
/// running (foreground, or background kept alive by location updates).
@MainActor
final class BarometerManager: ObservableObject {
    struct Sample {
        var timestamp: Date
        var relativeAltitude: Double
        var pressure: Double
    }

    @Published private(set) var latest: Sample?
    @Published private(set) var latestAbsoluteAltitude: Double?
    @Published private(set) var isRunning = false

    private let altimeter = CMAltimeter()
    private let queue = OperationQueue()
    private var subscribers: [UUID: (Sample) -> Void] = [:]

    var isAvailable: Bool { CMAltimeter.isRelativeAltitudeAvailable() }
    var isAbsoluteAvailable: Bool { CMAltimeter.isAbsoluteAltitudeAvailable() }
    var authorizationStatus: CMAuthorizationStatus { CMAltimeter.authorizationStatus() }

    /// Several clients (detection, calibration) can listen at once; the
    /// altimeter runs while anyone is subscribed.
    @discardableResult
    func subscribe(_ handler: @escaping (Sample) -> Void) -> UUID {
        let token = UUID()
        subscribers[token] = handler
        startIfNeeded()
        return token
    }

    func unsubscribe(_ token: UUID?) {
        guard let token else { return }
        subscribers[token] = nil
        if subscribers.isEmpty { stop() }
    }

    private func startIfNeeded() {
        guard isAvailable, !isRunning else { return }
        isRunning = true
        altimeter.startRelativeAltitudeUpdates(to: queue) { [weak self] data, _ in
            guard let data else { return }
            let sample = Sample(timestamp: Date(), relativeAltitude: data.relativeAltitude.doubleValue,
                                pressure: data.pressure.doubleValue)
            Task { @MainActor in
                guard let self else { return }
                self.latest = sample
                self.subscribers.values.forEach { $0(sample) }
            }
        }
        if isAbsoluteAvailable {
            altimeter.startAbsoluteAltitudeUpdates(to: queue) { [weak self] data, _ in
                guard let data else { return }
                let altitude = data.altitude
                Task { @MainActor in self?.latestAbsoluteAltitude = altitude }
            }
        }
    }

    private func stop() {
        guard isRunning else { return }
        isRunning = false
        altimeter.stopRelativeAltitudeUpdates()
        if isAbsoluteAvailable { altimeter.stopAbsoluteAltitudeUpdates() }
        latest = nil
    }
}
