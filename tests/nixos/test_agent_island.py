"""Tests for the island's Claude Code and Codex scripts and its camera mark:
desktop/quickshell/scripts/agent-hook.py, agent-connect.py and camera-watch.py."""
from __future__ import annotations

import importlib.util
import io
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import threading
import unittest
from contextlib import redirect_stdout

ROOT = Path(__file__).resolve().parents[2]
SCRIPTS = ROOT / "desktop/quickshell/scripts"


def load(name: str):
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), SCRIPTS / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


HOOK = load("agent-hook")
CONNECT = load("agent-connect")
CAMERA = load("camera-watch")


class Request(unittest.TestCase):
    def test_hidden_characters_are_written_out(self):
        self.assertEqual(HOOK.clear("rm\u202e x\x1b[2K\n\tok", 100), ("rm\\u{202e} x\\u{1b}[2K\n\tok", False))
        self.assertEqual(HOOK.clear("abc", 2), ("ab", True))
        self.assertEqual(HOOK.clear(None, 2), ("", False))

    def test_a_command_shows_everything_it_does(self):
        asked = HOOK.request("Bash", {"command": "make", "description": "Build", "timeout": 5,
                                      "dangerouslyDisableSandbox": True})
        self.assertEqual((asked["kind"], asked["text"], asked["note"], asked["cut"]), ("command", "make", "Build", False))
        self.assertIn("dangerouslyDisableSandbox", asked["rest"])
        self.assertNotIn("rest", HOOK.request("Bash", {"command": "make", "dangerouslyDisableSandbox": False}))

    def test_what_is_too_long_to_read_says_so(self):
        self.assertTrue(HOOK.request("Bash", {"command": "x" * 16001})["cut"])
        self.assertTrue(HOOK.request("Write", {"file_path": "/a", "content": "x" * 6001})["cut"])
        self.assertTrue(HOOK.request("MultiEdit", {"file_path": "/a", "edits": [{"old_string": "a", "new_string": "b"}] * 13})["cut"])
        self.assertTrue(HOOK.request("mcp__x__y", {"a": "x" * 20000})["cut"])

    def test_a_change_shows_both_sides_and_whether_it_is_everywhere(self):
        asked = HOOK.request("Edit", {"file_path": "/a", "old_string": "one", "new_string": "two", "replace_all": True})
        self.assertEqual(asked["edits"], [{"before": "one", "after": "two"}])
        self.assertIn("replace_all", asked["rest"])

    def test_questions(self):
        given = {"questions": [{"question": "Which?", "header": "H", "multiSelect": True,
                                "options": [{"label": "A", "description": "first"}, {"label": "B"}]}]}
        asked = HOOK.request("AskUserQuestion", given)
        self.assertEqual(asked["kind"], "questions")
        self.assertEqual([option["id"] for option in asked["questions"][0]["options"]], ["A", "B"])
        self.assertEqual(HOOK.request("AskUserQuestion", {"questions": [{"question": "Say it"}]})["kind"], "elsewhere")
        self.assertEqual(HOOK.request("ExitPlanMode", {"plan": "x"})["kind"], "plan")


