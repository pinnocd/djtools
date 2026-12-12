#!/usr/bin/env python3
"""Control the venue's LG webOS TVs over the network.

    tvctl show [stream]   open the full-screen player for a mediamtx path (default sundayservice-tv)
    tvctl url <url>       open any URL in the TV browser
    tvctl start [stream]  wake the TVs, wait for them, then open the stream (default sundayservice-tv)
    tvctl stop            put the TVs in standby (same as off)
    tvctl on              wake the TVs (needs "Turn on via Wi-Fi" enabled on each TV)
    tvctl off             put the TVs in standby
    tvctl toast <text>    show a message on each TV
    tvctl status          show which app each TV is running
    tvctl keepawake       dismiss screen savers / blanked screens (run every 15 seconds by a timer)

Add --tv "Front Left" (repeatable) to act on specific TVs only. TVs and their pairing
keys live in /etc/tvctl/tvs.json: {"Front Left": {"ip": ..., "mac": ..., "key": ...}}.
"""
import argparse
import asyncio
import json
import socket
import ssl
import sys

import websockets

CONFIG = "/etc/tvctl/tvs.json"
PLAYER = "http://{host}/tv/?s={stream}"
# mediamtx's own WebRTC page: what the TVs are made full screen on by hand.
STREAM_PAGE = "http://{host}:8889/{stream}"
WAKE_WAIT = 90  # seconds for a woken TV to come online

# Unsigned manifest: the TVs reject the signed one open-source clients share
# ("blacklisted certificate"), but accept these permissions after a one-time prompt.
PERMISSIONS = [
    "LAUNCH", "LAUNCH_WEBAPP", "APP_TO_APP", "CLOSE", "TEST_OPEN", "TEST_PROTECTED",
    "CONTROL_AUDIO", "CONTROL_DISPLAY", "CONTROL_INPUT_JOYSTICK",
    "CONTROL_INPUT_MEDIA_RECORDING", "CONTROL_INPUT_MEDIA_PLAYBACK", "CONTROL_INPUT_TV",
    "CONTROL_POWER", "CONTROL_TV_SCREEN", "READ_APP_STATUS", "READ_CURRENT_CHANNEL",
    "READ_INPUT_DEVICE_LIST", "READ_NETWORK_STATE", "READ_RUNNING_APPS",
    "READ_TV_CHANNEL_LIST", "WRITE_NOTIFICATION_TOAST", "READ_POWER_STATE",
    "READ_COUNTRY_INFO", "CONTROL_INPUT_TEXT", "CONTROL_MOUSE_AND_KEYBOARD",
    "READ_INSTALLED_APPS", "READ_SETTINGS",
]


def tls():
    # The TVs use self-signed certificates.
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    return ctx


class TV:
    def __init__(self, name, ip, key):
        self.name, self.ip, self.key = name, ip, key
        self.ws = None
        self.n = 0

    async def __aenter__(self):
        self.ws = await websockets.connect(f"wss://{self.ip}:3001", ssl=tls(), open_timeout=20)
        await self.ws.send(json.dumps({"type": "register", "id": "reg", "payload": {
            "client-key": self.key, "pairingType": "PROMPT",
            "manifest": {"manifestVersion": 1, "appVersion": "1.1", "permissions": PERMISSIONS}}}))
        while True:
            msg = json.loads(await asyncio.wait_for(self.ws.recv(), 15))
            if msg.get("type") == "registered":
                return self
            if msg.get("type") == "error":
                raise RuntimeError(msg.get("error"))

    async def __aexit__(self, *exc):
        await self.ws.close()

    async def request(self, uri, payload=None):
        self.n += 1
        rid = f"r{self.n}"
        await self.ws.send(json.dumps({"type": "request", "id": rid, "uri": uri, "payload": payload or {}}))
        while True:
            msg = json.loads(await asyncio.wait_for(self.ws.recv(), 10))
            if msg.get("id") == rid:
                if msg.get("type") == "error":
                    raise RuntimeError(msg.get("error"))
                return msg.get("payload", {})

    async def press(self, button):
        path = (await self.request("ssap://com.webos.service.networkinput/getPointerInputSocket"))["socketPath"]
        async with websockets.connect(path, ssl=tls(), open_timeout=10) as pointer:
            await pointer.send(f"type:button\nname:{button}\n\n")
            await asyncio.sleep(0.5)


