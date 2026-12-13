import AppIntents
import ParkingCore
import SwiftUI
import WidgetKit

// MARK: - Timeline

struct ParkingEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let garage: Garage?
}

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

struct WidgetBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if scheme == .dark {
            LinearGradient(colors: [Color(white: 0.13), Color(white: 0.05)], startPoint: .top, endPoint: .bottom)
        } else {
            LinearGradient(colors: [Color(white: 0.99), Color(white: 0.93)], startPoint: .top, endPoint: .bottom)
        }
    }
}

// MARK: - Views

struct ParkingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ParkingEntry

    var body: some View {
        Group {
            switch family {
            case .systemSmall: SmallParkingView(entry: entry)
            case .systemMedium: MediumParkingView(entry: entry)
            case .systemLarge: LargeParkingView(entry: entry)
            case .accessoryCircular: CircularParkingView(entry: entry)
            case .accessoryRectangular: RectangularParkingView(entry: entry)
            case .accessoryInline: Text(inlineText)
            default: MediumParkingView(entry: entry)
            }
        }
        .widgetURL(entry.deepLink.url)
    }

    private var inlineText: String {
        switch entry.snapshot.state {
        case .noParking: return "No parking saved"
        case .detecting: return "Detecting floor…"
        case .parked(let s): return "Parked · \(s.floorName ?? "?") · \(Formatters.time.string(from: s.timestamp))"
        case .uncertain(let s): return "\(s.floorName ?? "?")? · tap to confirm"
        case .lastKnown(let s): return "Last: \(s.floorName ?? "?") · \(Formatters.time.string(from: s.timestamp))"
        }
    }
}

extension ParkingEntry {
    var deepLink: DeepLink {
        switch snapshot.state {
        case .noParking: return .dashboard
        case .detecting(_, _, let id): return .session(id)
        case .uncertain(let s): return .confirm(s.id)
        case .parked(let s), .lastKnown(let s): return .session(s.id)
        }
    }

    /// Content shared by all sizes.
    var caption: String {
        switch snapshot.state {
        case .noParking: return "NOT PARKED"
        case .detecting: return "DETECTING"
        case .parked: return "PARKED"
        case .uncertain: return "CONFIRM FLOOR"
        case .lastKnown: return "LAST PARKED"
        }
    }

    var floorText: String {
        switch snapshot.state {
        case .noParking: return "—"
        case .detecting: return "…"
        case .parked(let s), .lastKnown(let s): return s.floorName ?? "?"
        case .uncertain(let s): return (s.floorName ?? "?") + "?"
        }
    }

    var isDimmed: Bool {
        switch snapshot.state {
        case .parked: return false
        default: return true
        }
    }

    var garageName: String? {
        switch snapshot.state {
        case .noParking: return nil
        case .detecting(let name, _, _): return name
        case .parked(let s), .uncertain(let s), .lastKnown(let s): return s.garageName
        }
    }

    var timeText: String? {
        switch snapshot.state {
        case .noParking: return nil
        case .detecting(_, let since, _): return "Since \(Formatters.time.string(from: since))"
        case .parked(let s), .uncertain(let s), .lastKnown(let s): return Formatters.dayAndTime(s.timestamp, now: date)
        }
    }

    var accent: Color {
        switch snapshot.state {
        case .parked(let s): return Theme.color(for: s.status)
        case .uncertain: return Theme.warning
        default: return .secondary
        }
    }

    var correctionOptions: [FloorCandidate] {
        guard case .uncertain(let s) = snapshot.state else { return [] }
        return correctionFloors(for: s, in: garage, limit: 3)
    }
}

struct CaptionText: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .tracking(1.5)
            .foregroundStyle(color)
    }
}

