// swift-tools-version:5.9
// ORBIT Spatial core: the pure-Swift half of ORBIT Spatial (math, filters, gestures, world model), built as a
// package only so CI can unit-test it on the Mac runner (`swift test`). The app compiles the same files directly
// (project.yml includes Orbit/), so nothing here is a dependency of the app.
import PackageDescription

let package = Package(
    name: "OrbitSpatialCore",
    platforms: [.macOS(.v13), .iOS(.v17)],
    targets: [
        .target(name: "SpatialCore", path: "Orbit/App/Spatial/Core"),
        .testTarget(name: "SpatialCoreTests", dependencies: ["SpatialCore"], path: "OrbitTests/SpatialCore"),
    ]
)
