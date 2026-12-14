import ParkingCore
import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var detection: ParkingDetectionCoordinator
    @EnvironmentObject private var location: LocationManager
    @EnvironmentObject private var motion: MotionSensorManager
    @EnvironmentObject private var barometer: BarometerManager
    @State private var showManualEntry = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    hero
                    if let session = model.displayState.session, !model.displayState.isLastKnown {
                        QuickCorrectionView(session: session)
                    }
                    SensorStatusCard()
                    Button {
                        showManualEntry = true
                    } label: {
                        Label("I parked — set floor manually", systemImage: "hand.tap.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(model.garages.isEmpty)
                }
                .padding()
            }
            .navigationTitle("Parking")
            .refreshable { model.reload() }
            .sheet(isPresented: $showManualEntry) { ManualParkingSheet() }
            .overlay {
                if model.garages.isEmpty { emptyGarages }
            }
        }
    }

    @ViewBuilder private var hero: some View {
        switch model.displayState {
        case .noParking:
            HeroCard(caption: "NO PARKING SAVED", floor: "—", garage: nil, time: nil,
                     status: nil, confidence: nil, message: "No parking location saved.")
        case .detecting(let garageName, let since, _):
            VStack(spacing: 12) {
                HeroCard(caption: "DETECTING", floor: "…", garage: garageName, time: since, status: .detecting,
                         confidence: nil, message: "Detecting parking floor…")
                if detection.isDetecting || AppConfig.isDemoMode {
                    HStack {
                        Label(Formatters.metres(AppConfig.isDemoMode ? 6.4 : detection.liveHeight), systemImage: "arrow.up.and.down")
                        Spacer()
                        Button("Not parking", role: .destructive) { detection.cancelFromUI() }
                    }
                    .font(.footnote)
                    .padding(.horizontal)
                }
            }
        case .parked(let s):
            NavigationLink { SessionDetailView(sessionID: s.id) } label: {
                HeroCard(caption: "PARKED", floor: s.floorName ?? "?", garage: s.garageName, time: s.timestamp,
                         status: s.status, confidence: s.confidence, message: nil, spot: s.spotNumber)
            }
            .buttonStyle(.plain)
        case .uncertain(let s):
            NavigationLink { SessionDetailView(sessionID: s.id) } label: {
                HeroCard(caption: "PROBABLY", floor: s.floorName ?? "?", garage: s.garageName, time: s.timestamp,
                         status: .uncertain, confidence: s.confidence, message: "Floor uncertain — tap to confirm.",
                         dimmed: true, spot: s.spotNumber)
            }
            .buttonStyle(.plain)
        case .lastKnown(let s):
            NavigationLink { SessionDetailView(sessionID: s.id) } label: {
                HeroCard(caption: "LAST PARKED", floor: s.floorName ?? "?", garage: s.garageName, time: s.timestamp,
                         status: s.status, confidence: s.confidence,
                         message: s.departedAt != nil ? "You have left the garage." : "This parking record is old.",
                         dimmed: true, spot: s.spotNumber)
            }
            .buttonStyle(.plain)
        }
    }

    private var emptyGarages: some View {
        ContentUnavailableView {
            Label("Add your garage", systemImage: "building.2")
        } description: {
            Text("Set up the garage you park in every day, then calibrate its floors.")
        } actions: {
            Button("Add garage") { model.selectedTab = .garages }
                .buttonStyle(.borderedProminent)
        }
        .background(.background)
    }
}

extension ParkingDisplayState {
    var isLastKnown: Bool {
        if case .lastKnown = self { return true }
        return false
    }
}

struct HeroCard: View {
    var caption: String
    var floor: String
    var garage: String?
    var time: Date?
    var status: SessionStatus?
    var confidence: Double?
    var message: String?
    var dimmed = false
    var spot: String? = nil

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text(caption)
                    .font(.caption.weight(.bold))
                    .tracking(2)
                    .foregroundStyle(.secondary)
                Spacer()
                if let status { StatusPill(status: status) }
            }
            FloorGlyph(text: floor, size: 120, dimmed: dimmed)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            if let spot {
                Label("Spot \(spot)", systemImage: "mappin")
                    .font(.subheadline.weight(.semibold))
            }
            VStack(spacing: 4) {
                if let garage { Text(garage).font(.title3.weight(.semibold)) }
                if let time {
                    Text(Formatters.dayAndTime(time)).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            if let confidence, status != .detecting {
                ConfidenceBar(value: confidence)
            }
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(status == .uncertain ? Theme.warning : .secondary)
            }
        }
        .padding(22)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct ConfidenceBar: View {
    var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Confidence").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(Formatters.percent(value)).font(.caption.monospacedDigit().weight(.semibold))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(value >= 0.8 ? Theme.accent : Theme.warning)
                        .frame(width: max(6, geo.size.width * value))
                }
            }
            .frame(height: 6)
        }
    }
}

