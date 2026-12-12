#!/usr/bin/env python3
"""Backend for the TV control page (/tv/control): runs tvctl behind a PIN.

nginx proxies /tv/api/ here. Every request must carry the PIN from
/etc/tvctl/pin in an X-PIN header.

    GET  /tvs      TV names
    GET  /status   tvctl status
    POST /start    tvctl start      (wake, wait, open Sunday Service)
    POST /stop     tvctl stop
    POST /reload   {"tv": name}     reopen the stream on one TV
"""
import hmac
import json
import subprocess
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TVCTL = "/usr/local/bin/tvctl"
CONFIG = "/etc/tvctl/tvs.json"
PIN_FILE = "/etc/tvctl/pin"
STREAM = "sundayservice-tv"

# One TV action at a time: overlapping start/stop would fight each other.
busy = threading.Lock()


def tv_names():
    with open(CONFIG) as f:
        return list(json.load(f))


def tvctl(*args, timeout=150):
    r = subprocess.run([TVCTL, *args], capture_output=True, text=True, timeout=timeout)
    return r.stdout.strip() or r.stderr.strip()


class Handler(BaseHTTPRequestHandler):
    def reply(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def authorised(self):
        with open(PIN_FILE) as f:
            pin = f.read().strip()
        if hmac.compare_digest(self.headers.get("X-PIN", ""), pin):
            return True
        self.reply(401, {"error": "wrong PIN"})
        return False

    def do_GET(self):
        if not self.authorised():
            return
        if self.path == "/tvs":
            return self.reply(200, {"tvs": tv_names()})
        if self.path == "/status":
            return self.reply(200, {"output": tvctl("status", timeout=40)})
        self.reply(404, {"error": "not found"})

    def do_POST(self):
        if not self.authorised():
            return
        length = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(length) or b"{}")
        if self.path == "/start":
            args = ["start", STREAM]
        elif self.path == "/stop":
            args = ["stop"]
        elif self.path == "/reload" and body.get("tv") in tv_names():
            args = ["--tv", body["tv"], "start", STREAM]
        else:
            return self.reply(400, {"error": "unknown action"})
        if not busy.acquire(blocking=False):
            return self.reply(409, {"error": "another action is still running - wait for it to finish"})
        try:
            self.reply(200, {"output": tvctl(*args)})
        finally:
            busy.release()

    def log_message(self, fmt, *args):
        # Keep the journal to actions, not every status poll.
        if self.command == "POST":
            super().log_message(fmt, *args)


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", 8090), Handler).serve_forever()
