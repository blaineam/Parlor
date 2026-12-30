// swift-tools-version: 5.9
import PackageDescription

// Copy of the Tether relay client (Sources/TetherKit) that Parlor links, with its ping regression test. The full package (demo, all
// tests, the optional Tri-Add FFI xcframework) lives in github.com/blaineam/Tether; the release-macos workflow places this copy
// where project.yml expects it (../../../Tether/swift/TetherKit). Never edit Sources here: run scripts/sync-tetherkit.sh.
// See docs/MACOS-DISTRIBUTION.md.
let package = Package(
    name: "TetherKit",
    platforms: [.iOS(.v17), .macOS(.v14), .tvOS(.v17)],
    products: [.library(name: "TetherKit", targets: ["TetherKit"])],
    targets: [.target(name: "TetherKit"), .testTarget(name: "TetherKitTests", dependencies: ["TetherKit"])])
