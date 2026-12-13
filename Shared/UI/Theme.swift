import SwiftUI
import ParkingCore

/// Minimal visual language: monochrome surfaces, one cool accent, rounded type.
enum Theme {
    static let accent = Color(red: 0.24, green: 0.62, blue: 0.98)
    static let warning = Color(red: 1.0, green: 0.72, blue: 0.2)
    static let success = Color(red: 0.3, green: 0.82, blue: 0.5)
    static let cornerRadius: CGFloat = 22

    static func floorFont(size: CGFloat) -> Font {
        .system(size: size, weight: .heavy, design: .rounded)
    }

    static func color(for status: SessionStatus) -> Color {
        switch status {
        case .confirmed: return success
        case .detected: return accent
        case .uncertain: return warning
        case .detecting: return .secondary
        }
    }

    static func label(for status: SessionStatus) -> String {
        switch status {
        case .confirmed: return "Confirmed"
        case .detected: return "Auto-detected"
        case .uncertain: return "Needs confirmation"
        case .detecting: return "Detecting"
        }
    }

    static func symbol(for status: SessionStatus) -> String {
        switch status {
        case .confirmed: return "checkmark.seal.fill"
        case .detected: return "sparkles"
        case .uncertain: return "questionmark.circle.fill"
        case .detecting: return "dot.radiowaves.left.and.right"
        }
    }
}

enum Formatters {
    static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    static let dayMonth: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEE d MMM")
        return f
    }()

    /// "Today · 8:42 AM", "Yesterday · 6:10 PM", "Mon 9 Dec · 8:42 AM"
    static func dayAndTime(_ date: Date, now: Date = Date()) -> String {
        "\(day(date, now: now)) · \(time.string(from: date))"
    }

    static func day(_ date: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) { return "Today" }
        if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(date, inSameDayAs: y) { return "Yesterday" }
        return dayMonth.string(from: date)
    }

    static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    static func metres(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%+.1f m", value)
    }
}

/// Large floor label used by the app and the widgets.
struct FloorGlyph: View {
    var text: String
    var size: CGFloat
    var dimmed = false

    var body: some View {
        Text(text)
            .font(Theme.floorFont(size: size))
            .minimumScaleFactor(0.4)
            .lineLimit(1)
            .foregroundStyle(dimmed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            .contentTransition(.numericText())
    }
}

struct StatusPill: View {
    var status: SessionStatus

    var body: some View {
        Label(Theme.label(for: status), systemImage: Theme.symbol(for: status))
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(Theme.color(for: status))
            .background(Theme.color(for: status).opacity(0.15), in: Capsule())
    }
}
