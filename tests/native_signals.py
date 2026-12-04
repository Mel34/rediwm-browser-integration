#!/usr/bin/env python3
"""Verify actual MPRIS signals and sanitized browser identity over the session bus.

Requires dbus-fast for tests only; the Zig native host itself does not use Python.
"""
import asyncio
import os
import re
from pathlib import Path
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
        ], text=True).strip().strip("\"'")
        assert track.startswith("/org/mpris/MediaPlayer2/zen_browser/tab91/"), repr(track)

        changes, seeks = [], []
        props.on_properties_changed(
            lambda interface, changed, invalidated:
                changes.append((interface, set(changed)))
        )
        player.on_seeked(lambda position: seeks.append(position))
        # Let the session bus install both signal match rules before publishing.
        await asyncio.sleep(0.1)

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

    # Exercise the production path: inherit no override and derive the actual
    # parent process name from /proc/<ppid>/comm.
    auto_env = dict(os.environ)
    auto_env.pop("REDIWM_MEDIA_BROWSER", None)
    parent = Path("/proc/self/comm").read_text().strip().lower()
    expected = re.sub(r"[^a-z0-9_]", "_", parent.removesuffix("-bin"))[:40]
    if expected and expected[0].isdigit():
        expected = "b" + expected[1:]
    if not expected:
        expected = "firefox"
    auto_proc = subprocess.Popen([sys.argv[1]], stdin=subprocess.PIPE,
                                 stdout=subprocess.PIPE, env=auto_env)
    try:
        send(auto_proc, type="update", id=92, title="Autodetect")
        def auto_discovered():
            return [p for p in set(players()) - before if p.endswith(".tab92")]
        await wait_until(auto_discovered, "automatic browser identification")
        assert auto_discovered()[0].startswith(expected + ".instance"), (
            expected, auto_discovered())
        auto_proc.stdin.close()
        assert auto_proc.wait(timeout=5) == 0
        print("PASS: parent-process browser identification")
    finally:
        if auto_proc.poll() is None:
            auto_proc.kill()
            auto_proc.wait()

if __name__ == "__main__":
    asyncio.run(main())
