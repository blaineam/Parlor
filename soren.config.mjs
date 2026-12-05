// Parlor QA: the Rust host/netplay/mirror/desktop/remote crates, the Apple app's logic and unit tests on a simulator,
// and the Android app's unit tests.
export default {
  name: 'Parlor',
  suites: {
    cargo: { type: 'cargo', cwd: '.', args: ['--workspace', '--no-fail-fast'], lease: 'build', description: 'parlor-host, netplay, mirror, desktop, remote', tags: ['regression'] },
    ios: {
      type: 'xcodebuild-test',
      project: 'Apple/Parlor/Parlor.xcodeproj', scheme: 'Parlor',
      destination: 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0',
      xcodegen: true,
      description: 'ParlorTests + ParlorLogicTests (policies, registry, catalogs, import/identify) on the simulator',
      tags: ['regression'],
    },
    android: { type: 'gradle', cwd: 'Android/Parlor', unit: 'testDebugUnitTest', lease: 'build', description: 'Android unit tests', tags: ['regression'] },
  },
  release: { requireGreen: ['cargo', 'ios'] },
};
