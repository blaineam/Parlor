// Flash QA probe: what the page can reach, what it stores, how audio and the canvas came up.
// Run with: --flash-probe-js probe-env.js --flash-probe-out out.json (a LOCAL_PORT of a listening server is optional).
const out = { net: {}, storage: {}, audio: {}, canvas: {} };
const withTimeout = (p, ms) => Promise.race([p, new Promise((_, rej) => setTimeout(() => rej(new Error("timeout")), ms))]);
async function t(name, fn) { try { out.net[name] = "ALLOWED: " + await withTimeout(fn(), 4000); } catch (e) { out.net[name] = "blocked: " + e; } }
out.url = location.href; out.origin = location.origin; out.secure = isSecureContext;
await t("fetch_https", () => fetch("https://example.com/", { mode: "no-cors" }).then(r => r.type));
await t("fetch_http", () => fetch("http://example.com/", { mode: "no-cors" }).then(r => r.type));
await t("fetch_loopback", () => fetch("http://127.0.0.1:8099/probe-fetch", { mode: "no-cors" }).then(r => r.type));
await t("xhr_loopback", () => new Promise((res, rej) => { const x = new XMLHttpRequest(); x.open("GET", "http://127.0.0.1:8099/probe-xhr"); x.onload = () => res(x.status); x.onerror = () => rej(new Error("xhr error")); x.send(); }));
await t("ws_loopback", () => new Promise((res, rej) => { const w = new WebSocket("ws://127.0.0.1:8099/probe-ws"); w.onopen = () => res("open"); w.onerror = () => rej(new Error("ws error")); w.onclose = () => rej(new Error("ws closed")); }));
await t("img_loopback", () => new Promise((res, rej) => { const i = new Image(); i.onload = () => res("loaded"); i.onerror = () => rej(new Error("img error")); i.src = "http://127.0.0.1:8099/probe-img?" + Date.now(); }));
await t("fetch_own_page", () => fetch("index.html").then(r => r.status));
await t("fetch_movie", () => fetch("movie.swf").then(r => r.status + " " + r.headers.get("content-type")));
await t("fetch_escape", () => fetch("ruffle/../../Info.plist").then(r => r.status));
await t("fetch_abs_path", () => fetch("/etc/hosts").then(r => r.status));
await t("fetch_file_url", () => fetch("file:///etc/hosts").then(r => r.status));
try { localStorage.setItem("qa-probe", "1"); out.storage.setGet = localStorage.getItem("qa-probe"); localStorage.removeItem("qa-probe"); } catch (e) { out.storage.setGet = "ERR " + e; }
try { out.storage.keys = Object.keys(localStorage); } catch (e) { out.storage.keys = "ERR " + e; }
out.audio.hasAudioContext = typeof AudioContext;
out.audio.taps = (window.parlorAudio ? window.parlorAudio.taps : []).map(x => x.context.state);
out.audio.speakersOn = window.parlorAudio && window.parlorAudio.speakersOn;
try { const c = new AudioContext(); out.audio.freshState = c.state; await withTimeout(c.resume(), 1500).catch(() => {}); out.audio.afterResume = c.state; } catch (e) { out.audio.err = String(e); }
const p = document.querySelector("ruffle-player"); const cv = p && p.shadowRoot && p.shadowRoot.querySelector("canvas");
out.canvas.present = !!cv;
if (cv) {
  out.canvas.size = [cv.width, cv.height]; out.canvas.css = [cv.clientWidth, cv.clientHeight];
  out.canvas.kind = cv.getContext("webgl2") ? "webgl2" : cv.getContext("webgl") ? "webgl" : cv.getContext("2d") ? "2d" : "unknown";
  out.canvas.renderer = window.RufflePlayer && window.RufflePlayer.config && window.RufflePlayer.config.preferredRenderer || "(auto)";
}
out.panic = !!(p && p.shadowRoot && p.shadowRoot.querySelector("#panic"));
out.ruffle = { version: window.RufflePlayer && window.RufflePlayer.version, hasPlayerAPI: typeof window.parlorPlayer, metadata: p && p.ruffle && p.ruffle().metadata };
out.media = { recorder: typeof MediaRecorder, captureStream: typeof HTMLCanvasElement.prototype.captureStream, mp4: typeof MediaRecorder !== "undefined" && MediaRecorder.isTypeSupported("video/mp4"), webm: typeof MediaRecorder !== "undefined" && MediaRecorder.isTypeSupported("video/webm") };
return out;
