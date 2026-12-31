// Parlor QA: the Rust host/netplay/mirror/desktop/remote crates, the Apple app's logic and unit tests on a simulator,
// and the Android app's unit tests.
export default {
  name: 'Parlor',
  suites: {
    cargo: { type: 'cargo', cwd: '.', args: ['--workspace', '--no-fail-fast'], lease: 'build', description: 'parlor-host, netplay, mirror, desktop, remote', tags: ['regression'] },
    // What is for sale: every purchase on the plans screen, buying and restoring, nothing sold twice, plan sharing, the ids that must
    // match App Store Connect, and the nine-language copy. Fast; also part of `ios`.
    lifetime: {
      type: 'xcodebuild-test',
      project: 'Apple/Parlor/Parlor.xcodeproj', scheme: 'Parlor',
      destination: 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0',
      xcodegen: true,
      extraArgs: ['-only-testing:ParlorTests/PlansStoreTests', '-only-testing:ParlorTests/PlansStoreKitTests', '-only-testing:ParlorTests/ClubStoreTests',
        '-only-testing:ParlorTests/PackStoreTests', '-only-testing:ParlorTests/LifetimeUnlockTests', '-collect-test-diagnostics', 'never'],
      description: 'Plans screen: purchases, plan sharing, lifetime and offer codes',
      tags: ['regression'],
    },
    'review-shot': {
      type: 'xcodebuild-test',
      project: 'Apple/Parlor/Parlor.xcodeproj', scheme: 'ParlorPlansUI',
      destination: 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0',
      xcodegen: true,
      extraArgs: ['-only-testing:ParlorPlansUITests/ReviewShotUITests', '-collect-test-diagnostics', 'never'],
      description: 'App Review pictures: the plans screen once for each of the 11 purchases, with that one selected',
    },
    'plans-ui': {
      type: 'xcodebuild-test',
      project: 'Apple/Parlor/Parlor.xcodeproj', scheme: 'ParlorPlansUI',
      destination: 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0',
      xcodegen: true,
      extraArgs: ['-only-testing:ParlorPlansUITests/PlansUITests', '-collect-test-diagnostics', 'never'],
      description: 'The plans screen driven by touch: opens on the club, terms and links, the free color pack, from Settings and back',
      tags: ['regression'],
    },
    ios: {
      type: 'xcodebuild-test',
      project: 'Apple/Parlor/Parlor.xcodeproj', scheme: 'Parlor',
      destination: 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0',
      xcodegen: true,
      description: 'ParlorTests + ParlorLogicTests (policies, registry, catalogs, import/identify) on the simulator',
      tags: ['regression'],
    },
    // Compile-only gates for the other Apple platforms (the app's logic is covered by `ios`): the plans screens are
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
