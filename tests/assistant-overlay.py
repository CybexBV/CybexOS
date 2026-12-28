#!/usr/bin/env python3
"""Drive the real shell and assistant service with a scripted agent.

The actual Quickshell engine loads the whole shell under a private headless
Sway, the actual cybexos-assistant service runs beside it, and a fake
`claude` speaks Claude Code's stream-json and permission protocol. Questions
go in through the shell's `assistant` IPC target, as `cybex assistant ask`
sends them; approvals are answered over the service socket, as the card's
buttons do. What a turn left behind (Undo, a new widget) is checked on disk
and in the service's snapshot, and the shell's log must stay free of QML
errors throughout.

The launcher's Ask Cybex row is typed into with wtype: a query nothing matches
reaches the assistant once the launcher has closed, kept behind sign-in while
no agent is signed in. The reply's own field and the model picker are used
with real pointer clicks and typed keys: a click gives the field the
keyboard (the box's on-demand keyboard mode), and an effort chosen in the
picker reaches the agent. A picture on the clipboard (put there with
wl-copy, as Omasnap copies a capture) pastes into the reply's field and a
new question's with Ctrl+V and with Shift+Insert, the keys Super+V sends,
and reaches the agent as an image. With --screenshots DIR (grim, and the installed
desktop's fonts from tests/shell_fonts.py), that row and the empty
notification centre, with Do Not Disturb off and on, are saved there. Those
runs draw with OpenGL on Mesa's llvmpipe (CYBEXOS_TEST_MESA, or the flake's
nixpkgs#mesa) to exercise the desktop's accelerated effects.
"""

from __future__ import annotations

import argparse
import base64
import json
import os
from pathlib import Path
import re
import shutil
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import time
import zlib


ROOT = Path(__file__).resolve().parents[1]
DBUS = ["dbus-run-session", *(["--config-file", os.environ["CYBEXOS_DBUS_SESSION_CONFIG"]]
                              if os.environ.get("CYBEXOS_DBUS_SESSION_CONFIG") else []), "--"]
NIX = ["nix", "--extra-experimental-features", "nix-command flakes"]
QML_ERRORS = re.compile(r"TypeError|ReferenceError|Binding loop|is not a type|Type \w+ unavailable"
                        r"|Cannot assign|Unable to assign|Illegal method name|Failed to load configuration")

FAKE_VOICE = r"""
import os, sys
from pathlib import Path

directory = Path(os.environ["XDG_RUNTIME_DIR"]) / "voxtype"
state, target = directory / "state", directory / "target"
if sys.argv[1:3] == ["record", "start"]:
    path = sys.argv[3].split("=", 1)[1]
    target.write_text(path)
    Path(path + ".live").write_text("I need an app to edit my podcast.")
    state.write_text("streaming")
elif sys.argv[1:3] == ["record", "stop"]:
    Path(target.read_text()).write_text("Edit my podcast.")
    state.write_text("idle")
elif sys.argv[1:3] == ["record", "cancel"]:
    Path(target.read_text() + ".live").write_text("Last partial words")
    state.write_text("idle")
"""

FAKE_CLAUDE = r'''
import json, os, sys, time
from pathlib import Path

args = sys.argv[1:]
home = Path(os.environ["HOME"])
if "--resume" in args:
    session = args[args.index("--resume") + 1]
else:
    # A new session each time, as Claude Code starts one.
    counter = home.parent / "claude-sessions"
    number = int(counter.read_text()) + 1 if counter.exists() else 1
    counter.write_text(str(number))
    session = f"overlay-session-{number}"
if args[:1] == ["-p"]:
    with (home.parent / "claude-argv.jsonl").open("a") as stream:
        stream.write(json.dumps(args) + "\n")
signed_out = home / 'signed-out-claude'
if args == ['auth', 'status']:
    sys.exit(int(signed_out.exists()))
if args == ['auth', 'login']:
    (home / 'login-argv.json').write_text(json.dumps(sys.argv))
    signed_out.unlink(missing_ok=True)
    sys.exit(0)

def emit(message):
    sys.stdout.write(json.dumps(message) + "\n")
    sys.stdout.flush()

def read():
    line = sys.stdin.readline()
    if not line:
        sys.exit(0)
    return json.loads(line)

def ask(request_id, tool, tool_input):
    emit({"type": "control_request", "request_id": request_id,
          "request": {"subtype": "can_use_tool", "tool_name": tool, "input": tool_input,
                      "tool_use_id": "tu-" + request_id}})
    while True:
        message = read()
        if message.get("type") == "control_response" and message["response"]["request_id"] == request_id:
            return message["response"]["response"]

def hold(name):
    """Waits for the test to say go, so it can see what the assistant shows meanwhile."""
    gate = home.parent / name
    deadline = time.time() + 60
    while not gate.exists() and time.time() < deadline:
        time.sleep(0.05)

def reply(text):
    emit({"type": "stream_event", "event": {"type": "message_start"}})
    for word in text.split(" "):
        emit({"type": "stream_event", "event": {"type": "content_block_delta",
                                                "delta": {"type": "text_delta", "text": word + " "}}})
    emit({"type": "result", "subtype": "success", "is_error": False, "result": text, "session_id": session})

emit({"type": "system", "subtype": "init", "session_id": session})
while True:
    message = read()
    if message.get("type") != "user":
        continue
    text = message["message"]["content"][0]["text"].lower()
    # Insert reply-view scenes here
    if "warmer" in text:
        hold("setting-done")
        reply("Night light reduces blue light. Adjust Warmth to choose how warm the display looks.")
    elif "podcast" in text:
        hold("app-done")
        reply("I couldn’t install Audacity. Check your connection.")
    elif "transparent" in text:
        target = home / ".config/cybexos/shell.json"
        emit({"type": "assistant", "message": {"content": [
            {"type": "tool_use", "id": "x", "name": "Read", "input": {"file_path": str(target)}}]}})
        if ask("r1", "Edit", {"file_path": str(target), "old_string": "a", "new_string": "b"})["behavior"] == "allow":
            data = json.loads(target.read_text())
            data["glassEnabled"] = True
            target.write_text(json.dumps(data, indent=2) + "\n")
        reply("Glass effect is on now, so the menubar and panels are see-through.")
    elif "drivers" in text:
        # A long answer in the shape a system check gives: a headline, a
        # label before grouped rows, inline code and plain paragraphs.
        reply("Good news: your computer passed every check. No missing drivers and no problems found.\n\n"
              "The details:\n\n"
              "- **Drivers & graphics:** Every network, storage, sound, camera and USB device has a driver, "
              "and your graphics run on the standard `amdgpu` driver.\n"
              "- **Everything else is healthy:** no failed services, 904 GB free on disk and the clock "
              "is synced.\n\n"
              "Two notes for context, not faults:\n\n"
              "- **Secure Boot is off:** that is expected on Cybex OS.\n"
              "- **The hardware profile is experimental:** the camera and power behaviour have not been "
              "fully tested on this model yet.\n\n"
              "One small thing: a restart is pending from a recent update. Nothing urgent.\n\n"
              "Storage, memory and networking are working as expected.\n\n" +
              "Hardware checks passed on all available devices.\n\n" * 12 +
              "Nothing needs fixing right now. If anything misbehaves, tell me and I'll look into it.")
    elif "clean" in text:
        answer = ask("r1", "Bash", {"command": "rm -rf ~/Downloads/old-isos"})
        time.sleep(0.2)
        reply("Removed it." if answer["behavior"] == "allow" else "Okay, I left it alone.")
    elif "widget" in text:
        target = home / ".local/share/cybexos/plugins/personal.cputemp/manifest.json"
        if ask("r1", "Write", {"file_path": str(target), "content": "{}"})["behavior"] == "allow":
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(json.dumps({"id": "personal.cputemp", "name": "CPU temperature",
                                          "version": "1.0.0", "apiVersion": 1, "entrypoint": "Widget.qml"}))
            (target.parent / "Widget.qml").write_text("import QtQuick\nItem {}\n")
        reply("I made a CPU temperature widget. It is off until you add it to the bar.")
    elif "steps" in text:
        # One step of each kind, each held until the test has seen it.
        work = [("Read", {"file_path": str(home / "notes.txt")}),
                ("Grep", {"pattern": "wifi", "path": str(home)}),
                ("Edit", {"file_path": str(home / "notes.txt"), "old_string": "a", "new_string": "b"}),
                ("Bash", {"command": "ls ~"}),
                ("Bash", {"command": "cybex software flathub install org.gnome.Calculator"})]
        for number, (tool, tool_input) in enumerate(work, 1):
            emit({"type": "assistant", "message": {"content": [
                {"type": "tool_use", "id": f"p{number}", "name": tool, "input": tool_input}]}})
            hold(f"go-{number}")
        reply("All five steps completed.")
    elif "reboot" in text:
        answer = ask("r1", "Bash", {"command": "sudo reboot"})
        reply("Restarting." if answer["behavior"] == "allow" else "I may not restart the computer.")
    elif "alongside" in text:
        hold("go-side")
        reply("Nothing needs changing.")
    elif "picture" in text:
        # What pasted pictures reach the agent as: each image block's type and data.
        images = [block["source"] for block in message["message"]["content"] if block.get("type") == "image"]
        with (home.parent / "claude-images.jsonl").open("a") as stream:
            stream.write(json.dumps([[image["media_type"], image["data"]] for image in images]) + "\n")
        reply(f"Pictures: {len(images)}.")
    elif "what's new" in text:
        # Refused the way an exhausted plan is: Claude Code's own words.
        emit({"type": "result", "subtype": "success", "is_error": True, "session_id": session,
              "result": "You've hit your weekly limit · resets Nov 27, 4pm (Europe/Amsterdam) · out of usage credits"})
    else:
        reply("I can help with Cybex OS.")
'''


