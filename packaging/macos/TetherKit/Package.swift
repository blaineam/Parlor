// swift-tools-version: 5.9
import PackageDescription

// Library-only copy of the Tether relay client (Sources/TetherKit) that Parlor links. The full package (demo, tests, the optional
// Tri-Add FFI xcframework) lives in the owner's private Tether checkout, which GitHub runners cannot reach; the release-macos
// workflow places this copy where project.yml expects it (../../../Tether/swift/TetherKit). See docs/MACOS-DISTRIBUTION.md.
let package = Package(
    name: "TetherKit",
    platforms: [.iOS(.v17), .macOS(.v14), .tvOS(.v17)],
    products: [.library(name: "TetherKit", targets: ["TetherKit"])],
    targets: [.target(name: "TetherKit"), .testTarget(name: "TetherKitTests", dependencies: ["TetherKit"])])
