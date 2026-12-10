// SPDX-License-Identifier: AGPL-3.0-or-later
import TVServices

/// Apple TV Top Shelf: the player's own recent and favorite games, read from the App Group the app writes. Selecting a game opens
/// Parlor through `neonparlor://play?id=...`. With nothing to show (new install, group unavailable) it returns nil and the
/// system shows the static Top Shelf image from the app's asset catalog.
final class ContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent(completionHandler: @escaping (TVTopShelfContent?) -> Void) {
        guard let dir = TopShelfShared.directory, let snap = TopShelfShared.read(from: dir), !snap.isEmpty else { return completionHandler(nil) }
        let images = TopShelfShared.imagesDirectory(in: dir)
        let specs = TopShelfContentModel.sections(from: snap) { name in
            let u = images.appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: u.path) ? u : nil
        }
        guard !specs.isEmpty else { return completionHandler(nil) }
        let sections = specs.map { spec -> TVTopShelfItemCollection<TVTopShelfSectionedItem> in
            let items = spec.entries.map { e -> TVTopShelfSectionedItem in
                let item = TVTopShelfSectionedItem(identifier: e.action.absoluteString)
                item.title = e.title
                item.imageShape = .square
                if let f = e.imageFile { item.setImageURL(f, for: .screenScale1x); item.setImageURL(f, for: .screenScale2x) }
                item.playAction = TVTopShelfAction(url: e.action)
                item.displayAction = TVTopShelfAction(url: e.action)
                return item
            }
            let c = TVTopShelfItemCollection(items: items)
            c.title = spec.title
            return c
        }
        completionHandler(TVTopShelfSectionedContent(sections: sections))
    }
}
