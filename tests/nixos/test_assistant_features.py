"""Desktop service features against the same fake agents as test_assistant.py:
the step list, the change log and its Undo, a question asked alongside another
and the queue, attachments, the desktop tools (desktop.call, the shell's
desktop.request and the MCP server) and routines.
"""

import asyncio
import contextlib
import datetime
import io
import json
from pathlib import Path
import re
import shlex
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "desktop" / "assistant"))
sys.path.insert(0, str(Path(__file__).resolve().parent))

from cybexos_assistant import changes, desktop, mcp, policy, prompt, routines, steps, transport  # noqa: E402
from cybexos_assistant.protocol import RpcFault  # noqa: E402
from cybexos_assistant.claude import ClaudeAgent  # noqa: E402
from cybexos_assistant.turn import Turn  # noqa: E402
from test_assistant import Client, ServiceTest  # noqa: E402


class FakeShell:
    """A quickshell client that answers desktop.request like the shell does."""

    def __init__(self, answers):
        self.answers = answers
        self.requests = []
        self.client = None
        self.task = None

    async def open(self, path):
        self.client = await Client().open(path)
        await self.client.result("hello", {"client": "quickshell", "protocol": 1})
        self.task = asyncio.create_task(self._serve())
        return self

    async def _serve(self):
        seen = 0
        while True:
            while seen < len(self.client.notifications):
                message = self.client.notifications[seen]
                seen += 1
                if message["method"] != "desktop.request":
                    continue
                params = message["params"]
                self.requests.append((params["tool"], params["arguments"]))
                answer = self.answers.get(params["tool"], {"ok": True, "result": {"done": True}})
                await self.client.call("desktop.respond", dict(answer, id=params["id"]))
            await asyncio.sleep(0.01)

    async def close(self):
        self.task.cancel()
        with contextlib.suppress(asyncio.CancelledError):
            await self.task
        await self.client.close()


class FakeTurn:
    def __init__(self, identifier, prompt_text="Make the bar transparent"):
        self.id = identifier
        self.conversation = "c-" + "0" * 16
        self.prompt = prompt_text


# Every look, change and install tool, with the kind the character shows.
DESKTOP_KINDS = {
    "desktop_sessions": "read", "desktop_save": "change", "desktop_restore": "change",
    "troubleshoot": "change",
    "settings_suggest": "read", "desktop_status": "read", "settings_get": "read", "doctor_run": "read", "routine_list": "read",
    "settings_search": "search", "wallpaper_search": "search", "software_search": "search",
    "settings_set": "change", "wallpaper_set": "change", "app_open": "change", "window_focus": "change",
    "window_move": "change", "window_close": "change", "workspace_switch": "change",
    "settings_show": "change", "routine_create": "change", "routine_delete": "change",
    "flatpak_install": "install", "flatpak_remove": "install",
}
SYSTEM_COMMANDS = ("cybex update stage local", "cybex software stage obsidian",
                   "cybex update apply " + "b" * 32 + " " + "c" * 64, "cybex software flathub install org.gimp.GIMP",
                   "/bin/bash -lc 'cybex update stage local'", "cd ~ && cybex software stage obsidian",
                   # The friendly CLI (lifecycle/cybexos/cli.py): the guided update, apps, Flathub.
                   "cybex update", "cybex update --yes", "cybex update -y --scope local", "cybex update --scope=both",
                   "cybex update --no-apply", "cybex --json update stage local", "cybex update stage --no-wait both",
                   "cybex update apply", "cybex update apply --yes", "cybex update rollback",
                   "cybex update retry-failed " + "b" * 32,
                   "cybex apps install obsidian", "cybex apps install --source flathub -y org.gimp.GIMP",
                   "cybex apps remove --source nix obsidian", "cybex apps update", "cybex apps update org.gimp.GIMP",
                   "cybex software flathub remove org.gimp.GIMP", "cybex software flathub update",
                   "flatpak install flathub org.gimp.GIMP", "flatpak --user install -y org.gimp.GIMP",
                   "flatpak uninstall org.gimp.GIMP", "flatpak remove org.gimp.GIMP", "flatpak update",
                   "flatpak update -y --user", "/run/current-system/sw/bin/cybex apps install obsidian",
                   # Past variable assignments and env with its options.
                   "LANG=C cybex update stage local", "env cybex update stage local", "env -i cybex update stage local",
                   "env -u LANG -C /tmp cybex apps install obsidian", "env --unset=LANG FOO=1 cybex update --yes",
                   "env -S 'cybex update stage local'", "sh -c 'env -i cybex apps remove obsidian'")


class StepKindTest(unittest.TestCase):
    """stepKind beside the pill's line, the same for both agents."""

    def setUp(self):
        self.home = tempfile.mkdtemp(prefix="nas-")
        self.turn = Turn("t-1", "claude", "q", self.home, set(), lambda *args: None)

    def tearDown(self):
        import shutil
        shutil.rmtree(self.home, ignore_errors=True)

    def snapshot(self):
        snapshot = self.turn.snapshot()
        return snapshot["step"], snapshot["stepKind"]

    def claude(self, name, tool_input):
        agent = ClaudeAgent("claude", self.home, "")
        agent.turn = self.turn
        agent._handle({"type": "assistant", "message": {"content": [
            {"type": "tool_use", "id": "tu", "name": name, "input": tool_input}]}})
        return self.snapshot()[1]

    def test_claude_code_tools(self):
        cases = {
            "think": [("TodoWrite", {"todos": []}), ("ExitPlanMode", {}), ("ToolSearch", {"query": "x"})],
            "read": [("Read", {"file_path": self.home + "/.config/cybexos/shell.json"}),
                     ("Read", {"file_path": "/tmp/screenshot.png"}), ("WebFetch", {"url": "https://nixos.org/x"}),
                     ("NotebookRead", {}), ("Skill", {"skill": "cybexos"})],
            "search": [("WebSearch", {"query": "q"}), ("Grep", {"pattern": "bar"}), ("Glob", {"pattern": "*"}),
                       ("LS", {"path": "/"})],
            "write": [("Edit", {"file_path": self.home + "/notes.txt"}), ("Write", {"file_path": self.home + "/a"}),
                      ("MultiEdit", {"file_path": self.home + "/b"}), ("NotebookEdit", {"notebook_path": "n.ipynb"})],
            "run": [("Bash", {"command": "ls ~"}), ("Bash", {"command": "cybex update status"}),
                    ("Bash", {"command": "echo cybex update stage local"}), ("BashOutput", {})],
            "install": [("Bash", {"command": command}) for command in SYSTEM_COMMANDS],
            "delegate": [("Task", {"description": "look around"}), ("Agent", {"description": "x"})],
            "tool": [("mcp__example__action", {}), ("mcp__cybexos__rm_rf", {}), ("SomethingNew", {})],
        }
        for tool, kind in DESKTOP_KINDS.items():
            cases.setdefault(kind, []).append(("mcp__cybexos__" + tool, {}))
        for kind, calls in cases.items():
            for name, tool_input in calls:
                with self.subTest(name=name, tool_input=tool_input):
                    self.turn.set_step("Before", "tool" if kind == "think" else "think")
                    self.assertEqual(self.claude(name, tool_input), kind)
        self.assertEqual(set(cases), set(steps.KINDS))
        # The stream's first word on a tool, then its input, then a new message.
        agent = ClaudeAgent("claude", self.home, "")
        agent.turn = self.turn
        agent._handle({"type": "stream_event", "event": {"type": "content_block_start",
                                                         "content_block": {"type": "tool_use", "name": "Bash"}}})
        self.assertEqual(self.snapshot(), ("Running a command", "run"))
        self.assertEqual(self.claude("Bash", {"command": "cybex update stage local"}), "install")
        agent._handle({"type": "stream_event", "event": {"type": "message_start"}})
        self.assertEqual(self.snapshot(), ("Thinking", "think"))

