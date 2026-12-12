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
     "Author": "qa", "BadgeName": "00001", "Created": 1, "Modified": 1}], "Leaderboards": []}}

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
        else: self._send({"Success": True})
    def do_GET(self):
        with open(LOG, "a") as f: f.write("GET %s\n" % self.path.split("?")[0])
        self._send({"Success": True})

HTTPServer(("127.0.0.1", PORT), H).serve_forever()
