#!/usr/bin/env python3
"""Scan newest screenshots and screen recordings on demand for Capture Studio."""
from __future__ import annotations

import json
from pathlib import Path
import shutil
import subprocess

IMAGE_EXTS = {".png", ".jpg", ".jpeg", ".webp"}
VIDEO_EXTS = {".mp4", ".mkv", ".webm"}


def recent_items(limit: int = 5) -> list[dict[str, object]]:
    home = Path.home()
    roots = [
        (home / "Pictures/Screenshots", IMAGE_EXTS, "image"),
        (home / "Videos/Screen Recordings", VIDEO_EXTS, "video"),
    ]
    found: list[tuple[float, dict[str, object]]] = []
    for folder, exts, kind in roots:
        if not folder.is_dir():
            continue
        try:
            for entry in folder.iterdir():
                if not entry.is_file() or entry.suffix.lower() not in exts:
                    continue
                try:
                    st = entry.stat()
                except OSError:
                    continue
                found.append((st.st_mtime, {
                    "path": str(entry),
                    "url": entry.resolve().as_uri(),
                    "name": entry.name,
                    "kind": kind,
                    "mtime": int(st.st_mtime),
                }))
        except OSError:
            continue
    found.sort(key=lambda pair: pair[0], reverse=True)
    return [item for _ts, item in found[:limit]]


def encoder_label() -> str:
    if not shutil.which("screen-record"):
        return ""
    try:
        res = subprocess.run(["screen-record", "--encoder"],
                             capture_output=True, text=True, timeout=3, check=False)
        if res.returncode == 0:
            return res.stdout.strip().splitlines()[0] if res.stdout.strip() else ""
    except (OSError, subprocess.SubprocessError):
        pass
    return ""


if __name__ == "__main__":
    print(json.dumps({
        "items": recent_items(5),
        "encoder": encoder_label(),
        "screenshotsDir": str(Path.home() / "Pictures/Screenshots"),
    }))
