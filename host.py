#!/usr/bin/env python3
"""Reference native messaging host for RediWM browser media.

Each tab owns a separate MPRIS service and session-bus connection.
Firefox native messaging uses a native-endian uint32 length followed by JSON.
"""
import asyncio
import json
import os
import re
import secrets
import struct
import sys
import time

from dbus_fast import BusType, PropertyAccess, Variant
from dbus_fast.aio import MessageBus
from dbus_fast.service import ServiceInterface, dbus_property, method, signal

OBJECT_PATH = "/org/mpris/MediaPlayer2"
LOG = os.path.expanduser("~/.cache/rediwm-browser-integration.log")


def browser_name():
    """Return the launching browser name for MPRIS and DesktopEntry."""
    try:
        with open(f"/proc/{os.getppid()}/comm") as f:
            name = f.read().strip()
    except OSError:
        return "firefox"
    name = re.sub(r"-bin$", "", name.lower())
    return re.sub(r"[^a-z0-9_]", "_", name) or "firefox"


BROWSER = browser_name()
# Tab IDs are only unique within one browser instance. Separate processes and
# profiles must never contend for the same well-known MPRIS bus name.
BUS_NAME = f"org.mpris.MediaPlayer2.{BROWSER}.instance{secrets.token_hex(8)}"
MAX_MESSAGE = 1024 * 1024


def log(*a):
    try:
        with open(LOG, "a") as f:
            print(time.strftime("%F %T"), *a, file=f)
    except OSError:
        pass


output = sys.stdout.buffer


def send(msg):
    data = json.dumps(msg).encode()
    output.write(struct.pack("@I", len(data)) + data)
    output.flush()


class Root(ServiceInterface):
    def __init__(self, player):
        super().__init__("org.mpris.MediaPlayer2")
        self.j = player

    @method()
    def Raise(self):
        send({"id": self.j.id, "cmd": "raise"})

    @method()
    def Quit(self):
        pass

    @dbus_property(access=PropertyAccess.READ)
    def CanQuit(self) -> "b":
        return False

    @dbus_property(access=PropertyAccess.READ)
    def CanRaise(self) -> "b":
        return True

    @dbus_property(access=PropertyAccess.READ)
    def HasTrackList(self) -> "b":
        return False

    @dbus_property(access=PropertyAccess.READ)
    def Identity(self) -> "s":
        return self.j.identity

    @dbus_property(access=PropertyAccess.READ)
    def DesktopEntry(self) -> "s":
        return BROWSER

    @dbus_property(access=PropertyAccess.READ)
    def SupportedUriSchemes(self) -> "as":
        return []

    @dbus_property(access=PropertyAccess.READ)
    def SupportedMimeTypes(self) -> "as":
        return []


class PlayerInterface(ServiceInterface):
    def __init__(self, player):
        super().__init__("org.mpris.MediaPlayer2.Player")
        self.j = player

    def command(self, cmd, **extra):
        send({"id": self.j.id, "cmd": cmd, **extra})

    @method()
    def Next(self):
        self.command("next")

    @method()
    def Previous(self):
        self.command("prev")

    @method()
    def Pause(self):
        self.command("pause")

    @method()
    def PlayPause(self):
        self.command("playpause")

    @method()
    def Stop(self):
        self.command("stop")

    @method()
    def Play(self):
        self.command("play")

    @method()
    def Seek(self, offset: "x"):
        self.command("seek", to=max(0.0, self.j.position() + offset / 1e6))

    @method()
    def SetPosition(self, track: "o", pos: "x"):
        if track == self.j.track_id() and pos >= 0:
            self.command("seek", to=pos / 1e6)

    @method()
    def OpenUri(self, uri: "s"):
        pass

    @signal()
    def Seeked(self, pos) -> "x":
        return pos

    @dbus_property(access=PropertyAccess.READ)
    def PlaybackStatus(self) -> "s":
        return "Playing" if self.j.state.get("playing") else "Paused"

    @dbus_property(access=PropertyAccess.READ)
    def Metadata(self) -> "a{sv}":
        return self.j.metadata()

    @dbus_property(access=PropertyAccess.READ)
    def Position(self) -> "x":
        return int(self.j.position() * 1e6)

    @dbus_property()
    def Volume(self) -> "d":
        return 1.0

    @Volume.setter
    def Volume(self, v: "d"):
        pass

    @dbus_property(access=PropertyAccess.READ)
    def Rate(self) -> "d":
        return float(self.j.state.get("rate") or 1.0)

    @dbus_property(access=PropertyAccess.READ)
    def MinimumRate(self) -> "d":
        return 0.25

    @dbus_property(access=PropertyAccess.READ)
    def MaximumRate(self) -> "d":
        return 4.0

    @dbus_property(access=PropertyAccess.READ)
    def CanGoNext(self) -> "b":
        return bool(self.j.state.get("canNext"))

    @dbus_property(access=PropertyAccess.READ)
    def CanGoPrevious(self) -> "b":
        return bool(self.j.state.get("canPrev"))

    @dbus_property(access=PropertyAccess.READ)
    def CanPlay(self) -> "b":
        return True

    @dbus_property(access=PropertyAccess.READ)
    def CanPause(self) -> "b":
        return True

    @dbus_property(access=PropertyAccess.READ)
    def CanSeek(self) -> "b":
        return bool(self.j.state.get("canSeek"))

    @dbus_property(access=PropertyAccess.READ)
    def CanControl(self) -> "b":
        return True