async def run(tv, args):
    async with TV(tv["name"], tv["ip"], tv["key"]) as t:
        if args.cmd == "show":
            await t.request("ssap://system.launcher/open",
                            {"target": PLAYER.format(host=args.host, stream=args.stream)})
            # Fullscreen and unmuting need user input; a remote OK press counts.
            await asyncio.sleep(8)
            await t.press("ENTER")
            return "showing " + args.stream
        if args.cmd == "start":
            # A TV that has only just woken can still switch to live TV or its
            # home screen after we open the browser, so check it stayed in front.
            for _ in range(4):
                await t.request("ssap://system.launcher/open",
                                {"target": STREAM_PAGE.format(host=args.host, stream=args.stream)})
                await asyncio.sleep(6)
                app = await t.request("ssap://com.webos.applicationManager/getForegroundAppInfo")
                if app.get("appId") == "com.webos.app.browser":
                    return "on, showing " + args.stream
            return "FAILED: on, but the browser keeps getting replaced - press Reload"
        if args.cmd == "url":
            await t.request("ssap://system.launcher/open", {"target": args.url})
            return "opened " + args.url
        if args.cmd in ("off", "stop"):
            await t.request("ssap://system/turnOff")
            return "standby"
        if args.cmd == "toast":
            await t.request("ssap://system.notifications/createToast", {"message": args.text})
            return "toast shown"
        if args.cmd == "status":
            app = await t.request("ssap://com.webos.applicationManager/getForegroundAppInfo")
            power = await t.request("ssap://com.webos.service.tvpower/power/getPowerState")
            return f"{app.get('appId') or '(nothing)'}, {power.get('state')}"
        if args.cmd == "keepawake":
            # The TVs count a playing browser video as idle and drop into a clock
            # screen saver ("press any button except power"); OK dismisses it.
            state = (await t.request("ssap://com.webos.service.tvpower/power/getPowerState")).get("state")
            if state == "Screen Off":
                await t.request("ssap://com.webos.service.tvpower/power/turnOnScreen", {"standbyMode": "active"})
                return "screen was off, turned on"
            if state == "Screen Saver":
                await t.press("ENTER")
                return "screen saver dismissed"
            return None


async def online(ip, timeout, rewake=None):
    """Wait until a TV's control port answers, calling rewake() every 10 s."""
    loop = asyncio.get_running_loop()
    deadline = loop.time() + timeout
    next_wake = loop.time() + 10
    while True:
        if rewake and loop.time() >= next_wake:
            # A TV that went to standby moments ago can miss the first wake packet.
            rewake()
            next_wake = loop.time() + 10
        try:
            _, w = await asyncio.wait_for(asyncio.open_connection(ip, 3001), 2)
            w.close()
            return True
        except (OSError, asyncio.TimeoutError):
            if loop.time() > deadline:
                return False
            await asyncio.sleep(2)


def wake(tvs, quiet=False):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    for tv in tvs:
        packet = b"\xff" * 6 + bytes.fromhex(tv["mac"].replace(":", "")) * 16
        for _ in range(3):
            sock.sendto(packet, ("255.255.255.255", 9))
        if not quiet:
            print(f"{tv['name']}: wake packet sent")


async def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--tv", action="append", help="only these TVs, e.g. --tv 'TV 2'")
    p.add_argument("--host", default=None, help="player host (default: this machine's LAN IP)")
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("show").add_argument("stream", nargs="?", default="sundayservice-tv")
    sub.add_parser("url").add_argument("url")
    sub.add_parser("start").add_argument("stream", nargs="?", default="sundayservice-tv")
    sub.add_parser("stop")
    sub.add_parser("on")
    sub.add_parser("off")
    sub.add_parser("toast").add_argument("text")
    sub.add_parser("status")
    sub.add_parser("keepawake")
    args = p.parse_args()

    with open(CONFIG) as f:
        tvs = [dict(name=name, **tv) for name, tv in json.load(f).items()]
    if args.tv:
        tvs = [tv for tv in tvs if tv["name"] in args.tv]
    if not tvs:
        sys.exit("no matching TVs")

    if args.cmd == "on":
        wake(tvs)
        return
    if args.cmd == "start":
        wake(tvs, quiet=True)
    if args.host is None:
        # The LAN address the TVs can reach us on.
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect((tvs[0]["ip"], 9))
        args.host = s.getsockname()[0]

    async def one(tv):
        if args.cmd == "keepawake" and not await online(tv["ip"], 0):
            return tv["name"], None  # off or unreachable: nothing to keep awake
        if args.cmd == "start" and not await online(tv["ip"], WAKE_WAIT, lambda: wake([tv], quiet=True)):
            return tv["name"], "FAILED: didn't come online - turn it on with the remote, then press Start again"
        try:
            return tv["name"], await run(tv, args)
        except Exception as e:
            return tv["name"], f"FAILED: {type(e).__name__} {e}"

    for name, result in await asyncio.gather(*(one(tv) for tv in tvs)):
        if result is not None:  # keepawake stays quiet when nothing needed doing
            print(f"{name}: {result}")


if __name__ == "__main__":
    asyncio.run(main())
