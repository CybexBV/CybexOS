#!/usr/bin/env -S python3 -I -S
"""Tell the shell what Claude Code or Codex is doing, and bring back an answer.

Claude Code and Codex start this for their own hook events, with the event as
JSON on standard input. It passes the few things the island shows on to the
shell's socket. A request for permission waits for the person's answer there;
every other event leaves at once.

It must never get in the way of the agent. Without a shell, with an event it
doesn't know or when anything goes wrong, it says nothing and exits 0: no
decision, so the agent asks in its own window as it always does.

A copy of this file runs, from the account's own data folder (agent-connect.py),
so what Claude Code and Codex start stays the same across updates.
"""
from __future__ import annotations

import json
import os
import socket
import sys
import unicodedata
import zlib

EVENTS = frozenset({"SessionStart", "SessionEnd", "UserPromptSubmit", "PostToolUse", "PermissionRequest",
                    "Notification", "Stop", "StopFailure", "Interrupt"})
AGENTS = ("claude", "codex")
MOST_INPUT = 8 << 20
# What is asked is shown in full or can't be allowed from the island at all.
MOST_COMMAND = 16000
MOST_EDIT = 6000
MOST_TEXT = 600


def clear(text: object, most: int) -> tuple[str, bool]:
    """The text as it can safely be read, and whether it was cut short.

    A command can hide what it does behind characters that show as nothing or
    turn the line around; those are written out.
    """
    source = text if isinstance(text, str) else ""
    shown = "".join(
        character if character in "\n\t" or unicodedata.category(character) not in ("Cc", "Cf", "Co", "Cs", "Zl", "Zp")
        else f"\\u{{{ord(character):x}}}" for character in source[:most])
    return shown, len(source) > most


def ancestors(pid: int, proc: str = "/proc") -> list[int]:
    """The processes this one runs in, nearest first: the agent, its shell, the terminal."""
    found: list[int] = []
    while pid > 1 and len(found) < 24:
        found.append(pid)
        try:
            with open(f"{proc}/{pid}/stat", encoding="utf-8", errors="replace") as stat:
                pid = int(stat.read().rpartition(")")[2].split()[1])
        except (OSError, ValueError, IndexError):
            break
    return found


def agent_pid(agent: str, pids: list[int], proc: str = "/proc") -> int:
    """The agent's own process among these, or 0."""
    for pid in pids:
        try:
            with open(f"{proc}/{pid}/comm", encoding="utf-8", errors="replace") as name:
                if agent in name.read().lower():
                    return pid
        except OSError:
            continue
    return 0


def one_shot(agent: str, pid: int, proc: str = "/proc") -> bool:
    """A script asked one question (`claude -p`, `codex exec`): nobody's session to follow."""
    try:
        with open(f"{proc}/{pid}/cmdline", "rb") as line:
            words = line.read().split(b"\0")[1:]
    except OSError:
        return False
    return any(word in ((b"-p", b"--print") if agent == "claude" else (b"exec", b"e")) for word in words)


def known_session(pid: int, session: str, home: str) -> dict[str, object]:
    """What Claude Code itself writes down about this session. It is not a
    documented file, so without it everything still works, only less promptly."""
    try:
        with open(os.path.join(home, "sessions", f"{pid}.json"), encoding="utf-8") as file:
            known = json.load(file)
    except (OSError, ValueError):
        return {}
    return known if isinstance(known, dict) and known.get("sessionId") == session else {}


def about(tool: object, given: object) -> str:
    """The same for a request and for the tool's run after it was allowed."""
    if tool == "AskUserQuestion" and isinstance(given, dict):
        given = given.get("questions")
    return f"{zlib.crc32(json.dumps([tool, given], sort_keys=True).encode()):08x}"


def others(data: dict[str, object], shown: set[str]) -> dict[str, object]:
    """What else is in the request, such as every place in a file or no sandbox."""
    rest = {name: value for name, value in data.items() if name not in shown and value not in (None, False, "")}
    return {"rest": clear(", ".join(f"{name}: {json.dumps(value, ensure_ascii=False)}" for name, value in rest.items()),
                          MOST_TEXT)[0]} if rest else {}


