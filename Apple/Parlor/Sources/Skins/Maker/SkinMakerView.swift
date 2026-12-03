// SPDX-License-Identifier: AGPL-3.0-or-later
#if os(iOS)
import SwiftUI
import UIKit

/// Entry point: pick a template (new skin) or go straight to the editor (editing or duplicating an installed skin).
struct SkinMakerRoot: View {
    enum Start { case new(system: String?), edit(Skin), duplicate(Skin) }
    let start: Start
    var onClose: () -> Void
    @State private var draft: SkinDraft?

    private var device: SkinDevice { UIDevice.current.userInterfaceIdiom == .pad ? .pad : .phone }

    var body: some View {
        Group {
            if let draft { SkinMakerView(draft: draft, onClose: onClose) }
            else { MakerTemplatePicker(system: { if case .new(let s) = start { s } else { nil } }(), onPick: { draft = SkinDraft(skin: $0, isNew: true, device: device) }, onClose: onClose) }
        }
        .preferredColorScheme(.dark)
        .onAppear { if draft == nil { prepare() } }
    }

    private func prepare() {
        switch start {
        case .new: break
        case .edit(let s): draft = SkinDraft(skin: s, assets: SkinStore.shared.assets(of: s), isNew: false, device: device)
        case .duplicate(let s):
            var c = s; c.id = "user." + UUID().uuidString.lowercased().prefix(12); c.name = s.name + " copy"; c.origin = .installed
            draft = SkinDraft(skin: c, assets: SkinStore.shared.assets(of: s), isNew: true, device: device)
        }
    }
}

struct MakerTemplatePicker: View {
    let system: String?
    var onPick: (Skin) -> Void
    var onClose: () -> Void
    @State private var palette = 0

    private var families: [MakerFamily] {
        guard let system else { return MakerFamily.allCases }
        let first = MakerFamily.allCases.filter { $0.systems.contains(system) }
        return first + MakerFamily.allCases.filter { !first.contains($0) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("Look", selection: $palette) { ForEach(BuiltInSkins.palettes.indices, id: \.self) { Text(BuiltInSkins.palettes[$0].name).tag($0) } }.pickerStyle(.segmented)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                        ForEach(families) { f in
                            let skin = MakerTemplates.make(f, palette: BuiltInSkins.palettes[palette])
                            Button { onPick(MakerTemplates.make(f, palette: BuiltInSkins.palettes[palette], author: "")) } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    if let img = SkinRenderer.preview(skin: skin, orientation: .portrait, size: CGSize(width: 90, height: 195)) {
                                        Image(uiImage: img).resizable().frame(width: 90, height: 195).clipShape(RoundedRectangle(cornerRadius: 8)).frame(maxWidth: .infinity)
                                    }
                                    Text(f.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                    Text(f.detail).font(.caption).foregroundStyle(Color.white.opacity(0.6)).multilineTextAlignment(.leading)
                                }
                                .frame(maxWidth: .infinity, minHeight: 330, alignment: .topLeading).padding(12)
                                .background(MakerStyle.panel, in: RoundedRectangle(cornerRadius: MakerStyle.radius))
                            }
                            .accessibilityLabel("\(f.title). \(f.detail)")
                        }
                    }
                }.padding(16)
            }
            .background(MakerStyle.canvasBackdrop)
            .navigationTitle("Start from")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onClose) } }
        }
    }
}

