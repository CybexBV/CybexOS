#!/usr/bin/env python3
"""Say which programs have a camera open, for the mark beside the island's clock.

Prints one JSON line at the start and one after every change:

    {"apps": ["chrome"]}

The kernel says when a camera is opened or closed (inotify), so nothing is
polled, and no camera is opened here.
"""
from __future__ import annotations

import ctypes
import json
import os
import re
import select
import struct
import sys

IN_ATTRIB, IN_CLOSE, IN_OPEN, IN_CREATE, IN_DELETE = 0x4, 0x8 | 0x10, 0x20, 0x100, 0x200
CAMERA = re.compile(r"video\d+")
# These look at every camera to list it, and hand it on to the app that asked.
SERVICES = frozenset({"pipewire", "wireplumber", "systemd-udevd", "v4l_id"})
# Listing the cameras opens and closes each of them within a moment.
SETTLE_MS = 500


def users(proc: str = "/proc", dev: str = "/dev") -> list[str]:
    """The names of this account's programs that hold a camera open."""
    found: set[str] = set()
    for pid in os.listdir(proc):
        if not pid.isdigit():
            continue
        try:
            handles = os.scandir(f"{proc}/{pid}/fd")
        except OSError:
            continue
        with handles:
            for handle in handles:
                try:
                    target = os.readlink(handle.path)
                except OSError:
                    continue
                if os.path.dirname(target) == dev and CAMERA.fullmatch(os.path.basename(target)):
                    try:
                        with open(f"{proc}/{pid}/comm", encoding="utf-8", errors="replace") as name:
                            found.add(name.read().strip())
                    except OSError:
                        pass
                    break
    named = sorted(name for name in found if name not in SERVICES)
    return named or (["pipewire"] if "pipewire" in found else [])


def main() -> int:
    libc = ctypes.CDLL(None, use_errno=True)
    inotify = libc.inotify_init1(os.O_CLOEXEC)
    if inotify < 0:
        return 1
    watched: dict[str, int] = {}

    def watch() -> None:
        for name in filter(CAMERA.fullmatch, os.listdir("/dev")):
            # Adding one that is watched already changes nothing.
            number = libc.inotify_add_watch(inotify, os.fsencode(f"/dev/{name}"), IN_OPEN | IN_CLOSE)
            if number >= 0:
                watched[name] = number

    libc.inotify_add_watch(inotify, b"/dev", IN_CREATE | IN_DELETE | IN_ATTRIB)
    watch()
    poll = select.poll()
    poll.register(inotify, select.POLLIN)
    # The shell went away: so does this.
    poll.register(sys.stdout.fileno(), select.POLLERR | select.POLLHUP)
    shown = None
    due = True
    while True:
        if due:
            now = users()
            if now != shown:
                shown = now
                print(json.dumps({"apps": now}), flush=True)
            due = False
        for number, _ in poll.poll():
            if number != inotify:
                return 0
        # Read until it has been quiet for a moment, then look once.
        while True:
            data = os.read(inotify, 65536)
            at = 0
            while at < len(data):
                _, mask, _, size = struct.unpack_from("iIII", data, at)
                name = data[at + 16:at + 16 + size].rstrip(b"\0").decode("utf-8", "replace")
                at += 16 + size
                if mask & (IN_OPEN | IN_CLOSE) or (name and CAMERA.fullmatch(name)):
                    due = True
                if name and CAMERA.fullmatch(name):
                    watch()
            if not any(number == inotify for number, _ in poll.poll(SETTLE_MS)):
                break


if __name__ == "__main__":
    sys.exit(main())
