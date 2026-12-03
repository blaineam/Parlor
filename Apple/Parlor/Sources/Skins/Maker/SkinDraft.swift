// SPDX-License-Identifier: AGPL-3.0-or-later
#if os(iOS)
import Foundation
import Observation

/// The skin being edited: the value, its pictures, the layout on show, selection and undo history.
@Observable
final class SkinDraft {
    struct Snapshot { var skin: Skin; var assets: [String: Data] }
    struct Key: Hashable { var device: SkinDevice; var orientation: SkinOrientation }
    static let screenPrefix = "#screen"

    private(set) var skin: Skin
    private(set) var assets: [String: Data]
    var key: Key
    var selection: String?
    var grid = 10.0
    var snapping = true
    var showSafeArea = true
    private(set) var undo = UndoStack<Snapshot>()
    private var lastKey: String?
    private let original: Skin
    private let originalAssets: [String: Data]
    let isNew: Bool

    init(skin: Skin, assets: [String: Data] = [:], isNew: Bool, device: SkinDevice) {
        self.skin = skin; self.assets = assets; self.original = skin; self.originalAssets = assets; self.isNew = isNew
        key = Key(device: device, orientation: .portrait)
        ensureLayout(key)
    }

    var dirty: Bool { skin != original || assets != originalAssets }
    var canUndo: Bool { undo.canUndo }
    var canRedo: Bool { undo.canRedo }

    // MARK: Layout access

    private func index(_ k: Key) -> Int? { skin.layouts.firstIndex { $0.device == k.device && $0.orientation == k.orientation } }
    private func ensureLayout(_ k: Key) {
        guard index(k) == nil, let src = skin.layouts.first(where: { $0.orientation == k.orientation }) ?? skin.layouts.first else { return }
        let size = k.device == .pad ? (k.orientation == .portrait ? SkinSize(w: 744, h: 1133) : SkinSize(w: 1133, h: 744))
                                    : (k.orientation == .portrait ? SkinSize(w: 390, h: 844) : SkinSize(w: 844, h: 390))
        skin.layouts.append(SkinEditing.adapt(src, to: size, device: k.device, orientation: k.orientation))
    }
    func show(_ k: Key) { ensureLayout(k); key = k; selection = nil; lastKey = nil }

    var layout: SkinLayout { index(key).map { skin.layouts[$0] } ?? skin.layouts[0] }
    var selectedControl: SkinControl? { selection.flatMap { id in layout.controls.first { $0.id == id } } }
    var selectedScreen: Int? {
        guard let s = selection, s.hasPrefix(Self.screenPrefix) else { return nil }
        return Int(s.dropFirst(Self.screenPrefix.count)).flatMap { $0 < layout.screens.count ? $0 : nil }
    }
    var warnings: [SkinEditing.Warning] { SkinEditing.audit(layout) }

    // MARK: Editing

    /// Apply an edit with undo. Calls with the same `coalesce` key in a row (a drag, a slider) form one undo step.
    func mutate(coalesce: String? = nil, _ body: (inout Skin) -> Void) {
        if coalesce == nil || coalesce != lastKey { undo.record(Snapshot(skin: skin, assets: assets)) }
        lastKey = coalesce
        body(&skin)
    }
    func endChange() { lastKey = nil }

    func editLayout(coalesce: String? = nil, _ body: (inout SkinLayout) -> Void) {
        guard let i = index(key) else { return }
        mutate(coalesce: coalesce) { body(&$0.layouts[i]) }
    }
    func editControl(_ id: String, coalesce: String? = nil, _ body: (inout SkinControl) -> Void) {
        editLayout(coalesce: coalesce.map { "\($0).\(id)" }) { l in
            if let j = l.controls.firstIndex(where: { $0.id == id }) { body(&l.controls[j]) }
        }
    }

    /// Set a frame for a control or a screen (selection id) and refresh its anchor.
    func setFrame(_ id: String, _ f: SkinRect, coalesce: String = "frame") {
        editLayout(coalesce: "\(coalesce).\(id)") { l in
            let a = SkinEditing.autoAnchor(f, mapping: l.mappingSize, orientation: l.orientation)
            if id.hasPrefix(Self.screenPrefix), let n = Int(id.dropFirst(Self.screenPrefix.count)), n < l.screens.count {
                l.screens[n].frame = f; l.screens[n].anchor = a
            } else if let j = l.controls.firstIndex(where: { $0.id == id }) {
                l.controls[j].frame = f; l.controls[j].anchor = a
            }
        }
    }

