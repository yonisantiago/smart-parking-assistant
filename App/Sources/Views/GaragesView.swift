import MapKit
import ParkingCore
import SwiftUI

struct GaragesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var newGarage: Garage?

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.garages) { garage in
                    NavigationLink { GarageEditorView(garage: garage, isNew: false) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(garage.name).font(.headline)
                            Text("\(garage.floors.count) floors · \(garage.calibratedFloorCount) calibrated · " +
                                 (garage.isAutoDetectionEnabled ? "auto-detect on" : "auto-detect off"))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { offsets in
                    for i in offsets { AppServices.shared.garages.delete(garageID: model.garages[i].id) }
                }
            }
            .overlay {
                if model.garages.isEmpty {
                    ContentUnavailableView("No garages", systemImage: "building.2",
                                           description: Text("Add the garage you park in. Stand at its entrance and use your current location."))
                }
            }
            .navigationTitle("Garages")
            .toolbar {
                Button {
                    var garage = Garage(name: "Daily Garage", latitude: 0, longitude: 0)
                    garage.regenerateFloors(count: 4, belowEntrance: 0, scheme: .p)
                    newGarage = garage
                } label: { Label("Add garage", systemImage: "plus") }
            }
            .sheet(item: $newGarage) { garage in
                NavigationStack { GarageEditorView(garage: garage, isNew: true) }
            }
        }
    }
}

struct GarageEditorView: View {
    @EnvironmentObject private var location: LocationManager
    @Environment(\.dismiss) private var dismiss
    @State private var garage: Garage
    let isNew: Bool
    @State private var floorCount: Int
    @State private var belowEntrance: Int
    @State private var locating = false
    @State private var confirmRegenerate = false
    @State private var showCalibration = false

    init(garage: Garage, isNew: Bool) {
        _garage = State(initialValue: garage)
        self.isNew = isNew
        _floorCount = State(initialValue: max(1, garage.floors.count))
        let entranceIndex = garage.entranceFloor?.floorIndex ?? 0
        _belowEntrance = State(initialValue: garage.floors.filter { $0.floorIndex < entranceIndex }.count)
    }

    private var hasLocation: Bool { garage.latitude != 0 || garage.longitude != 0 }

