import Foundation
import WebKit
#if os(iOS)
import UIKit
typealias Img = UIImage
#else
import AppKit
typealias Img = NSImage
#endif

let root = Bundle.main.resourceURL!.appendingPathComponent("rig")
let logFile: FileHandle? = ProcessInfo.processInfo.environment["RIGLOG"].flatMap { FileManager.default.createFile(atPath: $0, contents: nil); return FileHandle(forWritingAtPath: $0) }
let diagScript = """
(()=>{ const out=[]; try { const p=document.querySelector('ruffle-player'); if(!p) return 'no player'; const k=p.shadowRoot.querySelector('canvas');
 out.push('vis='+document.visibilityState, 'playing='+(()=>{try{return p.ruffle().isPlaying}catch(e){return e}})(), 'audio='+(window.parlorAudio?window.parlorAudio.taps.map(t=>t.context.state).join():''));
 if(k){ const t=document.createElement('canvas'); t.width=t.height=24; const x=t.getContext('2d'); x.drawImage(k,0,0,24,24); const d=x.getImageData(0,0,24,24).data; const s=new Set(); for(let i=0;i<d.length;i+=4) s.add(d[i]+','+d[i+1]+','+d[i+2]+','+d[i+3]); out.push('canvascolours='+s.size+' first='+[...s].slice(0,3).join(';'));
  let e=k; while(e){ const c=e.nodeType===1?getComputedStyle(e):null; if(c){ const r=e.getBoundingClientRect(); out.push('<'+e.tagName+(e.id?'#'+e.id:'')+' '+[r.x,r.y,r.width,r.height].map(Math.round).join(',')+' '+c.display+' '+c.visibility+' o='+c.opacity+' z='+c.zIndex+' pos='+c.position+' bg='+c.backgroundColor+' ov='+c.overflow+' tf='+c.transform+' cv='+c.contentVisibility+'>'); } e=e.parentNode||e.host; if(e instanceof ShadowRoot) e=e.host; if(e===document) break; }
  out.push('at centre: '+(p.shadowRoot.elementsFromPoint?p.shadowRoot.elementsFromPoint(200,150).map(e=>e.tagName+'#'+e.id).join('>'):'')+' doc: '+document.elementsFromPoint(200,150).map(e=>e.tagName+'#'+e.id).join('>')); }
 } catch(e) { out.push('THREW '+e+' '+(e&&e.stack)) } return out.join(' | '); })()
"""
func say(_ s: String) { print(s); fflush(stdout); logFile?.write(Data((s + "\n").utf8)) }

struct Case: Decodable { var name: String; var runtime: String; var page: String; var renderer: String?; var quality: String?; var game: String; var seconds: Double?; var script: String?; var inject: String? }

