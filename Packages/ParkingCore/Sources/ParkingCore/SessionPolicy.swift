import Foundation

/// Rules that prevent duplicate sessions and decide when to start detecting.
public enum SessionPolicy {
    /// Ignore a new arrival this soon after the last session at the same garage
    /// unless the car left in between (GPS bounce at the geofence edge).
    public static let duplicateWindow: TimeInterval = 20 * 60

    public enum ArrivalDecision: Equatable, Sendable {
        case start
        case ignoreDetectionInProgress
        case ignoreDuplicate
        case ignoreOnFoot
        case ignoreDisabled
    }

    /// - Parameters:
    ///   - recentlyDriving: whether motion/GPS data shows driving in the last few
    ///     minutes. `nil` when unknown (no motion permission), which is allowed.
    public static func arrivalDecision(
        garage: Garage,
        database db: ParkingDatabase,
        recentlyDriving: Bool?,
        now: Date = Date()
    ) -> ArrivalDecision {
        guard db.settings.automaticDetectionEnabled, garage.isAutoDetectionEnabled else { return .ignoreDisabled }
        if let active = db.activeDetection,
           now.timeIntervalSince(active.updatedAt) < ParkingDisplayState.detectingTimeout {
            return .ignoreDetectionInProgress
        }
        if recentlyDriving == false { return .ignoreOnFoot }
        if let last = db.sessions.filter({ $0.garageID == garage.id }).max(by: { $0.timestamp < $1.timestamp }),
           last.departedAt == nil,
           now.timeIntervalSince(last.detectionStartedAt) < duplicateWindow {
            return .ignoreDuplicate
        }
        return .start
    }

    /// Marks the latest open session at a garage as departed. Returns its id.
    @discardableResult
    public static func markDeparture(garageID: UUID, in db: inout ParkingDatabase, now: Date = Date()) -> UUID? {
        guard let i = db.sessions.indices
            .filter({ db.sessions[$0].garageID == garageID && db.sessions[$0].departedAt == nil })
            .max(by: { db.sessions[$0].timestamp < db.sessions[$1].timestamp }) else { return nil }
        // A departure within minutes of arrival without a floor: drive-through.
        if db.sessions[i].status == .detecting {
            let id = db.sessions[i].id
            db.sessions.remove(at: i)
            if db.activeDetection?.sessionID == id { db.activeDetection = nil }
            return nil
        }
        db.sessions[i].departedAt = now
        db.sessions[i].updatedAt = now
        return db.sessions[i].id
    }
}
