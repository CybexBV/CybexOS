#!/usr/bin/env python3
"""What Capture asks about: the newest captures, and how films are made.

    recent-captures.py            {"items": [...]}: the newest screenshots and
                                  screen recordings
    recent-captures.py --films    the same, after making the stills of films
                                  that have none yet
    recent-captures.py --encoder  {"software": bool}: whether filming falls to
                                  the processor, as no graphics card can do it

A film's still and its length come from one run of ffmpeg, which takes a tenth
of a second or more, so Capture asks for the list first and for the films
after it. Stills are kept in ``$XDG_RUNTIME_DIR/cybexos/films`` until you log
out, with the length in their names.

The encoder probe runs vainfo/ffmpeg and takes hundreds of milliseconds, so its
answer is kept in ``$XDG_RUNTIME_DIR/cybexos/encoder-probe.json`` for the boot,
keyed by the boot ID and the identity of screen-record and the tools it asks.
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
# One more than Capture shows: the film being made is not one of them.
SHOWN = 6


def _home() -> str:
    return os.path.expanduser("~")


def _file_uri(path: str) -> str:
    # The same encoding as pathlib's Path.as_uri().
    from urllib.parse import quote_from_bytes
    return "file://" + quote_from_bytes(os.fsencode(path))


def _runtime(name: str) -> str:
    runtime = os.environ.get("XDG_RUNTIME_DIR", "")
    if not runtime or not os.path.isdir(runtime):
        return ""
    return os.path.join(runtime, "cybexos", name)


def _still(path: str, mtime: float) -> str:
    """The start of its still's name: another film in its place gets another."""
    import hashlib
    folder = _runtime("films")
    return folder and os.path.join(folder, hashlib.sha256(f"{path}\0{mtime}".encode("utf-8", "surrogateescape")).hexdigest()[:24])


def _made(path: str, mtime: float) -> dict[str, object]:
    import glob
    found = glob.glob(glob.escape(_still(path, mtime)) + ".*.jpg") if _still(path, mtime) else []
    if not found:
        return {}
    return {"still": _file_uri(found[0]), "seconds": int(found[0].rsplit(".", 2)[1])}


def make_still(path: str, mtime: float) -> None:
    """Its first picture and its length. A film ffmpeg can't read gets none."""
    import re
    import subprocess
    name = _still(path, mtime)
    if not name or _made(path, mtime):
        return
    os.makedirs(os.path.dirname(name), mode=0o700, exist_ok=True)
    # Not by its name yet: a run that is cut short leaves this behind.
    part = os.path.join(os.path.dirname(name), f".{os.getpid()}.jpg")
    try:
        said = subprocess.run(["ffmpeg", "-nostdin", "-y", "-i", path, "-frames:v", "1", "-vf", "scale=320:-2", part],
                              capture_output=True, text=True, errors="replace", timeout=10, check=True).stderr
        hours, minutes, seconds = re.search(r"Duration: (\d+):(\d+):([\d.]+)", said).groups()
        length = int(hours) * 3600 + int(minutes) * 60 + round(float(seconds))
        os.replace(part, f"{name}.{length}.jpg")
    except (OSError, subprocess.SubprocessError, AttributeError):
        if os.path.exists(part):
            os.unlink(part)


def recent_items(limit: int = SHOWN, films: bool = False) -> list[dict[str, object]]:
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
        if kind == "video" and films:
            make_still(path, mtime)
        items.append({
            "path": path,
            "url": _file_uri(os.path.realpath(path)),
            "name": name,
            "kind": kind,
            "mtime": int(mtime),
            **(_made(path, mtime) if kind == "video" else {}),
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
    """The line ``screen-record --encoder`` prints."""
    binary = _which("screen-record")
    if not binary:
        return ""
    key = {
        "boot": _boot_id(),
        "binary": _identity(binary),
        "tools": [_identity(_which(tool)) for tool in PROBE_TOOLS],
    }
    cache = _runtime("encoder-probe.json")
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
    if "--encoder" in argv:
        print(json.dumps({"software": encoder_label().endswith(" software")}))
    else:
        print(json.dumps({"items": recent_items(films="--films" in argv)}))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
