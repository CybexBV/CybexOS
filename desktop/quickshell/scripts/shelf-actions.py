#!/usr/bin/env python3
"""Make one new file for the island shelf. Only a finished copy enters Downloads."""

import errno
import json
import os
from pathlib import Path
import signal
import stat
import subprocess
import sys
import tempfile
import zipfile

from gi.repository import GLib
from PIL import Image, ImageOps


class Failure(Exception):
    """A reason the shelf can explain in the desktop's language."""


def available(stem, suffix):
    yield stem + suffix
    for number in range(2, 10001):
        yield f"{stem} ({number}){suffix}"
    raise Failure("save")


def archive(paths, output):
    # Keep each root separate even when files from different folders share
    # a name. Never walk a link into something the person didn't select.
    roots = set()
    with zipfile.ZipFile(output, "x", zipfile.ZIP_DEFLATED, strict_timestamps=False) as bundle:
        def add(path, name):
            mode = path.lstat().st_mode
            if not (stat.S_ISDIR(mode) or stat.S_ISREG(mode)):
                raise Failure("special")
            if "\\" in path.name or path.name in ("", ".", ".."):
                raise Failure("name")
            bundle.write(path, name)
            if stat.S_ISDIR(mode):
                for child in path.iterdir():
                    # The output may itself be inside the selected folder.
                    if not child.is_symlink() and child.samefile(output.parent):
                        continue
                    add(child, f"{name}/{child.name}")

        for path in paths:
            name = next(n for n in available(path.stem, path.suffix) if n.casefold() not in roots)
            roots.add(name.casefold())
            add(path, name)


def picture(action, path, output):
    # Write just the pixels. Apply orientation first so removing the camera
    # data doesn't turn a portrait on its side.
    with Image.open(path, formats=("JPEG", "PNG", "WEBP", "BMP", "GIF", "AVIF")) as original:
        if original.width * original.height > 64_000_000:
            raise Failure("large")
        if getattr(original, "is_animated", False):
            raise Failure("animated")
        ImageOps.exif_transpose(original, in_place=True)
        alpha = original.has_transparency_data
        image = original.convert("RGBA" if alpha else "RGB")
        image.info.clear()
        if output.suffix == ".jpg":
            if alpha:
                flat = Image.new("RGB", image.size, "white")
                flat.paste(image, mask=image.getchannel("A"))
                image = flat
            image.save(output, quality=95, optimize=True)
        elif output.suffix == ".webp":
            image.save(output, lossless=action == "strip", quality=78 if action == "smaller" else 90)
        else:
            image.save(output)


def media(action, path, output):
    # Only ordinary local media containers, never a playlist or network stream.
    args = ["ffmpeg", "-nostdin", "-v", "error", "-n", "-abort_on", "empty_output",
            "-protocol_whitelist", "file",
            "-format_whitelist", "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,avi,mp3,flac,ogg,wav,aac",
            "-i", path, "-map_metadata", "-1", "-map_chapters", "-1"]
    if action == "mp3":
        args += ["-map", "0:a:0", "-c:a", "libmp3lame", "-q:a", "2"]
    else:
        args += ["-map", "0:v:0", "-map", "0:a:0?", "-c:v", "libx264", "-threads", "4",
                 "-pix_fmt", "yuv420p", "-preset", "veryfast", "-c:a", "aac",
                 "-movflags", "+faststart"]
        if action == "smaller":
            args += ["-vf", "scale='min(1280,2*trunc(iw/2))':-2", "-crf", "28"]
        else:
            args += ["-vf", "pad=ceil(iw/2)*2:ceil(ih/2)*2", "-crf", "20"]
    result = subprocess.run([*args, output], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if result.returncode:
        raise Failure("audio" if action == "mp3" else "video")


def make(action, paths):
    if not paths or (len(paths) != 1 and action != "zip"):
        raise Failure("selection")
    for path in paths:
        if not path.is_absolute() or not path.name or ".." in path.parts:
            raise Failure("name")
        if path.is_symlink() or not (path.is_file() or (action == "zip" and path.is_dir())):
            raise Failure("special")

    source = paths[0]
    ext = source.suffix.lower()
    stem = source.stem
    if action == "zip":
        stem = source.name if len(paths) == 1 else "Archive"
        suffix = ".zip"
    elif action == "strip" and ext in (".jpg", ".jpeg", ".png", ".webp"):
        suffix = ".jpg" if ext == ".jpeg" else ext
        stem += "-clean"
    elif action == "smaller":
        suffix = ".mp4" if ext in (".mp4", ".mkv", ".webm", ".mov", ".avi", ".m4v") else ".webp"
        stem += "-small"
    elif action in ("jpg", "png", "webp", "mp3", "mp4"):
        suffix = "." + action
    else:
        raise Failure("selection")

    downloads = GLib.get_user_special_dir(GLib.UserDirectory.DIRECTORY_DOWNLOAD)
    folder = Path(downloads) if downloads else Path.home() / "Downloads"
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".shelf-", dir=folder) as work:
        output = Path(work) / ("result" + suffix)
        if action == "zip":
            archive(paths, output)
        elif suffix in (".mp3", ".mp4"):
            media(action, source, output)
        else:
            picture(action, source, output)
        size = output.stat().st_size
        if action == "smaller" and size >= source.stat().st_size:
            raise Failure("size")
        # A concurrent save must never be replaced, even between checking
        # the name and making the result visible.
        for name in available(stem, suffix):
            target = folder / name
            try:
                os.link(output, target)
            except FileExistsError:
                continue
            return target


def details(path):
    """Only inspect regular files on an open shelf. Leave missing or unreadable files alone."""
    try:
        info = path.stat()
        if not stat.S_ISREG(info.st_mode):
            return {}
    except OSError:
        return {}
    result = {"bytes": info.st_size}
    if path.suffix.lower() in {".jpg", ".jpeg", ".png", ".webp", ".gif", ".bmp", ".avif"}:
        try:
            with Image.open(path) as image:
                result["dimensions"] = f"{image.width} × {image.height}"
        except (OSError, ValueError, Image.DecompressionBombError):
            pass
    return result


def cancel(signum, frame):
    # Unwind subprocess.run and TemporaryDirectory together.
    raise Failure("cancelled")


def main():
    if len(sys.argv) < 3:
        return 2
    if sys.argv[1] == "details":
        print(json.dumps({name: details(Path(name)) for name in sys.argv[2:]}))
        return 0
    signal.signal(signal.SIGTERM, cancel)
    os.umask(0o077)
    try:
        target = make(sys.argv[1], [Path(p) for p in sys.argv[2:]])
    except Failure as error:
        reason = str(error)
    except OSError as error:
        reason = "space" if error.errno in (errno.ENOSPC, errno.EDQUOT) else "file"
    except (ValueError, Image.DecompressionBombError, zipfile.LargeZipFile):
        reason = "file"
    else:
        print(json.dumps({"path": str(target)}))
        return 0
    print(json.dumps({"error": reason}))
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
