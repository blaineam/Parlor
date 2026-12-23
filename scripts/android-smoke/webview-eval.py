#!/usr/bin/env python3
"""usage: webview-eval.py <package> <javascript>  evaluates an expression in the debug app's web view (DevTools over adb) and prints the result.
Only the standard library: a tiny WebSocket client is enough for one request."""
import base64, json, os, socket, struct, subprocess, sys, urllib.request

pkg, js = sys.argv[1], sys.argv[2]
pid = subprocess.run(["adb", "shell", "pidof", pkg], capture_output=True, text=True).stdout.split()
if not pid:
    sys.exit("no process")
subprocess.run(["adb", "forward", "tcp:9333", f"localabstract:webview_devtools_remote_{pid[0]}"], check=True, stdout=subprocess.DEVNULL)
pages = json.load(urllib.request.urlopen("http://127.0.0.1:9333/json", timeout=10))
page = next(p for p in pages if p.get("type") == "page")
path = page["webSocketDebuggerUrl"].split("9333", 1)[-1] if "9333" in page["webSocketDebuggerUrl"] else "/" + page["webSocketDebuggerUrl"].split("/", 3)[3]
s = socket.create_connection(("127.0.0.1", 9333), 15)
s.sendall(f"GET {path} HTTP/1.1\r\nHost: 127.0.0.1:9333\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: {base64.b64encode(os.urandom(16)).decode()}\r\nSec-WebSocket-Version: 13\r\n\r\n".encode())
f = s.makefile("rb")
while f.readline().strip():
    pass
msg = json.dumps({"id": 1, "method": "Runtime.evaluate", "params": {"expression": js, "awaitPromise": True, "returnByValue": True}}).encode()
mask = os.urandom(4)
s.sendall(b"\x81" + (bytes([0x80 | len(msg)]) if len(msg) < 126 else b"\xfe" + struct.pack(">H", len(msg))) + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(msg)))
while True:
    h = f.read(2); n = h[1] & 127
    if n == 126: n = struct.unpack(">H", f.read(2))[0]
    elif n == 127: n = struct.unpack(">Q", f.read(8))[0]
    r = json.loads(f.read(n))
    if r.get("id") == 1:
        print(json.dumps(r["result"].get("result", r).get("value", r)))
        break