class DesktopToolsTest(unittest.TestCase):
    def test_every_tool_is_described_and_named_for_mcp(self):
        listing = desktop.listing()
        self.assertEqual({tool["name"] for tool in listing}, set(desktop.TOOLS))
        for tool in listing:
            self.assertRegex(tool["name"], r"^[a-z_]{1,64}$")
            self.assertEqual(tool["inputSchema"]["type"], "object")
            self.assertIn(tool["name"], desktop.PRESENT)

    def test_arguments_are_checked(self):
        self.assertEqual(desktop.validate("settings_set", {"key": "bar"}), "value is required.")
        self.assertEqual(desktop.validate("window_move", {"address": "1", "workspace": "2"}),
                         "workspace must be a whole number.")
        self.assertEqual(desktop.validate("app_open", {"app": "x", "extra": 1}), "Unknown argument extra.")
        self.assertEqual(desktop.validate("app_open", {"app": "Firefox"}), "")
        self.assertEqual(desktop.tool_name("mcp__cybexos__app_open"), "app_open")
        self.assertEqual(desktop.tool_name("mcp__other__app_open"), "")

    def test_showing_a_setting_takes_one_row_and_acts(self):
        spec = desktop.TOOLS["settings_show"]
        # It opens a window on the person's screen: acting, not looking, and
        # nothing for Undo, so not a change either.
        self.assertEqual((spec["kind"], spec["where"], spec["label"]), (desktop.ACT, "shell", "Showed a setting"))
        # One string, the row settings_search gives every result.
        self.assertEqual(spec["schema"], {"type": "object", "properties": {"row": {"type": "string"}},
                                          "additionalProperties": False, "required": ["row"]})
        listed = next(tool for tool in desktop.listing() if tool["name"] == "settings_show")
        self.assertFalse(listed["annotations"]["readOnlyHint"])
        self.assertIn("where a setting is", listed["description"])
        self.assertIn("row is the row of a settings_search result", listed["description"])
        self.assertIn("When shown is false", listed["description"])
        self.assertEqual(desktop.validate("settings_show", {}), "row is required.")
        self.assertEqual(desktop.validate("settings_show", {"row": 3}), "row must be a string.")
        self.assertEqual(desktop.validate("settings_show", {"key": "glassEnabled"}), "row is required.")
        self.assertEqual(desktop.validate("settings_show", {"row": "wall", "value": 1}), "Unknown argument value.")
        self.assertEqual(desktop.validate("settings_show", {"row": "glassEnabled"}), "")
        self.assertEqual(desktop.validate("settings_show", {"row": "keyboard:keyboard-layouts"}), "")
        self.assertEqual(steps.desktop_kind("settings_show"), "change")
        self.assertEqual(steps.claude_tool("mcp__cybexos__settings_show", {"row": "wall"}), "Showing a setting")
        self.assertEqual(steps.claude_record("mcp__cybexos__settings_show", {"row": "keyboard:keyboard-layouts"}),
                         {"label": "Showed a setting", "detail": "keyboard:keyboard-layouts", "tool": True})
        self.assertEqual(steps.codex_record({"type": "mcpToolCall", "server": "cybexos", "tool": "settings_show",
                                             "arguments": {"row": "glassEnabled"}}),
                         {"label": "Showed a setting", "detail": "glassEnabled", "tool": True})

    def test_policy_lets_the_service_decide_on_its_own_tools(self):
        self.assertEqual(policy.decide_tool("mcp__cybexos__window_close", {}, "/h").action, "allow")


class RefusedImageTest(unittest.TestCase):
    def test_a_refused_image_is_not_called_a_screenshot(self):
        # The shell deletes a screenshot the service calls bad; a bad image
        # beside a good screenshot must not take the screenshot with it.
        with tempfile.TemporaryDirectory() as shots:
            for path in (str(Path(shots) / "gone.png"), str(Path(shots) / "notes.txt"), "/etc/hostname"):
                if path.endswith(".txt"):
                    Path(path).write_text("x")
                with self.assertRaises(RpcFault) as raised:
                    transport.collect_attachments(Path(shots), [{"kind": "image", "label": "x", "path": path}])
                self.assertEqual(raised.exception.code, -32602)
                self.assertIn("image", raised.exception.message)
                self.assertNotIn("screenshot", raised.exception.message.lower())
                # It names every kind of image the service takes.
                self.assertIn("WebP", raised.exception.message)


class PromptTest(unittest.TestCase):
    def test_attachments_and_notes(self):
        text = prompt.turn_text("Why does this fail?", {"wide": True}, False, [
            {"kind": "window", "label": "Firefox · PR #1"},
            {"kind": "file", "label": "build.log", "text": "error: ```oops```"},
            {"kind": "image", "label": "paste.png"}])
        # There is no wide view any more: the box is always the narrow one.
        self.assertNotIn("wide view", text)
        self.assertIn("do not use tables or headings", prompt.INSTRUCTIONS)
        self.assertIn("shown as the reply's headline", prompt.INSTRUCTIONS)
        self.assertIn("The person was looking at this window: Firefox · PR #1.", text)
        self.assertIn("Attached: build.log:\n````\nerror: ```oops```\n````", text)
        self.assertIn("1 image the person attached is included.", text)
        self.assertTrue(text.endswith("Why does this fail?"))
        self.assertIn("may only look", prompt.turn_text("q", look_only=True))
        self.assertIn("ATTENTION: yes", prompt.turn_text("q", routine="Monday check"))
        # Asked where something is, the agent shows it; asked to change it, it changes it.
        self.assertIn("settings_show", prompt.INSTRUCTIONS)
        self.assertIn("asks where a setting is", prompt.INSTRUCTIONS)
        self.assertIn("pass the result's row to settings_show", prompt.INSTRUCTIONS)
        self.assertIn("When its answer has shown false", prompt.INSTRUCTIONS)
        self.assertIn("change it with settings_set as before", prompt.INSTRUCTIONS)
        self.assertIn("Only a settings_search result with changeable true can be changed with\n  settings_set",
                      prompt.INSTRUCTIONS)
        self.assertEqual(prompt.turn_text("plain"), "plain")

    def test_what_can_be_undone_and_when_approval_is_required(self):
        # Only what the change log records can be undone; window actions cannot.
        self.assertNotIn("every change they\n  make can be undone", prompt.INSTRUCTIONS)
        self.assertIn("acting on windows and workspaces\n  cannot be undone", prompt.INSTRUCTIONS)
        self.assertIn("window_close always asks the person first", prompt.INSTRUCTIONS)
        self.assertTrue(desktop.TOOLS["window_close"]["always_ask"])

    def test_he_uses_the_public_commands_and_the_doctor_tool(self):
        self.assertIn("cybex apps install --json APP", prompt.INSTRUCTIONS)
        self.assertNotIn("cybex software", prompt.INSTRUCTIONS)
        self.assertNotIn("cybex software", " ".join(spec["description"] for spec in desktop.TOOLS.values()))
        self.assertIn("doctor_run", prompt.PURPOSE_NOTES["system-check"])
        self.assertIn(prompt.SKILL, prompt.INSTRUCTIONS)
        self.assertEqual(prompt.SKILL, "/run/current-system/sw/share/cybexos/skill/SKILL.md")


