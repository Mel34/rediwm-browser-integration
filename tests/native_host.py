#!/usr/bin/env python3
"""Exercise the native executable without installing it into Firefox."""
import json
import os
import select
import struct
import subprocess
import sys
import time

def ctl(*args):
    return subprocess.check_output(["playerctl", *args], text=True).strip()

def wait_for(predicate):
    for _ in range(100):
        if predicate():
            return
        time.sleep(0.05)
    raise AssertionError("Timed out waiting for player state")

def send(proc, **msg):
    data = json.dumps(msg).encode()
    proc.stdin.write(struct.pack("@I", len(data)) + data)
    proc.stdin.flush()

def receive(proc):
    def read_exact(n):
        result = b""
        while len(result) < n:
            assert select.select([proc.stdout], [], [], 5)[0], "Command timeout"
            chunk = os.read(proc.stdout.fileno(), n - len(result))
            assert chunk, "Unexpected EOF"
            result += chunk
        return result
    return json.loads(read_exact(struct.unpack("@I", read_exact(4))[0]))

def players():
    return ctl("-l").splitlines()

def main():
    before = set(players())
    proc = subprocess.Popen([sys.argv[1]], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    try:
        send(proc, type="update", id=71, title="Native test", site="Test site",
             artist="Test artist", playing=False, position=5, duration=120, canSeek=True)
        wait_for(lambda: any(p.endswith(".tab71") for p in set(players()) - before))
        name = next(p for p in set(players()) - before if p.endswith(".tab71"))
        assert ctl("-p", name, "status") == "Paused"
        assert ctl("-p", name, "metadata", "xesam:title") == "Native test"
        assert ctl("-p", name, "metadata", "xesam:artist") == "Test artist"
        assert float(ctl("-p", name, "position")) == 5
        ctl("-p", name, "play")
        assert receive(proc)["cmd"] == "play"
        ctl("-p", name, "position", "30")
        msg = receive(proc)
        assert msg["id"] == 71 and msg["cmd"] == "seek" and msg["to"] == 30
        send(proc, type="update", id=71, title="Updated", playing=True, position=30)
        wait_for(lambda: ctl("-p", name, "status") == "Playing")
        assert ctl("-p", name, "metadata", "xesam:title") == "Updated"
        send(proc, type="update", id=72, title="Second")
        wait_for(lambda: any(p.endswith(".tab72") for p in set(players()) - before))
        second = next(p for p in set(players()) - before if p.endswith(".tab72"))
        send(proc, type="remove", id=71)
        wait_for(lambda: name not in players())
        assert second in players()
        proc.stdin.close()
        assert proc.wait(timeout=5) == 0
        wait_for(lambda: second not in players())
        print("PASS: metadata, commands, updates, independent tabs, removal and EOF")
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()

if __name__ == "__main__":
    main()
