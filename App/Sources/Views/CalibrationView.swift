import ParkingCore
import SwiftUI

/// Step-by-step floor calibration with the barometer.
struct CalibrationView: View {
    @EnvironmentObject private var calibration: GarageCalibrationManager
    @Environment(\.dismiss) private var dismiss
    let garage: Garage
    @State private var anchorID: UUID?

    private var anchors: [GarageFloor] { CalibrationRun.possibleAnchors(in: garage) }

    var body: some View {
        Form {
            if !calibration.isBarometerAvailable {
                Section {
                    Label("This device has no barometer, so floors cannot be calibrated.", systemImage: "exclamationmark.triangle")
                }
            } else if calibration.run == nil {
                Section {
                    Text("""
                    1. Go to a starting floor: the entrance floor, or a floor you already calibrated.
                    2. Tap Start and hold the phone still for a few seconds.
                    3. Walk, take the stairs or drive to each other floor. Hold still and tap Record. On sloped decks, record both ends of the floor.
                    4. Tap Save when done. You can calibrate the remaining floors another day.

                    Do it in one go (within about 15 minutes) so weather changes don't affect the result. The elevator is fine.
                    """)
                    .font(.callout)
                }
                Section("Starting floor") {
                    Picker("I'm on", selection: $anchorID) {
                        ForEach(anchors) { Text($0.displayName).tag(Optional($0.id)) }
                    }
                    Button {
                        Task { await calibration.start(garage: garage, anchorFloorID: anchorID ?? anchors.first!.id) }
                    } label: {
                        HStack {
                            Text("Start calibration")
                            if calibration.phase == .starting { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(anchors.isEmpty || calibration.phase == .starting)
                }
            } else {
                Section {
                    VStack(spacing: 6) {
                        Text("Height vs entrance").font(.caption).foregroundStyle(.secondary)
                        Text(Formatters.metres(calibration.liveHeight))
                            .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                    }
                    .frame(maxWidth: .infinity)
                }
                Section {
                    ForEach(garage.sortedFloors.reversed()) { floor in
                        HStack {
                            Text(floor.displayName).font(.headline)
                            Spacer()
                            if case .sampling(let id) = calibration.phase, id == floor.id {
                                ProgressView(value: calibration.progress).frame(width: 80)
                            } else if let spots = calibration.run?.spots(for: floor.id), !spots.isEmpty {
                                Text(spotText(spots)).foregroundStyle(Theme.success).monospacedDigit()
                                Menu {
                                    Button("Add another spot on \(floor.displayName)") {
                                        Task { await calibration.record(floorID: floor.id, addSpot: true) }
                                    }
                                    Button("Redo \(floor.displayName)") { Task { await calibration.record(floorID: floor.id) } }
                                } label: {
                                    Image(systemName: "plus.circle")
                                }
                                .disabled(calibration.phase != .ready)
                                .accessibilityLabel("More for \(floor.displayName)")
                            } else {
                                Button("Record") { Task { await calibration.record(floorID: floor.id) } }
                                    .buttonStyle(.bordered)
                                    .disabled(calibration.phase != .ready)
                            }
                        }
                    }
                } header: {
                    Text("Record each floor where you are standing")
                } footer: {
                    Text("If a deck slopes toward the next ramp, tap + to add a second spot at its other end. The app then treats the whole range as that floor.")
                }
            }
            if let error = calibration.errorMessage {
                Section { Text(error).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Calibrate \(garage.name)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    calibration.cancel()
                    dismiss()
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    calibration.finish()
                    dismiss()
                }
                .disabled((calibration.run?.recorded.isEmpty ?? true) || calibration.phase != .ready)
            }
        }
        .onAppear {
            calibration.errorMessage = nil
            if anchorID == nil { anchorID = anchors.first?.id }
        }
        .interactiveDismissDisabled(calibration.run != nil)
    }

    private func spotText(_ spots: [Double]) -> String {
        if spots.count == 1 { return String(format: "%+.2f m", spots[0]) }
        return String(format: "%+.1f…%+.1f m", spots.min()!, spots.max()!)
    }
}
