// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI

@main
struct ParlorApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(ParlorAppDelegate.self) private var appDelegate   // game-only external display scene (Sources/Capture)
    #endif
    let container: ModelContainer = {
        MainActor.assumeIsolated { ProfileRuntime.model.start() }   // claim this profile's settings before anything reads them
        return SyncConfig.makeContainer()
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
            #if os(tvOS)
            .overlay { ProfileOverlay() }
            #endif
            .onAppear {
                StarterPack.migrateLegacy(in: container.mainContext)
                SyncBootstrap.start(container)
            }
            .task { _ = await Importer.importInbox(into: container.mainContext) }
            .onContinueUserActivity(SyncService.activityType) { SyncService.shared.handleHandoff($0) }
            .preferredColorScheme(.dark)
        }
        .modelContainer(container)
        #if os(macOS)
        .defaultSize(width: 1100, height: 760)
        #endif
    }
}
