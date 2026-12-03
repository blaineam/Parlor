// SPDX-License-Identifier: AGPL-3.0-or-later
#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

/// A labelled slider that groups a drag into one undo step.
struct MakerSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var unit = ""
    var onDone: () -> Void = {}
    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.footnote).frame(width: 72, alignment: .leading)
            Slider(value: $value, in: range) { editing in if !editing { onDone() } }
            Text("\(Int(value.rounded()))\(unit)").font(.footnote.monospacedDigit()).frame(width: 44, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }
}

private let glyphs = ["△", "○", "✕", "□", "▲", "▼", "◀", "▶", "■", "★", "☰", "⏩", "⏪", "♥", "＋", "－"]

struct MakerAddPanel: View {
    let draft: SkinDraft
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(ControlPreset.Group.allCases, id: \.self) { g in
                VStack(alignment: .leading, spacing: 6) {
                    Text(g.rawValue).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(ControlPreset.all.filter { $0.group == g }) { p in
                            Button { draft.add(p) } label: { Text(p.title).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity).makerChip() }
                                .accessibilityLabel("Add \(p.title)")
                        }
                    }
                }
            }
        }
    }
}

struct MakerEditPanel: View {
    let draft: SkinDraft
    var body: some View {
        if let c = draft.selectedControl { controlEditor(c) }
        else if let n = draft.selectedScreen { screenEditor(n) }
        else { Text("Tap a control or the screen on the canvas to edit it. Drag to move, pull the corner dot to resize.").font(.footnote).foregroundStyle(.secondary) }
    }

    private func num(_ id: String, _ kp: WritableKeyPath<SkinRect, Double>, _ c: SkinControl) -> Binding<Double> {
        Binding(get: { c.frame[keyPath: kp] }, set: { v in
            var f = draft.selectedControl?.frame ?? c.frame; f[keyPath: kp] = v
            if c.shape == .circle || c.kind != .button, kp == \.w || kp == \.h { f.w = v; f.h = v }
            draft.setFrame(id, SkinEditing.clamp(f, to: draft.layout.mappingSize), coalesce: "size")
        })
    }
    private func color(_ id: String, _ kp: WritableKeyPath<ControlStyle, String>, _ c: SkinControl) -> Binding<Color> {
        Binding(get: { Color(skinHex: c.style[keyPath: kp]) }, set: { v in draft.editControl(id, coalesce: "color") { $0.style[keyPath: kp] = v.skinHex } })
    }

    @ViewBuilder private func controlEditor(_ c: SkinControl) -> some View {
        let id = c.id
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(c.kind == .button ? (c.style.label ?? "Button") : c.kind == .dpad ? "D-pad" : "Stick").font(.headline)
                Spacer()
                Button { draft.duplicateSelected() } label: { Image(systemName: "plus.square.on.square").frame(minWidth: 44, minHeight: 44) }.accessibilityLabel("Duplicate")
                Button(role: .destructive) { draft.deleteSelected() } label: { Image(systemName: "trash").frame(minWidth: 44, minHeight: 44) }.accessibilityLabel("Delete")
            }
            if c.kind == .button {
                HStack {
                    Text("Does")
                    Spacer()
                    Picker("Does", selection: Binding(get: { c.inputs.first ?? .pad(.a) }, set: { v in draft.editControl(id) { $0.inputs = [v] } })) {
                        ForEach(PadID.allCases.filter { ![.up, .down, .left, .right].contains($0) }, id: \.self) { Text($0.title).tag(SkinInput.pad($0)) }
                        ForEach(HotkeyAction.allCases, id: \.self) { Text($0.title).tag(SkinInput.action($0)) }
                    }.labelsHidden()
                }
                HStack {
                    TextField("Label", text: Binding(get: { c.style.label ?? "" }, set: { v in draft.editControl(id, coalesce: "label") { $0.style.label = String(v.prefix(12)).isEmpty ? nil : String(v.prefix(12)) } }))
                        .textFieldStyle(.roundedBorder).foregroundStyle(.primary).onSubmit { draft.endChange() }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { ForEach(glyphs, id: \.self) { g in Button(g) { draft.editControl(id) { $0.style.label = g } }.makerChip().accessibilityLabel("Label \(g)") } }
                }
                Picker("Shape", selection: Binding(get: { c.shape }, set: { v in draft.editControl(id) { $0.shape = v } })) {
                    Text("Circle").tag(ControlShape.circle); Text("Rounded").tag(ControlShape.roundRect); Text("Pill").tag(ControlShape.capsule); Text("Square").tag(ControlShape.rect)
                }.pickerStyle(.segmented)
            }
            if c.kind == .stick { Toggle("Also presses the D-pad", isOn: Binding(get: { c.mapsToDpad }, set: { v in draft.editControl(id) { $0.mapsToDpad = v } })) }
            MakerSlider(title: "Width", value: num(id, \.w, c), range: 20...320, onDone: draft.endChange)
            if c.shape != .circle && c.kind == .button { MakerSlider(title: "Height", value: num(id, \.h, c), range: 20...200, onDone: draft.endChange) }
            MakerSlider(title: "Across", value: num(id, \.x, c), range: 0...draft.layout.mappingSize.w, onDone: draft.endChange)
            MakerSlider(title: "Down", value: num(id, \.y, c), range: 0...draft.layout.mappingSize.h, onDone: draft.endChange)
            MakerSlider(title: "Touch area", value: Binding(get: { c.hitExtend.left }, set: { v in draft.editControl(id, coalesce: "hit") { $0.hitExtend = SkinInsets(top: v, left: v, bottom: v, right: v) } }), range: 0...40, unit: " extra", onDone: draft.endChange)
            MakerSlider(title: "Opacity", value: Binding(get: { (RGBA(hex: c.style.fill)?.a ?? 1) * 100 }, set: { v in
                draft.editControl(id, coalesce: "opacity") { if var f = RGBA(hex: $0.style.fill) { f.a = v / 100; $0.style.fill = f.hex } } }), range: 10...100, unit: "%", onDone: draft.endChange)
            ColorPicker("Fill", selection: color(id, \.fill, c), supportsOpacity: true)
            ColorPicker("Pressed", selection: color(id, \.pressedFill, c), supportsOpacity: false)
            ColorPicker("Label colour", selection: color(id, \.text, c), supportsOpacity: false)
            Toggle("Outline", isOn: Binding(get: { c.style.stroke != nil }, set: { v in draft.editControl(id) { $0.style.stroke = v ? "#FFFFFF33" : nil } }))
            Picker("Haptic", selection: Binding(get: { c.haptic ?? .light }, set: { v in draft.editControl(id) { $0.haptic = v } })) {
                ForEach([HapticStyle.none, .soft, .light, .medium, .rigid, .heavy], id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            Toggle("Hide drawing (background art shows it)", isOn: Binding(get: { c.style.hidden }, set: { v in draft.editControl(id) { $0.style.hidden = v } }))
        }
    }

