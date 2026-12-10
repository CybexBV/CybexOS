#!/usr/bin/env python3
"""Create or reuse persistent, revisioned wallpaper thumbnails.

Takes one or more images and prints exactly one line per argument, in order
and flushed as each finishes: the thumbnail's file URL, or FAILED ("-") when
that image failed (the reason goes to stderr). One interpreter start then
serves a whole screenful of the wallpaper grid.

Images are rendered on worker threads. Pillow renders opaque RGB and grey
JPEG, PNG and WebP images in this process (a JPEG decodes at reduced size);
anything else, or anything Pillow cannot read, goes to ImageMagick as before.
"""

from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import threading
from urllib.parse import unquote, urlsplit


WIDTH = 640
HEIGHT = 384
QUALITY = 82
CACHE_VERSION = f"v2-jpeg-{WIDTH}x{HEIGHT}"
# One pathological image must not stall the grid's queue indefinitely.
MAGICK_TIMEOUT = 30
# Never an empty line: a line-splitting reader could drop it and misalign
# every answer after it.
FAILED = "-"
WORKERS = min(12, os.cpu_count() or 4)
# Bounds on what runs at once: ImageMagick processes, and full-size Pillow
# decodes (a reduced JPEG decode is small and is not counted).
MAGICK_SLOTS = threading.BoundedSemaphore(4)
LARGE_DECODE_SLOTS = threading.BoundedSemaphore(2)
LARGE_PIXELS = 3840 * 2160
# Larger images go to ImageMagick, which spills to disk past its memory limit.
MAX_PILLOW_PIXELS = 64 * 1024 * 1024
PILLOW_FORMATS = ("JPEG", "PNG", "WEBP")
# Transparency, palettes and CMYK keep ImageMagick's own handling.
PILLOW_MODES = ("RGB", "L")
_pillow: tuple | None = None
_pillow_lock = threading.Lock()


def source_path(value: str) -> Path:
    parsed = urlsplit(value)
    if parsed.scheme == "file":
        return Path(unquote(parsed.path))
    return Path(value).expanduser()


def cache_root() -> Path:
    base = os.environ.get("XDG_CACHE_HOME")
    if not base:
        base = str(Path.home() / ".cache")
    return Path(base) / "quickshell" / "wallpaper-thumbnails"


def cache_directory() -> Path:
    return cache_root() / CACHE_VERSION


def prune_stale_versions() -> None:
    """Drop thumbnail sets written under an older CACHE_VERSION."""
    try:
        entries = list(cache_root().iterdir())
    except OSError:
        return
    for entry in entries:
        if entry.name != CACHE_VERSION and entry.is_dir() and not entry.is_symlink():
            shutil.rmtree(entry, ignore_errors=True)


def source_identity(source: Path, stat: os.stat_result) -> dict[str, object]:
    return {
        "source": str(source),
        "size": stat.st_size,
        "mtime_ns": stat.st_mtime_ns,
        "version": CACHE_VERSION,
    }


