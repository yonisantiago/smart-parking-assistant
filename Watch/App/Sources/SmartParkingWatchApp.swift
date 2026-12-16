import ParkingCore
import SwiftUI
import UserNotifications
import WatchKit

@main
struct SmartParkingWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate
    @StateObject private var model = WatchModel.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(model)
                .onOpenURL { url in
                    // Tapping a complication.
                    if case .confirm(let id) = DeepLink(url: url) { model.pickerSessionID = id }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.refreshFromPhone() }
        }
    }
}

/// Set up before any event is delivered, including background launches for
/// complication updates and notification actions.
final class WatchAppDelegate: NSObject, WKApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching() {
        UNUserNotificationCenter.current().delegate = self
        Task { @MainActor in WatchModel.shared.activate() }
    }

    /// The iPhone wakes the watch app this way when it sends a complication
    /// update. Keep the task open until WatchConnectivity has delivered it.
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            if let connectivity = task as? WKWatchConnectivityRefreshBackgroundTask {
                Task { @MainActor in
                    WatchModel.shared.activate()
                    for _ in 0..<20 where WatchModel.shared.hasContentPending {
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                    connectivity.setTaskCompletedWithSnapshot(false)
                }
            } else {
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }

    // MARK: Notifications
    //
    // Parking notifications are posted by the iPhone app and forwarded here
    // when the phone is locked. Their "Parked on P3" buttons are background
    // actions, which watchOS runs on the iPhone, so they work without this
    // app. "Other floor…", "Change floor" and a tap on the notification open
    // this app instead: show the floor picker for that session.

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let action = response.actionIdentifier
        let sessionID = (info["sessionID"] as? String).flatMap(UUID.init(uuidString:))
        Task { @MainActor in
            let model = WatchModel.shared
            if let sessionID {
                let prefix = "FLOOR:"
                if action.hasPrefix(prefix), let floorID = UUID(uuidString: String(action.dropFirst(prefix.count))) {
                    model.confirm(sessionID: sessionID, floorID: floorID)
                } else if action != UNNotificationDismissActionIdentifier {
                    model.refreshFromPhone()
                    model.pickerSessionID = sessionID
                }
            }
            completionHandler()
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
}
