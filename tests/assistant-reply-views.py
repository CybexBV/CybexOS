#!/usr/bin/env python3
"""the assistant's working box and reply in the real shell, with a scripted agent.

The same private headless Sway, shell and assistant service as
tests/assistant-overlay.py (its Session, fake `claude` and virtual pointer),
for what the box shows around one answer:

- the panel opens as the answer streams in, with its latest lines under
  the current step;
- the reply's "N steps" toggle opens the list of the actions taken;
- a reply typed and left (the box closed) is still there when its
  conversation is opened again, and a new conversation has its own;
- a failed answer offers Try again, in the same conversation, and Edit,
  which puts the question back in the field;
- a widget already added says it is on the bar instead of Add to bar;
- a conversation opened from History shows each answer's steps, says which
  answer lost the earlier messages, shows a dropped image's "Attaching…" and
  failed chips as the reply does, and offers Edit and Try again on its
  failed latest answer, asked again in that conversation;
- chips stay with the conversation they were added to: a new conversation
  has none of them, and they are back when theirs is opened again;
- a question the service refuses brings its chips back to its own
  conversation's draft, with its words, and nowhere else;
- asked alongside while the assistant works, the conversation at work stays the one in
  view, and a file dropped on the panel meanwhile waits in its draft;
- Ask Cybex goes without what the new question's draft holds, which keeps
  its chips, also when a new conversation is started again;
- Ask Cybex from a notification (Assistant.askWith) starts a new question
  over the conversation in view, keeps that conversation's draft and puts
  the question after the words already in the new one's field; while the assistant
  works it lands in the working box's own field, with its chip, and what
  was not sent there moves to a new conversation's draft when the answer is ready;
- a stopped answer's many actions wrap inside the card, and its long list
  of steps opens at its first step.

With --screenshots DIR the moments are saved there. --tree PATH runs another
checkout's desktop/ (only for taking "before" pictures; its checks are then
skipped with --capture-only).
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import time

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
    if "stop me" in text:
        # Many steps and a few words, then nothing until it is stopped.
        for number in range(1, 25):
            emit({"type": "assistant", "message": {"content": [
                {"type": "tool_use", "id": f"s{number}", "name": "Read",
                 "input": {"file_path": f"/var/log/app-{number}.log"}}]}})
        reply_start = "I have read the logs so far and found nothing yet."
        emit({"type": "stream_event", "event": {"type": "message_start"}})
        for word in reply_start.split(" "):
            emit({"type": "stream_event", "event": {"type": "content_block_delta",
                                                    "delta": {"type": "text_delta", "text": word + " "}}})
        hold("go-never")
        emit({"type": "result", "subtype": "success", "is_error": False, "result": reply_start,
              "session_id": session})
        continue
    elif "wi-fi" in text:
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
        continue
    elif "printer" in text:
        emit({"type": "result", "subtype": "success", "is_error": True, "session_id": session,
              "result": "Claude Code could not reach the printer service."})
        continue'''


# A conversation from an earlier session, as History stores it: an answer
# with its steps, one the agent gave without the earlier messages, and a
# failed last one.
SEEDED = "c-5eeded0000000001"
SEEDED_FAILED = "Set up the printer in the hall"


def seed_conversation(home):
    now = int(time.time() * 1000)
    turns = [
        {"id": "t-5e01", "prompt": "Why is the fan so loud?", "status": "completed",
         "text": "## The fan follows the CPU\n\nA build was running; it is quiet again now.",
         "startedAt": now - 300000, "finishedAt": now - 290000,
         "steps": [{"label": "Read a file", "detail": "/sys/class/hwmon/hwmon2/fan1_input", "tool": True},
                   {"label": "Ran a command", "detail": "top -bn1", "tool": True}]},
        {"id": "t-5e02", "prompt": "Is it still loud?", "status": "completed",
         "text": "No, it is back to its usual speed.", "contextLost": True,
         "startedAt": now - 200000, "finishedAt": now - 195000, "steps": []},
        {"id": "t-5e03", "prompt": SEEDED_FAILED, "status": "failed",
         "error": "Claude Code could not reach the printer service.", "errorKind": "",
         "startedAt": now - 100000, "finishedAt": now - 98000, "steps": []},
    ]
    folder = home / ".local/state/cybexos/assistant/conversations"
    folder.mkdir(parents=True, mode=0o700)
    (folder / f"{SEEDED}.json").write_text(json.dumps({
        "id": SEEDED, "agent": "claude", "session": "overlay-seeded", "title": "Why is the fan so loud?",
        "createdAt": now - 300000, "updatedAt": now - 98000, "turns": turns}))


# Test-only IPC beside the overlay test's: chips as a drop leaves them.
IPC = ('target: "assistant"'
       '\n        function attach(entry: string): string { return Assistant.attach(JSON.parse(entry)); }'
       '\n        function clearAttachments(): void { Assistant.clearAttachments(); }'
       '\n        function attached(): string { return JSON.stringify(Assistant.attachments.map(item => item.id)); }'
       '\n        function notice(): string { return Assistant.notice; }'
       '\n        function setDraft(text: string): void { Assistant.draft = text; }'
       '\n        function aside(text: string): void { Assistant.send(text, true); }'
       '\n        function drop(url: string): void { Assistant.attachUrls([url]); }'
       '\n        function stop(): void { Assistant.stop(); }'
       '\n        function askWith(question: string, label: string): void {'
       ' Assistant.askWith(question, { kind: "text", label: label, text: label }); }'
       '\n        function asideAttached(): string {'
       ' return JSON.stringify(Assistant.asideAttachments.map(item => item.label)); }'
       '\n        function draftOf(key: string): string { return Assistant.draftOf(key); }'
       '\n        function setDraftOf(key: string, text: string): void { Assistant.setDraftFor(key, text); }'
       '\n        function unattach(key: string, id: string): void {'
       ' Assistant.setAttachmentsOf(key, Assistant.attachmentsOf(key).filter(item => item.id !== id)); }'
       '\n        function parked(key: string): string {'
       ' return JSON.stringify(Assistant.attachmentsOf(key).map(item => item.id)); }')


def fake_claude():
    marker = '\n    # Insert reply-view scenes here'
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
        entry = session.shell / "shell.qml"
        source = entry.read_text()
        assert source.count('target: "assistant"') == 1
        entry.write_text(source.replace('target: "assistant"', IPC, 1))
        seed_conversation(session.home)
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

            # ---- the answer streams in while the assistant works --------------------------
            session.ipc("ask", "Why is my Wi-Fi slow?")
            session.wait(lambda: (lambda t: t if t and t["status"] == "running"
                                  and t["text"].strip().endswith("helps.") else None)(session.turn()),
                         "the streamed answer")
            session.wait(lambda: session.shell_state().get("turn") == "running", "the question at work")
            if check:
                assert session.shell_state().get("workingOpen"), session.shell_state()
            session.wait(lambda: session.item("assistantWorking").get("visible"), "the working box")
            if check:
                preview = session.wait(lambda: (lambda i: i if i.get("visible") else None)(
                    session.item("assistantStream")), "the streamed lines under the step")
                box = session.item("assistantWorking")
                assert preview["height"] <= box["height"], (preview, box)
            session.screenshot("working-streaming.png")

            # ---- asked alongside, and a file dropped on the panel, while the assistant works ----
            at_work = session.turn()["conversation"]
            note = session.base / "note.txt"
            note.write_text("The router is in the hall.\n")
            if check:
                assert session.shell_state().get("continuing") == at_work, session.shell_state()
                (session.base / "go-side").touch()
                session.ipc("aside", "Anything alongside?")
                session.wait(lambda: session.shell_state().get("side") == "completed", "the answer alongside")
                assert session.shell_state().get("continuing") == at_work, session.shell_state()
                session.ipc("drop", "file://" + str(note))
                assert session.ipc("notice") == "Attached to your next question in this conversation.", \
                    session.ipc("notice")
                dropped = json.loads(session.ipc("parked", at_work) or "[]")
                assert len(dropped) == 1, dropped
                assert json.loads(session.ipc("parked", "") or "[]") == [], session.ipc("parked", "")
            # Ask Cybex while the assistant works: the question and its chip land in the
            # working box's own field, the one in view, not in a hidden draft.
            session.ipc("askWith", "Why did this happen: “Wi-Fi dropped”?", "Wi-Fi dropped")
            if check:
                assert session.ipc("asideDraft") == "Why did this happen: “Wi-Fi dropped”?", session.ipc("asideDraft")
                assert json.loads(session.ipc("asideAttached") or "[]") == ["Wi-Fi dropped"], \
                    session.ipc("asideAttached")
                assert session.ipc("draft") == "", session.ipc("draft")
                assert session.shell_state().get("continuing") == at_work, session.shell_state()
                session.wait(lambda: session.item("assistantAsideAttachments").get("visible"),
                             "Ask Cybex's chip in the working box")
                # Asked twice from the same place: one question, one chip.
                session.ipc("askWith", "Why did this happen: “Wi-Fi dropped”?", "Wi-Fi dropped")
                assert session.ipc("asideDraft") == "Why did this happen: “Wi-Fi dropped”?", session.ipc("asideDraft")
                assert json.loads(session.ipc("asideAttached") or "[]") == ["Wi-Fi dropped"], \
                    session.ipc("asideAttached")
            session.screenshot("working-ask-cybex.png")
            (session.base / "go-stream").touch()
            done = session.finished("Why is my Wi-Fi slow?")
            assert done["status"] == "completed", done
            assert len(done["steps"]) == 3, done["steps"]
            session.wait(lambda: session.shell_state().get("turn") == "completed", "the reply")
            if check:
                # The reply is the conversation at work, with the dropped file.
                assert session.shell_state().get("continuing") == at_work, session.shell_state()
                assert json.loads(session.ipc("attached") or "[]") == dropped, session.ipc("attached")
                session.ipc("clearAttachments")
                # Not sent while the assistant worked: Ask Cybex's question and chip wait
                # in a new conversation's draft.
                assert session.ipc("asideDraft") == "", session.ipc("asideDraft")
                assert session.ipc("draftOf", "") == "Why did this happen: “Wi-Fi dropped”?", session.ipc("draftOf", "")
                assert len(json.loads(session.ipc("parked", "") or "[]")) == 1, session.ipc("parked", "")
            for chip in json.loads(session.ipc("parked", "") or "[]"):
                session.ipc("unattach", "", chip)
            session.ipc("setDraftOf", "", "")
            if conversation_at_work := session.shell_state().get("continuing"):
                session.ipc("setDraftOf", conversation_at_work, "")
            session.screenshot("reply-with-steps.png")

            # ---- typing goes to the line, whatever was clicked last ----------------------
            if check:
                session.click_item("assistantCopyReply")
                session.press("Then", "-k", "space", "what")
                assert session.ipc("draft") == "Then what", session.ipc("draft")
                # wtype takes its keyboard along: Sway may leave the window
                # without one, so the line's place in the panel says it.
                assert session.item("assistantField")["localFocus"], session.item("assistantField")
                session.ipc("setDraft", "")

            # ---- the actions taken ---------------------------------------------------
            if check:
                toggle = session.wait(lambda: (lambda i: i if i.get("visible") else None)(
                    session.item("assistantStepsToggle")), "the steps toggle")
                assert not session.item("assistantStepsList").get("visible"), "the list starts collapsed"
                session.click_item("assistantStepsToggle")
                session.wait(lambda: session.item("assistantStepsList").get("visible"), "the steps list")
                assert toggle["height"] > 0
                # They open between the answer and the line, which stays put.
                body, steps, line = session.still("assistantBody", "assistantStepsList", "assistantLine")
                assert body["y"] + body["height"] <= steps["y"] + 1, (body, steps)
                assert steps["y"] + steps["height"] <= line["y"] + 1, (steps, line)
                session.screenshot("reply-steps-open.png")
                session.click_item("assistantStepsToggle")
                session.wait(lambda: not session.item("assistantStepsList").get("visible"), "the list folded")

            # ---- a draft per conversation --------------------------------------
            conversation = done["conversation"]
            session.click_item("assistantField")
            session.wait(lambda: session.item("assistantField").get("focus"), "the reply field's keyboard")
            session.press("Half a thought")
            session.ipc("close")
            session.wait(lambda: not session.item("assistantField").get("visible"), "the box to close")
            # A new conversation has its own, empty draft.
            session.ipc("compose")
            session.wait(lambda: (lambda s: s.get("composing") and s.get("continuing") == "")(
                session.shell_state()), "a new conversation")
            if check:
                assert session.ipc("draft") == "", session.ipc("draft")
            session.press("Something else")
            # A chip for the new question, which Ask Cybex below does not take.
            kept_chip = session.ipc("attach", json.dumps({"kind": "file", "label": "note.txt", "path": str(note)}))
            assert kept_chip, kept_chip
            session.ipc("open", conversation)
            session.wait(lambda: session.shell_state().get("continuing") == conversation, "the conversation again")
            if check:
                assert session.ipc("draft") == "Half a thought", session.ipc("draft")
            session.screenshot("conversation-draft-kept.png")
            # Ask Cybex over that conversation: a new question, not this
            # conversation's, after the words the new one's field holds.
            session.ipc("askWith", "Why did this happen: “Disk full”?", "Disk full")
            if check:
                session.wait(lambda: (lambda s: s.get("composing") and s.get("continuing") == "")(
                    session.shell_state()), "Ask Cybex's new question")
                assert session.ipc("draft") == "Something else\n\nWhy did this happen: “Disk full”?", \
                    session.ipc("draft")
                assert session.ipc("draftOf", conversation) == "Half a thought", session.ipc("draftOf", conversation)
                chips = json.loads(session.ipc("attached") or "[]")
                assert len(chips) == 2 and chips[0] == kept_chip, chips
            else:
                time.sleep(1)
            session.screenshot("composer-ask-cybex.png")
            for chip in json.loads(session.ipc("parked", "") or session.ipc("attached") or "[]"):
                if chip != kept_chip:
                    session.ipc("unattach", "", chip)
            session.ipc("setDraftOf", "", "Something else")
            session.ipc("setDraftOf", conversation, "Half a thought")
            session.ipc("open", conversation)
            session.wait(lambda: session.shell_state().get("continuing") == conversation, "the conversation once more")
            session.ipc("compose")
            session.wait(lambda: session.shell_state().get("continuing") == "", "the new conversation again")
            if check:
                assert session.ipc("draft") == "Something else", session.ipc("draft")
            session.press("-k", "Escape")
            session.wait(lambda: not session.shell_state().get("composing"), "the box to close")

            # ---- a failed answer: Try again and Edit ----------------------------
            # Asked from elsewhere, it carries nothing of the new question's
            # draft, which keeps its words and chip.
            session.ipc("ask", "Connect my printer")
            failed = session.finished("Connect my printer")
            assert failed["status"] == "failed", failed
            session.wait(lambda: session.shell_state().get("turn") == "failed", "the failed reply")
            if check:
                assert json.loads(session.ipc("parked", "") or "[]") == [kept_chip], session.ipc("parked", "")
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
                session.wait(lambda: session.item("assistantField").get("focus"), "the field with the question")
                assert session.ipc("draft") == "Connect my printer", session.ipc("draft")
                session.screenshot("reply-failed-editing.png")
            session.ipc("close")

            # ---- a conversation from History -----------------------------------
            session.ipc("open", SEEDED)
            session.wait(lambda: (lambda s: s.get("composing") and s.get("continuing") == SEEDED)(
                session.shell_state()), "the stored conversation")
            pending = session.ipc("attach", json.dumps({"kind": "image", "label": "holiday.png",
                                                        "status": "pending"}))
            broken = session.ipc("attach", json.dumps({"kind": "image", "label": "scan.heic", "status": "failed"}))
            if check:
                assert pending and broken, (pending, broken)
                session.wait(lambda: session.item("assistantConversationContextLost").get("visible"),
                             "the lost-context line")
                session.wait(lambda: session.item(f"assistantAttachment_{pending}").get("visible"),
                             "the image still attaching")
                session.wait(lambda: session.item(f"assistantAttachment_{broken}").get("visible"),
                             "the image that could not be attached")
                session.click_item("assistantStepsToggle")
                session.wait(lambda: session.item("assistantStepsList").get("visible"), "the answer's steps")
                session.wait(lambda: session.item("assistantConversationRetry").get("visible"), "Try again")
            session.screenshot("conversation-steps-retry.png")

            # ---- chips stay with the conversation they were added to -------------
            if check:
                session.ipc("compose")
                session.wait(lambda: (lambda s: s.get("composing") and s.get("continuing") == "")(
                    session.shell_state()), "a new conversation")
                attached = json.loads(session.ipc("attached") or "[]")
                assert pending not in attached and broken not in attached, attached
                # Starting a new conversation again keeps that draft's chip.
                assert kept_chip in attached, attached
                assert not session.item(f"assistantAttachment_{pending}").get("visible")
                session.ipc("open", SEEDED)
                session.wait(lambda: session.shell_state().get("continuing") == SEEDED, "the stored conversation again")
                session.wait(lambda: {pending, broken} <= set(json.loads(session.ipc("attached") or "[]")),
                             "its chips back with it")
                session.wait(lambda: session.item(f"assistantAttachment_{pending}").get("visible"),
                             "its image still attaching")
            session.ipc("clearAttachments")
            if check:
                session.wait(lambda: not session.item(f"assistantAttachment_{pending}").get("visible"),
                             "the chips gone")
                session.click_item("assistantConversationEdit")
                session.wait(lambda: session.ipc("draft") == SEEDED_FAILED, "the question back in the field")
                session.click_item("assistantConversationRetry")
                again = session.wait(lambda: (lambda t: t if t and t["prompt"] == SEEDED_FAILED
                                              and t["status"] == "failed" else None)(session.turn()),
                                     "the stored question asked again")
                assert again["conversation"] == SEEDED, again
                # Try again leaves the field's words alone, the same words too.
                assert session.ipc("draft") == SEEDED_FAILED, session.ipc("draft")
                session.wait(lambda: session.shell_state().get("turn") == "failed", "its failed reply")
            session.ipc("close")

            # ---- a refused question keeps its chips in its own draft -------------
            if check:
                blob = session.base / "blob.bin"
                blob.write_bytes(bytes(range(256)) * 4)
                session.ipc("open", SEEDED)
                session.wait(lambda: (lambda s: s.get("composing") and s.get("continuing") == SEEDED)(
                    session.shell_state()), "the stored conversation for a refused question")
                session.ipc("setDraft", "")
                chip = session.ipc("attach", json.dumps({"kind": "file", "label": "blob.bin", "path": str(blob)}))
                assert chip, chip
                session.press("Read this file")
                session.press("-k", "Return")
                session.wait(lambda: "Only text files and images" in session.ipc("notice"), "the refusal")
                state = session.shell_state()
                assert state.get("continuing") == SEEDED and state.get("composing"), state
                assert session.ipc("draft") == "Read this file", session.ipc("draft")
                assert json.loads(session.ipc("attached") or "[]") == [chip], session.ipc("attached")
                session.screenshot("conversation-refused-chip.png")
                session.ipc("compose")
                session.wait(lambda: session.shell_state().get("continuing") == "", "a new conversation")
                assert chip not in json.loads(session.ipc("attached") or "[]")
                session.ipc("open", SEEDED)
                session.wait(lambda: session.shell_state().get("continuing") == SEEDED, "the refused one's conversation")
                session.wait(lambda: json.loads(session.ipc("attached") or "[]") == [chip], "the refused chip there")
                session.ipc("clearAttachments")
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

            # ---- a stopped answer: its actions wrap, its steps open at the top ----
            session.ipc("close")
            session.ipc("ask", "Stop me partway, please")
            session.wait(lambda: (lambda t: t if t and t["status"] == "running" and len(t["steps"]) >= 24
                                  and t["text"].strip().endswith("yet.") else None)(session.turn()),
                         "the long question at work")
            session.ipc("stop")
            session.wait(lambda: session.shell_state().get("turn") == "stopped", "the stopped reply")
            if check:
                session.wait(lambda: session.item("assistantRetry").get("visible"), "Try again on the stopped reply")
                card, field = session.still("assistantReply", "assistantLine")
                right = card["x"] + card["width"]
                shown = [name for name in ("assistantRetry", "assistantEditQuestion", "assistantCopyReply",
                                           "assistantHandoff", "assistantStepsToggle")
                         if session.item(name).get("visible")]
                assert len(shown) >= 4, shown
                for name in shown:
                    button = session.item(name)
                    assert button["x"] + button["width"] <= right + 0.5, (name, button, card)
                    assert button["y"] + button["height"] <= field["y"], (name, button, field)
            session.screenshot("reply-stopped-actions.png")
            if check:
                session.click_item("assistantStepsToggle")
                session.wait(lambda: session.item("assistantStepsList").get("visible"), "the long steps list")
                time.sleep(0.8)
                body, steps, line, panel = session.still("assistantBody", "assistantStepsList", "assistantLine",
                                                         "assistantPanel")
                # A long list scrolls in its tray; the panel keeps to the
                # screen and the line to its place.
                assert body["y"] + body["height"] <= steps["y"] + 1 and steps["height"] < 400, (steps, body)
                assert steps["y"] + steps["height"] <= line["y"] + 1 and panel["y"] >= 0, (steps, line, panel)
                assert abs(line["y"] - field["y"]) < 1, (line, field)
            session.screenshot("reply-stopped-steps-open.png")
            # The same answer in its conversation: all its actions, wrapped
            # beside its steps, never over them.
            conversation = session.turn()["conversation"]
            session.ipc("close")
            session.ipc("open", conversation)
            session.wait(lambda: (lambda s: s.get("composing") and s.get("continuing") == conversation)(
                session.shell_state()), "the stopped answer's conversation")
            if check:
                session.wait(lambda: session.item("assistantConversationRetry").get("visible"), "Try again there")
                toggle = session.item("assistantStepsToggle")
                for name in ("assistantConversationRetry", "assistantConversationEdit", "assistantCopyAnswer"):
                    button = session.item(name)
                    assert button.get("visible"), (name, button)
                    assert button["x"] + button["width"] <= toggle["x"] + 0.5, (name, button, toggle)
            session.screenshot("conversation-stopped-actions.png")
            session.ipc("close")

            # ---- the largest text on this screen: the panel keeps to it ------------------------
            session.ipc("setting", "textScale", '"larger"')
            session.ipc("open", SEEDED)
            session.wait(lambda: session.item("assistantThread").get("visible"), "the conversation in large text")
            session.click_item("assistantModelButton")
            if check:
                panel, line, tray, new = session.still("assistantPanel", "assistantLine", "assistantModelPicker",
                                                       "assistantNewButton")
                assert panel["y"] >= 40 and panel["y"] + panel["height"] <= 900, panel
                assert tray["y"] + tray["height"] <= line["y"] + 1 and new["y"] >= panel["y"], (panel, tray, line, new)
                for part in (line, tray, new):
                    assert panel["x"] <= part["x"] and part["x"] + part["width"] <= panel["x"] + panel["width"], part
            session.screenshot("conversation-large-text.png")
            session.ipc("close")

            if check:
                errors = [line for line in session.log().splitlines() if OVERLAY.QML_ERRORS.search(line)]
                assert not errors, "\n".join(errors)
            print("the assistant's streamed answer while the assistant works, the steps toggle, drafts per conversation, "
                  "Try again and Edit on a failed answer, a widget already on the bar, and a conversation from History "
                  "with its steps, lost-context line, chips and Try again, chips per conversation, a refused question's "
                  "chips back in its own draft, an aside and a drop while the assistant works, Ask Cybex without the draft's chips, "
                  "Ask Cybex from a notification over a conversation and while the assistant works, typing after a click, large text, "
                  "and a stopped answer's wrapped actions and long steps, in the reply and its conversation, passed")
        finally:
            session.stop()


if __name__ == "__main__":
    if os.geteuid() == 0:
        raise SystemExit(subprocess.call(["setpriv", "--reuid=nobody", "--regid=nobody", "--clear-groups", "--",
                                          sys.executable, __file__, *sys.argv[1:]]))
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    main()
