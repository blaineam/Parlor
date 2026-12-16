// swift-tools-version:5.9
// Fast host-side test lane for the pure sync logic (no Rust, no simulator): `swift test` in Apple/Parlor.
// The app itself is built by Parlor.xcodeproj; this package only compiles Sources/Sync/Core, Sources/Club/Core and Sources/RomM/Core.
import PackageDescription

let package = Package(
    name: "ParlorSync",
    platforms: [.macOS(.v14), .iOS(.v17), .tvOS(.v17)],
    targets: [
        .target(name: "ParlorSyncCore", path: "Sources/Sync/Core",
                swiftSettings: [.unsafeFlags(["-warnings-as-errors"])]),
        .target(name: "ParlorClubCore", path: "Sources/Club/Core",
                swiftSettings: [.unsafeFlags(["-warnings-as-errors"])]),
        .target(name: "ParlorRommCore", path: "Sources/RomM/Core",
                swiftSettings: [.unsafeFlags(["-warnings-as-errors"])]),
        .testTarget(name: "ParlorRommTests", dependencies: ["ParlorRommCore"], path: "Tests/RommTests"),
        .testTarget(name: "ParlorClubTests", dependencies: ["ParlorClubCore"], path: "Tests/ClubTests"),
        .testTarget(name: "ParlorSyncTests", dependencies: ["ParlorSyncCore"], path: "Tests/SyncTests"),
    ]
)