struct SmallParkingView: View {
    let entry: ParkingEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            CaptionText(text: entry.caption, color: entry.accent)
            Spacer(minLength: 0)
            FloorGlyph(text: entry.floorText, size: 58, dimmed: entry.isDimmed)
            Spacer(minLength: 0)
            if let garage = entry.garageName {
                Text(garage).font(.caption.weight(.semibold)).lineLimit(1)
            }
            if let time = entry.timeText {
                Text(time).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            } else {
                Text("No parking location saved.").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

struct MediumParkingView: View {
    let entry: ParkingEntry

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                CaptionText(text: entry.caption, color: entry.accent)
                Spacer(minLength: 0)
                FloorGlyph(text: entry.floorText, size: 76, dimmed: entry.isDimmed)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 6) {
                if let garage = entry.garageName {
                    Text(garage).font(.headline).lineLimit(1)
                }
                if let time = entry.timeText {
                    Text(time).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                detail
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var detail: some View {
        switch entry.snapshot.state {
        case .noParking:
            Text("No parking location saved.").font(.footnote).foregroundStyle(.secondary)
        case .detecting:
            Label("Detecting parking floor…", systemImage: "dot.radiowaves.left.and.right")
                .font(.footnote).foregroundStyle(.secondary)
        case .parked(let s):
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Image(systemName: Theme.symbol(for: s.status))
                Text(s.status == .confirmed ? "Confirmed" : "\(Formatters.percent(s.confidence)) confident")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.color(for: s.status))
            if let spot = s.spotNumber {
                Text("Spot \(spot)").font(.caption).foregroundStyle(.secondary)
            }
        case .uncertain:
            Spacer(minLength: 0)
            Text("Floor uncertain — tap to confirm.").font(.caption2).foregroundStyle(Theme.warning)
            CorrectionButtons(entry: entry)
        case .lastKnown(let s):
            Spacer(minLength: 0)
            Text(s.departedAt != nil ? "You have left the garage." : "Last parked: \(s.floorName ?? "?") · \(Formatters.time.string(from: s.timestamp))")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Interactive buttons (iOS 17+) that confirm the floor without opening the app.
struct CorrectionButtons: View {
    let entry: ParkingEntry

    var body: some View {
        if case .uncertain(let s) = entry.snapshot.state {
            HStack(spacing: 6) {
                ForEach(entry.correctionOptions, id: \.floorID) { option in
                    Button(intent: ConfirmFloorIntent(sessionID: s.id, floorID: option.floorID)) {
                        Text(option.floorName)
                            .font(.system(.caption, design: .rounded).weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, minHeight: 26)
                    }
                    .buttonStyle(.bordered)
                    .tint(option.floorID == s.floorID ? Theme.accent : .gray)
                }
            }
        }
    }
}

struct LargeParkingView: View {
    let entry: ParkingEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    CaptionText(text: entry.caption, color: entry.accent)
                    FloorGlyph(text: entry.floorText, size: 84, dimmed: entry.isDimmed)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    if let garage = entry.garageName { Text(garage).font(.headline).lineLimit(1) }
                    if let time = entry.timeText { Text(time).font(.subheadline).foregroundStyle(.secondary) }
                    if let s = entry.snapshot.state.session {
                        Text(Theme.label(for: s.status)).font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.color(for: s.status))
                        Text("Confidence \(Formatters.percent(s.confidence))").font(.caption).foregroundStyle(.secondary)
                        if let spot = s.spotNumber { Text("Spot \(spot)").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }

            Text(entry.snapshot.state.headline)
                .font(.footnote)
                .foregroundStyle(entry.accent)

            if case .uncertain = entry.snapshot.state {
                CorrectionButtons(entry: entry)
            }

            if let s = entry.snapshot.state.session, let lat = s.latitude, let lon = s.longitude {
                Label(String(format: "%.5f, %.5f", lat, lon), systemImage: "location")
                    .font(.caption2).foregroundStyle(.secondary)
            }

            Divider()
            Text("RECENT").font(.system(size: 10, weight: .bold, design: .rounded)).tracking(1.5).foregroundStyle(.secondary)
            ForEach(entry.snapshot.recent.prefix(4), id: \.id) { session in
                HStack {
                    Text(session.floorName ?? "?").font(.system(.subheadline, design: .rounded).weight(.bold))
                        .frame(width: 44, alignment: .leading)
                    Text(session.garageName).font(.caption).lineLimit(1)
                    Spacer()
                    Text(Formatters.dayAndTime(session.timestamp, now: entry.date)).font(.caption).foregroundStyle(.secondary)
                    Image(systemName: Theme.symbol(for: session.status)).font(.caption2)
                        .foregroundStyle(Theme.color(for: session.status))
                }
            }
            if entry.snapshot.recent.isEmpty {
                Text("No parking history yet.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let updated = entry.snapshot.lastUpdated {
                Text("Updated \(Formatters.dayAndTime(updated, now: entry.date))").font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }
}

struct CircularParkingView: View {
    let entry: ParkingEntry

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: "car.fill").font(.system(size: 10))
                Text(entry.floorText)
                    .font(.system(size: 20, weight: .heavy, design: .rounded))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
            }
            .padding(4)
        }
    }
}

struct RectangularParkingView: View {
    let entry: ParkingEntry

    var body: some View {
        HStack(spacing: 8) {
            Text(entry.floorText)
                .font(.system(size: 30, weight: .heavy, design: .rounded))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.caption).font(.system(size: 10, weight: .bold)).widgetAccentable()
                if let garage = entry.garageName { Text(garage).font(.caption2).lineLimit(1) }
                if let time = entry.timeText { Text(time).font(.caption2).lineLimit(1) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Previews

enum WidgetPreviewData {
    static let garage: Garage = {
        var g = Garage(name: "Daily Garage", latitude: 0, longitude: 0)
        g.regenerateFloors(count: 5, belowEntrance: 0, scheme: .p)
        return g
    }()

    static var parkedSession: ParkingSession {
        let floor = garage.sortedFloors[2]
        return ParkingSession(garageID: garage.id, garageName: garage.name, floorID: floor.id, floorName: floor.displayName,
                              timestamp: Date().addingTimeInterval(-1800), confidence: 0.94, status: .detected)
    }

    static var parkedSnapshot: WidgetSnapshot {
        WidgetSnapshot(database: ParkingDatabase(garages: [garage], sessions: [parkedSession]))
    }

    static var uncertainSnapshot: WidgetSnapshot {
        var s = parkedSession
        s.status = .uncertain
        s.confidence = 0.55
        s.candidates = garage.sortedFloors[1...3].map { FloorCandidate(floorID: $0.id, floorName: $0.displayName, probability: 0.3) }
        return WidgetSnapshot(database: ParkingDatabase(garages: [garage], sessions: [s]))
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
