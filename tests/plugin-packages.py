#!/usr/bin/env python3
"""Git transactions and cache identity, using only disposable local repositories."""
import importlib.util
import json
from urllib.parse import unquote
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT / "desktop/quickshell/scripts/user-plugins.py"

with tempfile.TemporaryDirectory(prefix="cybex-plugin-packages-") as temporary:
    base = Path(temporary)
    packages = base / "plugins"
    env = {**os.environ, "CYBEXOS_PLUGIN_ROOT": str(packages),
           "CYBEXOS_USER_CONFIG_ROOT": str(base / "config"),
           "XDG_DATA_HOME": str(base / "data"), "PYTHONDONTWRITEBYTECODE": "1"}
    source = base / "source"
    source.mkdir()

    def git(*args):
        return subprocess.run(["git", "-C", str(source), *args], check=True,
                              text=True, capture_output=True).stdout.strip()

    def cli(*args, ok=True, env_extra=None, stderr=False):
        result = subprocess.run(["python3", str(HELPER), *map(str, args)], env={**env, **(env_extra or {})},
                                text=True, capture_output=True, stdin=subprocess.DEVNULL)
        assert (result.returncode == 0) == ok, result.stderr
        return result.stdout + result.stderr if stderr else result.stdout

    def git_in(directory, *args):
        return subprocess.run(["git", "-C", str(directory), "-c", "user.email=test@example.invalid",
                               "-c", "user.name=Test", *args], check=True, text=True, capture_output=True)

    git("init", "-b", "main")
    git("config", "user.email", "test@example.invalid")
    git("config", "user.name", "Test")
    manifest = {"id": "example.git", "schemaVersion": 1, "name": "Git fixture", "version": "1",
                "kinds": ["bar-widget"], "entryPoints": {"barWidget": "Widget.qml"}}
    (source / "manifest.json").write_text(json.dumps(manifest))
    (source / "Widget.qml").write_text('import QtQuick\nItem {}\n')
    (source / "Sibling.qml").write_text('import QtQuick\nItem {}\n')
    git("add", ".")
    git("commit", "-m", "initial")
    cli("add", source)
    cli("add", source, ok=False)
    assert not json.loads(cli("list"))["plugins"][0]["enabled"]
    cli("enable", "example.git")
    cli("set", "example.git", "answer", "42")
    cli("layout-edit", "enable", "example.git", '{"section":"right","index":0}')
    cli("layout-edit", "set", "example.git", '{"key":"first","value":1}')
    cli("layout-edit", "set", "example.git", '{"key":"second","value":2}')
    saved = json.loads((base / "config/plugins.json").read_text())["plugins"]["example.git"]
    assert saved["settings"] == {"answer": 42, "first": 1, "second": 2}
    cli("layout-edit", "put", "example.git", '{"section":"left"}')
    assert json.loads(cli("list"))["widgets"][0]["section"] == "right"
    cli("layout-edit", "move", "example.git", '{"section":"left","fromSection":"right","fromIndex":0}')
    assert json.loads(cli("list"))["widgets"][0]["section"] == "left"
    before_invalid = (base / "config/plugins.json").read_bytes()
    cli("layout-edit", "move", "example.git", '{"section":"bad"}', ok=False)
    assert before_invalid == (base / "config/plugins.json").read_bytes()
    before = json.loads(cli("list", "--runtime-root", base / "runtime"))["plugins"][0]["source"]
    (source / "Sibling.qml").write_text('import QtQuick\nimport qs.Commons\n'
                                        'Item { property int answer: 42; property color tint: Color.accent }\n')
    git("add", ".")
    git("commit", "-m", "valid update")
    registry = base / "config/plugins.json"
    registry_bytes = registry.read_bytes()
    os.utime(registry, (1_000_000_000, 1_000_000_000))
    cli("update", "example.git", "--preview")
    assert "answer" not in (packages / "example.git/Sibling.qml").read_text()
    assert registry.stat().st_mtime == 1_000_000_000, "a preview must not ask the shell to reload"
    cli("update", "example.git")
    # The shell watches plugins.json, not package trees: an update touches it
    # so a running shell reloads the new code without rewriting preferences.
    assert registry.stat().st_mtime > 1_000_000_000
    assert registry.read_bytes() == registry_bytes
    after = json.loads(cli("list", "--runtime-root", base / "runtime"))["plugins"][0]["source"]
    assert before != after, "Sibling edits must change the entrypoint's cache identity"
    # Qt 6.12's QtQuick Color shadows the qs.Commons palette: the runtime copy,
    # never the installed package, reaches it through a qualified import.
    staged = Path(unquote(after.removeprefix("file://"))).parent / "Sibling.qml"
    assert "import qs.Commons as CybexOmarchyCommons" in staged.read_text()
    assert "tint: CybexOmarchyCommons.Color.accent" in staged.read_text()
    assert "CybexOmarchyCommons" not in (packages / "example.git/Sibling.qml").read_text()
    installed_head = subprocess.check_output(["git", "-C", str(packages / "example.git"), "rev-parse", "HEAD"])
    manifest["entryPoints"]["barWidget"] = "Missing.qml"
    (source / "manifest.json").write_text(json.dumps(manifest))
    git("add", ".")
    git("commit", "-m", "invalid update")
    cli("update", "example.git", ok=False)
    assert installed_head == subprocess.check_output(["git", "-C", str(packages / "example.git"), "rev-parse", "HEAD"])
    (packages / "example.git/local.txt").write_text("preserve")
    cli("update", "example.git", ok=False)
    cli("clone", "example.git", "example.custom")
    saved = json.loads((base / "config/plugins.json").read_text())["plugins"]
    assert saved["example.custom"]["enabled"] and not saved["example.git"]["enabled"]
    assert saved["example.custom"]["settings"]["answer"] == 42
    cli("remove", "example.custom")
    saved = json.loads((base / "config/plugins.json").read_text())["plugins"]
    assert saved["example.git"]["enabled"]
    cli("clone", "example.git", "../escape", ok=False)
    cli("remove", "../escape", ok=False)
    (packages / "example.link").symlink_to(source, target_is_directory=True)
    cli("remove", "example.link", ok=False)
    builtin = base / "omarchy/shell/plugins/widgets"
    builtin.mkdir(parents=True)
    (builtin / "Original.qml").write_text("import QtQuick\nItem {}\n")
    (builtin / "Original.manifest.json").write_text(json.dumps({
        "schemaVersion": 1, "id": "omarchy.fixture", "name": "Built-in", "version": "1",
        "kinds": ["bar-widget"], "entryPoints": {"barWidget": "Original.qml"}}))
    cli("clone", "omarchy.fixture", "example.builtin", "--from", base / "omarchy")
    assert (packages / "example.builtin/Original.qml").is_file()
    assert json.loads((packages / "example.builtin/manifest.json").read_text())["omarchy"]["clonedFrom"] == "omarchy.fixture"
    cli("remove", "example.builtin")
    cli("remove", "example.git")
    assert not (packages / "example.git").exists()
    saved = json.loads((base / "config/plugins.json").read_text())["plugins"]
    assert saved["example.git"]["settings"]["answer"] == 42
    assert not any(item["id"] in ("example.git", "example.custom", "example.builtin")
                   for item in json.loads(cli("list"))["plugins"]), "removed plugins must leave the installed list"
    manifest["entryPoints"]["barWidget"] = "Widget.qml"
    (source / "manifest.json").write_text(json.dumps(manifest))
    git("add", ".")
    git("commit", "-m", "repair fixture")
    cli("add", source)
    reinstalled = next(item for item in json.loads(cli("list"))["plugins"] if item["id"] == "example.git")
    assert reinstalled["settings"]["answer"] == 42 and not reinstalled["enabled"]
    cli("enable", "example.git")
    shutil.rmtree(packages / "example.git")
    missing = next(item for item in json.loads(cli("list"))["plugins"] if item["id"] == "example.git")
    assert missing["enabled"] and missing["error"], "missing enabled packages must remain diagnosable"
    cli("disable", "example.git")

    # Model Usage was built into the shell until schema 36; it is an ordinary
    # plugin again, so its package loads and draws like any other.
    builtin_id = "digitalpals.model-usage"
    (packages / builtin_id).mkdir()
    (packages / builtin_id / "manifest.json").write_text(json.dumps({**manifest, "id": builtin_id,
        "entryPoints": {"barWidget": "Widget.qml"}}))
    (packages / builtin_id / "Widget.qml").write_text("import QtQuick\nItem {}\n")
    registry = json.loads((base / "config/plugins.json").read_text())
    registry["plugins"][builtin_id] = {"enabled": True, "widgetEnabled": True, "section": "right"}
    (base / "config/plugins.json").write_text(json.dumps(registry))
    listing = json.loads(cli("list"))
    listed = next(item for item in listing["plugins"] if item["id"] == builtin_id)
    assert not listed["error"] and listed["enabled"], listed
    assert any(widget["id"] == builtin_id for widget in listing["widgets"])
    cli("disable", builtin_id)
    cli("enable", builtin_id)
    cli("remove", builtin_id)
    assert not any(item["id"] == builtin_id for item in json.loads(cli("list"))["plugins"])
    assert not any(path.name.startswith(".") for path in packages.iterdir())

    # Removed packages keep their preferences; the listing says so rather
    # than claiming nothing is installed.
    human = cli("list", env_extra={"CYBEX_CLI_HUMAN": "1"})
    assert "example.git" in human and "removed (settings retained)" in human, human
    assert json.loads(cli("list"))["retained"] == sorted(
        key for key, value in json.loads((base / "config/plugins.json").read_text())["plugins"].items()
        if not value.get("enabled") and not (packages / key).exists())

    # A package written for a newer Omarchy shell gets one diagnostic naming
    # what the host lacks, at install time and in every listing.
    newer = base / "newer"
    newer.mkdir()
    git_in(newer, "init", "-b", "main")
    (newer / "manifest.json").write_text(json.dumps({**manifest, "id": "example.newer",
                                                     "entryPoints": {"barWidget": "Widget.qml"}}))
    (newer / "Widget.qml").write_text(
        "import QtQuick\nimport qs.Commons\nimport qs.Ui as U\nimport \"devices.js\" as InputDevices\n"
        "// AudioNodes.platformHides in a comment, OverlayWindow { } too\n"
        "U.BarWidget {\n"
        "  property string text: \"Util.childEnvPrefix() in a string\"\n"
        "  property int ported: Style.duration(120) + Style.easeOut.length\n"
        "  property var hidden: AudioNodes.platformHides(\"x\", [])\n"
        "  property var prefix: Util.childEnvPrefix()\n"
        "  property int devices: InputDevices.count\n"
        "  U.OverlayWindow { }\n"
        "  Mine { }\n"
        "}\n")
    # A package's own type of the same name is not the host's.
    (newer / "PulseAudio.qml").write_text("import QtQuick\nQtObject { property int level: 0 }\n")
    (newer / "Mine.qml").write_text("import QtQuick\nimport qs.Commons 1.0 // versioned\n"
                                    "Item { property int l: PulseAudio.level; property real v: UntypedInput.volume; HeroButton { } }\n")
    (newer / "devices.js").write_text("var count = 0;\n")
    # Its own Util.qml does not hide the host's Util, which lacks childEnvPrefix.
    (newer / "Util.qml").write_text("import QtQuick\nQtObject {}\n")
    # Its own HeroButton.qml predates the host's: snapshots keep it first.
    (newer / "HeroButton.qml").write_text("import QtQuick\nItem {}\n")
    (newer / "sub").mkdir()
    (newer / "sub/Other.qml").write_text("import QtQuick\nimport qs.Commons\nItem {}\n")
    # Types are found per folder: an imported folder's PulseAudio is its own,
    # another folder's bare PulseAudio is the host's missing one.
    (newer / "parts").mkdir()
    (newer / "parts/Near.qml").write_text("import QtQuick\nimport qs.Commons\nimport \"..\"\n"
                                          "Item { property int l: PulseAudio.level }\n")
    (newer / "deep").mkdir()
    (newer / "deep/Far.qml").write_text("import QtQuick\nimport qs.Commons\nItem { property int l: PulseAudio.level }\n")
    # A commented-out import and the package's own tests count for nothing.
    (newer / "Old.qml").write_text("import QtQuick\n// import qs.Commons\nItem { property var a: InputMethodState.active }\n")
    (newer / "tests").mkdir()
    (newer / "tests/Probe.qml").write_text("import QtQuick\nimport qs.Commons\nItem { property var a: InputMethodState.active }\n")
    git_in(newer, "add", ".")
    git_in(newer, "commit", "-m", "newer")
    added = cli("add", newer, stderr=True)
    expected = ["AudioNodes", "OverlayWindow", "PulseAudio", "UntypedInput", "Util.childEnvPrefix"]
    assert "Warning: Targets a newer Omarchy shell API" in added and ", ".join(expected) in added, added
    listed = next(item for item in json.loads(cli("list"))["plugins"] if item["id"] == "example.newer")
    assert listed["apiGaps"] == expected, listed
    assert listed["compatibility"].startswith("Targets a newer Omarchy shell API than Cybex OS implements")
    human = cli("list", env_extra={"CYBEX_CLI_HUMAN": "1"})
    assert "disabled (needs newer API)" in human and "! example.newer: Targets a newer" in human, human
    # The shell's frequent scans cache the result per package tree and see edits.
    runtime = base / "gap-runtime"
    time.sleep(2.2)  # past the settle window, so the result is cached
    cli("list", "--runtime-root", runtime)
    assert json.loads((runtime / ".api-gaps.json").read_text())["plugins"]["example.newer"]["gaps"] == expected
    (packages / "example.newer/Widget.qml").write_text("import QtQuick\nimport qs.Commons\nItem {}\n")
    listed = next(item for item in json.loads(cli("list", "--runtime-root", runtime))["plugins"]
                  if item["id"] == "example.newer")
    assert listed["apiGaps"] == ["PulseAudio", "UntypedInput"], listed
    # The shell's private copy gives the package's own HeroButton.qml back its
    # precedence over the later qs.Ui HeroButton; other directories are left alone.
    cli("enable", "example.newer")
    entry = next(item for item in json.loads(cli("list", "--runtime-root", base / "snap-runtime"))["plugins"]
                 if item["id"] == "example.newer")
    staged = Path(unquote(entry["sources"]["barWidget"].removeprefix("file://"))).parent
    assert 'import qs.Commons 1.0 // versioned\nimport "."\n' in (staged / "Mine.qml").read_text()
    # Widget.qml does not use HeroButton, so it resolves as before.
    assert 'import "."' not in (staged / "Widget.qml").read_text()
    assert 'import "."' not in (staged / "sub/Other.qml").read_text()
    assert 'import "."' not in (packages / "example.newer/Mine.qml").read_text()
    cli("disable", "example.newer")

    time.sleep(2.2)  # the edit above has settled, so the scan is cached again
    cli("list", "--runtime-root", runtime)
    assert "example.newer" in json.loads((runtime / ".api-gaps.json").read_text())["plugins"]

    # Removing a plugin warns about programs it started that still run, and
    # stops them only when asked.
    def leftover(path):
        return subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)", "--profile", str(path)],
                                start_new_session=True)
    data = base / "data/cybexos/plugin-data/example.newer"
    # A local page opened by URL, and a program started from an earlier
    # session's snapshot folder that is gone already.
    engine = leftover(f"file://{data}/index.html")
    session = leftover(base / "session-runtime/cybex-plugin-code/4242-17/example.newer/abc123/run.sh")
    bystander = leftover(base / "data/cybexos/plugin-data/example.newer-other")
    elsewhere = leftover(f"/elsewhere{data}")
    extra = {"XDG_RUNTIME_DIR": str(base / "session-runtime")}
    try:
        cli("enable", "example.newer")
        removed = cli("remove", "example.newer", env_extra=extra)
        assert f"  {engine.pid}  " in removed and f"  {session.pid}  " in removed, removed
        assert "does not stop them" in removed and str(bystander.pid) not in removed, removed
        assert str(elsewhere.pid) not in removed, removed
        assert engine.poll() is None, "remove must not stop programs unless asked"
        cli("add", newer)
        stopped = cli("remove", "example.newer", "--stop-processes", env_extra=extra)
        assert "Stopped 2 program" in stopped, stopped
        engine.wait(timeout=5)
        session.wait(timeout=5)
        assert bystander.poll() is None and elsewhere.poll() is None, "another program was stopped"
    finally:
        for process in (engine, session, bystander, elsewhere):
            if process.poll() is None:
                process.kill()
                process.wait()
    # A removed package's cached scan result is dropped, and the scan goes on.
    cli("list", "--runtime-root", runtime)
    assert "example.newer" not in json.loads((runtime / ".api-gaps.json").read_text())["plugins"]

