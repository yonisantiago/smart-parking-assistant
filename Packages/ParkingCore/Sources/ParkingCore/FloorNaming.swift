import Foundation

/// Floor naming conventions used to generate default floor names.
public enum FloorNamingScheme: String, Codable, Sendable, CaseIterable, Identifiable {
    /// P1, P2, P3 ... counted from the lowest floor.
    case p
    /// B1, B2 ... below ground, then G and L1, L2 ... above (B1 is just below G).
    case basement
    /// L1, L2, L3 ... counted from the lowest floor.
    case level
    /// 1, 2, 3 ...
    case numeric
    /// Names are typed by hand; generated names are just placeholders.
    case custom

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .p: return "P1, P2, P3"
        case .basement: return "B2, B1, G, L1"
        case .level: return "L1, L2, L3"
        case .numeric: return "1, 2, 3"
        case .custom: return "Custom"
        }
    }

    /// Generates floors for a garage.
    /// - Parameters:
    ///   - count: total number of floors.
    ///   - belowEntrance: how many of those floors are below the entrance floor.
    ///   - floorHeight: spacing used to pre-fill `configuredHeight`.
    public func makeFloors(count: Int, belowEntrance: Int = 0, floorHeight: Double = 3.0) -> [GarageFloor] {
        let count = max(1, count)
        let below = min(max(0, belowEntrance), count - 1)
        return (0..<count).map { position in
            let index = position - below
            return GarageFloor(
                displayName: name(position: position, index: index, count: count, below: below),
                floorIndex: index,
                configuredHeight: Double(index) * floorHeight
            )
        }
    }

    func name(position: Int, index: Int, count: Int, below: Int) -> String {
        switch self {
        case .p: return "P\(position + 1)"
        case .level: return "L\(position + 1)"
        case .numeric: return "\(position + 1)"
        case .custom: return "Floor \(position + 1)"
        case .basement:
            if index < 0 { return "B\(-index)" }
            if index == 0 { return below > 0 ? "G" : "L1" }
            return below > 0 ? "L\(index)" : "L\(index + 1)"
        }
    }
}

public extension Garage {
    /// Replaces the floor list using a naming scheme. The entrance floor becomes
    /// the floor with index 0.
    mutating func regenerateFloors(count: Int, belowEntrance: Int, scheme: FloorNamingScheme) {
        namingScheme = scheme
        floors = scheme.makeFloors(count: count, belowEntrance: belowEntrance, floorHeight: defaultFloorHeight)
        entranceFloorID = floors.first { $0.floorIndex == 0 }?.id
        updatedAt = Date()
    }
}
