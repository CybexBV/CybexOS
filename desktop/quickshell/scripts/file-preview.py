#!/usr/bin/env python3
"""Lightweight bounded file preview metadata for the launcher split pane."""
from __future__ import annotations

import json
import mimetypes
from pathlib import Path
import sys

IMAGE_EXTS = {".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp", ".svg"}
MAX_TEXT_BYTES = 4096


def human_size(size: int) -> str:
    value = float(size)
    for unit in ("B", "KB", "MB", "GB"):
        if value < 1024 or unit == "GB":
            return f"{int(value)} {unit}" if unit == "B" else f"{value:.1f} {unit}"
        value /= 1024
    return f"{size} B"


def inspect(raw: str) -> dict[str, object]:
    path = Path(raw).expanduser()
    if not path.exists():
        return {"kind": "missing"}
    name = path.name or str(path)
    parent = str(path.parent)
    if path.is_dir():
        try:
            entries = sorted(p.name for p in path.iterdir())[:12]
        except OSError:
            entries = []
        return {"kind": "dir", "name": name, "dir": parent, "entries": entries}
    stat = path.stat()
    ext = path.suffix.lower()
    mime, _ = mimetypes.guess_type(str(path))
    base = {
        "name": name,
        "dir": parent,
        "size": human_size(stat.st_size),
        "mime": mime or (ext.lstrip(".").upper() if ext else "File"),
    }
    if ext in IMAGE_EXTS:
        return {**base, "kind": "image", "url": path.resolve().as_uri()}
    try:
        chunk = path.read_bytes()[:MAX_TEXT_BYTES]
    except OSError:
        return {**base, "kind": "binary"}
    if b"\x00" in chunk:
        return {**base, "kind": "binary"}
    text = chunk.decode("utf-8", errors="replace")
    return {**base, "kind": "text", "preview": text, "truncated": stat.st_size > MAX_TEXT_BYTES}


if __name__ == "__main__":
    try:
        target = sys.argv[1] if len(sys.argv) > 1 else ""
        print(json.dumps(inspect(target) if target else {"kind": "missing"}))
    except OSError:
        print('{"kind":"missing"}')