class PromptSkillAgreementTest(unittest.TestCase):
    """His instructions stay short and point at the skill for the details, so
    the two must not drift apart: every command the prompt names is a real
    public `cybex` command that the skill documents, and the skill's rules
    for the assistant say the same as the prompt."""

    SKILL = ROOT / "agent-skills" / "cybexos"

    def prompt_commands(self):
        text = prompt.INSTRUCTIONS + " ".join(prompt.PURPOSE_NOTES.values())
        return sorted(set(re.findall(r"`(cybex [^`]+)`", text)))

    def test_every_command_he_is_told_to_run_is_public_and_real(self):
        sys.path.insert(0, str(ROOT / "lifecycle"))
        try:
            from cybexos import cli
        finally:
            sys.path.remove(str(ROOT / "lifecycle"))
        commands = self.prompt_commands()
        self.assertIn("cybex update apply TRANSACTION REVIEW_TOKEN", commands)
        documented = (self.SKILL / "references" / "commands.md").read_text()
        for command in commands:
            with self.subTest(command=command):
                words = shlex.split(command)[1:]
                with contextlib.redirect_stderr(io.StringIO()):
                    args, extra = cli._build_parser().parse_known_args(words)
                self.assertNotIn(args.command, cli.PLUMBING)
                self.assertTrue(not extra or args.command in cli.PASSTHROUGH, extra)
                verbs = [word for word in words if not word.startswith("-")][:2]
                self.assertIn("`cybex " + " ".join(verbs), documented)

    def test_the_skill_has_the_rules_the_prompt_points_at(self):
        self.assertIn("references/assistant.md", prompt.INSTRUCTIONS)
        rules = (self.SKILL / "references" / "assistant.md").read_text()
        section = rules[rules.index("## When you are the assistant"):]
        for command in ("cybex apps install --json APP", "cybex update stage local",
                        "cybex update apply TRANSACTION REVIEW_TOKEN"):
            self.assertIn(command, prompt.INSTRUCTIONS)
            self.assertIn(command, section)
        self.assertIn("doctor_run", section)
        self.assertIn("window always asks the person", section)
        # The fallback still commits through the conflict-aware writer: the
        # snapshot is for Undo, not for a concurrent change in Settings.
        self.assertIn("quickshell-settings.md#merge-safely", section)
        self.assertIn("shell's writer", section)
        self.assertNotIn("are not needed", section)
        self.assertIn("shell's writer", prompt.INSTRUCTIONS)
        self.assertIn("references/quickshell-settings.md", prompt.INSTRUCTIONS)
        settings = (self.SKILL / "references" / "quickshell-settings.md").read_text()
        self.assertIn("## When you are the assistant", settings)
        section_text = settings[settings.index("## When you are the assistant"):settings.index("## Merge safely")]
        self.assertIn("[Merge safely](#merge-safely)", section_text)
        self.assertIn("only for Undo", section_text)
        # The skill's own entry points the assistant reference out.
        self.assertIn("(references/assistant.md)", (self.SKILL / "SKILL.md").read_text())

    def test_every_assistant_setting_is_documented(self):
        # The settings in SettingsHelpers.js defaults(), in the skill's list
        # and in the user guide's table.
        helpers = (ROOT / "desktop/quickshell/Common/SettingsHelpers.js").read_text()
        body = helpers[helpers.index("function defaults()"):]
        body = body[:body.index("\n}\n")]
        keys = set(re.findall(r"^\s*(assistant[A-Z]\w*):", body, re.M))
        self.assertIn("assistantWindowContext", keys)
        self.assertIn("assistantApprovalPolicy", keys)
        rules = (self.SKILL / "references" / "assistant.md").read_text()
        listed = rules[rules.index("## Its settings"):]
        listed = listed[:listed.index("\n## ")]
        guide = (ROOT / "docs" / "assistant.md").read_text()
        table = guide[guide.index("\n## Settings\n"):]
        table = table[:table.index("\n### ")]
        for key in sorted(keys):
            with self.subTest(key=key):
                self.assertIn(f"`{key}`", listed)
                self.assertIn(f"`{key}`", table)

    def test_the_skills_links_resolve(self):
        for document in [self.SKILL / "SKILL.md", *sorted((self.SKILL / "references").glob("*.md"))]:
            for target in re.findall(r"\]\(([^)#]+\.md)(?:#[^)]*)?\)", document.read_text()):
                with self.subTest(document=document.name, target=target):
                    # Links work in the installed copy too: none leaves the skill.
                    self.assertFalse(target.startswith("../../"), target)
                    self.assertTrue((document.parent / target).is_file(), target)