def request(tool: str, given: object) -> dict[str, object]:
    """What the island shows of a request, by the kind of thing that is asked."""
    data = given if isinstance(given, dict) else {}
    note = clear(data.get("description"), MOST_TEXT)[0]
    if tool == "AskUserQuestion":
        questions = []
        whole = True
        for item in data.get("questions") or []:
            options = item.get("options") if isinstance(item, dict) else None
            if not isinstance(options, list) or not options or not isinstance(item.get("question"), str):
                whole = False
                break
            questions.append({
                "id": item["question"],
                "question": clear(item["question"], 2000)[0],
                "header": clear(item.get("header"), 60)[0],
                "many": item.get("multiSelect") is True,
                "options": [{"id": str(option.get("label", "")), "label": clear(option.get("label"), 300)[0],
                             "note": clear(option.get("description"), MOST_TEXT)[0]}
                            for option in options if isinstance(option, dict)],
            })
        return {"kind": "questions" if questions and whole else "elsewhere", "questions": questions}
    if tool == "ExitPlanMode":
        return {"kind": "plan"}
    if isinstance(data.get("command"), str):
        text, cut = clear(data["command"], MOST_COMMAND)
        return {"kind": "command", "text": text, "note": note, "cut": cut,
                **others(data, {"command", "description", "timeout", "run_in_background"})}
    path = data.get("file_path") or data.get("notebook_path")
    if isinstance(path, str) and path:
        edits = data.get("edits") if isinstance(data.get("edits"), list) else [data]
        parts = []
        cut = len(edits) > 12
        for edit in edits[:12]:
            if not isinstance(edit, dict):
                continue
            before, one = clear(edit.get("old_string"), MOST_EDIT)
            after, two = clear(edit.get("new_string", edit.get("content", edit.get("new_source"))), MOST_EDIT)
            cut = cut or one or two
            if before or after:
                parts.append({"before": before, "after": after})
        return {"kind": "file", "path": clear(path, 1000)[0], "edits": parts, "cut": cut or len(path) > 1000,
                **others(data, {"file_path", "notebook_path", "edits", "old_string", "new_string", "content", "new_source"})}
    if isinstance(data.get("url"), str):
        text, cut = clear(data["url"], 4000)
        return {"kind": "address", "text": text, "note": clear(data.get("prompt"), MOST_TEXT)[0], "cut": cut}
    try:
        whole_input = json.dumps(data, indent=2, ensure_ascii=False)
    except (TypeError, ValueError):
        whole_input = ""
    text, cut = clear(whole_input if data else "", MOST_COMMAND)
    return {"kind": "tool", "text": text, "note": note, "cut": cut}


def message(agent: str, data: dict[str, object], pids: list[int], pid: int, known: dict[str, object]) -> dict[str, object]:
    event = str(data["hook_event_name"])
    told: dict[str, object] = {
        "v": 1, "agent": agent, "event": event, "session": str(data.get("session_id") or "")[:200],
        "pid": pid, "pids": pids, "cwd": clear(data.get("cwd"), 1000)[0], "name": clear(known.get("name"), 120)[0],
        # A second agent inside this one: its events don't end the turn.
        "inner": bool(data.get("agent_id")),
    }
    if event == "UserPromptSubmit":
        told["prompt"] = clear(data.get("prompt"), MOST_TEXT)[0]
    elif event == "PostToolUse":
        told["about"] = about(data.get("tool_name"), data.get("tool_input"))
    elif event == "Stop":
        told["last"] = clear(data.get("last_assistant_message"), MOST_TEXT)[0]
        # Agents still at work wake it up again; a server left running doesn't.
        told["more"] = any(isinstance(task, dict) and task.get("type") in ("subagent", "workflow", "teammate")
                           for task in data.get("background_tasks") or [])
    elif event == "StopFailure":
        told["last"] = clear(data.get("error_details") or data.get("error"), MOST_TEXT)[0]
    elif event == "Notification":
        told["type"] = str(data.get("notification_type") or "")[:60]
    elif event == "PermissionRequest":
        tool = str(data.get("tool_name") or "")
        told["tool"] = clear(tool, 120)[0]
        told["ask"] = request(tool, data.get("tool_input"))
        told["about"] = about(tool, data.get("tool_input"))
    return told