def revision(identity: dict[str, object]) -> str:
    payload = json.dumps(identity, sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(payload.encode()).hexdigest()[:16]


def read_metadata(path: Path) -> dict[str, object] | None:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
        return value if isinstance(value, dict) else None
    except (OSError, json.JSONDecodeError):
        return None


def write_metadata(path: Path, identity: dict[str, object]) -> None:
    temporary = path.with_name(f".{path.name}.{os.getpid()}.{threading.get_ident()}.tmp")
    temporary.write_text(json.dumps(identity, sort_keys=True), encoding="utf-8")
    os.replace(temporary, path)


def pillow():
    """(Image, ImageOps), imported once and only when a render is needed; None without Pillow."""
    global _pillow
    with _pillow_lock:
        if _pillow is None:
            try:
                from PIL import Image, ImageOps
                _pillow = (Image, ImageOps)
            except ImportError:
                _pillow = ()
    return _pillow or None


def cover_box(width: int, height: int) -> tuple[float, float, float, float]:
    """The centred source region that fills WIDTH x HEIGHT, as -extent crops it."""
    scale = max(WIDTH / width, HEIGHT / height)
    crop_width, crop_height = WIDTH / scale, HEIGHT / scale
    left, top = (width - crop_width) / 2, (height - crop_height) / 2
    return (left, top, left + crop_width, top + crop_height)


def render_pillow(source: Path, temporary: Path) -> bool:
    """ImageMagick's -auto-orient -thumbnail WxH^ -extent WxH, in this process."""
    modules = pillow()
    if modules is None:
        return False
    Image, ImageOps = modules
    try:
        with Image.open(source) as image:
            if image.format not in PILLOW_FORMATS:
                return False
            if image.format == "JPEG":
                # The decoder scales by 1/2, 1/4 or 1/8 while it reads, never
                # below the target, so the resize below still only shrinks.
                turned = image.getexif().get(0x0112, 1) in (5, 6, 7, 8)
                image.draft("RGB", (HEIGHT, WIDTH) if turned else (WIDTH, HEIGHT))
            if image.mode not in PILLOW_MODES or image.width * image.height > MAX_PILLOW_PIXELS:
                return False
            large = image.width * image.height > LARGE_PIXELS
            if large:
                LARGE_DECODE_SLOTS.acquire()
            try:
                image.load()
                upright = ImageOps.exif_transpose(image)
                if upright.mode != "RGB":
                    upright = upright.convert("RGB")
                result = upright.resize((WIDTH, HEIGHT), Image.Resampling.LANCZOS,
                                        box=cover_box(upright.width, upright.height), reducing_gap=3.0)
            finally:
                if large:
                    LARGE_DECODE_SLOTS.release()
        # No metadata is written, as with -strip.
        result.save(temporary, "JPEG", quality=QUALITY)
        return True
    except Exception:  # Pillow raises many types for unreadable images; magick decides.
        return False


def render_magick(source: Path, temporary: Path) -> None:
    with MAGICK_SLOTS:
        subprocess.run(
            [
                "magick",
                # Lets the JPEG decoder downscale while reading, instead
                # of decoding a full-resolution photo only to shrink it;
                # twice the target keeps the ^ fill crop sharp. Other
                # formats ignore it.
                "-define",
                f"jpeg:size={WIDTH * 2}x{HEIGHT * 2}",
                "-limit",
                "memory",
                "256MiB",
                str(source),
                "-auto-orient",
                "-thumbnail",
                f"{WIDTH}x{HEIGHT}^",
                "-gravity",
                "center",
                "-extent",
                f"{WIDTH}x{HEIGHT}",
                "-strip",
                "-quality",
                str(QUALITY),
                str(temporary),
            ],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
            text=True,
            timeout=MAGICK_TIMEOUT,
        )


def thumbnail(source: Path, *, render: bool = True) -> str | None:
    """The thumbnail's URL, rendering it first if needed; None for a miss when not rendering."""
    source = source.resolve(strict=True)
    stat = source.stat()
    identity = source_identity(source, stat)

    cache = cache_directory()
    cache.mkdir(parents=True, exist_ok=True)
    path_key = hashlib.sha256(str(source).encode()).hexdigest()[:32]
    output = cache / f"{path_key}.jpg"
    metadata = cache / f"{path_key}.json"

    if not output.is_file() or read_metadata(metadata) != identity:
        if not render:
            return None
        temporary = cache / f".{path_key}.{os.getpid()}.{threading.get_ident()}.tmp.jpg"
        try:
            if not render_pillow(source, temporary):
                render_magick(source, temporary)
            os.replace(temporary, output)
            write_metadata(metadata, identity)
        finally:
            temporary.unlink(missing_ok=True)

    return f"{output.resolve().as_uri()}?v={revision(identity)}"


class Job:
    def __init__(self, value: str):
        self.value = value
        self.line: str | None = None
        self.error: BaseException | None = None
        self.done = threading.Event()

    def run(self) -> None:
        try:
            self.line = thumbnail(source_path(self.value))
        except BaseException as error:  # handed to the main thread in order
            self.error = error
        finally:
            self.done.set()


def render_all(jobs: list[Job]) -> None:
    """Run every job on up to WORKERS threads; each job signals when done."""
    pending = iter(jobs)
    lock = threading.Lock()

    def worker() -> None:
        while True:
            with lock:
                job = next(pending, None)
            if job is None:
                return
            job.run()

    for _ in range(min(WORKERS, len(jobs))):
        threading.Thread(target=worker, daemon=True).start()


def main() -> int:
    if len(sys.argv) < 2:
        print("usage: wallpaper-thumbnail.py IMAGE...", file=sys.stderr)
        return 2
    prune_stale_versions()
    status = 0
    jobs = []
    for value in sys.argv[1:]:
        job = Job(value)
        try:
            # A cached thumbnail is answered here, without a thread.
            job.line = thumbnail(source_path(value), render=False)
        except Exception:
            job.line = None  # the worker repeats the lookup and reports it
        if job.line is not None:
            job.done.set()
        jobs.append(job)
    # Every missing image renders at once; answers still go out in argument
    # order, each as soon as it and those before it are done.
    render_all([job for job in jobs if not job.done.is_set()])
    for job in jobs:
        job.done.wait()
        if job.error is not None:
            if not isinstance(job.error, (OSError, subprocess.SubprocessError)):
                raise job.error
            # TimeoutExpired and CalledProcessError are SubprocessErrors.
            print(f"wallpaper thumbnail failed for {job.value}: {job.error}", file=sys.stderr)
            job.line = FAILED
            status = 1
        print(job.line, flush=True)
    return status


if __name__ == "__main__":
    raise SystemExit(main())
