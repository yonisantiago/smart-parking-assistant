import ParkingCore
import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var location: LocationManager
    @EnvironmentObject private var motion: MotionSensorManager
    @EnvironmentObject private var notifications: NotificationManager
    @State private var step = 0

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 64, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(height: 80)
            Text(title).font(.largeTitle.bold()).multilineTextAlignment(.center)
            Text(message).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer()
            Button(action: next) {
                Text(buttonTitle).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            if step > 0 && step < 4 {
                Button("Not now") { step += 1 }.foregroundStyle(.secondary)
            }
        }
        .padding(32)
    }

    private var icon: String {
        ["car.fill", "location.fill", "figure.walk.motion", "bell.badge.fill", "building.2.fill"][step]
    }

    private var title: String {
        ["Never forget your floor", "Know when you arrive", "Tell driving from walking", "Stay in the loop", "Set up your garage"][step]
    }

    private var message: String {
        [
            "Park, walk away, and your iPhone remembers the floor. Glance at the widget when you come back.",
            "Allow location access — then choose “Always” when iOS asks — so the app can wake up when you drive into your garage. Your location never leaves this iPhone.",
            "Motion & Fitness lets the app notice when you get out of the car and read the barometer that measures the floor.",
            "Get a quiet notification when your floor is saved, or a quick question when it's not sure.",
            "Add your garage while standing at its entrance, then calibrate each floor once.",
        ][step]
    }

    private var buttonTitle: String {
        ["Get started", "Allow location", "Allow motion", "Allow notifications", "Add my garage"][step]
    }

    private func next() {
        switch step {
        case 1: location.requestWhenInUse()
        case 2: Task { await motion.requestPermission() }
        case 3: Task { await notifications.requestAuthorization() }
        case 4:
            model.completeOnboarding()
            model.selectedTab = .garages
            return
        default: break
        }
        step += 1
    }
}
