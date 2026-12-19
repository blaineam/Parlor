// Parlor QA: the Rust host/netplay/mirror/desktop/remote crates, the Apple app's logic and unit tests on a simulator,
// and the Android app's unit tests.
export default {
  name: 'Parlor',
  suites: {
    cargo: { type: 'cargo', cwd: '.', args: ['--workspace', '--no-fail-fast'], lease: 'build', description: 'parlor-host, netplay, mirror, desktop, remote', tags: ['regression'] },
    // Ultimate Lifetime + Redeem offer code: ids that must match App Store Connect, Ultimate-only, the card hidden until the
    // store returns the product, and the nine-language copy. Fast; also part of `ios`.
    lifetime: {
      type: 'xcodebuild-test',
      project: 'Apple/Parlor/Parlor.xcodeproj', scheme: 'Parlor',
      destination: 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0',
      xcodegen: true,
      extraArgs: ['-only-testing:ParlorTests/LifetimeUnlockTests', '-collect-test-diagnostics', 'never'],
      description: 'Ultimate Lifetime card + offer-code plumbing (LifetimeUnlockTests)',
      tags: ['regression'],
    },
    'review-shot': {
      type: 'xcodebuild-test',
      project: 'Apple/Parlor/Parlor.xcodeproj', scheme: 'Parlor',
      destination: 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0',
      xcodegen: true,
      extraArgs: ['-only-testing:ParlorTests/LifetimeReviewShotTests', '-collect-test-diagnostics', 'never'],
      description: 'App Review screenshot of the Ultimate Lifetime purchase, from the StoreKit file',
    },
    ios: {
      type: 'xcodebuild-test',
      project: 'Apple/Parlor/Parlor.xcodeproj', scheme: 'Parlor',
      destination: 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0',
      xcodegen: true,
      description: 'ParlorTests + ParlorLogicTests (policies, registry, catalogs, import/identify) on the simulator',
      tags: ['regression'],
    },
    // Compile-only gates for the other Apple platforms (the app's logic is covered by `ios`): the Neon Club and pack screens are
    // cross-platform SwiftUI, and a missing symbol on macOS or tvOS only shows up when that platform is built.
    mac: {
      type: 'xcodebuild-test', action: 'build',
      project: 'Apple/Parlor/Parlor.xcodeproj', scheme: 'ParlorMac',
      destination: 'platform=macOS',
      xcodegen: true,
      description: 'ParlorMac builds (compile only)',
      tags: ['regression'],
    },
    tvos: {
      type: 'xcodebuild-test', action: 'build',
      project: 'Apple/Parlor/Parlor.xcodeproj', scheme: 'ParlorTV',
      destination: 'generic/platform=tvOS Simulator',
      xcodegen: true,
      description: 'ParlorTV builds for the tvOS Simulator (compile only)',
      tags: ['regression'],
    },
    android: { type: 'gradle', cwd: 'Android/Parlor', unit: 'testDebugUnitTest', lease: 'build', description: 'Android unit tests', tags: ['regression'] },
  },
  release: { requireGreen: ['cargo', 'ios', 'lifetime', 'mac', 'tvos'] },
};
