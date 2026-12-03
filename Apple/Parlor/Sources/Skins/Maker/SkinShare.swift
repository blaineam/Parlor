// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Receives `.parlorskin` / `.deltaskin` files (opened from Files, AirDrop, Messages, or picked in the app).
@Observable
final class SkinInbox: @unchecked Sendable {
    static let shared = SkinInbox()
    /// Result to show the player: set after an import, cleared when dismissed.
    var message: String?
    var lastSkin: Skin?

    /// True for URLs this inbox owns, so the library does not try to read them as games.
    static func owns(_ url: URL) -> Bool { SkinArchive.isSkinFile(url) }

    func handle(_ urls: [URL], store: SkinStore = .shared) {
        var names: [String] = [], failures: [String] = []
        for u in urls {
            do { let s = try store.importSkin(from: u); names.append(s.name); lastSkin = s }
            catch { failures.append(error.localizedDescription) }
        }
        if let f = failures.first { message = f }
        else if !names.isEmpty { message = "Added \(names.joined(separator: ", ")). Pick it under Touch controls and skins." }
    }

    /// Writes the skin to a temp `.parlorskin` the share sheet can send.
    static func exportFile(_ skin: Skin, store: SkinStore = .shared) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("skin-share-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(SkinArchive.fileName(for: skin))
        try store.exportData(skin).write(to: url, options: .atomic)
        return url
    }
}

private struct SkinInboxAlert: ViewModifier {
    @State private var inbox = SkinInbox.shared
    func body(content: Content) -> some View {
        content.alert("Skins", isPresented: Binding(get: { inbox.message != nil }, set: { if !$0 { inbox.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(inbox.message ?? "") }
    }
}
extension View {
    /// Shows the result of opening a skin file. Add once near the root.
    func skinInboxAlert() -> some View { modifier(SkinInboxAlert()) }
}

extension UTType {
    /// `.parlorskin`, declared in the app's Info.plist (see project.yml).
    static let parlorSkin = UTType(exportedAs: "com.blainemiller.parlor.skin", conformingTo: .zip)
}

/// What the share sheet sends: the skin, packed on demand into a `.parlorskin` file.
struct SkinFile: Transferable {
    let skin: Skin
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .parlorSkin) { f in SentTransferredFile(try SkinInbox.exportFile(f.skin)) }
    }
}
