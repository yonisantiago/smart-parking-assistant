import BackgroundTasks
import Foundation
import ParkingCore

/// Composition root. Created at launch, including background launches caused
/// by region events, so every delegate is in place before events arrive.
@MainActor
final class AppServices {
    static let shared = AppServices()
    static let refreshTaskIdentifier = "com.smartparking.refresh"

    let store: ParkingStore
    let location: LocationManager
    let motion: MotionSensorManager
    let barometer: BarometerManager
    let notifications: NotificationManager
    let widgets: WidgetDataManager
    let watch: WatchSyncManager
    let sessions: ParkingSessionManager
    let garages: GarageManager
    let calibration: GarageCalibrationManager
    let detection: ParkingDetectionCoordinator
    let model: AppModel

    private init() {
        store = AppConfig.store
        location = LocationManager()
        motion = MotionSensorManager()
        barometer = BarometerManager()
        notifications = NotificationManager()
        widgets = WidgetDataManager()
        watch = WatchSyncManager(store: store)
        widgets.watch = watch
        sessions = ParkingSessionManager(store: store, widgets: widgets, notifications: notifications)
        garages = GarageManager(store: store, location: location, widgets: widgets)
        calibration = GarageCalibrationManager(barometer: barometer, garages: garages)
        detection = ParkingDetectionCoordinator(store: store, location: location, motion: motion, barometer: barometer,
                                                notifications: notifications, widgets: widgets)
        model = AppModel(store: store)

        notifications.onConfirmFloor = { [weak self] sessionID, floorID in
            self?.sessions.confirm(sessionID: sessionID, floorID: floorID)
        }
        notifications.onOpenSession = { [weak self] sessionID in
            self?.model.open(.confirm(sessionID))
        }
        watch.onCommand = { [weak self] command in
            self?.sessions.apply(command)
        }
        // Activated here, not in start(), because a message from the watch can
        // launch the app in the background.
        if !AppConfig.isDemoMode { watch.activate() }
    }

    /// Called at every launch and when returning to the foreground.
    func start() {
        garages.syncGeofences()
        Task {
            await detection.recoverIfNeeded()
            await notifications.refreshAuthorization()
        }
        motion.refreshAuthorization()
        model.reload()
        watch.push()
    }

    // MARK: Background refresh

    func registerBackgroundTasks() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTaskIdentifier, using: nil) { task in
            Task { @MainActor in
                AppServices.shared.handleRefresh(task: task)
            }
        }
    }

    func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskIdentifier)
        request.earliestBeginDate = Date().addingTimeInterval(4 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Opportunistic (iOS decides when): finish orphaned detections and nudge
    /// the widget so stale states roll over.
    private func handleRefresh(task: BGTask) {
        scheduleRefresh()
        let work = Task { @MainActor in
            await detection.recoverIfNeeded()
            widgets.reload()
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = { work.cancel() }
    }
}
