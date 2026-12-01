"""A stand-in WLED device, for working on the app without a real star.

Run it with `python3 tools/fake_wled.py`, then in the app connect to this computer on
port 8099 (from the Android emulator that is `10.0.2.2:8099`). It answers the JSON
endpoints the app reads and prints every change it is sent. It does not send live
colours, so the star in the app stays a dim outline, and nothing lights up."""
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

state = {"on": True, "bri": 90, "ps": -1, "pl": -1, "transition": 7, "udpn": {"send": False, "recv": True},
         "nl": {"on": False, "dur": 60, "mode": 1, "tbri": 0, "rem": -1}, "mainseg": 0,
         "seg": [{"id": 0, "start": 0, "stop": 30, "fx": 2, "sx": 128, "ix": 128, "pal": 0, "rev": False, "frz": False,
                  "col": [[0, 120, 255], [0, 0, 0], [0, 0, 0]]},
                 {"id": 1, "start": 30, "stop": 60, "fx": 2, "sx": 128, "ix": 128, "pal": 0, "rev": False, "frz": True,
                  "col": [[0, 120, 255], [0, 0, 0], [0, 0, 0]]}]}
info = {"brand": "WLED", "name": "Porch Star", "ver": "16.0.1", "leds": {"count": 60, "pwr": 100, "maxpwr": 850}, "cpalcount": 0,
        "cpalmax": 10, "time": "2026-11-30, 23:30:00", "wifi": {"signal": 60}, "uptime": 100, "freeheap": 20000}
files = {"/presets.json": {"0": {}, "1": {"n": "Blue", "on": True}, "2": {"n": "Red", "on": True}},
         "/star.json": {"cornerLeds": [0, 6, 12, 18, 24, 30, 36, 42, 48, 54]}}
routes = {"/json/info": info, "/json/effects": ["Solid", "Blink", "Breathe"], "/json/palettes": ["Default", "Party"],
          "/json/fxdata": ["", "!,!;!;!", "!,!;!;!"],
          "/json/cfg": {"def": {"ps": 1}, "timers": {"ins": [{"en": 1, "hour": 18, "min": 0, "macro": 1, "dow": 127}]},
                        "if": {"live": {"en": True, "rlm": False}, "ntp": {"lt": 0, "ln": 0}}}}

class FakeWledHandler(BaseHTTPRequestHandler):
    def send_json(self, body, status_code=200):
        encoded_body = json.dumps(body).encode()
        self.send_response(status_code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(encoded_body)))
        self.end_headers()
        self.wfile.write(encoded_body)

    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/edit" and "func=delete" in self.path:
            file_name = self.path.split("path=")[1]
            print("DELETE", file_name, flush=True)
            files.pop(file_name, None)
            return self.send_json("File deleted")
        if path == "/json/state":
            return self.send_json(state)
        if path in files:
            return self.send_json(files[path])
        if path in routes:
            return self.send_json(routes[path])
        self.send_json({"error": 404}, 404)

    def do_POST(self):
        request_body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if self.path == "/upload":
            upload_text = request_body.decode(errors="replace")
            file_name = upload_text.split('filename="')[1].split('"')[0]
            file_content = upload_text.split("\r\n\r\n", 1)[1].rsplit("\r\n--", 1)[0]
            print("UPLOAD", file_name, file_content[:80], flush=True)
            files[file_name] = json.loads(file_content)
            return self.send_json("File Uploaded!")
        patch = json.loads(request_body)
        if self.path == "/json/cfg":
            print("CFG", json.dumps(patch)[:160], flush=True)
            return self.send_json({"success": True})
        # v and time ride along on every request from the app, so they are left out of the log
        shown_patch = {key: value for key, value in patch.items() if key not in ("v", "time")}
        print("STATE", json.dumps(shown_patch)[:200], flush=True)
        for key in ("on", "bri"):
            if key in patch:
                state[key] = patch[key]
        if "udpn" in patch:
            state["udpn"].update(patch["udpn"])
        self.send_json(state if patch.get("v") else {"success": True})

    def log_message(self, *args):
        pass


ThreadingHTTPServer(("0.0.0.0", 8099), FakeWledHandler).serve_forever()
