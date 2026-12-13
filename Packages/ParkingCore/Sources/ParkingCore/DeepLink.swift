import Foundation

/// URLs used by widgets and notifications to open a specific screen.
/// Format: smartparking://session/<uuid>, smartparking://confirm/<uuid>,
/// smartparking://dashboard
public enum DeepLink: Hashable, Sendable {
    public static let scheme = "smartparking"

    case dashboard
    case session(UUID)
    case confirm(UUID)
    case garages
    case settings

    public var url: URL {
        switch self {
        case .dashboard: return URL(string: "\(Self.scheme)://dashboard")!
        case .session(let id): return URL(string: "\(Self.scheme)://session/\(id.uuidString)")!
        case .confirm(let id): return URL(string: "\(Self.scheme)://confirm/\(id.uuidString)")!
        case .garages: return URL(string: "\(Self.scheme)://garages")!
        case .settings: return URL(string: "\(Self.scheme)://settings")!
        }
    }

    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, let host = url.host?.lowercased() else { return nil }
        let id = url.pathComponents.dropFirst().first.flatMap(UUID.init(uuidString:))
        switch host {
        case "dashboard": self = .dashboard
        case "garages": self = .garages
        case "settings": self = .settings
        case "session":
            guard let id else { return nil }
            self = .session(id)
        case "confirm":
            guard let id else { return nil }
            self = .confirm(id)
        default: return nil
        }
    }
}
