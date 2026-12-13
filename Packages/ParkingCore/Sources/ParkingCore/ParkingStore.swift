import Foundation

/// File-backed JSON store living in the App Group container, shared by the app,
/// the widget extension and App Intents (which may run in either process).
///
/// The data set is tiny (a few garages, a few hundred sessions), so a single
/// JSON document written atomically is simpler and more robust across processes
/// than a database. Writes are serialised in-process with a lock and across
/// processes with NSFileCoordinator (on Apple platforms).
public final class ParkingStore: @unchecked Sendable {
    public static let maxSessions = 500
    public static let fileName = "ParkingStore.json"

    public let fileURL: URL
    private let lock = NSLock()

    public init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent(Self.fileName)
    }

    /// Store in the App Group container. Falls back to the app's own Application
    /// Support directory if the App Group is not provisioned (the widget will then
    /// not see data, which `isUsingAppGroup` lets the UI report).
    public static func shared(appGroupIdentifier: String?) -> ParkingStore {
        #if canImport(Darwin)
        if let id = appGroupIdentifier, !id.isEmpty,
           let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) {
            return ParkingStore(directory: container.appendingPathComponent("Library/Application Support", isDirectory: true))
        }
        #endif
        let fallback = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let store = ParkingStore(directory: fallback)
        store.isUsingAppGroup = false
        return store
    }

    public private(set) var isUsingAppGroup = true

    // MARK: Reading

    public func load() -> ParkingDatabase {
        lock.lock()
        defer { lock.unlock() }
        return coordinatedRead()
    }

    // MARK: Writing

    /// Read-modify-write transaction. The closure sees the latest on-disk state.
    @discardableResult
    public func update<T>(_ body: (inout ParkingDatabase) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        var result: T?
        coordinatedWrite { db in
            result = body(&db)
        }
        // coordinatedWrite always runs the closure unless coordination itself
        // failed; in that case run against the plain file as a last resort.
        if let result { return result }
        var db = decode((try? Data(contentsOf: fileURL)) ?? Data())
        let value = body(&db)
        if let data = encode(db) { try? data.write(to: fileURL, options: [.atomic]) }
        return value
    }

    // MARK: Convenience

    public func upsert(session: ParkingSession) {
        update { db in db.upsert(session: session) }
    }

    public func upsert(garage: Garage) {
        update { db in
            if let i = db.garages.firstIndex(where: { $0.id == garage.id }) {
                db.garages[i] = garage
            } else {
                db.garages.append(garage)
            }
        }
    }

    // MARK: Private

    private func decode(_ data: Data) -> ParkingDatabase {
        guard !data.isEmpty else { return ParkingDatabase() }
        do {
            return try Self.decoder.decode(ParkingDatabase.self, from: data)
        } catch {
            // Keep a copy of an unreadable file rather than silently losing it.
            let backup = fileURL.deletingPathExtension().appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970)).json")
            try? data.write(to: backup)
            return ParkingDatabase()
        }
    }

    private func encode(_ db: ParkingDatabase) -> Data? {
        try? Self.encoder.encode(db)
    }

    private func coordinatedRead() -> ParkingDatabase {
        #if canImport(Darwin)
        var db = ParkingDatabase()
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: fileURL, options: [], error: &error) { url in
            db = decode((try? Data(contentsOf: url)) ?? Data())
        }
        return db
        #else
        return decode((try? Data(contentsOf: fileURL)) ?? Data())
        #endif
    }

    private func coordinatedWrite(_ body: (inout ParkingDatabase) -> Void) {
        func perform(_ url: URL) {
            var db = decode((try? Data(contentsOf: url)) ?? Data())
            body(&db)
            db.sessions.sort { $0.timestamp > $1.timestamp }
            if db.sessions.count > Self.maxSessions {
                db.sessions.removeLast(db.sessions.count - Self.maxSessions)
            }
            if let data = encode(db) {
                try? data.write(to: url, options: [.atomic])
            }
        }
        #if canImport(Darwin)
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: fileURL, options: [], error: &error) { url in
            perform(url)
        }
        #else
        perform(fileURL)
        #endif
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()
}

public extension ParkingDatabase {
    mutating func upsert(session: ParkingSession) {
        var session = session
        session.updatedAt = Date()
        if let i = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[i] = session
        } else {
            sessions.append(session)
        }
        sessions.sort { $0.timestamp > $1.timestamp }
    }

    /// Sets the floor of a session as confirmed by the user, and feeds the
    /// measurement back into the garage's floor model.
    @discardableResult
    mutating func confirm(sessionID: UUID, floorID: UUID, now: Date = Date()) -> ParkingSession? {
        guard let si = sessions.firstIndex(where: { $0.id == sessionID }),
              let gi = garages.firstIndex(where: { $0.id == sessions[si].garageID }),
              let floor = garages[gi].floor(id: floorID) else { return nil }
        var session = sessions[si]
        session.floorID = floor.id
        session.floorName = floor.displayName
        session.status = .confirmed
        if session.detectionMethod == .historyPrior && session.estimatedAltitude == nil {
            session.detectionMethod = .manual
        }
        session.updatedAt = now
        sessions[si] = session
        garages[gi] = FloorLearning.learn(from: session, in: garages[gi])
        // A confirmation ends any in-flight detection for that session.
        if activeDetection?.sessionID == sessionID { activeDetection = nil }
        return session
    }

    /// Creates a manually entered, confirmed session.
    @discardableResult
    mutating func addManualSession(garageID: UUID, floorID: UUID, at date: Date = Date(), spotNumber: String? = nil) -> ParkingSession? {
        guard let garage = garage(id: garageID), let floor = garage.floor(id: floorID) else { return nil }
        // A manual session replaces any open (detecting) session for this garage.
        if let open = sessions.first(where: { $0.garageID == garageID && $0.status == .detecting }) {
            sessions.removeAll { $0.id == open.id }
            if activeDetection?.sessionID == open.id { activeDetection = nil }
        }
        let session = ParkingSession(
            garageID: garageID,
            garageName: garage.name,
            floorID: floor.id,
            floorName: floor.displayName,
            timestamp: date,
            detectionStartedAt: date,
            latitude: garage.latitude,
            longitude: garage.longitude,
            confidence: 1,
            detectionMethod: .manual,
            status: .confirmed,
            spotNumber: spotNumber
        )
        upsert(session: session)
        return session
    }
}