/// One-tap floor correction: likely floors first, then the full list.
struct QuickCorrectionView: View {
    @EnvironmentObject private var model: AppModel
    var session: ParkingSession

    var body: some View {
        if let garage = model.garage(for: session) {
            VStack(alignment: .leading, spacing: 10) {
                Text(session.status == .confirmed ? "Change floor" : "Is this right?")
                    .font(.headline)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(garage.sortedFloors) { floor in
                            let selected = floor.id == session.floorID
                            Button {
                                AppServices.shared.sessions.confirm(sessionID: session.id, floorID: floor.id)
                            } label: {
                                Text(floor.displayName)
                                    .font(.headline.weight(.bold))
                                    .frame(minWidth: 52, minHeight: 44)
                                    .padding(.horizontal, 6)
                            }
                            .buttonStyle(.bordered)
                            .tint(selected ? Theme.accent : .secondary)
                            .overlay {
                                if selected && session.status == .confirmed {
                                    RoundedRectangle(cornerRadius: 10).stroke(Theme.success, lineWidth: 2)
                                }
                            }
                            .accessibilityLabel("Parked on \(floor.displayName)")
                        }
                    }
                }
                if session.status != .confirmed, let floorID = session.floorID {
                    Button {
                        AppServices.shared.sessions.confirm(sessionID: session.id, floorID: floorID)
                    } label: {
                        Label("Confirm \(session.floorName ?? "")", systemImage: "checkmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
            }
            .padding()
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        }
    }
}

struct SensorStatusCard: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var location: LocationManager
    @EnvironmentObject private var motion: MotionSensorManager
    @EnvironmentObject private var barometer: BarometerManager
    @EnvironmentObject private var detection: ParkingDetectionCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sensors").font(.headline)
            if AppConfig.isDemoMode {
                StatusRow(title: "Automatic detection", ok: true, detail: "1 garage watched")
                StatusRow(title: "Barometer", ok: true, detail: "Idle")
                StatusRow(title: "Motion & Fitness", ok: true, detail: "Allowed")
            } else {
                StatusRow(title: "Automatic detection",
                          ok: model.settings.automaticDetectionEnabled && location.hasAlwaysAuthorization,
                          detail: !model.settings.automaticDetectionEnabled ? "Off" :
                            (location.hasAlwaysAuthorization ? "\(location.monitoredGarageCount) garage(s) watched" : "Needs “Always” location"))
                StatusRow(title: "Barometer", ok: barometer.isAvailable,
                          detail: barometer.isAvailable ? (barometer.isRunning ? "Recording" : "Idle") : "Not available")
                StatusRow(title: "Motion & Fitness", ok: motion.authorizationStatus == .authorized,
                          detail: motion.authorizationStatus == .authorized ? "Allowed" : "Not allowed")
            }
            if let event = detection.lastEvent {
                Text(event).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
    }
}

struct StatusRow: View {
    var title: String
    var ok: Bool
    var detail: String

    var body: some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? Theme.success : Theme.warning)
            Text(title)
            Spacer()
            Text(detail).foregroundStyle(.secondary).font(.subheadline)
        }
    }
}

struct ManualParkingSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var garageID: UUID?
    @State private var floorID: UUID?
    @State private var spot = ""

    private var garage: Garage? { model.garages.first { $0.id == garageID } ?? model.garages.first }

    var body: some View {
        NavigationStack {
            Form {
                if model.garages.count > 1 {
                    Picker("Garage", selection: Binding(get: { garage?.id }, set: { garageID = $0; floorID = nil })) {
                        ForEach(model.garages) { Text($0.name).tag(Optional($0.id)) }
                    }
                }
                if let garage {
                    Section("Floor") {
                        Picker("Floor", selection: $floorID) {
                            Text("Select").tag(UUID?.none)
                            ForEach(garage.sortedFloors.reversed()) { Text($0.displayName).tag(Optional($0.id)) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                    Section("Spot (optional)") {
                        TextField("e.g. 214", text: $spot)
                    }
                }
            }
            .navigationTitle("Set parking floor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let garage, let floorID {
                            AppServices.shared.sessions.addManual(garageID: garage.id, floorID: floorID,
                                                                  spotNumber: spot.isEmpty ? nil : spot)
                        }
                        dismiss()
                    }
                    .disabled(floorID == nil)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