# Test-only, in the private copy of the shell: counts the frames the
# assistant's window swaps while the panel is visible.
FRAME_COUNTER = '''
    property int testFrames: 0
    property bool testCounting: false
    Connections {
        target: assistantLoader.item ? assistantLoader.item.contentItem.Window.window : null
        enabled: shell.testCounting
        function onFrameSwapped() { shell.testFrames++; }
    }
    // How much of an item is left to see: every opacity over it.
    function testSeen(node) {
        let seen = 1;
        for (let item = node; item; item = item.parent)
            seen *= item.opacity;
        return Math.round(seen * 100) / 100;
    }
    // Where an item of the assistant's window is, by objectName, in output
    // coordinates (the layer is only as large as the panel gets); a shown one
    // before a hidden one of the same name.
    function testItem(name) {
        const window = assistantLoader.item;
        let found = null;
        const walk = node => {
            if (!node || (found && found.visible))
                return;
            if (node.objectName === name && (!found || node.visible))
                found = node;
            const kids = node.children || [];
            for (let i = 0; i < kids.length; i++)
                walk(kids[i]);
        };
        if (window)
            walk(window.contentItem.parent || window.contentItem);
        if (!found)
            return "{}";
        const at = found.mapToItem(null, 0, 0);
        const left = window.margins.left, top = window.screen.height - window.height - window.margins.bottom;
        // A menu's rows, by their entries' ids, top to bottom.
        const rows = (found.children || []).filter(kid => kid.modelData && kid.modelData.id !== undefined)
            .map(kid => kid.modelData.id);
        return JSON.stringify({ x: left + at.x, y: top + at.y, width: found.width, height: found.height,
            visible: found.visible && window.visible, seen: shell.testSeen(found), mood: found.mood, text: found.text, focus: found.activeFocus, localFocus: found.focus, rows: rows });
    }
'''


def opengl():
    """The environment that renders with OpenGL on Mesa's llvmpipe."""
    mesa = os.environ.get("CYBEXOS_TEST_MESA") or subprocess.run(
        NIX + ["build", "--no-link", "--print-out-paths", "--inputs-from", str(ROOT), "nixpkgs#mesa"],
        cwd=ROOT, capture_output=True, text=True, check=True).stdout.split()[0]
    return {"__EGL_VENDOR_LIBRARY_FILENAMES": f"{mesa}/share/glvnd/egl_vendor.d/50_mesa.json",
            "LIBGL_DRIVERS_PATH": f"{mesa}/lib/dri"}


def tiny_png():
    """A 4×4 PNG, as a screenshot tool puts one on the clipboard."""
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = b"".join(b"\x00" + bytes((0x2a, 0x7b, 0xd6)) * 4 for _ in range(4))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 4, 4, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


class VirtualPointer:
    """Real headless-compositor input via wlr-virtual-pointer v1.

    Sway's cursor IPC reports success without delivering events when its
    headless seat has no pointer. This creates a pointer device on that seat.
    The tiny client only binds the registry and sends motion/button/frame.
    """
    def __init__(self, env, width, height):
        self.width, self.height = width, height
        # The compositor makes its socket's file a moment before it listens there.
        until = time.monotonic() + 10
        while True:
            self.socket = socket.socket(socket.AF_UNIX)
            self.socket.settimeout(5)
            try:
                self.socket.connect(str(Path(env['XDG_RUNTIME_DIR']) / env['WAYLAND_DISPLAY']))
                break
            except ConnectionRefusedError:
                self.socket.close()
                if time.monotonic() > until:
                    raise
                time.sleep(0.05)
        self.buffer = bytearray()
        self.send(1, 1, 2)  # wl_display.get_registry(new_id=2)
        self.send(1, 0, 3)  # wl_display.sync(callback=3)
        manager = None
        while True:
            identifier, opcode, payload = self.receive()
            if identifier == 2 and opcode == 0:
                name, length = struct.unpack_from('II', payload)
                interface = payload[8:8 + length - 1].decode()
                if interface == 'zwlr_virtual_pointer_manager_v1':
                    manager = name
            if identifier == 3:
                break
        assert manager is not None, 'The isolated compositor has no virtual pointer protocol'
        interface = b'zwlr_virtual_pointer_manager_v1\0'
        interface += b'\0' * (-len(interface) % 4)
        payload = struct.pack('II', manager, len(b'zwlr_virtual_pointer_manager_v1\0')) + interface + struct.pack('II', 1, 4)
        self.frame(2, 0, payload)  # wl_registry.bind(manager v1, new_id=4)
        self.send(4, 0, 0, 5)  # manager.create_virtual_pointer(default seat, new_id=5)

    def frame(self, identifier, opcode, payload=b''):
        self.socket.sendall(struct.pack('II', identifier, ((len(payload) + 8) << 16) | opcode) + payload)

    def send(self, identifier, opcode, *values):
        self.frame(identifier, opcode, struct.pack('I' * len(values), *values))

    def receive(self):
        while len(self.buffer) < 8 or len(self.buffer) < struct.unpack_from('II', self.buffer)[1] >> 16:
            data = self.socket.recv(4096)
            assert data, 'The compositor closed the pointer connection'
            self.buffer.extend(data)
        identifier, header = struct.unpack_from('II', self.buffer)
        size, opcode = header >> 16, header & 0xffff
        payload = bytes(self.buffer[8:size])
        del self.buffer[:size]
        assert not (identifier == 1 and opcode == 0), f'Wayland protocol error: {payload!r}'
        return identifier, opcode, payload

    def move(self, x, y, pause=0.04):
        self.send(5, 1, int(time.monotonic() * 1000) & 0xffffffff, round(x), round(y), self.width, self.height)
        self.send(5, 4)
        time.sleep(pause)

    def button(self, pressed, button=0x110):
        """BTN_LEFT by default; 0x111 is BTN_RIGHT."""
        self.send(5, 2, int(time.monotonic() * 1000) & 0xffffffff, button, int(pressed))
        self.send(5, 4)
        time.sleep(0.04)

    def scroll(self, clicks):
        """One detent of a wheel for each click: up above zero, down below."""
        when = int(time.monotonic() * 1000) & 0xffffffff
        self.send(5, 5, 0)  # axis_source: wheel
        self.frame(5, 7, struct.pack('IIii', when, 0, -15 * 256 * clicks, -clicks))  # axis_discrete, vertical
        self.send(5, 4)
        time.sleep(0.04)

    def close(self):
        self.socket.close()


