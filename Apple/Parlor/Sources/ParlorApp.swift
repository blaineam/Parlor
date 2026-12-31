// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI

@main
struct ParlorApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(ParlorAppDelegate.self) private var appDelegate   // game-only external display scene (Sources/Capture)
    #elseif os(tvOS)
    @UIApplicationDelegateAdaptor(ParlorTVAppDelegate.self) private var appDelegate   // silent pushes from the iCloud subscription (Sources/Sync/App/SyncPush.swift)
    #elseif os(macOS)
    @NSApplicationDelegateAdaptor(ParlorMacAppDelegate.self) private var appDelegate
    #endif
    @Environment(\.scenePhase) private var scenePhase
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
                StarterPack.repairCovers(in: container.mainContext)
                SyncBootstrap.start(container)
                Task { try? await Task.sleep(for: .seconds(20)); StorageService.shared.runAutoRule() }
            }
            .task { PackStore.shared.start(); ClubStore.shared.start() }
            .task {
                Importer.purgeDocumentsImportedAsGames(from: container.mainContext)
                #if DEBUG
                if ProcessInfo.processInfo.environment["PARLOR_DATA_ROOT"] != nil { return }   // scratch runs never sweep the real Documents folder
                #endif
                _ = await Importer.importInbox(into: container.mainContext)
            }
            .onContinueUserActivity(SyncService.activityType) { SyncService.shared.handleHandoff($0) }
            #if DEBUG
            .task { await DebugImport.runIfRequested(container.mainContext) }
            .onAppear { DebugClub.applyIfRequested() }
            #endif
            .preferredColorScheme(.dark)
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await PackStore.shared.refresh(); await ClubStore.shared.refresh() } } }   // packs, club and Player Won: re-check on foreground
        #if os(macOS)
        .defaultSize(width: 1100, height: 760)
        #endif
    }
}

#if DEBUG
/// Debug builds only (they are not sandboxed): `Parlor --import-folder <path>` imports a folder without the picker and
/// writes a per-entry status report to `--import-report <file>` (outside any repository; may name files).
enum DebugImport {
    @MainActor static func runIfRequested(_ context: ModelContext) async {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--import-folder"), args.count > i + 1 else { return }
        let progress = ImportProgress()
        let r = await Importer.importFiles([URL(fileURLWithPath: args[i + 1])], into: context, progress: progress)
        if let j = args.firstIndex(of: "--import-report"), args.count > j + 1 {
            var out = "added \(r.added.count), duplicates \(r.duplicates), not imported \(r.reasons.count)\n"
            for item in progress.items { out += "\(item.name)\t\(item.status)\n" }
            try? out.write(toFile: args[j + 1], atomically: true, encoding: .utf8)
        }
        if args.contains("--exit-after-import") { exit(0) }
    }
}
#endif