@MainActor final class Runner: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    var cases: [Case] = [], web: WKWebView?, i = 0, started = Date(), log: [String] = []
    var place: ((WKWebView) -> Void)!
    func begin() { cases = try! JSONDecoder().decode([Case].self, from: Data(contentsOf: root.appendingPathComponent("cases.json"))); next() }
    func next() {
        web?.removeFromSuperview(); web = nil
        guard i < cases.count else { say("RIG-DONE"); exit(0) }
        let c = cases[i]; log = []; started = Date()
        say("CASE \(c.name) runtime=\(c.runtime) page=\(c.page) renderer=\(c.renderer ?? "default") quality=\(c.quality ?? "high") game=\(c.game)")
        var html = try! String(contentsOf: root.appendingPathComponent(c.page), encoding: .utf8)
        if let r = c.renderer { html = html.replacingOccurrences(of: "await attempt(null)", with: "await attempt(\"\(r)\")").replacingOccurrences(of: "const RENDERERS = [null, ", with: "const RENDERERS = [\"\(r)\", ") }
        html = html.replacingOccurrences(of: "logLevel: \"warn\"", with: "logLevel: \"info\"")
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.mediaTypesRequiringUserActionForPlayback = []
        #if os(iOS)
        cfg.allowsInlineMediaPlayback = true
        #endif
        cfg.setURLSchemeHandler(FlashSchemeHandler(page: Data(html.utf8), runtimeDirectory: root.appendingPathComponent(c.runtime), movie: root.appendingPathComponent("games/\(c.game)"), network: .blocked), forURLScheme: FlashSchemeHandler.scheme)
        let tap = """
        (function(){ const send=(k,a)=>{ try{ webkit.messageHandlers.parlor.postMessage({type:"console",text:k+" "+Array.from(a).map(x=>x&&x.stack?String(x)+" "+x.stack:String(x)).join(" ").slice(0,900)}) }catch(e){} };
          for (const k of ["log","info","warn","error"]) { const o=console[k]; console[k]=function(){ send(k,arguments); return o.apply(console,arguments); }; }
          window.addEventListener("error",e=>send("onerror",[e.message])); window.addEventListener("unhandledrejection",e=>send("unhandled",[e.reason]));
          const g=HTMLCanvasElement.prototype.getContext; HTMLCanvasElement.prototype.getContext=function(t,a){ if(t!=="2d"&&!this.__w){ this.__w=1; this.addEventListener("webglcontextlost",e=>send("LOST",[t,e.statusMessage])); } const r=g.call(this,t,a); if(t!=="2d") send("getContext",[t,JSON.stringify(a||{}),r?"ok":"null"]); return r; };
          window.__raf=0; const tick=()=>{window.__raf++; requestAnimationFrame(tick)}; requestAnimationFrame(tick);
        })();
        """
        cfg.userContentController.addUserScript(WKUserScript(source: tap + (c.inject ?? ""), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        cfg.userContentController.add(self, name: "parlor")
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.navigationDelegate = self
        web = w; place(w)
        w.load(URLRequest(url: FlashSchemeHandler.pageURL))
        let idx = i
        DispatchQueue.main.asyncAfter(deadline: .now() + (c.seconds ?? 12)) { [weak self] in Task { @MainActor in guard let self, self.i == idx else { return }; await self.finish(c) } }
    }
    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let b = m.body as? [String: Any], let t = b["type"] as? String, m.webView === web else { return }
        let c = cases[i], at = String(format: "%.2f", Date().timeIntervalSince(started))
        switch t {
        case "page":
            say("  \(at) page")
            let config: [String: Any] = ["saves": [:], "muted": false, "forceCanvas": false, "settings": ["scale": "showAll", "network": false, "quality": c.quality ?? "high"]]
            web?.evaluateJavaScript("parlorPlayer.load(\(String(data: try! JSONSerialization.data(withJSONObject: config), encoding: .utf8)!))")
        case "saves", "screenshot": break
        case "console": if log.count < 60 { let s = "  \(at) \(b["text"] ?? "")"; log.append(s); say(s) }
        default: say("  \(at) MSG \(String(describing: b).replacingOccurrences(of: "\n", with: " ").prefix(500))")
        }
    }
    func js(_ s: String) async -> String {
        await withCheckedContinuation { k in web!.evaluateJavaScript(s) { v, e in k.resume(returning: v.map { "\($0)" } ?? "ERR \(e?.localizedDescription ?? "")") } }
    }
    func finish(_ c: Case) async {
        let p = await js("(()=>{const s=document.querySelector('ruffle-player')?.shadowRoot?.querySelector('#panic'); return s? 'PANIC '+Array.from(s.querySelectorAll('textarea,pre')).map(x=>x.value||x.textContent).join('|').slice(0,1500):'no panic screen'})()")
        say("  panic: \(p)")
        let a = Double(await js("window.__raf")) ?? 0
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        let b = Double(await js("window.__raf")) ?? 0
        say("  raf/s: \(String(format: "%.1f", (b - a) / 3))  canvas: \(await js("(()=>{const k=document.querySelector('ruffle-player')?.shadowRoot?.querySelector('canvas');return k?k.width+'x'+k.height:'none'})()"))")
        if let s = c.script { _ = await js(s); try? await Task.sleep(nanoseconds: 4_000_000_000) }
        say("  diag: \(await js(diagScript))")
        #if os(macOS)
        let shotFile = "/tmp/shot-\(c.name).png"
        let sc0 = Process(); sc0.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); sc0.arguments = ["-x", shotFile]; try? sc0.run(); sc0.waitUntilExit()
        if let big = NSImage(contentsOfFile: shotFile) {
            let small = NSImage(size: NSSize(width: 480, height: 480 * big.size.height / big.size.width)); small.lockFocus(); big.draw(in: NSRect(origin: .zero, size: small.size)); small.unlockFocus()
            if let d = jpeg(small) { say("IMG-BEGIN screen-\(c.name)"); say(d.base64EncodedString(options: .lineLength76Characters)); say("IMG-END") }
        }
        #endif
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        let img: Img? = await withCheckedContinuation { k in let sc = WKSnapshotConfiguration(); sc.snapshotWidth = 360; web!.takeSnapshot(with: sc) { i, _ in k.resume(returning: i) } }
        if let img, let d = jpeg(img) { say("IMG-BEGIN \(c.name)"); say(d.base64EncodedString(options: .lineLength76Characters)); say("IMG-END") } else { say("  no snapshot") }
        i += 1; next()
    }
    func jpeg(_ i: Img) -> Data? {
        #if os(iOS)
        return i.jpegData(compressionQuality: 0.6)
        #else
        guard let t = i.tiffRepresentation, let r = NSBitmapImageRep(data: t) else { return nil }
        return r.representation(using: .jpeg, properties: [.compressionFactor: 0.6])
        #endif
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { say("  WEB PROCESS DIED") }
}

#if os(iOS)
@main final class AppMain: UIResponder, UIApplicationDelegate {
    var window: UIWindow?; let r = Runner()
    func application(_ a: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let w = UIWindow(frame: UIScreen.main.bounds); let vc = UIViewController(); vc.view.backgroundColor = .gray; w.rootViewController = vc; w.makeKeyAndVisible(); window = w
        r.place = { v in v.frame = CGRect(x: 0, y: 110, width: vc.view.bounds.width, height: 460); vc.view.addSubview(v) }
        DispatchQueue.main.async { say("OS \(UIDevice.current.systemVersion)"); self.r.begin() }
        return true
    }
}
#else
@main enum AppMain {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.regular)
        let win = NSWindow(contentRect: NSRect(x: 50, y: 50, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        win.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true)
        let r = Runner()
        r.place = { v in v.frame = win.contentView!.bounds; win.contentView!.addSubview(v) }
        DispatchQueue.main.async { say("OS \(ProcessInfo.processInfo.operatingSystemVersionString)"); r.begin() }
        withExtendedLifetime(r) { app.run() }
    }
}
#endif
