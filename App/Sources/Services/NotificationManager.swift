import Foundation
import ParkingCore
import UserNotifications

/// Local notifications, with action buttons that confirm a floor without
/// opening the app.
@MainActor
final class NotificationManager: NSObject, ObservableObject {
    static let savedCategory = "PARKING_SAVED"
    static let arrivalCategory = "GARAGE_ARRIVAL"
    static let uncertainCategoryPrefix = "PARKING_UNCERTAIN."
    static let floorActionPrefix = "FLOOR:"
    static let changeAction = "CHANGE_FLOOR"

    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined

    /// Called when the user taps a floor action: (sessionID, floorID).
    var onConfirmFloor: ((UUID, UUID) -> Void)?
    /// Called when the user opens a notification: sessionID.
    var onOpenSession: ((UUID) -> Void)?

    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
        center.setNotificationCategories(baseCategories())
    }

    func refreshAuthorization() async {
        let settings = await center.notificationSettings()
        authorizationStatus = settings.authorizationStatus
    }

    func requestAuthorization() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        await refreshAuthorization()
    }

    private func baseCategories() -> Set<UNNotificationCategory> {
        let change = UNNotificationAction(identifier: Self.changeAction, title: "Change floor", options: [.foreground])
        return [
            UNNotificationCategory(identifier: Self.savedCategory, actions: [change], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.arrivalCategory, actions: [], intentIdentifiers: []),
        ]
    }

    func notifyArrival(garageName: String, sessionID: UUID) {
        post(id: "arrival-\(sessionID)", title: garageName,
             body: "Garage detected. Identifying your parking floor…",
             category: Self.arrivalCategory, sessionID: sessionID, sound: false)
    }

    func notifyParked(_ session: ParkingSession) {
        center.removeDeliveredNotifications(withIdentifiers: ["arrival-\(session.id)"])
        post(id: "parked-\(session.id)", title: session.garageName,
             body: "Parking location saved: Floor \(session.floorName ?? "?").",
             category: Self.savedCategory, sessionID: session.id, sound: false)
    }

    /// Low-confidence notification with one button per likely floor.
    func notifyUncertain(_ session: ParkingSession, options: [FloorCandidate]) {
        center.removeDeliveredNotifications(withIdentifiers: ["arrival-\(session.id)"])
        let categoryID = Self.uncertainCategoryPrefix + session.id.uuidString
        let actions = options.prefix(3).map {
            UNNotificationAction(identifier: Self.floorActionPrefix + $0.floorID.uuidString, title: "Parked on \($0.floorName)", options: [])
        } + [UNNotificationAction(identifier: Self.changeAction, title: "Other floor…", options: [.foreground])]
        var categories = baseCategories()
        categories.insert(UNNotificationCategory(identifier: categoryID, actions: actions, intentIdentifiers: []))
        center.setNotificationCategories(categories)

        let guess = session.floorName.map { " Best guess: \($0)." } ?? ""
        post(id: "uncertain-\(session.id)", title: session.garageName,
             body: "We detected your parking location, but couldn't confidently identify the floor.\(guess) Tap to confirm.",
             category: categoryID, sessionID: session.id, sound: true)
    }

    func clear(sessionID: UUID) {
        center.removeDeliveredNotifications(withIdentifiers: ["arrival-\(sessionID)", "uncertain-\(sessionID)"])
    }

    private func post(id: String, title: String, body: String, category: String, sessionID: UUID, sound: Bool) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = category
        content.threadIdentifier = "parking"
        content.userInfo = ["sessionID": sessionID.uuidString]
        if sound { content.sound = .default }
        content.interruptionLevel = .active
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    fileprivate func handle(actionIdentifier: String, userInfo: [AnyHashable: Any]) {
        guard let sid = (userInfo["sessionID"] as? String).flatMap(UUID.init(uuidString:)) else { return }
        if actionIdentifier.hasPrefix(Self.floorActionPrefix),
           let fid = UUID(uuidString: String(actionIdentifier.dropFirst(Self.floorActionPrefix.count))) {
            onConfirmFloor?(sid, fid)
        } else {
            onOpenSession?(sid)
        }
    }
}

extension NotificationManager: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        let info = response.notification.request.content.userInfo
        let sessionID = info["sessionID"] as? String
        Task { @MainActor in
            self.handle(actionIdentifier: action, userInfo: ["sessionID": sessionID as Any])
            completionHandler()
        }
    }
}
