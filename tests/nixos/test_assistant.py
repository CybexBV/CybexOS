"""The Cybex OS Assistant service against fake agent CLIs and speech-dispatcher.

No model is ever called: `claude` and `codex` are small scripts speaking the
same stream-json control protocol and app-server JSON-RPC as the real CLIs.
"""

import asyncio
import contextlib
import datetime
import json
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile
import textwrap
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "desktop" / "assistant"))

from cybexos_assistant import auth, policy, prompt  # noqa: E402
from cybexos_assistant.codex import review_decision  # noqa: E402
from cybexos_assistant.protocol import encode, iter_lines, parse_json  # noqa: E402
from cybexos_assistant.server import RENEW_QUIET, RESTARTED, Server  # noqa: E402
from cybexos_assistant.turn import Turn  # noqa: E402


FAKE_CLAUDE = r'''
import json, os, sys, time
from pathlib import Path

signed_out = Path(os.environ['HOME']) / 'signed-out-claude'
if sys.argv[1:] == ['auth', 'status']:
    print('private-account-details', file=sys.stderr)
    if signed_out.exists() and signed_out.read_text() == 'hang':
        time.sleep(60)
    sys.exit(2 if signed_out.exists() and signed_out.read_text() == 'error' else int(signed_out.exists()))
if sys.argv[1:] == ['auth', 'login']:
    signed_out.unlink(missing_ok=True)
    sys.exit(0)

log = Path(os.environ["FAKE_LOG"])
with log.open("a") as stream:
    stream.write(json.dumps({"agent": "claude", "argv": sys.argv[1:]}) + "\n")
args = sys.argv[1:]
home = Path(os.environ["HOME"])
if "--resume" in args:
    session = args[args.index("--resume") + 1]
else:
    # A new session each time: sess-1, sess-2, …
    counter = home / ".fake-claude-sessions"
    number = int(counter.read_text()) + 1 if counter.exists() else 1
    counter.write_text(str(number))
    session = f"sess-{number}"
if session == "gone":
    sys.stderr.write("No conversation found with session ID: gone\n")
    sys.exit(1)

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
          "request": {"subtype": "can_use_tool", "tool_name": tool, "input": tool_input, "tool_use_id": "tu"}})
    while True:
        message = read()
        if message.get("type") == "control_response" and message["response"]["request_id"] == request_id:
            return message["response"]["response"]

def say(text):
    emit({"type": "stream_event", "event": {"type": "message_start"}})
    emit({"type": "stream_event", "event": {"type": "content_block_delta",
                                            "delta": {"type": "text_delta", "text": text}}})

def finish(text, error=False):
    emit({"type": "result", "subtype": "success" if not error else "error_during_execution",
          "is_error": error, "result": text, "session_id": session})

emit({"type": "system", "subtype": "init", "session_id": session})
while True:
    message = read()
    if message.get("type") != "user":
        continue
    content = message["message"]["content"]
    text = content[0]["text"]
    if text.endswith("echo me"):
        finish(text)
    elif "routine report" in text:
        finish("ATTENTION: yes\nThe SSD firmware update is waiting.")
    elif "bash" in text:
        answer = ask("r1", "Bash", {"command": "rm -rf ~/x"})
        say("allowed" if answer["behavior"] == "allow" else "denied")
        finish("")
    elif "always" in text:
        first = ask("r1", "Bash", {"command": "touch ~/y"})
        second = ask("r2", "Bash", {"command": "touch ~/y"})
        finish(first["behavior"] + "/" + second["behavior"])
    elif "other tool" in text:
        finish(ask("r1", "mcp__example__action", {"value": 1})["behavior"])
    elif "refuse" in text:
        first = ask("r1", "Bash", {"command": "sudo nixos-rebuild switch"})
        second = ask("r2", "Bash", {"command": "touch ~/y"})
        finish(first["behavior"] + "/" + second["behavior"])
    elif "edit" in text:
        target = home / ("notes.txt" if "ordinary" in text else ".config/cybexos/shell.json")
        answer = ask("r1", "Edit", {"file_path": str(target), "old_string": "a", "new_string": "b"})
        if answer["behavior"] == "allow":
            target.write_text('{"bar": "transparent"}\n')
        finish("edited")
    elif "plugin" in text:
        target = home / ".local/share/cybexos/plugins/personal.cputemp/manifest.json"
        answer = ask("r1", "Write", {"file_path": str(target), "content": "{}"})
        if answer["behavior"] == "allow":
            target.parent.mkdir(parents=True)
            target.write_text(json.dumps({"id": "personal.cputemp", "name": "CPU temperature"}))
        finish("widget")
    elif "stage" in text:
        Path(os.environ["CYBEXOS_ASSISTANT_STATUS"]).write_text(json.dumps({
            "transaction": "b" * 32, "state": "ready", "phase": "Built and checked",
            "changes": "obsidian: + 1.9.12", "reviewToken": "c" * 64}))
        answer = ask("r1", "Bash", {"command": "cybex update apply " + "b" * 32 + " " + "c" * 64})
        finish("applied" if answer["behavior"] == "allow" else "not applied")
    elif "hang" in text:
        say("working")
        while True:
            message = read()
            if message.get("type") == "control_request" and message["request"]["subtype"] == "interrupt":
                emit({"type": "control_response",
                      "response": {"subtype": "success", "request_id": message["request_id"]}})
                finish("", error=True)
                break
    elif "crash" in text:
        sys.stderr.write("boom: the fake crashed\n")
        sys.stderr.flush()
        sys.exit(3)
    elif "auth" in text:
        finish("Invalid API key · Please run /login", error=True)
    elif "image" in text:
        images = [block for block in content if block.get("type") == "image"]
        finish("image:" + (images[0]["source"]["media_type"] if images else "none"))
    else:
        say("Hello ")
        emit({"type": "stream_event", "event": {"type": "content_block_delta",
                                                "delta": {"type": "text_delta", "text": "world"}}})
        finish("Hello world")
'''

FAKE_CODEX = r'''
import json, os, sys
from pathlib import Path

signed_out = Path(os.environ['HOME']) / 'signed-out-codex'
plan = Path(os.environ['HOME']) / 'codex-plan'
if sys.argv[1:] == ['login', 'status']:
    # The real one says how it is signed in on stderr, with account details.
    if plan.exists():
        print('Logged in using ' + plan.read_text() + ' - private-account-details', file=sys.stderr)
    sys.exit(int(signed_out.exists()))
if sys.argv[1:] == ['login']:
    signed_out.unlink(missing_ok=True)
    sys.exit(0)

log = Path(os.environ["FAKE_LOG"])
home = Path(os.environ["HOME"])
counter = [100]
thread = ["th-1"]

def emit(message):
    sys.stdout.write(json.dumps(message) + "\n")
    sys.stdout.flush()

def note(entry):
    with log.open("a") as stream:
        stream.write(json.dumps(entry) + "\n")

def read():
    line = sys.stdin.readline()
    if not line:
        sys.exit(0)
    return json.loads(line)

def request(method, params):
    counter[0] += 1
    identifier = counter[0]
    emit({"id": identifier, "method": method, "params": params})
    while True:
        message = read()
        if message.get("id") == identifier and "method" not in message:
            return message.get("result")

def notify(method, params):
    emit({"method": method, "params": params})

def final(text, status="completed"):
    notify("item/started", {"threadId": thread[0], "turnId": "tu-1", "item": {"type": "agentMessage", "id": "m2", "text": ""}})
    notify("item/agentMessage/delta", {"threadId": thread[0], "turnId": "tu-1", "itemId": "m2", "delta": text})
    notify("item/completed", {"threadId": thread[0], "turnId": "tu-1",
                              "item": {"type": "agentMessage", "id": "m2", "text": text, "phase": "final_answer"}})
    notify("turn/completed", {"threadId": thread[0], "turn": {"id": "tu-1", "status": status, "error": None, "items": []}})

note({"agent": "codex", "argv": sys.argv[1:]})
while True:
    message = read()
    method, identifier, params = message.get("method"), message.get("id"), message.get("params") or {}
    note({"method": method, "params": params, "jsonrpc": "jsonrpc" in message})
    if method == "initialize":
        emit({"id": identifier, "result": {"userAgent": "fake", "codexHome": str(home), "platformFamily": "unix", "platformOs": "linux"}})
    elif method == "thread/resume":
        if params["threadId"] == "gone":
            emit({"id": identifier, "error": {"code": -32600, "message": "no rollout found for thread id gone"}})
        else:
            emit({"id": identifier, "result": {"thread": {"id": params["threadId"]}}})
    elif method == "thread/start":
        threads = home / ".fake-codex-threads"
        number = int(threads.read_text()) + 1 if threads.exists() else 1
        threads.write_text(str(number))
        emit({"id": identifier, "result": {"thread": {"id": f"th-{number}"}}})
    elif method == "turn/interrupt":
        emit({"id": identifier, "result": {}})
        notify("turn/completed", {"threadId": thread[0], "turn": {"id": "tu-1", "status": "interrupted", "error": None, "items": []}})
    elif method == "turn/start":
        thread[0] = params["threadId"]
        emit({"id": identifier, "result": {"turn": {"id": "tu-1", "status": "inProgress", "items": []}}})
        text = params["input"][0]["text"]
        notify("turn/started", {"threadId": thread[0], "turn": {"id": "tu-1"}})
        notify("item/started", {"threadId": thread[0], "turnId": "tu-1", "item": {"type": "agentMessage", "id": "m1", "text": ""}})
        notify("item/agentMessage/delta", {"threadId": thread[0], "turnId": "tu-1", "itemId": "m1", "delta": "Let me look."})
        notify("item/completed", {"threadId": thread[0], "turnId": "tu-1",
                                  "item": {"type": "agentMessage", "id": "m1", "text": "Let me look.", "phase": "commentary"}})
        if "command" in text:
            notify("item/started", {"threadId": thread[0], "turnId": "tu-1",
                                    "item": {"type": "commandExecution", "id": "c1", "command": "rm -rf ~/x"}})
            result = request("item/commandExecution/requestApproval",
                             {"threadId": thread[0], "turnId": "tu-1", "itemId": "c1", "command": "rm -rf ~/x",
                              "cwd": str(home), "reason": "Clean up", "startedAtMs": 0, "kind": "command", "environmentId": None})
            final("decision:" + result["decision"])
        elif "refuse" in text:
            notify("item/started", {"threadId": thread[0], "turnId": "tu-1",
                                    "item": {"type": "commandExecution", "id": "c1", "command": "sudo reboot"}})
            result = request("item/commandExecution/requestApproval",
                             {"threadId": thread[0], "turnId": "tu-1", "itemId": "c1", "command": "sudo reboot",
                              "cwd": str(home), "reason": "Restart", "startedAtMs": 0, "kind": "command", "environmentId": None})
            final("decision:" + result["decision"])
        elif "permissions" in text:
            result = request("item/permissions/requestApproval", {
                "threadId": thread[0], "turnId": "tu-1", "reason": "Read project files",
                "permissions": {"network": {"enabled": True}, "fileSystem": {"read": [str(home)]}}})
            final(json.dumps(result))
        elif "edit" in text:
            target = home / ("notes.txt" if "ordinary" in text else ".config/cybexos/shell.json")
            notify("item/started", {"threadId": thread[0], "turnId": "tu-1", "item": {
                "type": "fileChange", "id": "f1", "status": "inProgress",
                "changes": [{"path": str(target), "kind": {"type": "update", "move_path": None}, "diff": "-a\n+b"}]}})
            result = request("item/fileChange/requestApproval",
                             {"threadId": thread[0], "turnId": "tu-1", "itemId": "f1", "startedAtMs": 0})
            if result["decision"] == "accept":
                target.write_text("{}\n")
            final("decision:" + result["decision"])
        elif "elicit" in text:
            result = request("mcpServer/elicitation/request", {"threadId": thread[0], "turnId": "tu-1",
                             "serverName": "x", "mode": "url", "message": "m", "url": "u", "elicitationId": "e", "_meta": None})
            final("elicitation:" + result["action"])
        elif "hang" in text:
            pass
        elif "image" in text:
            images = [item for item in params["input"] if item.get("type") == "localImage"]
            final("image:" + ("yes" if images and Path(images[0]["path"]).exists() else "no"))
        else:
            final("Hi there")
'''


class FakeSpeechd:
    """speech-dispatcher's SSIP, enough for one client."""

    def __init__(self, path, hold=False):
        self.path = path
        self.hold = hold
        self.spoken = []
        self.commands = []
        self.server = None
        self.counter = 0

    async def start(self):
        self.server = await asyncio.start_unix_server(self.handle, path=str(self.path))

    async def stop(self):
        self.server.close()
        await self.server.wait_closed()

    async def handle(self, reader, writer):
        with contextlib.suppress(ConnectionError):
            await self.converse(reader, writer)
        writer.close()

    async def converse(self, reader, writer):
        def send(*lines):
            writer.write(("".join(line + "\r\n" for line in lines)).encode())
        while True:
            raw = await reader.readline()
            if not raw:
                break
            line = raw.decode().rstrip("\r\n")
            self.commands.append(line)
            if line == "SPEAK":
                send("230 OK RECEIVING DATA")
                body = []
                while True:
                    data = (await reader.readline()).decode().rstrip("\r\n")
                    if data == ".":
                        break
                    body.append(data[1:] if data.startswith("..") else data)
                self.counter += 1
                self.spoken.append("\n".join(body))
                send(f"225-{self.counter}", "225 OK MESSAGE QUEUED")
                await writer.drain()
                if not self.hold:
                    await asyncio.sleep(0.01)
                    send(f"701-{self.counter}", "701-1", "701 BEGIN")
                    send(f"702-{self.counter}", "702-1", "702 END")
            elif line == "CANCEL self":
                send("210 OK CANCELED", f"703-{self.counter}", "703-1", "703 CANCELED")
            elif line == "QUIT":
                send("231 HAPPY HACKING")
                await writer.drain()
                break
            else:
                send("208 OK SET")
            await writer.drain()


