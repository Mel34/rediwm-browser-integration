#!/usr/bin/env python3
"""Verify actual MPRIS signals and sanitized browser identity over the session bus.

Requires dbus-fast for tests only; the Zig native host itself does not use Python.
"""
import asyncio
import os
import subprocess
import sys

from dbus_fast import BusType
from dbus_fast.aio import MessageBus
from native_host import players, send

PATH = "/org/mpris/MediaPlayer2"
ROOT = "org.mpris.MediaPlayer2"
PLAYER = ROOT + ".Player"

async def wait_until(predicate, label):
    for _ in range(100):
        if predicate():
            return
        await asyncio.sleep(0.05)
    raise AssertionError("Timed out: " + label)

async def main():
    before = set(players())
    env = dict(os.environ, REDIWM_MEDIA_BROWSER="Zen-Browser")
    proc = subprocess.Popen([sys.argv[1]], stdin=subprocess.PIPE,
                            stdout=subprocess.PIPE, env=env)
    bus = None
    try:
        send(proc, type="update", id=91, site="Signal test",
             title="First", position=4, duration=120, playing=False)
        def discovered():
            return [p for p in set(players()) - before if p.endswith(".tab91")]
        await wait_until(discovered, "player registration")
        name = discovered()[0]
        assert name.startswith("zen_browser.instance"), name
        bus_name = ROOT + "." + name

        bus = await MessageBus(bus_type=BusType.SESSION).connect()
        introspection = await bus.introspect(bus_name, PATH)
        obj = bus.get_proxy_object(bus_name, PATH, introspection)
        props = obj.get_interface("org.freedesktop.DBus.Properties")
        player = obj.get_interface(PLAYER)

        root_identity = subprocess.check_output([
            "busctl", "--user", "get-property", bus_name, PATH,
            ROOT, "DesktopEntry"], text=True).strip()
        assert root_identity == 's "zen_browser"', root_identity
        track = subprocess.check_output([
            "playerctl", "-p", name, "metadata", "mpris:trackid"
        ], text=True).strip()
        assert track.startswith("/org/mpris/MediaPlayer2/zen_browser/tab91/"), track

        changes, seeks = [], []
        props.on_properties_changed(
            lambda interface, changed, invalidated:
                changes.append((interface, set(changed)))
        )
        player.on_seeked(lambda position: seeks.append(position))

        send(proc, type="update", id=91, site="Signal test",
             title="Updated", position=42, duration=120,
             playing=True, canNext=True, seeked=True)
        await wait_until(lambda: any(
            interface == PLAYER and
            {"PlaybackStatus", "Metadata", "CanGoNext"} <= keys
            for interface, keys in changes
        ), "PropertiesChanged")
        await wait_until(lambda: bool(seeks), "Seeked")
        assert 42_000_000 <= seeks[0] < 43_000_000, seeks
        print("PASS: browser identity, DesktopEntry, track path, PropertiesChanged and Seeked")

        proc.stdin.close()
        assert proc.wait(timeout=5) == 0
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        if bus is not None:
            bus.disconnect()

if __name__ == "__main__":
    asyncio.run(main())
