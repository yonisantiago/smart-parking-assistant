import AppIntents
import Foundation
import ParkingCore
import WidgetKit

/// Confirms (or corrects) the floor of a parking session. Used by the
/// interactive widget buttons; runs in whichever process hosts the intent.
struct ConfirmFloorIntent: AppIntent {
    static var title: LocalizedStringResource = "Confirm Parking Floor"
    static var description = IntentDescription("Confirms the floor where the car is parked.")
    static var isDiscoverable: Bool = false

    @Parameter(title: "Session ID")
    var sessionID: String

    @Parameter(title: "Floor ID")
    var floorID: String

    init() {}

    init(sessionID: UUID, floorID: UUID) {
        self.sessionID = sessionID.uuidString
        self.floorID = floorID.uuidString
    }

    func perform() async throws -> some IntentResult {
        guard let session = UUID(uuidString: sessionID), let floor = UUID(uuidString: floorID) else {
            return .result()
        }
        AppConfig.store.update { db in db.confirm(sessionID: session, floorID: floor) }
        WidgetCenter.shared.reloadAllTimelines()
        NotificationCenter.default.post(name: AppConfig.storeDidChange, object: nil)
        return .result()
    }
}

/// "Where did I park?" for Siri, Shortcuts and Spotlight.
struct WhereDidIParkIntent: AppIntent {
    static var title: LocalizedStringResource = "Where Did I Park?"
    static var description = IntentDescription("Tells you the floor where your car is parked.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let db = AppConfig.store.load()
        let state = ParkingDisplayState.resolve(sessions: db.sessions, staleAfterHours: db.settings.staleAfterHours)
        let answer: String
        switch state {
        case .noParking:
            answer = "No parking location saved."
        case .detecting(let garage, _, _):
            answer = "Still detecting your floor at \(garage)."
        case .parked(let s):
            answer = "You parked on \(s.floorName ?? "an unknown floor") at \(s.garageName), \(Self.time(s.timestamp))."
        case .uncertain(let s):
            answer = "Probably \(s.floorName ?? "unknown") at \(s.garageName), but the floor is not confirmed."
        case .lastKnown(let s):
            answer = "Last parked on \(s.floorName ?? "an unknown floor") at \(s.garageName), \(Self.time(s.timestamp))."
        }
        return .result(dialog: IntentDialog(stringLiteral: answer))
    }

    private static func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.doesRelativeDateFormatting = true
        f.dateStyle = .short
        f.timeStyle = .short
        return f.string(from: date)
    }
}
