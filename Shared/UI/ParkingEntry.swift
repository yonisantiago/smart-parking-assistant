import ParkingCore
import SwiftUI
import WidgetKit

// What every widget and complication shows, derived from the shared store.
// Used by the iPhone widget, the in-app widget gallery and the Apple Watch
// app and complications.

struct ParkingEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let garage: Garage?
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