    private func screenBinding(_ n: Int, _ kp: WritableKeyPath<SkinRect, Double>) -> Binding<Double> {
        let id = SkinDraft.screenPrefix + "\(n)"
        return Binding(get: { draft.layout.screens[n].frame[keyPath: kp] }, set: { v in
            var g = draft.layout.screens[n].frame; g[keyPath: kp] = v
            draft.setFrame(id, SkinEditing.clamp(g, to: draft.layout.mappingSize), coalesce: "screen") })
    }

    @ViewBuilder private func screenEditor(_ n: Int) -> some View {
        let b = { (kp: WritableKeyPath<SkinRect, Double>) in screenBinding(n, kp) }
        VStack(alignment: .leading, spacing: 12) {
            Text(draft.layout.screens.count > 1 ? (n == 0 ? "Top screen" : "Bottom screen") : "Game screen").font(.headline)
            MakerSlider(title: "Width", value: b(\.w), range: 40...draft.layout.mappingSize.w, onDone: draft.endChange)
            MakerSlider(title: "Height", value: b(\.h), range: 40...draft.layout.mappingSize.h, onDone: draft.endChange)
            MakerSlider(title: "Across", value: b(\.x), range: 0...draft.layout.mappingSize.w, onDone: draft.endChange)
            MakerSlider(title: "Down", value: b(\.y), range: 0...draft.layout.mappingSize.h, onDone: draft.endChange)
            Button("Match game shape") {
                draft.editLayout { l in l.screens[n].frame.h = l.screens[n].frame.w * 0.75; l.screens[n].frame = SkinEditing.clamp(l.screens[n].frame, to: l.mappingSize) }
            }.makerChip()
        }
    }
}

struct MakerSkinPanel: View {
    let draft: SkinDraft
    @State private var picking = false
    @State private var error: String?

