import AppIntents
import ParkingCore
import SwiftUI
import WidgetKit

// MARK: - Timeline

struct ParkingTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> ParkingEntry {
        ParkingEntry(date: Date(), snapshot: WidgetPreviewData.parkedSnapshot, garage: WidgetPreviewData.garage)
    }

    func getSnapshot(in context: Context, completion: @escaping (ParkingEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
        } else {
            completion(entry(at: Date()))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ParkingEntry>) -> Void) {
        let now = Date()
        let db = AppConfig.store.load()
        let current = entry(at: now, db: db)
        var entries = [current]
        // Pre-compute the moment the state changes on its own (detecting times
        // out, parked becomes "last known"), so the widget is correct even if
        // the app never runs again.
        if let transition = current.snapshot.state.nextTransition(staleAfterHours: db.settings.staleAfterHours),
           transition > now {
            entries.append(entry(at: transition.addingTimeInterval(1), db: db))
        }
        // While detecting, ask to be refreshed soon; otherwise the app pushes
        // reloads whenever data changes.
        let policy: TimelineReloadPolicy
        if case .detecting = current.snapshot.state {
            policy = .after(now.addingTimeInterval(5 * 60))
        } else {
            policy = .atEnd
        }
        completion(Timeline(entries: entries, policy: policy))
    }

    private func entry(at date: Date, db: ParkingDatabase? = nil) -> ParkingEntry {
        let db = db ?? AppConfig.store.load()
        let snapshot = WidgetSnapshot(database: db, now: date)
        let garage = snapshot.state.session.flatMap { db.garage(id: $0.garageID) } ?? db.garages.first
        return ParkingEntry(date: date, snapshot: snapshot, garage: garage)
    }
}

// MARK: - Widget

struct ParkingFloorWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: AppConfig.widgetKind, provider: ParkingTimelineProvider()) { entry in
            ParkingWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetBackground() }
        }
        .configurationDisplayName("Parking Floor")
        .description("Where you parked, at a glance.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct ParkingWidgetBundle: WidgetBundle {
    var body: some Widget {
        ParkingFloorWidget()
    }
}

#Preview("Medium", as: .systemMedium) {
    ParkingFloorWidget()
} timeline: {
    ParkingEntry(date: .now, snapshot: WidgetPreviewData.parkedSnapshot, garage: WidgetPreviewData.garage)
    ParkingEntry(date: .now, snapshot: WidgetPreviewData.uncertainSnapshot, garage: WidgetPreviewData.garage)
    ParkingEntry(date: .now, snapshot: WidgetSnapshot(database: ParkingDatabase()), garage: nil)
}

#Preview("Small", as: .systemSmall) {
    ParkingFloorWidget()
} timeline: {
    ParkingEntry(date: .now, snapshot: WidgetPreviewData.parkedSnapshot, garage: WidgetPreviewData.garage)
}

#Preview("Large", as: .systemLarge) {
    ParkingFloorWidget()
} timeline: {
    ParkingEntry(date: .now, snapshot: WidgetPreviewData.uncertainSnapshot, garage: WidgetPreviewData.garage)
}
