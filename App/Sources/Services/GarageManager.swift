import Foundation
import ParkingCore

/// Garage configuration. Keeps the geofences in sync with the saved garages.
@MainActor
final class GarageManager {
    private let store: ParkingStore
    private let location: LocationManager
    private let widgets: WidgetDataManager

    init(store: ParkingStore, location: LocationManager, widgets: WidgetDataManager) {
        self.store = store
        self.location = location
        self.widgets = widgets
    }

    func save(_ garage: Garage) {
        var garage = garage
        garage.updatedAt = Date()
        if garage.entranceFloorID == nil || garage.floor(id: garage.entranceFloorID) == nil {
            garage.entranceFloorID = garage.entranceFloor?.id
        }
        FloorReferenceModel.refreshDerivedValues(&garage)
        let saved = garage
        store.update { db in
            if let i = db.garages.firstIndex(where: { $0.id == saved.id }) { db.garages[i] = saved } else { db.garages.append(saved) }
            // Keep denormalised names on sessions in sync.
            for i in db.sessions.indices where db.sessions[i].garageID == saved.id {
                db.sessions[i].garageName = saved.name
                if let f = saved.floor(id: db.sessions[i].floorID) { db.sessions[i].floorName = f.displayName }
            }
        }
        syncGeofences()
        widgets.reload()
        NotificationCenter.default.post(name: AppConfig.storeDidChange, object: nil)
    }

    func delete(garageID: UUID) {
        store.update { db in
            db.garages.removeAll { $0.id == garageID }
            db.sessions.removeAll { $0.garageID == garageID }
            if db.activeDetection?.garageID == garageID { db.activeDetection = nil }
        }
        syncGeofences()
        widgets.reload()
        NotificationCenter.default.post(name: AppConfig.storeDidChange, object: nil)
    }

    func syncGeofences() {
        let db = store.load()
        location.syncGeofences(with: db.garages, enabled: db.settings.automaticDetectionEnabled)
        location.setSignificantChangeMonitoring(db.settings.automaticDetectionEnabled && location.hasAlwaysAuthorization && !db.garages.isEmpty)
    }
}
