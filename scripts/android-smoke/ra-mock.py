#!/usr/bin/env python3
# A scripted stand-in for the RetroAchievements server, used only by the android-qa "ra" lane (no real account or network is involved).
# usage: ra-mock.py <port> <log-file>. Every request is logged as "<r>: <form body>" with any t= (token) value masked.
import json, re, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs

PORT, LOG = int(sys.argv[1]), sys.argv[2]
GAME = 4242
PATCH = {"Success": True, "PatchData": {"ID": GAME, "Title": "Fixture Quest", "ConsoleID": 7, "ImageIcon": "/Images/000001.png",
    "RichPresencePatch": "Format:Lives\nFormatType=VALUE\n\nDisplay:\nPlaying with @Lives(0xH0000) lives\n", "Achievements": [
    {"ID": 1, "Title": "Always on", "Description": "Unlocks two seconds after the game starts", "Flags": 3, "Points": 5, "MemAddr": "0xH0000>=0.120.",
     "Author": "qa", "BadgeName": "00001", "Created": 1, "Modified": 1}], "Leaderboards": [{"ID": 9, "Title": "Fast Lap", "Description": "Lowest lap time wins", "Mem": "STA:0xH0010=77::CAN:0xH0010=78::SUB:0xH0010=79::VAL:0xH0011", "Format": "VALUE", "LowerIsBetter": True, "Hidden": False}]}}

import base64, struct, zlib
def _png(w=64, h=64, rgb=(0x2d, 0xd4, 0xbf)):
    raw = b"".join(b"\x00" + bytes(rgb) * w for _ in range(h))
    def chunk(t, d): c = struct.pack(">I", len(d)) + t + d; return c + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")
PNG = _png()

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def _send(self, obj):
        b = json.dumps(obj).encode()
        self.send_response(200); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0"))).decode()
        q = {k: v[0] for k, v in parse_qs(body).items()}
        r = q.get("r", "?")
        with open(LOG, "a") as f: f.write("%s: %s\n" % (r, re.sub(r"(^|&)t=[^&]*", r"\1t=MASKED", body)))
        if r == "login2": self._send({"Success": True, "User": q.get("u", "tester"), "DisplayName": q.get("u", "tester"), "Token": "MOCKTOKEN", "Score": 100, "SoftcoreScore": 10, "Messages": 0})
        elif r == "gameid": self._send({"Success": True, "GameID": GAME})
        elif r == "patch": self._send(PATCH)
        elif r == "startsession": self._send({"Success": True, "Unlocks": [], "HardcoreUnlocks": [], "ServerNow": 1700000000})
        elif r == "awardachievement": self._send({"Success": True, "Score": 105, "SoftcoreScore": 15, "AchievementID": int(q.get("a", "1")), "AchievementsRemaining": 0})
        elif r == "lbinfo": self._send({"Success": True, "LeaderboardData": {"LBID": int(q.get("i", "9")), "GameID": GAME, "LowerIsBetter": 1, "LBTitle": "Fast Lap", "LBDesc": "Lowest lap time wins", "LBFormat": "VALUE",
            "LBMem": "x", "LBAuthor": "qa", "LBCreated": "2020-01-01 00:00:00", "LBUpdated": "2020-01-01 00:00:00", "TotalEntries": 2, "Entries": [
            {"User": "Ace", "Rank": 1, "Index": 1, "Score": 1234, "DateSubmitted": 1700000000}, {"User": "Bea", "Rank": 2, "Index": 2, "Score": 1500, "DateSubmitted": 1700000100}]}})
        else: self._send({"Success": True})
    def do_GET(self):
        with open(LOG, "a") as f: f.write("GET %s\n" % self.path.split("?")[0])
        if self.path.split("?")[0].lower().endswith(".png"):   # badge artwork: a small solid square
            b = PNG; self.send_response(200); self.send_header("Content-Type", "image/png"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b); return
        self._send({"Success": True})

HTTPServer(("127.0.0.1", PORT), H).serve_forever()