    func add(_ p: ControlPreset) {
        var id = ""
        editLayout { id = SkinEditing.add(p, to: &$0) }
        selection = id
    }
    func duplicateSelected() {
        guard let s = selection, selectedControl != nil else { return }
        var id: String?
        editLayout { id = SkinEditing.duplicate(s, in: &$0) }
        selection = id
    }
    func deleteSelected() {
        guard let s = selection, selectedControl != nil else { return }
        editLayout { $0.controls.removeAll { $0.id == s } }
        selection = nil
    }
    func nudge(_ id: String, dx: Double, dy: Double) {
        let l = layout
        let f: SkinRect
        if id.hasPrefix(Self.screenPrefix), let n = Int(id.dropFirst(Self.screenPrefix.count)), n < l.screens.count { f = l.screens[n].frame }
        else if let c = l.controls.first(where: { $0.id == id }) { f = c.frame } else { return }
        var g = f; g.x += dx; g.y += dy
        setFrame(id, SkinEditing.clamp(g, to: l.mappingSize), coalesce: "nudge")
    }

    func undoLast() { if let s = undo.undo(current: Snapshot(skin: skin, assets: assets)) { skin = s.skin; assets = s.assets; fixSelection() } ; lastKey = nil }
    func redoLast() { if let s = undo.redo(current: Snapshot(skin: skin, assets: assets)) { skin = s.skin; assets = s.assets; fixSelection() }; lastKey = nil }
    private func fixSelection() {
        if let s = selection, selectedControl == nil, selectedScreen == nil, !s.hasPrefix(Self.screenPrefix) { selection = nil }
        ensureLayout(key)
    }

    /// Copy the layout on show to the other three, re-fitted to their sizes.
    func copyLayoutToOthers() {
        let src = layout
        mutate {
            for (d, o, size) in [(SkinDevice.phone, SkinOrientation.portrait, SkinSize(w: 390, h: 844)), (.phone, .landscape, SkinSize(w: 844, h: 390)),
                                 (.pad, .portrait, SkinSize(w: 744, h: 1133)), (.pad, .landscape, SkinSize(w: 1133, h: 744))]
            where !(d == src.device && o == src.orientation) {
                let adapted = SkinEditing.adapt(src, to: size, device: d, orientation: o)
                if let i = $0.layouts.firstIndex(where: { $0.device == d && $0.orientation == o }) { $0.layouts[i] = adapted } else { $0.layouts.append(adapted) }
            }
        }
    }

    // MARK: Pictures

    /// Downsample a picked picture to fit the skin size caps and use it as this layout's background.
    func setBackground(imageData: Data) throws {
        guard let small = SkinImageTools.downsample(imageData, maxDimension: key.device == .pad ? 2000 : 1600) else { throw SkinInvalid(reason: "that picture could not be read") }
        let name = "bg-\(key.device.rawValue)-\(key.orientation.rawValue).jpg"
        mutate {
            self.assets[name] = small
            if let i = $0.layouts.firstIndex(where: { $0.device == key.device && $0.orientation == key.orientation }) { $0.layouts[i].background.asset = name }
        }
    }
    func clearBackground() { editLayout { $0.background.asset = nil } }
    func backgroundImageData() -> Data? { layout.background.asset.flatMap { assets[$0] } }

    // MARK: Saving

    /// Validates and writes to the store. Throws a readable error when the skin is not valid.
    @discardableResult
    func save(to store: SkinStore = .shared) throws -> Skin {
        var s = skin; s.origin = .installed
        s.name = s.name.trimmingCharacters(in: .whitespaces)
        let used = Set(s.layouts.compactMap(\.background.asset))
        let kept = assets.filter { used.contains($0.key) }
        _ = try SkinValidator.validate(s, assets: kept.mapValues(\.count))
        for (n, d) in kept { try SkinValidator.validateAsset(name: n, data: d) }
        return try store.save(s, assets: kept)
    }
}
#endif
