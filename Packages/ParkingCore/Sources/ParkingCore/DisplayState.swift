import Foundation

/// What the widget and dashboard should show. Encodes the product rule that an
/// uncertain floor is never presented as confirmed.
public enum ParkingDisplayState: Hashable, Sendable {
    /// No session saved yet.
    case noParking
    /// Arrival detected, floor still being determined.
    case detecting(garageName: String, since: Date, sessionID: UUID)
    /// Floor known with high confidence (auto-detected or confirmed).
    case parked(ParkingSession)
    /// A best guess exists but must be confirmed.
    case uncertain(ParkingSession)
    /// The session is old or the car has left; shown as history.
    case lastKnown(ParkingSession)

    /// A detection is considered abandoned after this long without a result.
    public static let detectingTimeout: TimeInterval = 45 * 60

    public static func resolve(sessions: [ParkingSession], now: Date = Date(), staleAfterHours: Double = 16) -> ParkingDisplayState {
        guard let latest = sessions.max(by: { $0.timestamp < $1.timestamp }) else { return .noParking }
        let staleAfter = staleAfterHours * 3600

        switch latest.status {
        case .detecting:
            if now.timeIntervalSince(latest.detectionStartedAt) < detectingTimeout {
                return .detecting(garageName: latest.garageName, since: latest.detectionStartedAt, sessionID: latest.id)
            }
            return latest.hasFloor ? .uncertain(latest) : fallback(sessions: sessions, excluding: latest.id, now: now, staleAfterHours: staleAfterHours)
        case .uncertain:
            if latest.departedAt != nil || now.timeIntervalSince(latest.timestamp) > staleAfter {
                return latest.hasFloor ? .lastKnown(latest) : .noParking
            }
            return .uncertain(latest)
        case .detected, .confirmed:
            if latest.departedAt != nil || now.timeIntervalSince(latest.timestamp) > staleAfter {
                return .lastKnown(latest)
            }
            return .parked(latest)
        }
    }

    private static func fallback(sessions: [ParkingSession], excluding id: UUID, now: Date, staleAfterHours: Double) -> ParkingDisplayState {
        let rest = sessions.filter { $0.id != id && $0.status != .detecting }
        guard !rest.isEmpty else { return .noParking }
        let state = resolve(sessions: rest, now: now, staleAfterHours: staleAfterHours)
        if case .parked(let s) = state { return .lastKnown(s) }
        return state
    }

    public var session: ParkingSession? {
        switch self {
        case .noParking, .detecting: return nil
        case .parked(let s), .uncertain(let s), .lastKnown(let s): return s
        }
    }

    /// When the displayed state will change on its own (for widget timelines).
    public func nextTransition(staleAfterHours: Double = 16) -> Date? {
        switch self {
        case .noParking, .lastKnown: return nil
        case .detecting(_, let since, _): return since.addingTimeInterval(Self.detectingTimeout)
        case .parked(let s), .uncertain(let s): return s.timestamp.addingTimeInterval(staleAfterHours * 3600)
        }
    }

    /// Short status line used by widgets and notifications.
    public var headline: String {
        switch self {
        case .noParking: return "No parking location saved."
        case .detecting: return "Detecting parking floor…"
        case .parked(let s): return "Parked on \(s.floorName ?? "?")."
        case .uncertain: return "Floor uncertain — tap to confirm."
        case .lastKnown(let s): return "Last parked: \(s.floorName ?? "?")"
        }
    }
}

/// Snapshot of what the widget needs, read from the shared store.
public struct WidgetSnapshot: Hashable, Sendable {
    public var state: ParkingDisplayState
    public var recent: [ParkingSession]
    public var lastUpdated: Date?
    public var staleAfterHours: Double

    public init(database db: ParkingDatabase, now: Date = Date()) {
        state = ParkingDisplayState.resolve(sessions: db.sessions, now: now, staleAfterHours: db.settings.staleAfterHours)
        recent = Array(db.sessions.filter { $0.status != .detecting }.sorted { $0.timestamp > $1.timestamp }.prefix(4))
        lastUpdated = db.sessions.map(\.updatedAt).max()
        staleAfterHours = db.settings.staleAfterHours
    }
}

/// Floors offered for one-tap correction of a session: the engine's candidates
/// first, then the rest of the garage's floors in order.
public func correctionFloors(for session: ParkingSession, in garage: Garage?, limit: Int = 3) -> [FloorCandidate] {
    var result = session.candidates
    if let garage {
        for floor in garage.sortedFloors where !result.contains(where: { $0.floorID == floor.id }) {
            result.append(FloorCandidate(floorID: floor.id, floorName: floor.displayName, probability: 0))
        }
    }
    return Array(result.prefix(limit))
}