class ChangeLogTest(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp(prefix="nas-"))
        self.home = self.root / "home"
        (self.home / ".config/cybexos").mkdir(parents=True)
        self.settings = self.home / ".config/cybexos/shell.json"
        self.settings.write_text(json.dumps({"bar": "solid", "assistantX": 10}))
        self.mode = "month"
        self.log = self.new_log()

    def tearDown(self):
        import shutil
        shutil.rmtree(self.root, ignore_errors=True)

    def new_log(self):
        log = changes.ChangeLog(self.root / "changes", lambda: {"assistantHistory": self.mode}, self.home)
        log.load()
        return log

    def turn_writing(self, identifier, values=None, files=None):
        snapshots = policy.Snapshots(self.home)
        snapshots.begin()
        for path in (files or {}):
            snapshots.take(str(path))
        if values is not None:
            current = json.loads(self.settings.read_text())
            current.update(values)
            self.settings.write_text(json.dumps(current))
        for path, content in (files or {}).items():
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content)
        snapshots.finish()
        entries = self.log.from_snapshots(FakeTurn(identifier), snapshots)
        self.log.save()
        return entries

    def status(self):
        return {row["id"]: row for row in self.log.summaries()}

    def test_preferences_are_undone_one_at_a_time(self):
        [first] = self.turn_writing("t-1", {"bar": "transparent", "assistantX": 400})
        self.assertEqual((first["kind"], first["key"], first["before"], first["after"]),
                         ("setting", "bar", "solid", "transparent"))
        [second] = self.turn_writing("t-2", {"bar": "blur"})
        rows = self.status()
        self.assertEqual(rows[first["id"]]["status"], "blocked")
        self.assertEqual(rows[first["id"]]["blockedBy"]["id"], second["id"])
        self.assertEqual(rows[second["id"]]["status"], "applied")
        self.assertEqual(self.log.undo_local(self.log.get(second["id"])), "")
        self.log.mark_undone(self.log.get(second["id"]))
        self.assertEqual(json.loads(self.settings.read_text())["bar"], "transparent")
        self.assertEqual(self.status()[first["id"]]["status"], "applied")
        self.log.undo_local(self.log.get(first["id"]))
        settings = json.loads(self.settings.read_text())
        self.assertEqual((settings["bar"], settings["assistantX"]), ("solid", 400))

    def test_a_turns_rows_check_only_its_own_entries(self):
        [first] = self.turn_writing("t-1", {"bar": "transparent"})
        [second] = self.turn_writing("t-2", {"bar": "blur"})
        [third] = self.turn_writing("t-3", {"clock24": True})
        checked = []
        holds = self.log._holds
        self.log._holds = lambda entry, settings, exists: checked.append(entry["id"]) or holds(entry, settings, exists)
        # A later turn's entry still blocks an earlier one it is not asked for.
        [row] = self.log.summaries(turn="t-1")
        self.assertEqual((row["id"], row["status"], row["blockedBy"]["id"]), (first["id"], "blocked", second["id"]))
        self.assertEqual(checked, [])
        [row] = self.log.summaries(turn="t-3")
        self.assertEqual((row["id"], row["status"]), (third["id"], "applied"))
        self.assertEqual(checked, [third["id"]])
        self.assertEqual({row["id"]: row["status"] for row in self.log.summaries()},
                         {first["id"]: "blocked", second["id"]: "applied", third["id"]: "applied"})

    def test_a_change_made_since_is_left_alone(self):
        [entry] = self.turn_writing("t-1", {"bar": "transparent"})
        self.settings.write_text(json.dumps({"bar": "blur"}))
        self.assertEqual(self.status()[entry["id"]]["status"], "changed")

    def test_a_file_that_became_a_link_is_changed_since(self):
        # A dotfile manager may link a file the assistant changed; the log
        # still lists, and calls it changed since, rather than failing.
        notes = self.home / "notes.txt"
        notes.write_text("before")
        [entry] = self.turn_writing("t-1", files={notes: "after"})
        real = self.home / "real-notes.txt"
        real.write_text("after")
        notes.unlink()
        notes.symlink_to(real)
        self.assertEqual(self.status()[entry["id"]]["status"], "changed")

    def test_state_files_are_private_and_a_failed_write_leaves_nothing(self):
        from cybexos_assistant import protocol
        folder = self.root / "state"
        protocol.write_private(folder / "state.json", b"{}")
        self.assertEqual((folder.stat().st_mode & 0o777, (folder / "state.json").stat().st_mode & 0o777),
                         (0o700, 0o600))
        with self.assertRaises(TypeError):
            protocol.write_private(folder / "state.json", "not bytes")
        self.assertEqual([path.name for path in folder.iterdir()], ["state.json"])
        self.assertEqual((folder / "state.json").read_bytes(), b"{}")

    def test_a_new_key_is_removed_again(self):
        [entry] = self.turn_writing("t-1", {"clock24": True})
        self.assertFalse(entry["hadBefore"])
        self.log.undo_local(entry)
        self.assertNotIn("clock24", json.loads(self.settings.read_text()))

    def test_files_and_widgets_survive_a_restart(self):
        notes = self.home / "notes.txt"
        notes.write_text("before")
        notes.chmod(0o640)
        plugin = self.home / ".local/share/cybexos/plugins/personal.cpu/manifest.json"
        entries = self.turn_writing("t-1", files={notes: "after", plugin: json.dumps({"id": "personal.cpu",
                                                                                         "name": "CPU"})})
        kinds = {entry["kind"]: entry for entry in entries}
        self.assertEqual((kinds["plugin"]["name"], kinds["plugin"]["op"]), ("CPU", "created"))
        self.assertEqual(kinds["file"]["path"], "~/notes.txt")
        self.log = self.new_log()
        self.assertEqual({row["status"] for row in self.log.summaries()}, {"applied"})
        for entry in self.log.entries:
            self.assertEqual(self.log.undo_local(entry), "")
        self.assertEqual(notes.read_text(), "before")
        self.assertEqual(notes.stat().st_mode & 0o777, 0o640)
        # A widget the turn created leaves no empty folders, but the plugins folder stays.
        self.assertFalse((self.home / ".local/share/cybexos/plugins/personal.cpu").exists())
        self.assertTrue((self.home / ".local/share/cybexos/plugins").exists())
        blobs = list((self.root / "changes" / "blobs").iterdir())
        self.assertTrue(all(oct(path.stat().st_mode & 0o777) == "0o600" for path in blobs))

    def test_nothing_is_saved_in_session_mode(self):
        self.mode = "session"
        self.log = self.new_log()
        notes = self.home / "notes.txt"
        notes.write_text("before")
        [entry] = self.turn_writing("t-1", files={notes: "after"})
        self.assertFalse((self.root / "changes" / "changes.json").exists())
        self.assertEqual(self.log.undo_local(entry), "")
        self.assertEqual(notes.read_text(), "before")

    def test_racy_safe_digest_and_settings_memo_respect_window_and_symlinks(self):
        import os
        import time

        notes = self.home / "memo.txt"
        notes.write_text("before")
        entries = self.turn_writing("t-1", values={"bar": "transparent"}, files={notes: "alpha!"})
        entry = next(item for item in entries if item["kind"] == "file")
        # Within the 100 ms racy window, even a same-size edit with restored mtime
        # is never masked by the memo.
        st = notes.stat()
        notes.write_text("OMEGA!")
        os.utime(notes, ns=(st.st_atime_ns, st.st_mtime_ns))
        self.assertEqual(self.status()[entry["id"]]["status"], "changed")

        # Restore expected content and age past the 100 ms racy window.
        notes.write_text("alpha!")
        time.sleep(0.12)
        self.assertEqual(self.status()[entry["id"]]["status"], "applied")
        self.assertIn(str(notes), self.log._digest_cache)
        # Cached hit must not re-open the file when unchanged.
        with patch("os.open", side_effect=AssertionError("expected digest cache hit")):
            self.assertEqual(self.status()[entry["id"]]["status"], "applied")

        # Replacing a cached file with a symlink is immediately rejected via lstat.
        target = self.home / "target.txt"
        target.write_text("alpha!")
        notes.unlink()
        notes.symlink_to(target)
        self.assertEqual(self.status()[entry["id"]]["status"], "changed")

        # Mutating the dict returned by current_settings() never corrupts the memo.
        first = self.log.current_settings()
        first["bar"] = "corrupted"
        self.assertEqual(self.log.current_settings()["bar"], "transparent")

    def test_history_summary_cache_invalidates_and_never_caches_live(self):
        from cybexos_assistant import history

        store = history.History(self.root / "conversations", lambda: {"assistantHistory": "forever"})
        record = store.create("claude")
        turn = Turn("t-1", "claude", "First question", self.home, set(), lambda *args: None)
        turn.status = "running"
        store.begin(record, turn)

        live_row = store.summaries(live={"id": "t-1", "conversation": record["id"],
                                         "status": "running", "step": "Reading files"})[0]
        self.assertEqual((live_row["status"], live_row["preview"]), ("running", "Reading files"))
        # Non-live call must not return the live step preview.
        non_live = store.summaries()[0]
        self.assertEqual(non_live["preview"], "")
        # Mutating returned dict must not corrupt the cache.
        non_live["title"] = "mutated"
        self.assertEqual(store.summaries()[0]["title"], "First question")

        # Finishing the turn invalidates the cached summary automatically.
        turn.status = "completed"
        turn.text = "Done answering."
        turn.finished_at = turn.started_at + 500
        store.finish(record, turn)
        done_row = store.summaries()[0]
        self.assertEqual((done_row["status"], done_row["preview"]), ("completed", "Done answering."))
        store.delete(record["id"])
        self.assertNotIn(record["id"], store._summary_cache)