class Decision(unittest.TestCase):
    bash = {"tool_name": "Bash", "tool_input": {"command": "make"}}
    ask = {"tool_name": "AskUserQuestion", "tool_input": {"questions": [{"question": "Which?", "options": []}]}}

    def test_only_a_clear_answer_decides(self):
        said = HOOK.decision("claude", self.bash, {"answer": "allow"})
        self.assertEqual(said["hookSpecificOutput"]["decision"], {"behavior": "allow"})
        self.assertEqual(HOOK.decision("codex", self.bash, {"answer": "deny"})["hookSpecificOutput"]["decision"]["behavior"], "deny")
        for reply in (None, [], {}, {"answer": "yes"}, {"answer": ""}, {"answer": True}):
            self.assertIsNone(HOOK.decision("claude", self.bash, reply), reply)

    def test_a_question_is_never_just_allowed(self):
        self.assertIsNone(HOOK.decision("claude", self.ask, {"answer": "allow"}))
        self.assertIsNone(HOOK.decision("claude", {"tool_name": "ExitPlanMode"}, {"answer": "allow"}))
        self.assertIsNone(HOOK.decision("claude", self.ask, {"answer": "choose", "answers": {"Other?": "A"}}))
        self.assertIsNone(HOOK.decision("claude", self.ask, {"answer": "choose", "answers": {"Which?": ""}}))
        self.assertIsNone(HOOK.decision("claude", self.bash, {"answer": "choose", "answers": {}}))
        said = HOOK.decision("claude", self.ask, {"answer": "choose", "answers": {"Which?": "A"}})
        self.assertEqual(said["hookSpecificOutput"]["decision"]["updatedInput"]["answers"], {"Which?": "A"})

    def test_an_answer_in_its_own_window_counts(self):
        self.assertEqual(HOOK.answered_there({"status": "busy"}, False), (False, False))
        self.assertEqual(HOOK.answered_there({"status": "waiting"}, False), (False, True))
        self.assertEqual(HOOK.answered_there({"status": "busy"}, True), (True, True))
        self.assertEqual(HOOK.answered_there({}, True), (False, True), "not known is not answered")


class Processes(unittest.TestCase):
    def setUp(self):
        self.proc = Path(self.enterContext(tempfile.TemporaryDirectory()))

    def process(self, pid: int, parent: int, name: str, *words: str):
        folder = self.proc / str(pid)
        folder.mkdir()
        (folder / "stat").write_text(f"{pid} ({name}) S {parent} 0")
        (folder / "comm").write_text(name + "\n")
        (folder / "cmdline").write_bytes(b"\0".join(word.encode() for word in (name, *words)) + b"\0")

    def test_the_agent_among_its_parents(self):
        self.process(5, 1, "kitty")
        self.process(8, 5, "we) ird")
        self.process(9, 8, "claude", "--resume")
        self.process(10, 9, "sh", "-c", "x")
        self.assertEqual(HOOK.ancestors(10, str(self.proc)), [10, 9, 8, 5])
        self.assertEqual(HOOK.agent_pid("claude", [10, 9, 8, 5], str(self.proc)), 9)
        self.assertEqual(HOOK.agent_pid("codex", [10, 9], str(self.proc)), 0)
        self.assertFalse(HOOK.one_shot("claude", 9, str(self.proc)))

    def test_a_script_that_asks_once_is_no_session(self):
        self.process(20, 1, "claude", "-p", "hi")
        self.process(21, 1, "codex", "exec", "hi")
        self.process(22, 1, "codex", "-p", "work")
        self.assertTrue(HOOK.one_shot("claude", 20, str(self.proc)))
        self.assertTrue(HOOK.one_shot("codex", 21, str(self.proc)))
        self.assertFalse(HOOK.one_shot("codex", 22, str(self.proc)), "that is a profile")

    def test_who_has_a_camera_open(self):
        dev = self.proc / "dev"
        dev.mkdir()
        for name in ("video0", "null"):
            (dev / name).touch()

        def holds(pid: int, name: str, target: str):
            self.process(pid, 1, name)
            (self.proc / str(pid) / "fd").mkdir()
            (self.proc / str(pid) / "fd/3").symlink_to(dev / target)

        holds(30, "bash", "null")
        self.assertEqual(CAMERA.users(str(self.proc), str(dev)), [])
        holds(31, "pipewire", "video0")
        self.assertEqual(CAMERA.users(str(self.proc), str(dev)), ["pipewire"], "it hands the picture to an app")
        holds(32, "zoom", "video0")
        self.assertEqual(CAMERA.users(str(self.proc), str(dev)), ["zoom"])


