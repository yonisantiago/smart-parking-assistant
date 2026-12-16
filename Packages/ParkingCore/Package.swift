// swift-tools-version:5.9
import PackageDescription

// ParkingCore holds everything that does not depend on Apple-only frameworks:
// data models, the shared App Group store, the floor detection engine and the
// widget display logic. Keeping it Foundation-only means it is shared by the app,
// the widget extension and App Intents, and its tests run on macOS and Linux.
let package = Package(
    name: "ParkingCore",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [
        .library(name: "ParkingCore", targets: ["ParkingCore"]),
    ],
    targets: [
        .target(name: "ParkingCore"),
        .testTarget(name: "ParkingCoreTests", dependencies: ["ParkingCore"]),
    ]
)
