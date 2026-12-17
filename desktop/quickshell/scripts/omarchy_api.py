"""Omarchy shell API symbols newer than the compatibility layer implements.

The compatibility layer (desktop/quickshell/Commons and Ui, module names
qs.Commons and qs.Ui) follows Omarchy commit 60663faf plus the later symbols
listed in docs/omarchy-plugin-compatibility.md. A plugin written against a
newer Omarchy shell can reference symbols this host lacks. QML then reports one
TypeError or ReferenceError per binding, which says little about the cause.
`api_gaps` reads a package's QML for the known missing symbols below, so
`cybex plugin list`, `cybex plugin add` and Settings -> Plugins can say once
what is missing.

Keep both tables current when porting from upstream:
- PROVIDED lists later upstream symbols this host implements; tests check that
  each one really exists in the vendored QML, so the list cannot drift.
- MISSING lists later upstream symbols it does not, with the upstream
  revision they were checked against. A symbol moves from MISSING to PROVIDED
  when it is ported.
"""

from __future__ import annotations

from pathlib import Path
import json
import os
import re

CHECKED_AGAINST = "29239a5bd91041f408aa17ce07e92cb4f918c2bb"  # omacom/omarchy quattro, 2026-12-16

# Later upstream symbols that the compatibility layer implements.
PROVIDED = {
    "qs.Commons": [
        "Style.duration", "Style.easeOut", "Style.reduceMotion", "Style.touchpadScrollFactor",
        "Style.heroIconSlot", "Style.heroTitleInset", "Style.bar.notchHeight", "Style.bar.iconSize",
        "Util.itemContainsPoint", "Util.clampContentY", "Util.wheelScroll", "Util.mix",
        "Util.luminance", "Util.readingKey", "Util.notify",
        "Color.warning", "Color.splashForeground", "Color.splashBackground", "Color.splashAccent",
        "I18n", "IpcRegistry", "ShellIpc", "Translations", "WatchedFile",
    ],
    "qs.Ui": [
        "BarIconContent", "EdgeMist", "FilterInput", "HeroButton", "IconContentBounds",
        "PopupMenuRow", "SizedImage", "WheelScroll",
        "BarWidget.fixedEdge", "BarWidget.inTraySection", "BarWidget.underFullscreen",
        "BarIndicator.revealWhenInactive", "TextField.revealed", "PanelActionButton.iconSource",
        "KeyboardPanel.drawnHeight", "KeyboardPanel.heightLive", "KeyboardPanel.yielding",
        "PanelActionButton.outlined", "PanelKeyCatcher.reorderable", "PanelKeyCatcher.reorderableSideways",
        "PanelKeyCatcher.shiftHeld", "TextField.trailingPadding",
        "KeyboardPanel.barThickness", "PopupCard.barThickness",
        "KeyboardPanel.content", "KeyboardPanel.contentRequested", "KeyboardPanel.loadedContent",
        "KeyboardPanel.loadedContentHeight", "KeyboardPanel.ensureContent",
        "PluginBarApi.barSizeFor", "PluginBarApi.popoutAlignOf", "PluginBarApi.notePopoutCard",
        "PluginBarApi.popoutCardFor", "PluginBarApi.barHidden", "PluginBarApi.sessionLocked",
        "PluginBarApi.traySectionDragActive", "PluginBarApi.traySectionPopoutOpen",
    ],
}

# Later upstream symbols that are not implemented. "Name" alone is a whole
# singleton (any member counts) or a component type; "Name.member" is one
# member of a singleton the host does provide.
MISSING = {
    "qs.Commons": [
        "AudioNodes", "PulseAudio", "InputDevices", "InputMethodState", "UntypedInput",
        "Util.barSections", "Util.childEnvPrefix",
    ],
    # OverlayWindow places itself on Hyprland monitors; the changed members of
    # BarIconButton, WidgetButton, OpticalGlyph, BackgroundMedia, MultiSelect,
    # PanelSlider and ToggleSwitch are listed in the compatibility document:
    # finding them needs each component block parsed, which this scan does not.
    "qs.Ui": ["OverlayWindow"],
}

# Names the scan results cache: a new pin or an edited MISSING table rescans.
TABLE = CHECKED_AGAINST + ":" + json.dumps(MISSING, sort_keys=True)


def later_names() -> list[str]:
    """Whole types and singletons qs.Commons and qs.Ui gained after the pin."""
    return [symbol for module in ("qs.Commons", "qs.Ui") for symbol in PROVIDED[module] if "." not in symbol]


