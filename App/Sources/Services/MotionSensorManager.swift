import CoreMotion
import Foundation
import ParkingCore

/// Activity recognition (driving / walking / stationary) via the motion
/// coprocessor. Activity *history* stays queryable for 7 days even while the app
/// is suspended, which is what lets us reconstruct when the car stopped after a
/// background relaunch.
@MainActor
final class MotionSensorManager: ObservableObject {
    @Published private(set) var currentState: MotionState = .unknown
    @Published private(set) var authorizationStatus: CMAuthorizationStatus = CMMotionActivityManager.authorizationStatus()

    var onStateChange: ((MotionState, Date) -> Void)?
    /// Step counter started (true) or paused (false). Much lower latency than
    /// the activity label, so it marks the moment you start walking.
    var onSteppingChange: ((Bool, Date) -> Void)?
    @Published private(set) var isStepping: Bool?

    private let activityManager = CMMotionActivityManager()
    private let pedometer = CMPedometer()
    private let queue = OperationQueue()
    private(set) var isRunning = false

    var isAvailable: Bool { CMMotionActivityManager.isActivityAvailable() }

    func refreshAuthorization() {
        authorizationStatus = CMMotionActivityManager.authorizationStatus()
    }

    /// Triggers the Motion & Fitness permission prompt with a harmless query.
    func requestPermission() async {
        guard isAvailable else { return }
        _ = await activities(from: Date().addingTimeInterval(-60), to: Date())
        refreshAuthorization()
    }

    func start() {
        guard isAvailable, !isRunning else { return }
        isRunning = true
        activityManager.startActivityUpdates(to: queue) { [weak self] activity in
            guard let activity else { return }
            let state = Self.state(for: activity)
            let date = activity.startDate
            Task { @MainActor in
                guard let self else { return }
                self.currentState = state
                self.onStateChange?(state, date)
            }
        }
        if CMPedometer.isPedometerEventTrackingAvailable() {
            pedometer.startEventUpdates { [weak self] event, _ in
                guard let event else { return }
                let stepping = event.type == .resume
                let date = event.date
                Task { @MainActor in
                    guard let self else { return }
                    self.isStepping = stepping
                    self.onSteppingChange?(stepping, date)
                }
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        activityManager.stopActivityUpdates()
        if CMPedometer.isPedometerEventTrackingAvailable() { pedometer.stopEventUpdates() }
        isStepping = nil
    }

    /// Whether the phone was in a vehicle recently. nil when unknown.
    func recentlyDriving(within interval: TimeInterval = 180) async -> Bool? {
        guard isAvailable, authorizationStatus != .denied, authorizationStatus != .restricted else { return nil }
        let now = Date()
        guard let list = await activities(from: now.addingTimeInterval(-max(interval, 600)), to: now), !list.isEmpty else {
            return nil
        }
        // Activities are change events: the one in effect at (now - interval)
        // started before the window, so include the last activity before it.
        let cutoff = now.addingTimeInterval(-interval)
        let relevant = list.filter { $0.startDate >= cutoff } + (list.last { $0.startDate < cutoff }.map { [$0] } ?? [])
        return relevant.contains { $0.automotive && $0.confidence != .low }
    }

    /// When the most recent driving period ended, from the activity history.
    func lastDrivingEnd(since start: Date) async -> Date? {
        guard let list = await activities(from: start, to: Date()) else { return nil }
        var lastEnd: Date?
        for (i, a) in list.enumerated() where a.automotive {
            lastEnd = i + 1 < list.count ? list[i + 1].startDate : nil
        }
        return lastEnd
    }

    private func activities(from: Date, to: Date) async -> [CMMotionActivity]? {
        await withCheckedContinuation { continuation in
            activityManager.queryActivityStarting(from: from, to: to, to: queue) { list, error in
                continuation.resume(returning: error == nil ? (list ?? []) : nil)
            }
        }
    }

    nonisolated static func state(for a: CMMotionActivity) -> MotionState {
        if a.automotive { return .automotive }
        if a.cycling { return .cycling }
        if a.running { return .running }
        if a.walking { return .walking }
        if a.stationary { return .stationary }
        return .unknown
    }
}
