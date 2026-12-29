#!/usr/bin/env python3
"""Connect Claude Code and Codex to the island, or take the connection out again.

    agent-connect.py status               one JSON object about both
    agent-connect.py connect claude       add the island's hooks to ~/.claude/settings.json
    agent-connect.py disconnect codex     take them out of ~/.codex/hooks.json
    agent-connect.py refresh              after an update: renew the program they start
    agent-connect.py sessions 123 456     Claude Code's own open sessions, and which of
                                          these processes are still there

Only this file's own entries are ever added, changed or removed; every other
setting and hook stays as it is. A file that can't be read as settings, or that
something else manages, is left alone and says so.
"""
from __future__ import annotations

import importlib.util
import json
import os
from pathlib import Path
import shutil
import sys
import tempfile

SOURCE = Path(__file__).with_name("agent-hook.py")
# A request waits for as long as someone may be away from the desk.
WAIT = 12 * 3600
EVENTS = {
    "claude": {
        "SessionStart": {"async": True}, "UserPromptSubmit": {"async": True}, "PostToolUse": {"async": True},
        "Notification": {"async": True}, "Stop": {"async": True}, "StopFailure": {"async": True},
        "Interrupt": {"async": True}, "SessionEnd": {}, "PermissionRequest": {"timeout": WAIT},
    },
    "codex": {
        "SessionStart": {"async": True}, "UserPromptSubmit": {"async": True}, "PostToolUse": {"async": True},
        "Stop": {}, "Interrupt": {}, "SessionEnd": {}, "PermissionRequest": {"timeout": WAIT},
    },
}


class Refused(Exception):
    pass


def data_home(environment: dict[str, str]) -> Path:
    return Path(environment.get("XDG_DATA_HOME") or Path(environment["HOME"]) / ".local/share")


def hook_path(environment: dict[str, str]) -> Path:
    return data_home(environment) / "cybexos/agents/hook"


def settings_path(agent: str, environment: dict[str, str]) -> Path:
    home = Path(environment["HOME"])
    if agent == "claude":
        return Path(environment.get("CLAUDE_CONFIG_DIR") or home / ".claude") / "settings.json"
    return Path(environment.get("CODEX_HOME") or home / ".codex") / "hooks.json"


def command(agent: str, environment: dict[str, str]) -> str:
    path = str(hook_path(environment))
    quoted = path if all(c.isalnum() or c in "/._-" for c in path) else "'" + path.replace("'", "'\\''") + "'"
    return f"{quoted} {agent}"


def ours(handler: object) -> bool:
    return isinstance(handler, dict) and "cybexos/agents/hook" in str(handler.get("command", ""))


def without(hooks: dict[str, object]) -> dict[str, object]:
    """The hooks with this file's entries taken out, and nothing else changed."""
    kept: dict[str, object] = {}
    for event, groups in hooks.items():
        if not isinstance(groups, list):
            kept[event] = groups
            continue
        remaining = []
        for group in groups:
            handlers = group.get("hooks") if isinstance(group, dict) else None
            if isinstance(handlers, list) and any(map(ours, handlers)):
                others = [handler for handler in handlers if not ours(handler)]
                if others:
                    remaining.append({**group, "hooks": others})
            else:
                remaining.append(group)
        if remaining or not groups:
            kept[event] = remaining
    return kept


def joined(document: dict[str, object], agent: str, environment: dict[str, str]) -> dict[str, object]:
    hooks = document.get("hooks", {})
    if not isinstance(hooks, dict):
        raise Refused("its hooks are not written as this expects")
    hooks = without(hooks)
    for event, options in EVENTS[agent].items():
        groups = hooks.get(event, [])
        if not isinstance(groups, list):
            raise Refused("its hooks are not written as this expects")
        hooks[event] = [*groups, {"hooks": [{"type": "command", "command": command(agent, environment), **options}]}]
    return {**document, "hooks": hooks}


def parted(document: dict[str, object]) -> dict[str, object]:
    hooks = document.get("hooks")
    if not isinstance(hooks, dict):
        return document
    kept = without(hooks)
    result = {**document, "hooks": kept}
    if not kept:
        del result["hooks"]
    return result


def read(path: Path) -> dict[str, object]:
    try:
        text = path.read_text(encoding="utf-8")
    except FileNotFoundError:
        return {}
    except (OSError, UnicodeDecodeError) as error:
        raise Refused(f"{path} can't be read: {error}") from None
    if not text.strip():
        return {}
    try:
        document = json.loads(text)
    except ValueError:
        raise Refused(f"{path} isn't valid JSON") from None
    if not isinstance(document, dict):
        raise Refused(f"{path} isn't written as this expects")
    return document