# The table of later upstream symbols must match the vendored QML: each
# PROVIDED symbol exists, and each MISSING one really is absent.
sys.path.insert(0, str(ROOT / "desktop/quickshell/scripts"))
import omarchy_api  # noqa: E402

SHELL = ROOT / "desktop/quickshell"


def defined(module, symbol):
    folder = SHELL / ("Commons" if module == "qs.Commons" else "Ui")
    head, _, member = symbol.partition(".")
    if not member:
        return re.search(rf"^(?:singleton )?{head} 1\.0 ", (folder / "qmldir").read_text(), re.M) is not None
    source = folder / f"{head}.qml"
    if not source.exists():
        return False
    name = member.rsplit(".", 1)[-1]
    return re.search(rf"(?:property\s+[\w<>]+\s+{name}\b|function\s+{name}\s*\()", source.read_text()) is not None


for module, symbols in omarchy_api.PROVIDED.items():
    for symbol in symbols:
        assert defined(module, symbol), f"PROVIDED {module} {symbol} is not implemented"
for module, symbols in omarchy_api.MISSING.items():
    for symbol in symbols:
        assert not defined(module, symbol), f"{module} {symbol} is implemented; move it to PROVIDED"

# A name the file binds itself is its own, members included, and Windows line
# endings do not hide imports.
with tempfile.TemporaryDirectory(prefix="cybex-api-gaps-") as temporary:
    folder = Path(temporary)
    (folder / "Bound.qml").write_text('import QtQuick\nimport qs.Commons\nimport "util.js" as Util\n'
                                      "Item { property var p: Util.childEnvPrefix() }\n")
    assert omarchy_api.api_gaps(folder) == [], omarchy_api.api_gaps(folder)
    (folder / "Crlf.qml").write_bytes(b"import QtQuick\r\nimport qs.Commons\r\nItem { property var a: AudioNodes.x }\r\n")
    assert omarchy_api.api_gaps(folder) == ["AudioNodes"], omarchy_api.api_gaps(folder)
    (folder / "Listen.qml").write_text("import QtQuick\nimport qs.Commons\nItem { Connections { target: InputDevices } }\n")
    assert omarchy_api.api_gaps(folder) == ["AudioNodes", "InputDevices"], omarchy_api.api_gaps(folder)

