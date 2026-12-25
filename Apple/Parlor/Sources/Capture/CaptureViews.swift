// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
#if os(iOS)
import Photos
#endif

/// Small wrappers so the neon design system can be adopted in one place. Red/pink for "recording"; never yellow.
enum CaptureStyle {
    static let rec = Theme.pink
    static let live = Theme.pink
    static let ok = Theme.mint
    static let info = Theme.cyan
}

/// Recording / live indicator. Always visible while anything is being captured (it is app UI, so never in the capture itself).
struct CaptureIndicator: View {
    var capture: CaptureController
    @State private var pulse = false
    var body: some View {
        if capture.isCapturing {
            HStack(spacing: 6) {
                Circle().fill(CaptureStyle.rec).frame(width: 9, height: 9).opacity(pulse ? 0.35 : 1)
                    .animation(.easeInOut(duration: 0.8).repeatForever(), value: pulse)
                Text(label).font(.system(.caption, design: .monospaced, weight: .heavy)).foregroundStyle(.white)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(.black.opacity(0.6), in: Capsule())
            .overlay(Capsule().stroke(CaptureStyle.rec.opacity(0.8), lineWidth: 1))
            .onAppear { pulse = true }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(capture.isLive ? "Live streaming" : "Recording")
        }
    }
    private var label: String {
        if capture.isLive { return "LIVE" }
        if capture.streamState == .connecting { return "CONNECTING" }
        let s = Int(capture.recordingSeconds)
        return String(format: "REC %d:%02d", s / 60, s % 60)
    }
}

/// Health HUD: lives in the app UI, outside the capture.
struct CaptureHealthHUD: View {
    var capture: CaptureController
    var body: some View {
        if capture.isCapturing {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(capture.stats.bitrateKbps) kbps").foregroundStyle(CaptureStyle.info)
                Text("dropped \(capture.stats.framesDropped)").foregroundStyle(capture.stats.framesDropped > 0 ? CaptureStyle.rec : CaptureStyle.ok)
                if let t = capture.thermalNote { Text(t).foregroundStyle(CaptureStyle.rec) }
                if case .failed(let m) = capture.streamState { Text(m).foregroundStyle(CaptureStyle.rec) }
            }
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .padding(8).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .allowsHitTesting(false)
        }
    }
}

/// Pause-menu section. Same rows as every other Parlor list: quiet symbols, no tinted labels except the live-recording red.
struct CaptureMenuSection: View {
    @Bindable var capture: CaptureController
    /// Owned by the pause menu, which presents the sheet: a `.sheet` on a List `Section` attaches to every row of it and the
    /// duplicates dismiss each other the instant they open.
    @Binding var showStream: Bool

    var body: some View {
        ParlorSection("Capture and stream", tint: Palette.cyan) {
            Button { capture.toggleRecording() } label: {
                ParlorRow(title: capture.isRecording ? "Stop recording" : "Record clean video",
                          symbol: capture.isRecording ? "stop.circle.fill" : "record.circle", tint: capture.isRecording ? Palette.red : Palette.cyan)
            }
            .clubLocked(.capture, "Record clean video")
            Button { capture.screenshot() } label: { ParlorRow(title: "Clean screenshot", symbol: "camera") }
                .clubLocked(.capture, "Clean screenshot")
            Button { capture.saveReplay() } label: { ParlorRow(title: "Save the last \(capture.settings.replaySeconds) seconds", symbol: "gobackward") }
                .disabled(!capture.settings.replayEnabled)
                .clubLocked(.capture, "Save the last seconds")
            Toggle(isOn: Binding(get: { capture.settings.streamerMode }, set: { capture.settings.streamerMode = $0; StreamerMode.shared.isOn = $0 })) {
                ParlorRow(title: "Streamer mode", symbol: "eye.slash")
            }.toggleStyle(.parlor)
            Button { capture.requireRights { showStream = true } } label: {
                ParlorRow(title: capture.streamState == .off ? "Go live" : "Live stream", symbol: "dot.radiowaves.left.and.right")
            }
            .clubLocked(.capture, "Go live")
            NavigationLink { CaptureSettingsView(capture: capture) } label: { ParlorRow(title: "Capture settings", symbol: "slider.horizontal.3") }
            if let url = capture.lastClip { CaptureShareRow(url: url, capture: capture) }
        } footer: {
            Text("Only the game's picture and sound are captured. Menus, touch controls, notifications and your name are never in it.")
        }
    }
}