class Session:
    def __init__(self, base):
        self.base = base
        self.runtime = base / "run"
        self.runtime.mkdir(mode=0o700)
        self.home = base / "home"
        (self.home / ".config/cybexos").mkdir(parents=True)
        self.preferences = self.home / ".config/cybexos/shell.json"
        self.preferences.write_text(json.dumps({"v": 30}) + "\n")
        (self.home / 'signed-out-claude').touch()
        self.shell = base / "shell"
        shutil.copytree(ROOT / "desktop/quickshell", self.shell)
        shell_entry = self.shell / 'shell.qml'
        entry = shell_entry.read_text()
        # The frames the assistant's own window draws, counted while asked.
        loader = '    LazyLoader {\n        id: assistantLoader\n'
        assert entry.count(loader) == 1
        entry = entry.replace(loader, FRAME_COUNTER + loader)
        shell_entry.write_text(entry.replace('target: "assistant"',
            'target: "assistant"\n        function signIn(agent: string): void { Assistant.signIn(agent); }'
            '\n        function frames(on: bool): int { const seen = shell.testFrames; shell.testFrames = 0;'
            ' shell.testCounting = on; return seen; }'
            '\n        function asideDraft(): string { return Assistant.asideDraft; }'
            '\n        function draft(): string { return Assistant.draft; }'
            '\n        function clearDraft(): void { Assistant.draft = ""; }'
            '\n        function attachments(): string { return JSON.stringify(Assistant.attachments); }'
            '\n        function item(name: string): string { return shell.testItem(name); }'
            '\n        function setting(key: string, value: string): void { Settings.set(key, JSON.parse(value)); }'
            '\n        function close(): void { Assistant.closeBox(); }'
            '\n        function work(): void { Assistant.toggleWork(""); }'
            '\n        function record(): void { Assistant.startListening(true); }'
            '\n        function briefVoice(): void { Assistant.startListening(false); Assistant.stopListening(false); }'
            '\n        function stopVoice(): void { Assistant.stopListening(false); }'
            '\n        function preview(): string { return Assistant.preview; }'
            '\n        function tool(name: string, args: string): string { let out = null;'
            ' AssistantTools.handle(name, JSON.parse(args), r => out = {ok: true, result: r},'
            ' e => out = {ok: false, error: String(e)}); return JSON.stringify(out); }'
            '\n        function dnd(on: bool): void { Notifs.setDnd(on); }'
            '\n        function toast(summary: string): void { Notifs.send({ appName: "Backup", summary: summary,'
            ' body: "Every file is safe.", expireTimeout: 30 }); }'
            '\n        function toasts(): int { return Notifs.toasts.length; }'
            '\n        function clearNotifications(): void { Notifs.clearAll(); }'
            '\n        function notifications(): string {'
            ' return JSON.stringify({count: Notifs.count, dnd: Notifs.dnd}); }'
            '\n        function launcher(): string { const rows = LauncherProviders.rows;'
            ' return JSON.stringify({open: Launcher.open, query: LauncherProviders.query,'
            ' kinds: rows.slice(0, 3).map(row => row.kind),'
            ' files: rows.filter(row => row.kind === "file").map(row => row.title),'
            ' fileQuery: rows.length > 1 ? rows[1].value || "" : "",'
            ' question: rows.length > 0 ? rows[0].question || "" : ""}); }'))
        fake = base / "claude"
        fake.write_text(f"#!{sys.executable}\n" + FAKE_CLAUDE)
        fake.chmod(0o700)
        launchers = base / 'bin'
        launchers.mkdir()
        # A terminal, which the sign-in must not open.
        terminal = launchers / 'cybexos-apps'
        # Only its terminal is recorded: the shell also asks it for the default
        # applications (`cybexos-apps status`), which this fake declines.
        terminal.write_text(f'#!{sys.executable}\nimport json,os,sys\nfrom pathlib import Path\n'
            'if sys.argv[1:2] != ["terminal"]:\n    sys.exit(1)\n'
            'Path(os.environ["HOME"]).joinpath("terminal-argv.json").write_text(json.dumps(sys.argv[1:]))\n'
            'command=sys.argv[sys.argv.index("--")+1:]\nos.execv(command[0], command)\n')
        terminal.chmod(0o700)
        # Stand in for the local speech daemon. It emits a tentative phrase
        # while listening and a different, final transcription on stop.
        voice = self.runtime / "voxtype"
        voice.mkdir()
        (voice / "state").write_text("idle")
        recorder = launchers / "voxtype"
        recorder.write_text(f"#!{sys.executable}\n" + FAKE_VOICE)
        recorder.chmod(0o700)
        self.env = {**os.environ, "HOME": str(self.home), "XDG_RUNTIME_DIR": str(self.runtime),
                    "XDG_CONFIG_HOME": str(self.home / ".config"),
                    "XDG_DATA_HOME": str(self.home / ".local/share"),
                    "XDG_STATE_HOME": str(self.home / ".local/state"), "QT_QPA_PLATFORM": "wayland",
                    "QT_QUICK_BACKEND": "software", "WLR_BACKENDS": "headless", "WLR_RENDERER": "pixman",
                    "WLR_LIBINPUT_NO_DEVICES": "1", "CYBEXOS_ASSISTANT": "1",
                    # A fresh HOME would open the full-screen welcome guide over the panel.
                    "CYBEXOS_WELCOME": "0",
                    "CYBEXOS_CONNECTED_WIDGETS": "0", "CYBEXOS_DEVELOPER_TOOLS": "0",
                    "QML_IMPORT_PATH": os.environ.get("CYBEXOS_QML_IMPORT_PATH", ""),
                    "PATH": str(launchers) + os.pathsep + os.environ.get('PATH', '')}
        for name in ("DISPLAY", "WAYLAND_DISPLAY"):
            self.env.pop(name, None)
        # Exercise the actual approval and undo protocol without a network or
        # any changes to the host account. Share the Software fixture.
        sys.path.insert(0, str(ROOT / "tests/nixos"))
        from test_assistant_install import AUDACITY, FAKE_CYBEX, flathub_page
        flathub = base / "flathub.json"
        flathub.write_text(json.dumps({"installed": [], "task": None, "apps": {
            AUDACITY: flathub_page(AUDACITY, "Audacity", icon="")}}))
        worker = launchers / "cybex"
        worker.write_text(f"#!{sys.executable}\n" + FAKE_CYBEX)
        worker.chmod(0o700)
        # Stand in for the display driver. The shell still writes its real
        # preference and starts/stops a process in this isolated session.
        sunset = launchers / "hyprsunset"
        sunset.write_text(f"#!{sys.executable}\nimport time\ntime.sleep(120)\n")
        sunset.chmod(0o700)
        self.service_env = {"FAKE_FLATHUB": str(flathub),
                            "PYTHONPATH": str(ROOT / "desktop/assistant"), "PYTHONDONTWRITEBYTECODE": "1",
                            "CYBEXOS_ASSISTANT_CLAUDE": str(fake),
                            "CYBEXOS_ASSISTANT_CODEX": str(base / "no-codex"),
                            "CYBEXOS_ASSISTANT_STATUS": str(base / "no-status.json")}
        self.processes = []
        self.pointer = None
        self.screenshots = None

    def start(self, argv, log, extra=None):
        process = subprocess.Popen(argv, env={**self.env, **(extra or {})}, stdout=(self.base / log).open("w"),
                                   stderr=subprocess.STDOUT, start_new_session=True)
        self.processes.append(process)
        return process

    def stop(self):
        if self.pointer is not None:
            self.pointer.close()
        for process in reversed(self.processes):
            try:
                os.killpg(process.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
        for process in reversed(self.processes):
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()

    def ipc(self, *args):
        result = subprocess.run(["qs", "ipc", "-p", str(self.shell), "call", "assistant", *args],
                                env=self.env, capture_output=True, text=True, timeout=10)
        if result.returncode != 0:
            print(f"qs ipc call assistant {' '.join(args)} failed: {result.stderr.strip()}", file=sys.stderr)
        return result.stdout.strip()

    def shell_state(self):
        try:
            return json.loads(self.ipc("status") or "{}")
        except (json.JSONDecodeError, subprocess.TimeoutExpired):
            return {}

    def launcher_state(self):
        try:
            return json.loads(self.ipc("launcher") or "{}")
        except (json.JSONDecodeError, subprocess.TimeoutExpired):
            return {}

    def press(self, *args):
        """Keys through a virtual keyboard, to whichever surface holds focus."""
        subprocess.run(["wtype", "-s", "200", "-d", "12", *args, "-s", "100"], env=self.env,
                       check=True, timeout=20)

    def copy_picture(self, data):
        """`data` on the clipboard as a PNG only, as Omasnap copies a capture."""
        path = self.base / "clipboard.png"
        path.write_bytes(data)
        # wl-copy keeps its copy under TMPDIR: the session's own, as the dev
        # shell's belongs to root and this test runs as nobody there.
        copy = self.start(["sh", "-c", 'exec wl-copy --foreground --type image/png < "$1"', "sh", str(path)],
                          "wl-copy.log", {"TMPDIR": str(self.base)})
        seen = []

        def listed():
            result = subprocess.run(["wl-paste", "--list-types"], env=self.env, capture_output=True, text=True,
                                    timeout=10)
            seen[:] = [result.returncode, result.stdout, result.stderr, copy.poll()]
            return "image/png" in result.stdout.split()
        try:
            self.wait(listed, "the picture on the clipboard", timeout=10)
        except AssertionError:
            raise AssertionError(f"wl-paste --list-types (status, out, err, wl-copy's exit) {seen}; wl-copy: "
                                 f"{(self.base / 'wl-copy.log').read_text(errors='replace')!r}") from None

    def attachments(self):
        try:
            return json.loads(self.ipc("attachments") or "[]")
        except (json.JSONDecodeError, subprocess.TimeoutExpired):
            return []

    def pasted_pictures(self, count):
        """The draft's `count` pasted pictures, once each is copied, or None."""
        pictures = [item for item in self.attachments() if item.get("kind") == "image"]
        return pictures if len(pictures) == count and all(item.get("status") == "" for item in pictures) else None

    def ask_from_launcher(self, query, screenshot=None):
        """An unmatched query offers Ask Cybex first, then an explicit file search."""
        subprocess.run(["qs", "ipc", "-p", str(self.shell), "call", "launcher", "toggle"],
                       env=self.env, capture_output=True, timeout=10, check=True)
        self.wait(lambda: self.launcher_state().get("open"), "the launcher")
        self.press(query)
        row = self.wait(lambda: (s := self.launcher_state()).get("query") == query and s,
                        f"the launcher query {query!r}")
        assert row["kinds"] == ["ask", "file-search", "web"], row
        assert row["question"] == row["fileQuery"] == query.strip(), row
        if screenshot:
            self.screenshot(screenshot)
        self.press("-k", "Return")
        self.wait(lambda: self.launcher_state().get("open") is False, "the launcher to close")

    def check_launcher_files(self):
        # The real shell, with a slow search and a recorder for the app handoff.
        # Neither match should wait for fd to exit. Enter on the second query
        # must never open the previous query's result, even if it is still shown.
        fd = self.base / "bin/fd"
        gio = self.base / "bin/gio"
        fd.write_text(f"#!{sys.executable}\n" + r"""
import os, sys, time
from pathlib import Path
home = Path(os.environ["HOME"])
term = sys.argv[-2]
if term not in ("Project", "ProjectNew"):
    sys.exit(0)
if term == "ProjectNew":
    time.sleep(0.35)
doc = home / (term + " notes.txt")
doc.write_text("Weekly planning")
print(doc, end=chr(0) if "--print0" in sys.argv else chr(10), flush=True)
if term == "Project":
    folder = home / "Project files"
    folder.mkdir()
    print(str(folder) + "/", end=chr(0), flush=True)
time.sleep(30)
""")
        gio.write_text(f"#!{sys.executable}\n" + r"""
import json, os, sys
from pathlib import Path
home = Path(os.environ["HOME"])
(home / "opening").write_text(json.dumps(sys.argv[1:]))
(home / "opening").replace(home / "opened")
""")
        fd.chmod(0o700)
        gio.chmod(0o700)
        try:
            self.press("/Project")
            self.wait(lambda: self.launcher_state().get("files") == ["Project notes.txt", "Project files"],
                      "the file and folder while the search is running", timeout=10)
            self.screenshot("launcher-files.png")
            self.press("New", "-k", "Return")
            opened = self.home / "opened"
            self.wait(opened.exists, "Enter to open the current result", timeout=10)
            assert json.loads(opened.read_text()) == ["open", "--", str(self.home / "ProjectNew notes.txt")]
            self.wait(lambda: self.launcher_state().get("open") is False, "the launcher to close")
        finally:
            fd.unlink()
            gio.unlink()

    def screenshot(self, name):
        if self.screenshots is not None:
            # Wait for the surface and its layout to settle.
            time.sleep(0.8)
            subprocess.run(["grim", str(self.screenshots / name)], env=self.env, check=True, timeout=15)

    def call(self, method, params):
        with socket.socket(socket.AF_UNIX) as client:
            client.settimeout(10)
            client.connect(str(self.runtime / "cybexos/assistant.sock"))
            client.sendall((json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params})
                            + "\n").encode())
            buffer = b""
            while True:
                chunk = client.recv(65536)
                if not chunk:
                    raise AssertionError(f"the service closed the connection during {method}")
                buffer += chunk
                *lines, buffer = buffer.split(b"\n")
                for line in lines:
                    message = json.loads(line)
                    if message.get("id") == 1:
                        return message

    def turn(self):
        return self.call("hello", {"client": "overlay-test", "protocol": 1})["result"]["turn"]

    def wait(self, predicate, what, timeout=20):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            value = predicate()
            if value:
                return value
            time.sleep(0.2)
        raise AssertionError(f"timed out waiting for {what}\n{self.log()}")

    def finished(self, prompt):
        def done():
            turn = self.turn()
            return turn if turn and turn["prompt"] == prompt and turn["status"] in ("completed", "failed") else None
        return self.wait(done, f"the answer to {prompt!r}")

    def log(self):
        path = self.base / "qs.log"
        return path.read_text(errors="replace") if path.exists() else ""

    def item(self, name):
        """An item of the assistant's window by objectName: where, shown, focused."""
        try:
            return json.loads(self.ipc("item", name) or "{}")
        except (json.JSONDecodeError, subprocess.TimeoutExpired):
            return {}

    def still(self, *names):
        """Those items once the panel has arrived and stopped growing: two looks alike."""
        seen = [None]

        def same():
            now = [self.item(name) for name in names]
            alike, seen[0] = now == seen[0], now
            return now if alike and all(item.get("visible") and item.get("seen") == 1 for item in now) else None
        try:
            found = self.wait(same, f"{', '.join(names)} to stand still")
        except AssertionError as error:
            raise AssertionError(f"last seen as {seen[0]}, {self.item('assistantPanel')}\n{error}") from None
        return found[0] if len(found) == 1 else found

    def click_item(self, name):
        """A real pointer click in the middle of a shown item."""
        seen = []
        try:
            found = self.wait(lambda: (lambda i: seen.append(i) or (i if i.get("visible") else None))(
                self.item(name)), f"{name} on screen")
            found = self.still(name)
        except AssertionError as error:
            raise AssertionError(f"{name} last seen as {seen[-1:]}\n{error}") from None
        self.pointer.move(found["x"] + found["width"] / 2, found["y"] + found["height"] / 2)
        time.sleep(0.2)
        self.pointer.button(True)
        self.pointer.button(False)
        return found

    def frames(self, seconds):
        """How many frames the assistant's window draws in that long."""
        assert self.ipc("frames", "true").isdigit(), "frame counter did not start"
        time.sleep(seconds)
        return int(self.ipc("frames", "false"))


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--screenshots", type=Path,
                        help="save the Ask Cybex row and the empty notification centre here")
    options = parser.parse_args()
    # Always runs, also while another Quickshell is alive (a desktop's, or
    # another test's): this one has a home, runtime directory, session bus and
    # compositor of its own, so the two can't see each other.
    for executable in ("qs", "wtype", "wl-copy", *(("grim",) if options.screenshots else ())):
        if not shutil.which(executable):
            raise SystemExit(f"{executable} is required; use nix develop")
    # A short path: Quickshell's IPC socket lives below XDG_RUNTIME_DIR and
    # must fit Linux's 108-byte sockaddr_un path, which a long TMPDIR (a Nix
    # shell's, a builder's) does not leave room for.
    with tempfile.TemporaryDirectory(prefix="cxa-", dir="/tmp") as temporary:
        session = Session(Path(temporary))
        try:
            if options.screenshots:
                import shell_fonts
                options.screenshots.mkdir(parents=True, exist_ok=True)
                session.screenshots = options.screenshots
                session.env.update(shell_fonts.fontconfig(session.base))
                del session.env["QT_QUICK_BACKEND"]
                session.env.update(opengl())
            (session.base / "sway.conf").write_text("output HEADLESS-1 mode 1440x900\nseat seat0 fallback true\n")
            sway = session.base / "sway"
            # The unwrapped sway, as in the other tests: without a session bus
            # Nixpkgs' wrapper starts one with dbus-run-session, whose default
            # configuration in /etc a CI runner may not have.
            shutil.copyfile(os.environ.get("CYBEXOS_SWAY_BINARY") or shutil.which("sway"), sway)
            sway.chmod(0o700)
            session.start([str(sway), "-c", str(session.base / "sway.conf")], "sway.log")
            try:
                sockets = session.wait(lambda: [p for p in session.runtime.glob("wayland-*") if p.is_socket()],
                                       "the compositor", timeout=10)
            except AssertionError as error:
                raise AssertionError(f"{error}\n{(session.base / 'sway.log').read_text(errors='replace')}") from None
            session.env["WAYLAND_DISPLAY"] = sockets[0].name
            session.pointer = VirtualPointer(session.env, 1440, 900)
            service = session.start([sys.executable, "-B", "-m", "cybexos_assistant", "serve"], "service.log",
                                    session.service_env)
            session.start([*DBUS, "qs", "--no-color", "-p", str(session.shell)], "qs.log")

            state = session.wait(lambda: session.shell_state().get("connected") and session.shell_state(),
                                 "the shell to connect to the service", timeout=45)
            assert not state["shown"] and state["screen"] == "HEADLESS-1", state

            # A fresh account sees onboarding before a model process is used.
            assert state['setupRequired'] and not state['agentReady'], state
            session.ipc('ask', 'Keep this first question')
            session.wait(lambda: session.shell_state().get('composing') and session.shell_state().get('hasDraft'),
                         'sign-in onboarding with the saved question')
            assert session.shell_state()["composing"] and not session.shell_state()["listening"]
            assert session.turn() is None
            session.wait(lambda: not session.shell_state().get('authChecking'), 'the initial sign-in check')

            # The launcher offers a query nothing matches to the assistant. Signed out,
            # it waits in the box behind the sign-in prompt, as a typed one
            # does; the closed panel comes back for it.
            session.ipc('hide')
            session.wait(lambda: session.shell_state().get('shown') is False, 'the panel to hide')
            session.ask_from_launcher('connect my printer', 'launcher-ask-cybex.png')
            session.wait(lambda: (lambda s: s.get('shown') and s.get('composing'))(session.shell_state()),
                         'the box with the launcher\'s question')
            assert session.ipc('draft') == 'connect my printer', session.ipc('draft')
            assert session.turn() is None, 'a signed-out question never reaches a model'
            # Prefixes and whitespace are not questions.
            subprocess.run(["qs", "ipc", "-p", str(session.shell), "call", "launcher", "toggle"],
                           env=session.env, capture_output=True, timeout=10, check=True)
            session.wait(lambda: session.launcher_state().get('open'), 'the launcher again')
            for typed in ('   ', ':zzqxv', '=', '/', '!zzqxv'):
                session.press(typed)
                state = session.wait(lambda: (lambda s: s if s.get('query') == typed else None)(
                    session.launcher_state()), f'the query {typed!r}')
                assert 'ask' not in state['kinds'], state
                session.press('-k', 'Escape')
                session.wait(lambda: session.launcher_state().get('query') == '', 'the cleared query')
            session.press('-k', 'Escape')
            session.wait(lambda: session.launcher_state().get('open') is False, 'the launcher to close')

            subprocess.run(["qs", "ipc", "-p", str(session.shell), "call", "launcher", "toggle"],
                           env=session.env, capture_output=True, timeout=10, check=True)
            session.wait(lambda: session.launcher_state().get('open'), 'the file launcher')
            session.check_launcher_files()

            session.ipc('signIn', 'claude')
            session.wait(lambda: session.shell_state().get('agentReady') and session.shell_state().get('hasDraft'),
                         'automatic sign-in detection with the saved question')
            argv = json.loads((session.home / 'login-argv.json').read_text())
            assert argv == [str(session.base / 'claude'), 'auth', 'login'], argv
            opened = session.home / 'terminal-argv.json'
            assert not opened.exists(), f'the sign-in opened a terminal: {opened.read_text()}'

            # The panel takes only its own rectangle. No idle layer on login,
            # no widget left behind when the user dismisses it.
            session.ipc("close")
            session.ipc("clearDraft")
            session.ipc("compose")
            # mapToItem includes the opening scale animation. Wait for the
            # panel to reach its final position before checking its bounds.
            def centered_panel():
                panel = session.item("assistantPanel")
                if panel.get("visible") and panel["height"] > 0 and abs(panel["x"] + panel["width"] / 2 - 720) <= 1:
                    return panel
                return None

            panel = session.wait(centered_panel, "the panel centered on the screen")
            assert 800 <= panel["y"] + panel["height"] < 900, panel
            session.ipc("toast", "Backup finished")
            session.wait(lambda: session.ipc("toasts") == "1", "the toast")
            session.wait(lambda: session.item("assistantIdea_4").get("visible"), "the notification to ask about")
            session.click_item("assistantField")
            assert session.ipc("toasts") == "1", "the click reached the toast"
            session.ipc("clearNotifications")
            session.wait(lambda: session.ipc("toasts") == "0", "the toast cleared")
            # The notification was offered as something to ask about; without
            # it the panel is as it was.
            ready, panel = session.still("assistantOrb", "assistantPanel")
            assert ready["visible"] and ready["width"] == ready["height"] > 0 and ready["mood"] == "ready", ready
            assert abs(ready["x"] - panel["x"]) < 40 and abs(ready["y"] - panel["y"]) < 40, (ready, panel)
            session.screenshot("assistant-typing.png")
            session.ipc("record")
            session.wait(lambda: session.ipc("preview") == "I need an app to edit my podcast.", "live voice preview")
            # The one orb travels to the middle of the panel and grows there.
            orb = session.wait(lambda: (lambda o: o if o["mood"] == "listening" and o["width"] > ready["width"] * 3
                                        and abs(o["x"] + o["width"] / 2 - 720) <= 1 else None)(
                session.item("assistantOrb")), "the orb in the middle")
            assert orb["visible"] and orb["width"] == orb["height"], orb
            assert not session.ipc("draft") and not session.turn(), "partial words were committed"
            session.screenshot("assistant-listening.png")
            session.ipc("setting", "themeMode", '"light"')
            session.screenshot("assistant-listening-light.png")
            voice_path = Path((session.runtime / "voxtype/target").read_text())
            Path(str(voice_path) + ".live").write_text("I have a long question. " * 12 + "Here is the end.")
            session.wait(lambda: session.ipc("preview").endswith("Here is the end."), "long preview")
            viewport, text = session.still("assistantPreviewViewport", "assistantPreview")
            assert text["height"] > viewport["height"] and abs(
                text["y"] + text["height"] - viewport["y"] - viewport["height"]) < 2, (viewport, text)
            session.screenshot("assistant-long-voice.png")
            session.ipc("setting", "themeMode", '"dark"')
            session.ipc("stopVoice")
            session.wait(lambda: session.ipc("draft") == "Edit my podcast.", "the final words for review")
            assert not session.ipc("preview")
            session.wait(lambda: (lambda o: o["mood"] == "ready" and abs(o["width"] - ready["width"]) < 1)(
                session.item("assistantOrb")), "the orb back in its place")
            assert not session.turn(), "reviewing text must not submit it"
            session.ipc("clearDraft")
            session.ipc("record")
            session.wait(lambda: session.ipc("preview"), "another recording")
            voice = session.runtime / "voxtype"
            cancelled = Path((voice / "target").read_text())
            session.press("-k", "Escape")
            session.wait(lambda: not session.shell_state().get("listening"), "cancel recording")
            session.wait(lambda: (voice / "state").read_text() == "idle", "microphone idle")
            session.wait(lambda: not Path(str(cancelled) + ".live").exists(), "cancelled preview deleted")
            session.ipc("briefVoice")
            cancelled.write_text("Late, cancelled words.")
            session.wait(lambda: session.ipc("draft") == "Edit my podcast.", "early release after cancellation")
            assert (voice / "target").read_text() != str(cancelled)
            session.ipc("clearDraft")
            assert not session.ipc("preview") and not session.ipc("draft") and not session.turn()
            session.ipc("hide")
            session.wait(lambda: not session.shell_state().get("shown"), "assistant dismissed")
            session.wait(lambda: not session.item("assistantPanel").get("visible"), "the panel gone")

            # The shell's own desktop tools: values are checked as Settings
            # checks them, and the assistant's own settings are refused.
            set_clock = json.loads(session.ipc('tool', 'settings_set', json.dumps({'key': 'clock24', 'value': False})))
            assert set_clock['ok'] and set_clock['result']['after'] is False, set_clock
            # Settings' own name and place, for the answer to use.
            assert (set_clock['result']['label'], set_clock['result']['page']) == ('Clock', 'Region & language'), set_clock
            session.wait(lambda: json.loads(session.preferences.read_text()).get('clock24') is False,
                         'the preference written')
            refused = json.loads(session.ipc('tool', 'settings_set', json.dumps(
                {'key': 'assistantApprovalPolicy', 'value': 'always'})))
            assert not refused['ok'], refused
            wrong = json.loads(session.ipc('tool', 'settings_set', json.dumps({'key': 'clock24', 'value': 'soon'})))
            assert not wrong['ok'] and 'does not accept' in wrong['error'], wrong
            found = json.loads(session.ipc('tool', 'settings_search', json.dumps({'query': 'clock'})))
            assert any(row['key'] == 'clock24' for row in found['result']['results']), found

            # Signed in, the launcher's question is asked straight away, with
            # nothing of the screen.
            session.ask_from_launcher('connect my printer')
            asked = session.finished('connect my printer')
            assert asked['status'] == 'completed' and asked['text'] == 'I can help with Cybex OS.', asked
            assert asked['screenshot'] is False, asked
            session.wait(lambda: session.shell_state().get('turn') == 'completed', "the launcher question's reply")
            assert session.ipc('draft') == '', session.ipc('draft')

            # A preference edit is allowed without a card and comes back with Undo.
            session.ipc("ask", "Make the menubar transparent")
            turn = session.finished("Make the menubar transparent")
            # The answer names the setting as the change row does.
            assert turn["status"] == "completed" and turn["text"].startswith("Glass effect"), turn
            assert turn["undo"] == ["~/.config/cybexos/shell.json"], turn
            [change] = turn["changes"]
            assert (change["kind"], change["key"], change["hadBefore"], change["after"], change["undoable"]) == \
                ("setting", "glassEnabled", False, True, True), change
            # The fake reports the Read it did before asking to edit.
            assert turn["steps"] == [{"label": "Read a file", "detail": "shell.json", "tool": False}], turn["steps"]
            assert json.loads(session.preferences.read_text())["glassEnabled"] is True
            session.wait(lambda: session.shell_state().get("turn") == "completed", "the shell's reply")
            # The reply with what changed, in the dark and the light.
            session.screenshot("assistant-changes.png")
            session.ipc('setting', 'themeMode', '"light"')
            session.screenshot("assistant-changes-light.png")
            session.ipc('setting', 'themeMode', '"dark"')
            undone = session.call("turn.undo", {"id": turn["id"]})["result"]
            assert undone == {"restored": ["~/.config/cybexos/shell.json"], "skipped": []}, undone
            assert "glassEnabled" not in json.loads(session.preferences.read_text())

            # Answered from the reply's own field: a click gives it the
            # keyboard, Enter continues the same conversation, and the
            # composer never opens.
            session.click_item("assistantField")
            session.wait(lambda: session.item("assistantField").get("focus"), "the reply field's keyboard")
            session.press("And what about the clock")
            session.press("-k", "Return")
            followed = session.finished("And what about the clock")
            assert followed["conversation"] == turn["conversation"], (followed, turn)
            assert not session.shell_state().get("composing"), session.shell_state()
            session.wait(lambda: session.shell_state().get("turn") == "completed", "the reply to the reply")
            # The logo in the field opens the picker; Esc closes it first and
            # leaves the reply open. The effort chosen there reaches Claude
            # Code with the next answer, in the same conversation.
            session.click_item("assistantModelButton")
            session.wait(lambda: session.item("assistantModelPicker").get("visible"), "the model picker")
            session.screenshot("assistant-picker.png")
            session.ipc('setting', 'themeMode', '"light"')
            session.screenshot("assistant-picker-light.png")
            session.ipc('setting', 'themeMode', '"dark"')
            session.click_item("assistantEffort_high")
            session.click_item("assistantField")
            session.wait(lambda: session.item("assistantField").get("focus"), "the reply field's keyboard again")
            session.press("-k", "Escape")
            session.wait(lambda: not session.item("assistantModelPicker").get("visible"), "the picker to close")
            assert session.shell_state().get("turn") == "completed", session.shell_state()
            session.press("Think it over")
            session.press("-k", "Return")
            harder = session.finished("Think it over")
            assert harder["conversation"] == turn["conversation"], (harder, turn)
            argv = [json.loads(line) for line in (session.base / "claude-argv.jsonl").read_text().splitlines()][-1]
            assert "--effort" in argv and argv[argv.index("--effort") + 1] == "high", argv
            session.wait(lambda: session.shell_state().get("turn") == "completed", "the answer with more effort")

            # A picture on the clipboard (a capture Omasnap copied) pastes
            # into the reply's field as a chip with each paste key: Ctrl+V,
            # and Shift+Insert, which Super+V sends (desktop/hypr/bindings.lua).
            # The words typed stay as they are, and both pictures go to the
            # agent as PNG images with the question, in the same conversation.
            picture = tiny_png()
            session.copy_picture(picture)
            session.click_item("assistantField")
            session.wait(lambda: session.item("assistantField").get("focus"), "the reply field's keyboard for a paste")
            session.press("What is in this picture")
            for count, keys in enumerate((("-M", "ctrl", "v", "-m", "ctrl"),
                                          ("-M", "shift", "-k", "Insert", "-m", "shift")), 1):
                session.press(*keys)
                pasted = session.wait(lambda: session.pasted_pictures(count),
                                      f"the picture pasted with {' '.join(keys)} into the reply's field")
            assert session.ipc("draft") == "What is in this picture", session.ipc("draft")
            assert {item["label"] for item in pasted} == {"Pasted image"}, pasted
            assert len({item["path"] for item in pasted}) == 2, pasted
            assert all(Path(item["path"]).read_bytes() == picture for item in pasted), pasted
            session.screenshot("assistant-pasted-pictures.png")
            session.press("-k", "Return")
            seen = session.finished("What is in this picture")
            assert seen["conversation"] == turn["conversation"] and seen["text"] == "Pictures: 2.", seen
            sent = json.loads((session.base / "claude-images.jsonl").read_text().splitlines()[-1])
            assert sent == [["image/png", base64.b64encode(picture).decode()]] * 2, sent
            session.wait(lambda: session.shell_state().get("turn") == "completed", "the answer about the pictures")
            assert session.attachments() == [], session.attachments()
            # A new question's field takes one the same way.
            session.ipc("compose")
            session.wait(lambda: (lambda s: s.get("composing") and s.get("continuing") == "")(session.shell_state()),
                         "a new question for a paste")
            session.wait(lambda: session.item("assistantField").get("focus"), "the new question's keyboard")
            session.press("-M", "shift", "-k", "Insert", "-m", "shift")
            [pasted] = session.wait(lambda: session.pasted_pictures(1), "the picture pasted into a new question")
            assert Path(pasted["path"]).read_bytes() == picture, pasted
            session.press("Describe this picture")
            session.press("-k", "Return")
            described = session.finished("Describe this picture")
            assert described["text"] == "Pictures: 1." and described["conversation"] != turn["conversation"], described
            sent = json.loads((session.base / "claude-images.jsonl").read_text().splitlines()[-1])
            assert sent == [["image/png", base64.b64encode(picture).decode()]], sent
            session.wait(lambda: session.shell_state().get("turn") == "completed", "the answer about the new picture")

            # A long answer scrolls inside the box, with More to say so.
            session.ipc("ask", "Check for missing drivers")
            checked = session.finished("Check for missing drivers")
            assert checked["status"] == "completed" and checked["text"].startswith("Good news"), checked
            session.wait(lambda: session.shell_state().get("turn") == "completed", "the long answer")
            session.wait(lambda: session.item("assistantMore").get("visible"), "More under the long answer")
            session.screenshot("assistant-long-reply.png")
            session.ipc('setting', 'themeMode', '"light"')
            session.screenshot("assistant-long-reply-light.png")
            session.ipc('setting', 'themeMode', '"dark"')

            # Ordinary commands proceed with the fresh-install default.
            session.ipc("ask", "Clean up these downloads")
            allowed = session.finished("Clean up these downloads")
            assert allowed["status"] == "completed" and allowed["text"] == "Removed it.", allowed
            assert allowed["approvals"] == [], allowed
            # Native progress follows the service's reported step.
            session.ipc("ask", "Show me your steps")
            kinds = ("read", "search", "write", "run", "install")
            for number, kind in enumerate(kinds, 1):
                session.wait(lambda: (session.turn() or {}).get("stepKind") == kind, f"step {kind}")
                assert session.item("assistantWorking").get("visible")
                if number == 1:
                    started = session.call("turn.start", {"text": "Look alongside for a moment",
                                                          "agent": "claude"})["result"]
                    assert started["turn"]["lane"] == "side", started
                    session.wait(lambda: session.shell_state().get("side") == "running", "side question")
                    assert session.turn()["stepKind"] == "read"
                    waiting = session.call("turn.start", {"text": "Then tell me the time", "agent": "claude"})
                    assert waiting["result"].get("queued"), waiting
                    session.wait(lambda: session.shell_state().get("queued"), "the question Up next")
                    (session.base / "go-side").touch()
                    session.wait(lambda: (lambda s: s.get("side") == "completed" and s.get("queued"))(
                        session.shell_state()), "the side answer, with a question still Up next")
                    assert session.call("queue.remove", {})["result"] == {"ok": True}
                    session.wait(lambda: not session.shell_state().get("queued"), "the queue cleared")
                (session.base / f"go-{number}").touch()
            session.finished("Show me your steps")
            for number in range(1, len(kinds) + 1):
                (session.base / f"go-{number}").unlink()

            # A refused command is reported as such, with no change.
            session.ipc("ask", "Reboot the computer for me")
            refused = session.finished("Reboot the computer for me")
            assert refused["refused"] is True and refused["status"] == "completed", refused
            session.ipc("ask", "Show me your steps again")
            session.wait(lambda: (session.turn() or {}).get("stepKind") == "read", "an active step")
            session.wait(lambda: session.item("assistantWorking").get("visible"), "progress in the panel")
            assert session.item("assistantOrb")["mood"] == "thinking"
            session.screenshot("assistant-thinking.png")
            session.ipc("setting", "reducedMotion", "true")
            time.sleep(0.6)
            drawn = session.frames(1)
            assert drawn <= 2, f"only elapsed time should update in reduced motion, drew {drawn} frames"
            session.ipc("setting", "reducedMotion", "false")
            session.click_item("assistantMinimise")
            session.wait(lambda: not session.shell_state().get("shown"), "minimised to the clock")
            session.wait(lambda: not session.item("assistantPanel").get("visible"), "the panel in the clock")
            assert session.shell_state()["busy"]
            assert session.frames(1) == 0, "a minimised panel drew a frame"
            session.ipc("work")
            session.wait(lambda: session.item("assistantWorking").get("visible"), "returned from the clock")
            session.ipc("work")
            session.wait(lambda: not session.shell_state().get("shown"), "minimised again")
            for number in range(1, len(kinds) + 1):
                (session.base / f"go-{number}").touch()
            session.finished("Show me your steps again")
            session.wait(lambda: session.shell_state().get("unread"), "reply held in clock")
            assert not session.shell_state()["shown"]
            session.ipc("work")
            session.wait(lambda: session.item("assistantReply").get("visible"), "read reply from clock")
            assert session.item("assistantOrb")["mood"] == "ready"
            assert not session.shell_state()["unread"]
            session.wait(lambda: session.item("assistantField").get("focus"), "keyboard on restored reply")
            session.press("-k", "Escape")
            session.wait(lambda: not session.shell_state().get("shown"), "Esc closes restored reply")

            # Ask first takes effect on the next question without a service restart.
            preferences = json.loads(session.preferences.read_text())
            preferences["assistantApprovalPolicy"] = "ask"
            session.preferences.write_text(json.dumps(preferences) + "\n")
            session.ipc("ask", "Clean up my old downloads")
            waiting = session.wait(lambda: (lambda t: t if t and t["approvals"] else None)(session.turn()),
                                   "the command card")
            card = waiting["approvals"][0]
            assert waiting["status"] == "waiting" and card["kind"] == "command", waiting
            assert card["command"] == "rm -rf ~/Downloads/old-isos", card
            session.wait(lambda: session.shell_state().get("turn") == "waiting", "the shell to show the card")
            session.wait(lambda: session.item("assistantWorking").get("visible"), "the pending decision")
            assert session.item("assistantOrb")["mood"] == "waiting"
            session.screenshot("assistant-approval.png")
            assert session.call("approval.respond", {"id": card["id"], "decision": "deny"})["result"] == {"ok": True}
            denied = session.finished("Clean up my old downloads")
            assert denied["text"] == "Okay, I left it alone.", denied

            # A widget lands disabled, and the reply offers it.
            session.ipc("ask", "Create a CPU temperature widget")
            made = session.finished("Create a CPU temperature widget")
            assert made["plugins"] == [{"id": "personal.cputemp", "name": "CPU temperature"}], made
            session.wait(lambda: session.item("assistantAddWidget").get("visible"), "Add to bar")
            session.screenshot("assistant-widget.png")
            plugins = [sys.executable, "-B", str(session.shell / "scripts/user-plugins.py")]
            subprocess.run([*plugins, "enable", "personal.cputemp"], env=session.env, check=True, timeout=20)
            session.wait(lambda: session.item("assistantWidgetOnBar").get("visible"), "widget on bar")
            assert not session.item("assistantAddWidget").get("visible")
            subprocess.run([*plugins, "disable", "personal.cputemp"], env=session.env, check=True, timeout=20)
            session.wait(lambda: session.item("assistantAddWidget").get("visible"), "Add to bar again")

            # Hiding takes the panel away and reports it; the service keeps the conversation.
            session.ipc("hide")
            session.wait(lambda: session.shell_state().get("shown") is False, "the panel to hide")
            hello = session.call("hello", {"client": "overlay-test", "protocol": 1})["result"]
            assert hello["turn"]["resumable"] is True, hello
            rows = hello["conversations"]
            # Every question so far was asked in a box of its own, or
            # alongside: each is a conversation, newest first. The one
            # removed from Up next never started.
            assert [row["title"] for row in rows] == [
                "Create a CPU temperature widget", "Clean up my old downloads", "Show me your steps again",
                "Reboot the computer for me", "Show me your steps", "Look alongside for a moment",
                "Clean up these downloads", "Check for missing drivers", "Describe this picture",
                "Make the menubar transparent", "connect my printer"], rows

            # The panel returns to a new conversation with recent history.
            # `qs ipc call assistant show` lists the target instead of calling it.
            session.ipc("toggle")
            session.wait(lambda: session.shell_state().get("shown"), "the panel to come back")
            session.wait(lambda: session.shell_state().get("conversations") == len(rows), "the shell's list")
            session.wait(lambda: (lambda s: s.get("composing") and s.get("continuing") == ""
                                  and not s.get("historyOpen"))(session.shell_state()), "a new conversation")
            session.screenshot("assistant-new-conversation.png")
            # The composer's field has the same logo and picker.
            session.click_item("assistantModelButton")
            session.wait(lambda: session.item("assistantModelPicker").get("visible"), "the composer's picker")
            session.screenshot("assistant-composer-picker.png")
            session.ipc('setting', 'themeMode', '"light"')
            session.screenshot("assistant-composer-picker-light.png")
            session.ipc('setting', 'themeMode', '"dark"')
            # A saved model the list does not have (a vendor renamed it) is
            # kept and offered as itself, ticked, instead of turning into
            # the default.
            session.ipc('setting', 'assistantClaudeModel', '"claude-x"')
            session.wait(lambda: session.item("assistantModel_claude-x").get("visible"), "the saved model in the picker")
            session.screenshot("assistant-composer-picker-unknown-model.png")
            session.ipc('setting', 'assistantClaudeModel', '"default"')
            session.wait(lambda: not session.item("assistantModel_claude-x").get("visible"), "the list without it")
            session.press("-k", "Escape")
            session.wait(lambda: not session.item("assistantModelPicker").get("visible"), "the composer's picker to close")
            assert session.shell_state().get("composing"), "Esc closed the picker, not the box"
            session.ipc("history")
            session.wait(lambda: session.shell_state().get("historyOpen"), "History")
            session.screenshot("assistant-history.png")
            # A conversation opened from History is shown and continued.
            older = next(row for row in rows if row["title"] == "Clean up these downloads")
            session.ipc("open", older["id"])
            session.wait(lambda: (lambda s: s.get("composing") and s.get("continuing") == older["id"]
                                  and not s.get("historyOpen"))(session.shell_state()), "the opened conversation")
            session.screenshot("assistant-conversation.png")
            session.press("Tell me more")
            session.press("-k", "Return")
            more = session.finished("Tell me more")
            assert more["conversation"] == older["id"] and more["resumable"], more
            opened = session.call("conversation.open", {"id": older["id"]})["result"]["conversation"]
            assert [turn["prompt"] for turn in opened["turns"]] == ["Clean up these downloads", "Tell me more"], opened
            # Claude Code resumed that conversation's own session.
            stored = json.loads((session.home / ".local/state/cybexos/assistant/conversations"
                                 / (older["id"] + ".json")).read_text())
            argv = [json.loads(line) for line in (session.base / "claude-argv.jsonl").read_text().splitlines()][-1]
            assert "--resume" in argv and argv[argv.index("--resume") + 1] == stored["session"], (argv, stored)
            session.wait(lambda: session.shell_state().get("turn") == "completed", "the continued answer")
            # A refused answer, asked from the reply's field: the reply's red
            # block and its picker, then the conversation with it as the
            # latest answer and the picker under its answers.
            session.click_item("assistantField")
            session.wait(lambda: session.item("assistantField").get("focus"), "the reply field's keyboard")
            session.press("What's new in 1.0.35?")
            session.press("-k", "Return")
            refused = session.finished("What's new in 1.0.35?")
            assert refused["status"] == "failed" and refused["conversation"] == older["id"], refused
            assert refused["error"].startswith("You've hit your weekly limit"), refused
            session.wait(lambda: session.shell_state().get("turn") == "failed", "the refused answer")
            session.screenshot("assistant-reply-failed.png")
            session.click_item("assistantModelButton")
            session.wait(lambda: session.item("assistantModelPicker").get("visible"), "the reply's picker")
            session.screenshot("assistant-reply-picker.png")
            session.ipc('setting', 'themeMode', '"light"')
            session.screenshot("assistant-reply-picker-light.png")
            session.ipc('setting', 'themeMode', '"dark"')
            session.click_item("assistantModelButton")
            session.wait(lambda: not session.item("assistantModelPicker").get("visible"), "the reply's picker to close")
            session.ipc("open", older["id"])
            session.wait(lambda: (lambda s: s.get("composing") and s.get("continuing") == older["id"]
                                  and not s.get("historyOpen"))(session.shell_state()), "the conversation again")
            session.wait(lambda: session.item("assistantCopyAnswer").get("visible") is not True,
                         "no Copy under a refused latest answer")
            session.screenshot("assistant-conversation-failed.png")
            session.ipc('setting', 'themeMode', '"light"')
            session.screenshot("assistant-conversation-failed-light.png")
            session.ipc('setting', 'themeMode', '"dark"')
            session.click_item("assistantModelButton")
            session.wait(lambda: session.item("assistantModelPicker").get("visible"), "the conversation's picker")
            session.screenshot("assistant-conversation-picker.png")
            session.ipc('setting', 'themeMode', '"light"')
            session.screenshot("assistant-conversation-picker-light.png")
            session.ipc('setting', 'themeMode', '"dark"')
            session.press("-k", "Escape")
            session.wait(lambda: not session.item("assistantModelPicker").get("visible"), "the picker to close")
            # Answered once more, so the conversation no longer waits on the
            # person and a click on the assistant below starts a new one.
            session.press("Thanks")
            session.press("-k", "Return")
            assert session.finished("Thanks")["status"] == "completed"
            session.wait(lambda: session.shell_state().get("turn") == "completed", "the thanks answered")
            session.ipc("close")
            session.ipc("toggle")
            session.wait(lambda: (lambda s: s.get("composing") and s.get("continuing") == "")(session.shell_state()),
                         "a new conversation after the last one")
            session.pointer.move(20, 880)
            session.press("-k", "Escape")
            session.wait(lambda: not session.shell_state().get("composing"), "the box to close")
            # Deleting and clearing, here over the service socket as the
            # History buttons do; the shell follows.
            assert session.call("conversation.delete", {"id": rows[0]["id"]})["result"] == {"ok": True}
            session.wait(lambda: session.shell_state().get("conversations") == len(rows) - 1, "one fewer")
            assert session.call("conversation.restore", {"id": rows[0]["id"]})["result"]["conversation"]["id"] == rows[0]["id"]
            session.wait(lambda: session.shell_state().get("conversations") == len(rows), "the restored one")
            assert session.call("conversation.clear", {})["result"] == {"ok": True}
            session.wait(lambda: (lambda s: s.get("conversations") == 0 and s.get("turn") == "")(session.shell_state()),
                         "the cleared history")
            assert not list((session.home / ".local/state/cybexos/assistant/conversations").glob("c-*.json"))
            session.ipc("history")
            session.wait(lambda: session.shell_state().get("historyOpen"), "the empty History")
            session.screenshot("assistant-history-empty.png")
            session.ipc("hide")
            session.wait(lambda: session.shell_state().get("shown") is False, "the panel to hide again")

            # Empty notifications, including Do Not Disturb.
            assert json.loads(session.ipc("notifications")) == {"count": 0, "dnd": False}
            subprocess.run(["qs", "ipc", "-p", str(session.shell), "call", "popouts", "open", "notifications"],
                           env=session.env, capture_output=True, timeout=10, check=True)
            time.sleep(0.4)
            session.screenshot("notifications-empty.png")
            session.ipc("dnd", "true")
            assert json.loads(session.ipc("notifications")) == {"count": 0, "dnd": True}
            session.screenshot("notifications-empty-dnd.png")
            session.ipc("dnd", "false")
            subprocess.run(["qs", "ipc", "-p", str(session.shell), "call", "popouts", "close"],
                           env=session.env, capture_output=True, timeout=10, check=True)

            session.ipc("ask", "How do I make the screen warmer?")
            session.wait(lambda: session.shell_state().get("busy"), "the settings question")
            suggestion = session.call("desktop.call", {"tool": "settings_suggest", "arguments": {"row": "nightLight"}})
            assert not suggestion["result"]["isError"], suggestion
            (session.base / "setting-done").touch()
            session.wait(lambda: session.item("assistantShowSetting").get("visible"), "a suggested setting")
            assert session.item("assistantNightLight")["visible"]
            session.screenshot("assistant-os-help.png")
            session.click_item("assistantNightLight")
            session.wait(lambda: session.item("assistantNightResult").get("visible"), "Night light result")
            session.screenshot("assistant-night-light.png")
            # The answer shows at once; the shell saves a moment after a change.
            session.wait(lambda: json.loads(session.preferences.read_text()).get("nightLight") is True,
                         "Night light to be saved")
            session.click_item("assistantNightLight")
            session.wait(lambda: not json.loads(session.preferences.read_text()).get("nightLight"), "Undo Night light")
            session.ipc("hide")

            # Run the same desktop call as an agent. The worker must receive
            # no install command until the person clicks the named action.
            from concurrent.futures import ThreadPoolExecutor
            session.ipc("ask", "What can I use to edit my podcast?")
            session.wait(lambda: session.shell_state().get("busy"), "the podcast question")
            with ThreadPoolExecutor(max_workers=1) as pool:
                call = pool.submit(session.call, "desktop.call", {"lane": "main", "tool": "flatpak_install",
                    "arguments": {"id": "org.audacityteam.Audacity", "reason": "Trim pauses, mix in music and export an MP3."}})
                session.wait(lambda: session.item("assistantInstallApprove").get("visible"), "install review")
                for name in ("Reason", "Source", "Name", "Details"):
                    assert session.item("assistantInstall" + name)["visible"], name
                session.screenshot("assistant-review.png")
                session.click_item("assistantClose")
                session.wait(lambda: not session.shell_state()["shown"], "parked review")
                session.ipc("work")
                session.wait(lambda: session.item("assistantCalm").get("focus"), "safe focus on review")
                session.press("-k", "Return")
                worker = session.base / "flathub.json"
                state = json.loads(worker.read_text())
                assert not state["task"], "Return must not approve an install"
                from test_assistant_install import UNREACHABLE
                worker.write_text(json.dumps(dict(state, fail=UNREACHABLE)))
                session.click_item("assistantInstallApprove")
                session.wait(lambda: session.item("assistantInstallMeter").get("visible"), "install progress")
                session.screenshot("assistant-installing.png")
                session.click_item("assistantField")
                session.wait(lambda: session.item("assistantField").get("focus"), "focus on another question")
                session.press("x")
                assert session.ipc("asideDraft") == "x"
                session.press("-k", "BackSpace")
                assert session.ipc("asideDraft") == ""
                # wtype disconnects its virtual keyboard on exit. Sway can
                # deactivate the window, so check focus inside its scope.
                field = session.item("assistantField")
                assert field["visible"] and field["localFocus"], field
                session.screenshot("assistant-install-aside.png")
                result = call.result(timeout=10)
                assert result["result"]["isError"] and UNREACHABLE in result["result"]["text"], result
            (session.base / "app-done").touch()
            session.wait(lambda: session.item("assistantReply").get("visible")
                         and session.item("assistantInstallRetry").get("visible"), "install failed")
            assert session.item("assistantAnswerBody")["visible"]
            session.screenshot("assistant-install-failed.png")
            session.click_item("assistantInstallRetry")
            session.wait(lambda: session.shell_state()["busy"], "retry in progress")
            session.wait(lambda: session.item("assistantCalm").get("focus"), "retry takes focus")
            session.press("-k", "Escape")
            session.wait(lambda: not session.shell_state()["shown"] and session.shell_state()["busy"], "parked retry")
            session.wait(lambda: session.shell_state()["unread"], "retry completion reaches clock")
            session.ipc("work")
            session.wait(lambda: session.item("assistantReply").get("visible")
                         and session.item("assistantInstallOpen").get("visible"), "installed app")
            assert not session.item("assistantAnswerBody").get("visible"), "retry kept the old error"
            session.screenshot("assistant-installed.png")
            worker.write_text(json.dumps(dict(json.loads(worker.read_text()), fail="Could not remove the app.")))
            session.click_item("assistantInstallUndo")
            session.wait(lambda: session.item("assistantInstallError").get("visible"), "failed Undo")
            session.screenshot("assistant-undo-failed.png")
            session.click_item("assistantInstallUndo")
            session.wait(lambda: (session.turn()["installs"][0]["state"] == "undone"), "undo app install")
            assert not json.loads(worker.read_text())["installed"]
            session.ipc("hide")

            # Disconnect with main, side and queued work.
            session.ipc("toggle")
            session.wait(lambda: session.shell_state().get("shown"), "the panel back once more")
            (session.base / "go-side").unlink()
            session.ipc("ask", "Look alongside, first")
            session.wait(lambda: session.shell_state().get("busy"), "the question at work")
            for text in ("Look alongside for a moment", "Then tell me the time"):
                session.call("turn.start", {"text": text, "agent": "claude"})
            session.wait(lambda: (lambda s: s.get("side") == "running" and s.get("queued"))(
                session.shell_state()), "the side question and the pending question")
            os.killpg(service.pid, signal.SIGKILL)
            asleep = session.wait(lambda: (lambda s: s if s.get("connected") is False else None)(
                session.shell_state()), "the shell to notice the stopped service")
            assert not asleep["busy"] and not asleep["shown"], asleep
            # Its last word is kept for when it is back.
            assert (asleep["turn"], asleep["side"], asleep["queued"]) == ("running", "running", True), asleep
            time.sleep(0.5)
            drawn = session.frames(2)
            assert drawn == 0, f"asleep without the service, the assistant's window drew {drawn} frames in 2 s"

            output = session.log()
            errors = [line for line in output.splitlines() if QML_ERRORS.search(line)]
            assert not errors, "\n".join(errors)
            print("Ask Cybex panel, speech preview, minimise, approvals, undo and history passed")
        finally:
            session.stop()


if __name__ == "__main__":
    if os.geteuid() == 0:
        # setpriv, not runuser: a bare container (fast-test's on The Beast) has no PAM, which runuser needs.
        raise SystemExit(subprocess.call(["setpriv", "--reuid=nobody", "--regid=nobody", "--clear-groups", "--",
                                          sys.executable, __file__, *sys.argv[1:]]))
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    main()