class RoutineScheduleTest(unittest.TestCase):
    def test_next_moments(self):
        at = datetime.datetime(2026, 11, 2, 10, 0)   # a Monday
        self.assertEqual(routines.due_after({"kind": "daily", "time": "09:00"}, at),
                         datetime.datetime(2026, 11, 3, 9, 0))
        self.assertEqual(routines.due_after({"kind": "weekly", "time": "09:00", "weekday": 0}, at),
                         datetime.datetime(2026, 11, 9, 9, 0))
        self.assertEqual(routines.due_after({"kind": "weekly", "time": "11:00", "weekday": 0}, at),
                         datetime.datetime(2026, 11, 2, 11, 0))
        self.assertEqual(routines.due_after({"kind": "monthly", "time": "10:00", "day": 1},
                                            datetime.datetime(2026, 12, 5)), datetime.datetime(2027, 1, 1, 10, 0))
        self.assertIsNone(routines.due_after({"kind": "update"}, at))

    def test_a_missed_run_happens_once(self):
        store = routines.Routines(Path(tempfile.mkdtemp(prefix="nas-")) / "routines.json")
        routine, error = store.create("Check this computer", {"kind": "daily", "time": "09:00"})
        self.assertEqual(error, "")
        routine["createdAt"] = routines.to_ms(datetime.datetime(2026, 11, 1, 12, 0))
        now = routines.to_ms(datetime.datetime(2026, 11, 5, 12, 0))
        self.assertEqual(store.due(now), [routine])
        routine["lastRun"] = now
        self.assertEqual(store.due(now + 60000), [])
        update, _ = store.create("What changed?", {"kind": "update"}, version="1.0.9")
        self.assertEqual(store.due(now, "1.0.9"), [])
        self.assertEqual(store.due(now, "1.0.10"), [update])

    def test_bad_schedules_and_the_attention_line(self):
        store = routines.Routines(Path(tempfile.mkdtemp(prefix="nas-")) / "routines.json")
        self.assertIn("HH:MM", store.create("q", {"kind": "daily", "time": "9"})[1])
        self.assertIn("weekday", store.create("q", {"kind": "weekly", "time": "09:00"})[1])
        self.assertEqual(routines.split_attention("ATTENTION: yes\nFirmware waits."), (True, "Firmware waits."))
        self.assertEqual(routines.split_attention("**ATTENTION: no**\nAll good."), (False, "All good."))
        self.assertEqual(routines.split_attention("No marker"), (None, "No marker"))


class LaneTest(ServiceTest):
    async def test_a_side_question_that_needs_a_change_waits_and_runs_next(self):
        main = await self.ask("hang")
        await self.client.until(lambda m: m["method"] == "turn.delta")
        side = await self.ask("edit the bar")
        self.assertEqual(side["lane"], "side")
        done = await self.client.finished(lane="side")
        self.assertTrue(done["needsChange"])
        queued = await self.client.until(lambda m: m["method"] == "queue.updated" and m["params"]["queue"])
        self.assertEqual((queued["params"]["queue"]["conversation"], queued["params"]["queue"]["reason"]),
                         (side["conversation"], "change"))
        self.assertIn("bar", json.loads((self.harness.home / ".config/cybexos/shell.json").read_text()))
        self.assertEqual(json.loads((self.harness.home / ".config/cybexos/shell.json").read_text())["bar"], "solid")
        self.client.notifications.clear()
        await self.client.result("turn.stop", {"lane": "main"})
        ran = await self.client.turn(lambda turn: turn["id"] not in (main["id"],) and turn["status"] == "completed")
        self.assertEqual((ran["conversation"], ran["queued"], ran["lookOnly"]), (side["conversation"], True, False))
        self.assertEqual(json.loads((self.harness.home / ".config/cybexos/shell.json").read_text())["bar"],
                         "transparent")
        self.assertEqual([change["key"] for change in ran["changes"]], ["bar"])

    async def test_a_conversation_runs_in_one_lane_at_a_time(self):
        main = await self.ask("hang")
        await self.client.until(lambda m: m["method"] == "turn.delta")
        side = await self.ask("hang")
        self.assertEqual(side["lane"], "side")
        await self.client.result("turn.stop", {"lane": "main"})
        # The main lane is free, but the side one still answers that conversation.
        started = await self.client.result("turn.start", {"text": "and then?", "agent": "claude",
                                                          "conversation": side["conversation"]})
        self.assertEqual((started.get("turn"), started["queued"]["conversation"]), (None, side["conversation"]))
        self.assertFalse(self.harness.server.lanes["main"].busy())
        self.client.notifications.clear()
        await self.client.result("turn.stop", {"lane": "side"})
        ran = await self.client.turn(lambda turn: turn["id"] not in (main["id"], side["id"]))
        self.assertEqual((ran["conversation"], ran["queued"], ran["lane"]), (side["conversation"], True, "main"))
        await self.client.result("turn.stop", {"lane": "main"})

    async def test_a_question_asked_again_keeps_what_it_was_asked_with(self):
        shots = self.harness.runtime / "cybexos" / "assistant"
        shots.mkdir(parents=True, exist_ok=True)
        shot, pasted = shots / "shot-1.png", shots / "paste-1.png"
        for picture in (shot, pasted):
            picture.write_bytes(b"\x89PNG\r\n\x1a\n")
        main = await self.ask("hang")
        await self.client.until(lambda m: m["method"] == "turn.delta")
        side = await self.ask("edit the bar", model="opus", effort="low", screenshot=str(shot),
                              context={"output": "DP-1"},
                              attachments=[{"kind": "image", "path": str(pasted), "label": "paste.png"}])
        self.assertTrue(side["screenshot"])
        await self.client.finished(lane="side")
        await self.client.until(lambda m: m["method"] == "queue.updated" and m["params"]["queue"])
        item = self.harness.server.queue
        self.assertEqual((item["model"], item["effort"], item["context"], item["screenshot"]),
                         ("opus", "low", {"output": "DP-1"}, True))
        self.assertEqual(item["images"], [str(shot.resolve()), str(pasted.resolve())])
        self.assertEqual([note["kind"] for note in item["notes"]], ["image"])
        # The waiting question owns its images until it runs.
        self.assertTrue(shot.exists() and pasted.exists())
        self.client.notifications.clear()
        await self.client.result("turn.stop", {"lane": "main"})
        ran = await self.client.turn(lambda turn: turn["id"] != main["id"] and turn["status"] == "completed")
        self.assertEqual((ran["queued"], ran["screenshot"]), (True, True))
        argv = [entry["argv"] for entry in self.harness.entries() if entry.get("agent") == "claude"][-1]
        self.assertEqual((argv[argv.index("--model") + 1], argv[argv.index("--effort") + 1]), ("opus", "low"))
        self.assertFalse(shot.exists() or pasted.exists())

    async def test_a_side_question_that_needs_no_change_deletes_its_images(self):
        shots = self.harness.runtime / "cybexos" / "assistant"
        shots.mkdir(parents=True, exist_ok=True)
        picture = shots / "paste-2.png"
        picture.write_bytes(b"\x89PNG\r\n\x1a\n")
        await self.ask("hang")
        await self.client.until(lambda m: m["method"] == "turn.delta")
        # The fake answers "hang" to the look-only note's "change"; this one echoes.
        await self.ask("look at it and echo me", attachments=[{"kind": "image", "path": str(picture)}])
        done = await self.client.finished(lane="side")
        self.assertEqual((done["status"], done["needsChange"]), ("completed", False))
        self.assertIn("1 image the person attached", done["text"])
        self.assertIsNone(self.harness.server.queue)
        self.assertFalse(picture.exists())

    async def test_claude_gets_the_tool_server_and_a_side_question_cannot_edit(self):
        await self.ask("hang")
        await self.client.until(lambda m: m["method"] == "turn.delta")
        await self.ask("again echo me")
        await self.client.finished(lane="side")
        runs = [entry["argv"] for entry in self.harness.entries() if entry.get("agent") == "claude"]
        main, side = runs[0], runs[1]
        config = json.loads(main[main.index("--mcp-config") + 1])
        server = config["mcpServers"]["cybexos"]
        self.assertEqual((server["type"], server["args"]), ("stdio", ["-m", "cybexos_assistant", "mcp"]))
        self.assertEqual(server["env"]["CYBEXOS_ASSISTANT_LANE"], "main")
        self.assertNotIn("--disallowedTools", main)
        start = side.index("--disallowedTools")
        self.assertEqual(side[start + 1:start + 5], ["Edit", "Write", "MultiEdit", "NotebookEdit"])
        self.assertEqual(json.loads(side[side.index("--mcp-config") + 1])["mcpServers"]["cybexos"]["env"]
                         ["CYBEXOS_ASSISTANT_LANE"], "side")

    async def test_one_question_waits_at_most(self):
        await self.ask("hang")
        await self.ask("hang")
        waiting = await self.client.result("turn.start", {"text": "third", "agent": "claude"})
        self.assertEqual(waiting["queued"]["text"], "third")
        busy = await self.client.call("turn.start", {"text": "fourth", "agent": "claude"})
        self.assertEqual(busy["error"]["code"], -32001)
        await self.client.result("queue.remove")
        hello = await self.client.result("hello", {"client": "test", "protocol": 1})
        self.assertIsNone(hello["queue"])
        self.assertEqual(hello["side"]["lane"], "side")


