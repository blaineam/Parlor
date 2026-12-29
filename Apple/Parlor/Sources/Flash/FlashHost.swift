// SPDX-License-Identifier: AGPL-3.0-or-later
#if !os(tvOS)
import Foundation
import OSLog
import WebKit

private let flashLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Parlor", category: "flash")

/// One web view running Ruffle on one movie: the page, its message channel, and a small typed API over the page's own.
///
/// The web view is a sealed room. Its data store is not persistent (the app keeps the movie's saves itself, beside the
/// game), its scheme handler serves only the player, its content rules refuse real network addresses, navigation off the
/// scheme is cancelled, new windows are refused, and the page's policy forbids connecting elsewhere unless the person
/// allowed the network for this game.
@MainActor
final class FlashHost: NSObject {
    struct Ready: Equatable {
        var width: Int, height: Int, frameRate: Double, swfVersion: Int, hasAudio: Bool
        /// Which of Ruffle's ways to draw is playing the movie, and why the ones before it did not (player.html, "Drawing modes").
        var renderer = "default", reasons: [String] = []
    }

    let webView: WKWebView
    /// The movie is on screen. Comes again if the page had to start the movie over (the system took its graphics away).
    var onReady: ((Ready) -> Void)?
    var onError: ((String) -> Void)?
    /// The movie's saves as a JSON object of key to value, whenever they change and when the page is told to flush.
    var onSaves: ((String) -> Void)?
    var onRecordingState: ((RecordingEvent) -> Void)?
    enum RecordingEvent { case started(hasAudio: Bool), finished(URL?, mimeType: String), failed(String) }

    private let movie: URL
    private let config: [String: Any]
    private var screenshotWaiters: [String: (Data?) -> Void] = [:]
    private var recordingFile: FileHandle?
    private var recordingURL: URL?
    private var loaded = false

    /// `saves`: the movie's saved data from earlier sessions (JSON text of an object), or nil.
    init?(movie: URL, saves: String?, network: FlashNetworkPolicy, muted: Bool, scale: String, rules: WKContentRuleList?) {
        guard FlashRuntime.isInstalled, let runtime = FlashRuntime.runtimeDirectory, let pageURL = FlashRuntime.pageURL,
              let page = try? Data(contentsOf: pageURL) else { return nil }
        self.movie = movie
        var entries: [String: Any] = [:]
        if let saves, let d = saves.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { entries = o }
        var forceCanvas = false
        #if DEBUG
        forceCanvas = ProcessInfo.processInfo.arguments.contains("--flash-force-canvas")   // QA: take the canvas-renderer fallback
        #endif
        config = [
            "saves": entries, "muted": muted, "forceCanvas": forceCanvas,
            "settings": ["scale": scale, "network": network == .allowed, "quality": "high"],
        ]
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.setURLSchemeHandler(FlashSchemeHandler(page: page, runtimeDirectory: runtime, movie: movie, network: network), forURLScheme: FlashSchemeHandler.scheme)
        cfg.mediaTypesRequiringUserActionForPlayback = []
        #if os(iOS)
        cfg.allowsInlineMediaPlayback = true
        cfg.allowsAirPlayForMediaPlayback = false
        #endif
        if network == .blocked, let rules { cfg.userContentController.add(rules) }
        webView = WKWebView(frame: .zero, configuration: cfg)
        super.init()
        cfg.userContentController.add(WeakHandler(self), name: "parlor")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        #if os(iOS)
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.pinchGestureRecognizer?.isEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        #else
        webView.setValue(false, forKey: "drawsBackground")
        #endif
        #if DEBUG
        if #available(iOS 16.4, macOS 13.3, *) { webView.isInspectable = true }
        #endif
        webView.load(URLRequest(url: FlashSchemeHandler.pageURL))
    }

