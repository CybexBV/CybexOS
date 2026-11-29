#!/usr/bin/env python3
"""Whiz's working box and reply in the real shell, with a scripted agent.

The same private headless Sway, shell and assistant service as
tests/assistant-overlay.py (its Session, fake `claude` and virtual pointer),
for what the box shows around one answer:

- while he works, the answer streams in under his step, its latest lines
  only, inside the box's room;
- the reply's "N steps" toggle opens the list of what he did;
- a reply typed and left (the box closed) is still there when its
  conversation is opened again, and a new conversation has its own;
- a failed answer offers Try again, in the same conversation, and Edit,
  which puts the question back in the field;
- a widget already added says it is on the bar instead of Add to bar.

With --screenshots DIR the moments are saved there. --tree PATH runs another
checkout's desktop/ (only for taking "before" pictures; its checks are then
skipped with --capture-only).
"""

from __future__ import annotations

import argparse
import importlib.util
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
_spec = importlib.util.spec_from_file_location("assistant_overlay", HERE / "assistant-overlay.py")
OVERLAY = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(OVERLAY)

STREAMED = ("Here is what I found on your Wi-Fi.\n\n"
            "- **Signal:** strong, on the 5 GHz band.\n"
            "- **Driver:** `iwlwifi`, loaded without errors.\n"
            "- **Power saving:** on, which can make the first page load slow.\n\n"
            "Turning power saving off usually helps.")

# Before the overlay test's own questions: one that streams while held.
SCENES = r'''
    if "wi-fi" in text:
        for number, (tool, tool_input) in enumerate([
                ("Read", {"file_path": "/etc/NetworkManager/NetworkManager.conf"}),
                ("Grep", {"pattern": "iwlwifi", "path": "/var/log"}),
                ("Bash", {"command": "nmcli device wifi list"})], 1):
            emit({"type": "assistant", "message": {"content": [
                {"type": "tool_use", "id": f"w{number}", "name": tool, "input": tool_input}]}})
        emit({"type": "stream_event", "event": {"type": "message_start"}})
        streamed = STREAMED
        for word in streamed.split(" "):
            emit({"type": "stream_event", "event": {"type": "content_block_delta",
                                                    "delta": {"type": "text_delta", "text": word + " "}}})
        hold("go-stream")
        emit({"type": "result", "subtype": "success", "is_error": False, "result": streamed, "session_id": session})
    elif "printer" in text:
        emit({"type": "result", "subtype": "success", "is_error": True, "session_id": session,
              "result": "Claude Code could not reach the printer service."})
    elif "transparent" in text:'''