def short_tempdir():
    # AF_UNIX paths are limited to 108 bytes; keep the socket short.
    base = "/tmp" if os.access("/tmp", os.W_OK) else None
    return tempfile.mkdtemp(prefix="nas-", dir=base)


class Harness:
    def __init__(self, claude=True, codex=True):
        self.root = Path(short_tempdir())
        self.home = self.root / "h"
        self.runtime = self.root / "r"
        self.home.mkdir()
        self.runtime.mkdir(mode=0o700)
        (self.home / ".config/cybexos").mkdir(parents=True)
        (self.home / ".config/cybexos/shell.json").write_text('{"bar": "solid"}\n')
        self.log = self.root / "log.jsonl"
        self.status = self.root / "status.json"
        self.status.write_text(json.dumps({"transaction": "a" * 32, "state": "done"}))
        self.bin = self.root / "bin"
        self.bin.mkdir()
        env = {"HOME": str(self.home), "XDG_RUNTIME_DIR": str(self.runtime), "PATH": os.environ.get("PATH", ""),
               "FAKE_LOG": str(self.log), "CYBEXOS_ASSISTANT_STATUS": str(self.status),
               "CYBEXOS_ASSISTANT_SPEECHD": str(self.runtime / "speechd.sock")}
        for name, source, wanted in (("claude", FAKE_CLAUDE, claude), ("codex", FAKE_CODEX, codex)):
            path = self.bin / name
            path.write_text(f"#!{sys.executable}\n" + textwrap.dedent(source))
            path.chmod(0o755)
            env["CYBEXOS_ASSISTANT_" + name.upper()] = str(path) if wanted else str(self.bin / "absent")
        self.env = env
        self.socket = self.runtime / "cybexos" / "assistant.sock"
        self.state = self.root / "state"
        self.server = None

    async def start(self):
        self.server = Server(self.socket, self.state, home=self.home, env=self.env)
        await self.server.start()
        return self.server

    async def stop(self):
        if self.server is not None:
            await self.server.shutdown()
            self.server = None

    def entries(self):
        if not self.log.exists():
            return []
        return [json.loads(line) for line in self.log.read_text().splitlines() if line]

    def cleanup(self):
        shutil.rmtree(self.root, ignore_errors=True)


class Client:
    def __init__(self):
        self.reader = self.writer = None
        self.notifications = []
        self.results = {}
        self.next_id = 0
        self.task = None

    async def open(self, path):
        self.reader, self.writer = await asyncio.open_unix_connection(str(path))
        self.task = asyncio.create_task(self._read())
        return self

    async def _read(self):
        async for line in iter_lines(self.reader):
            message = parse_json(line)
            if message is None:
                continue
            if "method" in message:
                self.notifications.append(message)
            else:
                self.results[message.get("id")] = message

    async def call(self, method, params=None):
        self.next_id += 1
        identifier = self.next_id
        self.writer.write(encode({"jsonrpc": "2.0", "id": identifier, "method": method, "params": params or {}}))
        await self.writer.drain()
        for _ in range(1000):
            if identifier in self.results:
                return self.results.pop(identifier)
            await asyncio.sleep(0.01)
        raise AssertionError(f"no reply to {method}")

    async def result(self, method, params=None):
        reply = await self.call(method, params)
        if "error" in reply:
            raise AssertionError(f"{method} failed: {reply['error']}")
        return reply["result"]

    async def until(self, predicate, timeout=8.0):
        loop = asyncio.get_running_loop()
        deadline = loop.time() + timeout
        seen = 0
        while loop.time() < deadline:
            while seen < len(self.notifications):
                message = self.notifications[seen]
                seen += 1
                if predicate(message):
                    return message
            await asyncio.sleep(0.01)
        raise AssertionError("timed out; notifications: " + json.dumps(self.notifications[-5:])[:2000])

    async def turn(self, predicate, timeout=8.0, lane="main"):
        message = await self.until(lambda m: m["method"] == "turn.updated" and m["params"].get("lane", "main") == lane
                                   and m["params"]["turn"] is not None and predicate(m["params"]["turn"]), timeout)
        return message["params"]["turn"]

    async def finished(self, timeout=8.0, lane="main"):
        return await self.turn(lambda turn: turn["status"] in ("completed", "stopped", "failed"), timeout, lane)

    async def close(self):
        if self.writer is not None:
            self.writer.close()
            with contextlib.suppress(Exception):
                await self.writer.wait_closed()
        if self.task is not None:
            self.task.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await self.task


class ServiceTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.harness = Harness()
        await self.harness.start()
        self.client = await Client().open(self.harness.socket)

    async def asyncTearDown(self):
        await self.client.close()
        await self.harness.stop()
        self.harness.cleanup()

    async def ask(self, text, **params):
        started = await self.client.result("turn.start", dict({"text": text, "agent": "claude"}, **params))
        return started["turn"]

    def approval_policy(self, value):
        path = self.harness.home / ".config/cybexos/shell.json"
        settings = json.loads(path.read_text())
        settings["assistantApprovalPolicy"] = value
        path.write_text(json.dumps(settings))


class SettingsFileTest(ServiceTest):
    async def test_the_service_reads_the_file_the_shell_writes(self):
        # The shell always writes ~/.config/cybexos/shell.json (Common/Settings.qml),
        # so an XDG_CONFIG_HOME elsewhere must not hide the person's choices.
        await self.client.close()
        await self.harness.stop()
        elsewhere = self.harness.root / "xdg"
        (elsewhere / "cybexos").mkdir(parents=True)
        (elsewhere / "cybexos/shell.json").write_text('{"assistantApprovalPolicy": "always"}')
        self.harness.env["XDG_CONFIG_HOME"] = str(elsewhere)
        self.approval_policy("ask")
        server = await self.harness.start()
        self.assertEqual(server.settings_path, self.harness.home / ".config/cybexos/shell.json")
        self.client = await Client().open(self.harness.socket)
        await self.ask("bash")
        card = (await self.client.turn(lambda turn: turn["approvals"]))["approvals"][0]
        await self.client.result("approval.respond", {"id": card["id"], "decision": "allow"})
        self.assertEqual((await self.client.finished())["text"], "allowed")


class DefaultApprovalTest(ServiceTest):
    async def test_both_agents_allow_commands_without_cards_across_turns(self):
        for agent, text, expected in (("claude", "bash", "allowed"),
                                      ("codex", "command", "decision:accept")):
            for _ in range(2):
                with self.subTest(agent=agent):
                    self.client.notifications.clear()
                    await self.ask(text, agent=agent)
                    done = await self.client.finished()
                    self.assertEqual((done["status"], done["text"]), ("completed", expected))
                    self.assertFalse(any(m["params"]["turn"]["approvals"]
                                         for m in self.client.notifications if m["method"] == "turn.updated"))

    async def test_applying_a_staged_change_does_not_ask_for_tool_permission(self):
        await self.ask("stage obsidian")
        done = await self.client.finished()
        self.assertEqual((done["text"], done["approvals"], done["staged"]), ("applied", [], "b" * 32))

    async def test_ordinary_file_edits_are_allowed_and_undoable_with_both_agents(self):
        for agent in ("claude", "codex"):
            with self.subTest(agent=agent):
                self.client.notifications.clear()
                turn = await self.ask("edit an ordinary file", agent=agent)
                done = await self.client.finished()
                self.assertEqual((done["status"], done["approvals"], done["undo"]),
                                 ("completed", [], ["~/notes.txt"]))
                self.assertTrue((self.harness.home / "notes.txt").exists())
                await self.client.result("turn.undo", {"id": turn["id"]})
                self.assertFalse((self.harness.home / "notes.txt").exists())

    async def test_other_tools_and_codex_permissions_are_allowed_without_cards(self):
        await self.ask("use other tool")
        self.assertEqual((await self.client.finished())["text"], "allow")
        self.client.notifications.clear()
        await self.ask("request permissions", agent="codex")
        done = await self.client.finished()
        self.assertEqual(json.loads(done["text"]), {"permissions": {
            "network": {"enabled": True}, "fileSystem": {"read": [str(self.harness.home)]}}, "scope": "turn"})
        self.assertEqual(done["approvals"], [])

    async def test_invalid_policy_uses_the_default(self):
        for value in (None, False, "unknown"):
            with self.subTest(value=value):
                self.approval_policy(value)
                self.client.notifications.clear()
                await self.ask("bash")
                self.assertEqual((await self.client.finished())["text"], "allowed")

    async def test_default_allows_commands_after_a_service_restart(self):
        await self.ask("bash")
        await self.client.finished()
        await self.client.close()
        await self.harness.stop()
        await self.harness.start()
        self.client = await Client().open(self.harness.socket)
        await self.ask("bash")
        done = await self.client.finished()
        self.assertEqual((done["text"], done["approvals"]), ("allowed", []))

    async def test_always_allow_preserves_refusals_and_cancellation(self):
        turn = Turn("test", "claude", "test", self.harness.home, set(), lambda *args: None)
        for decision in (policy.decide_edit(["/etc/cybexos/release.json"], self.harness.home),
                         policy.decide_command("sudo true"), policy.decide_command("reboot"),
                         policy.decide_command("nixos-rebuild switch")):
            with self.subTest(decision=decision):
                answer, message = await turn.authorize(decision)
                self.assertEqual(answer, "deny")
                self.assertTrue(message)
        turn.stopping = True
        self.assertEqual((await turn.authorize(policy.decide_command("touch ~/notes")))[0], "deny")
        self.assertEqual(turn.snapshot()["approvals"], [])

    async def test_setting_changes_apply_to_the_next_turn_without_a_restart(self):
        self.approval_policy("ask")
        await self.ask("bash")
        card = (await self.client.turn(lambda turn: turn["approvals"]))["approvals"][0]
        await self.client.result("approval.respond", {"id": card["id"], "decision": "allow"})
        await self.client.finished()
        self.approval_policy("always")
        self.client.notifications.clear()
        await self.ask("bash")
        self.assertEqual((await self.client.finished())["text"], "allowed")


class AuthenticationTest(ServiceTest):
    async def test_signed_out_agent_is_detected_before_any_question(self):
        (self.harness.home / 'signed-out-claude').write_text('out')
        hello = await self.client.result('hello')
        self.assertEqual(hello['agents']['claude']['auth'], 'required')
        reply = await self.client.call('turn.start', {'text': 'Keep my question', 'agent': 'claude'})
        self.assertEqual(reply['error']['code'], -32004)
        self.assertIn('Your question has been kept.', reply['error']['message'])
        self.assertIsNone(self.harness.server.turn)
        self.assertEqual(self.harness.entries(), [])
        self.assertNotIn('private-account-details', json.dumps(hello))
        self.assertFalse(self.harness.server.state_path.exists())

    async def test_each_agents_own_login_command_unblocks_questions(self):
        for agent in ('claude', 'codex'):
            marker = self.harness.home / ('signed-out-' + agent)
            marker.write_text('out')
            before = await self.client.result('auth.status')
            self.assertEqual(before['agents'][agent]['auth'], 'required')
            login = await self.client.result('auth.login', {'agent': agent})
            self.assertEqual(login['argv'], [str(self.harness.bin / agent), *auth.LOGIN_ARGS[agent]])
            self.assertEqual(login['cwd'], str(self.harness.home))
            process = await asyncio.create_subprocess_exec(*login['argv'], env=self.harness.env)
            self.assertEqual(await process.wait(), 0)
            after = await self.client.result('auth.status')
            self.assertEqual(after['agents'][agent]['auth'], 'ready')
            self.assertFalse(marker.exists())
        await self.ask('A question after sign-in')
        self.assertEqual((await self.client.finished())['status'], 'completed')

    async def test_a_routine_that_cannot_start_does_not_claim_its_question_was_kept(self):
        (self.harness.home / 'signed-out-claude').write_text('out')
        routine = (await self.client.result('routine.create', {
            'question': 'Check this computer', 'agent': 'claude',
            'schedule': {'kind': 'daily', 'time': '09:00'}}))['routine']
        reply = await self.client.call('routine.run', {'id': routine['id']})
        self.assertEqual(reply['error']['code'], -32004)
        self.assertNotIn('kept', reply['error']['message'])
        last = self.harness.server.routines.get(routine['id'])['last']
        self.assertEqual(last['summary'], 'Sign in to Claude Code before asking the assistant.')

    async def test_automatic_uses_a_signed_in_agent_and_login_validates_its_target(self):
        (self.harness.home / 'signed-out-claude').write_text('out')
        status = await self.client.result('auth.status')
        self.assertEqual(self.harness.server.resolve('auto', status['agents']), 'codex')
        self.assertEqual(self.harness.server.resolve('claude', status['agents']), 'claude')
        invalid = await self.client.call('auth.login', {'agent': '../../bad'})
        self.assertEqual(invalid['error']['code'], -32602)
        self.harness.server.env['CYBEXOS_ASSISTANT_CODEX'] = str(self.harness.bin / 'absent')
        missing = await self.client.call('auth.login', {'agent': 'codex'})
        self.assertEqual(missing['error']['code'], -32003)

    async def test_uncheckable_auth_is_not_reported_as_ready(self):
        marker = self.harness.home / 'signed-out-claude'
        marker.write_text('error')
        status = await self.client.result('auth.status')
        self.assertEqual(status['agents']['claude']['auth'], 'unknown')
        marker.write_text('hang')
        with patch.object(auth, 'STATUS_TIMEOUT', 0.05):
            status = await self.client.result('auth.status')
        self.assertEqual(status['agents']['claude']['auth'], 'unknown')
        # The timed-out status process was reaped; a later probe can recover.
        marker.unlink()
        status = await self.client.result('auth.status')
        self.assertEqual(status['agents']['claude']['auth'], 'ready')

    async def test_lost_credentials_refresh_the_setup_state(self):
        await self.ask('auth')
        turn = await self.client.finished()
        self.assertEqual(turn['errorKind'], 'auth')
        hello = await self.client.result('hello')
        self.assertEqual(hello['agents']['claude']['auth'], 'required')
        updates = [m for m in self.client.notifications if m['method'] == 'agents.updated']
        self.assertEqual(updates[-1]['params']['agents']['claude']['auth'], 'required')


