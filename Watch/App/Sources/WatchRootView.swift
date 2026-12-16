import ParkingCore
import SwiftUI

/// One screen: the floor, big, and what can be done about it.
struct WatchRootView: View {
    @EnvironmentObject private var model: WatchModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    header
                    actions
                }
                .padding(.horizontal, 4)
            }
            .navigationTitle("Parking")
            .sheet(item: pickerBinding) { item in
                if let session = model.db.session(id: item.id), let garage = model.garage(for: session) {
                    NavigationStack {
                        FloorPickerView(title: "Which floor?", garage: garage, current: session.floorID) { floor in
                            model.confirm(sessionID: session.id, floorID: floor.id)
                            model.pickerSessionID = nil
                        }
                    }
                } else {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("Getting the latest from your iPhone…").font(.footnote).multilineTextAlignment(.center)
                    }
                }
            }
        }
    }

    private var pickerBinding: Binding<IdentifiedID?> {
        Binding(get: { model.pickerSessionID.map(IdentifiedID.init) },
                set: { model.pickerSessionID = $0?.id })
    }

    // MARK: Header

    private var header: some View {
        let entry = model.entry
        return VStack(spacing: 2) {
            Text(entry.caption)
                .font(.caption2.weight(.bold))
                .foregroundStyle(entry.accent)
            if case .detecting = entry.snapshot.state {
                ProgressView().padding(.vertical, 8)
            } else {
                FloorGlyph(text: entry.floorText, size: 64, dimmed: entry.isDimmed)
            }
            if let garage = entry.garageName {
                Text(garage).font(.footnote).lineLimit(1)
            }
            if let time = entry.timeText {
                Text(time).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            if let session = entry.snapshot.state.session, case .parked = entry.snapshot.state {
                Label(Theme.label(for: session.status), systemImage: Theme.symbol(for: session.status))
                    .font(.caption2)
                    .foregroundStyle(Theme.color(for: session.status))
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Actions

    @ViewBuilder private var actions: some View {
        switch model.state {
        case .uncertain(let session):
            Text("Is this right?").font(.footnote).foregroundStyle(.secondary)
            ForEach(correctionFloors(for: session, in: model.garage(for: session), limit: 3), id: \.floorID) { option in
                Button {
                    model.confirm(sessionID: session.id, floorID: option.floorID)
                } label: {
                    Label("Parked on \(option.floorName)", systemImage: option.floorID == session.floorID ? "checkmark.circle.fill" : "circle")
                }
                .tint(option.floorID == session.floorID ? Theme.success : nil)
            }
            Button("Other floor…") { model.pickerSessionID = session.id }
        case .parked(let session):
            Button {
                model.pickerSessionID = session.id
            } label: {
                Label("Change floor", systemImage: "arrow.up.arrow.down")
            }
            Button {
                model.markLeft(sessionID: session.id)
            } label: {
                Label("I've left", systemImage: "car")
            }
        case .detecting:
            Text("Your iPhone is working out the floor.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        case .noParking, .lastKnown:
            SaveFloorButtons()
        }
        if model.db.garages.isEmpty {
            Text("Set up your garage in the Smart Parking app on your iPhone.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }
}

/// "Save floor" for when nothing was detected: pick the garage (if more than
/// one), then the floor.
private struct SaveFloorButtons: View {
    @EnvironmentObject private var model: WatchModel

    var body: some View {
        ForEach(model.db.garages) { garage in
            NavigationLink {
                FloorPickerView(title: garage.name, garage: garage, current: nil) { floor in
                    model.saveFloor(garageID: garage.id, floorID: floor.id)
                }
            } label: {
                Label(model.db.garages.count > 1 ? "Save floor · \(garage.name)" : "Save floor", systemImage: "car.fill")
            }
        }
    }
}

struct FloorPickerView: View {
    let title: String
    let garage: Garage
    let current: UUID?
    let onPick: (GarageFloor) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            // Top floor first, like the garage's elevator buttons.
            ForEach(Array(garage.sortedFloors.reversed())) { floor in
                Button {
                    onPick(floor)
                    dismiss()
                } label: {
                    HStack {
                        Text(floor.displayName).font(Theme.floorFont(size: 22))
                        Spacer()
                        if floor.id == current {
                            Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                        }
                    }
                }
            }
        }
        .navigationTitle(title)
    }
}

struct IdentifiedID: Identifiable, Hashable {
    let id: UUID
}