def fake_claude():
    marker = '\n    if "transparent" in text:'
    assert OVERLAY.FAKE_CLAUDE.count(marker) == 1
    return OVERLAY.FAKE_CLAUDE.replace(marker, SCENES.replace("STREAMED", repr(STREAMED)), 1)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--screenshots", type=Path, help="save the moments here")
    parser.add_argument("--tree", type=Path, help="a checkout whose desktop/ to run instead")
    parser.add_argument("--capture-only", action="store_true", help="take the pictures, skip the checks")
    options = parser.parse_args()
    for executable in ("qs", "wtype", *(("grim",) if options.screenshots else ())):
        if not shutil.which(executable):
            raise SystemExit(f"{executable} is required; use nix develop")
    check = not options.capture_only
    gl = OVERLAY.opengl() if options.screenshots else {}
    if options.tree:
        OVERLAY.ROOT = options.tree.resolve()
    OVERLAY.FAKE_CLAUDE = fake_claude()
    with tempfile.TemporaryDirectory(prefix="cxr-", dir="/tmp") as temporary:
        session = OVERLAY.Session(Path(temporary))
        try:
            if options.screenshots:
                import shell_fonts
                options.screenshots.mkdir(parents=True, exist_ok=True)
                session.screenshots = options.screenshots
                session.env.update(shell_fonts.fontconfig(session.base))
                del session.env["QT_QUICK_BACKEND"]
                session.env.update(gl)
            (session.base / "sway.conf").write_text("output HEADLESS-1 mode 1440x900\nseat seat0 fallback true\n")
            sway = session.base / "sway"
            shutil.copyfile(os.environ.get("CYBEXOS_SWAY_BINARY") or shutil.which("sway"), sway)
            sway.chmod(0o700)
            session.start([str(sway), "-c", str(session.base / "sway.conf")], "sway.log")
            sockets = session.wait(lambda: [p for p in session.runtime.glob("wayland-*") if p.is_socket()],
                                   "the compositor", timeout=10)
            session.env["WAYLAND_DISPLAY"] = sockets[0].name
            session.pointer = OVERLAY.VirtualPointer(session.env, 1440, 900)
            session.start([sys.executable, "-B", "-m", "cybexos_assistant", "serve"], "service.log",
                          session.service_env)
            session.start([*OVERLAY.DBUS, "qs", "--no-color", "-p", str(session.shell)], "qs.log")
            session.wait(lambda: session.shell_state().get("connected"), "the shell to connect", timeout=45)
            session.wait(lambda: not session.shell_state().get("authChecking"), "the sign-in check")
            session.ipc("signIn", "claude")
            session.wait(lambda: session.shell_state().get("agentReady"), "the sign-in")
            session.ipc("close")
            # Up in his usual corner, with the room a box has under him.
            session.ipc("setting", "assistantX", "1000")
            session.ipc("setting", "assistantY", "60")
            session.wait(lambda: session.shell_state().get("y", 900) < 200, "Wiz in his top corner")

            # ---- the answer streams in while he works --------------------------
            session.ipc("ask", "Why is my Wi-Fi slow?")
            session.wait(lambda: (lambda t: t if t and t["status"] == "running"
                                  and t["text"].strip().endswith("helps.") else None)(session.turn()),
                         "the streamed answer")
            session.wait(lambda: session.shell_state().get("turn") == "running", "the working box")
            if check:
                preview = session.wait(lambda: (lambda i: i if i.get("visible") else None)(
                    session.item("assistantStream")), "the streamed lines under the step")
                box = session.item("assistantWorking")
                assert preview["height"] <= box["height"], (preview, box)
            session.screenshot("working-streaming.png")
            (session.base / "go-stream").touch()
            done = session.finished("Why is my Wi-Fi slow?")
            assert done["status"] == "completed", done
            assert len(done["steps"]) == 3, done["steps"]
            session.wait(lambda: session.shell_state().get("turn") == "completed", "the reply")
            session.screenshot("reply-with-steps.png")

            # ---- what he did ---------------------------------------------------
            if check:
                toggle = session.wait(lambda: (lambda i: i if i.get("visible") else None)(
                    session.item("assistantStepsToggle")), "the steps toggle")
                assert not session.item("assistantStepsList").get("visible"), "the list starts collapsed"
                session.click_item("assistantStepsToggle")
                session.wait(lambda: session.item("assistantStepsList").get("visible"), "the steps list")
                assert toggle["height"] > 0
                session.screenshot("reply-steps-open.png")
                session.click_item("assistantStepsToggle")
                session.wait(lambda: not session.item("assistantStepsList").get("visible"), "the list folded")

            # ---- a draft per conversation --------------------------------------
            conversation = done["conversation"]
            session.click_item("assistantReplyField")
            session.wait(lambda: session.item("assistantReplyField").get("focus"), "the reply field's keyboard")
            session.press("Half a thought")
            session.ipc("close")
            session.wait(lambda: not session.item("assistantReplyField").get("visible"), "the box to close")
            # A new conversation has its own, empty draft.
            session.ipc("compose")
            session.wait(lambda: (lambda s: s.get("composing") and s.get("continuing") == "")(
                session.shell_state()), "a new conversation")
            if check:
                assert session.ipc("draft") == "", session.ipc("draft")
            session.press("Something else")
            session.ipc("open", conversation)
            session.wait(lambda: session.shell_state().get("continuing") == conversation, "the conversation again")
            if check:
                assert session.ipc("draft") == "Half a thought", session.ipc("draft")
            session.screenshot("conversation-draft-kept.png")
            session.ipc("compose")
            session.wait(lambda: session.shell_state().get("continuing") == "", "the new conversation again")
            if check:
                assert session.ipc("draft") == "Something else", session.ipc("draft")
            session.press("-k", "Escape")
            session.wait(lambda: not session.shell_state().get("composing"), "the box to close")

            # ---- a failed answer: Try again and Edit ----------------------------
            session.ipc("ask", "Connect my printer")
            failed = session.finished("Connect my printer")
            assert failed["status"] == "failed", failed
            session.wait(lambda: session.shell_state().get("turn") == "failed", "the failed reply")
            session.screenshot("reply-failed.png")
            if check:
                session.click_item("assistantRetry")
                again = session.wait(lambda: (lambda t: t if t and t["id"] != failed["id"]
                                              and t["status"] == "failed" else None)(session.turn()),
                                     "the question asked again")
                assert again["prompt"] == "Connect my printer", again
                assert again["conversation"] == failed["conversation"], (again, failed)
                session.wait(lambda: session.shell_state().get("turn") == "failed", "the second failed reply")
                session.click_item("assistantEditQuestion")
                session.wait(lambda: session.item("assistantReplyField").get("focus"), "the field with the question")
                assert session.ipc("draft") == "Connect my printer", session.ipc("draft")
                session.screenshot("reply-failed-editing.png")
            session.ipc("close")

            # ---- a widget on the bar is not offered again ------------------------
            session.ipc("ask", "Create a CPU temperature widget")
            made = session.finished("Create a CPU temperature widget")
            assert made["plugins"], made
            session.wait(lambda: session.shell_state().get("turn") == "completed", "the widget's reply")
            if check:
                session.click_item("assistantAddWidget")
                session.wait(lambda: session.item("assistantWidgetOnBar").get("visible"), "On the bar")
                assert not session.item("assistantAddWidget").get("visible")
            session.screenshot("reply-widget.png")

            if check:
                errors = [line for line in session.log().splitlines() if OVERLAY.QML_ERRORS.search(line)]
                assert not errors, "\n".join(errors)
            print("Whiz's streamed answer while he works, the steps toggle, drafts per conversation, "
                  "Try again and Edit on a failed answer, and a widget already on the bar passed")
        finally:
            session.stop()


if __name__ == "__main__":
    if os.geteuid() == 0:
        raise SystemExit(subprocess.call(["setpriv", "--reuid=nobody", "--regid=nobody", "--clear-groups", "--",
                                          sys.executable, __file__, *sys.argv[1:]]))
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    main()
