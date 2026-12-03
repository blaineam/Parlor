// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI

@main
struct ParlorApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(ParlorAppDelegate.self) private var appDelegate   // game-only external display scene (Sources/Capture)
    #endif
    let container: ModelContainer = SyncConfig.makeContainer()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .onAppear {
                    StarterPack.migrateLegacy(in: container.mainContext)
                    SyncBootstrap.start(container)
                }
                .task { _ = await Importer.importInbox(into: container.mainContext) }
                .onContinueUserActivity(SyncService.activityType) { SyncService.shared.handleHandoff($0) }
                .preferredColorScheme(.dark)
        }
        .modelContainer(container)
    }
}
