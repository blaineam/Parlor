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
                    StarterPack.migrateLegacy(in: container.mainContext)
                    SyncBootstrap.start(container)
                }
                .task { _ = await Importer.importInbox(into: container.mainContext) }
                .onContinueUserActivity(SyncService.activityType) { SyncService.shared.handleHandoff($0) }
                #if DEBUG && os(macOS)
                .task { await DebugImport.runIfRequested(container.mainContext) }
                #endif
                .preferredColorScheme(.dark)
        }
        .modelContainer(container)
    }
}

#if DEBUG && os(macOS)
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