    var body: some View {
        Form {
            Section("Garage") {
                TextField("Name", text: $garage.name)
                Toggle("Automatic detection", isOn: $garage.isAutoDetectionEnabled)
            }

            Section {
                Button {
                    Task {
                        locating = true
                        if location.authorizationStatus == .notDetermined { location.requestWhenInUse() }
                        if let loc = await location.currentLocation() {
                            garage.latitude = loc.coordinate.latitude
                            garage.longitude = loc.coordinate.longitude
                        }
                        locating = false
                    }
                } label: {
                    HStack {
                        Label("Use current location", systemImage: "location.fill")
                        if locating { Spacer(); ProgressView() }
                    }
                }
                HStack {
                    Text("Latitude")
                    TextField("Latitude", value: $garage.latitude, format: .number.precision(.fractionLength(6)))
                        .multilineTextAlignment(.trailing).keyboardType(.numbersAndPunctuation)
                }
                HStack {
                    Text("Longitude")
                    TextField("Longitude", value: $garage.longitude, format: .number.precision(.fractionLength(6)))
                        .multilineTextAlignment(.trailing).keyboardType(.numbersAndPunctuation)
                }
                if hasLocation {
                    let center = CLLocationCoordinate2D(latitude: garage.latitude, longitude: garage.longitude)
                    Map(position: .constant(.region(MKCoordinateRegion(center: center,
                                                                       latitudinalMeters: garage.geofenceRadius * 3,
                                                                       longitudinalMeters: garage.geofenceRadius * 3)))) {
                        MapCircle(center: center, radius: garage.geofenceRadius)
                            .foregroundStyle(Theme.accent.opacity(0.15))
                            .stroke(Theme.accent, lineWidth: 1)
                        MapCircle(center: center, radius: garage.entranceRadius)
                            .foregroundStyle(Theme.success.opacity(0.25))
                        Marker("Entrance", systemImage: "car.fill", coordinate: center)
                    }
                    .frame(height: 200)
                    .listRowInsets(EdgeInsets())
                }
                Stepper("Arrival radius: \(Int(garage.geofenceRadius)) m", value: $garage.geofenceRadius, in: 100...500, step: 25)
                Stepper("Entrance radius: \(Int(garage.entranceRadius)) m", value: $garage.entranceRadius, in: 20...120, step: 10)
            } header: {
                Text("Location")
            } footer: {
                Text("Set the location while standing at the car entrance. The arrival radius wakes the app; the entrance radius is where the barometer is zeroed.")
            }

            Section {
                Picker("Naming", selection: $garage.namingScheme) {
                    ForEach(FloorNamingScheme.allCases) { Text($0.label).tag($0) }
                }
                Stepper("Floors: \(floorCount)", value: $floorCount, in: 1...30)
                Stepper("Below entrance: \(belowEntrance)", value: $belowEntrance, in: 0...max(0, floorCount - 1))
                Stepper(String(format: "Typical floor height: %.1f m", garage.defaultFloorHeight),
                        value: $garage.defaultFloorHeight, in: 2.0...6.0, step: 0.1)
                Button("Generate floor list") {
                    if garage.floors.contains(where: { !$0.calibrationSamples.isEmpty }) {
                        confirmRegenerate = true
                    } else {
                        garage.regenerateFloors(count: floorCount, belowEntrance: belowEntrance, scheme: garage.namingScheme)
                    }
                }
            } header: {
                Text("Floor layout")
            } footer: {
                Text("Generating replaces the floor list and its calibration. You can rename floors and set each floor's height below.")
            }

            Section {
                Picker("Entrance floor", selection: Binding(
                    get: { garage.entranceFloor?.id },
                    set: { garage.entranceFloorID = $0 }
                )) {
                    ForEach(garage.sortedFloors) { Text($0.displayName).tag(Optional($0.id)) }
                }
                ForEach(garage.sortedFloors.reversed()) { floor in
                    FloorRowEditor(floor: binding(for: floor.id), isEntrance: floor.id == garage.entranceFloor?.id)
                }
            } header: {
                Text("Floors (top to bottom)")
            } footer: {
                Text("Height is relative to the entrance floor. Calibrated floors use measured heights; others use the height you enter here.")
            }

            if !isNew {
                Section {
                    Button {
                        showCalibration = true
                    } label: {
                        Label("Calibrate floors", systemImage: "barometer")
                    }
                    if garage.calibratedFloorCount > 0 {
                        Button("Reset calibration", role: .destructive) {
                            garage = CalibrationRun.reset(garage)
                            AppServices.shared.garages.save(garage)
                        }
                    }
                } footer: {
                    Text("\(garage.calibratedFloorCount) of \(garage.floors.count) floors calibrated. Estimates also improve every time you confirm a floor.")
                }
            }
        }
        .navigationTitle(isNew ? "New garage" : garage.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isNew {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    AppServices.shared.garages.save(garage)
                    if isNew {
                        if location.authorizationStatus != .authorizedAlways { location.requestAlways() }
                        dismiss()
                    }
                }
                .disabled(garage.name.trimmingCharacters(in: .whitespaces).isEmpty || !hasLocation || garage.floors.isEmpty)
            }
        }
        .confirmationDialog("Replace floors and discard their calibration?", isPresented: $confirmRegenerate, titleVisibility: .visible) {
            Button("Replace", role: .destructive) {
                garage.regenerateFloors(count: floorCount, belowEntrance: belowEntrance, scheme: garage.namingScheme)
            }
        }
        .sheet(isPresented: $showCalibration, onDismiss: reloadFromStore) {
            NavigationStack { CalibrationView(garage: garage) }
        }
    }

    private func reloadFromStore() {
        if let saved = AppConfig.store.load().garage(id: garage.id) { garage = saved }
    }

    private func binding(for id: UUID) -> Binding<GarageFloor> {
        Binding(
            get: { garage.floors.first { $0.id == id } ?? GarageFloor(displayName: "?", floorIndex: 0) },
            set: { new in
                if let i = garage.floors.firstIndex(where: { $0.id == id }) { garage.floors[i] = new }
            }
        )
    }
}

struct FloorRowEditor: View {
    @Binding var floor: GarageFloor
    var isEntrance: Bool

    var body: some View {
        HStack {
            TextField("Name", text: $floor.displayName)
                .font(.headline)
                .frame(maxWidth: 90)
            if isEntrance {
                Image(systemName: "arrow.right.to.line").foregroundStyle(Theme.success).accessibilityLabel("Entrance")
            }
            Spacer()
            if let ref = floor.referenceAltitude, floor.isCalibrated {
                let heights = floor.calibrationSamples.map(\.relativeHeight)
                let spread = (heights.max() ?? ref) - (heights.min() ?? ref)
                Label(spread >= FloorReferenceModel.bandThreshold
                      ? String(format: "%+.1f…%+.1f m", heights.min()!, heights.max()!)
                      : String(format: "%+.1f m", ref), systemImage: "barometer")
                    .font(.subheadline).foregroundStyle(Theme.success)
            } else {
                TextField("Height", value: Binding(
                    get: { floor.configuredHeight ?? 0 },
                    set: { floor.configuredHeight = $0 }
                ), format: .number.precision(.fractionLength(1)))
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
                .frame(width: 64)
                Text("m").foregroundStyle(.secondary)
            }
        }
    }
}
