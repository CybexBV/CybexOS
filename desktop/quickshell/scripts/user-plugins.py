#!/usr/bin/env python3
"""User-owned widget packages and preferences; no release-tree writes."""

from __future__ import annotations

import argparse
from contextlib import contextmanager
import fcntl
import json
import os
from pathlib import Path
import re
import tempfile
import shutil
import subprocess
import sys
import time
import omarchy_api
import plugin_packages
from urllib.parse import unquote


API_VERSION = 1
ID = re.compile(r"[a-z][a-z0-9]*(?:[.-][a-z0-9]+)*\Z")
KINDS = {"bar-widget": "barWidget", "panel": "panel", "overlay": "overlay",
         "menu": "menu", "service": "service", "bar": "bar"}
PACKAGE_ID = re.compile(r"[A-Za-z][A-Za-z0-9_.-]*\Z")
LOCK_TIMEOUT_SECONDS = 5


def valid_id(plugin_id: str) -> bool:
    return isinstance(plugin_id, str) and bool(PACKAGE_ID.fullmatch(plugin_id)) and ".." not in plugin_id


def roots() -> tuple[Path, Path, Path]:
    home = Path.home()
    config = Path(os.environ.get("CYBEXOS_USER_CONFIG_ROOT") or
                  Path(os.environ.get("XDG_CONFIG_HOME") or home / ".config") / "cybexos")
    packages = Path(os.environ.get("CYBEXOS_PLUGIN_ROOT") or
                    Path(os.environ.get("XDG_DATA_HOME") or home / ".local/share") /
                    "cybexos/plugins")
    # Persistent plugin data is not disposable updater/diagnostic state. The
    # uninstaller may remove the latter while retaining user customizations.
    state = Path(os.environ.get("XDG_DATA_HOME") or home / ".local/share") / "cybexos/plugin-data"
    return config / "plugins.json", packages, state


def read_object(path: Path) -> dict:
    if path.stat().st_size > 1024 * 1024:
        raise ValueError(f"{path.name} exceeds 1 MiB")
    value = json.loads(path.read_text(encoding="utf-8"))
    json.dumps(value, allow_nan=False)
    if not isinstance(value, dict):
        raise ValueError(f"{path.name} must contain a JSON object")
    return value


def preferences(path: Path) -> dict:
    try:
        value = read_object(path)
    except FileNotFoundError:
        return {"v": 1, "plugins": {}}
    if type(value.get("v")) is not int or value["v"] != 1:
        raise ValueError("Unsupported plugins.json version; preferences were preserved")
    if not isinstance(value.get("plugins"), dict):
        raise ValueError("plugins.json must have a plugins object")
    return value


def package(packages: Path, plugin_id: str) -> dict:
    if not valid_id(plugin_id):
        raise ValueError("Invalid plugin id (use letters, digits, dots, underscores or hyphens)")
    directory = packages / plugin_id
    manifest = read_object(directory / "manifest.json")
    if manifest.get("id") != plugin_id:
        raise ValueError("Manifest id must match its directory name")
    metadata = manifest.get("omarchy", {})
    if not isinstance(metadata, dict) or ("clonedFrom" in metadata and not valid_id(metadata["clonedFrom"])):
        raise ValueError("Invalid Omarchy clone metadata")
    omarchy = "schemaVersion" in manifest
    defaults = {}
    kinds = ["bar-widget"]
    if omarchy:
        if "apiVersion" in manifest:
            raise ValueError("Manifest cannot mix native and Omarchy formats")
        if type(manifest["schemaVersion"]) is not int or manifest["schemaVersion"] != 1:
            raise ValueError("Unsupported Omarchy schemaVersion; host supports 1")
        kinds = manifest.get("kinds")
        if (not isinstance(kinds, list) or not kinds
                or any(not isinstance(kind, str) or kind not in KINDS for kind in kinds)
                or len(set(kinds)) != len(kinds)):
            raise ValueError("Unsupported or duplicate Omarchy plugin kind")
        entries = manifest.get("entryPoints")
        if not isinstance(entries, dict) or set(entries) != {KINDS[kind] for kind in kinds}:
            raise ValueError("Omarchy entryPoints must match the declared kinds")
        if "keepLoaded" in manifest and type(manifest["keepLoaded"]) is not bool:
            raise ValueError("keepLoaded must be a boolean")
        widget = manifest.get("barWidget", {})
        if not isinstance(widget, dict) or not isinstance(widget.get("defaults", {}), dict):
            raise ValueError("Omarchy barWidget and defaults must be objects")
        if "allowMultiple" in widget and type(widget["allowMultiple"]) is not bool:
            raise ValueError("barWidget.allowMultiple must be a boolean")
        defaults = widget.get("defaults", {})
        if widget.get("defaultSection", "center") not in ("left", "center", "right"):
            raise ValueError("Invalid barWidget.defaultSection")
    else:
        if not ID.fullmatch(plugin_id):
            raise ValueError("Native plugin ids must use lowercase letters, digits, dots or hyphens")
        if type(manifest.get("apiVersion")) is not int or manifest["apiVersion"] != API_VERSION:
            raise ValueError(f"Unsupported widget API {manifest.get('apiVersion')}; host supports 1")
        entries = {"barWidget": manifest.get("entrypoint")}
    for key in ("name", "version"):
        if not isinstance(manifest.get(key), str) or not manifest[key].strip():
            raise ValueError(f"Manifest needs a nonempty {key}")
    sources = {}
    for kind, entrypoint in entries.items():
        if not isinstance(entrypoint, str) or not entrypoint.strip():
            raise ValueError("Manifest needs a nonempty QML entrypoint")
        entry = Path(entrypoint)
        if entry.is_absolute() or ".." in entry.parts or entry.suffix != ".qml":
            raise ValueError("Entrypoint must be a relative .qml path inside the package")
        source = (directory / entry).resolve()
        if not source.is_relative_to(directory.resolve()) or not source.is_file():
            raise ValueError("Entrypoint is missing or resolves outside the package")
        sources[kind] = source.as_uri()
    public = {key: value for key, value in manifest.items() if not key.startswith("__")}
    public["__sourceDir"] = str(directory.resolve())
    public["__isFirstParty"] = False
    public["__hostCapabilities"] = []
    return {"id": plugin_id, "name": manifest["name"], "version": manifest["version"],
            "source": sources.get("barWidget", ""), "sources": sources, "kinds": kinds,
            "manifest": public, "keepLoaded": manifest.get("keepLoaded", False),
            "packagePath": str(directory.resolve()),
            "section": manifest.get("barWidget", {}).get("defaultSection", "center") if omarchy else "right",
            "format": "omarchy" if omarchy else "native", "defaults": defaults}