class AttachmentTest(ServiceTest):
    async def test_text_and_images_reach_the_agent(self):
        log = self.harness.home / "build.log"
        log.write_text("error: linker failed")
        await self.ask("echo me", attachments=[{"kind": "window", "label": "Kitty · build"},
                                               {"kind": "file", "path": str(log), "label": "build.log"},
                                               {"kind": "selection", "text": "line one"}])
        done = await self.client.finished()
        self.assertIn("The person was looking at this window: Kitty · build.", done["text"])
        self.assertIn("error: linker failed", done["text"])
        self.assertIn("Text the person selected", done["text"])
        binary = self.harness.home / "blob.bin"
        binary.write_bytes(b"\xff\xfe\x00")
        refused = await self.client.call("turn.start", {"text": "x", "agent": "claude",
                                                        "attachments": [{"kind": "file", "path": str(binary)}]})
        self.assertIn("Only text files and images", refused["error"]["message"])
        shots = self.harness.runtime / "cybexos" / "assistant"
        picture = shots / "paste-1.png"
        picture.write_bytes(b"\x89PNG\r\n\x1a\n")
        self.client.notifications.clear()
        await self.ask("image please", attachments=[{"kind": "image", "path": str(picture), "label": "paste.png"}])
        self.assertEqual((await self.client.finished())["text"], "image:image/png")
        self.assertFalse(picture.exists())

    async def test_only_desktop_screenshots_are_called_screenshots(self):
        shots = self.harness.runtime / "cybexos" / "assistant"
        shots.mkdir(parents=True, exist_ok=True)
        screenshot_note = "A screenshot of the display the person is looking at"
        cases = (
            # A dropped or pasted image, also from a shell that sends no flag.
            ({"attachments": [{"kind": "image", "label": "paste.png"}]}, False, "1 image the person attached"),
            ({"attachments": [{"kind": "image", "label": "drop.png", "screenshot": False}]}, False,
             "1 image the person attached"),
            # A desktop screenshot attached as an image.
            ({"attachments": [{"kind": "image", "label": "Screenshot", "screenshot": True}]}, True, None),
            # The screenshot button's own screenshot.
            ({"screenshot": True}, True, None),
        )
        for number, (params, expected, attached) in enumerate(cases):
            with self.subTest(params=params):
                picture = shots / f"image-{number}.png"
                picture.write_bytes(b"\x89PNG\r\n\x1a\n")
                if "attachments" in params:
                    params = {"attachments": [dict(item, path=str(picture)) for item in params["attachments"]]}
                else:
                    params = {"screenshot": str(picture)}
                self.client.notifications.clear()
                started = await self.ask("echo me", context={"output": "DP-1"}, **params)
                done = await self.client.finished()
                self.assertEqual((started["screenshot"], screenshot_note in done["text"]), (expected, expected))
                if attached:
                    self.assertIn(attached, done["text"])
                else:
                    self.assertNotIn("the person attached", done["text"])


class RefusalTest(ServiceTest):
    async def test_a_refusal_marks_the_rest_of_the_turn_with_both_agents(self):
        for agent, expected in (("claude", "deny/allow"), ("codex", "decision:decline")):
            with self.subTest(agent=agent):
                self.client.notifications.clear()
                started = await self.ask("refuse to reboot", agent=agent)
                self.assertFalse(started["refused"])
                refused = await self.client.turn(lambda turn: turn["refused"])
                self.assertEqual(refused["status"], "running")
                done = await self.client.finished()
                self.assertEqual((done["status"], done["text"], done["refused"]), ("completed", expected, True))
                self.client.notifications.clear()
                await self.ask("echo me", agent=agent)
                self.assertFalse((await self.client.finished())["refused"])

    async def test_the_persons_own_deny_is_not_a_refusal(self):
        self.approval_policy("ask")
        for agent, text in (("claude", "bash"), ("codex", "command")):
            with self.subTest(agent=agent):
                self.client.notifications.clear()
                await self.ask(text, agent=agent)
                card = (await self.client.turn(lambda turn: turn["approvals"]))["approvals"][0]
                await self.client.result("approval.respond", {"id": card["id"], "decision": "deny"})
                done = await self.client.finished()
                self.assertEqual(done["status"], "completed")
                self.assertFalse(any(m["params"]["turn"]["refused"] for m in self.client.notifications
                                     if m["method"] == "turn.updated" and m["params"]["turn"]))

    async def test_each_kind_of_refusal_counts(self):
        for decision in (policy.decide_edit(["/etc/cybexos/release.json"], self.harness.home),
                         policy.decide_command("sudo true"), policy.decide_command("reboot"),
                         policy.decide_command("systemctl poweroff"), policy.decide_command("nixos-rebuild switch"),
                         policy.decide_command("cybex update rollback")):
            with self.subTest(decision=decision):
                turn = Turn("t-1", "claude", "q", self.harness.home, set(), lambda *args: None)
                self.assertEqual((await turn.authorize(decision))[0], "deny")
                self.assertTrue(turn.snapshot()["refused"])
                await turn.authorize(policy.decide_command("ls"))
                self.assertTrue(turn.snapshot()["refused"])


# What the shell answers for settings_show (Common/AssistantTools.qml).
SHOWN = {"row": "glassEnabled", "label": "Glass effect", "page": "Appearance", "tab": "", "group": "Surfaces",
         "widget": "", "where": "Appearance › Glass effect", "shown": True}
# And for a row Settings cannot highlight: Settings opened on its page.
PAGE_ONLY = {"row": "keyboard:keyboard-layouts", "label": "Keyboard layouts", "page": "Keyboard", "tab": "Layouts",
             "group": "Keyboard layouts", "widget": "", "where": "Keyboard › Layouts › Keyboard layouts",
             "shown": False, "note": "Settings is open on Keyboard › Layouts, but Settings cannot highlight this row "
                                     "there. Tell the person where to look on that page: Keyboard layouts."}


