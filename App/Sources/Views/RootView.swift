import ParkingCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @State private var demoGarage: Garage?
    @State private var demoCalibration: Garage?
    @State private var demoWidgetPage: IdentifiedInt?

    var body: some View {
        TabView(selection: $model.selectedTab) {
            DashboardView()
                .tabItem { Label("Parked", systemImage: "car.fill") }
                .tag(AppModel.Tab.dashboard)
            HistoryView()
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
                .tag(AppModel.Tab.history)
            GaragesView()
                .tabItem { Label("Garages", systemImage: "building.2.fill") }
                .tag(AppModel.Tab.garages)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(AppModel.Tab.settings)
        }
        .sheet(item: Binding(
            get: { model.presentedSessionID.map(IdentifiedUUID.init) },
            set: { model.presentedSessionID = $0?.id }
        )) { item in
            NavigationStack {
                SessionDetailView(sessionID: item.id)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { model.presentedSessionID = nil }
                        }
                    }
            }
        }
        .fullScreenCover(isPresented: $model.showOnboarding) {
            OnboardingView()
        }
        // Design-screenshot mode only (see DemoData).
        .sheet(item: $demoGarage) { garage in
            NavigationStack { GarageEditorView(garage: garage, isNew: false) }
        }
        .sheet(item: $demoCalibration) { garage in
            NavigationStack { CalibrationView(garage: garage) }
        }
        .fullScreenCover(item: $demoWidgetPage) { page in
            WidgetGalleryView(page: page.id)
        }
        .task { applyDemoScreen() }
    }

    private func applyDemoScreen() {
        guard AppConfig.isDemoMode, let screen = DemoData.screen else { return }
        switch screen {
        case "history": model.selectedTab = .history
        case "garages": model.selectedTab = .garages
        case "settings": model.selectedTab = .settings
        case "detail": model.presentedSessionID = model.db.latestSession?.id
        case "garage": demoGarage = model.garages.first
        case "calibration":
            if let g = model.garages.first {
                AppServices.shared.calibration.loadDemoRun(garage: g)
                demoCalibration = g
            }
        case "widgets1": demoWidgetPage = IdentifiedInt(id: 1)
        case "widgets2": demoWidgetPage = IdentifiedInt(id: 2)
        default: break
        }
    }
}

struct IdentifiedUUID: Identifiable, Hashable {
    let id: UUID
}

struct IdentifiedInt: Identifiable, Hashable {
    let id: Int
}