IMPORT = re.compile(r"^[ \t]*import[ \t]+(qs\.(?:Commons|Ui))(?:[ \t]+\d+(?:\.\d+)?)?"
                    r"(?:[ \t]+as[ \t]+([A-Za-z_][A-Za-z0-9_]*))?[ \t]*;?[ \t]*(?://[^\n]*)?$", re.M)
# Any other import bound to a name: `import "pulse.js" as PulseAudio` makes
# PulseAudio the package's own, not a missing host singleton.
BOUND = re.compile(r"^[ \t]*import[ \t]+\S+(?:[ \t]+\d+(?:\.\d+)?)?[ \t]+as[ \t]+([A-Za-z_][A-Za-z0-9_]*)", re.M)
# Strings and comments, matched in one pass so a quote inside a comment or //
# inside a string cannot confuse the other. Template literals count as strings.
NOISE = re.compile(r"\"(?:[^\"\\\n]|\\.)*\"|'(?:[^'\\\n]|\\.)*'|`(?:[^`\\]|\\.)*`|/\*.*?\*/|//[^\n]*", re.S)
# `import "components"`: that folder's types join the file's own.
FOLDER = re.compile(r"^[ \t]*import[ \t]+\"([^\"\n]+)\"(?:[ \t]+\d+(?:\.\d+)?)?[ \t]*;?[ \t]*$", re.M)
# A package's own tests do not run in the shell.
SKIPPED = {"test", "tests"}
MAX_FILES = 400
MAX_BYTES = 1024 * 1024


def _patterns(module: str, prefix: str, local: set[str], bound: set[str]) -> list[tuple[str, re.Pattern]]:
    found = []
    for symbol in MISSING.get(module, []):
        head, _, member = symbol.partition(".")
        # A package's own file of a name the host lacks is the package's; one
        # of a name the host has (Util) still loses to the host's. A name the
        # file binds with `import … as` is always its own.
        if not prefix and (head in bound or (not member and head in local)):
            continue
        name = re.escape(prefix + head)
        if member:
            pattern = rf"(?<![\w.$]){name}\.{re.escape(member)}\b"
        elif module == "qs.Ui":
            pattern = rf"(?<![\w.$]){name}\s*\{{"
        else:
            # A member read, or a Connections target.
            pattern = rf"(?<![\w.$]){name}\s*\.|(?<![\w.$])target\s*:\s*{name}\b"
        found.append((symbol, re.compile(pattern)))
    return found


def api_gaps(directory: Path) -> list[str]:
    """Known missing upstream symbols the package's QML references, sorted."""
    directory = Path(os.path.normpath(directory))
    gaps: set[str] = set()
    files = 0
    try:
        candidates = sorted(path for path in directory.rglob("*.qml")
                            if not SKIPPED.intersection(path.relative_to(directory).parts[:-1]))
    except OSError:
        return []
    # QML finds a bare type name in the file's own directory and in the
    # directories it imports unqualified.
    stems: dict[Path, set[str]] = {}
    for path in candidates:
        stems.setdefault(path.parent, set()).add(path.stem)
    for path in candidates:
        if files >= MAX_FILES:
            break
        try:
            if path.is_symlink() or not path.is_file() or path.stat().st_size > MAX_BYTES:
                continue
            text = path.read_text(encoding="utf-8").replace("\r\n", "\n")
        except (OSError, UnicodeDecodeError):
            continue
        files += 1
        # Comments go first so a commented-out import or type counts for
        # nothing; quoted strings stay for the import lines, then go too.
        # Template literals never hold an import, so they go at once.
        bare = NOISE.sub(lambda match: match.group(0) if match.group(0)[0] in "\"'"
                         else '""' if match.group(0)[0] == "`" else " ", text)
        imports = IMPORT.findall(bare)
        if not imports:
            continue
        local = set(stems.get(path.parent, ()))
        for folder in FOLDER.findall(bare):
            local |= stems.get(Path(os.path.normpath(path.parent / folder)), set())
        bound = set(BOUND.findall(bare)) - {alias for _, alias in imports}
        code = NOISE.sub(lambda match: '""' if match.group(0)[0] in "\"'`" else " ", bare)
        for module, alias in imports:
            for symbol, pattern in _patterns(module, alias + "." if alias else "", local, bound):
                if symbol not in gaps and pattern.search(code):
                    gaps.add(symbol)
    return sorted(gaps)


def describe(gaps: list[str]) -> str:
    if not gaps:
        return ""
    return ("Targets a newer Omarchy shell API than Cybex OS implements: " + ", ".join(gaps)
            + ". Parts of the plugin that use them will not work.")
