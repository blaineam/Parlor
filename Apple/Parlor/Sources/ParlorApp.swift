// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI

@main
struct ParlorApp: App {
    let container: ModelContainer = {
        do { return try ModelContainer(for: Game.self) } catch { fatalError("Library failed to open: \(error)") }
    }()

    init() {
        PFont.registerFonts()
        #if os(macOS)
        ScreenshotHooks.scheduleMacSnapshot()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let g = SystemsGallery.requested { SystemsGallery.view(g) } else if let screen = DebugScreen.requested { DebugScreen.view(screen) } else { RootView() }
            }
            .onAppear { StarterPack.migrateLegacy(in: container.mainContext) }
            .task { _ = await Importer.importInbox(into: container.mainContext) }
            .preferredColorScheme(.dark)
        }
        .modelContainer(container)
        #if os(macOS)
        .defaultSize(width: 1100, height: 760)
        #endif
    }
}
