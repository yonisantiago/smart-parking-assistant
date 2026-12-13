import SwiftUI
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Build every manager now. When iOS relaunches the app in the background
        // for a region event (launchOptions contains .location), the location
        // manager delegate must exist before this method returns.
        MainActor.assumeIsolated {
            let services = AppServices.shared
            services.registerBackgroundTasks()
            services.start()
            services.scheduleRefresh()
        }
        return true
    }
}

@main
struct SmartParkingApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(AppServices.shared.model)
                .environmentObject(AppServices.shared.detection)
                .environmentObject(AppServices.shared.location)
                .environmentObject(AppServices.shared.motion)
                .environmentObject(AppServices.shared.notifications)
                .environmentObject(AppServices.shared.calibration)
                .environmentObject(AppServices.shared.barometer)
                .tint(Theme.accent)
                .onOpenURL { AppServices.shared.model.open(url: $0) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { AppServices.shared.start() }
            if phase == .background { AppServices.shared.scheduleRefresh() }
        }
    }
}
