"""Ask Cybex installs an app it suggests only once the person names it on a
review card: the service against the fake agents of test_assistant.py and a
fake `cybex` that answers like Software's Flathub worker
(lifecycle/cybexos/flathub.py): status, an app's page, and an install or
removal that runs a while and then succeeds or fails.

Review → installing → done (Open, Undo) or failed (Try again), as the
approved Ask Cybex design shows it; nothing on the card is the agent's but
its reason, and nothing installs before the person's Install.
"""

import asyncio
import json
import os
from pathlib import Path
import re
import sys
import textwrap
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "desktop" / "assistant"))
sys.path.insert(0, str(Path(__file__).resolve().parent))

from cybexos_assistant import NAME, PRODUCT, desktop, desktop_tools, prompt, turn as turn_module  # noqa: E402
from test_assistant import Client, ServiceTest  # noqa: E402


AUDACITY = "org.audacityteam.Audacity"
ICON = "https://dl.flathub.org/media/org/audacityteam/Audacity/a1/icons/128x128/org.audacityteam.Audacity.png"
UNREACHABLE = "Flathub couldn't be reached. Check your internet connection and try again."
# A question the fake Claude Code keeps open ("hang"), as a person would ask it.
QUESTION = "I need an app to record my podcast, hang on"
REASON = "Trim pauses, mix in music and export an MP3."

# `cybex software flathub …` as Software's worker answers it. The state file
# says what Flathub has and what this account has installed; a change runs
# for two status reads, then ends as `fail` says (once) or as asked.
FAKE_CYBEX = r'''
import json, os, sys
from pathlib import Path

path = Path(os.environ["FAKE_FLATHUB"])
state = json.loads(path.read_text())
with Path(os.environ["FAKE_FLATHUB"] + ".log").open("a") as log:
    log.write(json.dumps(sys.argv[1:]) + "\n")

def save():
    path.write_text(json.dumps(state))

def fail(message):
    # cybex's JSON commands say why on stderr (lifecycle/cybexos/cli.py's entry).
    print(json.dumps({"error": message}), file=sys.stderr)
    sys.exit(1)

args = sys.argv[1:]
if args[:2] != ["software", "flathub"]:
    fail("Unexpected command.")
verb = args[2]
if verb == "status":
    task = state.get("task")
    if task and task["state"] in ("queued", "running"):
        task["state"] = "running"
        task["left"] -= 1
        if task["left"] <= 0:
            if state.get("fail"):
                task["state"], task["error"] = "failed", state.pop("fail")
            else:
                task["state"] = "done"
                app = task["ids"][0]
                if task["action"] == "install":
                    state["installed"].append({"id": app, "name": task["names"].get(app, app),
                                               "installation": "user", "desktop": True, "icon": ""})
                else:
                    state["installed"] = [row for row in state["installed"] if row["id"] != app]
        save()
    print(json.dumps({"schema": 1, "enabled": state.get("enabled", True),
                      "available": state.get("available", True), "remote": True, "proprietary": False,
                      "task": {key: value for key, value in task.items() if key != "left"} if task else None,
                      "installed": state["installed"]}))
elif verb == "app":
    app = args[3]
    page = state["apps"].get(app)
    if page is None:
        fail("Flathub doesn't have this app.")
    here = [row for row in state["installed"] if row["id"] == app]
    print(json.dumps(dict(page, installed=here[0] if here else None)))
elif verb in ("install", "remove"):
    if state.get("refuse"):
        fail(state.pop("refuse"))
    names = json.loads(args[args.index("--names") + 1])
    app = args[-1]
    state["count"] = state.get("count", 0) + 1
    state["task"] = {"id": "task-%d" % state["count"], "action": verb, "ids": [app], "names": names,
                     "state": "queued", "error": "", "left": 2}
    save()
    print(json.dumps({"accepted": True, "task": state["task"]["id"]}))
else:
    fail("Unexpected command.")
'''


