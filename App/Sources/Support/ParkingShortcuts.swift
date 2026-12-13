import AppIntents

/// Siri / Shortcuts / Spotlight phrases. Works without opening the app.
struct ParkingShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: WhereDidIParkIntent(),
            phrases: [
                "Where did I park in \(.applicationName)",
                "Which floor did I park on in \(.applicationName)",
                "\(.applicationName) floor",
            ],
            shortTitle: "Where Did I Park?",
            systemImageName: "car.fill"
        )
    }
}