# The snapshot's `import "."` goes after the last real module import, never
# into a comment or string that looks like one.
spec = importlib.util.spec_from_file_location("user_plugins", HELPER)
user_plugins = importlib.util.module_from_spec(spec)
spec.loader.exec_module(user_plugins)
with tempfile.TemporaryDirectory(prefix="cybex-local-types-") as temporary:
    folder = Path(temporary)
    (folder / "HeroButton.qml").write_text("import QtQuick\nItem {}\n")
    text = ('import QtQuick\nimport qs.Ui\n/*\nimport qs.Commons\n*/\n'
            'Item { HeroButton { } property string s: `\nimport qs.Ui\n` }\n')
    kept = user_plugins.keep_local_types(folder / "Main.qml", text)
    assert kept == text.replace("import qs.Ui\n/*", 'import qs.Ui\nimport "."\n/*', 1), kept
    assert user_plugins.keep_local_types(folder / "Main.qml", kept) == kept, "import \".\" added twice"
    early = 'import "."\nimport qs.Ui\nHeroButton {}\n'
    assert user_plugins.keep_local_types(folder / "Main.qml", early) == early.replace(
        "import qs.Ui\n", 'import qs.Ui\nimport "."\n'), "an earlier import \".\" loses to qs.Ui"
    crlf = "import QtQuick\r\nimport qs.Ui\r\nHeroButton {}\r\n"
    assert 'import qs.Ui\r\nimport "."' in user_plugins.keep_local_types(folder / "Main.qml", crlf)
print("Plugin Git transactions, clone restoration, code snapshot identity and API diagnostics passed")
