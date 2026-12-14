import ParkingCore
import SwiftUI
import WidgetKit

/// Shows the real widget views at Home Screen sizes with sample data, so the
/// designs can be reviewed (and screenshotted) without adding widgets.
/// page 0: everything in one scroll view; 1 and 2: the two screenshot pages.
struct WidgetGalleryView: View {
    let page: Int
    @Environment(\.colorScheme) private var scheme

    private static let small = CGSize(width: 170, height: 170)
    private static let medium = CGSize(width: 364, height: 170)
    private static let large = CGSize(width: 364, height: 382)

    private func entry(_ scenario: DemoData.Scenario, departed: Bool = false) -> ParkingEntry {
        var db = DemoData.database(scenario)
        if departed, let i = db.sessions.firstIndex(where: { $0.timestamp == DemoData.parkedTime }) {
            db.sessions[i].departedAt = Date()
        }
        return ParkingEntry(date: Date(), snapshot: WidgetSnapshot(database: db), garage: db.garages.first)
    }

    var body: some View {
        ZStack {
            wallpaper.ignoresSafeArea()
            if page == 0 {
                ScrollView { VStack(spacing: 28) { pageOne; pageTwo } .padding(.vertical, 24) }
                    .navigationTitle("Widget designs")
            } else {
                VStack(spacing: 22) {
                    if page == 1 { pageOne } else { pageTwo }
                }
                .padding(.top, 8)
            }
        }
    }

    private var wallpaper: some View {
        LinearGradient(colors: scheme == .dark
                       ? [Color(red: 0.05, green: 0.07, blue: 0.12), Color(red: 0.12, green: 0.1, blue: 0.2)]
                       : [Color(red: 0.62, green: 0.74, blue: 0.9), Color(red: 0.86, green: 0.8, blue: 0.92)],
                       startPoint: .top, endPoint: .bottom)
    }

    private var pageOne: some View {
        VStack(spacing: 14) {
            caption("Medium · parked")
            tile(Self.medium) { MediumParkingView(entry: entry(.parked)) }
            caption("Medium · floor uncertain, tap a floor to confirm")
            tile(Self.medium) { MediumParkingView(entry: entry(.uncertain)) }
            caption("Small · parked and detecting")
            HStack(spacing: 24) {
                tile(Self.small) { SmallParkingView(entry: entry(.parked)) }
                tile(Self.small) { SmallParkingView(entry: entry(.detecting)) }
            }
        }
    }

    private var pageTwo: some View {
        VStack(spacing: 14) {
            caption("Large · with recent history")
            tile(Self.large) { LargeParkingView(entry: entry(.parked)) }
            caption("Lock Screen")
            HStack(spacing: 18) {
                accessory(width: 76) { CircularParkingView(entry: entry(.parked)) }
                accessory(width: 172) { RectangularParkingView(entry: entry(.parked)) }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            caption("Medium · after you leave")
            tile(Self.medium) { MediumParkingView(entry: entry(.parked, departed: true)) }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white.opacity(0.9))
            .shadow(radius: 2)
    }

    private func tile<Content: View>(_ size: CGSize, @ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(16)
            .frame(width: size.width, height: size.height)
            .background(WidgetBackground())
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }

    private func accessory<Content: View>(width: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(width: width, height: 76)
            .foregroundStyle(.white)
            .background {
                if width < 100 { Circle().fill(.white.opacity(0.18)) }
            }
            .environment(\.colorScheme, .dark)
    }
}
