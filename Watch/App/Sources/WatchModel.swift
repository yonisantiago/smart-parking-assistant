import Foundation
import ParkingCore
import WatchConnectivity
import WidgetKit

/// The watch's copy of the parking data, kept in its own App Group store so
/// the complications can read it, and synced with the iPhone over
/// WatchConnectivity. Detection runs only on the iPhone; the watch shows the
/// result and lets the user confirm or correct it.
@MainActor
final class WatchModel: NSObject, ObservableObject {
    static let shared = WatchModel()

    @Published private(set) var db: ParkingDatabase
    /// Session whose floor picker is open (from a notification or a button).
    @Published var pickerSessionID: UUID?
    @Published private(set) var isPhoneReachable = false

    private let store = AppConfig.store
    private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }

    override init() {
        db = AppConfig.store.load()
        super.init()
    }

    func activate() {
        guard let session, session.delegate == nil else { return }
        session.delegate = self
        session.activate()
    }

    var hasContentPending: Bool { session?.hasContentPending ?? false }

    var state: ParkingDisplayState {
        ParkingDisplayState.resolve(sessions: db.sessions, staleAfterHours: db.settings.staleAfterHours)
    }

    var entry: ParkingEntry {
        let snapshot = WidgetSnapshot(database: db)
        let garage = snapshot.state.session.flatMap { db.garage(id: $0.garageID) } ?? db.garages.first
        return ParkingEntry(date: Date(), snapshot: snapshot, garage: garage)
    }

    func garage(for session: ParkingSession) -> Garage? { db.garage(id: session.garageID) }

    // MARK: Actions (applied here at once, then sent to the iPhone)

    func confirm(sessionID: UUID, floorID: UUID) {
        perform(.confirm(sessionID: sessionID, floorID: floorID))
    }

    func saveFloor(garageID: UUID, floorID: UUID) {
        perform(.manual(sessionID: UUID(), garageID: garageID, floorID: floorID, at: Date()))
    }

    func markLeft(sessionID: UUID) {
        perform(.markLeft(sessionID: sessionID))
    }

    /// Asks the iPhone for its latest data (when the app opens).
    func refreshFromPhone() {
        guard let session, session.activationState == .activated, session.isReachable else { return }
        session.sendMessage([:], replyHandler: { reply in
            let data = reply[WatchSync.databaseKey] as? Data
            Task { @MainActor in if let data { self.receive(data) } }
        }, errorHandler: nil)
    }

    private func perform(_ command: WatchCommand) {
        store.update { db in db.apply(command) }
        reloadLocal()
        send(command)
    }

    /// Sends a command to the iPhone: as a message when the phone is reachable
    /// (it applies it right away, even in the background), otherwise queued for
    /// guaranteed delivery when it is. Commands are idempotent, so a message
    /// that fails after arriving can safely be queued again.
    private func send(_ command: WatchCommand) {
        guard let session, session.activationState == .activated, let data = command.encoded() else { return }
        let payload: [String: Any] = [WatchSync.commandKey: data]
        if session.isReachable {
            session.sendMessage(payload, replyHandler: { reply in
                let db = reply[WatchSync.databaseKey] as? Data
                Task { @MainActor in if let db { self.receive(db) } }
            }, errorHandler: { _ in
                session.transferUserInfo(payload)
            })
        } else {
            session.transferUserInfo(payload)
        }
    }

    // MARK: From the iPhone

    fileprivate func receive(_ data: Data) {
        guard let phone = WatchSync.decodeDatabase(data) else { return }
        store.update { db in db = WatchSync.merge(phone: phone, into: db) }
        reloadLocal()
    }

    private func reloadLocal() {
        db = store.load()
        WidgetCenter.shared.reloadAllTimelines()
    }

    fileprivate func updateReachability() {
        isPhoneReachable = session?.isReachable ?? false
    }
}

extension WatchModel: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext[WatchSync.databaseKey] as? Data
        Task { @MainActor in
            self.updateReachability()
            if let context { self.receive(context) }
            self.refreshFromPhone()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.updateReachability() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext[WatchSync.databaseKey] as? Data else { return }
        Task { @MainActor in self.receive(data) }
    }

    /// Complication transfers from the iPhone arrive here.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let data = userInfo[WatchSync.databaseKey] as? Data else { return }
        Task { @MainActor in self.receive(data) }
    }
}
