import Foundation
import ParkingCore

/// Creates, edits and deletes parking sessions. Every change goes through the
/// shared store and refreshes the widget.
@MainActor
final class ParkingSessionManager {
    private let store: ParkingStore
    private let widgets: WidgetDataManager
    private let notifications: NotificationManager

    init(store: ParkingStore, widgets: WidgetDataManager, notifications: NotificationManager) {
        self.store = store
        self.widgets = widgets
        self.notifications = notifications
    }

    private func didChange() {
        widgets.reload()
        NotificationCenter.default.post(name: AppConfig.storeDidChange, object: nil)
    }

    func confirm(sessionID: UUID, floorID: UUID) {
        store.update { db in db.confirm(sessionID: sessionID, floorID: floorID) }
        notifications.clear(sessionID: sessionID)
        didChange()
    }

    @discardableResult
    func addManual(garageID: UUID, floorID: UUID, spotNumber: String? = nil) -> ParkingSession? {
        let session = store.update { db in db.addManualSession(garageID: garageID, floorID: floorID, spotNumber: spotNumber) }
        didChange()
        return session
    }

    func setSpotNumber(_ spot: String?, sessionID: UUID) {
        store.update { db in
            guard var s = db.session(id: sessionID) else { return }
            let trimmed = spot?.trimmingCharacters(in: .whitespacesAndNewlines)
            s.spotNumber = (trimmed?.isEmpty ?? true) ? nil : trimmed
            db.upsert(session: s)
        }
        didChange()
    }

    func delete(sessionID: UUID) {
        store.update { db in
            db.sessions.removeAll { $0.id == sessionID }
            if db.activeDetection?.sessionID == sessionID { db.activeDetection = nil }
            // Forget anything learned from it.
            for g in db.garages.indices {
                for f in db.garages[g].floors.indices {
                    db.garages[g].floors[f].calibrationSamples.removeAll { $0.id == sessionID }
                }
                FloorReferenceModel.refreshDerivedValues(&db.garages[g])
            }
        }
        store.traces.remove(sessionID: sessionID)
        notifications.clear(sessionID: sessionID)
        didChange()
    }

    /// A change made on the Apple Watch.
    func apply(_ command: WatchCommand) {
        if case .confirm(let sessionID, let floorID) = command {
            confirm(sessionID: sessionID, floorID: floorID)
            return
        }
        store.update { db in db.apply(command) }
        if case .markLeft(let sessionID) = command { notifications.clear(sessionID: sessionID) }
        didChange()
    }

    func markLeft(sessionID: UUID) {
        store.update { db in
            guard var s = db.session(id: sessionID) else { return }
            s.departedAt = Date()
            db.upsert(session: s)
        }
        didChange()
    }
}
