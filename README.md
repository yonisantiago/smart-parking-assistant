# Smart Parking Assistant

A native iOS app (SwiftUI) with a Home Screen widget that remembers which floor of your garage you parked on. Drive in, park, walk away: the iPhone notices the arrival, measures how far up or down you drove with the barometer, and saves the floor. The widget shows it, so you never have to open the app.

```
PARKED
P3
Daily Garage
Today · 8:42 AM
```

No account, no backend, no tracking. Everything is stored on the iPhone.

## Contents

- [Screenshots](#screenshots)
- [Status](#status)
- [Build, sign and install](#build-sign-and-install-on-your-iphone)
- [First-time setup in the app](#first-time-setup-in-the-app)
- [Apple Watch](#apple-watch)
- [How detection works](#how-detection-works)
- [What runs in the background](#what-runs-in-the-background-and-what-needs-the-app-open)
- [Architecture](#architecture)
- [Testing](#testing)
- [Known limitations](#known-limitations)
- [Remaining work](#remaining-work)

## Screenshots

Captured automatically in the iPhone simulator by the [Screenshots workflow](.github/workflows/screenshots.yml), using the app's demo mode (sample data). The widget images show the real widget views at Home Screen sizes, rendered inside the app's widget gallery.

| Parked | Floor uncertain | Detecting |
| --- | --- | --- |
| <img src="docs/screenshots/light-01-dashboard-parked.png" width="250"> | <img src="docs/screenshots/light-02-dashboard-uncertain.png" width="250"> | <img src="docs/screenshots/light-03-dashboard-detecting.png" width="250"> |

| Widgets | Large and Lock Screen widgets | Widgets, dark mode |
| --- | --- | --- |
| <img src="docs/screenshots/light-10-widgets-1.png" width="250"> | <img src="docs/screenshots/light-11-widgets-2.png" width="250"> | <img src="docs/screenshots/dark-10-widgets-1.png" width="250"> |

| History | Parking details | Garage setup |
| --- | --- | --- |
| <img src="docs/screenshots/light-04-history.png" width="250"> | <img src="docs/screenshots/light-05-session-detail.png" width="250"> | <img src="docs/screenshots/light-06-garage-editor.png" width="250"> |

| Calibration (two spots on a sloped deck) | Height recording of a parking session | Settings |
| --- | --- | --- |
| <img src="docs/screenshots/light-07-calibration.png" width="250"> | <img src="docs/screenshots/light-12-height-recording.png" width="250"> | <img src="docs/screenshots/light-08-settings.png" width="250"> |

| Dark mode: parked | Dark mode: history | Dark mode: large widget |
| --- | --- | --- |
| <img src="docs/screenshots/dark-01-dashboard-parked.png" width="250"> | <img src="docs/screenshots/dark-04-history.png" width="250"> | <img src="docs/screenshots/dark-11-widgets-2.png" width="250"> |

All screenshots (light and dark) are in [docs/screenshots](docs/screenshots).

## Status

| Area | State |
| --- | --- |
| Garage setup (location, radius, floors, naming schemes, per-floor heights, entrance floor) | Done |
| Calibration workflow (barometer, any order, re-calibration, reset) | Done |
| Geofence arrival and departure, significant-change backup wake-up | Done |
| Floor detection engine (barometer-led Bayesian fusion, confidence, ramps/elevator handling, drift model) | Done, unit-tested |
| Learning from confirmed sessions | Done, unit-tested |
| Parking sessions, history, manual entry and correction, spot number | Done |
| Crash/termination recovery of an in-flight detection | Done |
| Local notifications with "Parked on P3" action buttons | Done |
| Widget: small, medium, large, Lock Screen (circular, rectangular, inline) | Done |
| Interactive widget floor confirmation (App Intents) | Done |
| Siri / Shortcuts "Where did I park?" | Done |
| Apple Watch app, watch face complications, confirm or change the floor from the wrist | Done, not yet tried on a real watch |
| Real-garage field testing | **Not done yet**: needs your iPhone and garage. See [docs/FIELD_TESTING.md](docs/FIELD_TESTING.md) |

The core logic (`Packages/ParkingCore`) is built and tested with `swift test`. The iOS app, widget and Apple Watch app are built for the simulators by GitHub Actions on every push (see `.github/workflows/build.yml`).

## Build, sign and install on your iPhone

You need a Mac with Xcode 16 or newer, and an iPhone on iOS 17 or newer (an iPhone 15 Pro Max is ideal: it has the barometer and the motion coprocessor).

1. **Clone the repository** on your Mac.

2. **Set your signing identity.** Copy the example file and edit it:

   ```sh
   cp Config/Signing.local.xcconfig.example Config/Signing.local.xcconfig
   ```

   - `DEVELOPMENT_TEAM`: your Team ID. In Xcode, open *Settings > Accounts*, add your Apple ID, and select it; the Team ID is shown there (or at developer.apple.com > Membership).
   - `BUNDLE_ID_PREFIX`: any reverse-DNS prefix you own, such as `com.yourname`. Bundle IDs become `com.yourname.smartparking` and `com.yourname.smartparking.widget` (plus `.watchkitapp` and `.watchkitapp.widget` for the Apple Watch app), and the App Group becomes `group.com.yourname.smartparking`.

   This file is git-ignored, so your Team ID never ends up in the repository.

3. **Open the project**: `open SmartParking.xcodeproj`. The project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen). It is committed, so you don't need XcodeGen unless you change `project.yml` (then run `brew install xcodegen && xcodegen generate`).

4. **Check signing.** Select the project, then the `SmartParking` target, *Signing & Capabilities*. Your team should be selected, with the *App Groups* capability showing `group.<your prefix>.smartparking`. Do the same for the `ParkingWidgetExtension`, `SmartParkingWatch` and `SmartParkingWatchWidgetExtension` targets. With automatic signing, Xcode registers the IDs and App Group for you.

5. **Prepare the iPhone.** Connect it by cable, unlock it, and tap *Trust*. Turn on *Settings > Privacy & Security > Developer Mode* and restart when asked.

6. **Run.** Choose your iPhone as the run destination and press Run (⌘R). The first time, iOS may ask you to trust the developer: *Settings > General > VPN & Device Management*, then your Apple ID, then *Trust*.

**Free Apple ID versus paid Developer Program.** With a free (Personal Team) account, apps installed from Xcode stop launching after 7 days and must be re-installed from Xcode. With the paid Apple Developer Program ($99/year) they last a year, and you can use TestFlight. If Xcode reports that App Groups are not available for your team, the app still works, but the widget can't read its data; the app's Settings screen shows "App Group missing" in that case.

## First-time setup in the app

1. **Permissions.** The onboarding asks for Location, Motion & Fitness and Notifications. For automation, Location must be **Always** with **Precise Location** on. iOS first offers "Allow While Using", then asks about "Always" later (the app asks when you save a garage). You can also set it in *Settings > Smart Parking > Location*.
2. **Add your garage** (Garages tab, +) **while standing at the car entrance**, and tap *Use current location*. Set the number of floors, how many are below the entrance, and the naming (P1/P2, B1/G/L1, L1/L2, numbers or custom). Rename floors freely.
3. **Calibrate** (garage screen, *Calibrate floors*). Start on the entrance floor, then go to each floor (walking, stairs, elevator or driving), hold still and tap *Record*. **If a deck slopes, tap + and record its other end too** (near the ramp up and near the ramp down). A few seconds per floor; do it in one go so weather doesn't shift the readings. Floors can be calibrated in any order and on different days (start a later run from any calibrated floor).
4. **Add the widget**: long-press the Home Screen, *Edit > Add Widget*, search "Smart Parking", choose **Medium**.
5. **Don't force-quit the app** from the App Switcher. iOS does not wake apps the user swiped away until they are opened again, so detection would silently stop. Leaving it in the background costs no battery.

After that, nothing needs to be opened. When the floor is uncertain you get a notification with buttons for the likely floors, and the widget shows the same buttons.

## Apple Watch

The watch app is optional and installs together with the iPhone app. Detection still runs only on the iPhone (it has the barometer reading from the car ride); the watch shows the result and lets you fix it.

- **Watch face complication** (circular, corner, rectangular, inline) and **Smart Stack widget** showing the floor, for example `P3`, or `P3?` while it needs confirming. Tap it to open the watch app.
- **Watch app**: the floor in large type, the garage and time. When the floor is uncertain, one tap on *Parked on P2 / P3 / P4* confirms it; *Other floor…* and *Change floor* open a list of the garage's floors (top floor first). *Save floor* records a floor by hand if nothing was detected, and *I've left* clears it.
- **Notifications on the wrist.** When your iPhone is locked and the watch is on your wrist, the parking notification appears on the watch with the same *Parked on P3* buttons. Those buttons are handled by the iPhone in the background, so they work even if the watch app isn't open. *Other floor…* opens the floor list on the watch. On Apple Watch Series 9, Ultra 2 and later, a double tap picks the first button (the best guess).

**How it syncs.** WatchConnectivity, directly between your iPhone and watch: no server, no iCloud, and no paid-only capability. After every change the iPhone sends the watch a small copy of the current state (the last few sessions and the garages' floor names, without calibration data). If the complication is on your watch face, parked and uncertain changes are pushed with priority, so the face updates within seconds (watchOS allows about 50 of these a day; this app uses one or two per parking). Changes made on the watch go back to the iPhone right away if it's nearby, or are queued and delivered when it is; the watch shows them immediately either way.

**Installing it.**

1. Pair the watch with the iPhone as usual. On the watch, turn on *Settings > Privacy & Security > Developer Mode* (it appears after Xcode has seen the watch once; keep the watch on its charger, unlocked and near the Mac the first time, which can take a few minutes).
2. In Xcode, check signing for the `SmartParkingWatch` and `SmartParkingWatchWidgetExtension` targets as in step 4 above.
3. Run the `SmartParking` scheme on your iPhone. The watch app installs automatically if *Automatic App Install* is on in the iPhone's Watch app; otherwise open the Watch app on the iPhone, scroll to *Smart Parking* and tap *Install*. To debug the watch app itself, run the `SmartParkingWatch` scheme with your watch as the destination.
4. Long-press the watch face, *Edit*, *Complications*, and choose *Smart Parking*.

**With a free Apple ID**, the watch app expires after 7 days like the iPhone app; re-running from Xcode refreshes both. A free account can only register 10 new app IDs per week, and the watch adds 2 to the 2 the iPhone app already uses, so the first install uses 4. If Xcode says you've hit the limit, wait a few days or reuse an existing prefix rather than changing `BUNDLE_ID_PREFIX`.

## How detection works

```
 geofence entry ──► recently driving? ──no──► ignore (e.g. walking back to the car)
 (iOS wakes app)         │yes
                         ▼
   start: location updates (keeps the app alive), barometer ~1 Hz, activity recognition
                         │
   baseline = barometer reading when the car is within the entrance radius
                         │
   record trace: pressure, relative altitude, GPS, motion state  ──► checkpoint every 15 s
                         │
   ParkDetector: driving → stopped → walking ≥ 20 s (or still ≥ 3 min)
     (step counter for the first steps; height changes count as driving even
      when iOS labels a slow ramp crawl as "stationary")
                         │
   parked height = last flat stretch (car at rest) before your first steps − baseline
                         │   (ramps are sloped and never qualify; walking, stairs and
                         ▼    any elevator-speed movement after the stop are cut off)
   FloorDetectionEngine: likelihood per floor height range × weak history prior
                         │
        confidence ≥ 80% ──► "Parked on P3" (auto-detected)
        otherwise       ──► "Floor uncertain — tap to confirm" + notification buttons
                         │
   stop all sensors, save session, reload widget
```

Key design decisions:

- **The barometer measures height differences, never absolute height.** Absolute pressure changes with the weather by the equivalent of hundreds of metres, so it can't be compared across days. Each detection zeroes itself at the garage entrance, and floor references are stored as heights relative to the entrance floor. Over the few minutes of a detection, weather drift is small (modelled as 0.06 m/min of extra uncertainty).
- **The floor is measured where the car came to rest, not when iOS says you stopped.** iOS's driving/walking labels lag and often miss slow ramp driving, so the app looks back from your first steps (step counter) for the last stretch where the height stayed flat. Ramps never qualify because they slope, and stairs, walking and elevator rides come after the cut-off. Phone placement (mount, charger, seat, pocket) doesn't matter.
- **Floors are height ranges, not points.** Many garages have decks that slope toward the next ramp, so one floor can span 1–2 m. Calibrate both ends of a sloped deck and every spot on it counts as that floor; only the gap between decks (on a ramp) is ambiguous, and then you're asked.
- **Floors are not assumed evenly spaced.** Each floor has its own reference range and uncertainty: calibrated (measured), learned (from confirmed sessions), configured (typed in), or a spacing estimate as the last resort.
- **Uncertainty is shown, never hidden.** Split levels or overlapping floors, a late baseline, a reading far from any floor, or a history-only guess all reduce confidence below the auto-accept threshold, so the session is "uncertain" and you're asked. An uncertain floor is never shown as confirmed.
- **It learns.** Each floor you confirm (in the app, widget or notification) adds a measurement for that floor, unless it's an obvious outlier.
- **GPS altitude is supplementary.** It's used only when its vertical accuracy is good (≤ 12 m), which is rare indoors, so in practice the barometer decides.

## What runs in the background and what needs the app open

| Feature | Runs without opening the app? | Notes |
| --- | --- | --- |
| Arrival detection (geofence) | Yes | Needs Location "Always". iOS wakes the app; not after a force-quit. Geofence events can be delayed by up to a minute or two, especially with weak signal. |
| Backup wake-up (significant location change) | Yes | Cell/Wi-Fi based, coarse; catches arrivals the geofence missed. |
| Barometer and activity recording during a detection | Yes, for its duration | Kept alive by active location updates (blue indicator shows). `CMAltimeter` itself cannot wake or run a suspended app. Limited to 30 minutes per detection. |
| Floor estimation and saving | Yes | |
| Notifications and their floor buttons | Yes | |
| Widget display and refresh | Yes | WidgetKit decides when to redraw; usually within seconds of a change, never guaranteed. |
| Widget floor confirmation buttons | Yes | Runs the App Intent without opening the app. |
| Recovering a detection after iOS terminated the app | Partly | The saved trace is analysed at the next launch or background refresh. If the trace stops before the park moment, the result is marked uncertain. |
| Garage setup and calibration | No, app open | Calibration reads the barometer live. |
| Departure detection | Yes | Only a departure by car ends a session; walking out of the radius does not. |

## Architecture

```
SmartParking (app target)              ParkingWidgetExtension
  App/Sources/Services/*  ─┐              Widget/Sources/ParkingWidget.swift
  App/Sources/Views/*      ├─ Shared/ (AppConfig, Theme, App Intents) ─┤
  App/Sources/Support/*   ─┘                                            │
                 └──────────── ParkingCore (Swift package) ◄────────────┘
                 models · JSON store in App Group · detection engine · widget state
```

| Component | File | Role |
| --- | --- | --- |
| LocationManager | `App/Sources/Services/LocationManager.swift` | Geofences (`CLCircularRegion`), significant changes, short location bursts with `CLBackgroundActivitySession` |
| MotionSensorManager | `App/Sources/Services/MotionSensorManager.swift` | `CMMotionActivityManager` live updates and history queries |
| BarometerManager | `App/Sources/Services/BarometerManager.swift` | `CMAltimeter` relative altitude, pressure, absolute altitude |
| FloorDetectionEngine | `Packages/ParkingCore/.../FloorDetectionEngine.swift` | Fusion, floor probabilities, confidence; `DetectionAnalyzer` runs the whole pipeline |
| Park detection, trace analysis | `ParkDetector.swift`, `AltitudeTrace.swift` | When the car stopped; ramps, elevators, baseline |
| GarageCalibrationManager | `App/Sources/Services/GarageCalibrationManager.swift` + `CalibrationRun.swift` | Calibration workflow |
| ParkingSessionManager | `App/Sources/Services/ParkingSessionManager.swift` | Confirm, correct, manual entry, delete |
| ParkingDetectionCoordinator | `App/Sources/Services/ParkingDetectionCoordinator.swift` | The automation: arrival → recording → finalize → notify; recovery |
| WidgetDataManager | `App/Sources/Services/WidgetDataManager.swift` | `WidgetCenter.shared.reloadAllTimelines()` after every change |
| NotificationManager | `App/Sources/Services/NotificationManager.swift` | Local notifications with floor action buttons |
| GarageManager | `App/Sources/Services/GarageManager.swift` | Garage CRUD, keeps geofences in sync |
| Storage | `Packages/ParkingCore/.../ParkingStore.swift` | One JSON document in the App Group container |
| WatchSyncManager | `App/Sources/Services/WatchSyncManager.swift` + `WatchSync.swift` | Sends the state to the Apple Watch, applies floor confirmations from it |
| Watch app | `Watch/App/Sources/*`, `Watch/Widget/Sources/WatchComplication.swift` | Watch UI, its own copy of the data, complications |

**Storage choice.** The data is tiny (a few garages, at most 500 sessions) and is written by three processes: the app, the widget extension and App Intents. A single JSON file with atomic writes and `NSFileCoordinator` is simpler and more robust across processes than SwiftData or Core Data here, needs no migrations framework, and lets the same code run in Linux unit tests. A corrupt file is backed up rather than silently discarded.

**Swift language mode.** The targets compile in Swift 5 language mode, to avoid strict-concurrency churn across Xcode versions. Managers are `@MainActor`.

## Testing

- **Unit tests** (run anywhere with Swift 5.9+): `cd Packages/ParkingCore && swift test`. 35 tests. The field scenarios reproduce real-world reports: ramps that iOS labels as "stationary", a walking label that lags 12 s, the phone on a stand picked up 45 s after parking, a short walk straight into an elevator, stairs right after parking, parking at either end of a sloped deck, and the ambiguous gap between decks. The previous algorithm failed 5 of these 9 scenarios; the current one passes all. The other tests cover simulated drives to every floor of an unevenly spaced garage, elevator rides after parking, weather drift, a missing GPS baseline, split levels, outliers, history-only guesses, short stops at the barrier, walking without driving, the shared store, the widget display states, deep links, duplicate prevention, drive-throughs, calibration runs, floor naming and the Apple Watch sync (trimmed payload, commands from the watch, merging).
- **CI**: every push runs the unit tests on Linux and builds the app and widget for the iOS Simulator, and the Apple Watch app and complications for the watchOS Simulator, on macOS.
- **Field testing**: [docs/FIELD_TESTING.md](docs/FIELD_TESTING.md) lists the real-garage scenarios from the spec (ramps up and down, elevators, losing GPS, suspended or terminated app, restarts, stale widget) with what should happen in each.

## Known limitations

- **Force-quitting the app disables automation** until it's opened again (iOS policy, confirmed again on iOS 26).
- **Arrival wake-ups can be late.** If iOS wakes the app after you've already driven up a ramp, the baseline can't be taken at the entrance. The app then uses the closest reliable GPS point and adds uncertainty, so the result will often be "uncertain" rather than wrong.
- **The blue location indicator appears** for the few minutes of each detection. That's the price of keeping the barometer running in the background; iOS offers no quieter way.
- **The first days rely on calibration.** Uncalibrated floors use the configured heights with wide uncertainty, so expect more "please confirm" prompts until you calibrate or confirm a few sessions.
- **Widget refresh timing is up to iOS.** The app requests a reload after every change; the widget also rolls over by itself (detecting → timeout, parked → "last parked" after 16 hours) through its timeline.
- **Barometer disturbances.** Opening a car door or sudden HVAC pressure changes can cause small spikes; the median over 20 seconds absorbs most of them.
- Tesla integration isn't used, as specified; the app works with any car.

## Remaining work

- Field-test in your garage and tune thresholds (walking confirmation 20 s, stationary 3 min, auto-accept 80%) from real recordings: each session's detail screen shows its height chart and exports it as CSV.
- A Live Activity for "Detecting parking floor…" on the Lock Screen (optional).
- App Store items if you ever publish it: privacy manifest, App Store screenshots, a proper icon.
