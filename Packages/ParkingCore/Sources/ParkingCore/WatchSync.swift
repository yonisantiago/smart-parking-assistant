import Foundation

/// What the iPhone and the Apple Watch app exchange over WatchConnectivity.
///
/// The phone sends a trimmed copy of its database (recent sessions and the
/// garages' floor lists, without calibration data), which the watch keeps in its
/// own store so its app and complications can resolve the same
/// `ParkingDisplayState` as the phone, even when the phone is out of reach.
/// The watch sends back small commands (confirm a floor, save a floor by hand,
/// mark the car as gone), which the phone applies to the real database.
public enum WatchSync {
    /// Key of the encoded database in application contexts and user info.
    public static let databaseKey = "db"
    /// Key of an encoded `WatchCommand` in messages and user info.
    public static let commandKey = "command"
    /// Sessions sent to the watch (newest first). Enough for the current state
    /// and a short history list.
    public static let sessionLimit = 6

    /// The part of the database the watch needs. Calibration samples and
    /// profiles are dropped so the payload stays a few KB (WatchConnectivity
    /// contexts are small and complication transfers are budgeted).
    public static func watchDatabase(from db: ParkingDatabase) -> ParkingDatabase {
        var garages = db.garages
        for g in garages.indices {
            garages[g].calibrationProfiles = []
            for f in garages[g].floors.indices {
                garages[g].floors[f].calibrationSamples = []
            }
        }
        let sessions = Array(db.sessions.sorted { $0.timestamp > $1.timestamp }.prefix(sessionLimit))
        return ParkingDatabase(schemaVersion: db.schemaVersion, garages: garages, sessions: sessions,
                               activeDetection: nil, settings: db.settings)
    }

    public static func encode(_ db: ParkingDatabase) -> Data? {
        try? ParkingStore.encoder.encode(watchDatabase(from: db))
    }

    public static func decodeDatabase(_ data: Data) -> ParkingDatabase? {
        try? ParkingStore.decoder.decode(ParkingDatabase.self, from: data)
    }

    /// Replaces the watch's copy with the phone's, keeping any change the watch
    /// made that the phone has not seen yet (newer `updatedAt`), so a floor
    /// confirmed on the wrist doesn't flip back while the command is in flight.
    public static func merge(phone: ParkingDatabase, into local: ParkingDatabase) -> ParkingDatabase {
        var result = phone
        for mine in local.sessions {
            if let i = result.sessions.firstIndex(where: { $0.id == mine.id }) {
                if mine.updatedAt > result.sessions[i].updatedAt { result.sessions[i] = mine }
            } else if let newest = result.sessions.first?.timestamp, mine.timestamp > newest,
                      mine.detectionMethod == .manual {
                // Saved on the watch while the phone was away.
                result.sessions.insert(mine, at: 0)
            }
        }
        result.sessions.sort { $0.timestamp > $1.timestamp }
        return result
    }
}

/// A change made on the watch, applied by the phone.
public enum WatchCommand: Codable, Hashable, Sendable {
    /// The user confirmed or corrected the floor of a session.
    case confirm(sessionID: UUID, floorID: UUID)
    /// The user saved a floor by hand (no session detected). `sessionID` lets
    /// the phone keep the same id as the watch's optimistic copy.
    case manual(sessionID: UUID, garageID: UUID, floorID: UUID, at: Date)
    /// The car has left.
    case markLeft(sessionID: UUID)

    public func encoded() -> Data? { try? ParkingStore.encoder.encode(self) }

    public static func decode(_ data: Data) -> WatchCommand? {
        try? ParkingStore.decoder.decode(WatchCommand.self, from: data)
    }
}

public extension ParkingDatabase {
    /// Applies a watch command. Returns the affected session, or nil if the
    /// command no longer applies (for example the session was deleted).
    @discardableResult
    mutating func apply(_ command: WatchCommand, now: Date = Date()) -> ParkingSession? {
        switch command {
        case .confirm(let sid, let fid):
            return confirm(sessionID: sid, floorID: fid, now: now)
        case .manual(let sid, let gid, let fid, let date):
            if let existing = session(id: sid) { return existing } // already applied
            guard var created = addManualSession(garageID: gid, floorID: fid, at: date) else { return nil }
            sessions.removeAll { $0.id == created.id }
            created.id = sid
            upsert(session: created)
            return created
        case .markLeft(let sid):
            guard var s = session(id: sid) else { return nil }
            if s.departedAt == nil { s.departedAt = now }
            upsert(session: s)
            return s
        }
    }
}
