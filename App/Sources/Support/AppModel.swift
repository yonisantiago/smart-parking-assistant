import Combine
import Foundation
import ParkingCore

/// UI state: a snapshot of the shared store plus navigation.
@MainActor
final class AppModel: ObservableObject {
    enum Tab: Hashable { case dashboard, history, garages, settings }

    @Published private(set) var db: ParkingDatabase
    @Published var selectedTab: Tab = .dashboard
    /// Session to show in a detail sheet (deep link / notification).
    @Published var presentedSessionID: UUID?
    @Published var showOnboarding = false

    private let store: ParkingStore
    private var observer: NSObjectProtocol?

    init(store: ParkingStore) {
        self.store = store
        self.db = store.load()
        showOnboarding = !db.settings.hasCompletedOnboarding
        observer = NotificationCenter.default.addObserver(forName: AppConfig.storeDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
    }

    var displayState: ParkingDisplayState {
        ParkingDisplayState.resolve(sessions: db.sessions, staleAfterHours: db.settings.staleAfterHours)
    }

    var settings: AppSettings { db.settings }
    var garages: [Garage] { db.garages }

    func garage(for session: ParkingSession) -> Garage? { db.garage(id: session.garageID) }

    func reload() {
        db = store.load()
    }

    func updateSettings(_ change: @escaping (inout AppSettings) -> Void) {
        store.update { db in change(&db.settings) }
        reload()
        AppServices.shared.garages.syncGeofences()
        AppServices.shared.widgets.reload()
    }

    func completeOnboarding() {
        updateSettings { $0.hasCompletedOnboarding = true }
        showOnboarding = false
    }

    func open(_ link: DeepLink) {
        reload()
        switch link {
        case .dashboard: selectedTab = .dashboard
        case .garages: selectedTab = .garages
        case .settings: selectedTab = .settings
        case .session(let id), .confirm(let id):
            selectedTab = .dashboard
            presentedSessionID = id
        }
    }

    func open(url: URL) {
        if let link = DeepLink(url: url) { open(link) }
    }
}
