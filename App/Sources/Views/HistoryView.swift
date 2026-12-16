import MapKit
import ParkingCore
import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var model: AppModel

    struct DayGroup: Identifiable {
        var day: Date
        var sessions: [ParkingSession]
        var id: Date { day }
    }

    private var groups: [DayGroup] {
        let cal = Calendar.current
        let sessions = model.db.sessions.filter { $0.status != .detecting }
        let grouped = Dictionary(grouping: sessions) { cal.startOfDay(for: $0.timestamp) }
        return grouped.keys.sorted(by: >).map { day in
            DayGroup(day: day, sessions: (grouped[day] ?? []).sorted { $0.timestamp > $1.timestamp })
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(groups) { group in
                    Section(Formatters.day(group.day)) {
                        ForEach(group.sessions) { session in
                            NavigationLink { SessionDetailView(sessionID: session.id) } label: {
                                SessionRow(session: session)
                            }
                        }
                        .onDelete { offsets in
                            for i in offsets { AppServices.shared.sessions.delete(sessionID: group.sessions[i].id) }
                        }
                    }
                }
            }
            .overlay {
                if groups.isEmpty {
                    ContentUnavailableView("No parking history", systemImage: "clock",
                                           description: Text("Parking sessions appear here automatically."))
                }
            }
            .navigationTitle("History")
        }
    }
}

struct SessionRow: View {
    var session: ParkingSession

    var body: some View {
        HStack(spacing: 14) {
            Text(session.floorName ?? "?")
                .font(Theme.floorFont(size: 26))
                .frame(width: 64, height: 52)
                .background(Theme.color(for: session.status).opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(session.garageName).font(.headline)
                Text(Formatters.time.string(from: session.timestamp) + " · " + Formatters.percent(session.confidence))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: Theme.symbol(for: session.status))
                .foregroundStyle(Theme.color(for: session.status))
                .accessibilityLabel(Theme.label(for: session.status))
        }
        .padding(.vertical, 2)
    }
}

struct SessionDetailView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let sessionID: UUID
    @State private var spot = ""
    @State private var confirmDelete = false

    private var session: ParkingSession? { model.db.session(id: sessionID) }

    var body: some View {
        Group {
            if let session {
                content(session)
            } else {
                ContentUnavailableView("Session not found", systemImage: "questionmark")
            }
        }
        .navigationTitle("Parking details")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func content(_ session: ParkingSession) -> some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    FloorGlyph(text: session.floorName ?? "?", size: 88, dimmed: session.status == .uncertain)
                    StatusPill(status: session.status)
                    Text(session.garageName).font(.headline)
                    Text(Formatters.dayAndTime(session.timestamp)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            Section("Floor") {
                QuickCorrectionView(session: session)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            Section("Spot") {
                TextField("Spot number (optional)", text: $spot)
                    .onAppear { spot = session.spotNumber ?? "" }
                    .onSubmit { AppServices.shared.sessions.setSpotNumber(spot, sessionID: session.id) }
                    .submitLabel(.done)
            }

            Section("Detection") {
                LabeledContent("Confidence", value: Formatters.percent(session.confidence))
                LabeledContent("Method", value: session.detectionMethod.label)
                LabeledContent("Height vs entrance", value: Formatters.metres(session.estimatedAltitude))
                if let sigma = session.altitudeSigma {
                    LabeledContent("Uncertainty", value: String(format: "± %.1f m", sigma))
                }
                if let p = session.pressure {
                    LabeledContent("Pressure", value: String(format: "%.2f hPa", p * 10))
                }
                if !session.candidates.isEmpty {
                    LabeledContent("Alternatives", value: session.candidates
                        .map { "\($0.floorName) \(Formatters.percent($0.probability))" }
                        .joined(separator: ", "))
                }
                if let departed = session.departedAt {
                    LabeledContent("Left", value: Formatters.dayAndTime(departed))
                }
            }

            TraceSection(session: session, garage: model.garage(for: session))

            if let lat = session.latitude, let lon = session.longitude {
                Section("Location") {
                    let coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
                    Map(initialPosition: .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 300, longitudinalMeters: 300))) {
                        Marker(session.floorName ?? "Car", systemImage: "car.fill", coordinate: coordinate)
                    }
                    .frame(height: 180)
                    .listRowInsets(EdgeInsets())
                }
            }

            Section {
                if session.departedAt == nil && session.status != .detecting {
                    Button("I've left — mark as picked up") { AppServices.shared.sessions.markLeft(sessionID: session.id) }
                }
                Button("Delete session", role: .destructive) { confirmDelete = true }
            }
        }
        .confirmationDialog("Delete this parking session?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                AppServices.shared.sessions.delete(sessionID: session.id)
                dismiss()
            }
        }
        .onDisappear {
            if spot != (session.spotNumber ?? "") {
                AppServices.shared.sessions.setSpotNumber(spot, sessionID: session.id)
            }
        }
    }
}
