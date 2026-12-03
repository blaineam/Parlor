// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Glue between the player's Online play choices and a game that is about to start (called from PlayerSession.start, before the core opens).
// With networking off (the default) this only makes sure the nickname variable is gone and hands back the explicit "off" options.
import Foundation

enum OnlineLauncher {
    /// Name of the environment variable the Rust host reads to answer libretro's GET_USERNAME. Set only while online play is on.
    static let nicknameVariable = "PARLOR_NICKNAME"

    /// True when a core of `system` is installed in this build.
    static func coreInstalled(_ s: OnlineSystem) -> Bool { s.coreIDs.contains { CoreInfo.byID($0)?.isAvailable == true } }

    static func prepare(core: String, store: OnlineStore = .shared, systemDir: URL = LibraryPaths.system) -> OnlineLaunch {
        unsetenv(nicknameVariable)
        guard let system = OnlineSystem.system(forCore: core) else { return OnlineLaunch() }
        let profile = store.profile(system)
        let active = store.isActive(system, coreInstalled: true)
        var ip: String?
        if active, system == .psp, let host = OnlineOptions.hostNeedingLookup(profile) {
            // A name the core cannot look up itself: resolve it now (a DNS lookup only, no connection), with a short limit so a bad
            // network never stalls the start. Falls back to the address from the last test.
            ip = resolve(host, within: 2.5) ?? (profile.lastResolved.isEmpty ? nil : profile.lastResolved)
            if let ip { store.setResolved(system, ip) }
        }
        let launch = OnlineOptions.launch(core: core, active: active, profile: profile, nickname: store.nickname, resolvedIPv4: ip)
        if let n = launch.nickname { setenv(nicknameVariable, n, 1) }
        if let line = launch.wfcLine { writeWFC(line, in: systemDir) }
        return launch
    }

    private final class Box: @unchecked Sendable { var value: String? }
    static func resolve(_ host: String, within seconds: Double) -> String? {
        let box = Box(), done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async { box.value = OnlineResolve.ipv4(host); done.signal() }
        return done.wait(timeout: .now() + seconds) == .success ? box.value : nil
    }

    /// melonDS DS lists every `ip="name"` line of `<system>/melonDS DS/wfc.cfg` in its DNS Override option (unverified: the core is not bundled yet).
    static func writeWFC(_ line: String, in systemDir: URL) {
        let dir = systemDir.appendingPathComponent("melonDS DS", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let text = "# Written by Parlor from Online play. Edit the server there, not here.\n\(line)\n"
        try? text.write(to: dir.appendingPathComponent("wfc.cfg"), atomically: true, encoding: .utf8)
    }
}
