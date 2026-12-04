// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import SwiftData

/// Wires the sync service to the SwiftData library (one call from the app entry point).
@MainActor
enum SyncBootstrap {
    private static var started = false
    static func start(_ container: ModelContainer) {
        guard !started else { return }
        started = true
        let ctx = container.mainContext
        SyncService.shared.configure(
            library: {
                ((try? ctx.fetch(FetchDescriptor<Game>())) ?? []).map {
                    GameInfo(id: $0.id.uuidString, title: $0.title, systemID: $0.systemID, fileName: $0.fileName, coreTag: AutosavePolicy.stateTag(core: $0.coreID),
                             romPresent: $0.romURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? true,
                             romFolder: $0.romFolder, coverFileName: $0.coverFileName, lastPlayedAt: $0.lastPlayedAt)
                }
            },
            dedupe: { LibraryDedupe.run(ctx) })
        let games: @MainActor () -> [GameInfo] = {
            ((try? ctx.fetch(FetchDescriptor<Game>())) ?? []).map {
                GameInfo(id: $0.id.uuidString, title: $0.title, systemID: $0.systemID, fileName: $0.fileName, coreTag: AutosavePolicy.stateTag(core: $0.coreID),
                         romPresent: $0.romURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? true,
                         romFolder: $0.romFolder, coverFileName: $0.coverFileName, lastPlayedAt: $0.lastPlayedAt)
            }
        }
        MirrorService.shared.configure(library: games)
        SettingsSync.shared.start()
        SyncService.shared.start()
        MirrorService.shared.start()
    }
}
