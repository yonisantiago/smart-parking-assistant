import CoreLocation
import Foundation
import ParkingCore

/// Geofencing, significant-change wake-ups and short bursts of location updates
/// while a parking detection is running.
///
/// Uses CLLocationManager region monitoring (CLCircularRegion). Region events
/// relaunch a suspended or system-terminated app in the background (not one the
/// user force-quit from the App Switcher). Apple's newer CLMonitor exists, but
/// developers report it delivering fewer events than the legacy API on iOS 26,
/// so the legacy API is used deliberately.
@MainActor
final class LocationManager: NSObject, ObservableObject {
    enum RegionEvent { case entered, exited }

    static let regionPrefix = "garage."

    @Published private(set) var authorizationStatus: CLAuthorizationStatus
    @Published private(set) var accuracyAuthorization: CLAccuracyAuthorization
    @Published private(set) var lastLocation: CLLocation?
    @Published private(set) var isTracking = false

    var onRegionEvent: ((UUID, RegionEvent) -> Void)?
    var onLocation: ((CLLocation) -> Void)?
    var onSignificantChange: ((CLLocation) -> Void)?

    private let manager: CLLocationManager
    private var backgroundSession: CLBackgroundActivitySession?
    private var oneShotContinuations: [CheckedContinuation<CLLocation?, Never>] = []

    override init() {
        let manager = CLLocationManager()
        self.manager = manager
        authorizationStatus = manager.authorizationStatus
        accuracyAuthorization = manager.accuracyAuthorization
        super.init()
        // The delegate must be set during launch so pending region events that
        // caused a background relaunch are delivered.
        manager.delegate = self
        manager.pausesLocationUpdatesAutomatically = false
    }

    var hasAlwaysAuthorization: Bool { authorizationStatus == .authorizedAlways }
    var isRegionMonitoringAvailable: Bool { CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) }

    func requestWhenInUse() { manager.requestWhenInUseAuthorization() }

    /// iOS shows the "Always" upgrade prompt only after When In Use was granted,
    /// and may defer it; the Settings app is the fallback.
    func requestAlways() { manager.requestAlwaysAuthorization() }

    // MARK: Geofences

    func syncGeofences(with garages: [Garage], enabled: Bool) {
        var desired: [String: CLCircularRegion] = [:]
        if enabled && isRegionMonitoringAvailable {
            for garage in garages where garage.isAutoDetectionEnabled {
                let radius = min(max(garage.geofenceRadius, 100), manager.maximumRegionMonitoringDistance)
                let region = CLCircularRegion(
                    center: CLLocationCoordinate2D(latitude: garage.latitude, longitude: garage.longitude),
                    radius: radius,
                    identifier: Self.regionPrefix + garage.id.uuidString
                )
                region.notifyOnEntry = true
                region.notifyOnExit = true
                desired[region.identifier] = region
            }
        }
        // Only touch regions that changed: re-registering resets iOS's
        // inside/outside state and can swallow the next entry event.
        for case let existing as CLCircularRegion in manager.monitoredRegions where existing.identifier.hasPrefix(Self.regionPrefix) {
            if let wanted = desired[existing.identifier],
               abs(wanted.radius - existing.radius) < 1,
               abs(wanted.center.latitude - existing.center.latitude) < 0.00001,
               abs(wanted.center.longitude - existing.center.longitude) < 0.00001 {
                desired[existing.identifier] = nil
            } else {
                manager.stopMonitoring(for: existing)
            }
        }
        for region in desired.values { manager.startMonitoring(for: region) }
    }

    var monitoredGarageCount: Int {
        manager.monitoredRegions.filter { $0.identifier.hasPrefix(Self.regionPrefix) }.count
    }

    /// Low-power backup wake-up (cell-tower based, ~500 m moves).
    func setSignificantChangeMonitoring(_ on: Bool) {
        guard CLLocationManager.significantLocationChangeMonitoringAvailable() else { return }
        if on { manager.startMonitoringSignificantLocationChanges() } else { manager.stopMonitoringSignificantLocationChanges() }
    }

    // MARK: Detection tracking

    /// Starts location updates that keep the app running in the background for
    /// the few minutes of a detection, which is what lets CMAltimeter and
    /// CMMotionActivity keep delivering data. Requires the "location" background
    /// mode. The blue location indicator is shown while this runs.
    func startDetectionTracking() {
        guard !isTracking else { return }
        isTracking = true
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = 5
        manager.activityType = .automotiveNavigation
        backgroundSession = CLBackgroundActivitySession()
        manager.startUpdatingLocation()
    }

    func stopDetectionTracking() {
        guard isTracking else { return }
        isTracking = false
        manager.stopUpdatingLocation()
        backgroundSession?.invalidate()
        backgroundSession = nil
        manager.allowsBackgroundLocationUpdates = false
    }

    /// One location fix (used by "Use current location" in the garage editor).
    func currentLocation() async -> CLLocation? {
        if let last = lastLocation, Date().timeIntervalSince(last.timestamp) < 15, last.horizontalAccuracy <= 50 {
            return last
        }
        return await withCheckedContinuation { continuation in
            oneShotContinuations.append(continuation)
            manager.desiredAccuracy = kCLLocationAccuracyBest
            manager.requestLocation()
        }
    }

    private func garageID(from region: CLRegion) -> UUID? {
        guard region.identifier.hasPrefix(Self.regionPrefix) else { return nil }
        return UUID(uuidString: String(region.identifier.dropFirst(Self.regionPrefix.count)))
    }

    fileprivate func handle(locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        lastLocation = latest
        let continuations = oneShotContinuations
        oneShotContinuations.removeAll()
        continuations.forEach { $0.resume(returning: latest) }
        if isTracking {
            locations.forEach { onLocation?($0) }
        } else if continuations.isEmpty {
            // Not tracking and nobody asked for a fix: a significant-change wake-up.
            onSignificantChange?(latest)
        }
    }

    fileprivate func handleFailure() {
        let continuations = oneShotContinuations
        oneShotContinuations.removeAll()
        continuations.forEach { $0.resume(returning: nil) }
    }

    fileprivate func handleRegion(_ region: CLRegion, event: RegionEvent) {
        guard let id = garageID(from: region) else { return }
        onRegionEvent?(id, event)
    }

    fileprivate func handleAuthorizationChange() {
        authorizationStatus = manager.authorizationStatus
        accuracyAuthorization = manager.accuracyAuthorization
    }
}

extension LocationManager: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.handleAuthorizationChange() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in self.handle(locations: locations) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.handleFailure() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        Task { @MainActor in self.handleRegion(region, event: .entered) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        Task { @MainActor in self.handleRegion(region, event: .exited) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
        // Most often: too many regions or region monitoring unavailable. Nothing
        // to retry automatically; the Settings screen shows monitoring status.
    }
}