    /// Stops the page and breaks the retain cycle through the message handler. Call when the player closes.
    func shutdown() {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "parlor")
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        recordingFile?.closeFile(); recordingFile = nil
    }

    // MARK: calling the page

    func call(_ script: String) { webView.evaluateJavaScript(script, completionHandler: nil) }
    private static func quote(_ s: String) -> String {
        (try? String(data: JSONSerialization.data(withJSONObject: [s]), encoding: .utf8)).map { String($0.dropFirst().dropLast()) } ?? "\"\""
    }

    func setMuted(_ muted: Bool) { call("parlorPlayer.setMuted(\(muted))") }
    func pause() { call("parlorPlayer.pause()") }
    func resume() { call("parlorPlayer.resume()") }
    func setScale(_ scale: String) { call("parlorPlayer.setScale(\(Self.quote(scale)))") }
    func key(_ code: String, down: Bool) { call("parlorPlayer.key(\(Self.quote(code)),\(down))") }
    func releaseKeys() { call("parlorPlayer.releaseKeys()") }
    func pointerMove(x: Double, y: Double, visible: Bool) { call(String(format: "parlorPlayer.pointerMove(%.4f,%.4f,%@)", x, y, visible ? "true" : "false")) }
    func pointerButton(down: Bool) { call("parlorPlayer.pointerButton(\(down))") }
    func showPointer(_ visible: Bool) { call("parlorPlayer.showPointer(\(visible))") }
    func restart() { call("parlorPlayer.restart()") }
    func flushSaves() { call("parlorPlayer.flush()") }

    /// The picture alone, as PNG data (no controls, no pointer), or nil if there is none yet.
    func screenshot() async -> Data? {
        let tag = UUID().uuidString
        return await withCheckedContinuation { cont in
            screenshotWaiters[tag] = { cont.resume(returning: $0) }
            call("parlorPlayer.screenshot(\(Self.quote(tag)))")
        }
    }

    func startRecording(to url: URL, framesPerSecond: Int = 30, bitsPerSecond: Int = 6_000_000) {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        recordingFile = try? FileHandle(forWritingTo: url)
        recordingURL = url
        call("parlorPlayer.record({framesPerSecond:\(framesPerSecond),videoBitsPerSecond:\(bitsPerSecond)})")
    }
    func stopRecording() { call("parlorPlayer.stopRecording()") }

    private func start() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? JSONSerialization.data(withJSONObject: config), let json = String(data: data, encoding: .utf8) else { return }
        call("parlorPlayer.load(\(json))")
    }
}

extension FlashHost: WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "page": start()
        case "ready":
            let ready = Ready(width: body["width"] as? Int ?? 550, height: body["height"] as? Int ?? 400,
                              frameRate: body["frameRate"] as? Double ?? 0, swfVersion: body["swfVersion"] as? Int ?? 0, hasAudio: body["hasAudio"] as? Bool ?? false,
                              renderer: body["renderer"] as? String ?? "default", reasons: body["reasons"] as? [String] ?? [])
            flashLog.notice("Flash is drawing with \(ready.renderer, privacy: .public); before it: \(ready.reasons.joined(separator: " | "), privacy: .public)")
            onReady?(ready)
        case "error":
            let message = body["message"] as? String ?? "The movie could not be played."
            flashLog.error("Flash failed: \(message, privacy: .public)")
            onError?(message)
        case "saves": if let s = body["entries"] as? String { onSaves?(s) }
        case "screenshot":
            let tag = body["tag"] as? String ?? ""
            var data: Data?
            if let s = body["data"] as? String, let comma = s.firstIndex(of: ",") { data = Data(base64Encoded: String(s[s.index(after: comma)...])) }
            screenshotWaiters.removeValue(forKey: tag)?(data)
        case "recording": onRecordingState?(.started(hasAudio: body["hasAudio"] as? Bool ?? false))
        case "chunk":
            if let s = body["data"] as? String, let d = Data(base64Encoded: s) { recordingFile?.write(d) }
        case "recorded":
            recordingFile?.closeFile(); recordingFile = nil
            onRecordingState?(.finished(recordingURL, mimeType: body["mimeType"] as? String ?? "video/mp4"))
            recordingURL = nil
        case "recordingCancelled":
            recordingFile?.closeFile(); recordingFile = nil
            if let u = recordingURL { try? FileManager.default.removeItem(at: u) }
            recordingURL = nil
            onRecordingState?(.finished(nil, mimeType: ""))
        case "recordingFailed":
            recordingFile?.closeFile(); recordingFile = nil
            if let u = recordingURL { try? FileManager.default.removeItem(at: u) }
            recordingURL = nil
            onRecordingState?(.failed(body["message"] as? String ?? "Recording failed"))
        default: break
        }
    }
}

extension FlashHost: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Only this player's own page. A movie that tries to navigate the page (getURL, a link, a redirect) goes nowhere.
        if navigationAction.request.url?.scheme == FlashSchemeHandler.scheme { decisionHandler(.allow) } else { decisionHandler(.cancel) }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { onError?("The Flash player stopped unexpectedly.") }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { onError?(error.localizedDescription) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { onError?(error.localizedDescription) }
}

/// A script message handler that does not keep its target alive (the web view holds handlers strongly).
@MainActor private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: FlashHost?
    init(_ target: FlashHost) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
#endif