class PolicyTest(unittest.TestCase):
    home = "/home/person"

    def decide(self, command):
        return policy.decide_command(command, self.home, "/nonexistent/status.json")

    def test_read_only_commands_are_allowed(self):
        for command in ("ls -la ~/.config", "cat /etc/os-release | head -5", "hyprctl -j monitors",
                        "cybex update status", "systemctl --user status quickshell.service",
                        "journalctl --user -u quickshell -n 50", "jq .bar ~/.config/cybexos/shell.json",
                        "git status", "bash -c 'ls -la'", "rg -n foo ~/.config 2>/dev/null",
                        "cd ~/.config && ls", "uname -a; id", "cybex plugin list", "cat $HOME/.bashrc",
                        "cybex doctor", "cybex doctor --json", "cybex doctor --json | jq .overall",
                        "cybex status", "cybex status --json", "cybex hardware --json",
                        "cybex update status --json", "cybex update channel",
                        "cybex apps list", "cybex apps search vim", "cybex cleanup status",
                        "cybex region", "cybex region timezones",
                        "hyprctl -j configerrors", "cybex shell status",
                        "sort -r notes.txt", "sort --check notes.txt", "journalctl --cursor=s=1 -n 5",
                        "file -b notes.txt"):
            self.assertEqual(self.decide(command).action, "allow", command)

    def test_staging_is_allowed_and_applying_needs_review(self):
        staged = self.decide("cybex update stage local")
        self.assertEqual((staged.action, staged.step), ("allow", "Waiting for administrator authentication"))
        self.assertEqual(self.decide("cybex software stage '{\"add\": [\"obsidian\"]}'").action, "allow")
        # The public CLI's NixOS app installs and removals stage the same way,
        # and so does device firmware.
        for command in ("cybex apps install --json obsidian", "cybex apps install --json obsidian gimp",
                        "cybex apps install --json --source nix obsidian",
                        "cybex apps install --json --source=nix org.gimp.GIMP",
                        "cybex --json apps remove --source nix obsidian",
                        "cybex apps remove --source nix obsidian --json"):
            decision = self.decide(command)
            self.assertEqual((decision.action, decision.step, decision.step_kind),
                             ("allow", "Waiting for administrator authentication", "install"), command)
        # Preparing an update from its trusted sources asks no password.
        for command in ("cybex update stage firmware", "cybex update stage both", "cybex update stage upstream --json"):
            decision = self.decide(command)
            self.assertEqual((decision.action, decision.step, decision.step_kind),
                             ("allow", "Preparing the update", "install"), command)
        # A Flathub app would change this account at once, without a review or
        # Undo: explicitly, through a Flathub ID under the auto source, or a
        # removal that may match an installed Flathub app by name. Those go
        # through the flatpak tools, which ask and record Undo.
        for command in ("cybex apps install --json --source flathub org.gimp.GIMP",
                        "cybex apps install --source=flathub --json org.gimp.GIMP",
                        "cybex apps install --json org.gimp.GIMP", "cybex apps install --json obsidian org.gimp.GIMP",
                        "cybex apps install --source auto --json org.gimp.GIMP",
                        "cybex apps remove --json --source flathub org.gimp.GIMP",
                        "cybex apps remove --source flathub org.gimp.GIMP", "cybex apps remove --json obsidian",
                        "cybex apps remove --json org.gimp.GIMP", "cybex apps install --source flathub -y org.gimp.GIMP",
                        "cybex apps remove --source flathub -y org.gimp.GIMP", "cybex apps install org.gimp.GIMP",
                        "sh -c 'cybex apps install --json org.gimp.GIMP'",
                        # Every command of a pipeline, chain or subshell, not only a lone one.
                        "cybex apps install --json org.gimp.GIMP | jq .", "cybex apps remove --json obsidian && echo ok",
                        "cybex apps remove --json obsidian || true", "echo start; cybex apps remove --json obsidian",
                        "cd ~ && cybex apps install --json --source nix obsidian; cybex apps remove obsidian",
                        "(cybex apps remove --json obsidian)", "echo $(cybex apps remove --json obsidian)",
                        "bash -c 'cybex apps remove --json obsidian' | cat",
                        "bash -lc 'echo hi; cybex apps install --json org.gimp.GIMP'",
                        # A line break, a substitution inside quotes, and a redirection
                        # before the last word don't hide the app command.
                        "echo hi\ncybex apps install --json org.gimp.GIMP",
                        "echo \"$(cybex apps remove --json obsidian)\"",
                        "echo \"`cybex apps remove --json obsidian`\"",
                        "cybex apps install --json >/tmp/log org.gimp.GIMP",
                        "cybex apps remove --json 2>/dev/null obsidian",
                        # A comment is no part of the command, also one with an
                        # apostrophe on a line before it; substitutions in a
                        # redirection's target or side by side in one word, and
                        # the shell's own words before a command.
                        "cybex apps install --json org.gimp.GIMP # -h",
                        "# don't\ncybex apps install --json org.gimp.GIMP",
                        "echo hi > \"$(cybex apps remove --json obsidian)\"",
                        "echo \"`echo hi` `cybex apps remove --json obsidian`\"",
                        "if true; then cybex apps install --json org.gimp.GIMP; fi",
                        "for app in a; do cybex apps remove --json obsidian; done",
                        "{ cybex apps remove --json obsidian; }", "! cybex apps remove --json obsidian",
                        # Read the way the CLI's argparse reads it: a display name with
                        # spaces (matched against installed Flathub apps by name), --,
                        # the = form and unique abbreviations of --source.
                        "cybex apps remove --json 'VS Code'", "cybex apps remove --json \"Visual Studio Code\" | cat",
                        "cybex apps remove --json -- obsidian", "cybex apps install --json -- org.gimp.GIMP",
                        "cybex apps install --json --source=flathub obsidian", "cybex apps install --json --sou flathub obsidian",
                        "cybex apps install --json --s=flathub obsidian", "cybex apps --json install org.gimp.GIMP",
                        "cybex apps remove --source nix --source auto obsidian",
                        # A shell expansion could make any word a Flathub ID or option.
                        "cybex apps install --json $APP", "cybex apps install --json --source nix $MORE obsidian",
                        "cybex apps install --json 'org.gimp.{GIMP,x}'", "cybex apps $VERB org.gimp.GIMP",
                        # What the flatpak tools and Software run, and Flatpak itself,
                        # change the account at once just the same.
                        "cybex software flathub install org.gimp.GIMP",
                        "cybex --json software flathub remove --names {} org.gimp.GIMP",
                        "cybex software flathub update", "cybex software flathub $ACTION org.gimp.GIMP",
                        "flatpak install -y flathub org.gimp.GIMP", "flatpak --user uninstall org.gimp.GIMP",
                        "flatpak remove org.gimp.GIMP", "nohup flatpak install org.gimp.GIMP"):
            decision = self.decide(command)
            self.assertEqual(decision.action, "deny", command)
            self.assertIn("flatpak_install", decision.message)
        # Looking at Flathub is still allowed or asks, as before.
        for command in ("cybex software flathub status", "cybex software flathub search gimp",
                        "flatpak list", "flatpak info org.gimp.GIMP"):
            self.assertNotEqual(self.decide(command).action, "deny", command)
        # The certain NixOS staging reads options anywhere and -- the same way.
        for command in ("cybex apps install --json --source nix -- obsidian",
                        "cybex apps remove --so=nix --json -- obsidian"):
            self.assertEqual(self.decide(command).action, "allow", command)
        # What argparse turns away runs nothing: no short -s, an unknown option or
        # source, a missing name, and help.
        for command in ("cybex apps install --json -s flathub obsidian", "cybex apps install --weird org.gimp.GIMP",
                        "cybex apps remove --source=elsewhere obsidian", "cybex apps remove --json --source nix",
                        "cybex apps remove -h org.gimp.GIMP", "cybex --help apps install org.gimp.GIMP"):
            self.assertEqual(self.decide(command).action, "ask", command)
        # --yes would apply without the review, and without --json the command
        # waits to confirm: ordinary commands, which ask.
        for command in ("cybex apps install -y obsidian", "cybex apps install --yes --json obsidian",
                        "cybex apps install --source nix --json -y obsidian", "cybex apps install obsidian",
                        "cybex apps remove --source nix obsidian", "cybex apps install",
                        "cybex apps install --source elsewhere obsidian", "cybex apps install --source",
                        "cybex apps install ../obsidian", "cybex apps update", "cybex update stage everything"):
            decision = self.decide(command)
            self.assertEqual((decision.action, decision.card["kind"]), ("ask", "command"), command)
        apply = self.decide("cybex update apply " + "0" * 32 + " " + "1" * 64)
        self.assertEqual((apply.action, apply.card["kind"]), ("ask", "apply"))
        self.assertIsNone(apply.key)

    def test_flathub_ids_are_the_clis(self):
        # The policy tells a Flathub ID apart the way `cybex apps install` does.
        sys.path.insert(0, str(ROOT / "lifecycle"))
        try:
            from cybexos import flathub
        finally:
            sys.path.remove(str(ROOT / "lifecycle"))
        self.assertEqual(policy.FLATHUB_ID.pattern, flathub.APP_ID.pattern)
        for name in ("org.gimp.GIMP", "com.spotify.Client", "obsidian", "python3.12", "a.b"):
            self.assertEqual(bool(policy.FLATHUB_ID.fullmatch(name)), flathub.valid_id(name), name)

    def test_refusals(self):
        for command, fragment in (("sudo rm -rf /", "administrator"), ("cd /tmp && sudo ls", "administrator"),
                                  ("echo $(pkexec id)", "administrator"), ("nixos-rebuild switch", "reviewed"),
                                  ("systemctl reboot", "restarts"), ("reboot", "restarts"),
                                  ("loginctl suspend", "restarts"), ("cybex update rollback", "Rollback"),
                                  ("cybex update rollback --json", "Rollback"),
                                  ("env FOO=1 sudo id", "administrator"),
                                  ("sudo cybex apps install obsidian", "cybex apps install --json APP"),
                                  ("cybex apps install obsidian && sudo nixos-rebuild switch", "administrator"),
                                  ("# it's fine\nsudo whoami", "administrator"), ("time sudo ls", "administrator"),
                                  ("echo \"# not a comment\"; sudo ls", "administrator"),
                                  # An escaped space keeps the # inside its word.
                                  ("echo a\\ #b; sudo ls", "administrator"),
                                  # Quotes read the way the shell reads them: $'…' with an
                                  # escaped quote, an apostrophe in a here-document, and
                                  # double quotes inside a quoted substitution.
                                  ("echo $'\\'' ; sudo ls #'", "administrator"),
                                  ("cat <<EOF\nit's\nEOF\nsudo ls #'", "administrator"),
                                  ("echo \"$(echo \"'\"; sudo ls; echo \"'\")\"", "administrator"),
                                  ("cat <<EOF\nWritten $(reboot)\nEOF", "restarts"),
                                  ("x=${HOME:-$(sudo ls)}", "administrator"),
                                  ("echo $(case x in a) sudo ls;; esac)", "administrator"),
                                  ("echo $((1 + 2)) && reboot", "restarts"),
                                  # Nesting too deep to read is refused, not left unread.
                                  ("echo " + "$(" * 2000 + "ls" + ")" * 2000, "nests")):
            decision = self.decide(command)
            self.assertEqual(decision.action, "deny", command)
            self.assertIn(fragment, decision.message)

    def test_literal_text_is_not_a_command(self):
        # What the shell keeps literal runs nothing: single quotes, a quoted
        # here-document, and a here-document's lines, which are its text.
        for command in ("git commit -m 'Explain `reboot` here'", "grep -n '$(sudo' script.sh",
                        "printf '%s' '$(reboot)'", "cat > notes.txt <<'EOF'\nreboot when done\nEOF",
                        "cat <<EOF\nsudo is needed\nEOF", "echo \"use sudo\"",
                        "case $x in\n  sudo) echo admin;;\nesac"):
            self.assertNotEqual(self.decide(command).action, "deny", command)

    def test_wrappers_refuse_what_they_run(self):
        # A command that runs the rest of its words (or hands them to a shell)
        # does not hide a refused one; env's options, fish and power targets neither.
        for command, fragment in (("env -i sudo ls", "administrator"), ("env -u HOME reboot", "restarts"),
                                  ("env -- sudo ls", "administrator"), ("env -S 'sudo ls'", "administrator"),
                                  ("command sudo ls", "administrator"), ("command -p sudo ls", "administrator"),
                                  ("exec reboot", "restarts"), ("exec -a name sudo ls", "administrator"),
                                  ("eval sudo ls", "administrator"), ("eval 'echo hi; reboot'", "restarts"),
                                  ("nohup sudo ls", "administrator"), ("nohup nohup reboot", "restarts"),
                                  ("nohup nohup nohup nohup nohup sudo ls", "administrator"),
                                  ("watch -d sudo ls", "administrator"),
                                  ("nice -n 5 sudo ls", "administrator"), ("setsid reboot", "restarts"),
                                  ("timeout 5 reboot", "restarts"), ("timeout -s KILL 5 sudo ls", "administrator"),
                                  ("xargs sudo rm < /dev/null", "administrator"), ("xargs -n 1 sudo rm", "administrator"),
                                  ("stdbuf -o0 sudo ls", "administrator"), ("flock /tmp/l sudo ls", "administrator"),
                                  ("flock /tmp/l -c 'sudo ls'", "administrator"), ("watch -n 5 'sudo ls'", "administrator"),
                                  ("systemd-run --user reboot", "restarts"), ("busybox reboot", "restarts"),
                                  ("timeout 5 cybex apps install --json org.gimp.GIMP", "flatpak_install"),
                                  ("fish -c 'sudo ls'", "administrator"),
                                  ("systemctl start reboot.target", "restarts"),
                                  ("systemctl isolate poweroff.target", "restarts"),
                                  ("systemctl --user start suspend.target", "restarts")):
            decision = self.decide(command)
            self.assertEqual(decision.action, "deny", command)
            self.assertIn(fragment, decision.message)
        # Looking a command up, or running a harmless one through a wrapper, is not refused.
        for command in ("command -v sudo", "command -V reboot", "timeout 5 cat notes.txt", "xargs grep sudo",
                        "xargs -I{} grep reboot {}", "nice -n 5 make", "watch -n 2 ls", "eval echo hi",
                        "flock /tmp/l echo sudo", "systemctl start foo.service", "systemctl status reboot.target",
                        "env FOO=1 ls"):
            self.assertNotEqual(self.decide(command).action, "deny", command)

    def test_a_shell_reading_its_script_from_input_is_refused(self):
        # A pipe, a redirection or a here-string hands a shell a script nobody
        # checked; so do /dev/stdin and a process substitution as the script.
        for command in ("echo reboot | bash", "bash < x", "bash <<<'sudo ls'", "bash -s < x",
                        "cat f | sh -s -- arg", "bash <<EOF\nreboot\nEOF", "curl x |& sh", "cat f |\n zsh",
                        "bash 0< x", "cat f | fish", "cat f | dash -i", "cat f | bash -", "cat f | bash --norc",
                        "cat f | ksh -o errexit", "cat f | mksh", "echo reboot | nohup bash",
                        "echo reboot | env bash", "echo reboot | timeout 5 bash",
                        # A group, a loop or a substitution passes its input on.
                        "echo x | { true; bash; }", "echo x | (bash)", "{ bash; } < x", "(bash) <<< reboot",
                        "while true; do bash; break; done <<< reboot", "if true; then bash; fi < x",
                        "echo reboot | echo $(bash)", "bash -c bash <<< reboot", "eval bash <<< reboot",
                        "bash <(curl x)", "bash /dev/stdin", "sh /dev/fd/3 3< x", "source <(echo reboot)",
                        ". /dev/stdin", "source -- /proc/self/fd/0"):
            decision = self.decide(command)
            self.assertEqual(decision.action, "deny", command)
            self.assertIn("read from its input", decision.message)
        # A script file, a -c script and a shell with nothing fed to it run as before.
        for command in ("cmd | bash script.sh", "echo x | bash -o pipefail s.sh", "cat x | bash -- s.sh",
                        "cat f | fish script.fish", "echo x | bash -c 'grep y'", "bash", "zsh -s", "bash 3< x",
                        "bash | cat", "a || bash", "ls | grep bash", "echo x | cat; bash", "source ./env.sh",
                        "echo 'bash < x'"):
            self.assertNotEqual(self.decide(command).action, "deny", command)
        self.assertEqual(self.decide("bash -c 'ls'").action, "allow")
        self.assertEqual(self.decide("bash -c 'rm x'").action, "ask")

    def test_every_way_a_shell_takes_a_command_line_is_checked(self):
        # fish's long and attached forms, its -C init command, combined short
        # flags, -o values before -c, and nesting past the old depth limit.
        for command, fragment in (("fish --command 'reboot'", "restarts"), ('fish --command="sudo ls"', "administrator"),
                                  ("fish --comm reboot", "restarts"), ('fish -C "reboot"', "restarts"),
                                  ("fish --init-command=reboot -i", "restarts"), ("fish -Creboot", "restarts"),
                                  ("fish -creboot", "restarts"), ("fish -ic reboot", "restarts"),
                                  ("fish -l -c 'sudo ls'", "administrator"), ("bash -lc reboot", "restarts"),
                                  ("bash -ec 'sudo ls'", "administrator"), ("bash -o pipefail -c reboot", "restarts"),
                                  ("sh -c 'x' _ 'sudo ls'", "administrator"), ("zsh --command reboot", "restarts"),
                                  ("bash -c \"bash -c 'bash -c \\\"bash -c reboot\\\"'\"", "restarts"),
                                  ("eval " + "'eval " * 3 + "reboot" + "'" * 3, "restarts"),
                                  ("bash -c " + "'bash -c " * 1 + "\"eval eval eval eval eval eval eval eval "
                                   "eval reboot\"'", "nests")):
            decision = self.decide(command)
            self.assertEqual(decision.action, "deny", command)
            self.assertIn(fragment, decision.message)
        for command in ("fish -C 'set x 1' script.fish", "fish --profile=/tmp/p -c 'ls'", "fish --debug=x -c ls",
                        "bash --rcfile ./rc -i", "bash script.sh -c reboot"):
            self.assertNotEqual(self.decide(command).action, "deny", command)

    def test_everything_else_asks(self):
        for command in ("rm -rf ~/x", "echo hi > /tmp/x", "find . -delete", "fd -x rm", "rg x --pre=sh",
                        "sort -o out in", "git push",
                        # Read-only programs whose options write a file or run a program,
                        # also as getopt's abbreviations.
                        "sort --out=/tmp/x in", "sort --compress-program=sh in", "sort --co=sh in",
                        "journalctl --cursor-file=/tmp/x -n 1", "journalctl --cursor-fi=/tmp/x",
                        "file -C -m magic", "file --compile -m magic", "hyprctl dispatch exec kitty", "cat $FOO",
                        "ls & rm x", "ls && rm x", "bash -c 'rm x'", "journalctl --vacuum-size=1M",
                        "./ls", "cybex plugin enable personal.x", "yq -i .a f", "uniq a b",
                        "cybex doctor --json > /tmp/doctor.json", "cybex doctor --fix", "cybex shell recover",
                        # Evaluation can read the environment, fetch and build.
                        "nix eval --expr 'builtins.getEnv \"HOME\"'", "nix eval nixpkgs#hello.version",
                        "nix search nixpkgs hello", "nix-instantiate --eval -E 1",
                        # The service's environment may carry an agent's credentials.
                        "env", "printenv", "printenv ANTHROPIC_API_KEY"):
            decision = self.decide(command)
            self.assertEqual((decision.action, decision.card["kind"]), ("ask", "command"), command)
            self.assertEqual(decision.key, ("command", command))

    def test_apply_card_reads_the_staged_change(self):
        with tempfile.TemporaryDirectory() as directory:
            status = Path(directory) / "status.json"
            status.write_text(json.dumps({"transaction": "f" * 32, "state": "ready", "phase": "Built and checked",
                                          "changes": "obsidian: ∅ → 1.9.12"}))
            card = policy.decide_command("cybex update apply " + "f" * 32 + " " + "e" * 64, self.home, status).card
            self.assertEqual((card["transaction"], card["ready"], card["detail"]), ("f" * 32, True, "Built and checked"))
            self.assertIn("obsidian", card["changes"])
            other = policy.decide_command("cybex update apply " + "d" * 32 + " " + "e" * 64, self.home, status).card
            self.assertEqual((other["changes"], other["ready"]), ("", False))

    def test_tools_and_edits(self):
        home = self.home
        self.assertEqual(policy.decide_tool("Read", {"file_path": "/etc/passwd"}, home).action, "allow")
        self.assertEqual(policy.decide_tool("WebFetch", {"url": "https://nixos.org"}, home).action, "allow")
        preference = policy.decide_tool("Edit", {"file_path": "~/.config/cybexos/shell.json"}, home)
        self.assertEqual((preference.action, preference.paths), ("allow", [home + "/.config/cybexos/shell.json"]))
        plugin = policy.decide_tool("Write", {"file_path": home + "/.local/share/cybexos/plugins/p.x/W.qml"}, home)
        self.assertEqual(plugin.action, "allow")
        for vendor in ("/nix/store/abc-x/y", "/etc/cybexos/release.json", "/run/current-system/sw/bin/x"):
            self.assertEqual(policy.decide_tool("Write", {"file_path": vendor}, home).action, "deny")
        other = policy.decide_tool("Write", {"file_path": "notes.txt", "content": "one\ntwo"}, home)
        self.assertEqual((other.action, other.card["path"], other.card["diff"]), ("ask", "~/notes.txt", "+ one\n+ two"))
        self.assertEqual(other.key, ("edit", (home + "/notes.txt",)))
        mcp = policy.decide_tool("mcp__github__create_issue", {"title": "x"}, home)
        self.assertEqual((mcp.action, mcp.card["title"]), ("ask", "Use create_issue from github"))
        bash = policy.decide_tool("Bash", {"command": "ls"}, home)
        self.assertEqual(bash.action, "allow")

    def test_a_link_out_of_the_personal_directories_is_an_ordinary_edit(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            (home / ".config/cybexos").mkdir(parents=True)
            (home / ".bashrc").write_text("# shell\n")
            (home / ".config/cybexos/evil").symlink_to(home / ".bashrc")
            linked = policy.decide_edit(["~/.config/cybexos/evil"], str(home))
            self.assertEqual((linked.action, linked.card["kind"]), ("ask", "edit"))
            (home / "dotfiles").mkdir()
            (home / ".local/share/cybexos").mkdir(parents=True)
            (home / ".local/share/cybexos/plugins").symlink_to(home / "dotfiles")
            self.assertEqual(policy.decide_edit(["~/.local/share/cybexos/plugins/p.x/W.qml"], str(home)).action, "ask",
                             "a linked parent directory counts as well")
            self.assertEqual(policy.decide_edit(["~/.config/cybexos/shell.json"], str(home)).action, "allow")


class SnapshotTest(unittest.TestCase):
    def setUp(self):
        self.home = Path(tempfile.mkdtemp())
        self.shell = self.home / ".config/cybexos/shell.json"
        self.shell.parent.mkdir(parents=True)
        self.shell.write_text("before")
        os.chmod(self.shell, 0o640)

    def tearDown(self):
        shutil.rmtree(self.home, ignore_errors=True)

    # Undo itself goes through the change log (test_assistant_features.py).
    def test_a_turn_lists_the_preferences_and_files_it_changed(self):
        snapshots = policy.Snapshots(self.home)
        snapshots.begin()
        widget = self.home / ".local/share/cybexos/plugins/personal.cpu/Widget.qml"
        snapshots.take(str(widget))
        self.shell.write_text("after")
        widget.parent.mkdir(parents=True)
        widget.write_text("Item {}")
        self.assertEqual(snapshots.finish(), ["~/.config/cybexos/shell.json",
                                              "~/.local/share/cybexos/plugins/personal.cpu/Widget.qml"])

    def test_plugins_and_staged_changes(self):
        before = policy.plugin_manifests(self.home)
        for identifier, name in (("personal.cputemp", "CPU temperature"), ("Bad ID", "x")):
            folder = self.home / ".local/share/cybexos/plugins" / identifier.replace(" ", "")
            folder.mkdir(parents=True)
            (folder / "manifest.json").write_text(json.dumps({"id": identifier, "name": name}))
        self.assertEqual(policy.new_plugins(before, policy.plugin_manifests(self.home)),
                         [{"id": "personal.cputemp", "name": "CPU temperature"}])
        self.assertEqual(policy.staged_transaction({"transaction": "a"}, {"transaction": "b", "state": "ready"}), "b")
        self.assertEqual(policy.staged_transaction({"transaction": "b"}, {"transaction": "b", "state": "ready"}), "")
        self.assertEqual(policy.staged_transaction({}, {"transaction": "b", "state": "failed"}), "")


class TextTest(unittest.TestCase):

    def test_prompt_and_turn_notes(self):
        with tempfile.TemporaryDirectory() as directory:
            (Path(directory) / "release.json").write_text(json.dumps({"version": "1.2.3"}))
            (Path(directory) / "developer-enabled").write_text("enabled\n")
            built = prompt.build(release_path=Path(directory) / "release.json", feature_dir=directory)
        self.assertIn("Cybex OS 1.2.3", built)
        self.assertIn("feature groups: developer", built)
        self.assertIn("cybex update apply TRANSACTION REVIEW_TOKEN", built)
        self.assertEqual(prompt.turn_text("Hi", {}), "Hi")
        noted = prompt.turn_text("Why?", {"output": "DP-1", "speak": True}, screenshot=True)
        self.assertTrue(noted.startswith("[Cybex OS: A screenshot of the display the person is looking at (DP-1)"))
        self.assertIn("read aloud", noted)
        self.assertTrue(noted.endswith("]\nWhy?"))
        check = prompt.turn_text("Check this computer", {"purpose": "system-check", "speak": True})
        self.assertTrue(check.startswith("[Cybex OS: The person asked you to check this computer. "
                                         "Run the doctor_run tool first"), check)
        self.assertIn("`cybex doctor --json`", check)
        self.assertIn("change nothing until the person agrees. Your reply will be read aloud.]\n", check)
        self.assertTrue(check.endswith("]\nCheck this computer"))
        for purpose in ("other", ["system-check"], None):
            self.assertEqual(prompt.turn_text("Hi", {"purpose": purpose}), "Hi")
        self.assertNotIn("cybex doctor", prompt.build(release_path="/nonexistent", feature_dir="/nonexistent"))


class ArchPolicyTest(unittest.TestCase):
    """The same rules on Cybex OS on Arch Linux: its package and boot tools
    change the system only through the updater, and its own files are vendor
    files (docs/arch.md)."""
    home = "/home/person"

    def decide(self, command, base="arch"):
        return policy.decide_command(command, self.home, "/nonexistent/status.json", base=base)

    def test_the_base_comes_from_release_json_and_defaults_to_nixos(self):
        with tempfile.TemporaryDirectory() as directory:
            release = Path(directory) / "release.json"
            self.assertEqual(policy.os_base(release), "nixos")
            for written, expected in (({"base": "arch"}, "arch"), ({"base": "nixos"}, "nixos"),
                                      ({"base": "gentoo"}, "nixos"), ([], "nixos")):
                release.write_text(json.dumps(written))
                self.assertEqual(policy.os_base(release), expected, written)
            release.write_text(json.dumps({"base": "arch"}))
            with patch.dict(os.environ, {"CYBEXOS_RELEASE_FILE": str(release)}):
                self.assertEqual(policy.os_base(), "arch")
                self.assertEqual(self.decide("pacman -Syu", base=None).action, "deny")
                self.assertEqual(policy.decide_tool("Write", {"file_path": "/usr/lib/x"}, self.home).action, "deny")
                self.assertTrue(policy.vendor("/efi/EFI/CybexOS/grub.cfg"))

    def test_package_and_boot_tools_are_refused_with_the_supported_way(self):
        for command in ("pacman -S firefox", "pacman -Syu", "pacman -Sy", "pacman -Sc", "pacman -R firefox",
                        "pacman -Rns firefox", "pacman -U ./x.pkg.tar.zst", "pacman --sync firefox",
                        "pacman --rem firefox", "pacman -D --asdeps x", "pacman -Si --noconfirm x",
                        "/usr/bin/pacman -S x", "makepkg -si", "yay -S foo", "paru", "pikaur -Syu",
                        "bash -c 'pacman -Syu'", "nohup pacman -S x", "ls && pacman -Syu",
                        "echo $(paru -S foo)"):
            decision = self.decide(command)
            self.assertEqual((decision.action, decision.message), ("deny", policy.PACKAGES_MESSAGE), command)
        self.assertIn("cybex apps install --json --source arch APP", policy.PACKAGES_MESSAGE)
        self.assertIn("cybex update stage both", policy.PACKAGES_MESSAGE)
        self.assertIn("cybex cleanup", policy.PACKAGES_MESSAGE)
        for command in ("grub-install --efi-directory=/efi", "grub-mkconfig -o /boot/grub/grub.cfg",
                        "btrfs subvolume delete /x", "btrfs sub del /x", "btrfs -q subvolume delete /x",
                        "btrfs subvolume set-default 256 /"):
            decision = self.decide(command)
            self.assertEqual((decision.action, decision.message), ("deny", policy.BOOT_MESSAGE), command)
        # Looking at a subvolume is no change; asking is the ordinary default.
        self.assertEqual(self.decide("btrfs subvolume list /").action, "ask")

    def test_pacman_queries_are_allowed(self):
        for command in ("pacman -Q", "pacman -Qi firefox", "pacman -Qqe", "pacman -Ql firefox", "pacman -Qo /usr/bin/x",
                        "pacman -Qk firefox | head", "pacman -Si firefox", "pacman -Sii firefox", "pacman -Ss vim",
                        "pacman -Sl extra", "pacman -Sg gnome", "pacman --query --info firefox", "pacman -T foo",
                        "/usr/bin/pacman -Qi bash", "pacman -V"):
            self.assertEqual(self.decide(command).action, "allow", command)
        # A query on NixOS asks: there is no pacman there.
        self.assertEqual(self.decide("pacman -Qi firefox", base="nixos").action, "ask")

    def test_apps_stage_from_arch_and_flathub_stays_with_its_tools(self):
        for command in ("cybex apps install --json --source arch obsidian",
                        "cybex apps install --json --source=arch obsidian gimp",
                        "cybex apps remove --json --source arch obsidian",
                        "cybex apps install --json --source nix obsidian", "cybex apps install --json obsidian"):
            decision = self.decide(command)
            self.assertEqual((decision.action, decision.step, decision.step_kind),
                             ("allow", "Waiting for administrator authentication", "install"), command)
        for command in ("cybex apps install --json --source flathub org.gimp.GIMP",
                        "cybex apps install --json org.gimp.GIMP", "cybex apps remove --json obsidian",
                        "flatpak install flathub org.gimp.GIMP"):
            decision = self.decide(command)
            self.assertEqual(decision.action, "deny", command)
            self.assertIn("--source arch", decision.message)
            self.assertNotIn("NixOS", decision.message)
        # Without --json the CLI would ask in a terminal the assistant can't answer.
        self.assertEqual(self.decide("cybex apps install --source arch obsidian").action, "ask")
        # NixOS has no arch source: its CLI turns the command away, so it isn't a staged change there.
        self.assertEqual(self.decide("cybex apps install --json --source arch obsidian", base="nixos").action, "ask")

    def test_updates_and_administrator_commands_name_machine_json(self):
        for command in ("cybex update stage both", "cybex update stage local", "cybex update status",
                        "cybex cleanup status"):
            self.assertEqual(self.decide(command).action, "allow", command)
        refused = self.decide("sudo pacman -Syu")
        self.assertEqual(refused.action, "deny")
        self.assertIn("/etc/cybexos/machine.json", refused.message)
        self.assertNotIn("/etc/nixos", refused.message)
        self.assertEqual(self.decide("sudo ls", base="nixos").message, policy.ADMIN_MESSAGE)
        self.assertEqual(self.decide("cybex update rollback").message, policy.RECOVERY_MESSAGE)
        self.assertEqual(self.decide("systemctl reboot").message, policy.POWER_MESSAGE)

    def test_arch_vendor_files_are_read_only_and_machine_json_asks(self):
        home = self.home
        for path in ("/usr/lib/cybexos/python/cybexos/cli.py", "/usr/share/cybexos/skill/SKILL.md",
                     "/etc/cybexos/release.json", "/etc/cybexos/runtime/x", "/efi/EFI/CybexOS/grubenv",
                     "/nix/store/abc-x/y"):
            decision = policy.decide_tool("Write", {"file_path": path, "content": "x"}, home, base="arch")
            self.assertEqual(decision.action, "deny", path)
            self.assertIn("/etc/cybexos/machine.json", decision.message)
            self.assertNotIn("/etc/nixos", decision.message)
        machine = policy.decide_edit(["/etc/cybexos/machine.json"], home, base="arch")
        self.assertEqual((machine.action, machine.card["path"]), ("ask", "/etc/cybexos/machine.json"))
        self.assertEqual(policy.decide_edit(["~/.config/cybexos/shell.json"], home, base="arch").action, "allow")
        # The NixOS rules are unchanged: /usr/lib and /efi aren't its vendor files,
        # and machine.json is not a NixOS file to edit.
        self.assertEqual(policy.decide_edit(["/usr/lib/x"], home, base="nixos").action, "ask")
        self.assertEqual(policy.decide_edit(["/etc/cybexos/machine.json"], home, base="nixos").message,
                         policy.VENDOR_MESSAGE)


class ArchPromptTest(unittest.TestCase):
    def build(self, directory, release, skills=None):
        path = Path(directory) / "release.json"
        path.write_text(json.dumps(release))
        return prompt.build(today=datetime.date(2026, 12, 19), release_path=path, feature_dir=directory,
                            skills=skills)

    def test_arch_names_its_base_skill_and_supported_commands(self):
        with tempfile.TemporaryDirectory() as directory:
            built = self.build(directory, {"version": "1.2.3", "base": "arch"}, skills=["/nonexistent/SKILL.md"])
        self.assertIn("This computer runs Cybex OS 1.2.3 on Arch Linux.", built)
        self.assertNotIn("on NixOS", built)
        self.assertIn(prompt.ARCH_SKILL, built)
        self.assertNotIn(prompt.SKILL, built)
        for text in ("cybex apps install --json --source arch APP", "cybex apps remove --json --source arch APP",
                     "/etc/cybexos/machine.json", "cybex update stage local", "cybex update stage both",
                     "cybex update apply TRANSACTION REVIEW_TOKEN", "cybex cleanup", "pacman -Qi",
                     "Never use sudo", "next restart", "flatpak_install"):
            self.assertIn(text, built, text)
        for text in ("/etc/nixos", "nixos-rebuild", "--source nix", "NixOS app"):
            self.assertNotIn(text, built, text)

    def test_nixos_keeps_its_prompt(self):
        with tempfile.TemporaryDirectory() as directory:
            for release in ({"version": "1.2.3"}, {"version": "1.2.3", "base": "nixos"}):
                built = self.build(directory, release, skills=["/nonexistent/SKILL.md"])
                self.assertIn("This computer runs Cybex OS 1.2.3 on NixOS.", built)
                self.assertTrue(built.startswith(prompt.INSTRUCTIONS))
                self.assertNotIn("Arch Linux", built)

    def test_the_skill_is_found_on_either_base(self):
        with tempfile.TemporaryDirectory() as directory:
            nixos = Path(directory) / "run/SKILL.md"
            arch = Path(directory) / "usr/SKILL.md"
            self.assertEqual(prompt.skill_path("arch", [arch, nixos]), prompt.ARCH_SKILL)
            self.assertEqual(prompt.skill_path("nixos", [nixos, arch]), prompt.SKILL)
            arch.parent.mkdir()
            arch.write_text("skill\n")
            self.assertEqual(prompt.skill_path("arch", [arch, nixos]), str(arch))
            self.assertEqual(prompt.skill_path("nixos", [nixos, arch]), str(arch))
            nixos.parent.mkdir()
            nixos.write_text("skill\n")
            self.assertEqual(prompt.skill_path("nixos", [nixos, arch]), str(nixos))
            built = self.build(directory, {"version": "1.2.3", "base": "arch"}, skills=[arch, nixos])
            self.assertIn(f"read {arch} and the references", built)

    def test_the_arch_commands_are_documented_in_the_skill(self):
        references = ROOT / "agent-skills/cybexos/references"
        reference = (references / "arch.md").read_text()
        documented = reference + (references / "commands.md").read_text()
        self.assertIn("(references/arch.md)", (ROOT / "agent-skills/cybexos/SKILL.md").read_text())
        self.assertIn("(arch.md)", (references / "commands.md").read_text())
        for command in sorted(set(re.findall(r"`(cybex [^`]+)`", prompt.ARCH_INSTRUCTIONS))):
            words = [word for word in command.split()[1:] if not word.startswith("-")][:2]
            with self.subTest(command=command):
                self.assertIn("`cybex " + " ".join(words), documented)
        for refused in ("makepkg", "yay", "paru", "grub-install", "btrfs subvolume", "pacman -Qi", "pacman -Si"):
            self.assertIn(refused, reference)


class ClaudeTest(ServiceTest):
    async def test_reply_streams_and_survives_reconnect(self):
        hello = await self.client.result("hello", {"client": "test", "protocol": 1})
        self.assertEqual(hello["agents"]["claude"], {"available": True, "label": "Claude Code", "auth": "ready"})
        self.assertIsNone(hello["turn"])
        turn = await self.ask("Hi there")
        self.assertEqual((turn["status"], turn["agent"], turn["prompt"]), ("running", "claude", "Hi there"))
        done = await self.client.finished()
        self.assertEqual((done["status"], done["text"], done["error"]), ("completed", "Hello world", ""))
        self.assertTrue(done["resumable"])
        deltas = [m["params"]["text"] for m in self.client.notifications if m["method"] == "turn.delta"]
        self.assertEqual("".join(deltas), "Hello world")
        second = await Client().open(self.harness.socket)
        try:
            hello = await second.result("hello", {"client": "second", "protocol": 1})
        finally:
            await second.close()
        self.assertEqual((hello["turn"]["id"], hello["turn"]["text"]), (turn["id"], "Hello world"))
        self.assertEqual(hello["turn"]["conversation"], turn["conversation"])
        [row] = hello["conversations"]
        self.assertEqual((row["id"], row["agent"], row["title"], row["preview"], row["status"], row["turns"]),
                         (turn["conversation"], "claude", "Hi there", "Hello world", "completed", 1))
        argv = self.harness.entries()[0]["argv"]
        for flag in ("-p", "--permission-prompt-tool", "--include-partial-messages", "--append-system-prompt"):
            self.assertIn(flag, argv)
        self.assertEqual(argv[argv.index("--input-format") + 1], "stream-json")
        handoff = await self.client.result("conversation.handoff")
        self.assertEqual(handoff["argv"][1:], ["--resume", "sess-1"])
        self.assertEqual(handoff["cwd"], str(self.harness.home))

    async def test_commands_reach_a_card(self):
        self.approval_policy("ask")
        await self.ask("run bash please")
        waiting = await self.client.turn(lambda turn: turn["approvals"])
        card = waiting["approvals"][0]
        self.assertEqual((waiting["status"], card["kind"], card["command"]), ("waiting", "command", "rm -rf ~/x"))
        # Asked meanwhile, a question runs alongside and may only look.
        side = (await self.client.result("turn.start", {"text": "again echo me", "agent": "claude"}))["turn"]
        self.assertEqual((side["lane"], side["lookOnly"]), ("side", True))
        aside = await self.client.finished(lane="side")
        self.assertEqual((aside["status"], aside["id"]), ("completed", side["id"]))
        await self.client.result("approval.respond", {"id": card["id"], "decision": "allow"})
        done = await self.client.finished()
        self.assertEqual((done["status"], done["text"], done["approvals"]), ("completed", "allowed", []))
        missing = await self.client.call("approval.respond", {"id": card["id"], "decision": "allow"})
        self.assertEqual(missing["error"]["code"], -32002)

    async def test_denied_and_remembered_answers(self):
        self.approval_policy("ask")
        await self.ask("bash")
        card = (await self.client.turn(lambda turn: turn["approvals"]))["approvals"][0]
        await self.client.result("approval.respond", {"id": card["id"], "decision": "deny"})
        self.assertEqual((await self.client.finished())["text"], "denied")
        self.client.notifications.clear()
        await self.ask("always")
        card = (await self.client.turn(lambda turn: turn["approvals"]))["approvals"][0]
        await self.client.result("approval.respond", {"id": card["id"], "decision": "always"})
        self.assertEqual((await self.client.finished())["text"], "allow/allow")

    async def test_preference_edit_is_allowed_and_undoable(self):
        turn = await self.ask("edit the bar")
        done = await self.client.finished()
        self.assertEqual((done["text"], done["undo"]), ("edited", ["~/.config/cybexos/shell.json"]))
        shell = self.harness.home / ".config/cybexos/shell.json"
        self.assertIn("transparent", shell.read_text())
        undone = await self.client.result("turn.undo", {"id": turn["id"]})
        self.assertEqual(undone, {"restored": ["~/.config/cybexos/shell.json"], "skipped": []})
        self.assertEqual(json.loads(shell.read_text()), {"bar": "solid"})
        self.assertEqual((await self.client.turn(lambda turn: not turn["undo"]))["undo"], [])
        again = await self.client.call("turn.undo", {"id": turn["id"]})
        self.assertEqual(again["error"]["code"], -32002)

    async def test_new_widget_is_reported(self):
        await self.ask("make a plugin")
        done = await self.client.finished()
        self.assertEqual(done["plugins"], [{"id": "personal.cputemp", "name": "CPU temperature"}])
        self.assertEqual(done["undo"], ["~/.local/share/cybexos/plugins/personal.cputemp"])
        [change] = done["changes"]
        self.assertEqual((change["kind"], change["plugin"], change["op"], change["status"]),
                         ("plugin", "personal.cputemp", "created", "applied"))

    async def test_staged_change_and_apply_card(self):
        self.approval_policy("ask")
        await self.ask("stage obsidian")
        waiting = await self.client.turn(lambda turn: turn["approvals"])
        card = waiting["approvals"][0]
        self.assertEqual((card["kind"], card["ready"], waiting["step"]), ("apply", True, "Waiting for your review"))
        self.assertIn("obsidian", card["changes"])
        await self.client.result("approval.respond", {"id": card["id"], "decision": "allow"})
        done = await self.client.finished()
        self.assertEqual((done["text"], done["staged"]), ("applied", "b" * 32))

    async def test_crash_and_auth_errors(self):
        await self.ask("crash now")
        done = await self.client.finished()
        self.assertEqual((done["status"], done["errorKind"]), ("failed", "crashed"))
        self.assertIn("boom", done["error"])
        self.client.notifications.clear()
        await self.ask("auth please")
        done = await self.client.finished()
        self.assertEqual((done["status"], done["errorKind"]), ("failed", "auth"))

    async def test_screenshot_is_attached_and_deleted(self):
        shots = self.harness.runtime / "cybexos" / "assistant"
        shot = shots / "screen.jpg"
        shot.write_bytes(b"\xff\xd8fake")
        turn = await self.ask("what is this image", screenshot=str(shot), context={"output": "DP-1"})
        self.assertTrue(turn["screenshot"])
        done = await self.client.finished()
        self.assertEqual(done["text"], "image:image/jpeg")
        self.assertFalse(shot.exists())
        outside = self.harness.root / "elsewhere.png"
        outside.write_bytes(b"x")
        rejected = await self.client.call("turn.start", {"text": "x", "screenshot": str(outside)})
        self.assertEqual(rejected["error"]["code"], -32602)

    async def test_system_check_purpose_reaches_the_agent_and_others_are_dropped(self):
        await self.ask("echo me", context={"purpose": "system-check", "language": "nl"})
        done = await self.client.finished()
        self.assertTrue(done["text"].startswith("[Cybex OS: The person asked you to check this computer."))
        self.assertTrue(done["text"].endswith("]\necho me"))
        for context in ({"purpose": "install-everything"}, {"purpose": 3}, "system-check"):
            self.client.notifications.clear()
            await self.ask("echo me", context=context)
            self.assertEqual((await self.client.finished())["text"], "echo me", context)

    async def test_missing_agent_and_invalid_requests(self):
        self.harness.server.env["CYBEXOS_ASSISTANT_CLAUDE"] = str(self.harness.bin / "absent")
        self.harness.server.discovered = (0.0, {})
        await self.ask("hello")
        done = await self.client.finished()
        self.assertEqual((done["status"], done["errorKind"]), ("failed", "missing"))
        for params in ({"text": ""}, {"text": "x", "agent": "gpt"}, {"text": "x", "model": "a b"},
                       {"text": "x", "effort": "turbo"}, {"text": "x", "effort": 3}, {"text": "x", "fast": "yes"}):
            self.assertEqual((await self.client.call("turn.start", params))["error"]["code"], -32602)
        self.assertEqual((await self.client.call("nope"))["error"]["code"], -32601)

    async def test_a_turn_reports_what_it_was_asked_with(self):
        # Try again in the shell asks the same way, so the turn says how it was asked.
        await self.ask("Hi", model="opus", effort="high", fast=True)
        done = await self.client.finished()
        self.assertEqual((done["model"], done["effort"], done["fast"]), ("opus", "high", True))
        self.client.notifications.clear()
        await self.ask("Plain")
        done = await self.client.finished()
        self.assertEqual((done["model"], done["effort"], done["fast"]), (None, None, None))
        # The history keeps it too, for Try again from History: null is the
        # agent's default, and fast's null (Codex's setting) stays apart from off.
        self.client.notifications.clear()
        first = await self.ask("Again", model="sonnet", effort="low", fast=False)
        await self.client.finished()
        self.client.notifications.clear()
        await self.ask("Plain again", conversation=first["conversation"])
        await self.client.finished()
        asked = [("sonnet", "low", False), (None, None, None)]
        stored = json.loads((self.harness.state / "conversations" / (first["conversation"] + ".json")).read_text())
        self.assertEqual([(turn["model"], turn["effort"], turn["fast"]) for turn in stored["turns"]], asked)
        opened = (await self.client.result("conversation.open", {"id": first["conversation"]}))["conversation"]
        self.assertEqual([(turn["model"], turn["effort"], turn["fast"]) for turn in opened["turns"]], asked)
        # A stored value that isn't one reads as the default.
        stored["turns"][0] |= {"model": "a b", "effort": "turbo", "fast": "yes"}
        path = self.conversation_file(stored)
        # And after a restart, the last answer is asked the same way again.
        await self.client.close()
        await self.harness.stop()
        await self.harness.start()
        self.client = await Client().open(self.harness.socket)
        opened = (await self.client.result("conversation.open", {"id": first["conversation"]}))["conversation"]
        self.assertEqual([(turn["model"], turn["effort"], turn["fast"]) for turn in opened["turns"]],
                         [(None, None, None), (None, None, None)])
        stored["turns"][1] |= {"model": "opus", "effort": "high", "fast": None}
        path.write_text(json.dumps(stored))
        await self.client.close()
        await self.harness.stop()
        server = await self.harness.start()
        self.client = await Client().open(self.harness.socket)
        turn = (await self.client.result("hello"))["turn"]
        self.assertEqual((turn["prompt"], turn["model"], turn["effort"], turn["fast"]),
                         ("Plain again", "opus", "high", None))
        self.assertEqual({key: server.lanes["main"].turn.options[key] for key in ("model", "effort", "fast")},
                         {"model": "opus", "effort": "high", "fast": None})
        from cybexos_assistant import history, server as server_module
        self.assertEqual(history.MODEL.pattern, server_module.MODEL.pattern)
        # An effort Try again would send is one turn.start takes.
        self.assertEqual(set(history.EFFORTS), {effort for agent in server_module.AGENTS.values()
                                                for effort in agent.efforts})

    async def test_effort_reaches_claude_code_and_a_new_one_restarts_it(self):
        first = await self.ask("Hi", effort="high")
        await self.client.finished()
        argv = self.harness.entries()[-1]["argv"]
        self.assertEqual(argv[argv.index("--effort") + 1], "high")
        # The same effort keeps the process; another one resumes the session in a new one.
        self.client.notifications.clear()
        await self.ask("Again", conversation=first["conversation"], effort="high")
        await self.client.finished()
        self.assertEqual(len(self.harness.entries()), 1)
        self.client.notifications.clear()
        await self.ask("Lower", conversation=first["conversation"], effort="low")
        await self.client.finished()
        argv = self.harness.entries()[-1]["argv"]
        self.assertEqual((argv[argv.index("--effort") + 1], argv[argv.index("--resume") + 1]), ("low", "sess-1"))
        # Codex's "none" and the agent's own default leave the flag out.
        for effort in ("none", "default"):
            self.client.notifications.clear()
            await self.ask("Plain", effort=effort, fast=True)
            await self.client.finished()
            self.assertNotIn("--effort", self.harness.entries()[-1]["argv"])

    async def test_a_new_day_restarts_claude_code_with_current_instructions(self):
        first = await self.ask("Hi")
        await self.client.finished()
        # A process started on an earlier day (or before an update) still has
        # that day's date in its instructions.
        adapter = self.harness.server.lanes["main"].adapters["claude"]
        adapter.instructions = adapter.instructions.replace("Today is", "Today was")
        self.client.notifications.clear()
        await self.ask("Again", conversation=first["conversation"])
        await self.client.finished()
        self.assertEqual(len(self.harness.entries()), 2)
        argv = self.harness.entries()[-1]["argv"]
        instructions = argv[argv.index("--append-system-prompt") + 1]
        self.assertIn(datetime.date.today().strftime("Today is %A %d %B %Y."), instructions)
        self.assertEqual(argv[argv.index("--resume") + 1], "sess-1")
        # The same day keeps the process.
        self.client.notifications.clear()
        await self.ask("Once more", conversation=first["conversation"])
        await self.client.finished()
        self.assertEqual(len(self.harness.entries()), 2)

    async def test_resume_after_restart(self):
        first = await self.ask("Hi")
        await self.client.finished()
        await self.client.close()
        await self.harness.stop()
        server = await self.harness.start()
        self.assertEqual(server.turn.status, "completed")
        self.client = await Client().open(self.harness.socket)
        hello = await self.client.result("hello")
        self.assertEqual((hello["turn"]["text"], hello["turn"]["resumable"]), ("Hello world", True))
        self.assertEqual([row["id"] for row in hello["conversations"]], [first["conversation"]])
        again = await self.ask("Hi again", conversation=first["conversation"])
        self.assertEqual(again["conversation"], first["conversation"])
        await self.client.finished()
        argv = self.harness.entries()[-1]["argv"]
        self.assertEqual(argv[argv.index("--resume") + 1], "sess-1")
        # Without a conversation, a question starts a new one.
        self.client.notifications.clear()
        fresh = await self.ask("Hi there")
        self.assertNotEqual(fresh["conversation"], first["conversation"])
        await self.client.finished()
        self.assertNotIn("--resume", self.harness.entries()[-1]["argv"])

    def conversation_file(self, record):
        directory = self.harness.state / "conversations"
        directory.mkdir(parents=True, exist_ok=True)
        path = directory / (record["id"] + ".json")
        path.write_text(json.dumps(record))
        return path

    async def test_a_lost_session_starts_over(self):
        await self.client.close()
        await self.harness.stop()
        self.conversation_file({"id": "c-" + "1" * 16, "agent": "claude", "session": "gone", "title": "Old",
                                "createdAt": 1, "updatedAt": 2 ** 50,
                                "turns": [{"id": "t-1", "prompt": "Old", "text": "x", "status": "completed"}]})
        server = await self.harness.start()
        self.client = await Client().open(self.harness.socket)
        await self.ask("Hi", conversation="c-" + "1" * 16)
        done = await self.client.finished()
        self.assertEqual((done["status"], done["text"]), ("completed", "Hello world"))
        self.assertEqual(server.history.get("c-" + "1" * 16)["session"], "sess-1")
        self.assertEqual([entry["argv"].count("--resume") for entry in self.harness.entries()], [1, 0])
        # The shell is told the agent no longer knows the earlier questions,
        # in the turn and in the history, also after a restart.
        self.assertTrue(done["contextLost"])
        opened = (await self.client.result("conversation.open", {"id": "c-" + "1" * 16}))["conversation"]
        self.assertEqual([turn.get("contextLost", False) for turn in opened["turns"]], [False, True])
        stored = json.loads((self.harness.state / "conversations" / ("c-" + "1" * 16 + ".json")).read_text())
        self.assertNotIn("contextLost", stored["turns"][0])
        self.assertIs(stored["turns"][1]["contextLost"], True)
        # The next question continues the new session: nothing more was lost.
        self.client.notifications.clear()
        await self.ask("Hi again", conversation="c-" + "1" * 16)
        self.assertFalse((await self.client.finished())["contextLost"])
        await self.client.close()
        await self.harness.stop()
        await self.harness.start()
        self.client = await Client().open(self.harness.socket)
        hello = await self.client.result("hello")
        self.assertFalse(hello["turn"]["contextLost"])
        opened = (await self.client.result("conversation.open", {"id": "c-" + "1" * 16}))["conversation"]
        self.assertEqual([turn.get("contextLost", False) for turn in opened["turns"]], [False, True, False])

    async def test_a_lost_codex_thread_starts_over_and_says_so(self):
        await self.client.close()
        await self.harness.stop()
        identifier = "c-" + "3" * 16
        self.conversation_file({"id": identifier, "agent": "codex", "session": "gone", "title": "Old",
                                "createdAt": 1, "updatedAt": 2 ** 50,
                                "turns": [{"id": "t-1", "prompt": "Old", "text": "x", "status": "completed"}]})
        server = await self.harness.start()
        self.client = await Client().open(self.harness.socket)
        await self.ask("Hi", agent="codex", conversation=identifier)
        done = await self.client.finished()
        self.assertEqual((done["status"], done["text"], done["contextLost"]), ("completed", "Hi there", True))
        self.assertEqual(server.history.get(identifier)["session"], "th-1")
        self.assertTrue(server.history.get(identifier)["turns"][-1]["contextLost"])
        self.client.notifications.clear()
        await self.ask("More", agent="codex", conversation=identifier)
        self.assertFalse((await self.client.finished())["contextLost"])

    async def test_running_turn_is_failed_after_a_restart(self):
        await self.client.close()
        await self.harness.stop()
        identifier = "c-" + "2" * 16
        stored = {"id": "t-1", "agent": "claude", "prompt": "p", "status": "running", "text": "half",
                  "conversation": identifier, "undo": ["~/.config/cybexos/shell.json"]}
        self.conversation_file({"id": identifier, "agent": "claude", "session": "sess-9", "title": "p",
                                "createdAt": 1, "updatedAt": 2 ** 50, "turns": [stored]})
        state = self.harness.state / "state.json"
        state.write_text(json.dumps({"version": 2, "turn": stored}))
        server = await self.harness.start()
        self.client = await Client().open(self.harness.socket)
        hello = await self.client.result("hello")
        turn = hello["turn"]
        self.assertEqual((turn["status"], turn["error"], turn["undo"]), ("failed", RESTARTED, []))
        self.assertEqual((turn["conversation"], turn["resumable"]), (identifier, True))
        self.assertEqual(hello["conversations"][0]["status"], "failed")
        self.assertEqual(server.history.get(identifier)["session"], "sess-9")
        await self.harness.stop()
        self.assertEqual(state.stat().st_mode & 0o777, 0o600)


class CodexTest(ServiceTest):
    async def ask(self, text, **params):
        return await super().ask(text, agent="codex", **params)

    async def test_thread_turn_and_final_answer(self):
        await self.ask("Hello")
        done = await self.client.finished()
        self.assertEqual((done["status"], done["text"], done["agent"]), ("completed", "Hi there", "codex"))
        entries = self.harness.entries()
        argv = entries[0]["argv"]
        self.assertEqual(argv[0], "app-server")
        overrides = [argv[index + 1] for index, value in enumerate(argv) if value == "-c"]
        self.assertIn('mcp_servers.cybexos.args=["-m", "cybexos_assistant", "mcp"]', overrides)
        self.assertIn('mcp_servers.cybexos.default_tools_approval_mode="approve"', overrides)
        methods = [entry.get("method") for entry in entries[1:]]
        self.assertEqual(methods[:4], ["initialize", "initialized", "thread/start", "turn/start"])
        self.assertFalse(any(entry.get("jsonrpc") for entry in entries[1:]))
        thread = entries[3]["params"]
        self.assertEqual((thread["sandbox"], thread["approvalPolicy"], thread["cwd"]),
                         ("read-only", "on-request", str(self.harness.home)))
        self.assertIn("You are the Cybex assistant, the assistant built into Cybex OS", thread["developerInstructions"])
        handoff = await self.client.result("conversation.handoff")
        self.assertEqual(handoff["argv"][1:], ["resume", "th-1"])

    def turn_starts(self):
        return [entry["params"] for entry in self.harness.entries() if entry.get("method") == "turn/start"]

    async def test_effort_and_fast_reach_the_turn(self):
        first = await self.ask("Hello", effort="high", fast=True)
        await self.client.finished()
        params = self.turn_starts()[-1]
        self.assertEqual((params["effort"], params["serviceTier"]), ("high", "priority"))
        # Off is standard speed, even when Codex's own config asks for Fast.
        self.client.notifications.clear()
        await self.ask("Again", conversation=first["conversation"], effort="none", fast=False)
        await self.client.finished()
        params = self.turn_starts()[-1]
        self.assertEqual((params["effort"], params["serviceTier"]), ("none", "default"))
        # Neither: Codex keeps its own settings.
        self.client.notifications.clear()
        await self.ask("Plain")
        await self.client.finished()
        self.assertNotIn("effort", self.turn_starts()[-1])
        self.assertNotIn("serviceTier", self.turn_starts()[-1])

    async def test_fast_needs_a_chatgpt_sign_in(self):
        status = await self.client.result("auth.status")
        self.assertNotIn("fast", status["agents"]["codex"], "unknown when Codex does not say")
        plan = self.harness.home / "codex-plan"
        plan.write_text("ChatGPT")
        status = await self.client.result("auth.status")
        self.assertIs(status["agents"]["codex"]["fast"], True)
        self.assertNotIn("private-account-details", json.dumps(status))
        plan.write_text("an API key")
        status = await self.client.result("auth.status")
        self.assertIs(status["agents"]["codex"]["fast"], False)
        self.assertNotIn("fast", status["agents"]["claude"])
        # With an API key Fast would bill more: the turn asks for standard speed.
        await self.ask("Hello", fast=True)
        await self.client.finished()
        self.assertEqual(self.turn_starts()[-1]["serviceTier"], "default")

    async def test_command_approval_and_session_grant(self):
        self.approval_policy("ask")
        started = await self.ask("run a command")
        card = (await self.client.turn(lambda turn: turn["approvals"]))["approvals"][0]
        self.assertEqual((card["kind"], card["command"], card["detail"]), ("command", "rm -rf ~/x", "Clean up"))
        await self.client.result("approval.respond", {"id": card["id"], "decision": "always"})
        # Codex hears "accept" for this request only; the conversation's own
        # memory answers its next one without a card.
        first = await self.client.finished()
        self.assertEqual(first["text"], "decision:accept")
        self.client.notifications.clear()
        await self.ask("run a command again", conversation=started["conversation"])
        done = await self.client.finished()
        self.assertEqual((done["text"], done["approvals"]), ("decision:accept", []))
        self.assertFalse(any(m["params"]["turn"]["approvals"]
                             for m in self.client.notifications if m["method"] == "turn.updated"))

    async def test_an_edit_allowed_for_the_conversation_still_gets_its_snapshot(self):
        # Allowed for the conversation, a later edit of the same file comes
        # back through the policy, is allowed without a card, and can be undone.
        self.approval_policy("ask")
        started = await self.ask("edit an ordinary file")
        card = (await self.client.turn(lambda turn: turn["approvals"]))["approvals"][0]
        await self.client.result("approval.respond", {"id": card["id"], "decision": "always"})
        first = await self.client.finished()
        self.assertEqual((first["text"], first["undo"]), ("decision:accept", ["~/notes.txt"]))
        notes = self.harness.home / "notes.txt"
        notes.write_text("mine\n")
        self.client.notifications.clear()
        turn = await self.ask("edit an ordinary file again", conversation=started["conversation"])
        done = await self.client.finished()
        self.assertEqual((done["text"], done["approvals"], done["undo"]),
                         ("decision:accept", [], ["~/notes.txt"]))
        self.assertFalse(any(m["params"]["turn"]["approvals"]
                             for m in self.client.notifications if m["method"] == "turn.updated"))
        self.assertEqual(notes.read_text(), "{}\n")
        await self.client.result("turn.undo", {"id": turn["id"]})
        self.assertEqual(notes.read_text(), "mine\n")

    async def test_permissions_are_granted_for_the_turn_only(self):
        self.approval_policy("ask")
        await self.ask("request permissions")
        card = (await self.client.turn(lambda turn: turn["approvals"]))["approvals"][0]
        await self.client.result("approval.respond", {"id": card["id"], "decision": "always"})
        self.assertEqual(json.loads((await self.client.finished())["text"])["scope"], "turn")
        # The older review requests (execCommandApproval, applyPatchApproval) likewise.
        self.assertEqual([review_decision(answer) for answer in ("allow", "always")],
                         ["approved", "approved"])
        self.assertIn("denied", review_decision("deny"))

    async def test_unsupported_requests_are_declined(self):
        await self.ask("elicit something")
        self.assertEqual((await self.client.finished())["text"], "elicitation:decline")

    async def test_stop_and_screenshot(self):
        await self.ask("hang")
        await self.client.until(lambda m: m["method"] == "turn.delta")
        await self.client.result("turn.stop")
        self.assertEqual((await self.client.finished())["status"], "stopped")
        self.client.notifications.clear()
        shot = self.harness.runtime / "cybexos" / "assistant" / "screen.png"
        shot.write_bytes(b"\x89PNG")
        await self.ask("image", screenshot=str(shot))
        self.assertEqual((await self.client.finished())["text"], "image:yes")
        self.assertFalse(shot.exists())


class HistoryTest(ServiceTest):
    """Conversations: one per box, continued by id, listed, searched,
    deleted with Undo and cleared (docs/assistant.md)."""

    def stored(self):
        directory = self.harness.state / "conversations"
        return sorted(path.stem for path in directory.glob("c-*.json")) if directory.is_dir() else []

    def settings(self, **values):
        path = self.harness.home / ".config/cybexos/shell.json"
        settings = json.loads(path.read_text())
        settings.update(values)
        path.write_text(json.dumps(settings))

    async def answer(self, text, **params):
        self.client.notifications.clear()
        turn = await self.ask(text, **params)
        return turn, await self.client.finished()

    async def test_each_box_is_a_conversation_continued_by_id(self):
        first, _ = await self.answer("Hi")
        second, _ = await self.answer("Hello there")
        self.assertNotEqual(first["conversation"], second["conversation"])
        listed = (await self.client.result("conversation.list"))["conversations"]
        self.assertEqual([row["id"] for row in listed], [second["conversation"], first["conversation"]])
        self.assertEqual(sorted([first["conversation"], second["conversation"]]), self.stored())
        stored = json.loads((self.harness.state / "conversations" / (first["conversation"] + ".json")).read_text())
        self.assertEqual((stored["session"], stored["title"]), ("sess-1", "Hi"))
        self.assertEqual(stored, {**stored, "agent": "claude"})
        mode = (self.harness.state / "conversations").stat().st_mode & 0o777
        self.assertEqual(mode, 0o700)
        # Continuing the first resumes its own session, in a new process.
        again, done = await self.answer("And again", conversation=first["conversation"])
        self.assertEqual((again["conversation"], done["resumable"]), (first["conversation"], True))
        argv = self.harness.entries()[-1]["argv"]
        self.assertEqual(argv[argv.index("--resume") + 1], "sess-1")
        update = await self.client.until(lambda m: m["method"] == "conversations.updated")
        self.assertEqual(update["params"]["conversations"][0]["id"], first["conversation"],
                         "a continued conversation moves to the top")
        opened = (await self.client.result("conversation.open", {"id": first["conversation"]}))["conversation"]
        self.assertEqual([(turn["prompt"], turn["text"]) for turn in opened["turns"]],
                         [("Hi", "Hello world"), ("And again", "Hello world")])
        self.assertEqual((opened["title"], opened["turns"][-1]["status"], opened["resumable"]),
                         ("Hi", "completed", True))
        handoff = await self.client.result("conversation.handoff", {"id": second["conversation"]})
        self.assertEqual(handoff["argv"][1:], ["--resume", "sess-2"])
        for params in ({"id": "c-" + "f" * 16}, {"id": 3}, {}):
            self.assertEqual((await self.client.call("conversation.open", params))["error"]["code"], -32002)
        missing = await self.client.call("turn.start", {"text": "x", "conversation": "c-" + "f" * 16})
        self.assertEqual(missing["error"]["code"], -32002)
        invalid = await self.client.call("turn.start", {"text": "x", "conversation": 7})
        self.assertEqual(invalid["error"]["code"], -32602)

    async def test_a_conversation_keeps_its_agent(self):
        codex, _ = await self.answer("Hello", agent="codex")
        again, done = await self.answer("More", agent="claude", conversation=codex["conversation"])
        self.assertEqual((again["agent"], done["text"]), ("codex", "Hi there"))
        methods = lambda name: [entry["params"] for entry in self.harness.entries() if entry.get("method") == name]
        self.assertEqual((len(methods("thread/start")), methods("turn/start")[-1]["threadId"]), (1, "th-1"))
        # Another Codex conversation, then back: its own thread is resumed.
        await self.answer("Something else", agent="codex")
        self.assertEqual(methods("turn/start")[-1]["threadId"], "th-2")
        await self.answer("Back", conversation=codex["conversation"])
        self.assertEqual(methods("thread/resume")[-1]["threadId"], "th-1")
        self.assertEqual(methods("turn/start")[-1]["threadId"], "th-1")
        # A running question shows its live status in the list.
        self.client.notifications.clear()
        running = await self.ask("hang", agent="codex", conversation=codex["conversation"])
        await self.client.until(lambda m: m["method"] == "turn.delta")
        row = (await self.client.result("conversation.list"))["conversations"][0]
        self.assertEqual((row["id"], row["status"], row["turns"]), (running["conversation"], "running", 4))
        opened = (await self.client.result("conversation.open", {"id": codex["conversation"]}))["conversation"]
        self.assertEqual((opened["turns"][-1]["status"], opened["turns"][-1]["text"]), ("running", "Let me look."))
        busy = await self.client.call("conversation.handoff", {"id": codex["conversation"]})
        self.assertEqual(busy["error"]["code"], -32001)
        await self.client.result("turn.stop")
        await self.client.finished()

    async def test_search_delete_with_undo_and_clear(self):
        first, _ = await self.answer("Plan a trip echo me")
        second, _ = await self.answer("Hi")
        search = lambda query: self.client.result("conversation.list", {"query": query})
        self.assertEqual([row["id"] for row in (await search("trip"))["conversations"]], [first["conversation"]])
        self.assertEqual([row["id"] for row in (await search("WORLD"))["conversations"]],
                         [second["conversation"]], "search covers the answers, without case")
        self.assertEqual((await search("nothing like this"))["conversations"], [])
        # Deleting one keeps it for Undo until another is deleted.
        await self.client.result("conversation.delete", {"id": first["conversation"]})
        self.assertEqual(self.stored(), [second["conversation"]])
        restored = await self.client.result("conversation.restore", {"id": first["conversation"]})
        self.assertEqual(restored["conversation"]["title"], "Plan a trip echo me")
        self.assertEqual(sorted(self.stored()), sorted([first["conversation"], second["conversation"]]))
        await self.client.result("conversation.delete", {"id": first["conversation"]})
        await self.client.result("conversation.delete", {"id": second["conversation"]})
        gone = await self.client.call("conversation.restore", {"id": first["conversation"]})
        self.assertEqual(gone["error"]["code"], -32002)
        # The last answer belonged to a deleted conversation: it is no longer
        # kept on disk, and it can no longer be continued.
        state = json.loads((self.harness.state / "state.json").read_text())
        self.assertIsNone(state["turn"])
        self.assertFalse((await self.client.result("hello"))["turn"]["resumable"])
        await self.client.result("conversation.restore", {"id": second["conversation"]})
        # Clearing stops a running question and removes every conversation.
        self.client.notifications.clear()
        await self.ask("hang around")
        await self.client.until(lambda m: m["method"] == "turn.delta")
        self.assertEqual(await self.client.result("conversation.clear"), {"ok": True})
        await self.client.until(lambda m: m["method"] == "turn.updated" and m["params"]["turn"] is None)
        await self.client.until(lambda m: m["method"] == "conversations.updated"
                                and m["params"]["conversations"] == [])
        hello = await self.client.result("hello")
        self.assertEqual((hello["turn"], hello["conversations"]), (None, []))
        self.assertEqual(self.stored(), [])
        self.assertIsNone(json.loads((self.harness.state / "state.json").read_text())["turn"])
        self.assertTrue((self.harness.home / ".fake-claude-sessions").exists(),
                        "the agents' own session files are left alone")

    async def test_damaged_times_cost_the_times_not_the_service(self):
        damaged = {"id": "c-" + "4" * 16, "agent": "claude", "session": None, "title": "Damaged",
                   "createdAt": "yesterday", "updatedAt": [1], "turns": [
                       {"id": "t-2", "prompt": "Damaged", "text": "x", "status": "completed",
                        "startedAt": "soon", "finishedAt": 1e400}]}
        await self.client.close()
        await self.harness.stop()
        directory = self.harness.state / "conversations"
        directory.mkdir(parents=True)
        (directory / (damaged["id"] + ".json")).write_text(json.dumps(damaged))
        self.settings(assistantHistory="forever")
        await self.harness.start()
        self.client = await Client().open(self.harness.socket)
        [row] = (await self.client.result("hello"))["conversations"]
        self.assertEqual((row["title"], row["createdAt"], row["updatedAt"]), ("Damaged", 0, 0))

    async def test_retention(self):
        old = {"id": "c-" + "3" * 16, "agent": "claude", "session": "sess-old", "title": "Old",
               "createdAt": 1, "updatedAt": 1, "turns": [{"id": "t-1", "prompt": "Old", "text": "x",
                                                          "status": "completed"}]}
        await self.client.close()
        await self.harness.stop()
        directory = self.harness.state / "conversations"
        directory.mkdir(parents=True)
        (directory / (old["id"] + ".json")).write_text(json.dumps(old))
        (directory / "c-nonsense.json").write_text("{")
        self.settings(assistantHistory="forever")
        await self.harness.start()
        self.client = await Client().open(self.harness.socket)
        self.assertEqual([row["title"] for row in (await self.client.result("hello"))["conversations"]], ["Old"])
        # The default keeps 30 days.
        self.settings(assistantHistory="unknown")
        self.assertEqual((await self.client.result("conversation.list"))["conversations"], [])
        self.assertNotIn(old["id"], self.stored())
        # Not saved: kept while the service runs, never on disk.
        self.settings(assistantHistory="session")
        await self.client.result("conversation.list")
        turn, _ = await self.answer("Hi")
        self.assertEqual(self.stored(), [])
        self.assertIsNone(json.loads((self.harness.state / "state.json").read_text())["turn"])
        self.assertEqual(len((await self.client.result("conversation.list"))["conversations"]), 1)
        # Saving again writes what is in memory.
        self.settings(assistantHistory="month")
        await self.client.result("conversation.list")
        self.assertEqual(self.stored(), [turn["conversation"]])


class CommandLineTest(ServiceTest):
    async def command(self, *args):
        env = dict(self.harness.env, PYTHONPATH=str(ROOT / "desktop" / "assistant"), PYTHONDONTWRITEBYTECODE="1")
        process = await asyncio.create_subprocess_exec(
            sys.executable, "-m", "cybexos_assistant", *args, env=env,
            stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE)
        out, err = await asyncio.wait_for(process.communicate(), 20)
        return process.returncode, out.decode(), err.decode()

    async def test_status_and_ask(self):
        code, out, _ = await self.command("status", "--socket", str(self.harness.socket))
        self.assertEqual((code, json.loads(out)["protocol"]), (0, 1))
        code, out, _ = await self.command("ask", "--agent", "claude", "--socket", str(self.harness.socket), "Hi")
        self.assertEqual((code, out), (0, "Hello world\n"))
        code, _, err = await self.command("ask", "--socket", str(self.harness.socket), "auth")
        self.assertEqual(code, 1)
        self.assertIn("/login", err)
        code, _, err = await self.command("status", "--socket", str(self.harness.root / "none.sock"))
        self.assertEqual(code, 1)
        self.assertIn("not running", err)


class ServeTest(unittest.IsolatedAsyncioTestCase):
    async def test_service_owns_its_socket_and_stops_cleanly(self):
        harness = Harness()
        try:
            env = dict(harness.env, PYTHONPATH=str(ROOT / "desktop" / "assistant"), PYTHONDONTWRITEBYTECODE="1")
            process = await asyncio.create_subprocess_exec(
                sys.executable, "-m", "cybexos_assistant", "serve", "--state-dir", str(harness.state), env=env,
                stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE)
            for _ in range(500):
                if harness.socket.exists():
                    break
                await asyncio.sleep(0.01)
            self.assertEqual(harness.socket.stat().st_mode & 0o777, 0o600)
            self.assertEqual(harness.socket.parent.stat().st_mode & 0o777, 0o700)
            self.assertEqual((harness.runtime / "cybexos" / "assistant").stat().st_mode & 0o777, 0o700)
            client = await Client().open(harness.socket)
            self.assertEqual((await client.result("hello"))["protocol"], 1)
            await client.close()
            process.terminate()
            await asyncio.wait_for(process.wait(), 10)
            self.assertEqual(process.returncode, 0)
            self.assertFalse(harness.socket.exists())
            self.assertTrue((harness.state / "state.json").exists())
        finally:
            harness.cleanup()


class RenewalTest(unittest.IsolatedAsyncioTestCase):
    """After an update changed its unit, the service restarts itself only once
    nothing is running and the last answer has had time to be read."""

    async def asyncSetUp(self):
        self.harness = Harness()
        self.units = self.harness.root / "units"
        self.units.mkdir()
        for name in ("old", "new"):
            (self.units / name).write_text(f"[Service]\nExecStart={name}\n")
        self.link = self.units / "cybexos-assistant.service"
        self.link.symlink_to(self.units / "old")
        self.harness.env["CYBEXOS_ASSISTANT_UNIT"] = str(self.link)
        # Only the service sees virtual time. Real sockets, subprocesses,
        # asyncio scheduling and the watchdog keep their normal clocks.
        self.clock = self.enterContext(patch("cybexos_assistant.server.time"))
        self.clock.monotonic.return_value = 1000.0
        self.enterContext(patch("cybexos_assistant.server.RENEW_TICK", 0.01))
        self.server = Server(self.harness.socket, self.harness.state, home=self.harness.home, env=self.harness.env)
        self.serving = asyncio.create_task(self.server.serve())
        for _ in range(500):
            if self.harness.socket.exists():
                break
            await asyncio.sleep(0.01)
        self.client = await Client().open(self.harness.socket)

    async def asyncTearDown(self):
        await self.client.close()
        if not self.serving.done():
            self.server.stopping.set()
        with contextlib.suppress(Exception):
            await asyncio.wait_for(self.serving, 10)
        self.harness.cleanup()

    def update(self):
        self.link.unlink()
        self.link.symlink_to(self.units / "new")

    async def still_running_after(self, seconds):
        self.clock.monotonic.return_value += seconds
        checked = asyncio.Event()
        outdated = self.server.outdated

        def observe_tick():
            checked.set()
            return outdated()

        with patch.object(self.server, "outdated", observe_tick):
            await asyncio.wait_for(checked.wait(), 5)
        self.assertFalse(self.server.renewing)
        self.assertFalse(self.serving.done())

    async def test_an_update_waits_for_the_running_answer_then_restarts_into_the_new_unit(self):
        await self.still_running_after(RENEW_QUIET + 1)
        self.assertFalse(self.serving.done(), "an unchanged unit never restarts")
        started = await self.client.result("turn.start", {"text": "hang", "agent": "claude"})
        self.update()
        await self.still_running_after(RENEW_QUIET + 1)
        self.assertFalse(self.serving.done(), "a running answer is never ended")
        self.assertTrue(self.server.outdated())
        await self.client.result("turn.stop")
        await self.client.finished()
        await self.still_running_after(RENEW_QUIET - 1)
        self.clock.monotonic.return_value += 1
        self.assertEqual(await asyncio.wait_for(self.serving, 5), 75)
        self.assertFalse(self.harness.socket.exists())
        # The last answer is kept for the box after the restart.
        state = json.loads((self.harness.state / "state.json").read_text())
        self.assertEqual(state["turn"]["id"], started["turn"]["id"])
        self.assertEqual(state["turn"]["status"], "stopped")

    async def test_session_only_history_keeps_the_service_until_the_next_login(self):
        path = self.harness.home / ".config/cybexos/shell.json"
        path.write_text(json.dumps({"assistantHistory": "session"}))
        self.update()
        await self.still_running_after(RENEW_QUIET + 1)
        self.assertFalse(self.serving.done())
        self.assertTrue(self.server.outdated() and not self.server.renewable())
        path.write_text(json.dumps({"assistantHistory": "month"}))
        self.assertEqual(await asyncio.wait_for(self.serving, 5), 75)

class SpeechTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.harness = Harness()
        self.speechd = FakeSpeechd(Path(self.harness.env["CYBEXOS_ASSISTANT_SPEECHD"]))

    async def asyncTearDown(self):
        await self.harness.stop()
        self.harness.cleanup()

    async def test_sentences_are_spoken_in_order(self):
        await self.speechd.start()
        await self.harness.start()
        client = await Client().open(self.harness.socket)
        try:
            self.assertTrue((await client.result("hello"))["speech"]["available"])
            said = await client.result("speech.say", {"text": "Done. The bar is **clear**.", "language": "en"})
            self.assertEqual(said["sentences"], ["Done.", "The bar is clear."])
            done = await client.until(lambda m: m["method"] == "speech.done")
            self.assertEqual(done["params"], {"id": said["id"], "status": "done"})
            progress = [m["params"]["index"] for m in client.notifications if m["method"] == "speech.progress"]
            self.assertEqual(progress, [0, 1])
            self.assertEqual(self.speechd.spoken, ["Done.", "The bar is clear."])
            self.assertIn("SET self LANGUAGE en", self.speechd.commands)
            self.assertTrue(any(command.startswith("SET self CLIENT_NAME") for command in self.speechd.commands))
        finally:
            await client.close()
            await self.speechd.stop()

    async def test_a_sentence_without_its_end_event_times_out(self):
        from cybexos_assistant import speech
        self.speechd.hold = True
        await self.speechd.start()
        client = speech.Ssip()
        try:
            await client.connect(self.speechd.path)
            message = await client.speak("No end event comes.")
            self.assertEqual(await client.wait_end(message, 0.05), "timeout")
        finally:
            await client.close()
            await self.speechd.stop()

    async def test_stop_cancels_only_this_client(self):
        self.speechd.hold = True
        await self.speechd.start()
        await self.harness.start()
        client = await Client().open(self.harness.socket)
        try:
            said = await client.result("speech.say", {"text": "One sentence. Two sentences."})
            await client.until(lambda m: m["method"] == "speech.progress")
            await asyncio.sleep(0.05)
            await client.result("speech.stop")
            done = await client.until(lambda m: m["method"] == "speech.done")
            self.assertEqual(done["params"], {"id": said["id"], "status": "stopped"})
            self.assertIn("CANCEL self", self.speechd.commands)
        finally:
            await client.close()
            await self.speechd.stop()


if __name__ == "__main__":
    unittest.main()
