#!/usr/bin/env python3
"""Scan newest screenshots and screen recordings on demand for Capture Studio.

Prints one JSON object: ``items`` (the newest captures), ``encoder`` (the line
``screen-record --encoder`` prints) and ``screenshotsDir``.

    recent-captures.py               items and encoder
    recent-captures.py --no-encoder  items only; ``encoder`` is ""
    recent-captures.py --encoder-only
                                     encoder only; ``items`` is []

The encoder probe runs vainfo/ffmpeg and takes hundreds of milliseconds, so its
answer is kept in ``$XDG_RUNTIME_DIR/cybexos/encoder-probe.json`` for the boot,
keyed by the boot ID and the identity of screen-record and the tools it asks.
Capture Studio scans with ``--no-encoder`` and asks for the encoder separately,
so the shelf never waits for the probe.
"""
from __future__ import annotations

import heapq
import json
import os
import sys

IMAGE_EXTS = frozenset({".png", ".jpg", ".jpeg", ".webp"})
VIDEO_EXTS = frozenset({".mp4", ".mkv", ".webm"})
# The tools screen-record's encoder choice depends on (besides render nodes,
# which only change across boots).
PROBE_TOOLS = ("gpu-screen-recorder", "vainfo", "ffmpeg")


def _home() -> str:
    return os.path.expanduser("~")


def _file_uri(path: str) -> str:
    # The same encoding as pathlib's Path.as_uri().
    from urllib.parse import quote_from_bytes
    return "file://" + quote_from_bytes(os.fsencode(path))


def recent_items(limit: int = 5) -> list[dict[str, object]]:
    home = _home()
    roots = (
        (os.path.join(home, "Pictures/Screenshots"), IMAGE_EXTS, "image"),
        (os.path.join(home, "Videos/Screen Recordings"), VIDEO_EXTS, "video"),
    )
    candidates: list[tuple[float, str, str, str]] = []
    for folder, exts, kind in roots:
        try:
            scan = os.scandir(folder)
        except OSError:
            continue
        with scan:
            for entry in scan:
                name = entry.name
                dot = name.rfind(".")
                if dot <= 0 or name[dot:].lower() not in exts:
                    continue
                try:
                    if not entry.is_file():
                        continue
                    mtime = entry.stat().st_mtime
                except OSError:
                    continue
                candidates.append((mtime, entry.path, name, kind))
    items: list[dict[str, object]] = []
    for mtime, path, name, kind in heapq.nlargest(limit, candidates, key=lambda c: c[0]):
        items.append({
            "path": path,
            "url": _file_uri(os.path.realpath(path)),
            "name": name,
            "kind": kind,
            "mtime": int(mtime),
        })
    return items


def _which(name: str) -> str:
    import shutil
    return shutil.which(name) or ""


def _identity(path: str) -> list[object]:
    if not path:
        return ["", 0]
    try:
        real = os.path.realpath(path)
        return [real, os.stat(real).st_mtime_ns]
    except OSError:
        return [path, 0]


def _boot_id() -> str:
    try:
        with open("/proc/sys/kernel/random/boot_id", encoding="ascii") as handle:
            return handle.read().strip()
    except OSError:
        return ""


def _cache_path() -> str:
    runtime = os.environ.get("XDG_RUNTIME_DIR", "")
    if not runtime or not os.path.isdir(runtime):
        return ""
    return os.path.join(runtime, "cybexos", "encoder-probe.json")


def _probe(binary: str) -> str:
    import subprocess
    try:
        res = subprocess.run([binary, "--encoder"],
                             capture_output=True, text=True, timeout=3, check=False)
    except (OSError, subprocess.SubprocessError):
        return ""
    if res.returncode != 0:
        return ""
    out = res.stdout.strip()
    return out.splitlines()[0] if out else ""


def encoder_label() -> str:
    binary = _which("screen-record")
    if not binary:
        return ""
    key = {
        "boot": _boot_id(),
        "binary": _identity(binary),
        "tools": [_identity(_which(tool)) for tool in PROBE_TOOLS],
    }
    cache = _cache_path()
    if cache and not os.path.islink(cache):
        try:
            with open(cache, encoding="utf-8") as handle:
                saved = json.load(handle)
            if isinstance(saved, dict) and saved.get("key") == key \
                    and isinstance(saved.get("encoder"), str) and saved["encoder"]:
                return saved["encoder"]
        except (OSError, ValueError):
            pass
    label = _probe(binary)
    # A failed probe is not cached: the next open asks again.
    if cache and label and not os.path.islink(cache):
        tmp = f"{cache}.{os.getpid()}.tmp"
        try:
            os.makedirs(os.path.dirname(cache), mode=0o700, exist_ok=True)
            with open(tmp, "w", encoding="utf-8") as handle:
                json.dump({"key": key, "encoder": label}, handle)
            os.replace(tmp, cache)
            tmp = ""
        except OSError:
            pass
        finally:
            if tmp:
                try:
                    os.unlink(tmp)
                except OSError:
                    pass
    return label


def main(argv: list[str]) -> int:
    want_items = "--encoder-only" not in argv
    want_encoder = "--no-encoder" not in argv
    print(json.dumps({
        "items": recent_items(5) if want_items else [],
        "encoder": encoder_label() if want_encoder else "",
        "screenshotsDir": os.path.join(_home(), "Pictures/Screenshots"),
    }))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