def decision(agent: str, data: dict[str, object], reply: object) -> dict[str, object] | None:
    """What to print for the shell's answer, or None to leave the question where it is."""
    if not isinstance(reply, dict):
        return None
    chosen: dict[str, object]
    if reply.get("answer") == "allow":
        if data.get("tool_name") in ("AskUserQuestion", "ExitPlanMode"):
            return None
        chosen = {"behavior": "allow"}
    elif reply.get("answer") == "deny":
        chosen = {"behavior": "deny", "message": str(reply.get("message") or "The person said no.")[:500]}
    elif reply.get("answer") == "choose" and agent == "claude" and data.get("tool_name") == "AskUserQuestion":
        given = data.get("tool_input")
        answers = reply.get("answers")
        if not isinstance(given, dict) or not isinstance(answers, dict):
            return None
        asked = {item.get("question") for item in given.get("questions") or [] if isinstance(item, dict)}
        if set(answers) != asked or not all(isinstance(value, str) and value for value in answers.values()):
            return None
        chosen = {"behavior": "allow", "updatedInput": {**given, "answers": answers}}
    else:
        return None
    return {"hookSpecificOutput": {"hookEventName": "PermissionRequest", "decision": chosen}}


def answered_there(state: dict[str, object], waited: bool) -> tuple[bool, bool]:
    """Whether Claude Code's own question was answered in its window meanwhile:
    it was waiting, and isn't any more."""
    waiting = state.get("status") == "waiting"
    return waited and bool(state) and not waiting, waited or waiting


def main() -> int:
    agent = sys.argv[1] if len(sys.argv) > 1 else ""
    # Ask Cybex, note titles and dictation run the same programs for the shell.
    if agent not in AGENTS or os.environ.get("CYBEXOS_BACKGROUND_AGENT"):
        return 0
    data = json.loads(sys.stdin.buffer.read(MOST_INPUT))
    if not isinstance(data, dict) or data.get("hook_event_name") not in EVENTS:
        return 0
    event = data["hook_event_name"]
    if agent == "codex" and event == "Stop":
        print("{}", flush=True)
    runtime = os.environ.get("XDG_RUNTIME_DIR")
    if not runtime:
        return 0
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as shell:
        shell.settimeout(0.5)
        shell.connect(os.path.join(runtime, "cybexos-agents.sock"))
        pids = ancestors(os.getppid())
        pid = agent_pid(agent, pids)
        if one_shot(agent, pid):
            return 0
        home = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(os.environ.get("HOME", ""), ".claude")
        session = str(data.get("session_id") or "")

        def known() -> dict[str, object]:
            return known_session(pid, session, home) if agent == "claude" else {}

        told = message(agent, data, pids, pid, known())
        shell.sendall(json.dumps(told, ensure_ascii=True).encode() + b"\n")
        if event != "PermissionRequest":
            # It hangs up once it has read this.
            shell.recv(1)
            return 0
        # Until it is answered, here or in the agent's own window. The shell
        # hears the line close, and takes its card away.
        shell.settimeout(0.7)
        heard = b""
        waited = False
        while b"\n" not in heard and len(heard) < 1 << 20:
            try:
                part = shell.recv(65536)
            except TimeoutError:
                done, waited = answered_there(known(), waited)
                if done or os.getppid() == 1:
                    return 0
                continue
            if not part:
                return 0
            heard += part
    answer = decision(agent, data, json.loads(heard.partition(b"\n")[0]))
    if answer is not None:
        print(json.dumps(answer), flush=True)
    return 0


if __name__ == "__main__":
    try:
        code = main()
    except Exception:  # noqa: BLE001 - see above: never in the way
        code = 0
    # Nothing left to flush can fail loudly in the agent's window.
    try:
        sys.stdout.flush()
    except OSError:
        pass
    os._exit(code)