def options(value: object) -> dict:
    if not isinstance(value, dict):
        raise ValueError("Plugin preferences must be an object")
    enabled = value.get("enabled", False)
    width = value.get("width", 120)
    order = value.get("order", 0)
    settings = value.get("settings", {})
    if type(enabled) is not bool:
        raise ValueError("enabled must be a boolean")
    if type(width) is not int or not 24 <= width <= 320:
        raise ValueError("width must be an integer from 24 to 320")
    if type(order) is not int:
        raise ValueError("order must be an integer")
    if not isinstance(settings, dict):
        raise ValueError("settings must be an object")
    return {"enabled": enabled, "width": width, "order": order, "settings": settings}


def scan(config: Path, packages: Path, state: Path) -> dict:
    try:
        registry = preferences(config)
        saved = registry["plugins"]
        bar = registry.get("bar", {})
        if not isinstance(bar, dict) or bar.get("position", "top") not in ("top", "bottom", "left", "right"):
            raise ValueError("Invalid replacement bar configuration")
    except (OSError, ValueError) as error:
        return {"apiVersion": API_VERSION, "error": str(error), "plugins": []}
    found = set(saved)
    try:
        found.update(path.name for path in packages.iterdir()
                     if path.is_dir() and not path.name.startswith("."))
    except FileNotFoundError:
        pass
    result = []
    widgets = []
    retained = []
    for plugin_id in sorted(found):
        descriptor = {"id": plugin_id, "name": plugin_id, "enabled": False,
                      "order": 0, "width": 120, "settings": {}, "error": ""}
        try:
            descriptor.update(options(saved.get(plugin_id, {})))
            # Removal retains preferences for a later reinstall. Those saved
            # values are not an installed package; keep them out of Settings.
            # An enabled package that disappears still needs a visible error.
            directory = packages / plugin_id
            if not descriptor['enabled'] and not directory.exists() and not directory.is_symlink():
                retained.append(plugin_id)
                continue
            descriptor.update(package(packages, plugin_id))
            descriptor["settings"] = {**descriptor["defaults"], **descriptor["settings"]}
            descriptor["section"] = saved.get(plugin_id, {}).get("section", descriptor["section"])
            if descriptor["section"] not in ("left", "center", "right"):
                raise ValueError("section must be left, center or right")
            descriptor["dataPath"] = str(state / plugin_id)
            instances = saved.get(plugin_id, {}).get("instances", {})
            if not isinstance(instances, dict):
                raise ValueError("instances must be an object")
            if instances and not descriptor["manifest"].get("barWidget", {}).get("allowMultiple", False):
                raise ValueError("Plugin does not allow multiple instances")
            if "bar-widget" in descriptor["kinds"]:
                widget_enabled = saved.get(plugin_id, {}).get("widgetEnabled", True)
                if type(widget_enabled) is not bool:
                    raise ValueError("widgetEnabled must be a boolean")
                if not instances:
                    widgets.append({**descriptor, "key": plugin_id, "instanceName": "",
                                    "enabled": descriptor["enabled"] and widget_enabled})
                else:
                    pending = []
                    for name, instance in instances.items():
                        if not valid_id(name) or not isinstance(instance, dict):
                            raise ValueError("Invalid widget instance")
                        inherited = {**saved.get(plugin_id, {}), **instance}
                        configured = options(inherited)
                        section = instance.get("section", descriptor["section"])
                        if section not in ("left", "center", "right"):
                            raise ValueError("Invalid instance section")
                        pending.append({**descriptor, **configured, "id": plugin_id,
                                        "key": plugin_id + "#" + name, "instanceName": name,
                                        "enabled": descriptor["enabled"] and widget_enabled and configured["enabled"], "section": section,
                                        "settings": {**descriptor["settings"], **configured["settings"]}})
                    widgets.extend(pending)
        except (OSError, ValueError) as error:
            descriptor["error"] = str(error)
            if descriptor["enabled"]:
                widgets.append({**descriptor, "key": plugin_id, "instanceName": ""})
        result.append(descriptor)
    return {"apiVersion": API_VERSION, "error": "", "bar": bar,
            "widgets": sorted(widgets, key=lambda item: (item["order"], item["key"])),
            "plugins": sorted(result, key=lambda item: (item["order"], item["id"])),
            # Removed packages whose preferences stay for a reinstall.
            "retained": retained}