class Hook(unittest.TestCase):
    """The program as Claude Code starts it, with a stand-in for the shell."""

    def setUp(self):
        self.home = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.told: list[dict[str, object]] = []

    def shell(self, reply: bytes | None):
        server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        server.bind(str(self.home / "cybexos-agents.sock"))
        server.listen()
        server.settimeout(20)

        def serve():
            with server:
                line, _ = server.accept()
                with line:
                    self.told.append(json.loads(line.makefile().readline()))
                    if reply is not None:
                        line.sendall(reply)

        thread = threading.Thread(target=serve)
        thread.start()
        self.addCleanup(thread.join)

    def run_hook(self, agent: str, event: object, **extra: str) -> subprocess.CompletedProcess[str]:
        text = event if isinstance(event, str) else json.dumps(event)
        return subprocess.run([sys.executable, "-I", "-S", str(SCRIPTS / "agent-hook.py"), agent], input=text, text=True,
                              capture_output=True, timeout=30, check=False,
                              env={"HOME": str(self.home), "XDG_RUNTIME_DIR": str(self.home), **extra})

    ask = {"hook_event_name": "PermissionRequest", "session_id": "s", "cwd": "/w", "tool_name": "Bash",
           "tool_input": {"command": "make"}}

    def test_it_brings_back_the_answer(self):
        self.shell(b'{"answer":"allow"}\n')
        # Every desktop with Ask Cybex sets that one for its whole session.
        done = self.run_hook("claude", self.ask, CYBEXOS_ASSISTANT="1")
        self.assertEqual(json.loads(done.stdout)["hookSpecificOutput"]["decision"], {"behavior": "allow"})
        self.assertEqual((self.told[0]["event"], self.told[0]["tool"], self.told[0]["ask"]["text"]), ("PermissionRequest", "Bash", "make"))

    def test_without_an_answer_the_agent_asks_itself(self):
        self.shell(None)
        done = self.run_hook("claude", self.ask)
        self.assertEqual((done.returncode, done.stdout, done.stderr), (0, "", ""))

    def test_nonsense_from_the_shell_is_no_answer(self):
        self.shell(b"allow\n")
        done = self.run_hook("claude", self.ask)
        self.assertEqual((done.returncode, done.stdout, done.stderr), (0, "", ""))

    def test_it_is_never_in_the_way(self):
        for agent, event in (("claude", self.ask), ("claude", "{"), ("claude", "[]"), ("claude", {}), ("other", self.ask),
                             ("claude", {"hook_event_name": "New"})):
            done = self.run_hook(agent, event)
            self.assertEqual((done.returncode, done.stdout, done.stderr), (0, "", ""), event)
        self.assertEqual(self.run_hook("codex", {"hook_event_name": "Stop"}).stdout, "{}\n", "Codex wants JSON there")

    def test_the_shells_own_runs_are_marked(self):
        for name in ("desktop/assistant/cybexos_assistant/server.py", "desktop/quickshell/scripts/note-title.py",
                     "desktop/quickshell/scripts/dictation.py", "desktop/quickshell/scripts/agent-hook.py"):
            self.assertIn('"CYBEXOS_BACKGROUND_AGENT"', (ROOT / name).read_text(), name)

    def test_the_assistants_own_runs_stay_out_of_it(self):
        self.shell(None)
        self.assertEqual(self.run_hook("claude", self.ask, CYBEXOS_BACKGROUND_AGENT="1").stdout, "")
        self.assertEqual(self.told, [])
        self.run_hook("claude", {"hook_event_name": "SessionEnd"})


