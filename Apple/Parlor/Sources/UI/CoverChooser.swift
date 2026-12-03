// SPDX-License-Identifier: AGPL-3.0-or-later
#if !os(tvOS)
import SwiftUI
import UniformTypeIdentifiers

/// A picture waiting to become a cover (from Photos, Files, the clipboard, a drop, or the game's last frame).
struct CoverSource: Identifiable {
    let id = UUID()
    let data: Data
}

enum CoverInput {
    /// Largest file read for a cover. Phone photos and screenshots are far below this.
    static let maxBytes = 60_000_000

    static func read(_ url: URL) -> Data? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > 0, size <= maxBytes else { return nil }
        return try? Data(contentsOf: url)
    }

    static func clipboard() -> Data? {
        #if os(macOS)
        guard let img = NSImage(pasteboard: .general) else { return nil }
        return img.tiffRepresentation
        #else
        return UIPasteboard.general.image?.pngData()
        #endif
    }

    static func image(_ data: Data) -> Image? {
        #if os(macOS)
        NSImage(data: data).map(Image.init(nsImage:))
        #else
        UIImage(data: data).map(Image.init(uiImage:))
        #endif
    }
}

/// Framing step before a picture becomes a cover: the whole picture, or a square / portrait crop around a focus point.
struct CoverCropSheet: View {
    let source: CoverSource
    var onUse: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var decoded: CGImage?
    @State private var shape: CoverImage.Shape = .original
    @State private var fx = 0.5
    @State private var fy = 0.5
    @State private var preview: Data?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack { Spacer(); previewView; Spacer() }.listRowBackground(Color.clear)
                }
                ParlorSection("Framing", tint: Palette.cyan) {
                    Picker("Shape", selection: $shape) { ForEach(CoverImage.Shape.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                    if shape != .original {
                        slider("Left / right", value: $fx)
                        slider("Top / bottom", value: $fy)
                    }
                } footer: { Text("Covers are stored at a small size on this device and sync with your library. Your original picture is not kept.") }
            }
            .parlorList().parlorRows()
            .navigationTitle("Use as cover")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Use cover") { use() }.disabled(decoded == nil) }
            }
            .task { decode() }
            .onChange(of: shape) { _, _ in rerender() }
            .onChange(of: fx) { _, _ in rerender() }
            .onChange(of: fy) { _, _ in rerender() }
        }
        .parlorScreen(tint: Palette.cyan, floor: false)
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 560)
        #endif
    }

    @ViewBuilder private var previewView: some View {
        if failed {
            Text("This file is not a picture Parlor can read.").font(PFont.callout).foregroundStyle(Palette.textMuted).padding()
        } else if let preview, let img = CoverInput.image(preview) {
            img.resizable().scaledToFit().frame(maxWidth: 260 * ten, maxHeight: 320 * ten)
                .clipShape(RoundedRectangle(cornerRadius: Metrics.rSmall, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Metrics.rSmall, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
                .accessibilityLabel("Cover preview")
        } else {
            ProgressView().frame(height: 160)
        }
    }

    private func slider(_ title: String, value: Binding<Double>) -> some View {
        HStack { Text(title).font(PFont.caption).foregroundStyle(Palette.textMuted).frame(width: 96 * ten, alignment: .leading); Slider(value: value, in: 0...1).tint(Palette.cyan) }
    }

    private func decode() {
        guard let img = CoverImage.decode(source.data, maxEdge: 1200) else { failed = true; return }
        decoded = img
        rerender()
    }

    private func rerender() {
        guard let decoded else { return }
        preview = CoverImage.render(decoded, shape: shape, focusX: fx, focusY: fy, maxEdge: 360)
    }

    private func use() {
        guard let decoded, let data = CoverImage.render(decoded, shape: shape, focusX: fx, focusY: fy) else { return }
        onUse(data)
        dismiss()
    }
}
#endif