def attach_api_gaps(result: dict, packages: Path, runtime: Path | None = None) -> None:
    """Attach Omarchy API gaps to each installed Omarchy package.

    The QML scan is cached per package tree signature in `runtime`, so the
    shell's frequent discovery scans read a package again only after it
    changed.
    """
    cache_path = runtime / ".api-gaps.json" if runtime else None
    cache = {}
    if cache_path:
        try:
            cache = json.loads(cache_path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            cache = {}
        if (not isinstance(cache, dict) or cache.get("table") != omarchy_api.TABLE
                or not isinstance(cache.get("plugins"), dict)):
            cache = {"table": omarchy_api.TABLE, "plugins": {}}
    entries = cache.setdefault("plugins", {})
    before = json.dumps(cache, sort_keys=True)
    seen = set()
    now = time.time_ns()
    for item in result["plugins"]:
        item["apiGaps"] = []
        item["compatibility"] = ""
        if item.get("format") != "omarchy" or not item.get("packagePath"):
            continue
        plugin_id = item["id"]
        seen.add(plugin_id)
        source = packages / plugin_id
        try:
            signature, newest = plugin_packages.stat_signature(source)
        except OSError:
            continue
        remembered = entries.get(plugin_id)
        if (isinstance(remembered, dict) and remembered.get("stat") == signature
                and isinstance(remembered.get("gaps"), list)):
            gaps = remembered["gaps"]
        else:
            gaps = omarchy_api.api_gaps(source)
            if newest < now - SETTLE_NS:
                entries[plugin_id] = {"stat": signature, "gaps": gaps}
            else:
                entries.pop(plugin_id, None)
        item["apiGaps"] = gaps
        item["compatibility"] = omarchy_api.describe(gaps)
    for widget in result["widgets"]:
        owner = next((item for item in result["plugins"] if item["id"] == widget["id"]), None)
        if owner:
            widget["apiGaps"] = owner.get("apiGaps", [])
            widget["compatibility"] = owner.get("compatibility", "")
    if cache_path:
        for key in [key for key in entries if key not in seen]:
            del entries[key]
        if json.dumps(cache, sort_keys=True) != before:
            try:
                cache_path.parent.mkdir(parents=True, exist_ok=True)
                descriptor, temporary = tempfile.mkstemp(prefix=".api-gaps-", dir=cache_path.parent)
                try:
                    with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
                        json.dump(cache, stream)
                    os.replace(temporary, cache_path)
                finally:
                    if os.path.exists(temporary):
                        os.unlink(temporary)
            except OSError:
                pass  # Only an optimization: the next scan reads the QML again.


@contextmanager
def locked(config: Path):
    config.parent.mkdir(parents=True, exist_ok=True)
    flags = os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW
    with os.fdopen(os.open(str(config) + ".lock", flags, 0o600), "w") as lock:
        # Discovery may be slow or its owner stopped. Bound the wait before
        # entering a transaction, never interrupt a writer holding the lock.
        deadline = time.monotonic() + LOCK_TIMEOUT_SECONDS
        while True:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise TimeoutError("Plugin preferences are busy; no changes were made. "
                                       "Wait for the other plugin operation to finish, then retry.") from None
                time.sleep(min(0.05, remaining))
        if config.is_symlink():
            raise ValueError("Refusing to replace a symlinked plugins.json")
        yield


def write_preferences(config: Path, value: dict) -> None:
    # Preserve unknown fields, even when written by a newer compatible host.
    encoded = json.dumps(value, indent=2, ensure_ascii=False, allow_nan=False) + "\n"
    if len(encoded.encode("utf-8")) > 1024 * 1024:
        raise ValueError("plugins.json would exceed 1 MiB; store large data in the plugin data directory")
    descriptor, temporary = tempfile.mkstemp(prefix=".plugins-", dir=config.parent)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
            stream.write(encoded)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, config)
        directory = os.open(config.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def touch_registry(config: Path) -> None:
    """Tell a running shell that package code changed without a registry edit.

    The shell watches plugins.json and rescans on any change to it, but only
    polls package trees slowly; a fast-forward otherwise goes unseen until
    that poll. Only the timestamp moves, so preferences are never rewritten.
    """
    try:
        os.utime(config)
    except OSError:
        # No registry means nothing is enabled, so nothing to reload; any
        # other failure only delays the reload to the shell's own poll.
        pass


def apply_layout(registry: dict, layout: object, packages: Path) -> None:
    if not isinstance(layout, dict) or set(layout) != {"left", "center", "right"}:
        raise ValueError("layout must contain left, center and right arrays")
    grouped = {}
    for section, entries in layout.items():
        if not isinstance(entries, list):
            raise ValueError("layout sections must be arrays")
        for order, item in enumerate(entries):
            if not isinstance(item, dict) or not isinstance(item.get("id"), str):
                raise ValueError("layout entries must contain an id")
            grouped.setdefault(item["id"], []).append((section, order, item))
    for plugin_id, rows in grouped.items():
        candidate = package(packages, plugin_id)
        if candidate["format"] != "omarchy" or "bar-widget" not in candidate["kinds"]:
            raise ValueError("Replacement layout entry is not an Omarchy widget")
        multiple = candidate["manifest"].get("barWidget", {}).get("allowMultiple", False)
        if len(rows) > 1 and not multiple:
            raise ValueError("Plugin does not allow multiple instances")
        saved = registry["plugins"].setdefault(plugin_id, {})
        if not isinstance(saved, dict):
            raise ValueError("Plugin preferences must be an object")
        saved.update(enabled=True, widgetEnabled=True)
        previous_instances = saved.get("instances", {})
        if not isinstance(previous_instances, dict):
            raise ValueError("instances must be an object")
        instances = {}
        for section, order, item in rows:
            name = item.get("__cybexosInstance", "")
            if not name and len(rows) > 1:
                name = "instance" + str(len(instances) + 1)
            if name and (not multiple or not valid_id(name) or name in instances):
                raise ValueError("Invalid or duplicate widget instance name")
            settings = {key: data for key, data in item.items() if key not in ("id", "__cybexosInstance")}
            if name:
                previous = previous_instances.get(name, {})
                if not isinstance(previous, dict):
                    raise ValueError("Instance must be an object")
                instances[name] = {**previous, "enabled": True, "section": section, "order": order, "settings": settings}
                options({**saved, **instances[name]})
            else:
                saved.update(section=section, order=order, settings=settings)
        if instances or "instances" in saved:
            saved["instances"] = instances
        options(saved)
    # Layout removal hides the widget while retaining its service and settings.
    for plugin_id, saved in registry["plugins"].items():
        if plugin_id in grouped or not isinstance(saved, dict):
            continue
        try:
            candidate = package(packages, plugin_id)
        except (OSError, ValueError):
            continue
        if candidate["format"] == "omarchy" and "bar-widget" in candidate["kinds"]:
            saved["widgetEnabled"] = False


def edit_layout(config: Path, packages: Path, state: Path, action: str, plugin_id: str, payload: dict) -> None:
    # Called under the preference lock: each queued IPC edit sees all earlier
    # writes, even when several arrive before the next discovery refresh.
    info = scan(config, packages, state)
    if info["error"]:
        raise ValueError(info["error"])
    item = next((item for item in info["plugins"] if item["id"] == plugin_id and not item["error"]), None)
    if not item or item["format"] != "omarchy" or "bar-widget" not in item["kinds"]:
        raise ValueError("Unknown Omarchy widget")
    layout = {section: [] for section in ("left", "center", "right")}
    for widget in info["widgets"]:
        if widget["enabled"] and not widget["error"] and widget["format"] == "omarchy":
            layout[widget["section"]].append({**widget["settings"], "id": widget["id"],
                                               "__cybexosInstance": widget.get("instanceName", "")})
    selector = payload.get("selector", {}) if action == "set" else payload
    if not isinstance(selector, dict):
        raise ValueError("Invalid selector")
    source_section = selector.get("fromSection", selector.get("section") if action == "set" else None)
    source_index = selector.get("fromIndex", selector.get("index") if action == "set" else None)
    if source_index is not None and (not source_section or type(source_index) is not int or source_index < 0):
        raise ValueError("Invalid source index")
    found = None
    for section, entries in layout.items():
        if source_section and section != source_section:
            continue
        for index, entry in enumerate(entries):
            if entry["id"] == plugin_id and (source_index is None or source_index == index):
                found = (section, index, entry)
                break
        if found:
            break
    if action == "put" and found:
        return
    if action in ("set", "move") and not found:
        raise ValueError("Widget not found at source position")
    if action == "set":
        if not isinstance(payload.get("key"), str) or "value" not in payload:
            raise ValueError("Setting mutation needs key and value")
        if payload["key"] in ("id", "__cybexosInstance"):
            raise ValueError("Cannot change widget identity")
        found[2][payload["key"]] = payload["value"]
    else:
        section = payload.get("section", found[0] if found else item["section"])
        if section not in layout:
            raise ValueError("Invalid section")
        if payload.get("before") and payload.get("after"):
            raise ValueError("Choose before or after")
        entry = layout[found[0]].pop(found[1]) if found else {**item["settings"], "id": plugin_id}
        index = payload.get("index", len(layout[section]))
        relative = payload.get("before", payload.get("after"))
        if relative:
            anchor = next(((name, at) for name, entries in layout.items()
                           for at, candidate in enumerate(entries) if candidate["id"] == relative
                           and (not payload.get("section") or name == section)), None)
            if anchor:
                section, index = anchor
                index += bool(payload.get("after"))
            elif action != "put":
                raise ValueError("Relative widget not found")
        if type(index) is not int or not 0 <= index <= len(layout[section]):
            raise ValueError("Invalid index")
        layout[section].insert(index, entry)
    value = preferences(config)
    apply_layout(value, layout, packages)
    write_preferences(config, value)


REVISION = re.compile(r"[0-9a-f]{64}\Z")
# A tree touched this recently may change again within the filesystem's
# timestamp granularity without changing its stat signature, so its
# fingerprint is not remembered (the "racy git" problem).
SETTLE_NS = 2_000_000_000


def read_revision_cache(runtime: Path) -> dict:
    try:
        cache = json.loads((runtime / ".revisions.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {"plugins": {}, "current": {}}
    if not isinstance(cache, dict):
        return {"plugins": {}, "current": {}}
    return {key: cache[key] if isinstance(cache.get(key), dict) else {} for key in ("plugins", "current")}


def write_revision_cache(runtime: Path, cache: dict) -> None:
    runtime.mkdir(parents=True, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(prefix=".revisions-", dir=runtime)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
            json.dump(cache, stream)
        os.replace(temporary, runtime / ".revisions.json")
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


# QtQuick 6.12 adds a `Color` type that takes precedence over the Omarchy
# palette singleton from qs.Commons, even when that import comes later, so an
# Omarchy plugin's `Color.foreground` reads QtQuick's object. In the private
# runtime copy only, files that import qs.Commons reach the palette through a
# qualified import instead. The installed package is never modified.
PALETTE_USE = re.compile(r"(?<![A-Za-z0-9_.$])Color\.(?=[A-Za-z_])")
COMMONS_IMPORT = re.compile(r"^[ \t]*import[ \t]+qs\.Commons[ \t]*;?[ \t]*(?://[^\n]*)?$", re.M)
PALETTE_ALIAS = "CybexOmarchyCommons"


def qualify_palette(root: Path) -> None:
    for path in root.rglob("*.qml"):
        if path.is_symlink() or not path.is_file():
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        original = text
        anchor = COMMONS_IMPORT.search(text)
        if anchor and PALETTE_USE.search(text):
            text = (text[:anchor.end()] + f"\nimport qs.Commons as {PALETTE_ALIAS}"
                    + PALETTE_USE.sub(PALETTE_ALIAS + ".Color.", text[anchor.end():]))
        text = keep_local_types(path, text)
        if text != original:
            path.write_text(text, encoding="utf-8")


# Names qs.Commons and qs.Ui gained after the pinned commit. A plain
# `import qs.Commons` takes precedence over a package's own file of the same
# name in its directory, so a package written before the port that ships its
# own I18n.qml or HeroButton.qml would now get the host's. An explicit
# `import "."` after the module imports gives the directory back its
# precedence, as before the port; only files whose directory has such a name
# get it.
SHELL_IMPORT = re.compile(r"^[ \t]*import[ \t]+qs\.(?:Commons|Ui)(?:[ \t]+\d+(?:\.\d+)?)?[ \t]*;?[ \t]*(?://[^\n]*)?\r?$", re.M)
LOCAL_IMPORT = re.compile(r"""^[ \t]*import[ \t]+(?:"\."|"\./")[ \t]*;?[ \t]*(?://[^\n]*)?\r?$""", re.M)


def keep_local_types(path: Path, text: str) -> str:
    # Imports are read with comments and strings blanked to the same length,
    # so one inside a comment or string is not taken for a real one.
    # The "." of an existing `import "."` is kept, and counts only after the
    # last module import, where it takes precedence.
    masked = omarchy_api.NOISE.sub(lambda match: match.group(0) if match.group(0) in ('"."', '"./"')
                                   else re.sub(r"[^\n]", " ", match.group(0)), text)
    imports = list(SHELL_IMPORT.finditer(masked))
    if not imports or LOCAL_IMPORT.search(masked, imports[-1].end()):
        return text
    local = {sibling.stem for sibling in path.parent.glob("*.qml")} - {path.stem}
    clashing = local & set(omarchy_api.later_names())
    # Only a file that uses one of those names gets it, so the folder's other
    # files (a local Button.qml wrapping qs.Ui's Button) resolve as before.
    if not any(re.search(rf"(?<![\w.$]){re.escape(name)}\b", masked) for name in clashing):
        return text
    last = imports[-1]
    return text[:last.end()] + '\nimport "."' + text[last.end():]


def snapshot(source: Path, plugin_root: Path, remembered: object, now: int) -> tuple[str, dict | None, bool]:
    """Return (revision, cache entry or None, whether a new snapshot was made)."""
    signature, newest = plugin_packages.stat_signature(source)
    if (isinstance(remembered, dict) and remembered.get("stat") == signature
            and isinstance(remembered.get("revision"), str)
            and REVISION.fullmatch(remembered["revision"])
            and (plugin_root / remembered["revision"]).is_dir()):
        return remembered["revision"], remembered, False
    revision = plugin_packages.fingerprint(source)
    destination = plugin_root / revision
    created = False
    if not destination.exists():
        plugin_root.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix=".snapshot-", dir=plugin_root) as temporary:
            staged = Path(temporary) / "code"
            shutil.copytree(source, staged, symlinks=True, ignore=plugin_packages.ignore_special)
            if plugin_packages.fingerprint(source) != revision:
                raise ValueError("Plugin changed during scan; retrying on next refresh")
            qualify_palette(staged)
            staged.rename(destination)
        created = True
    entry = {"stat": signature, "revision": revision} if newest < now - SETTLE_NS else None
    return revision, entry, created


def prune_revisions(plugin_root: Path, keep: set) -> None:
    # Called under the registry lock, so a leftover .snapshot-* directory
    # belongs to an interrupted scan, not to a concurrent one.
    for old in plugin_root.iterdir():
        if old.name in keep:
            continue
        if old.is_symlink() or not old.is_dir():
            old.unlink()
        else:
            shutil.rmtree(old, ignore_errors=True)


def shell_stamp(pid: str | int) -> str:
    """The start time of `pid` if it is a running shell, else an empty string."""
    try:
        proc = Path(f"/proc/{int(pid)}")
        # Nixpkgs' Qt wrapper execs .quickshell-wrapped; Linux truncates comm
        # to 15 bytes. It is still the upstream Quickshell process.
        if proc.joinpath("comm").read_text().strip() not in ("qs", "quickshell", ".quickshell-wra"):
            return ""
        return proc.joinpath("stat").read_text().rsplit(")", 1)[1].split()[19]
    except (OSError, ValueError, IndexError):
        return ""


def runtime_sources(result: dict, packages: Path, runtime: Path) -> None:
    cache = read_revision_cache(runtime)
    before = json.dumps(cache, sort_keys=True)
    now = time.time_ns()
    for item in result["plugins"]:
        if item.get("error") or not item.get("enabled"):
            continue
        plugin_id = item["id"]
        source = packages / plugin_id
        plugin_root = runtime / plugin_id
        # One unreadable or changing package must not take every other
        # plugin down with it: record its error and keep scanning.
        try:
            for attempt in range(3):
                try:
                    revision, entry, created = snapshot(source, plugin_root,
                                                        cache["plugins"].get(plugin_id), now)
                    break
                except (OSError, ValueError):
                    if attempt == 2:
                        raise
            if entry:
                cache["plugins"][plugin_id] = entry
            else:
                cache["plugins"].pop(plugin_id, None)
            previous = cache["current"].get(plugin_id)
            cache["current"][plugin_id] = revision
            # The shell still runs the previously returned revision until it
            # applies this result, so that one stays too. A keepLoaded service
            # is never reloaded within a session; it keeps every revision.
            if created and not item.get("keepLoaded"):
                prune_revisions(plugin_root, {revision, previous})
            destination = plugin_root / revision
            original = source.resolve()
            sources = {kind: (destination / Path(unquote(url.removeprefix("file://"))).relative_to(original)).as_uri()
                       for kind, url in item["sources"].items()}
        except (OSError, ValueError) as error:
            item["error"] = f"Could not prepare plugin code: {error}"
            for widget in result["widgets"]:
                if widget["id"] == plugin_id:
                    widget["error"] = item["error"]
            continue
        item["sources"] = sources
        item["source"] = item["sources"].get("barWidget", "")
        for widget in result["widgets"]:
            if widget["id"] == plugin_id:
                widget["sources"] = item["sources"]
                widget["source"] = item["source"]
    if json.dumps(cache, sort_keys=True) != before:
        try:
            write_revision_cache(runtime, cache)
        except OSError:
            pass  # Only an optimization: the next scan hashes again.


def format_human_list(result: dict) -> str:
    if result.get("error"):
        return f"Plugin registry error: {result['error']}"
    plugins = result.get("plugins") or []
    retained = result.get("retained") or []
    if not plugins and not retained:
        return "No plugins installed. Add one with 'cybex plugin add <URL>'."
    rows = []
    for item in plugins:
        status = "error" if item.get("error") else ("enabled" if item.get("enabled") else "disabled")
        if item.get("apiGaps") and not item.get("error"):
            status += " (needs newer API)"
        rows.append([item.get("id", ""), item.get("name", ""), status,
                     item.get("section", "") or "-", item.get("format", "")])
    for plugin_id in retained:
        rows.append([plugin_id, "-", "removed (settings retained)", "-", "-"])
    headers = ["ID", "NAME", "STATUS", "SECTION", "FORMAT"]
    widths = [max(len(headers[i]), *(len(row[i]) for row in rows)) for i in range(len(headers))]
    title = f"Installed plugins ({len(plugins)})" if plugins else "No plugins installed"
    if retained:
        title += f"; {len(retained)} removed with settings kept"
    lines = [title, "",
             "  " + "  ".join(headers[i].ljust(widths[i]) if i < len(headers) - 1 else headers[i] for i in range(len(headers)))]
    for row in rows:
        lines.append("  " + "  ".join(row[i].ljust(widths[i]) if i < len(row) - 1 else row[i] for i in range(len(row))))
    for item in plugins:
        if item.get("error"):
            lines.append(f"  ! {item.get('id')}: {item['error']}")
        if item.get("compatibility"):
            lines.append(f"  ! {item.get('id')}: {item['compatibility']}")
    if retained:
        lines += ["", "Removed plugins keep their settings and data; 'cybex plugin add <URL>' reinstalls one."]
    return "\n".join(lines)


def process_start(pid: int) -> str:
    """A process's start time in clock ticks, or "" once it is gone or a zombie."""
    try:
        fields = Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()
    except (OSError, IndexError):
        return ""
    return "" if fields[0] == "Z" else fields[19]


def plugin_processes(paths: list[Path], snapshot_pattern: str = "") -> list[tuple[int, str, str]]:
    """This user's processes whose command line names a path in `paths`.

    Disabling or removing a plugin ends the QML it runs, not programs it
    started (a browser engine, a daemon). Those usually name the plugin's
    package, data or snapshot directory, which is what this looks for.
    Returns (pid, start time, command line) so a later signal can make sure
    the PID still belongs to the same process.
    """
    # A path is matched whole: not part of a longer name on either side. A
    # slash may precede it (file:///…).
    patterns = [re.compile(r"(?<![A-Za-z0-9_.-])" + re.escape(str(path)) + r"(?![A-Za-z0-9_.-])") for path in paths]
    if snapshot_pattern:
        patterns.append(re.compile(r"(?<![A-Za-z0-9_.-])" + snapshot_pattern + r"(?![A-Za-z0-9_.-])"))
    found = []
    me = os.getuid()
    skip = {os.getpid(), os.getppid()}
    for proc in Path("/proc").iterdir():
        if not proc.name.isdigit() or int(proc.name) in skip:
            continue
        # The start time is read before and after the command line, so a PID
        # reused in between is never paired with another process's command.
        started = process_start(int(proc.name))
        try:
            if not started or proc.stat().st_uid != me:
                continue
            argv = [part.decode("utf-8", "replace") for part in proc.joinpath("cmdline").read_bytes().split(b"\0") if part]
        except OSError:
            continue
        if process_start(int(proc.name)) != started:
            continue
        if argv and any(pattern.search(text) for pattern in patterns for text in argv):
            found.append((int(proc.name), started, " ".join(argv)[:120]))
    return sorted(found)


def stop_processes(processes: list[tuple[int, str, str]], timeout: float = 3.0) -> list[int]:
    """SIGTERM each, then SIGKILL what is left after `timeout`; return survivors.

    A PID is signalled only while its start time still matches, so a process
    that ended and whose PID was reused is never touched.
    """
    import signal

    def same(pid: int, started: str) -> bool:
        return process_start(pid) == started

    for pid, started, _ in processes:
        if same(pid, started):
            try:
                os.kill(pid, signal.SIGTERM)
            except OSError:  # gone, or no longer ours to signal
                pass
    deadline = time.monotonic() + timeout
    alive = [(pid, started) for pid, started, _ in processes]
    while alive and time.monotonic() < deadline:
        time.sleep(0.05)
        alive = [(pid, started) for pid, started in alive if same(pid, started)]
    for pid, started in alive:
        if same(pid, started):
            try:
                os.kill(pid, signal.SIGKILL)
            except OSError:  # gone, or no longer ours to signal
                pass
    # A large program can take a moment to go even after SIGKILL.
    deadline = time.monotonic() + 2.0
    while alive and time.monotonic() < deadline:
        time.sleep(0.05)
        alive = [(pid, started) for pid, started in alive if same(pid, started)]
    return [pid for pid, started in alive]


def gap_notice(packages: Path, plugin_id: str) -> str:
    try:
        if package(packages, plugin_id)["format"] != "omarchy":
            return ""
    except (OSError, ValueError):
        return ""
    return omarchy_api.describe(omarchy_api.api_gaps(packages / plugin_id))


def main() -> int:
    prog = os.environ.get("CYBEX_CLI_PROG")
    parser = argparse.ArgumentParser(
        prog=prog,
        description="Manage Cybex OS bar widgets and desktop plugins." if prog else __doc__,
        epilog="Also available via cybex plugin: reload (rescan plugins), restart (restart shell)." if prog else None,
    )
    commands = parser.add_subparsers(
        dest="command", required=True,
        metavar="{list,add,update,remove,clone,enable,disable,set,instance,bar}",
    )
    configure = commands.add_parser("configure-widget")
    configure.add_argument("key")
    configure.add_argument("value")
    move = commands.add_parser("move-widget")
    move.add_argument("key")
    move.add_argument("section", choices=("left", "center", "right"))
    move.add_argument("index", type=int)
    layout_edit = commands.add_parser("layout-edit")
    layout_edit.add_argument("action", choices=("enable", "put", "move", "set"))
    layout_edit.add_argument("id")
    layout_edit.add_argument("payload")
    bar_config = commands.add_parser("bar-config")
    bar_config.add_argument("value")
    listing = commands.add_parser("list", help="List installed plugins and widgets")
    listing.add_argument("--runtime-root", type=Path, help=argparse.SUPPRESS)
    listing.add_argument("--live", action="store_true", help=argparse.SUPPRESS)
    listing.add_argument("--json", action="store_true", help="Output machine-readable JSON")
    add = commands.add_parser("add", help="Install a trusted Git package (disabled until enabled)")
    add.add_argument("source")
    update = commands.add_parser("update", help="Validate and fast-forward a clean Git checkout")
    update.add_argument("id")
    update.add_argument("--preview", action="store_true")
    remove = commands.add_parser("remove", help="Remove package files, preserving settings and data")
    remove.add_argument("id")
    remove.add_argument("--stop-processes", action="store_true",
                        help="Also stop programs the plugin started that still run from its folders")
    clone = commands.add_parser("clone", help="Customize an installed package under a new ID")
    clone.add_argument("id")
    clone.add_argument("new_id")
    clone.add_argument("--edit", action="store_true")
    clone.add_argument("--from", dest="builtin_root", type=Path, help="Omarchy checkout containing built-in sources")
    enable = commands.add_parser("enable", help="Enable a trusted local widget")
    enable.add_argument("id")
    enable.add_argument("--width", type=int)
    enable.add_argument("--order", type=int)
    enable.add_argument("--section", choices=("left", "center", "right"))
    merge = commands.add_parser("merge")
    merge.add_argument("id")
    merge.add_argument("value")
    merge.add_argument("--instance")
    merge.add_argument("--only-missing", action="store_true",
                       help="Keep every setting the plugin already has; add only the absent keys")
    instance = commands.add_parser("instance", help="Create or configure a named widget instance")
    instance.add_argument("id")
    instance.add_argument("name")
    instance.add_argument("--section", choices=("left", "center", "right"))
    instance.add_argument("--width", type=int)
    instance.add_argument("--order", type=int)
    instance.add_argument("--remove", action="store_true")
    bar = commands.add_parser("bar", help="Select a replacement bar, or native to restore Cybex OS")
    bar.add_argument("id")
    bar.add_argument("--position", choices=("top", "bottom", "left", "right"))
    disable = commands.add_parser("disable", help="Disable a widget, retaining its files and settings")
    disable.add_argument("id")
    setting = commands.add_parser("set", help="Set one widget setting to a JSON value")
    setting.add_argument("id")
    setting.add_argument("key")
    setting.add_argument("value")
    setting.add_argument("--instance")
    args = parser.parse_args()
    config, packages, state = roots()
    try:
        if args.command == "list":
            with locked(config):
                result = scan(config, packages, state)
                if args.live:
                    cache = Path(os.environ["XDG_RUNTIME_DIR"]) / "cybex-plugin-code"
                    cache.mkdir(mode=0o700, exist_ok=True)
                    for old in cache.iterdir():
                        if not old.is_dir() or old.is_symlink():
                            continue
                        pid, _, stamp = old.name.partition("-")
                        if shell_stamp(pid) != stamp:
                            shutil.rmtree(old)
                    # A scan orphaned by an exiting shell is reparented to init
                    # or the user manager. Nobody is left to read its snapshot,
                    # and one keyed to that long-lived parent would never be
                    # pruned.
                    owner = os.getppid()
                    stamp = shell_stamp(owner)
                    if stamp:
                        args.runtime_root = cache / f"{owner}-{stamp}"
                if args.runtime_root:
                    runtime_sources(result, packages, args.runtime_root)
                if not result.get("error"):
                    attach_api_gaps(result, packages, args.runtime_root)
            if os.environ.get("CYBEX_CLI_HUMAN") == "1" and not args.json and not args.live and not args.runtime_root:
                print(format_human_list(result))
            else:
                print(json.dumps(result, ensure_ascii=False))
            return 0
        if args.command == "layout-edit":
            payload = json.loads(args.payload)
            if not isinstance(payload, dict) or not valid_id(args.id):
                raise ValueError("Invalid layout mutation")
            with locked(config):
                edit_layout(config, packages, state, args.action, args.id, payload)
            return 0
        if args.command == "add":
            # Refuse early, before a network clone, if the registry is unusable.
            with locked(config):
                preferences(config)

            def register(plugin_id: str) -> None:
                # Runs under the lock with the installed tree in place; a
                # failure here removes that tree again.
                value = preferences(config)
                entry = value["plugins"].setdefault(plugin_id, {})
                if not isinstance(entry, dict):
                    raise ValueError("Plugin preferences must be an object")
                entry["enabled"] = False
                write_preferences(config, value)

            installed = plugin_packages.install(packages, args.source, package, read_object,
                                                lock=lambda: locked(config), commit=register)
            print(installed)
            notice = gap_notice(packages, installed)
            if notice:
                print(f"Warning: {notice}", file=sys.stderr)
            return 0
        if args.command in ("update", "remove", "clone"):
            if not valid_id(args.id):
                raise ValueError("Invalid plugin id")
            if args.command == "update":
                print(plugin_packages.update(packages, args.id, package, args.preview,
                                             lock=lambda: locked(config)))
                if not args.preview:
                    touch_registry(config)
                    notice = gap_notice(packages, args.id)
                    if notice:
                        print(f"Warning: {notice}", file=sys.stderr)
                return 0
            with locked(config):
                if args.command == "clone":
                    if not valid_id(args.new_id):
                        raise ValueError("Invalid clone id")
                    value = preferences(config)
                    original = value["plugins"].get(args.id, {})
                    options(original)
                    plugin_packages.clone(packages, args.id, args.new_id, package, read_object, args.builtin_root)
                    cloned = json.loads(json.dumps(original))
                    cloned["enabled"] = True
                    cloned["cloneRestore"] = {"id": args.id, "enabled": original.get("enabled", False),
                                               "bar": value.get("bar", {}).get("id") == args.id}
                    value["plugins"][args.new_id] = cloned
                    if args.id in value["plugins"]:
                        value["plugins"][args.id]["enabled"] = False
                    if cloned["cloneRestore"]["bar"]:
                        value["bar"]["id"] = args.new_id
                    try:
                        write_preferences(config, value)
                    except (OSError, ValueError):
                        shutil.rmtree(packages / args.new_id)
                        raise
                else:
                    directory = plugin_packages.managed_directory(packages, args.id)
                    value = preferences(config)
                    removed = value["plugins"].setdefault(args.id, {})
                    if not isinstance(removed, dict):
                        raise ValueError("Plugin preferences must be an object")
                    restore = removed.pop("cloneRestore", {})
                    if not isinstance(restore, dict):
                        raise ValueError("Invalid clone restoration metadata")
                    if restore.get("id") in value["plugins"]:
                        original = value["plugins"][restore["id"]]
                        if not isinstance(original, dict) or type(restore.get("enabled")) is not bool:
                            raise ValueError("Invalid original plugin preferences")
                        original["enabled"] = restore["enabled"]
                    removed["enabled"] = False
                    if value.get("bar", {}).get("id") == args.id:
                        value["bar"]["id"] = restore.get("id", "") if restore.get("bar") else ""
                    write_preferences(config, value)
                    shutil.rmtree(directory)
            if args.command == "remove":
                # The shell runs plugin code from per-session snapshots, so
                # programs it started name those rather than the package.
                # Earlier sessions' snapshot folders may be gone already while
                # their programs run on, so they are matched by pattern.
                snapshots = ""
                if os.environ.get("XDG_RUNTIME_DIR"):
                    snapshots = (re.escape(str(Path(os.environ["XDG_RUNTIME_DIR"]) / "cybex-plugin-code"))
                                 + r"/[^/\s]+/" + re.escape(args.id))
                folders = {packages / args.id, state / args.id}
                folders |= {folder.resolve() for folder in folders}
                leftover = plugin_processes(sorted(folders), snapshots)
                if leftover:
                    print(f"{args.id} started programs that are still running:")
                    for pid, _, command in leftover:
                        print(f"  {pid}  {command}")
                if leftover and not args.stop_processes and sys.stdin.isatty() and sys.stdout.isatty():
                    try:
                        args.stop_processes = input("Stop them? [y/N] ").strip().lower() in ("y", "yes")
                    except (EOFError, KeyboardInterrupt):
                        print()
                if leftover and args.stop_processes:
                    survivors = stop_processes(leftover)
                    print(f"Stopped {len(leftover) - len(survivors)} program(s) {args.id} had started.")
                    if survivors:
                        print("Could not stop: " + " ".join(map(str, survivors)), file=sys.stderr)
                elif leftover:
                    print("Removing a plugin does not stop them. Run 'kill "
                          + " ".join(str(pid) for pid, _, _ in leftover) + "' to stop them.")
            if args.command == "clone" and args.edit:
                import shlex
                subprocess.run([*shlex.split(os.environ.get("EDITOR", "vi")),
                                str(packages / args.new_id / "manifest.json")], check=True)
            return 0
        if args.command == "configure-widget":
            changes = json.loads(args.value)
            if not isinstance(changes, dict) or not changes or set(changes) - {"enabled", "width", "section"}:
                raise ValueError("Widget changes must contain enabled, width or section")
            if "section" in changes and (changes["section"] not in ("left", "center", "right") or changes.get("enabled") is not True):
                raise ValueError("A section can only be chosen when adding a widget")
            if "enabled" in changes and type(changes["enabled"]) is not bool:
                raise ValueError("enabled must be a boolean")
            if "width" in changes and (type(changes["width"]) is not int or not 24 <= changes["width"] <= 320):
                raise ValueError("width must be an integer from 24 to 320")
            with locked(config):
                snapshot = scan(config, packages, state)
                if snapshot["error"]:
                    raise ValueError(snapshot["error"])
                widget = next((item for item in snapshot["widgets"] if item["key"] == args.key), None)
                if widget is None:
                    raise ValueError("Widget is no longer installed")
                if changes.get("enabled") and widget["error"]:
                    raise ValueError(widget["error"])
                value = preferences(config)
                entry = value["plugins"].setdefault(widget["id"], {})
                target = entry
                if widget["instanceName"]:
                    target = entry["instances"][widget["instanceName"]]
                if "width" in changes:
                    target["width"] = changes["width"]
                if "section" in changes:
                    # Enable and place atomically, including disabled instances.
                    # Keep every existing destination widget in its current order.
                    peers = [item for item in snapshot["widgets"] if item["enabled"]
                             and item["key"] != widget["key"] and item.get("section", "right") == changes["section"]]
                    for order, peer in enumerate(peers):
                        peer_target = value["plugins"].setdefault(peer["id"], {})
                        if peer["instanceName"]:
                            peer_target = peer_target["instances"][peer["instanceName"]]
                        peer_target["order"] = order
                    target.update(section=changes["section"], order=len(peers))
                if "enabled" in changes:
                    if widget["instanceName"]:
                        target["enabled"] = changes["enabled"]
                    else:
                        entry["widgetEnabled"] = changes["enabled"]
                    if changes["enabled"]:
                        entry["enabled"] = True
                        entry["widgetEnabled"] = True
                        (state / widget["id"]).mkdir(parents=True, exist_ok=True)
                write_preferences(config, value)
            return 0
        if args.command == "move-widget":
            with locked(config):
                snapshot = scan(config, packages, state)
                if snapshot["error"]:
                    raise ValueError(snapshot["error"])
                widgets = [item for item in snapshot["widgets"] if item["enabled"]]
                moving = next((item for item in widgets if item["key"] == args.key), None)
                if moving is None:
                    raise ValueError("Widget is no longer enabled")
                destination = [item for item in widgets if item.get("section", "right") == args.section]
                if not 0 <= args.index <= len(destination):
                    raise ValueError("Invalid widget drop index")
                index = args.index
                if moving in destination:
                    old_index = destination.index(moving)
                    destination.remove(moving)
                    if old_index < index:
                        index -= 1
                destination.insert(index, moving)
                value = preferences(config)
                for order, widget in enumerate(destination):
                    entry = value["plugins"][widget["id"]]
                    if widget["instanceName"]:
                        entry = entry["instances"][widget["instanceName"]]
                    entry.update(section=args.section, order=order)
                write_preferences(config, value)
            return 0
        if args.command == "bar-config":
            incoming = json.loads(args.value)
            if not isinstance(incoming, dict) or incoming.get("position", "top") not in ("top", "bottom", "left", "right"):
                raise ValueError("Invalid replacement bar configuration")
            with locked(config):
                value = preferences(config)
                # A bar can edit its presentation and plugin layout, not select
                # another executable or overwrite native shell settings.
                current = value.setdefault("bar", {})
                if not isinstance(current, dict):
                    raise ValueError("bar must be an object")
                current.update({key: item for key, item in incoming.items() if key not in ("id", "layout")})
                if "layout" in incoming:
                    apply_layout(value, incoming["layout"], packages)
                write_preferences(config, value)
            return 0
        if not valid_id(args.id):
            raise ValueError("Invalid plugin id")
        with locked(config):
            value = preferences(config)
            if args.command == "bar":
                if args.id != "native":
                    candidate = package(packages, args.id)
                    if "bar" not in candidate["kinds"]:
                        raise ValueError("Selected plugin does not declare a bar")
                    value["plugins"].setdefault(args.id, {})["enabled"] = True
                current = value.setdefault("bar", {})
                if not isinstance(current, dict):
                    raise ValueError("bar must be an object")
                current["id"] = "" if args.id == "native" else args.id
                if args.position:
                    current["position"] = args.position
                write_preferences(config, value)
                return 0
            entry = value["plugins"].setdefault(args.id, {})
            if not isinstance(entry, dict):
                raise ValueError("Plugin preferences must be an object")
            if args.command == "instance":
                if not valid_id(args.name):
                    raise ValueError("Invalid instance name")
                instances = entry.setdefault("instances", {})
                if not isinstance(instances, dict):
                    raise ValueError("instances must be an object")
                if args.remove:
                    instances.pop(args.name, None)
                else:
                    candidate = package(packages, args.id)
                    if not candidate["manifest"].get("barWidget", {}).get("allowMultiple", False):
                        raise ValueError("Plugin does not allow multiple instances")
                    configured = instances.setdefault(args.name, {})
                    if not isinstance(configured, dict):
                        raise ValueError("Instance must be an object")
                    for key in ("section", "width", "order"):
                        if getattr(args, key) is not None:
                            configured[key] = getattr(args, key)
                    options({**entry, **configured})
            elif args.command == "enable":
                candidate = package(packages, args.id)
                origin = candidate["manifest"].get("omarchy", {}).get("clonedFrom", args.id)
                for other_id, other in value["plugins"].items():
                    if other_id == args.id or not isinstance(other, dict):
                        continue
                    try:
                        related = package(packages, other_id)["manifest"].get("omarchy", {}).get("clonedFrom")
                    except (OSError, ValueError):
                        continue
                    if other_id == origin or related == origin:
                        other["enabled"] = False
                entry["enabled"] = True
                entry["widgetEnabled"] = True
                for key in ("width", "order", "section"):
                    if getattr(args, key) is not None:
                        entry[key] = getattr(args, key)
                options(entry)
                (state / args.id).mkdir(parents=True, exist_ok=True)
            elif args.command == "disable":
                entry["enabled"] = False
            else:
                target = entry
                if args.instance:
                    target = entry.get("instances", {}).get(args.instance)
                    if not isinstance(target, dict):
                        raise ValueError("Unknown instance; create it with the instance command")
                settings = target.setdefault("settings", {})
                if not isinstance(settings, dict):
                    raise ValueError("Plugin settings must be an object")
                if args.command == "merge":
                    patch = json.loads(args.value)
                    if not isinstance(patch, dict):
                        raise ValueError("Settings patch must be a JSON object")
                    settings.update({key: item for key, item in patch.items() if key != "id"
                                     and not (args.only_missing and key in settings)})
                else:
                    settings[args.key] = json.loads(args.value)
                options(entry)
            write_preferences(config, value)
        return 0
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(2, f"user-plugins: {error}\n")


if __name__ == "__main__":
    raise SystemExit(main())
