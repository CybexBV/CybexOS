#!/usr/bin/env python3
"""Read local wallpaper metadata and a cached Matugen tonal-spot palette preview."""
from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from urllib.parse import unquote, urlparse
from PIL import Image

PALETTE_ROLES = (
    "background", "surface", "surface_container", "surface_container_high",
    "on_surface", "on_surface_variant", "primary", "primary_container",
    "on_primary", "secondary", "tertiary", "outline_variant",
)


def to_path(value: str) -> Path:
    return Path(unquote(urlparse(value).path) if value.startswith("file:") else value)


def cache_path(path: Path) -> Path:
    base = Path(os.environ.get("XDG_CACHE_HOME") or (Path.home() / ".cache"))
    digest = hashlib.sha256(str(path.resolve()).encode("utf-8")).hexdigest()[:24]
    return base / "quickshell/wallpaper-palettes/v1" / f"{digest}.json"


def extract_palette(image_path: Path, sample_path: Path, stamp: str) -> dict[str, object]:
    cached_file = cache_path(image_path)
    try:
        if cached_file.is_file():
            cached = json.loads(cached_file.read_text(encoding="utf-8"))
            if cached.get("stamp") == stamp and isinstance(cached.get("palette"), dict):
                return {"colors": cached.get("colors", []), "palette": cached["palette"]}
    except (OSError, ValueError):
        pass

    if not shutil.which("matugen"):
        return {}
    target = sample_path if sample_path.is_file() else image_path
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
            cached_file.parent.mkdir(parents=True, exist_ok=True)
            cached_file.write_text(json.dumps(payload), encoding="utf-8")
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
        with Image.open(path) as image:
            width, height = image.size
        st = path.stat()
        stamp = f"{st.st_mtime_ns}:{st.st_size}"
        out: dict[str, object] = {"width": width, "height": height, "size": st.st_size}
        out.update(extract_palette(path, thumb, stamp))
        print(json.dumps(out))
    except (OSError, ValueError, IndexError):
        print("{}")
