// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftData
import SwiftUI

/// The opt-in starter pack: every game with its cover, real system, credit and license before anything is added.
struct StarterPackView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var entries: [StarterEntry] = []
    @State private var picked: Set<String> = []
    @State private var installed: Set<String> = []
    @State private var done: Int?

    private var avail: [StarterEntry] { entries.filter { !installed.contains($0.id) } }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                if entries.isEmpty {
                    Text("The starter games are not part of this build.").foregroundStyle(.secondary).padding()
                } else {
                    List {
                        Section {
                            Text("Free games you can keep. Each one is open source or freely redistributable; the credit and license are shown below. Nothing is downloaded, they are inside the app.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }.listRowBackground(Color.clear)
                        let arcade = entries.filter(\.isArcade)
                        if !arcade.isEmpty { Section(GameCollection.arcadeTitle) { ForEach(arcade) { row($0) } } }
                        let others = entries.filter { !$0.isArcade }
                        if !others.isEmpty { Section("Free homebrew") { ForEach(others) { row($0) } } }
                    }
                    #if !os(tvOS)
                    .scrollContentBackground(.hidden)
                    #endif
                }
            }
            .navigationTitle("Starter games")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(done == nil ? "Not now" : "Done") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(picked.isEmpty ? "Add games" : "Add \(picked.count)") { add() }.disabled(picked.isEmpty)
                }
            }
            #if os(iOS)
            .safeAreaInset(edge: .bottom) {
                if !avail.isEmpty {
                    HStack {
                        Button(picked.count == avail.count ? "Select none" : "Select all") { picked = picked.count == avail.count ? [] : Set(avail.map(\.id)) }
                        Spacer()
                        Text(sizeText).font(.footnote).foregroundStyle(.secondary)
                    }.padding(.horizontal, 20).padding(.vertical, 10).background(.ultraThinMaterial)
                }
            }
            #endif
        }
        .tint(Theme.cyan)
        .onAppear {
            entries = StarterPack.catalog()?.entries ?? []
            installed = StarterPack.installedIDs(in: context)
            picked = Set(entries.map(\.id)).subtracting(installed)
        }
    }

    private var sizeText: String {
        let bytes = entries.filter { picked.contains($0.id) }.reduce(0) { $0 + $1.sizeBytes }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func row(_ e: StarterEntry) -> some View {
        let have = installed.contains(e.id)
        return Button {
            if !have { if picked.contains(e.id) { picked.remove(e.id) } else { picked.insert(e.id) } }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                cover(e).frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(e.title).font(.system(.body, design: .rounded, weight: .bold)).foregroundStyle(.white)
                        Text(systemLabel(e)).font(.system(size: 10, weight: .heavy, design: .monospaced)).padding(.horizontal, 6).padding(.vertical, 2)
                            .background((GameSystem.byID(e.systemID)?.color ?? Theme.pink).opacity(0.85), in: Capsule()).foregroundStyle(.black)
                    }
                    Text(e.blurb).font(.footnote).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
                    Text("\(e.players) · \(e.author)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text("License: \(e.license)").font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 4)
                Image(systemName: have ? "checkmark.seal.fill" : (picked.contains(e.id) ? "checkmark.circle.fill" : "circle"))
                    .foregroundStyle(have ? Theme.mint : (picked.contains(e.id) ? Theme.cyan : .secondary)).font(.title3)
                    .accessibilityLabel(have ? "Already in your library" : (picked.contains(e.id) ? "Selected" : "Not selected"))
            }.contentShape(Rectangle())
        }
        .parlorRows()   // plain on iPhone/iPad/Mac; the shared focus look on Apple TV
        .accessibilityElement(children: .combine)
        .accessibilityHint(e.credit)
    }

    private func systemLabel(_ e: StarterEntry) -> String { e.isNative ? "ARCADE" : (GameSystem.byID(e.systemID)?.short ?? e.systemID).uppercased() }

    @ViewBuilder private func cover(_ e: StarterEntry) -> some View {
        Group {
            if let url = Bundle.main.url(forResource: e.cover, withExtension: nil, subdirectory: StarterPack.folder), let img = Self.image(url) {
                img.resizable().scaledToFill()
            } else {
                Theme.panel
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 1))
        .accessibilityHidden(true)
    }

    private static func image(_ url: URL) -> Image? {
        #if os(macOS)
        NSImage(contentsOf: url).map(Image.init(nsImage:))
        #else
        UIImage(contentsOfFile: url.path).map(Image.init(uiImage:))
        #endif
    }

    private func add() {
        let chosen = entries.filter { picked.contains($0.id) }
        done = StarterPack.install(chosen, into: context)
        installed = StarterPack.installedIDs(in: context)
        picked = []
        dismiss()
    }
}
