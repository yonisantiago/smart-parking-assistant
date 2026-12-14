import CoreLocation
import CoreMotion
import ParkingCore
import SwiftUI
import UIKit
import UserNotifications

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var location: LocationManager
    @EnvironmentObject private var motion: MotionSensorManager
    @EnvironmentObject private var notifications: NotificationManager
    @EnvironmentObject private var barometer: BarometerManager
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Form {
                Section("Automation") {
                    Toggle("Automatic detection", isOn: setting(\.automaticDetectionEnabled))
                    VStack(alignment: .leading) {
                        Text("Auto-accept confidence: \(Formatters.percent(model.settings.autoAcceptThreshold))")
                        Slider(value: setting(\.autoAcceptThreshold), in: 0.6...0.95, step: 0.05)
                    }
                    Stepper("Show as old after \(Int(model.settings.staleAfterHours)) h",
                            value: setting(\.staleAfterHours), in: 4...48, step: 2)
                }

                Section {
                    PermissionRow(title: "Location", detail: demo ? "Always" : locationText, ok: demo || location.hasAlwaysAuthorization) {
                        switch location.authorizationStatus {
                        case .notDetermined: location.requestWhenInUse()
                        case .authorizedWhenInUse: location.requestAlways()
                        default: openSettings()
                        }
                    }
                    if location.accuracyAuthorization == .reducedAccuracy {
                        Label("Precise Location is off. Turn it on for reliable garage detection.", systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(Theme.warning)
                    }
                    PermissionRow(title: "Motion & Fitness", detail: demo ? "Allowed" : motionText, ok: demo || motion.authorizationStatus == .authorized) {
                        if motion.authorizationStatus == .notDetermined {
                            Task { await motion.requestPermission() }
                        } else {
                            openSettings()
                        }
                    }
                    PermissionRow(title: "Notifications", detail: demo ? "Allowed" : notificationText, ok: demo || notifications.authorizationStatus == .authorized) {
                        if notifications.authorizationStatus == .notDetermined {
                            Task { await notifications.requestAuthorization() }
                        } else {
                            openSettings()
                        }
                    }
                    LabeledContent("Barometer", value: demo || barometer.isAvailable ? "Available" : "Not available")
                    LabeledContent("Widget data sharing", value: demo || AppConfig.store.isUsingAppGroup ? "App Group OK" : "App Group missing")
                } header: {
                    Text("Permissions")
                } footer: {
                    Text("Location “Always” lets iOS wake the app when you arrive at your garage. Motion & Fitness tells driving from walking and gives access to the barometer. Nothing leaves your iPhone.")
                }

                Section("Notifications") {
                    Toggle("Parking saved", isOn: setting(\.notifyOnParkingSaved))
                    Toggle("Floor needs confirmation", isOn: setting(\.notifyOnLowConfidence))
                    Toggle("Garage arrival", isOn: setting(\.notifyOnGarageArrival))
                }

                Section("Help") {
                    NavigationLink("Add the Home Screen widget") { WidgetHelpView() }
                    NavigationLink("How detection works & battery") { HowItWorksView() }
                    NavigationLink("Preview widget designs") { WidgetGalleryView(page: 0) }
                }

                Section {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                } footer: {
                    Text("No account, no servers, no tracking. All data is stored on this iPhone.")
                }
            }
            .navigationTitle("Settings")
            .task {
                await notifications.refreshAuthorization()
                motion.refreshAuthorization()
            }
        }
    }

    private var demo: Bool { AppConfig.isDemoMode }

    private func setting<T>(_ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(get: { model.settings[keyPath: keyPath] },
                set: { value in model.updateSettings { $0[keyPath: keyPath] = value } })
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    private var locationText: String {
        switch location.authorizationStatus {
        case .authorizedAlways: return "Always"
        case .authorizedWhenInUse: return "While Using — tap to allow Always"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not asked"
        @unknown default: return "Unknown"
        }
    }

    private var motionText: String {
        switch motion.authorizationStatus {
        case .authorized: return "Allowed"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not asked"
        @unknown default: return "Unknown"
        }
    }

    private var notificationText: String {
        switch notifications.authorizationStatus {
        case .authorized, .provisional, .ephemeral: return "Allowed"
        case .denied: return "Denied"
        case .notDetermined: return "Not asked"
        @unknown default: return "Unknown"
        }
    }
}

struct PermissionRow: View {
    var title: String
    var detail: String
    var ok: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(ok ? Theme.success : Theme.warning)
                VStack(alignment: .leading) {
                    Text(title).foregroundStyle(.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if !ok { Image(systemName: "chevron.right").foregroundStyle(.tertiary) }
            }
        }
    }
}

struct WidgetHelpView: View {
    var body: some View {
        List {
            Section {
                Label("Touch and hold an empty area of the Home Screen until the apps jiggle.", systemImage: "1.circle.fill")
                Label("Tap Edit (top left), then Add Widget.", systemImage: "2.circle.fill")
                Label("Search for Smart Parking.", systemImage: "3.circle.fill")
                Label("Pick the medium size — it shows the floor largest, with confidence and status.", systemImage: "4.circle.fill")
                Label("Tap Add Widget, then Done.", systemImage: "5.circle.fill")
            }
            Section {
                Text("The widget updates when a parking session is saved or confirmed. iOS controls exactly when widgets refresh, so allow a few seconds. When the floor is uncertain, the medium and large widgets show buttons to confirm it without opening the app. Lock Screen widgets are available too.")
                    .font(.callout)
            }
        }
        .navigationTitle("Widget")
    }
}

struct HowItWorksView: View {
    var body: some View {
        List {
            Section("Automatic detection") {
                Text("When you drive into your garage's arrival radius, iOS wakes the app. It then records the barometer for a few minutes: the pressure change since the entrance tells how far up or down you drove. When you get out and walk (or sit still for 3 minutes), the floor is matched against your calibrated floor heights and saved. The sensors then switch off.")
            }
            Section("What needs the app open") {
                Text("Garage setup and calibration need the app open. Detection, saving, notifications and the widget work in the background, as long as the app has not been force-quit from the App Switcher: iOS does not wake apps the user swiped away until they are opened again.")
            }
            Section("Battery") {
                Text("Outside the garage the app uses only geofencing and significant-change monitoring, which use the cellular/Wi-Fi radios iOS already runs. GPS and the barometer run only during the few minutes of a detection and stop as soon as the floor is saved (hard limit 30 minutes). Expect a blue location indicator while that happens.")
            }
            Section("Accuracy") {
                Text("Calibrate each floor once. Confirming the floor when asked teaches the app your garage over time. Floors at nearly the same height (split levels) or detections where the app woke up late are shown as uncertain rather than guessed.")
            }
        }
        .navigationTitle("How it works")
    }
}