/// Always-on overlay in the player: indicator, health HUD, and the first-time rights notice. App UI only: never part of the capture.
struct CaptureOverlay: View {
    @Bindable var capture: CaptureController
    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            CaptureIndicator(capture: capture)
            if capture.streamState != .off { CaptureHealthHUD(capture: capture) }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .topTrailing).padding(.top, 54).padding(.trailing, 12)
        .alert("Stream only what you have the rights to", isPresented: Binding(get: { capture.rightsPrompt }, set: { if !$0 && capture.rightsPrompt { capture.rightsAnswered(false) } })) {
            Button("I understand") { capture.rightsAnswered(true) }
            Button("Cancel", role: .cancel) { capture.rightsAnswered(false) }
        } message: { Text(CaptureNotice.rights) }
    }
}

enum CaptureNotice {
    static let rights = "You are responsible for streaming and sharing only games and content you have the rights to. Parlor's bundled homebrew games are free to stream. Many publishers do not allow commercial games to be streamed, and some services will take the stream down."
}

struct CaptureShareRow: View {
    let url: URL
    var capture: CaptureController
    var body: some View {
        #if os(tvOS)
        ParlorRow(title: url.lastPathComponent, symbol: "film")
        #else
        ShareLink(item: url) { ParlorRow(title: "Share \(url.pathExtension.uppercased())", symbol: "square.and.arrow.up") }
        if url.pathExtension == "mp4" { Button { capture.makeGIF(from: url) } label: { ParlorRow(title: "Make a GIF of the last 6 seconds", symbol: "photo.on.rectangle") } }
        #if os(iOS)
        Button { PhotosSaver.save(url) { capture.message = $0 } } label: { ParlorRow(title: "Save to Photos", symbol: "photo") }
        #endif
        #endif
    }
}

#if os(iOS)
enum PhotosSaver {
    /// Add-only access: the system asks once, and only when the player taps Save to Photos.
    static func save(_ url: URL, done: @escaping (String) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { st in
            guard st == .authorized || st == .limited else { DispatchQueue.main.async { done("Photos access is off") }; return }
            PHPhotoLibrary.shared().performChanges({
                if url.pathExtension == "mp4" { PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) }
                else { PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: nil) }
            }) { ok, _ in DispatchQueue.main.async { done(ok ? "Saved to Photos" : "Couldn't save to Photos") } }
        }
    }
}
#endif

struct CaptureSettingsView: View {
    @Bindable var capture: CaptureController
    var body: some View {
        List {
            ParlorSection("Picture") {
                Picker("Resolution", selection: $capture.settings.resolution) { ForEach(CaptureSettings.Resolution.allCases.filter { $0 != .p480 }) { Text($0.rawValue).tag($0) } }
                Toggle("Whole-number scaling (crisp pixels)", isOn: $capture.settings.integerScale).toggleStyle(.parlor)
                Toggle("Include CRT / LCD look", isOn: $capture.settings.includeShaders)
                Picker("Video", selection: $capture.settings.codec) { ForEach(CaptureSettings.Codec.allCases) { Text($0.rawValue).tag($0) } }
                Picker("Quality", selection: $capture.settings.videoMbps) { ForEach([4.0, 8.0, 12.0, 20.0], id: \.self) { Text("\(Int($0)) Mbps").tag($0) } }
            }
            ParlorSection("Instant replay") {
                Toggle("Instant replay", isOn: $capture.settings.replayEnabled)
                if capture.settings.replayEnabled {
                    Picker("Keep the last", selection: $capture.settings.replaySeconds) { ForEach(CaptureSettings.replayChoices.filter { $0 > 0 }, id: \.self) { Text("\($0) s").tag($0) } }
                }
            } footer: { Text("Keeps the last moments in memory (a few MB). Uses a little battery while on.") }
            ParlorSection("Streamer mode") {
                Toggle("Streamer mode", isOn: Binding(get: { capture.settings.streamerMode }, set: { capture.settings.streamerMode = $0; StreamerMode.shared.isOn = $0 }))
                if capture.settings.streamerMode {
                    Toggle("Show achievements in the capture", isOn: $capture.settings.captureSafeOverlays)
                }
            } footer: { Text("Hides your RetroAchievements name and avatar in the app. Achievement banners in the capture show only the title, never who earned it. Turn on Do Not Disturb to keep system notifications off your screen: apps can't do that for you.") }
            #if os(iOS) || os(macOS)
            ParlorSection("Microphone") {
                Toggle("Commentary from the microphone", isOn: $capture.settings.microphone)
            } footer: { Text("Off by default. Parlor asks for microphone access only when you turn this on and record. Use headphones so the game's sound doesn't leak into the mic.") }
            #endif
        }
        .parlorList().toggleStyle(.parlor).parlorRows()
        .parlorScreen(tint: Palette.cyan, floor: false)
        .navigationTitle("Capture")
        .onChange(of: capture.settings.replayEnabled) { _, _ in capture.replaySettingChanged() }
        .onChange(of: capture.settings.replaySeconds) { _, _ in capture.replaySettingChanged() }
    }
}