def write(path: Path, document: dict[str, object]) -> None:
    """Replace the file in one step. A link keeps pointing where it did."""
    target = path.resolve()
    if str(target).startswith("/nix/store/"):
        raise Refused(f"{path} is managed by your own NixOS configuration")
    target.parent.mkdir(parents=True, exist_ok=True)
    try:
        mode = target.stat().st_mode & 0o777
    except FileNotFoundError:
        mode = 0o600
    handle, name = tempfile.mkstemp(dir=target.parent, prefix=f".{target.name}.")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as file:
            file.write(json.dumps(document, indent=2, ensure_ascii=False) + "\n")
            file.flush()
            os.fsync(file.fileno())
        os.chmod(name, mode)
        os.replace(name, target)
    except BaseException:
        Path(name).unlink(missing_ok=True)
        raise


def renew(environment: dict[str, str]) -> None:
    """Put the program the hooks start in place, when it isn't this version already."""
    target = hook_path(environment)
    wanted = SOURCE.read_bytes()
    try:
        if target.read_bytes() == wanted and os.access(target, os.X_OK):
            return
    except OSError:
        pass
    target.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    handle, name = tempfile.mkstemp(dir=target.parent, prefix=".hook.")
    try:
        with os.fdopen(handle, "wb") as file:
            file.write(wanted)
        os.chmod(name, 0o700)
        os.replace(name, target)
    except BaseException:
        Path(name).unlink(missing_ok=True)
        raise


def connected(document: dict[str, object]) -> bool:
    hooks = document.get("hooks")
    return isinstance(hooks, dict) and any(
        ours(handler) for groups in hooks.values() if isinstance(groups, list)
        for group in groups if isinstance(group, dict)
        for handler in (group.get("hooks") if isinstance(group.get("hooks"), list) else []))


def state(agent: str, environment: dict[str, str]) -> dict[str, object]:
    installed = shutil.which(agent, path=environment.get("PATH")) is not None
    try:
        return {"installed": installed, "connected": connected(read(settings_path(agent, environment))), "error": ""}
    except Refused as error:
        return {"installed": installed, "connected": False, "error": str(error)}


def sessions(environment: dict[str, str]) -> list[dict[str, object]]:
    """The sessions Claude Code says are open: those from before the island was
    connected, too. An undocumented file; what doesn't fit is left out."""
    # The two share how a process and its parents are read.
    spec = importlib.util.spec_from_file_location("agent_hook", SOURCE)
    hook = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(hook)
    found = []
    for path in sorted((settings_path("claude", environment).parent / "sessions").glob("*.json")):
        try:
            known = json.loads(path.read_text(encoding="utf-8"))
            pid = int(path.stem)
        except (OSError, ValueError):
            continue
        if not isinstance(known, dict) or known.get("kind") != "interactive" or not known.get("sessionId"):
            continue
        pids = hook.ancestors(pid)
        if hook.agent_pid("claude", [pid]) != pid or hook.one_shot("claude", pid):
            continue
        found.append({"agent": "claude", "session": str(known["sessionId"])[:200], "pid": pid, "pids": pids,
                      "cwd": hook.clear(known.get("cwd"), 1000)[0], "name": hook.clear(known.get("name"), 120)[0],
                      "status": str(known.get("status") or ""), "since": known.get("statusUpdatedAt") or 0})
    return found


def main(arguments: list[str], environment: dict[str, str]) -> int:
    action = arguments[0] if arguments else "status"
    if action == "sessions":
        there = [int(pid) for pid in arguments[1:] if pid.isdigit() and Path(f"/proc/{pid}").exists()]
        print(json.dumps({"sessions": sessions(environment), "alive": there}))
        return 0
    agents = [name for name in arguments[1:] if name in EVENTS] or list(EVENTS)
    problems: dict[str, str] = {}
    if action == "refresh":
        for agent in EVENTS:
            try:
                document = read(settings_path(agent, environment))
                if connected(document):
                    renew(environment)
                    wanted = joined(document, agent, environment)
                    if wanted != document:
                        write(settings_path(agent, environment), wanted)
            except (Refused, OSError) as error:
                problems[agent] = str(error)
    elif action in ("connect", "disconnect"):
        for agent in agents:
            path = settings_path(agent, environment)
            try:
                document = read(path)
                if action == "connect":
                    renew(environment)
                    wanted = joined(document, agent, environment)
                else:
                    wanted = parted(document)
                if action == "disconnect" and agent == "codex" and not wanted and document:
                    # A file of nothing but these hooks: there was none before.
                    path.resolve().unlink()
                elif wanted != document:
                    write(path, wanted)
            except (Refused, OSError) as error:
                problems[agent] = str(error)
    elif action != "status":
        print(__doc__, file=sys.stderr)
        return 2
    answer = {agent: state(agent, environment) for agent in EVENTS}
    if action == "disconnect" and not any(item["connected"] for item in answer.values()):
        hook_path(environment).unlink(missing_ok=True)
    for agent, problem in problems.items():
        answer[agent]["error"] = problem
    print(json.dumps(answer))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:], dict(os.environ)))
