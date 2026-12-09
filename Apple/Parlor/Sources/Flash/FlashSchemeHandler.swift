// SPDX-License-Identifier: AGPL-3.0-or-later
#if !os(tvOS)
import Foundation
import WebKit

/// Serves the player page, the Ruffle runtime and one movie to the player's web view, and nothing else.
///
/// A private scheme rather than `file://`: Ruffle fetches its `.wasm`, which a file origin blocks and which must arrive
/// as `application/wasm` with an HTTP status. It is also the boundary. Every request here was made by third-party
/// JavaScript (Ruffle, and through it the movie's own script), so anything unrecognised is refused. The movie's other
/// files are not served: a game that loads a second `.swf` or an image next to itself gets a 404, which is what keeps
/// a movie inside its own file.
final class FlashSchemeHandler: NSObject, WKURLSchemeHandler {
    nonisolated static let scheme = "parlor-flash"
    nonisolated static let host = "player"
    nonisolated static var pageURL: URL { URL(string: "\(scheme)://\(host)/index.html")! }

    private let page: Data
    private let runtimeDirectory: URL
    private let movie: URL
    private let network: FlashNetworkPolicy

    init(page: Data, runtimeDirectory: URL, movie: URL, network: FlashNetworkPolicy) {
        self.page = page
        self.runtimeDirectory = runtimeDirectory
        self.movie = movie
        self.network = network
    }

    /// The Content-Security-Policy of the page. Blocked: scripts and the wasm only from this scheme, and the page can
    /// connect nowhere else, load no frames and submit no forms. Allowed: the same, but connections may go anywhere.
    nonisolated static func contentSecurityPolicy(network: FlashNetworkPolicy) -> String {
        let own = "\(scheme):"
        let connect = network == .allowed ? "connect-src \(own) blob: data: https: http: wss: ws:" : "connect-src \(own) blob: data:"
        let media = network == .allowed ? "https: http:" : ""
        return [
            "default-src 'none'",
            "script-src \(own) 'unsafe-inline' 'unsafe-eval' 'wasm-unsafe-eval' blob:",
            "style-src \(own) 'unsafe-inline'",
            "img-src \(own) blob: data: \(media)",
            "media-src \(own) blob: data: \(media)",
            "font-src \(own) blob: data: \(media)",
            "worker-src \(own) blob:",
            connect,
            "frame-src 'none'", "object-src 'none'", "form-action 'none'", "base-uri 'none'",
        ].joined(separator: "; ")
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, url.host == Self.host else {
            task.didFailWithError(Self.refusal("that address isn't served here"))
            return
        }
        do {
            let (data, type) = try payload(for: url.path)
            var headers = [
                "Content-Type": type.hasPrefix("text/") ? "\(type); charset=utf-8" : type,
                "Content-Length": String(data.count),
                "Cache-Control": "no-store",
                "Access-Control-Allow-Origin": "\(Self.scheme)://\(Self.host)",
            ]
            if type == "text/html" { headers["Content-Security-Policy"] = Self.contentSecurityPolicy(network: network) }
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
        } catch {
            task.didFailWithError(error)
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        // Every answer is complete by the end of `start`; nothing to stop.
    }

    private func payload(for path: String) throws -> (Data, String) {
        switch path {
        case "/", "/index.html":
            return (page, "text/html")
        case "/movie.swf":
            return (try Data(contentsOf: movie), "application/x-shockwave-flash")
        default:
            guard path.hasPrefix("/ruffle/"),
                  let file = Self.resolve(String(path.dropFirst("/ruffle/".count)), in: runtimeDirectory),
                  let data = try? Data(contentsOf: file)
            else { throw Self.refusal("nothing is served at \(path)") }
            return (data, Self.mimeType(for: file.pathExtension))
        }
    }

    /// `relative` inside `directory`, or nil if it leads anywhere else. Checked on the resolved path, by whole
    /// components: a string prefix test accepts both `ruffle/../../secret` and a sibling named `ruffle-other`.
    nonisolated static func resolve(_ relative: String, in directory: URL) -> URL? {
        guard !relative.isEmpty, !relative.hasPrefix("/") else { return nil }
        let base = directory.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = base.appendingPathComponent(relative).standardizedFileURL.resolvingSymlinksInPath()
        let prefix = base.pathComponents
        guard candidate.pathComponents.count > prefix.count,
              Array(candidate.pathComponents.prefix(prefix.count)) == prefix
        else { return nil }
        return candidate
    }

    nonisolated static func mimeType(for fileExtension: String) -> String {
        switch fileExtension.lowercased() {
        case "wasm": "application/wasm"
        case "js", "mjs": "text/javascript"
        case "html": "text/html"
        case "css": "text/css"
        case "json", "map": "application/json"
        case "svg": "image/svg+xml"
        case "png": "image/png"
        case "woff2": "font/woff2"
        case "ttf": "font/ttf"
        default: "application/octet-stream"
        }
    }

    nonisolated private static func refusal(_ reason: String) -> NSError {
        NSError(domain: "Parlor.Flash", code: 404, userInfo: [NSLocalizedDescriptionKey: reason])
    }
}

/// Content rules that refuse every request to a real network address, whatever the page or the movie tries. Belt and
/// braces behind the scheme handler (which only ever sees this scheme) and the page's policy: if a request somehow
/// formed as http or a socket, the web engine itself drops it.
enum FlashContentRules {
    static let identifier = "parlor.flash.block-network"
    // One rule per scheme family: WebKit rejects "(a|b)" alternation in a url-filter ("Disjunctions are not supported").
    static let json = """
    [{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},{"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}},{"trigger":{"url-filter":"^ftp://"},"action":{"type":"block"}}]
    """
    @MainActor
    static func compile() async -> WKContentRuleList? {
        try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json)
    }
}
#endif
