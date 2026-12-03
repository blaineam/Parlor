// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI

@main
struct ParlorApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(ParlorAppDelegate.self) private var appDelegate   // game-only external display scene (Sources/Capture)
    #endif
    let container: ModelContainer = {
        do { return try ModelContainer(for: Game.self) } catch { fatalError("Library failed to open: \(error)") }
    }()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .onAppear { Importer.seedDemoContent(into: container.mainContext) }
                .task { _ = await Importer.importInbox(into: container.mainContext) }
                .preferredColorScheme(.dark)
        }
        .modelContainer(container)
    }
}
