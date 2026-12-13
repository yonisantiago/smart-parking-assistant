import Foundation
import ParkingCore

/// Configuration shared by the app and the widget extension.
enum AppConfig {
    /// Read from Info.plist (`AppGroupIdentifier`), which XcodeGen fills from the
    /// APP_GROUP_ID build setting so the identifier is defined in one place.
    static let appGroupIdentifier: String = {
        (Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String) ?? ""
    }()

    static let store: ParkingStore = ParkingStore.shared(appGroupIdentifier: appGroupIdentifier)

    static let widgetKind = "ParkingFloorWidget"

    /// Posted in-process whenever the shared store changes.
    static let storeDidChange = Notification.Name("SmartParkingStoreDidChange")
}