def flathub_page(app_id, name, **extra):
    """What `cybex software flathub app ID` prints (flathub.details)."""
    return dict({"id": app_id, "name": name, "summary": "Record and edit audio files", "description": ["Long."],
                 "developer": "Muse Group", "license": "GPL-3.0-only", "free": True, "verified": True,
                 "icon": ICON, "screenshots": [{"url": "https://dl.flathub.org/media/shot.png"}], "brand": {},
                 "homepage": "https://www.audacityteam.org", "version": "3.7.1", "downloadBytes": 41_400_000,
                 "installedBytes": 120_000_000, "runtime": "org.freedesktop.Platform", "eol": False,
                 "permissions": ["files-home", "network"], "supported": True, "unavailable": ""}, **extra)


class InstallTest(ServiceTest):
    async def asyncSetUp(self):
        # The service looks for cybex on its own PATH.
        self.poll = patch.object(desktop_tools, "FLATHUB_POLL", 0.02)
        self.poll.start()
        await super().asyncSetUp()
        harness = self.harness
        self.flathub = harness.root / "flathub.json"
        self.write_state({"installed": [], "task": None, "apps": {
            AUDACITY: flathub_page(AUDACITY, "Audacity"),
            "org.kde.kdenlive": flathub_page("org.kde.kdenlive", "Kdenlive", developer="KDE"),
            "com.example.Unfree": flathub_page("com.example.Unfree", "Unfree", free=False, unavailable="unfree"),
            "com.example.Elsewhere": flathub_page("com.example.Elsewhere", "Elsewhere", supported=False)}})
        script = harness.bin / "cybex"
        script.write_text(f"#!{sys.executable}\n" + textwrap.dedent(FAKE_CYBEX))
        script.chmod(0o755)
        harness.server.env["PATH"] = os.pathsep.join([str(harness.bin), harness.server.env.get("PATH", "")])
        harness.server.env["FAKE_FLATHUB"] = str(self.flathub)
        self.tools = await Client().open(harness.socket)

    async def asyncTearDown(self):
        await self.tools.close()
        await super().asyncTearDown()
        self.poll.stop()

    def write_state(self, value):
        self.flathub.write_text(json.dumps(value))

    def state(self):
        return json.loads(self.flathub.read_text())

    def change(self, **fields):
        state = self.state()
        state.update(fields)
        self.write_state(state)

    def commands(self):
        log = Path(str(self.flathub) + ".log")
        return [json.loads(line) for line in log.read_text().splitlines()] if log.exists() else []

    def changed_flathub(self):
        return [words for words in self.commands() if words[2] in ("install", "remove")]

    async def call(self, tool, arguments, lane="main"):
        return await self.tools.result("desktop.call", {"tool": "mcp__cybexos__" + tool, "arguments": arguments,
                                                        "lane": lane})

    async def review(self, app=AUDACITY, reason=REASON, **extra):
        """Starts flatpak_install and returns (the running call, its card)."""
        self.client.notifications.clear()
        arguments = dict({"id": app, "reason": reason}, **extra)
        call = asyncio.create_task(self.call("flatpak_install", arguments))
        turn = await self.client.turn(lambda turn: turn["approvals"])
        return call, turn["approvals"][0]

    async def install_state(self, predicate, timeout=8.0):
        turn = await self.client.turn(lambda turn: turn["installs"] and predicate(turn["installs"][0]), timeout)
        return turn["installs"][0], turn

    async def test_an_install_asks_by_name_under_always_allow_and_shows_flathubs_facts(self):
        # Always allow is the default: every other tool runs without a card.
        await self.ask(QUESTION)
        call, card = await self.review(name="Audacious")
        self.assertEqual(card["kind"], "install")
        self.assertEqual((card["title"], card["question"], card["reason"]),
                         ("Install Audacity?", QUESTION, REASON))
        self.assertEqual((card["source"], card["account"], card["remember"]), ("flathub", "user", False))
        app = card["app"]
        # Flathub's own words, not the agent's name for it.
        self.assertEqual((app["id"], app["name"], app["developer"], app["license"], app["free"], app["verified"]),
                         (AUDACITY, "Audacity", "Muse Group", "GPL-3.0-only", True, True))
        self.assertEqual((app["downloadBytes"], app["installedBytes"], app["icon"], app["permissions"]),
                         (41_400_000, 120_000_000, ICON, ["files-home", "network"]))
        for kept_out in ("screenshots", "description", "brand", "installed", "unavailable"):
            self.assertNotIn(kept_out, app)
        self.assertIn({"label": "For", "value": "Your account only"}, card["facts"])
        # Nothing has changed on Flathub yet.
        self.assertEqual(self.changed_flathub(), [])
        await self.client.result("approval.respond", {"id": card["id"], "decision": "allow"})
        result = await call
        self.assertFalse(result["isError"], result)
        answer = json.loads(result["text"])
        self.assertEqual((answer["done"], answer["installed"], answer["name"]), (True, AUDACITY, "Audacity"))
        self.assertEqual(self.changed_flathub(), [["software", "flathub", "install", "--names",
                                                  json.dumps({AUDACITY: "Audacity"}), AUDACITY]])
        install, turn = await self.install_state(lambda item: item["state"] == "done" and item["undoable"])
        self.assertEqual((install["app"]["name"], install["question"], install["reason"], install["desktop"]),
                         ("Audacity", QUESTION, REASON, AUDACITY))
        self.assertEqual((install["source"], install["account"], install["error"], install["attempts"]),
                         ("flathub", "user", "", 1))
        [change] = [row for row in turn["changes"] if row["kind"] == "app"]
        self.assertEqual((install["change"], change["app"], change["op"]),
                         (change["id"], {"id": AUDACITY, "name": "Audacity"}, "installed"))
        self.assertIn({"label": "Installed an app", "detail": "Audacity", "tool": True}, turn["steps"])

    async def test_the_card_follows_the_install_while_it_runs(self):
        await self.ask(QUESTION)
        call, card = await self.review()
        await self.client.result("approval.respond", {"id": card["id"], "decision": "allow"})
        installing, turn = await self.install_state(lambda item: item["state"] == "installing")
        self.assertEqual((turn["step"], turn["stepKind"]), ("Installing Audacity", "install"))
        self.assertFalse(installing["undoable"])
        await self.install_state(lambda item: item["phase"] == "running")
        # The service does not restart itself into an update meanwhile.
        self.assertEqual(self.harness.server.installs_running, 1)
        self.assertFalse((await call)["isError"])
        self.assertEqual(self.harness.server.installs_running, 0)

    async def test_each_app_is_approved_by_name_and_never_remembered(self):
        for policy in ("always", "ask"):
            with self.subTest(policy=policy):
                self.approval_policy(policy)
                self.write_state(dict(self.state(), installed=[], task=None))
                await self.ask(QUESTION)
                call, card = await self.review()
                # "Always" on an install card counts once: the next app asks again.
                await self.client.result("approval.respond", {"id": card["id"], "decision": "always"})
                self.assertFalse((await call)["isError"])
                second, card = await self.review("org.kde.kdenlive", "Cut the video of the episode.")
                self.assertEqual((card["kind"], card["app"]["name"], card["app"]["developer"]),
                                 ("install", "Kdenlive", "KDE"))
                await self.client.result("approval.respond", {"id": card["id"], "decision": "deny"})
                self.assertTrue((await second)["isError"])
                await self.client.result("turn.stop")
                await self.client.finished()

    async def test_not_now_installs_nothing_and_tells_the_agent_why(self):
        await self.ask(QUESTION)
        call, card = await self.review()
        await self.client.result("approval.respond", {"id": card["id"], "decision": "deny"})
        result = await call
        self.assertTrue(result["isError"])
        self.assertEqual(result["text"], turn_module.INSTALL_DECLINED_MESSAGE.format(name="Audacity"))
        self.assertIn("Do not install or propose it again unless they ask", result["text"])
        self.assertEqual(self.changed_flathub(), [])
        turn = await self.client.turn(lambda turn: not turn["approvals"])
        self.assertEqual((turn["installs"], turn["changes"]), ([], []))

    async def test_a_failed_install_says_why_and_try_again_installs_it(self):
        self.change(fail=UNREACHABLE)
        await self.ask(QUESTION)
        call, card = await self.review()
        await self.client.result("approval.respond", {"id": card["id"], "decision": "allow"})
        result = await call
        self.assertTrue(result["isError"])
        self.assertTrue(result["text"].startswith(UNREACHABLE), result["text"])
        self.assertIn("The card explains the error and offers Try again", result["text"])
        failed, turn = await self.install_state(lambda item: item["state"] == "failed")
        self.assertEqual((failed["error"], failed["retry"], failed["undoable"], failed["change"]),
                         (UNREACHABLE, True, False, None))
        self.assertEqual([row for row in turn["changes"] if row["kind"] == "app"], [])
        # The answer ends (the agent said what went wrong); the card stays.
        await self.client.result("turn.stop")
        await self.client.finished()
        # Try again: the same app, already approved by name, without the agent.
        self.assertEqual(await self.client.result("app.retry", {"turn": turn["id"], "id": failed["id"]}),
                         {"ok": True})
        busy = await self.client.call("app.retry", {"turn": turn["id"], "id": failed["id"]})
        self.assertEqual(busy["error"]["message"], "It is still installing.")
        blocked = await self.client.call("turn.start", {"text": "Next question", "agent": "claude"})
        self.assertEqual(blocked["error"]["message"], "Wait for the app change to finish.")
        done, turn = await self.install_state(lambda item: item["state"] == "done" and item["undoable"])
        self.assertEqual((done["attempts"], done["error"], done["desktop"]), (2, "", AUDACITY))
        self.assertEqual(len([words for words in self.changed_flathub() if words[2] == "install"]), 2)
        installed = await self.client.call("app.retry", {"turn": turn["id"], "id": done["id"]})
        self.assertEqual(installed["error"]["message"], "It is already installed.")
        self.assertRegex(done["id"], r"^in-[0-9a-f]{12}$")
        unknown = await self.client.call("app.retry", {"turn": turn["id"], "id": "in-000000000000"})
        self.assertIn("no longer shown", unknown["error"]["message"])

    async def test_a_failure_trying_again_cannot_fix_offers_no_try_again(self):
        # Turned off between the review and the Install press (lifecycle's start()).
        await self.ask(QUESTION)
        call, card = await self.review()
        self.change(refuse="Proprietary apps are turned off on this computer.")
        await self.client.result("approval.respond", {"id": card["id"], "decision": "allow"})
        result = await call
        # cybex's own words, not its JSON.
        self.assertTrue(result["text"].startswith("Proprietary apps are turned off on this computer."), result)
        self.assertIn("The card explains the error.", result["text"])
        self.assertNotIn("Try again", result["text"])
        failed, turn = await self.install_state(lambda item: item["state"] == "failed")
        self.assertEqual((failed["error"], failed["retry"]),
                         ("Proprietary apps are turned off on this computer.", False))
        refused = await self.client.call("app.retry", {"turn": turn["id"], "id": failed["id"]})
        self.assertEqual(refused["error"]["message"], "Proprietary apps are turned off on this computer.")

    async def test_undo_removes_the_app_and_the_card_says_so(self):
        await self.ask(QUESTION)
        call, card = await self.review()
        await self.client.result("approval.respond", {"id": card["id"], "decision": "allow"})
        self.assertFalse((await call)["isError"])
        done, _ = await self.install_state(lambda item: item["state"] == "done" and item["undoable"])
        self.client.notifications.clear()
        undone = await self.client.result("change.undo", {"ids": [done["change"]]})
        self.assertEqual(undone, {"restored": [done["change"]], "skipped": []})
        # It said it was removing the app while it did.
        removing = [message["params"]["turn"]["installs"][0]["state"] for message in self.client.notifications
                    if message["method"] == "turn.updated" and message["params"]["turn"]
                    and message["params"]["turn"]["installs"]]
        self.assertIn("removing", removing)
        after, _ = await self.install_state(lambda item: item["state"] == "undone")
        self.assertEqual((after["undoable"], after["undoError"]), (False, ""))
        self.assertEqual(self.state()["installed"], [])
        self.assertEqual(self.changed_flathub()[-1][2], "remove")

    async def test_a_failed_undo_keeps_the_app_and_says_why(self):
        await self.ask(QUESTION)
        call, card = await self.review()
        await self.client.result("approval.respond", {"id": card["id"], "decision": "allow"})
        await call
        done, _ = await self.install_state(lambda item: item["state"] == "done" and item["undoable"])
        self.change(fail="The app couldn't be removed. Try again.")
        undone = await self.client.result("change.undo", {"ids": [done["change"]]})
        self.assertEqual(undone["skipped"][0]["reason"], "The app couldn't be removed. Try again.")
        kept, _ = await self.install_state(lambda item: item.get("undoError"))
        self.assertEqual((kept["state"], kept["undoable"], kept["undoError"]),
                         ("done", True, "The app couldn't be removed. Try again."))

    async def test_a_removal_always_asks_and_names_the_app_as_installed(self):
        self.change(installed=[{"id": AUDACITY, "name": "Audacity", "installation": "user", "desktop": True,
                                "icon": ""}])
        await self.ask(QUESTION)
        self.client.notifications.clear()
        # Under Always allow, and with the agent's own name for it.
        removing = asyncio.create_task(self.call("flatpak_remove", {"id": AUDACITY, "name": "Audio editor"}))
        card = (await self.client.turn(lambda turn: turn["approvals"]))["approvals"][0]
        self.assertFalse(card["remember"])
        self.assertEqual((card["title"], card["facts"][0]["value"]), ("Remove Audacity?", f"Audacity · {AUDACITY}"))
        self.assertEqual(self.changed_flathub(), [])
        await self.client.result("approval.respond", {"id": card["id"], "decision": "allow"})
        self.assertFalse((await removing)["isError"])
        self.assertEqual(self.state()["installed"], [])
        [change] = (await self.client.result("change.list"))["changes"]
        self.assertEqual((change["op"], change["app"]), ("removed", {"id": AUDACITY, "name": "Audacity"}))
        # Only an app this account has can be removed here.
        missing = await self.call("flatpak_remove", {"id": "org.kde.kdenlive"})
        self.assertEqual((missing["isError"], missing["text"]),
                         (True, "org.kde.kdenlive is not installed for this account, so it cannot be removed here."))
        # A question alongside looks nothing up.
        await self.ask(QUESTION)
        before = len(self.commands())
        refused = await self.call("flatpak_remove", {"id": AUDACITY}, lane="side")
        self.assertIn("may only look", refused["text"])
        self.assertEqual(len(self.commands()), before)

    async def test_only_what_flathub_vouches_for_reaches_a_card(self):
        await self.ask(QUESTION)
        cases = [
            ({"id": "org.example.Missing", "reason": REASON}, "Flathub doesn't have this app."),
            ({"id": "com.example.Unfree", "reason": REASON}, "Proprietary apps are turned off on this computer."),
            ({"id": "com.example.Elsewhere", "reason": REASON}, "Flathub doesn't offer this app for this computer."),
            ({"id": "audacity", "reason": REASON}, "That is not a Flathub app id. Use an id from software_search."),
            ({"id": AUDACITY, "reason": "   "}, "reason is required: one short sentence on what the app does for "
                                               "what the person asked."),
            ({"id": AUDACITY}, "reason is required."),
        ]
        for arguments, message in cases:
            with self.subTest(arguments=arguments):
                result = await self.call("flatpak_install", arguments)
                self.assertEqual((result["isError"], result["text"]), (True, message))
        self.change(enabled=False)
        self.assertEqual((await self.call("flatpak_install", {"id": AUDACITY, "reason": REASON}))["text"],
                         "Flathub is turned off on this computer.")
        self.change(enabled=True, available=False)
        self.assertIn("Flatpak is not installed",
                      (await self.call("flatpak_install", {"id": AUDACITY, "reason": REASON}))["text"])
        # Already here: nothing to approve, and the agent hears so.
        self.change(available=True, installed=[{"id": AUDACITY, "name": "Audacity", "installation": "system",
                                                "desktop": True, "icon": ""}])
        already = await self.call("flatpak_install", {"id": AUDACITY, "reason": REASON})
        self.assertFalse(already["isError"])
        self.assertEqual(json.loads(already["text"])["alreadyInstalled"], True)
        self.assertIn("for everyone on this computer", json.loads(already["text"])["note"])
        turn = await self.client.turn(lambda turn: True)
        self.assertEqual((turn["approvals"], turn["installs"]), ([], []))
        self.assertEqual(self.changed_flathub(), [])

    async def test_a_question_alongside_cannot_install_or_look_anything_up(self):
        await self.ask(QUESTION)
        await self.ask(QUESTION)
        refused = await self.call("flatpak_install", {"id": AUDACITY, "reason": REASON}, lane="side")
        self.assertTrue(refused["isError"])
        self.assertIn("may only look", refused["text"])
        self.assertEqual(self.commands(), [])
        self.assertTrue((await self.client.turn(lambda turn: turn["needsChange"], lane="side"))["lookOnly"])

    async def test_the_install_card_is_not_kept_across_a_restart(self):
        await self.ask(QUESTION)
        call, card = await self.review()
        await self.client.result("approval.respond", {"id": card["id"], "decision": "allow"})
        await call
        await self.install_state(lambda item: item["state"] == "done")
        await self.client.result("turn.stop")
        await self.client.finished()
        saved = json.loads((self.harness.state / "state.json").read_text())
        self.assertEqual(saved["turn"]["installs"], [])


