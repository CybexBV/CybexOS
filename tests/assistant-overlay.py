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

The launcher's Ask Whiz row is typed into with wtype: a query nothing matches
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
    """Waits for the test to say go, so it can see what Whiz shows meanwhile."""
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
    if "transparent" in text:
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
    elif "poses" in text:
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
        reply("That is how I look at work.")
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
# assistant's window swaps, which is every time Whiz or his box is drawn.
FRAME_COUNTER = '''
    property int testFrames: 0
    property bool testCounting: false
    Connections {
        target: assistantLoader.item ? assistantLoader.item.contentItem.Window.window : null
        enabled: shell.testCounting
        function onFrameSwapped() { shell.testFrames++; }
    }
    // Where an item of the assistant's window is, by objectName, in output
    // coordinates; a shown one before a hidden one of the same name.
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
        // From the window's own root: popups (the character's menu) live in
        // its overlay, beside the shell's content item.
        if (window)
            walk(window.contentItem.parent || window.contentItem);
        if (!found)
            return "{}";
        const at = found.mapToItem(null, 0, 0);
        // A menu's rows, by their entries' ids, top to bottom.
        const rows = (found.children || []).filter(kid => kid.modelData && kid.modelData.id !== undefined)
            .map(kid => kid.modelData.id);
        return JSON.stringify({ x: at.x, y: at.y, width: found.width, height: found.height,
            visible: found.visible, focus: found.activeFocus, rows: rows });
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
        self.socket = socket.socket(socket.AF_UNIX)
        self.socket.settimeout(5)
        self.socket.connect(str(Path(env['XDG_RUNTIME_DIR']) / env['WAYLAND_DISPLAY']))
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
        self.preferences.write_text(json.dumps({"v": 30, "assistantShown": True,
                                               "assistantX": 1000, "assistantY": 120}, indent=2) + "\n")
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
            '\n        function draft(): string { return Assistant.draft; }'
            '\n        function clearDraft(): void { Assistant.draft = ""; }'
            '\n        function attachments(): string { return JSON.stringify(Assistant.attachments); }'
            '\n        function item(name: string): string { return shell.testItem(name); }'
            '\n        function setting(key: string, value: string): void { Settings.set(key, JSON.parse(value)); }'
            '\n        function close(): void { Assistant.closeBox(); }'
            '\n        function click(): void { Assistant.characterClicked(); }'
            '\n        function drowsyAfter(ms: int): void { Assistant.drowsyAfter = ms; Assistant.stir(); }'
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
        # Hyprland's cursor position, as the faded character reads it: what
        # the test last wrote there, or a failure when it wrote nothing.
        self.cursor_file = base / 'cursorpos'
        self.hyprctl_calls = base / 'hyprctl-calls'
        hyprctl = launchers / 'hyprctl'
        # A request to put the pointer where it is (the character back under a
        # still pointer) is written down for the test to carry out.
        self.cursor_moves = base / 'cursor-moves'
        hyprctl.write_text(f'#!{sys.executable}\nimport sys\nfrom pathlib import Path\n'
            f'if sys.argv[1:2] == ["eval"] and "hl.dispatch(hl.dsp.cursor.move(" in sys.argv[2]:\n'
            f'    open({str(self.cursor_moves)!r}, "a").write(sys.argv[2] + "\\n")\n    sys.exit(0)\n'
            f'if sys.argv[1:] != ["cursorpos"]:\n    sys.exit(1)\n'
            f'with open({str(self.hyprctl_calls)!r}, "a") as log:\n    log.write("cursorpos\\n")\n'
            f'path = Path({str(self.cursor_file)!r})\n'
            'if not path.exists():\n    sys.exit(1)\nprint(path.read_text().strip())\n')
        hyprctl.chmod(0o700)
        self.env = {**os.environ, "HOME": str(self.home), "XDG_RUNTIME_DIR": str(self.runtime),
                    "XDG_CONFIG_HOME": str(self.home / ".config"),
                    "XDG_DATA_HOME": str(self.home / ".local/share"),
                    "XDG_STATE_HOME": str(self.home / ".local/state"), "QT_QPA_PLATFORM": "wayland",
                    "QT_QUICK_BACKEND": "software", "WLR_BACKENDS": "headless", "WLR_RENDERER": "pixman",
                    "WLR_LIBINPUT_NO_DEVICES": "1", "CYBEXOS_ASSISTANT": "1",
                    # A fresh HOME would open the full-screen welcome guide over the character.
                    "CYBEXOS_WELCOME": "0",
                    "CYBEXOS_CONNECTED_WIDGETS": "0", "CYBEXOS_DEVELOPER_TOOLS": "0",
                    "QML_IMPORT_PATH": os.environ.get("CYBEXOS_QML_IMPORT_PATH", ""),
                    "PATH": str(launchers) + os.pathsep + os.environ.get('PATH', '')}
        for name in ("DISPLAY", "WAYLAND_DISPLAY"):
            self.env.pop(name, None)
        self.service_env = {"PYTHONPATH": str(ROOT / "desktop/assistant"), "PYTHONDONTWRITEBYTECODE": "1",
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
        """An unmatched query offers Ask Whiz first, then an explicit file search."""
        subprocess.run(["qs", "ipc", "-p", str(self.shell), "call", "launcher", "toggle"],
                       env=self.env, capture_output=True, timeout=10, check=True)
        self.wait(lambda: self.launcher_state().get("open"), "the launcher")
        self.press(query)
        row = self.wait(lambda: (s := self.launcher_state()).get("query") == query and s,
                        f"the launcher query {query!r}")
        assert row["kinds"] == ["ask", "file-search"], row
        assert row["question"] == row["fileQuery"] == query.strip(), row
        if screenshot:
            self.screenshot(screenshot)
        self.press("-k", "Return")
        self.wait(lambda: self.launcher_state().get("open") is False, "the launcher to close")

    def screenshot(self, name):
        if self.screenshots is not None:
            # Past the surface's entry motion and Whiz's pose blend.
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

    def click_item(self, name):
        """A real pointer click in the middle of a shown item."""
        seen = []
        try:
            found = self.wait(lambda: (lambda i: seen.append(i) or (i if i.get("visible") else None))(
                self.item(name)), f"{name} on screen")
        except AssertionError as error:
            raise AssertionError(f"{name} last seen as {seen[-1:]}\n{error}") from None
        self.pointer.move(found["x"] + found["width"] / 2, found["y"] + found["height"] / 2)
        time.sleep(0.2)
        self.pointer.button(True)
        self.pointer.button(False)
        return found

    def frames(self, seconds):
        """How many frames the assistant's window draws in that long."""
        self.ipc("frames", "true")
        time.sleep(seconds)
        return int(self.ipc("frames", "false") or 0)

    def cursor_at(self, x, y):
        """The real pointer and what the fake hyprctl reports, together."""
        self.pointer.move(x, y)
        self.cursor_file.write_text(f"{round(x)}, {round(y)}\n")

    def hyprctl_count(self):
        return len(self.hyprctl_calls.read_text().splitlines()) if self.hyprctl_calls.exists() else 0

    def sweep(self, x0, x1, y, steps, every):
        """Pointer motions from x0 to x1 along y, `every` seconds apart."""
        for step in range(steps + 1):
            self.pointer.move(x0 + (x1 - x0) * step / steps, y, every)

    def menu_entry(self, entry):
        """The middle of the character's menu's row for `entry` (its id)."""
        menu = self.wait(lambda: (lambda i: i if i.get("visible") and i.get("height") else None)(
            self.item("assistantMenu")), "the character's menu")
        assert entry in menu["rows"], menu
        index, count = menu["rows"].index(entry), len(menu["rows"])
        row = (menu["height"] - 2 * (count - 1)) / count
        return menu["x"] + menu["width"] / 2, menu["y"] + index * (row + 2) + row / 2

    def drag(self, x, y, dx, dy, dwell=0, held=None):
        self.pointer.move(x, y)
        # Resting on the character first opens its box, as a person's
        # pointer does on the way to a drag.
        time.sleep(dwell)
        self.pointer.button(True)
        for step in range(1, 21):
            self.pointer.move(x + dx * step / 20, y + dy * step / 20)
            if step == 10 and held:
                held()
        self.pointer.button(False)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--screenshots", type=Path,
                        help="save the Ask Whiz row and the empty notification centre here")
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
            assert state["shown"] and state["screen"] == "HEADLESS-1", state

            # A fresh account sees onboarding before a model process is used.
            assert state['setupRequired'] and not state['agentReady'], state
            session.ipc('ask', 'Keep this first question')
            session.wait(lambda: session.shell_state().get('composing') and session.shell_state().get('hasDraft'),
                         'sign-in onboarding with the saved question')
            # Whiz listens while the box is open.
            assert session.shell_state()['pose'] == 'listening', session.shell_state()
            assert session.turn() is None
            session.wait(lambda: not session.shell_state().get('authChecking'), 'the initial sign-in check')

            # The launcher offers a query nothing matches to Whiz. Signed out,
            # it waits in the box behind the sign-in prompt, as a typed one
            # does; the hidden character comes back for it.
            session.ipc('hide')
            session.wait(lambda: session.shell_state().get('shown') is False, 'the character to hide')
            session.ask_from_launcher('connect my printer', 'launcher-ask-wiz.png')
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

            session.ipc('signIn', 'claude')
            session.wait(lambda: session.shell_state().get('agentReady') and session.shell_state().get('hasDraft'),
                         'automatic sign-in detection with the saved question')
            argv = json.loads((session.home / 'login-argv.json').read_text())
            assert argv == [str(session.base / 'claude'), 'auth', 'login'], argv
            opened = session.home / 'terminal-argv.json'
            assert not opened.exists(), f'the sign-in opened a terminal: {opened.read_text()}'

            # Resting the pointer on Whiz shows his status, and opens nothing.
            session.ipc('close')
            state = session.wait(lambda: (lambda s: s if not s.get('composing') else None)(session.shell_state()),
                                 'the box to close')
            session.pointer.move(state['x'] + state['size'] / 2, state['y'] + state['size'] / 2)
            session.wait(lambda: session.shell_state().get('statusShown'), 'the status line')
            assert not session.shell_state().get('composing'), session.shell_state()
            # The status line stays while the pointer crosses the gap to it
            # and rests on it.
            for step in range(1, 7):
                session.pointer.move(state['x'] + state['size'] / 2, state['y'] + state['size'] + step * 4)
            time.sleep(0.6)
            assert session.shell_state().get('statusShown'), \
                f"the status line went as the pointer crossed to it: {session.item('assistantStatus')}\n{session.log()[-3000:]}"
            session.screenshot('assistant-status.png')
            session.pointer.move(20, 880)
            session.wait(lambda: not session.shell_state().get('statusShown'), 'the status line to go')

            # A toast on his output keeps off him (NotifPolicy.assistantClearance):
            # near the top-right corner it shows below him, and a click on his
            # hat, where the toast used to lie, reaches him, not the toast.
            session.ipc('toast', 'Backup finished')
            session.wait(lambda: session.ipc('toasts') == '1', 'the toast')
            session.screenshot('assistant-toast.png')
            session.pointer.move(state['x'] + state['size'] / 2, state['y'] + 8)
            time.sleep(0.3)
            session.pointer.button(True)
            session.pointer.button(False)
            session.wait(lambda: session.shell_state().get('composing'), 'his box opened by a click beside a toast')
            assert session.ipc('toasts') == '1', 'the click reached the toast'
            session.ipc('close')
            session.wait(lambda: not session.shell_state().get('composing'), 'the box to close')
            session.ipc('clearNotifications')
            session.wait(lambda: session.ipc('toasts') == '0', 'the toast cleared')
            session.pointer.move(20, 880)
            time.sleep(0.4)

            # A quick approach that stops on him, then a click: the box opens,
            # and he never faded (the clicks that used to fall through him).
            # 25 px steps 25 ms apart, ending past his middle, then a pause.
            centre = (state['x'] + state['size'] / 2, state['y'] + state['size'] / 2)
            session.cursor_at(20, 880)
            time.sleep(0.4)
            session.sweep(centre[0] + 20 - 11 * 25, centre[0] + 20, centre[1], 11, 0.025)
            time.sleep(0.15)
            assert not session.shell_state().get('faded'), session.shell_state()
            session.pointer.button(True)
            session.pointer.button(False)
            session.wait(lambda: session.shell_state().get('composing'), 'the box opened after a quick approach')
            assert not session.shell_state().get('faded'), session.shell_state()
            session.ipc('close')
            session.wait(lambda: not session.shell_state().get('composing'), 'the box to close')
            session.cursor_at(20, 880)
            time.sleep(0.8)

            # An approach that overshoots his far side and comes straight back
            # to click him is no pass: the pointer never went on out of his
            # surroundings, so he never fades and the click at once is his.
            far = state['x'] + state['size'] + 6 + 25
            session.cursor_file.write_text(f"{round(far)}, {round(centre[1])}\n")
            session.sweep(centre[0] - 250, far, centre[1], 12, 0.025)
            time.sleep(0.1)
            session.sweep(far, centre[0], centre[1], 3, 0.025)
            session.cursor_file.write_text(f"{round(centre[0])}, {round(centre[1])}\n")
            session.pointer.button(True)
            session.pointer.button(False)
            session.wait(lambda: session.shell_state().get('composing'), 'the box opened after an overshoot and return')
            assert not session.shell_state().get('faded'), session.shell_state()
            session.ipc('close')
            session.wait(lambda: not session.shell_state().get('composing'), 'the box to close')
            session.cursor_at(20, 880)
            time.sleep(0.8)

            # A pass right across him fades him, and a click where he stands
            # goes through to what is under him. Back on him, resting, he
            # returns, and a click there reaches him again.
            session.sweep(centre[0] - 200, centre[0] + 200, centre[1], 16, 0.016)
            session.cursor_file.write_text(f"{round(centre[0] + 200)}, {round(centre[1])}\n")
            session.wait(lambda: session.shell_state().get('faded'), 'him to fade for a pass', timeout=3)
            session.cursor_at(*centre)
            session.pointer.button(True)
            session.pointer.button(False)
            time.sleep(0.1)
            assert not session.shell_state().get('composing'), 'a click through him while faded opened his box'
            session.wait(lambda: not session.shell_state().get('faded'), 'him back under a resting pointer', timeout=2)
            # Back under a still pointer, he asks Hyprland to put the pointer
            # where it is, so the compositor looks again; Sway does what that
            # does with a motion to the same place.
            asked = session.wait(lambda: session.cursor_moves.exists() and session.cursor_moves.read_text(),
                                 'the request to put the pointer where it is', timeout=2)
            assert f"x = {round(centre[0])}, y = {round(centre[1])} }}))" in asked, asked
            session.pointer.move(*centre)
            time.sleep(0.2)
            session.pointer.button(True)
            session.pointer.button(False)
            session.wait(lambda: session.shell_state().get('composing'), 'the box opened by a click once he is back')
            session.ipc('close')
            session.wait(lambda: not session.shell_state().get('composing'), 'the box to close')
            # Gone elsewhere, he comes back after a few seconds.
            session.cursor_at(20, 880)
            time.sleep(0.8)
            session.sweep(centre[0] - 200, centre[0] + 200, centre[1], 16, 0.016)
            session.cursor_at(20, 880)
            session.wait(lambda: session.shell_state().get('faded'), 'him to fade again', timeout=3)
            faded_at = time.monotonic()
            session.wait(lambda: not session.shell_state().get('faded'), 'him back once the pointer went', timeout=6)
            assert time.monotonic() - faded_at > 1.5, 'he came back before a return trip could click under him'
            # Hyprland unreadable: he never stays faded.
            session.cursor_file.unlink()
            time.sleep(0.4)
            calls = session.hyprctl_count()
            session.sweep(centre[0] - 200, centre[0] + 200, centre[1], 16, 0.016)
            session.pointer.move(20, 880)
            session.wait(lambda: session.hyprctl_count() > calls, 'the cursor read after a pass', timeout=3)
            session.wait(lambda: not session.shell_state().get('faded'), 'him back when the pointer cannot be read',
                         timeout=1)
            # Switched off while faded, he is back at once.
            session.cursor_at(20, 880)
            time.sleep(0.4)
            session.sweep(centre[0] - 200, centre[0] + 200, centre[1], 16, 0.016)
            session.cursor_at(20, 880)
            session.wait(lambda: session.shell_state().get('faded'), 'him to fade before switching it off', timeout=3)
            session.screenshot('assistant-faded.png')
            session.ipc('setting', 'assistantFade', 'false')
            session.wait(lambda: not session.shell_state().get('faded'), 'him back with fading off', timeout=1)
            session.ipc('setting', 'assistantFade', 'true')

            # A right click on him offers his menu; Tuck away tucks him
            # behind the nearer edge, and the first tuck says where he went.
            session.pointer.move(*centre)
            time.sleep(0.2)
            session.pointer.button(True, 0x111)
            session.pointer.button(False, 0x111)
            entry = session.menu_entry("tuck")
            session.screenshot('assistant-menu.png')
            # Beside him, level with his top, never over his face.
            menu = session.item('assistantMenu')
            # His workspace entries sit under Tuck away; Move to workspace
            # only when his display has more than one.
            assert [row for row in menu['rows'] if row != 'move'] == [
                'new', 'history', 'tuck', 'allWorkspaces', 'settings', 'hide'], menu
            here = session.shell_state()
            assert menu['x'] + menu['width'] <= here['x'] or menu['x'] >= here['x'] + here['size'], (menu, here)
            assert abs(menu['y'] - here['y']) <= 8, (menu, here)
            session.pointer.move(*entry)
            time.sleep(0.2)
            session.pointer.button(True)
            session.pointer.button(False)
            session.wait(lambda: session.shell_state().get('tuck') == 'right', 'the tuck from his menu')
            session.pointer.move(20, 880)
            session.screenshot('assistant-tuck-hint.png')
            # Tucked, the strip that shows takes a click: he comes out.
            tucked = session.shell_state()
            session.pointer.move(1440 - 8, tucked['y'] + tucked['size'] / 2)
            time.sleep(0.2)
            session.pointer.button(True)
            session.pointer.button(False)
            session.wait(lambda: session.shell_state().get('tuck') == '', 'a click on the tucked strip')
            session.pointer.move(20, 880)
            session.wait(lambda: (lambda s: (s['x'], s['y']) != (tucked['x'], tucked['y']))(session.shell_state()),
                         'him standing inside the edge')
            # The hint said where he went once for good: hidden and shown
            # again (a new window), the next tuck goes without it.
            # (Settings saves a moment later: wait for the file.)
            def hint_seen():
                try:
                    return json.loads(session.preferences.read_text()).get('assistantTuckHintSeen') is True
                except (OSError, ValueError):
                    return False
            session.wait(hint_seen, 'the tuck hint remembered in the preferences')
            session.ipc('hide')
            session.wait(lambda: session.shell_state().get('shown') is False, 'him hidden before another tuck')
            # Past his vanishing poof (Assistant.leaving), so his window goes.
            time.sleep(1.2)
            # `qs ipc call assistant show` lists the target instead of calling it.
            session.ipc('toggle')
            session.wait(lambda: session.shell_state().get('shown'), 'him shown again')
            time.sleep(1.5)
            session.ipc('setting', 'assistantTuck', '"right"')
            session.wait(lambda: session.shell_state().get('tuck') == 'right', 'the tuck after showing him again')
            time.sleep(0.6)
            session.screenshot('assistant-tucked-again.png')
            assert not session.item('assistantTuckHint').get('visible'), session.item('assistantTuckHint')
            session.ipc('untuck')
            session.wait(lambda: session.shell_state().get('tuck') == '', 'him out again')
            session.ipc('setting', 'assistantX', str(state['x']))
            session.ipc('setting', 'assistantY', str(state['y']))
            session.wait(lambda: (lambda s: (s['x'], s['y']) == (state['x'], state['y']))(session.shell_state()),
                         'him back at his place')
            # The place is saved at once; he glides there.
            time.sleep(0.8)
            # The rest of the dragging runs with hovering opening the box, as
            # Settings → Assistant can choose.
            session.ipc('setting', 'assistantHover', '"open"')

            # Hovering opens the box; a double click on him then (the first
            # click gives the box the keyboard) leaves it open.
            session.pointer.move(20, 880)
            time.sleep(0.3)
            # An empty field, as a second click that closes the box needs.
            session.ipc('clearDraft')
            here = session.wait(lambda: (lambda s: s if s and not s.get('hasDraft') else None)(session.shell_state()),
                                'the field emptied')
            session.pointer.move(here['x'] + here['size'] / 2, here['y'] + here['size'] / 2)
            session.wait(lambda: session.shell_state().get('composing'), 'the box opened by hovering')
            for _ in range(2):
                session.pointer.button(True)
                session.pointer.button(False)
            time.sleep(0.6)
            assert session.shell_state().get('composing'), 'a double click closed the box hovering opened'
            session.pointer.move(20, 880)
            session.ipc('close')
            session.wait(lambda: not session.shell_state().get('composing'), 'the box to close')
            time.sleep(0.3)

            # Send real compositor pointer events. Repeated movement must cover
            # the full distance despite the character's scale/rotation/mask.
            # The last drag starts with the box open from hovering: the drag
            # hides it, and must neither lose the pointer nor change the
            # surface's keyboard mode while the button is held.
            for dx, dy, dwell in ((-300, 200, 0), (180, -120, 0), (-400, 330, 0), (260, -180, 0.8)):
                before = session.shell_state()
                size = before['size']
                if dwell:
                    # A new rest: away from him first, then back.
                    session.pointer.move(20, 880)
                    time.sleep(0.3)
                    session.pointer.move(before['x'] + size / 2, before['y'] + size / 2)
                    session.wait(lambda: session.shell_state().get('composing'), 'the box opened by hovering')
                held = []
                session.drag(before['x'] + size / 2, before['y'] + size / 2, dx, dy, dwell,
                             lambda: held.append(session.shell_state().get('pose')))
                try:
                    after = session.wait(lambda: (lambda s: s if abs(s.get('x', -9999) - before['x'] - dx) <= 3
                        and abs(s.get('y', -9999) - before['y'] - dy) <= 3 else None)(session.shell_state()),
                        'the full drag distance', timeout=3)
                except AssertionError as error:
                    raise AssertionError(f'{before=} wanted {dx=}, {dy=}; actual={session.shell_state()}\n{error}') from error
                assert after['screen'] == 'HEADLESS-1'
                # Whiz is carried while held and lands when dropped.
                assert held == ['carried'], held
                session.wait(lambda: session.shell_state().get('pose') not in (None, 'carried'), 'Whiz to land')

            session.ipc('setting', 'assistantHover', '"status"')
            # Dropped near the left edge's middle, he lands in that spot;
            # pushed past the right edge he tucks away, and a click (here
            # Super+I's compose) brings him out again.
            before = session.shell_state()
            session.drag(before['x'] + before['size'] / 2, before['y'] + before['size'] / 2,
                         60 - before['x'], 450 - before['y'] - before['size'] / 2)
            landed = session.wait(lambda: (lambda s: s if s.get('x') == 24 else None)(session.shell_state()),
                                  'the snap to the left side')
            session.drag(landed['x'] + landed['size'] / 2, landed['y'] + landed['size'] / 2,
                         1439 - landed['x'] - landed['size'] / 2, 0)
            session.wait(lambda: session.shell_state().get('tuck') == 'right', 'the tuck behind the right edge')
            # Tucked behind the right edge he faces left, so his star shows.
            assert session.shell_state()['facing'] == -1, session.shell_state()
            session.pointer.move(20, 880)
            session.screenshot('assistant-tucked-right.png')
            session.ipc('compose')
            session.wait(lambda: (lambda s: s.get('tuck') == '' and s.get('composing'))(session.shell_state()),
                         'Whiz back out with the box')
            assert session.shell_state()['facing'] == 1, session.shell_state()
            session.press('-k', 'Escape')
            session.wait(lambda: not session.shell_state().get('composing'), 'the box to close')
            # Tucked again and dragged out by what shows of him: he turns
            # back as he is picked up.
            state = session.shell_state()
            session.drag(state['x'] + state['size'] / 2, state['y'] + state['size'] / 2,
                         1439 - state['x'] - state['size'] / 2, 0)
            state = session.wait(lambda: (lambda s: s if s.get('tuck') == 'right' else None)(session.shell_state()),
                                 'the tuck behind the right edge again')
            held = []
            session.drag(1440 - 14, state['y'] + state['size'] / 2, -400, 0,
                         held=lambda: held.append((lambda s: (s.get('pose'), s.get('facing')))(session.shell_state())))
            assert held == [('carried', 1)], held
            session.wait(lambda: (lambda s: s.get('tuck') == '' and s.get('facing') == 1
                                  and s.get('pose') != 'carried')(session.shell_state()), 'Whiz dragged out')
            session.screenshot('assistant-untucked.png')
            # Behind the left edge he faces right, as drawn.
            state = session.shell_state()
            session.drag(state['x'] + state['size'] / 2, state['y'] + state['size'] / 2,
                         1 - state['x'] - state['size'] / 2, 0)
            session.wait(lambda: session.shell_state().get('tuck') == 'left', 'the tuck behind the left edge')
            assert session.shell_state()['facing'] == 1, session.shell_state()
            session.pointer.move(720, 880)
            session.screenshot('assistant-tucked-left.png')
            session.ipc('untuck')
            session.wait(lambda: session.shell_state().get('tuck') == '', 'Whiz out from the left edge')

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
            session.click_item("assistantReplyField")
            session.wait(lambda: session.item("assistantReplyField").get("focus"), "the reply field's keyboard")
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
            session.click_item("assistantReplyField")
            session.wait(lambda: session.item("assistantReplyField").get("focus"), "the reply field's keyboard again")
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
            session.click_item("assistantReplyField")
            session.wait(lambda: session.item("assistantReplyField").get("focus"), "the reply field's keyboard for a paste")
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
            session.wait(lambda: session.item("assistantComposerField").get("focus"), "the new question's keyboard")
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
            # A finished turn is celebrated for a moment, then Whiz rests.
            session.wait(lambda: session.shell_state().get("pose") == "finished", "Whiz's celebration")
            session.wait(lambda: session.shell_state().get("pose") != "finished", "the end of the celebration")

            # What he does follows the kind of work the step is: reading,
            # searching, writing, a command and an install.
            session.ipc("ask", "Show me your poses")
            kinds = (("read", "reading"), ("search", "searching"), ("write", "writing"), ("run", "casting"),
                     ("install", "brewing"))
            for number, (kind, expected) in enumerate(kinds, 1):
                session.wait(lambda: session.shell_state().get("pose") == expected, f"Whiz {expected}")
                assert session.turn()["stepKind"] == kind, session.turn()
                if number == 1:
                    # A second question alongside, asked as the box asks
                    # it: the wisp works beside him while he keeps reading.
                    assert not session.shell_state()["helper"], session.shell_state()
                    started = session.call("turn.start", {"text": "Look alongside for a moment",
                                                          "agent": "claude"})["result"]
                    assert started["turn"]["lane"] == "side", started
                    session.wait(lambda: (lambda s: s.get("side") == "running" and s.get("helper"))(
                        session.shell_state()), "the wisp beside him for the side question")
                    assert session.shell_state()["pose"] == "reading", session.shell_state()
                    # A third waits as Up next, and keeps the wisp after the
                    # side question is answered; removed, the wisp goes.
                    waiting = session.call("turn.start", {"text": "Then tell me the time", "agent": "claude"})
                    assert waiting["result"].get("queued"), waiting
                    session.wait(lambda: session.shell_state().get("queued"), "the question Up next")
                    (session.base / "go-side").touch()
                    session.wait(lambda: (lambda s: s.get("side") == "completed" and s.get("helper"))(
                        session.shell_state()), "the side answer, with a question still Up next")
                    assert session.call("queue.remove", {})["result"] == {"ok": True}
                    session.wait(lambda: (lambda s: not s.get("queued") and not s.get("helper"))(
                        session.shell_state()), "the wisp to go")
                (session.base / f"go-{number}").touch()
            session.finished("Show me your poses")
            session.wait(lambda: session.shell_state().get("pose") == "finished", "the nod after the poses")
            for number in range(1, len(kinds) + 1):
                (session.base / f"go-{number}").unlink()

            # The ownership rules refused a request: he shrugs as it ends.
            session.ipc("ask", "Reboot the computer for me")
            refused = session.finished("Reboot the computer for me")
            assert refused["refused"] is True and refused["status"] == "completed", refused
            session.wait(lambda: session.shell_state().get("pose") == "shrug", "Whiz's shrug")
            session.wait(lambda: session.shell_state().get("pose") != "shrug", "the end of the shrug")

            # A quiet while (shortened here) makes him drowsy; the pointer
            # coming to rest on him wakes him.
            session.ipc("close")
            session.wait(lambda: not session.shell_state().get("composing"), "the box to close")
            session.ipc("drowsyAfter", "2500")
            session.wait(lambda: session.shell_state().get("pose") == "drowsy", "Whiz drowsy", timeout=15)
            state = session.shell_state()
            session.pointer.move(state["x"] + state["size"] / 2, state["y"] + state["size"] / 2)
            session.wait(lambda: session.shell_state().get("pose") == "idle", "Whiz awake again", timeout=2)
            session.pointer.move(20, 880)
            # Never while a question runs, however short the delay.
            session.ipc("ask", "Show me your poses again")
            session.wait(lambda: session.shell_state().get("pose") == "reading", "Whiz at work")
            # The working box stays closed while he works: his click opens
            # it and a second closes it. The clicks come from here, so that
            # no pointer leaves him.
            assert not session.shell_state()["workingOpen"], session.shell_state()
            session.ipc("click")
            session.wait(lambda: session.shell_state().get("workingOpen"), "the working box to open")
            # Past a double click's interval: a second click that quick keeps it open.
            time.sleep(0.6)
            session.ipc("click")
            session.wait(lambda: not session.shell_state().get("workingOpen"), "the working box to close")
            # Motion goes off while he works, as reduced motion, the power
            # saver or an unattended session take it away: he holds still at
            # once, the star's turn and its swing included.
            session.ipc("setting", "reducedMotion", "true")
            # A fade already on its way (the box closing) still runs out,
            # within half a second.
            time.sleep(0.6)
            drawn = session.frames(1)
            session.ipc("setting", "reducedMotion", "false")
            # The window may still draw once a second while a question runs:
            # an elapsed time, which is not his. Moving, he draws 60.
            assert drawn <= 2, f"without motion, Whiz at work drew {drawn} frames in 1 s"
            assert session.frames(1) > 30, "with motion back, he works on"
            time.sleep(3.5)
            assert session.shell_state()["pose"] == "reading", session.shell_state()
            for number in range(1, len(kinds) + 1):
                (session.base / f"go-{number}").touch()
            session.finished("Show me your poses again")
            session.ipc("drowsyAfter", "600000")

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
            assert session.shell_state()["pose"] == "needs-input", session.shell_state()
            assert session.call("approval.respond", {"id": card["id"], "decision": "deny"})["result"] == {"ok": True}
            denied = session.finished("Clean up my old downloads")
            assert denied["text"] == "Okay, I left it alone.", denied

            # A widget lands disabled, and the reply offers it.
            session.ipc("ask", "Create a CPU temperature widget")
            made = session.finished("Create a CPU temperature widget")
            assert made["plugins"] == [{"id": "personal.cputemp", "name": "CPU temperature"}], made
            # The reply offers Add to bar: after his nod he points at it.
            session.wait(lambda: session.shell_state().get("pose") == "pointing", "Whiz pointing at Add to bar")
            session.screenshot("assistant-pointing.png")
            # Put on the bar some other way, as Settings and `cybex plugin
            # enable` do, the widget is not on offer any more and he stops
            # pointing; taken off again, it is, and he points.
            plugins = [sys.executable, "-B", str(session.shell / "scripts/user-plugins.py")]
            subprocess.run([*plugins, "enable", "personal.cputemp"], env=session.env, check=True, timeout=20)
            session.wait(lambda: session.shell_state().get("pose") == "idle",
                         "Whiz to stop pointing at a widget that is on the bar")
            subprocess.run([*plugins, "disable", "personal.cputemp"], env=session.env, check=True, timeout=20)
            session.wait(lambda: session.shell_state().get("pose") == "pointing", "Whiz pointing at Add to bar again")

            # Hiding takes the character away and reports it; the service keeps the conversation.
            session.ipc("hide")
            session.wait(lambda: session.shell_state().get("shown") is False, "the character to hide")
            # Settings are saved shortly after they change.
            session.wait(lambda: json.loads(session.preferences.read_text()).get("assistantShown") is False,
                         "the hidden state to be saved")
            hello = session.call("hello", {"client": "overlay-test", "protocol": 1})["result"]
            assert hello["turn"]["resumable"] is True, hello
            rows = hello["conversations"]
            # Every question so far was asked in a box of its own, or
            # alongside: each is a conversation, newest first. The one
            # removed from Up next never started.
            assert [row["title"] for row in rows] == [
                "Create a CPU temperature widget", "Clean up my old downloads", "Show me your poses again",
                "Reboot the computer for me", "Show me your poses", "Look alongside for a moment",
                "Clean up these downloads", "Check for missing drivers", "Describe this picture",
                "Make the menubar transparent", "connect my printer"], rows

            # History. Shown again, the character is clicked (Super+I's tap
            # does the same): a new conversation, with the recent ones under
            # the suggestions.
            # `qs ipc call assistant show` lists the target instead of calling it.
            session.ipc("toggle")
            session.wait(lambda: session.shell_state().get("shown"), "the character to come back")
            session.wait(lambda: session.shell_state().get("conversations") == len(rows), "the shell's list")
            # The boxes' own pictures from here on are taken with Whiz up in
            # his usual top corner, with the room a box normally has under him.
            session.ipc('setting', 'assistantX', '1000')
            session.ipc('setting', 'assistantY', '60')
            session.wait(lambda: (lambda s: s.get("x") == 1000 and s.get("y", 900) < 200)(session.shell_state()),
                         "Whiz in his top corner")
            session.ipc("compose")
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
            # latest answer, the conversation's ••• menu and the picker over
            # its answers.
            session.click_item("assistantReplyField")
            session.wait(lambda: session.item("assistantReplyField").get("focus"), "the reply field's keyboard")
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
            session.click_item("assistantConversationMore")
            session.wait(lambda: session.item("assistantConversationMenu").get("visible"), "the conversation's menu")
            session.screenshot("assistant-conversation-menu.png")
            session.ipc('setting', 'themeMode', '"light"')
            session.screenshot("assistant-conversation-menu-light.png")
            session.ipc('setting', 'themeMode', '"dark"')
            session.press("-k", "Escape")
            session.wait(lambda: not session.item("assistantConversationMenu").get("visible"), "the menu to close")
            assert session.shell_state().get("composing"), "Esc closed the menu, not the box"
            session.click_item("assistantModelButton")
            session.wait(lambda: session.item("assistantModelPicker").get("visible"), "the conversation's picker")
            session.screenshot("assistant-conversation-picker.png")
            session.ipc('setting', 'themeMode', '"light"')
            session.screenshot("assistant-conversation-picker-light.png")
            session.ipc('setting', 'themeMode', '"dark"')
            session.press("-k", "Escape")
            session.wait(lambda: not session.item("assistantModelPicker").get("visible"), "the picker to close")
            # Answered once more, so the conversation no longer waits on the
            # person and a click on Whiz below starts a new one.
            session.press("Thanks")
            session.press("-k", "Return")
            assert session.finished("Thanks")["status"] == "completed"
            session.wait(lambda: session.shell_state().get("turn") == "completed", "the thanks answered")
            # Clicked again, with a real pointer click on Whiz, after the box
            # closed: a new conversation, not the last one.
            state = session.wait(lambda: (lambda s: s if s.get("composing") is False else None)(
                session.shell_state()), "the box to close for the answer")
            session.pointer.move(state["x"] + state["size"] / 2, state["y"] + state["size"] / 2)
            time.sleep(0.4)
            session.pointer.button(True)
            session.pointer.button(False)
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
            session.wait(lambda: session.shell_state().get("shown") is False, "the character to hide again")

            # The empty notification centre: Whiz idle, asleep under Do Not
            # Disturb. Loading him there must not log a QML error either.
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

            # The service stops while one question runs, a second is answered
            # alongside and a third waits as Up next. What it last said about
            # them is not work any more: Whiz sleeps without the wisp or the
            # working box, and once he has dozed off his window draws nothing.
            session.ipc("toggle")
            session.wait(lambda: session.shell_state().get("shown"), "the character back once more")
            (session.base / "go-side").unlink()
            session.ipc("ask", "Look alongside, first")
            session.wait(lambda: session.shell_state().get("busy"), "the question at work")
            for text in ("Look alongside for a moment", "Then tell me the time"):
                session.call("turn.start", {"text": text, "agent": "claude"})
            session.wait(lambda: (lambda s: s.get("side") == "running" and s.get("queued") and s.get("helper"))(
                session.shell_state()), "the wisp for the question alongside and the one Up next")
            assert session.frames(1) > 30, "Whiz at work with the wisp beside him draws all the time"
            os.killpg(service.pid, signal.SIGKILL)
            asleep = session.wait(lambda: (lambda s: s if s.get("connected") is False else None)(
                session.shell_state()), "the shell to notice the stopped service")
            assert (asleep["pose"], asleep["helper"], asleep["busy"]) == ("asleep", False, False), asleep
            # Its last word is kept for when it is back.
            assert (asleep["turn"], asleep["side"], asleep["queued"]) == ("running", "running", True), asleep
            # He dozes off: the pose's fade, the star's swing, the box closing.
            time.sleep(4)
            drawn = session.frames(2)
            assert drawn == 0, f"asleep without the service, Whiz's window drew {drawn} frames in 2 s"

            output = session.log()
            errors = [line for line in output.splitlines() if QML_ERRORS.search(line)]
            assert not errors, "\n".join(errors)
            print("Assistant onboarding/draft preservation, Ask Whiz from the launcher (signed out and in), the status line on rest, repeated pointer dragging, snapping and tucking, the shell's desktop tools, default automatic approvals, Ask first, what changed with Undo, the reply's own field and the model picker (effort reaching the agent, Esc closing the picker first, also in the composer), widget hand-off, Whiz's poses (carried while dragged, facing left behind the right edge, each kind of work, the wisp for a question alongside or Up next, a shrug after a refusal, drowsy and awake, still at once without motion, pointing at Add to bar until the widget is on the bar), hiding, conversation history (new by default, open and continue, delete, restore, clear), the empty notification centre and Whiz asleep, drawing nothing, once the service stops passed")
        finally:
            session.stop()


if __name__ == "__main__":
    if os.geteuid() == 0:
        # setpriv, not runuser: a bare container (fast-test's on The Beast) has no PAM, which runuser needs.
        raise SystemExit(subprocess.call(["setpriv", "--reuid=nobody", "--regid=nobody", "--clear-groups", "--",
                                          sys.executable, __file__, *sys.argv[1:]]))
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    main()