class DesktopCallTest(ServiceTest):
    async def asyncSetUp(self):
        await super().asyncSetUp()
        self.shell = await FakeShell({
            "settings_set": {"ok": True, "result": {"key": "bar", "before": "solid", "after": "transparent"}},
            "window_info": {"ok": True, "result": {"title": "notes.txt — Editor", "app": "Editor"}},
            "app_open": {"ok": False, "error": "No app is called Nonesuch."},
            "settings_show": {"ok": True, "result": SHOWN},
        }).open(self.harness.socket)
        self.tools = await Client().open(self.harness.socket)

    async def asyncTearDown(self):
        await self.tools.close()
        await self.shell.close()
        await super().asyncTearDown()

    async def call(self, tool, arguments, lane="main"):
        return await self.tools.result("desktop.call", {"tool": "mcp__cybexos__" + tool, "arguments": arguments,
                                                        "lane": lane})

    async def test_troubleshooting_always_asks_and_only_shares_the_selected_summary(self):
        await self.ask("hang")
        server = self.harness.server
        report = {"checks": [{"id": "audio", "state": "ok", "summary": "private",
                              "facts": {"soundCards": 1, "outputs": [{"description": "private"}]}}]}
        with patch.object(server, "_cybex", return_value=report) as doctor:
            invalid = await self.call("troubleshoot", {"topic": "audio", "repair": "pause-work"})
            self.assertTrue(invalid["isError"])
            for decision in ("deny", "allow"):
                self.client.notifications.clear()
                task = asyncio.create_task(self.call("troubleshoot", {"topic": "audio"}))
                card = (await self.client.turn(lambda turn: turn["approvals"]))["approvals"][0]
                self.assertIn("provider", card["title"])
                self.assertFalse(card["remember"])
                doctor.assert_not_called()
                await self.client.result("approval.respond", {"id": card["id"], "decision": decision})
                reply = await task
                self.assertEqual(reply["isError"], decision == "deny")
            doctor.assert_awaited_once_with(["doctor", "--json"], 30)
            self.assertEqual(json.loads(reply["text"])["now"]["outputs"], 1)
            self.assertNotIn("private", reply["text"])
            path = server.notebook.path
            self.assertNotIn("private", path.read_text())
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            await self.client.result("conversation.clear")
            self.assertFalse(path.exists())
            self.assertFalse(server.notebook.records)

    async def test_tools_run_through_the_shell_and_are_listed_as_steps(self):
        idle = await self.call("settings_get", {})
        self.assertTrue(idle["isError"])
        await self.ask("hang")
        result = await self.call("settings_set", {"key": "bar", "value": "transparent"})
        self.assertEqual((result["isError"], json.loads(result["text"])["after"]), (False, "transparent"))
        self.assertEqual(self.shell.requests[-1], ("settings_set", {"key": "bar", "value": "transparent"}))
        failed = await self.call("app_open", {"app": "Nonesuch"})
        self.assertEqual((failed["isError"], failed["text"]), (True, "No app is called Nonesuch."))
        turn = await self.client.turn(lambda turn: len(turn["steps"]) >= 2)
        self.assertEqual([(step["label"], step["detail"], step["tool"]) for step in turn["steps"][:2]],
                         [("Changed a preference", "bar", True), ("Opened an app", "Nonesuch", True)])
        invalid = await self.call("window_move", {"address": "a1"})
        self.assertEqual(invalid["text"], "workspace is required.")

    async def test_saved_desktops_need_consent_and_do_not_share_terminal_paths(self):
        await self.ask("hang")
        name = "My desk"
        result = {"ok": True, "sessions": [{"name": name, "windows": 2, "workspaces": 1,
                                             "apps": ["Private"], "cwd": "/private"}], "placed": 2}
        with patch.object(self.harness.server, "_json_helper", return_value=result) as helper:
            answer = await self.call("desktop_sessions", {})
            self.assertEqual(json.loads(answer["text"]), {"sessions": [{"name": name, "windows": 2, "workspaces": 1}]})
            helper.assert_awaited_once_with("cybexos-sessions", ["list"], 40)
            helper.reset_mock()
            self.assertTrue((await self.call("desktop_save", {"name": "Bad\nname"}))["isError"])
            for action, decision in (("save", "deny"), ("restore", "allow")):
                self.client.notifications.clear()
                task = asyncio.create_task(self.call("desktop_" + action, {"name": name}))
                card = (await self.client.turn(lambda turn: turn["approvals"]))["approvals"][0]
                self.assertEqual(card["facts"][0]["value"], name)
                self.assertFalse(card["remember"])
                helper.assert_not_called()
                await self.client.result("approval.respond", {"id": card["id"], "decision": decision})
                answer = await task
                self.assertEqual(answer["isError"], decision == "deny")
            helper.assert_awaited_once_with("cybexos-sessions", ["restore", "--", name], 40)
            self.assertEqual(json.loads(answer["text"]), {"placed": 2})

    async def test_a_side_question_may_only_look(self):
        await self.ask("hang")
        await self.ask("hang")
        looked = await self.call("settings_get", {}, lane="side")
        self.assertFalse(looked["isError"])
        refused = await self.call("settings_set", {"key": "bar", "value": "x"}, lane="side")
        self.assertTrue(refused["isError"])
        self.assertIn("may only look", refused["text"])
        side = await self.client.turn(lambda turn: turn["needsChange"], lane="side")
        self.assertTrue(side["lookOnly"])

    async def test_showing_a_setting_answers_where_it_is_and_records_nothing(self):
        await self.ask("hang")
        shown = await self.call("settings_show", {"row": "glassEnabled"})
        self.assertFalse(shown["isError"])
        self.assertEqual(json.loads(shown["text"]), SHOWN)
        self.assertEqual(self.shell.requests[-1], ("settings_show", {"row": "glassEnabled"}))
        turn = await self.client.turn(lambda turn: turn["step"] == "Showing a setting")
        self.assertEqual(turn["stepKind"], "change")
        self.assertEqual([(step["label"], step["detail"], step["tool"]) for step in turn["steps"]],
                         [("Showed a setting", "glassEnabled", True)])
        # An unknown key, or one Settings has no row for, fails with the shell's words.
        self.shell.answers["settings_show"] = {
            "ok": False, "error": "There is no setting called glass. Use settings_search to find one."}
        unknown = await self.call("settings_show", {"row": "glass"})
        self.assertEqual((unknown["isError"], unknown["text"]),
                         (True, "There is no setting called glass. Use settings_search to find one."))
        self.assertEqual((await self.call("settings_show", {}))["text"], "row is required.")
        # A row Settings cannot highlight: the shell's answer, page and note, goes back as it is.
        self.shell.answers["settings_show"] = {"ok": True, "result": PAGE_ONLY}
        opened = await self.call("settings_show", {"row": "keyboard:keyboard-layouts"})
        self.assertEqual((opened["isError"], json.loads(opened["text"])), (False, PAGE_ONLY))
        self.assertEqual(self.shell.requests[-1], ("settings_show", {"row": "keyboard:keyboard-layouts"}))
        await self.client.result("turn.stop")
        done = await self.client.finished()
        self.assertEqual(done["changes"], [])
        self.assertEqual((await self.client.result("change.list"))["changes"], [])

    async def test_showing_a_setting_needs_no_card_but_is_not_looking(self):
        self.approval_policy("ask")
        await self.ask("hang")
        self.assertFalse((await self.call("settings_show", {"row": "glassEnabled"}))["isError"])
        self.assertEqual((await self.client.turn(lambda turn: turn["step"] == "Showing a setting"))["approvals"], [])
        # A question answered alongside may only look; a window put on the
        # person's screen unasked is not looking.
        await self.ask("hang")
        refused = await self.call("settings_show", {"row": "glassEnabled"}, lane="side")
        self.assertTrue(refused["isError"])
        self.assertIn("may only look", refused["text"])
        self.assertEqual(len([tool for tool, _ in self.shell.requests if tool == "settings_show"]), 1)
        self.assertTrue((await self.client.turn(lambda turn: turn["needsChange"], lane="side"))["lookOnly"])

    async def test_closing_a_window_always_asks_and_removals_ask_first(self):
        await self.ask("hang")
        closing = asyncio.create_task(self.call("window_close", {"address": "a1"}))
        card = (await self.client.turn(lambda turn: turn["approvals"]))["approvals"][0]
        self.assertEqual((card["title"], card["facts"][0]["value"]), ("Close this window?", "notes.txt — Editor"))
        await self.client.result("approval.respond", {"id": card["id"], "decision": "allow"})
        self.assertFalse((await closing)["isError"])
        self.assertEqual(self.shell.requests[-1], ("window_close", {"address": "a1"}))
        self.approval_policy("ask")
        await self.client.result("turn.stop")
        self.client.notifications.clear()
        await self.ask("hang")
        installed = {"installed": [{"id": "com.spotify.Client", "name": "Spotify", "installation": "user"}]}
        with patch.object(self.harness.server, "_cybex", return_value=installed):
            removing = asyncio.create_task(self.call("flatpak_remove", {"id": "com.spotify.Client", "name": "Different"}))
            card = (await self.client.turn(lambda turn: turn["approvals"]))["approvals"][0]
            self.assertEqual(card["title"], "Remove Spotify?")
            self.assertIn({"label": "For", "value": "Your account only"}, card["facts"])
            await self.client.result("approval.respond", {"id": card["id"], "decision": "deny"})
            self.assertTrue((await removing)["isError"])

    async def test_the_mcp_server_lists_and_forwards(self):
        listed = await mcp.handle({"jsonrpc": "2.0", "id": 1, "method": "tools/list"}, self.harness.socket, "main")
        self.assertIn("settings_set", [tool["name"] for tool in listed["result"]["tools"]])
        hello = await mcp.handle({"jsonrpc": "2.0", "id": 2, "method": "initialize",
                                  "params": {"protocolVersion": "2025-03-26"}}, self.harness.socket, "main")
        self.assertEqual(hello["result"]["protocolVersion"], "2025-03-26")
        await self.ask("hang")
        called = await mcp.handle({"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {
            "name": "settings_set", "arguments": {"key": "bar", "value": "transparent"}}}, self.harness.socket, "main")
        self.assertFalse(called["result"]["isError"])
        self.assertIn("transparent", called["result"]["content"][0]["text"])
        unknown = await mcp.handle({"jsonrpc": "2.0", "id": 4, "method": "tools/call",
                                    "params": {"name": "rm_rf", "arguments": {}}}, self.harness.socket, "main")
        self.assertTrue(unknown["result"]["isError"])
        self.assertIsNone(await mcp.handle({"jsonrpc": "2.0", "method": "notifications/initialized"},
                                           self.harness.socket, "main"))