class InstallToolTest(unittest.TestCase):
    def test_agent_budget_leaves_room_for_approval_and_a_full_worker_run(self):
        self.assertGreater(desktop.AGENT_TOOL_TIMEOUT, desktop.INSTALL_CALL_TIMEOUT)
        self.assertGreaterEqual(desktop.INSTALL_CALL_TIMEOUT, desktop_tools.FLATHUB_TIMEOUT + 900)

    def test_the_install_tool_needs_a_reason_and_says_it_always_asks(self):
        spec = desktop.TOOLS["flatpak_install"]
        self.assertEqual(spec["schema"]["required"], ["id", "reason"])
        self.assertIn("Always asks, whatever the tool permissions", spec["description"])
        self.assertIn("your reason", spec["description"])
        self.assertEqual(desktop.validate("flatpak_install", {"id": AUDACITY}), "reason is required.")
        self.assertEqual(desktop.validate("flatpak_install", {"id": AUDACITY, "reason": REASON}), "")

    def test_the_agent_is_told_to_suggest_apps_through_the_card(self):
        for instructions in (prompt.INSTRUCTIONS, prompt.ARCH_INSTRUCTIONS):
            flat = " ".join(instructions.split())
            self.assertIn("Installing or removing a Flathub app is the exception: the person always approves each one "
                          "by name on its card", flat)
            self.assertIn("propose the one that fits best with flatpak_install", flat)
            self.assertIn("Nothing installs until they press Install on the review card", flat)
            self.assertIn("flatpak_install and flatpak_remove, which always ask the person by name", flat)