    var body: some View {
        let l = draft.layout
        VStack(alignment: .leading, spacing: 12) {
            Text("Background").font(.headline)
            ColorPicker("Colour", selection: Binding(get: { Color(skinHex: l.background.color) }, set: { v in draft.editLayout(coalesce: "bg") { $0.background.color = v.skinHex } }), supportsOpacity: false)
            Toggle("Fade to a second colour", isOn: Binding(get: { l.background.color2 != nil }, set: { v in draft.editLayout { $0.background.color2 = v ? ($0.background.color2 ?? "#3A1B5C") : nil } }))
            if let c2 = l.background.color2 {
                ColorPicker("Bottom colour", selection: Binding(get: { Color(skinHex: c2) }, set: { v in draft.editLayout(coalesce: "bg2") { $0.background.color2 = v.skinHex } }), supportsOpacity: false)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { ForEach(MakerStyle.swatches, id: \.self) { h in
                    Button { draft.editLayout { $0.background.color = h } } label: { Circle().fill(Color(skinHex: h)).frame(width: 30, height: 30).overlay(Circle().stroke(.white.opacity(0.4))).frame(width: 44, height: 44) }
                        .accessibilityLabel("Background \(h)")
                } }
            }
            HStack {
                Button { picking = true } label: { Label(l.background.asset == nil ? "Add a picture…" : "Change picture…", systemImage: "photo") }.makerChip()
                if l.background.asset != nil { Button("Remove") { draft.clearBackground() }.makerChip() }
            }
            Text("Pictures come from your own files, are shrunk to fit and stay on this device unless you share the skin. Use your own art.").font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            Picker("Fit", selection: Binding(get: { l.fit }, set: { v in draft.editLayout { $0.fit = v } })) {
                Text("Inside safe area").tag(SkinFit.safeArea); Text("Edge to edge").tag(SkinFit.fullScreen)
            }.pickerStyle(.segmented)

            Divider()
            Text("Screens").font(.headline)
            Toggle("Two screens (DS style)", isOn: Binding(get: { l.screens.count > 1 }, set: { setDual($0) }))
            Divider()
            Text("Canvas").font(.headline)
            Toggle("Snap to grid and guides", isOn: Binding(get: { draft.snapping }, set: { draft.snapping = $0 }))
            if draft.snapping { MakerSlider(title: "Grid", value: Binding(get: { draft.grid }, set: { draft.grid = $0.rounded() }), range: 0...40) }
            Toggle("Show notch and home bar", isOn: Binding(get: { draft.showSafeArea }, set: { draft.showSafeArea = $0 }))
            Button { draft.copyLayoutToOthers() } label: { Label("Copy this layout to the other three", systemImage: "rectangle.on.rectangle") }.makerChip()
            Text("Anchors are set from where you place things, so one layout stretches across screen sizes the way the built-in skins do.").font(.caption).foregroundStyle(.secondary)
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.image], allowsMultipleSelection: false) { r in
            error = nil
            guard case .success(let urls) = r, let u = urls.first else { return }
            let scoped = u.startAccessingSecurityScopedResource(); defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            if let n = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? Int, n > 40_000_000 { error = "That picture is too large (over 40 MB)."; return }
            do { try draft.setBackground(imageData: try Data(contentsOf: u)) } catch { self.error = error.localizedDescription }
        }
    }

    private func setDual(_ on: Bool) {
        draft.mutate { skin in
            for i in skin.layouts.indices {
                let m = skin.layouts[i].mappingSize
                if on, skin.layouts[i].screens.count == 1 {
                    var top = skin.layouts[i].screens[0]
                    let gap = 8.0, h = max(40, (top.frame.h - gap) / 2)
                    var bottom = top; bottom.index = 1
                    top.frame.h = h; top.source = SkinRect(x: 0, y: 0, w: 1, h: 0.5)
                    bottom.frame.y = top.frame.y + h + gap; bottom.frame.h = h; bottom.source = SkinRect(x: 0, y: 0.5, w: 1, h: 0.5)
                    bottom.frame = SkinEditing.clamp(bottom.frame, to: m)
                    skin.layouts[i].screens = [top, bottom]
                } else if !on, skin.layouts[i].screens.count > 1 {
                    var s = skin.layouts[i].screens[0]; s.source = nil; s.frame.h = min(s.frame.w * 0.75, m.h); s.index = 0
                    skin.layouts[i].screens = [s]
                }
            }
        }
        draft.selection = nil
    }
}

struct MakerChecksPanel: View {
    let draft: SkinDraft
    var body: some View {
        let w = draft.warnings
        VStack(alignment: .leading, spacing: 8) {
            if w.isEmpty { Label("Nothing to flag in this layout.", systemImage: "checkmark.circle").foregroundStyle(Theme.mint) }
            ForEach(w) { x in
                Button { draft.selection = x.controlID } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label(x)).font(.footnote.weight(.semibold))
                        Text(x.message).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(10).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                }.foregroundStyle(.primary)
            }
            Text("Checks cover touch size, label contrast, overlap and placement. They are advice, not rules.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func label(_ w: SkinEditing.Warning) -> String {
        let n = draft.layout.controls.first { $0.id == w.controlID }?.style.label ?? w.controlID
        switch w.kind { case .smallTarget: return "\(n): small touch area"; case .lowContrast: return "\(n): low contrast"; case .overlap: return "\(n): overlap"; case .outside: return "\(n): off the edge" }
    }
}
#endif