class Connect(unittest.TestCase):
    def setUp(self):
        self.home = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.environment = {"HOME": str(self.home), "PATH": ""}
        self.claude = self.home / ".claude/settings.json"
        self.codex = self.home / ".codex/hooks.json"
        self.hook = self.home / ".local/share/cybexos/agents/hook"

    def run_it(self, *arguments: str) -> tuple[int, dict[str, dict[str, object]]]:
        out = io.StringIO()
        with redirect_stdout(out):
            code = CONNECT.main(list(arguments), self.environment)
        return code, json.loads(out.getvalue())

    def test_connecting_and_back_leaves_the_settings_as_they_were(self):
        self.claude.parent.mkdir()
        own = {"model": "opus", "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "mine"}]}], "PreCompact": []}, "é": 1}
        text = json.dumps(own, indent=2, ensure_ascii=False) + "\n"
        self.claude.write_text(text)
        self.claude.chmod(0o640)
        code, state = self.run_it("connect", "claude")
        self.assertEqual((code, state["claude"]["connected"], state["codex"]["connected"]), (0, True, False))
        written = json.loads(self.claude.read_text())
        self.assertEqual(written["hooks"]["Stop"][0], own["hooks"]["Stop"][0], "someone's own hook comes first")
        self.assertEqual(set(CONNECT.EVENTS["claude"]) - set(written["hooks"]), set())
        self.assertEqual(self.claude.stat().st_mode & 0o777, 0o640)
        self.assertEqual(self.hook.stat().st_mode & 0o777, 0o700)
        self.assertEqual(self.hook.read_bytes(), (SCRIPTS / "agent-hook.py").read_bytes())
        again = self.claude.read_text()
        self.run_it("connect", "claude")
        self.assertEqual(self.claude.read_text(), again, "twice is once")
        self.run_it("disconnect", "claude")
        self.assertEqual(self.claude.read_text(), text)
        self.assertFalse(self.hook.exists())

    def test_codex_without_hooks_has_no_file_afterwards(self):
        self.codex.parent.mkdir()
        self.run_it("connect", "codex")
        self.assertTrue(CONNECT.connected(json.loads(self.codex.read_text())))
        self.run_it("disconnect", "codex")
        self.assertFalse(self.codex.exists())
        self.run_it("connect")
        self.run_it("disconnect", "codex")
        self.assertTrue(self.hook.exists(), "Claude Code still uses it")

    def test_what_it_cannot_read_it_leaves_alone(self):
        self.claude.parent.mkdir()
        for text in ("{ // mine\n}", "[]", '{"hooks": []}', '{"hooks": {"Stop": 3}}'):
            self.claude.write_text(text)
            code, state = self.run_it("connect", "claude")
            self.assertEqual((code, self.claude.read_text()), (1, text))
            self.assertNotEqual(state["claude"]["error"], "")

    def test_a_link_keeps_pointing_where_it_did(self):
        target = self.home / "dotfiles/claude.json"
        target.parent.mkdir()
        target.write_text("{}\n")
        self.claude.parent.mkdir()
        self.claude.symlink_to(target)
        self.run_it("connect", "claude")
        self.assertTrue(self.claude.is_symlink())
        self.assertTrue(CONNECT.connected(json.loads(target.read_text())))

    def test_an_update_renews_only_what_is_connected(self):
        self.run_it("refresh")
        self.assertFalse(self.hook.exists() or self.claude.exists() or self.codex.exists())
        self.run_it("connect", "claude")
        self.hook.write_text("an older one")
        document = json.loads(self.claude.read_text())
        del document["hooks"]["Interrupt"]
        self.claude.write_text(json.dumps(document))
        self.run_it("refresh")
        self.assertEqual(self.hook.read_bytes(), (SCRIPTS / "agent-hook.py").read_bytes())
        self.assertIn("Interrupt", json.loads(self.claude.read_text())["hooks"])
        self.assertFalse(self.codex.exists())

    def test_open_sessions_come_from_claude_codes_own_list(self):
        code = "open('/proc/self/comm', 'w').write('claude'); print(flush=True); import time; time.sleep(60)"
        running = subprocess.Popen([sys.executable, "-c", code], stdout=subprocess.PIPE)
        self.addCleanup(running.stdout.close)
        self.addCleanup(running.wait)
        self.addCleanup(running.kill)
        folder = self.home / ".claude/sessions"
        folder.mkdir(parents=True)
        known = {"kind": "interactive", "sessionId": "s", "cwd": "/w", "name": "Site", "status": "busy", "statusUpdatedAt": 5}
        (folder / f"{running.pid}.json").write_text(json.dumps(known))
        (folder / f"{os.getpid()}.json").write_text(json.dumps(known))
        (folder / "junk.json").write_text("{")
        running.stdout.readline()
        code, state = self.run_it("sessions", str(running.pid), "999999999", "x")
        self.assertEqual((code, state["alive"]), (0, [running.pid]))
        self.assertEqual([(item["pid"], item["name"], item["status"]) for item in state["sessions"]],
                         [(running.pid, "Site", "busy")], "a number that went to another program is not a session")


if __name__ == "__main__":
    unittest.main()
