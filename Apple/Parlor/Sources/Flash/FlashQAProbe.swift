// SPDX-License-Identifier: AGPL-3.0-or-later
#if !os(tvOS) && DEBUG
import Foundation
import WebKit

/// Debug builds only: lets a QA run look inside the player page without Safari's inspector.
///   `--flash-probe-js <file> --flash-probe-out <file> [--flash-probe-after <seconds>]`
/// runs the JavaScript in `<file>` (an async function body that returns a JSON-able value) in the page, that many seconds
/// after the movie is ready, and writes what it returned (or the error) to `<out>`. Used by `docs/FLASH.md` section 12.
enum FlashQAProbe {
    @MainActor static func runIfRequested(_ host: FlashHost?) {
        let a = ProcessInfo.processInfo.arguments
        func arg(_ k: String) -> String? { a.firstIndex(of: k).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        guard let js = arg("--flash-probe-js"), let out = arg("--flash-probe-out"), let source = try? String(contentsOfFile: js, encoding: .utf8) else { return }
        let after = arg("--flash-probe-after").flatMap(Double.init) ?? 2
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(after * 1e9))
            guard let web = host?.webView else { return }
            var text: String
            do {
                let value = try await web.callAsyncJavaScript(source, arguments: [:], in: nil, contentWorld: .page)
                if let s = value as? String { text = s }
                else if let v = value, JSONSerialization.isValidJSONObject(v), let d = try? JSONSerialization.data(withJSONObject: v, options: [.prettyPrinted, .sortedKeys]) { text = String(data: d, encoding: .utf8) ?? "" }
                else { text = "\(String(describing: value))" }
            } catch { text = "PROBE ERROR: \(error)" }
            try? text.write(toFile: out, atomically: true, encoding: .utf8)
        }
    }
}
#endif
