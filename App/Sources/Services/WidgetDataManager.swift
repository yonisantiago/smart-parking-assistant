import Foundation
import ParkingCore
import WidgetKit

/// Keeps the Home Screen widget in sync. The data itself lives in the App
/// Group store; this only asks WidgetKit to rebuild timelines. WidgetKit
/// decides when that actually happens (usually within seconds when the app is
/// active, but it is budgeted and never guaranteed).
@MainActor
final class WidgetDataManager {
    private(set) var lastReload: Date?

    func reload() {
        WidgetCenter.shared.reloadAllTimelines()
        lastReload = Date()
    }

    func installedWidgetCount() async -> Int {
        await withCheckedContinuation { continuation in
            WidgetCenter.shared.getCurrentConfigurations { result in
                continuation.resume(returning: (try? result.get())?.count ?? 0)
            }
        }
    }
}
