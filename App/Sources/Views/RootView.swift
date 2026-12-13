import ParkingCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel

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
    }
}

struct IdentifiedUUID: Identifiable, Hashable {
    let id: UUID
}
