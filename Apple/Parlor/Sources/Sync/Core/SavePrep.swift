// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Getting a game's cloud saves onto this device BEFORE the core starts, and saying so when one cannot be used.
/// The player used to start without waiting: a game opened from its tile (not the Continue shelf) loaded the battery save
/// and the auto-resume state from whatever the last sync pass had already delivered, so a fresh Apple TV started from the
/// beginning with the real saves still in iCloud. `run` is the gate: fetch SRAM + auto state (bounded wait), then report.
struct SavePrepResult: Equatable, Sendable {
    var fetched: [ItemID] = []
    /// One line for the player when a cloud save exists but could not be applied here (nil = nothing to say).
    var notice: String?
}

/// A save state held in the cloud, for the slot list.
struct CloudSlot: Equatable, Sendable {
    var slot: Int
    var deviceName: String
    var modifiedAt: Date
    var size: Int
    var coreTag: String
}

enum SavePrep {
    static func slots(remote: [SyncEntry], gameID: String) -> [CloudSlot] {
        remote.compactMap { e in
            guard e.id.gameID == gameID, !e.id.isAlt, case .state(let n) = e.id.kind else { return nil }
            return CloudSlot(slot: n, deviceName: e.deviceName, modifiedAt: e.modifiedAt, size: e.size, coreTag: e.coreTag)
        }.sorted { $0.slot < $1.slot }
    }

    /// Why a state with `stored` cannot be loaded by a core whose tag is `current`; nil when it can.
    static func incompatibility(stored: String, current: String, device: String) -> String? {
        if stored.isEmpty || stored == current { return nil }
        let from = device.isEmpty ? "another device" : device
        return "The save from \(from) was made by a different core version (\(stored), this device runs \(current)), so it can't be loaded here."
    }

    /// Items to have locally before launch: the battery save and the auto-resume state (slots download on demand).
    static func launchItems(remote: [SyncEntry], gameID: String) -> [ItemID] {
        var ids: [ItemID] = []
        if remote.contains(where: { $0.id == .sram(gameID) }) { ids.append(.sram(gameID)) }
        if remote.contains(where: { $0.id == .auto(gameID) }) { ids.append(.auto(gameID)) }
        return ids
    }

    /// Fetch what the launch needs and wait for it (at most `timeout` seconds, so a bad connection never blocks play).
    /// `fetch` returns the ids that are on this device afterwards. A cloud save that is incompatible or did not arrive in time
    /// produces a notice; the battery save is fetched either way, so a rejected state still falls back to SRAM.
    static func run(gameID: String, remote: [SyncEntry], coreTag: String, timeout: TimeInterval = 10,
                    fetch: @escaping @Sendable ([ItemID]) async -> [ItemID]) async -> SavePrepResult {
        let want = launchItems(remote: remote, gameID: gameID)
        var out = SavePrepResult()
        if !want.isEmpty {
            let box = Race<[ItemID]>()
            let got: [ItemID]? = await box.first(of: { await fetch(want) }, timeout: timeout)
            out.fetched = got ?? []
        }
        if let auto = remote.first(where: { $0.id == .auto(gameID) }) {
            if let why = incompatibility(stored: auto.coreTag, current: coreTag, device: auto.deviceName) { out.notice = why }
            else if !out.fetched.contains(.auto(gameID)) {
                out.notice = "Your newest save from \(auto.deviceName.isEmpty ? "iCloud" : auto.deviceName) couldn't be downloaded yet, so the game starts from what's on this device."
            }
        }
        return out
    }
}

/// Runs `work` and returns its value, or nil after `timeout` (the work keeps going in the background and is not lost).
final class Race<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var cont: CheckedContinuation<T?, Never>?
    private var done = false
    private func finish(_ v: T?) {
        lock.lock(); let c = cont; let was = done; done = true; cont = nil; lock.unlock()
        if !was { c?.resume(returning: v) }
    }
    func first(of work: @escaping @Sendable () async -> T, timeout: TimeInterval) async -> T? {
        await withCheckedContinuation { (c: CheckedContinuation<T?, Never>) in
            lock.lock(); cont = c; lock.unlock()
            Task { finish(await work()) }
            Task { try? await Task.sleep(for: .seconds(timeout)); finish(nil) }
        }
    }
}