class Player:
    def __init__(self, tab_id, identity):
        self.id = tab_id
        self.identity = identity
        self.state = {}
        self.t = time.monotonic()
        self.track = 0
        self.bus = None
        self.root = Root(self)
        self.interface = PlayerInterface(self)

    async def connect(self):
        self.bus = await MessageBus(bus_type=BusType.SESSION).connect()
        self.bus.export(OBJECT_PATH, self.root)
        self.bus.export(OBJECT_PATH, self.interface)
        await self.bus.request_name(f"{BUS_NAME}.tab{self.id}")

    def close(self):
        if self.bus:
            self.bus.disconnect()
            self.bus = None

    def track_id(self):
        return f"/org/mpris/MediaPlayer2/{BROWSER}/tab{self.id}/t{self.track}"

    def position(self):
        e = self.state
        pos = float(e.get("position") or 0)
        if e.get("playing"):
            pos += (time.monotonic() - self.t) * float(e.get("rate") or 1)
        dur = float(e.get("duration") or 0)
        return min(pos, dur) if dur > 0 else pos

    def metadata(self):
        e = self.state
        md = {
            "mpris:track_id": Variant("o", self.track_id()),
            "xesam:title": Variant("s", e.get("title") or self.identity),
            "xesam:url": Variant("s", e.get("url") or ""),
        }
        artist = e.get("artist") or e.get("site") or ""
        if artist:
            md["xesam:artist"] = Variant("as", [artist])
        if e.get("album"):
            md["xesam:album"] = Variant("s", e["album"])
        if e.get("art"):
            md["mpris:artUrl"] = Variant("s", e["art"])
        dur = float(e.get("duration") or 0)
        if dur > 0:
            md["mpris:length"] = Variant("x", int(dur * 1e6))
        return md

    def update(self, new):
        old = self.state
        if (old.get("title"), old.get("url")) != (new.get("title"), new.get("url")):
            self.track += 1
        self.state = new
        self.t = time.monotonic()
        if not self.bus:
            return
        changes = {}
        keys = {
            "PlaybackStatus": ("playing",),
            "Metadata": ("title", "artist", "album", "art", "duration", "url", "site"),
            "CanGoNext": ("canNext",),
            "CanGoPrevious": ("canPrev",),
            "CanSeek": ("canSeek",),
            "Rate": ("rate",),
        }
        for prop, ks in keys.items():
            if any(old.get(k) != new.get(k) for k in ks):
                changes[prop] = getattr(self.interface, prop)
        if changes:
            self.interface.emit_properties_changed(changes)
        if new.get("seeked"):
            self.interface.Seeked(int(self.position() * 1e6))


players = {}


def unique_identity(site):
    base = site or BROWSER.capitalize()
    used = {j.identity for j in players.values()}
    name, n = base, 2
    while name in used:
        name, n = f"{base} ({n})", n + 1
    return name


async def handle(msg):
    tab = msg.get("id")
    if type(tab) is not int or tab < 0:
        return
    if msg.get("type") == "remove":
        j = players.pop(tab, None)
        if j:
            j.close()
        return
    if msg.get("type") != "update":
        return
    j = players.get(tab)
    if not j:
        j = Player(tab, unique_identity(msg.get("site")))
        log("new tab", tab)
        j.update(msg)
        players[tab] = j
        try:
            await j.connect()
        except Exception as e:  # noqa: BLE001
            log("could not register tab", tab, e)
            players.pop(tab, None)
            j.close()
        return
    j.update(msg)


async def main():
    loop = asyncio.get_running_loop()
    reader = asyncio.StreamReader()
    await loop.connect_read_pipe(lambda: asyncio.StreamReaderProtocol(reader), sys.stdin.buffer)
    while True:
        try:
            header = await reader.readexactly(4)
            length = struct.unpack("@I", header)[0]
            if not 0 < length <= MAX_MESSAGE:
                log("invalid native message length", length)
                break
            data = await reader.readexactly(length)
        except asyncio.IncompleteReadError:
            break  # Browser closed
        try:
            await handle(json.loads(data))
        except Exception as e:  # noqa: BLE001
            log("error", repr(e))
    for j in players.values():
        j.close()


if __name__ == "__main__":
    asyncio.run(main())
