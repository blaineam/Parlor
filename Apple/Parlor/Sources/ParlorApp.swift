// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI

@main
struct ParlorApp: App {
    let container: ModelContainer = SyncConfig.makeContainer()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .onAppear {
                    Importer.seedDemoContent(into: container.mainContext)
                    SyncBootstrap.start(container)
                }
                .task { _ = await Importer.importInbox(into: container.mainContext) }
                .onContinueUserActivity(SyncService.activityType) { SyncService.shared.handleHandoff($0) }
                .preferredColorScheme(.dark)
        }
        .modelContainer(container)
    }
}
