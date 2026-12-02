// swift-tools-version:5.9
// ORBIT Spatial core and Ears core: the pure-Swift halves of ORBIT Spatial (math, filters, gestures, world model)
// and of the AirPods features (head gestures, Halo, Talk Meter, turn-taking), built as a
// package only so CI can unit-test it on the Mac runner (`swift test`). The app compiles the same files directly
// (project.yml includes Orbit/), so nothing here is a dependency of the app.
import PackageDescription

let package = Package(
    name: "OrbitSpatialCore",
    platforms: [.macOS(.v13), .iOS(.v17)],
    targets: [
        .target(name: "SpatialCore", path: "Orbit/App/Spatial/Core"),
        .testTarget(name: "SpatialCoreTests", dependencies: ["SpatialCore"], path: "OrbitTests/SpatialCore"),
        // ORBIT 3.0 phase 2 (ears): head gestures, Halo's ring, Talk Meter, turn-taking, street bearings
        .target(name: "EarsCore", path: "Orbit/App/Ears/Core"),
        .testTarget(name: "EarsCoreTests", dependencies: ["EarsCore"], path: "OrbitTests/EarsCore"),
        // ORBIT 3.0 phase 3 (Studio): VIN check digit, take quality, Repeat-After-Me timeline, shot plans
        .target(name: "StudioCore", path: "Orbit/App/Studio/Core"),
        .testTarget(name: "StudioCoreTests", dependencies: ["StudioCore"], path: "OrbitTests/StudioCore"),
        // ORBIT 3.0 phase 4 (Hunt): CCB numbers, banners, plate filter, send throttle, burst text vote
        .target(name: "HuntCore", path: "Orbit/App/Hunt/Core"),
        .testTarget(name: "HuntCoreTests", dependencies: ["HuntCore"], path: "OrbitTests/HuntCore"),
        // ORBIT 3.0 #17 Bio Mode: the camera pulse (CHROM), stress against your own calm, the breathing reset
        .target(name: "BioCore", path: "Orbit/App/Bio/Core"),
        .testTarget(name: "BioCoreTests", dependencies: ["BioCore"], path: "OrbitTests/BioCore"),
    ]
)