class ChangesServiceTest(ServiceTest):
    async def test_undo_from_the_log_and_after_a_restart(self):
        turn = await self.ask("edit the bar")
        done = await self.client.finished()
        [change] = done["changes"]
        self.assertEqual((change["key"], change["before"], change["after"], change["undoable"]),
                         ("bar", "solid", "transparent", True))
        listed = (await self.client.result("change.list"))["changes"]
        self.assertEqual([row["id"] for row in listed], [change["id"]])
        await self.client.close()
        await self.harness.stop()
        await self.harness.start()
        self.client = await Client().open(self.harness.socket)
        undone = await self.client.result("change.undo", {"id": change["id"]})
        self.assertEqual(undone, {"restored": [change["id"]], "skipped": []})
        shell = json.loads((self.harness.home / ".config/cybexos/shell.json").read_text())
        self.assertEqual(shell["bar"], "solid")
        again = await self.client.result("change.undo", {"id": change["id"]})
        self.assertEqual(again["skipped"][0]["id"], change["id"])
        self.assertEqual((await self.client.result("change.list"))["changes"][0]["status"], "undone")
        cleared = await self.client.result("conversation.clear")
        self.assertTrue(cleared["ok"])
        self.assertEqual((await self.client.result("change.list"))["changes"], [])
        self.assertTrue(turn["id"])


class RoutineServiceTest(ServiceTest):
    async def test_a_routine_runs_looks_only_and_reports(self):
        bad = await self.client.call("routine.create", {"question": "q", "schedule": {"kind": "daily"}})
        self.assertEqual(bad["error"]["code"], -32602)
        created = (await self.client.result("routine.create", {
            "question": "Send the routine report", "title": "Monday check",
            "schedule": {"kind": "weekly", "time": "09:00", "weekday": 0}}))["routine"]
        self.assertEqual((created["notify"], created["enabled"]), ("attention", True))
        started = await self.client.result("routine.run", {"id": created["id"]})
        self.assertEqual(started, {"started": True, "waiting": False})
        finished = await self.client.until(lambda m: m["method"] == "routine.finished")
        params = finished["params"]
        self.assertEqual((params["attention"], params["notify"], params["routine"]["title"]),
                         (True, True, "Monday check"))
        done = await self.client.finished()
        self.assertEqual((done["text"], done["lookOnly"], done["routine"]["id"]),
                         ("The SSD firmware update is waiting.", True, created["id"]))
        row = (await self.client.result("conversation.list"))["conversations"][0]
        self.assertEqual((row["routine"]["id"], row["title"]), (created["id"], "Monday check"))
        listed = (await self.client.result("routine.list"))["routines"][0]
        self.assertEqual((listed["last"]["attention"], listed["last"]["conversation"]), (True, row["id"]))
        self.assertGreater(listed["next"], 0)
        paused = (await self.client.result("routine.update", {"id": created["id"], "enabled": False}))["routine"]
        self.assertFalse(paused["enabled"])
        await self.client.result("routine.delete", {"id": created["id"]})
        self.assertEqual((await self.client.result("routine.list"))["routines"], [])

    async def overdue(self, question):
        routine = (await self.client.result("routine.create", {
            "question": question, "agent": "claude", "schedule": {"kind": "daily", "time": "00:01"}}))["routine"]
        stored = self.harness.server.routines.get(routine["id"])
        stored["createdAt"] = routines.to_ms(datetime.datetime.now() - datetime.timedelta(days=3))
        return routine

    async def test_a_routine_that_takes_a_while_runs_once(self):
        server = self.harness.server
        routine = await self.overdue("hang")
        await server._routine_tick()
        self.assertEqual(server.lanes["main"].turn.routine["id"], routine["id"])
        # Still due while it runs (its last run is recorded when it ends).
        await server._routine_tick()
        self.assertEqual(server.waiting_routines, [])
        await self.client.result("turn.stop")
        await self.client.until(lambda m: m["method"] == "routine.finished")
        await asyncio.sleep(0.2)
        self.assertFalse(server.lanes["main"].busy())
        self.assertEqual(sum(1 for record in server.history.records.values() if record.get("routine")), 1)

    async def test_a_paused_routine_no_longer_waits(self):
        server = self.harness.server
        await self.ask("hang")
        routine = await self.overdue("Send the routine report")
        await server._routine_tick()
        self.assertEqual(server.waiting_routines, [routine["id"]])
        await self.client.result("routine.update", {"id": routine["id"], "enabled": False})
        self.assertEqual(server.waiting_routines, [])

    async def test_a_routine_waits_for_a_busy_assistant(self):
        created = (await self.client.result("routine.create", {
            "question": "Send the routine report", "schedule": {"kind": "daily", "time": "08:00"}}))["routine"]
        await self.ask("hang")
        self.assertEqual(await self.client.result("routine.run", {"id": created["id"]}),
                         {"started": False, "waiting": True})
        await self.client.result("turn.stop")
        finished = await self.client.until(lambda m: m["method"] == "routine.finished")
        self.assertTrue(finished["params"]["attention"])


if __name__ == "__main__":
    unittest.main()