struct StreamSetupSheet: View {
    @Bindable var capture: CaptureController
    @Environment(\.dismiss) private var dismiss
    @State private var key = StreamKeyStore.load() ?? ""
    @State private var service = StreamTarget.presets.first { $0.url == StreamTarget.load().serverURL }?.name ?? "Custom"

    var body: some View {
        NavigationStack {
            List {
                ParlorSection("Where to") {
                    Picker("Service", selection: $service) { ForEach(StreamTarget.presets) { Text($0.name).tag($0.name) } }
                        .onChange(of: service) { _, n in if let p = StreamTarget.presets.first(where: { $0.name == n }), !p.url.isEmpty { capture.target.serverURL = p.url } }
                    TextField("Server address (rtmp:// or rtmps://)", text: $capture.target.serverURL).parlorFieldText()
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never).keyboardType(.URL)
                        #endif
                    SecureField("Stream key", text: $key).parlorFieldText()
                } footer: { Text("Your key stays in this device's Keychain. Parlor sends video straight to the service you pick; there is no Parlor server in between.") }
                ParlorSection("Quality") {
                    Picker("Preset", selection: $capture.target.presetID) { ForEach(StreamPreset.all) { Text($0.title).tag($0.id) } }
                    Toggle("Low latency", isOn: $capture.target.lowLatency)
                }
                ParlorSection("Status") {
                    switch capture.streamState {
                    case .off: Text("Not streaming").font(PFont.callout).foregroundStyle(Palette.textMuted)
                    case .connecting: Label("Connecting…", systemImage: "antenna.radiowaves.left.and.right")
                    case .live: Label("You're live", systemImage: "dot.radiowaves.left.and.right").foregroundStyle(CaptureStyle.live)
                    case .failed(let m): ParlorNotice(m, summary: "The stream stopped. Check the server address and key, then try again.")
                    }
                    if capture.isCapturing { CaptureHealthHUD(capture: capture) }
                }
                ParlorSection("Stream") {
                    if capture.streamState == .off || { if case .failed = capture.streamState { return true }; return false }() {
                        Button { StreamKeyStore.save(key); capture.startStream(key: key) } label: { ParlorRow(title: "Go live", symbol: "dot.radiowaves.left.and.right", tint: Palette.mint) }
                            .disabled(key.isEmpty || capture.target.serverURL.isEmpty)
                    } else {
                        Button(role: .destructive) { capture.stopStream() } label: { ParlorRow(title: "End stream", symbol: "stop.circle", tint: Palette.red) }
                    }
                } footer: { Text(CaptureNotice.rights) }
            }
            .parlorList().toggleStyle(.parlor).parlorRows()
            .navigationTitle("Go live")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .parlorScreen(tint: Palette.cyan, floor: false).parlorSheetStyle()
    }
}

#if os(macOS)
/// OBS-friendly window that shows only the game. (OBS "Window Capture" picks it up; no virtual camera, no extra software.)
struct CleanWindowSection: View {
    var capture: CaptureController
    @State private var borderless = true
    @State private var onTop = true
    var body: some View {
        ParlorSection("Second window for OBS", tint: Palette.cyan) {
            Toggle("Borderless", isOn: $borderless).toggleStyle(.parlor)
            Toggle("Always on top", isOn: $onTop).toggleStyle(.parlor)
            Button {
                if CleanWindow.shared.isOpen { CleanWindow.shared.close() } else {
                    CleanWindow.shared.open(device: capture.renderer?.device, title: capture.source?.title ?? "Parlor", aspect: capture.source?.aspect ?? 4.0 / 3.0, borderless: borderless, alwaysOnTop: onTop)
                }
            } label: { ParlorRow(title: CleanWindow.shared.isOpen ? "Close game-only window" : "Open game-only window", symbol: "macwindow") }
        } footer: { Text("Shows only the game, with no menus. In OBS add a Window Capture source and pick it.") }
    }
}
#endif
