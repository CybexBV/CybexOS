#!/usr/bin/env python3
"""Put a file in the bin, and take it out again (a message's bin and Undo).

    file-bin.py put PATH             prints {"trashed": PLACE} on success
    file-bin.py back PLACE PATH      moves it back; never over another file

PLACE is where the file is in the home folder's own bin, as the
freedesktop.org Trash specification has it, so any file manager shows it there
and can restore it too. A file on another disk goes to that disk's bin through
`gio trash`; PLACE is then empty and there is no way back from here.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import subprocess
import sys
import time
from urllib.parse import quote


def bin_folder() -> Path:
    data = os.environ.get("XDG_DATA_HOME", "")
    return Path(data if data.startswith("/") else Path.home() / ".local/share") / "Trash"


def put(path: Path) -> str:
    if path.is_symlink() or not path.is_file():
        raise ValueError("The file is no longer there.")
    folder = bin_folder()
    for part in ("files", "info"):
        (folder / part).mkdir(mode=0o700, parents=True, exist_ok=True)
    if path.stat().st_dev != (folder / "files").stat().st_dev:
        subprocess.run(["gio", "trash", "--", str(path)], check=True, capture_output=True, timeout=30)
        return ""
    note = f"[Trash Info]\nPath={quote(str(path))}\nDeletionDate={time.strftime('%Y-%m-%dT%H:%M:%S')}\n"
    for number in range(1, 10000):
        name = path.name if number == 1 else f"{path.stem}.{number}{path.suffix}"
        info = folder / "info" / f"{name}.trashinfo"
        try:
            # The note comes first and claims the name.
            with open(info, "x", encoding="utf-8") as stream:
                stream.write(note)
        except FileExistsError:
            continue
        place = folder / "files" / name
        if place.exists():
            info.unlink()
            continue
        try:
            path.rename(place)
        except OSError:
            info.unlink()
            raise
        return str(place)
    raise ValueError("The bin is full of files with this name.")


def back(place: Path, path: Path) -> None:
    folder = bin_folder()
    if place.parent != folder / "files" or place.is_symlink() or not place.is_file():
        raise ValueError("The file is no longer in the bin.")
    path.parent.mkdir(parents=True, exist_ok=True)
    # A link fails where a file already is; a rename would replace it.
    os.link(place, path)
    place.unlink()
    (folder / "info" / f"{place.name}.trashinfo").unlink(missing_ok=True)


def main(arguments: list[str]) -> int:
    try:
        if len(arguments) == 2 and arguments[0] == "put":
            print(json.dumps({"trashed": put(Path(arguments[1]))}))
        elif len(arguments) == 3 and arguments[0] == "back":
            back(Path(arguments[1]), Path(arguments[2]))
            print(json.dumps({"trashed": ""}))
        else:
            print(__doc__, file=sys.stderr)
            return 2
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(json.dumps({"error": str(error)}), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
