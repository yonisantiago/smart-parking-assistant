import Foundation
import ParkingCore
import WatchConnectivity

/// Keeps the Apple Watch app in sync over WatchConnectivity (no server, no
/// paid capability needed).
///
/// iPhone → watch: after every change, a trimmed copy of the database goes out
/// as the application context (latest state wins, delivered when the watch
/// app next runs). When the user has the complication on their watch face,
/// parked/uncertain changes also go as a complication transfer, which wakes
/// the watch app in the background so the face updates within seconds
/// (watchOS allows about 50 of these a day).
///
/// Watch → iPhone: `WatchCommand`s (confirm floor, save floor, car left),
/// applied to the real store here. A message wakes this app in the background
/// if needed.
@MainActor
final class WatchSyncManager: NSObject {
    /// Applies a command to the store and refreshes everything else (widgets,
    /// notifications, UI). Set by `AppServices`.
    var onCommand: ((WatchCommand) -> Void)?

    private let store: ParkingStore
    private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }
    private var lastSentState: String?
    private var pushTask: Task<Void, Never>?

    init(store: ParkingStore) {
        self.store = store
        super.init()
    }

    func activate() {
        guard let session, session.delegate == nil else { return }
        session.delegate = self
        session.activate()
    }

    var isWatchAppInstalled: Bool {
        guard let session, session.activationState == .activated else { return false }
        return session.isPaired && session.isWatchAppInstalled
    }

    /// Sends the current state to the watch. Cheap to call often: changes made
    /// in quick succession are coalesced.
    func push() {
        pushTask?.cancel()
        pushTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self.sendNow()
        }
    }

    private func sendNow() {
        guard let session, session.activationState == .activated,
              session.isPaired, session.isWatchAppInstalled else { return }
        let db = store.load()
        guard let data = WatchSync.encode(db) else { return }
        let payload: [String: Any] = [WatchSync.databaseKey: data]
        try? session.updateApplicationContext(payload)

        // Only spend complication budget when what the watch face shows changes.
        let state = ParkingDisplayState.resolve(sessions: db.sessions, staleAfterHours: db.settings.staleAfterHours)
        let key = Self.faceKey(state)
        if key != lastSentState, session.isComplicationEnabled, session.remainingComplicationUserInfoTransfers > 0 {
            session.transferCurrentComplicationUserInfo(payload)
        }
        lastSentState = key
    }

    /// What the complication shows, as a comparable string.
    private static func faceKey(_ state: ParkingDisplayState) -> String {
        switch state {
        case .noParking: return "none"
        case .detecting(_, _, let id): return "detecting-\(id)"
        case .parked(let s): return "parked-\(s.id)-\(s.floorID?.uuidString ?? "")-\(s.status.rawValue)"
        case .uncertain(let s): return "uncertain-\(s.id)-\(s.floorID?.uuidString ?? "")"
        case .lastKnown(let s): return "last-\(s.id)-\(s.floorID?.uuidString ?? "")"
        }
    }

    fileprivate func receive(_ data: Data) {
        guard let command = WatchCommand.decode(data) else { return }
        onCommand?(command)
        push()
    }
}

extension WatchSyncManager: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.push() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // The user switched to another watch: reactivate for the new one.
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.push() }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        let data = message[WatchSync.commandKey] as? Data
        Task { @MainActor in
            if let data { self.receive(data) }
            let reply = WatchSync.encode(self.store.load()).map { [WatchSync.databaseKey: $0] } ?? [:]
            replyHandler(reply)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let data = userInfo[WatchSync.commandKey] as? Data else { return }
        Task { @MainActor in self.receive(data) }
    }
}
