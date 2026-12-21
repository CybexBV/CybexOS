#!/usr/bin/env python3
"""Read local wallpaper metadata and a cached Matugen tonal-spot palette preview."""
from __future__ import annotations

import hashlib
import json
import os
import struct
import sys

PALETTE_ROLES = (
    "background", "surface", "surface_container", "surface_container_high",
    "on_surface", "on_surface_variant", "primary", "primary_container",
    "on_primary", "secondary", "tertiary", "outline_variant",
)

_JPEG_SOF_MARKERS = frozenset({
    0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7,
    0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF,
})


def to_path(value: str) -> str:
    if value.startswith("file:"):
        from urllib.parse import unquote, urlparse
        return unquote(urlparse(value).path)
    return value


def _jpeg_dimensions(handle) -> tuple[int, int] | None:
    handle.seek(2)
    while True:
        byte = handle.read(1)
        if not byte or byte != b"\xff":
            return None
        while byte == b"\xff":
            byte = handle.read(1)
            if not byte:
                return None
        marker = byte[0]
        if marker in (0xD9, 0xDA):
            return None
        if marker in (0x00, 0x01) or 0xD0 <= marker <= 0xD8:
            continue
        raw_len = handle.read(2)
        if len(raw_len) < 2:
            return None
        seg_len = struct.unpack(">H", raw_len)[0]
        if seg_len < 2:
            return None
        if marker in _JPEG_SOF_MARKERS:
            if seg_len < 7:
                return None
            payload = handle.read(5)
            if len(payload) < 5:
                return None
            height, width = struct.unpack(">HH", payload[1:5])
            return (width, height) if width > 0 and height > 0 else None
        handle.seek(seg_len - 2, os.SEEK_CUR)


def image_dimensions(path: os.PathLike[str] | str) -> tuple[int, int]:
    """Read (width, height) from common image headers without importing Pillow."""
    with open(path, "rb") as handle:
        head = handle.read(30)
        if len(head) >= 24 and head[:8] == b"\x89PNG\r\n\x1a\n" and head[12:16] == b"IHDR":
            width, height = struct.unpack(">II", head[16:24])
            if width > 0 and height > 0:
                return width, height
        elif len(head) >= 10 and head[:6] in (b"GIF87a", b"GIF89a"):
            width, height = struct.unpack("<HH", head[6:10])
            if width > 0 and height > 0:
                return width, height
        elif len(head) >= 26 and head[:2] == b"BM":
            dib_size = struct.unpack("<I", head[14:18])[0]
            if dib_size == 12:
                width, height = struct.unpack("<HH", head[18:22])
            elif dib_size >= 40:
                w, h = struct.unpack("<ii", head[18:26])
                width, height = abs(w), abs(h)
            else:
                width = height = 0
            if width > 0 and height > 0:
                return width, height
        elif len(head) >= 30 and head[:4] == b"RIFF" and head[8:12] == b"WEBP":
            chunk = head[12:16]
            width = height = 0
            if chunk == b"VP8 " and head[23:26] == b"\x9d\x01\x2a":
                w, h = struct.unpack("<HH", head[26:30])
                width, height = w & 0x3FFF, h & 0x3FFF
            elif chunk == b"VP8L" and head[20] == 0x2F:
                bits = struct.unpack("<I", head[21:25])[0]
                width = (bits & 0x3FFF) + 1
                height = ((bits >> 14) & 0x3FFF) + 1
            elif chunk == b"VP8X":
                width = int.from_bytes(head[24:27], "little") + 1
                height = int.from_bytes(head[27:30], "little") + 1
            if width > 0 and height > 0:
                return width, height
        elif len(head) >= 2 and head[:2] == b"\xff\xd8":
            dims = _jpeg_dimensions(handle)
            if dims is not None:
                return dims
    from PIL import Image
    with Image.open(path) as image:
        return image.size


def cache_path(path: os.PathLike[str] | str) -> str:
    base = os.environ.get("XDG_CACHE_HOME") or os.path.join(os.path.expanduser("~"), ".cache")
    digest = hashlib.sha256(os.path.realpath(path).encode("utf-8")).hexdigest()[:24]
    return os.path.join(base, "quickshell", "wallpaper-palettes", "v1", f"{digest}.json")


def extract_palette(image_path: os.PathLike[str] | str, sample_path: os.PathLike[str] | str,
                    stamp: str) -> dict[str, object]:
    cached_file = cache_path(image_path)
    try:
        if os.path.isfile(cached_file):
            with open(cached_file, encoding="utf-8") as handle:
                cached = json.load(handle)
            if cached.get("stamp") == stamp and isinstance(cached.get("palette"), dict):
                return {"colors": cached.get("colors", []), "palette": cached["palette"]}
    except (OSError, ValueError):
        pass

    import shutil
    import subprocess
    if not shutil.which("matugen"):
        return {}
    target = sample_path if os.path.isfile(sample_path) else image_path
    try:
        proc = subprocess.run(
            ["matugen", "image", str(target), "--type", "scheme-tonal-spot",
             "--source-color-index", "0", "--dry-run", "--json", "hex", "--quiet"],
            capture_output=True, text=True, timeout=8, check=False,
        )
        if proc.returncode != 0 or not proc.stdout.strip():
            return {}
        raw = json.loads(proc.stdout)
        colors_root = raw.get("colors") or {}
        palette: dict[str, dict[str, str]] = {}
        for mode in ("dark", "light"):
            mode_src = colors_root.get(mode) or {}
            # matugen JSON format may nest {"role": {"dark": "#..."}} or {"dark": {"role": "#..."}}
            if mode_src and isinstance(mode_src, dict):
                variant = {}
                for role in PALETTE_ROLES:
                    val = mode_src.get(role)
                    if isinstance(val, dict):
                        val = val.get("color") or val.get("default")
                    if isinstance(val, str) and val.startswith("#"):
                        variant[role] = val
                if variant:
                    palette[mode] = variant
        if not palette and isinstance(colors_root, dict):
            for mode in ("dark", "light"):
                variant = {}
                for role in PALETTE_ROLES:
                    entry = colors_root.get(role)
                    if isinstance(entry, dict):
                        val = entry.get(mode)
                        if isinstance(val, dict):
                            val = val.get("color") or val.get("default")
                        if isinstance(val, str) and val.startswith("#"):
                            variant[role] = val
                if variant:
                    palette[mode] = variant
        if not palette:
            return {}
        dark = palette.get("dark") or palette.get("light") or {}
        swatches = []
        for role in ("primary", "secondary", "tertiary", "primary_container", "surface_container_high"):
            val = dark.get(role)
            if val and val not in swatches:
                swatches.append(val)
        payload = {"stamp": stamp, "colors": swatches, "palette": palette}
        try:
            os.makedirs(os.path.dirname(cached_file), exist_ok=True)
            with open(cached_file, "w", encoding="utf-8") as handle:
                json.dump(payload, handle)
        except OSError:
            pass
        return {"colors": swatches, "palette": palette}
    except (OSError, ValueError, subprocess.SubprocessError):
        return {}


if __name__ == "__main__":
    try:
        value = sys.argv[1]
        path = to_path(value)
        thumb = to_path(sys.argv[2]) if len(sys.argv) > 2 and sys.argv[2] else path
        width, height = image_dimensions(path)
        st = os.stat(path)
        stamp = f"{st.st_mtime_ns}:{st.st_size}"
        out: dict[str, object] = {"width": width, "height": height, "size": st.st_size}
        out.update(extract_palette(path, thumb, stamp))
        print(json.dumps(out))
    except (OSError, ValueError, IndexError):
        print("{}")
