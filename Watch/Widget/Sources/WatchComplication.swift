import ParkingCore
import SwiftUI
import WidgetKit

// Watch face complications and Smart Stack widget. They read the watch app's
// copy of the data (synced from the iPhone), so they work with the phone out
// of reach, and roll over to "last parked" on schedule like the iPhone widget.

struct WatchParkingProvider: TimelineProvider {
    func placeholder(in context: Context) -> ParkingEntry {
        ParkingEntry(date: Date(), snapshot: WatchPreviewData.parked, garage: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (ParkingEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(at: Date(), db: AppConfig.store.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ParkingEntry>) -> Void) {
        let now = Date()
        let db = AppConfig.store.load()
        let current = entry(at: now, db: db)
        var entries = [current]
        if let transition = current.snapshot.state.nextTransition(staleAfterHours: db.settings.staleAfterHours),
           transition > now {
            entries.append(entry(at: transition.addingTimeInterval(1), db: db))
        }
        // The watch app reloads timelines whenever the iPhone sends new data.
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private func entry(at date: Date, db: ParkingDatabase) -> ParkingEntry {
        let snapshot = WidgetSnapshot(database: db, now: date)
        let garage = snapshot.state.session.flatMap { db.garage(id: $0.garageID) } ?? db.garages.first
        return ParkingEntry(date: date, snapshot: snapshot, garage: garage)
    }
}

struct WatchParkingComplication: Widget {
    static let kind = "ParkingFloorComplication"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: WatchParkingProvider()) { entry in
            WatchComplicationView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Parking Floor")
        .description("The floor where you parked.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct WatchWidgetBundle: WidgetBundle {
    var body: some Widget {
        WatchParkingComplication()
    }
}

struct WatchComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ParkingEntry

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryCorner: corner
            case .accessoryRectangular: rectangular
            default: Text(inlineText)
            }
        }
        .widgetURL(entry.deepLink.url)
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: "car.fill").font(.system(size: 10)).widgetAccentable()
                Text(entry.floorText)
                    .font(.system(size: 20, weight: .heavy, design: .rounded))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
            }
            .padding(4)
        }
    }

    private var corner: some View {
        Text(entry.floorText)
            .font(.system(size: 22, weight: .heavy, design: .rounded))
            .minimumScaleFactor(0.5)
            .widgetCurvesContent()
            .widgetLabel {
                Text(entry.garageName ?? "Parking")
            }
    }

    private var rectangular: some View {
        HStack(spacing: 8) {
            Text(entry.floorText)
                .font(.system(size: 34, weight: .heavy, design: .rounded))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.caption).font(.system(size: 11, weight: .bold)).foregroundStyle(entry.accent).widgetAccentable()
                if let garage = entry.garageName { Text(garage).font(.caption2).lineLimit(1) }
                if let time = entry.timeText { Text(time).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inlineText: String {
        switch entry.snapshot.state {
        case .noParking: return "No parking saved"
        case .detecting: return "Detecting floor…"
        case .parked(let s): return "Parked · \(s.floorName ?? "?")"
        case .uncertain(let s): return "\(s.floorName ?? "?")? · confirm"
        case .lastKnown(let s): return "Last: \(s.floorName ?? "?")"
        }
    }
}

enum WatchPreviewData {
    static let parked: WidgetSnapshot = {
        var g = Garage(name: "Daily Garage", latitude: 0, longitude: 0)
        g.regenerateFloors(count: 5, belowEntrance: 0, scheme: .p)
        let floor = g.sortedFloors[2]
        let s = ParkingSession(garageID: g.id, garageName: g.name, floorID: floor.id, floorName: floor.displayName,
                               timestamp: Date().addingTimeInterval(-1800), confidence: 0.94, status: .detected)
        return WidgetSnapshot(database: ParkingDatabase(garages: [g], sessions: [s]))
    }()
}

#Preview("Rectangular", as: .accessoryRectangular) {
    WatchParkingComplication()
} timeline: {
    ParkingEntry(date: .now, snapshot: WatchPreviewData.parked, garage: nil)
}

#Preview("Circular", as: .accessoryCircular) {
    WatchParkingComplication()
} timeline: {
    ParkingEntry(date: .now, snapshot: WatchPreviewData.parked, garage: nil)
}