struct SkinMakerView: View {
    @State var draft: SkinDraft
    var onClose: () -> Void
    private enum Tab: String, CaseIterable, Identifiable { case add = "Add", edit = "Edit", skin = "Skin", checks = "Checks"; var id: String { rawValue } }
    @State private var tab = Tab.add
    @State private var play = false
    @State private var pressed: [String] = []
    @State private var saving = false
    @State private var confirmClose = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            GeometryReader { geo in
                let wide = geo.size.width > 700 && geo.size.width > geo.size.height
                let canvas = ZStack(alignment: .bottom) {
                    MakerCanvas(draft: draft, play: play, onPressed: { pressed = $0 })
                    if play { playHUD }
                }
                if wide { HStack(spacing: 0) { canvas; Divider(); panel.frame(width: 360) } }
                else { VStack(spacing: 0) { canvas; Divider(); panel.frame(height: min(320, geo.size.height * 0.42)) } }
            }
        }
        .background(MakerStyle.canvasBackdrop)
        .onChange(of: draft.selection) { _, new in if new != nil && tab == .add { tab = .edit } }
        .sheet(isPresented: $saving) { MakerSaveSheet(draft: draft, onDone: onClose).preferredColorScheme(.dark) }
        .confirmationDialog("Discard your changes?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive, action: onClose)
            Button("Keep editing", role: .cancel) {}
        }
    }

    private var topBar: some View {
        HStack(spacing: 2) {
            icon("xmark", "Close") { if draft.dirty { confirmClose = true } else { onClose() } }
            icon("arrow.uturn.backward", "Undo", enabled: draft.canUndo && !play) { draft.undoLast() }
            icon("arrow.uturn.forward", "Redo", enabled: draft.canRedo && !play) { draft.redoLast() }
            Spacer(minLength: 4)
            Menu {
                ForEach([(SkinDevice.phone, SkinOrientation.portrait, "iPhone portrait"), (.phone, .landscape, "iPhone landscape"), (.pad, .portrait, "iPad portrait"), (.pad, .landscape, "iPad landscape")], id: \.2) { d, o, name in
                    Button(name) { draft.show(.init(device: d, orientation: o)) }
                }
            } label: {
                Label("\(draft.key.device == .pad ? "iPad" : "iPhone") \(draft.key.orientation == .portrait ? "portrait" : "landscape")", systemImage: draft.key.device == .pad ? "ipad" : "iphone")
                    .font(.footnote.weight(.semibold)).labelStyle(.titleAndIcon).frame(minHeight: 44).padding(.horizontal, 8)
            }
            .accessibilityLabel("Layout: \(draft.key.device == .pad ? "iPad" : "iPhone"), \(draft.key.orientation.rawValue)")
            Spacer(minLength: 4)
            Button { play.toggle(); pressed = []; draft.selection = nil } label: { Image(systemName: play ? "pencil" : "play.fill").frame(width: 44, height: 44) }
                .accessibilityLabel(play ? "Back to editing" : "Test the controls")
            Button("Save") { saving = true }.font(.body.weight(.bold)).frame(minWidth: 52, minHeight: 44).foregroundStyle(MakerStyle.accent)
        }
        .padding(.horizontal, 8).foregroundStyle(.white)
        .background(MakerStyle.panel)
    }

    private func icon(_ name: String, _ label: String, enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).frame(width: 44, height: 44) }.disabled(!enabled).opacity(enabled ? 1 : 0.35).accessibilityLabel(label)
    }

    private var playHUD: some View {
        Text(pressed.isEmpty ? "Touch the controls: they behave like the real thing, haptics too." : pressed.joined(separator: " + "))
            .font(.footnote.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 8)
            .background(.black.opacity(0.6), in: Capsule()).foregroundStyle(.white).padding(.bottom, 10)
            .accessibilityLabel(pressed.isEmpty ? "Test mode" : "Pressed \(pressed.joined(separator: ", "))")
    }

    private var panel: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $tab) {
                ForEach(Tab.allCases) { t in Text(t == .checks && !draft.warnings.isEmpty ? "Checks \(draft.warnings.count)" : t.rawValue).tag(t) }
            }.pickerStyle(.segmented).padding(10)
            ScrollView {
                Group {
                    switch tab {
                    case .add: MakerAddPanel(draft: draft)
                    case .edit: MakerEditPanel(draft: draft)
                    case .skin: MakerSkinPanel(draft: draft)
                    case .checks: MakerChecksPanel(draft: draft)
                    }
                }.padding(.horizontal, 14).padding(.bottom, 20).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(MakerStyle.panel)
        .foregroundStyle(.white)
    }
}

/// Name, systems, "use it" and share. Saving writes to the skin store, so it shows up in the picker straight away.
struct MakerSaveSheet: View {
    let draft: SkinDraft
    var onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var author = ""
    @State private var systems: Set<String> = []
    @State private var assign = true
    @State private var error: String?
    @State private var saved: Skin?

    var body: some View {
        NavigationStack {
            Form {
                if let saved {
                    Section {
                        Label("“\(saved.name)” is saved.", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.mint)
                        ShareLink(item: SkinFile(skin: saved), preview: SharePreview(saved.name)) { Label("Share with a friend…", systemImage: "square.and.arrow.up") }
                        Text("Friends open the file in Parlor (AirDrop, Messages or Files) and it appears in their skin list.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Section { Button("Done") { dismiss(); onDone() } }
                } else {
                    Section("Skin") {
                        TextField("Name", text: $name)
                        TextField("Your name (optional)", text: $author)
                    }
                    Section {
                        ForEach(MakerSystems.all) { s in
                            Toggle(s.name, isOn: Binding(get: { systems.contains(s.id) }, set: { if $0 { systems.insert(s.id) } else { systems.remove(s.id) } }))
                        }
                    } header: { Text("Works with") } footer: { Text("Pick at least one. Systems Parlor can't play yet are fine; the skin will be ready when they arrive.") }
                    Section { Toggle("Use it for these systems now", isOn: $assign) }
                    if let error { Section { Text(error).foregroundStyle(.red) } }
                }
            }
            .navigationTitle(saved == nil ? "Save skin" : "Saved")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if saved == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || systems.isEmpty) }
                }
            }
            .onAppear { name = draft.skin.name; author = draft.skin.author; systems = Set(draft.skin.systems); assign = draft.isNew }
        }
    }

    private func save() {
        error = nil
        draft.mutate { $0.name = name; $0.author = author; let all = $0.systems + MakerSystems.all.map(\.id)
            var seen = Set<String>(); $0.systems = all.filter { systems.contains($0) && seen.insert($0).inserted } }
        do {
            let s = try draft.save()
            if assign { let p = TouchPrefs(); for sys in s.systems { var o = p.overrides(.system(sys)) ?? TouchOverrides(); o.skinID = s.id; p.save(o, scope: .system(sys)) } }
            saved = s
        } catch { self.error = error.localizedDescription }
    }
}
#endif
