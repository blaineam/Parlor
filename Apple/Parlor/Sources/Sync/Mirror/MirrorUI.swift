// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
#if !os(tvOS)
import UniformTypeIdentifiers
#endif

/// Settings > "Sync across platforms". Thin on purpose: all state lives in `MirrorService`, so the design system
/// can restyle this section without touching behavior.
struct MirrorSettingsSection: View {
    @State private var mirror = MirrorService.shared
    @State private var policy = MirrorConfig.policy
    @State private var passphrase = ""
    @State private var picking = false
    @State private var confirmForget = false

    var body: some View {
        Section {
            Toggle("Sync across platforms", isOn: Binding(get: { mirror.isEnabled }, set: { mirror.setEnabled($0) }))
            statusRow
            if mirror.isEnabled { details }
        } header: { Text("Across platforms") } footer: {
            Text("Mirrors your saves, save states, settings and library list into a folder you choose, for example one in Enter Space storage, so Parlor on Android, Windows or Linux can pick them up. Parlor never uploads anything to us. Game files are not mirrored. The folder is on third-party storage, so set a passphrase: everything but a small header is encrypted on this device first. If you lose the passphrase the mirror cannot be read; your games and local saves are unaffected.")
        }
        #if !os(tvOS)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { r in if case .success(let u) = r { mirror.setFolder(u) } }
        #endif
    }

    @ViewBuilder private var details: some View {
        LabeledContent("Folder", value: mirror.folderName ?? "None chosen")
        if MirrorConfig.canPickFolder {
            Button { picking = true } label: { Label(mirror.folderName == nil ? "Choose folder…" : "Change folder…", systemImage: "folder.badge.plus") }
        } else {
            Text("Apple TV cannot pick a folder. Turn on iCloud sync, and a Mac, iPhone or iPad that has a mirror folder will carry your data across.").font(.footnote).foregroundStyle(.secondary)
        }
        HStack {
            SecureField("Passphrase", text: $passphrase).textContentType(.password).autocorrectionDisabled()
            Button("Save") { mirror.setPassphrase(passphrase); passphrase = "" }.disabled(passphrase.isEmpty)
        }
        Text(mirror.encrypted ? "Encrypted with a passphrase kept in this device's Keychain." : "No passphrase set: this folder would be readable by anyone with access to the storage.")
            .font(.footnote).foregroundStyle(mirror.encrypted ? Color.secondary : Theme.pink)
        Group {
            Toggle("Battery saves", isOn: bind(\.includeSram))
            Toggle("Save states (3 slots + auto)", isOn: Binding(get: { policy.includeAutoState }, set: { policy.includeAutoState = $0; policy.maxStateSlots = $0 ? 3 : 0; commit() }))
            Toggle("Display settings", isOn: bind(\.includeSettings))
            Toggle("Library list (titles only)", isOn: bind(\.includeLibrary))
        }
        Button { Task { await mirror.syncNow() } } label: { Label("Mirror now", systemImage: "arrow.triangle.2.circlepath") }
        Button { Task { await mirror.verifyNow() } } label: { Label("Check folder", systemImage: "checkmark.shield") }
        if let t = mirror.verifyText { Text(t).font(.footnote).foregroundStyle(.secondary) }
        LabeledContent("Items in folder", value: "\(mirror.itemCount)")
        if mirror.knownElsewhere > 0 { LabeledContent("Games known from other platforms", value: "\(mirror.knownElsewhere)") }
        if mirror.conflictedCopies > 0 { Text("\(mirror.conflictedCopies) conflicted copy file(s) from your storage provider were merged safely; Parlor tidies its own.").font(.footnote).foregroundStyle(.secondary) }
        ForEach(mirror.devices) { d in
            LabeledContent(d.name.isEmpty ? d.platform : d.name, value: "\(d.platform) · \(d.lastWritten.formatted(.relative(presentation: .named)))").font(.footnote)
        }
        Button("Stop using this folder", role: .destructive) { confirmForget = true }
            .confirmationDialog("Stop mirroring?", isPresented: $confirmForget) { Button("Stop and forget folder", role: .destructive) { mirror.forgetFolder() } } message: { Text("Nothing is deleted from the folder or from this device.") }
    }

    private func bind(_ k: WritableKeyPath<MirrorPolicy, Bool>) -> Binding<Bool> { Binding(get: { policy[keyPath: k] }, set: { policy[keyPath: k] = $0; commit() }) }
    private func commit() { mirror.setPolicy(policy) }

    @ViewBuilder private var statusRow: some View {
        switch mirror.status {
        case .off: Text("Off.").foregroundStyle(.secondary).font(.footnote)
        case .needsFolder: Text("Choose a folder to start.").foregroundStyle(.secondary).font(.footnote)
        case .idle: Text(mirror.lastSync.map { "Up to date · \($0.formatted(.relative(presentation: .named)))" } ?? "Ready").foregroundStyle(Theme.mint).font(.footnote)
        case .syncing: HStack { ProgressView(); Text("Mirroring…") }.font(.footnote)
        case .waitingForDownload(let n): Text("Waiting for \(n) file(s) to finish downloading from your storage. Play is not affected.").foregroundStyle(.secondary).font(.footnote)
        case .offline: Text("Offline. Changes are queued\(mirror.pending > 0 ? " (\(mirror.pending) waiting)" : "").").foregroundStyle(.secondary).font(.footnote)
        case .problem(let m): Text(m).foregroundStyle(Theme.pink).font(.footnote)
        }
    }
}