class AskCybexNameTest(unittest.TestCase):
    """The floating character is retired: the assistant is Ask Cybex."""

    RETIRED = re.compile(r"\bW(?:h)?iz\b|\bcharacter\b", re.I)

    def test_the_agent_knows_it_as_the_cybex_assistant(self):
        self.assertEqual((NAME, PRODUCT), ("Cybex assistant", "Ask Cybex"))
        self.assertTrue(prompt.INSTRUCTIONS.startswith("You are the Cybex assistant, the assistant built into "
                                                       "Cybex OS. People ask you through\nAsk Cybex"))
        self.assertIn("say you are the Cybex assistant", prompt.INSTRUCTIONS)
        self.assertNotIn("floating", prompt.INSTRUCTIONS)
        self.assertIn("Settings opens at that\n  row and highlights it", prompt.INSTRUCTIONS)
        self.assertIn("highlights it", desktop.TOOLS["settings_show"]["description"])
        for tool in ("routine_list", "routine_create"):
            self.assertIn("the Cybex assistant", desktop.TOOLS[tool]["description"])

    def test_nothing_the_service_says_or_documents_names_him(self):
        texts = [prompt.INSTRUCTIONS, prompt.ARCH_INSTRUCTIONS, turn_module.INSTALL_DECLINED_MESSAGE]
        texts += [spec["description"] for spec in desktop.TOOLS.values()]
        for text in texts:
            self.assertEqual(self.RETIRED.findall(text), [], text[:80])
        sources = sorted((ROOT / "desktop/assistant/cybexos_assistant").glob("*.py"))
        self.assertGreater(len(sources), 5)
        for path in sources:
            # The shell tokenizer's and policy's own use of "character" is a letter of text.
            found = [word for word in self.RETIRED.findall(path.read_text()) if word.lower() != "character"]
            self.assertEqual(found, [], path.name)


if __name__ == "__main__":
    unittest.main()
