"""One question and its answer: streamed text, steps and approval cards."""

from __future__ import annotations

import asyncio
import re

from . import policy, steps
from .protocol import now_ms


FINAL = ("completed", "stopped", "failed")
STOPPED_MESSAGE = "The person stopped this request."
DECLINED_MESSAGE = ("The person declined this action. Do not retry it; explain what you wanted "
                    "to do so they can decide.")
INSTALL_DECLINED_MESSAGE = ("The person chose not to install {name} now (Not now on its review card). Do "
                            "not install or propose it again unless they ask; say in one sentence that "
                            "nothing was installed.")
LOOK_ONLY_MESSAGE = ("This question may only look, because another one is still running. Say in one "
                     "sentence what you would change and stop; Cybex OS asks it again, with changes "
                     "allowed, when the other one is done.")
ROUTINE_MESSAGE = ("A routine only looks. Do not change anything; describe the fix so the person can "
                   "ask for it.")
AUTH_PATTERN = re.compile(r"\b(?:log ?in|/login|logged in|authenticat\w*|api key|401|oauth|unauthori[sz]ed|sign in)\b", re.I)


def classify(error):
    return "auth" if error and AUTH_PATTERN.search(str(error)) else ""


def looks(decision):
    """Whether an allowed action only reads: no file it may write, and not a
    staged system change (whose step waits for the administrator)."""
    return decision.action == "allow" and not decision.paths and not decision.step and not decision.changes


def installs_shown(installs, changes):
    """The turn's installs as the shell shows them: an install whose change
    was undone since reads "undone", and `undoable` follows its change row
    (changes.py), so Undo is offered only while Undo can work."""
    rows = {row.get("id"): row for row in changes or []}
    shown = []
    for install in installs:
        item = dict(install, app=dict(install.get("app") or {}))
        row = rows.get(install.get("change"))
        item["undoable"] = bool(row and row.get("undoable")) and install.get("state") == "done"
        if row is not None and row.get("status") == "undone" and install.get("state") == "done":
            item["state"] = "undone"
        shown.append(item)
    return shown


class Turn:
    def __init__(self, identifier, agent, prompt, home, memory, publish, screenshot=False,
                 approval_policy="always", conversation=None, lane="main", look_only=False, routine=None,
                 queued=False):
        self.id = identifier
        self.agent = agent
        # The history entry this question belongs to (history.py).
        self.conversation = conversation
        self.prompt = prompt
        self.status = "running"
        self.step = "Thinking"
        # What kind of work the step is (steps.KINDS), for the shell to show.
        self.step_kind = steps.THINK
        # A tool request was refused by the ownership rules (policy.deny).
        self.refused = False
        self.text = ""
        self.error = ""
        self.error_kind = ""
        self.started_at = now_ms()
        self.finished_at = 0
        self.plugins = []
        self.staged = ""
        self.screenshot = screenshot
        self.snapshots = policy.Snapshots(home)
        # Conversation-wide "always" answers, shared with the next turns.
        self.memory = memory
        self.approval_policy = approval_policy
        self.stopping = False
        # "main", or "side": a question asked while the main one runs, which
        # may only look (look_only). A routine's run looks only too.
        self.lane = lane
        self.look_only = look_only or bool(routine)
        self.routine = routine
        self.queued = queued
        # The agent could not continue the conversation's session and
        # started a new one: it no longer knows the earlier questions,
        # though the person still sees them (claude.py, codex.py).
        self.context_lost = False
        # What the question was asked with (server._begin), for asking it again.
        self.options = {}
        # A look-only question that wanted to change something: it runs
        # again in the main lane afterwards (server.py).
        self.needs_change = False
        # A routine's verdict: whether its findings need the person.
        self.attention = None
        # "What the assistant did": one entry per tool (steps.py).
        self.steps = []
        # Apps the person approved on a review card, with how each install
        # went (desktop_tools.py): the card that follows Review.
        self.installs = []
        self.suggested_setting = ""
        # Routines this question created, for the reply's card.
        self.routines = []
        self._publish = publish
        self._approvals = {}
        self._counter = 0

    @property
    def finished(self):
        return self.status in FINAL

    def snapshot(self, resumable=False, changes=None):
        changes = list(changes or [])
        return {
            "id": self.id, "agent": self.agent, "prompt": self.prompt, "status": self.status,
            "step": self.step, "stepKind": self.step_kind, "refused": self.refused, "text": self.text, "error": self.error, "errorKind": self.error_kind,
            "approvals": [entry["card"] for entry in self._approvals.values()],
            "startedAt": self.started_at, "finishedAt": self.finished_at,
            # The files and preferences Undo would restore (what `changes` can undo now).
            "undo": sorted({row.get("path") or "~/.config/cybexos/shell.json" for row in changes
                            if row.get("undoable") and row.get("kind") in ("setting", "file", "plugin")}),
            "changes": changes, "steps": list(self.steps), "routines": list(self.routines),
            "suggestedSetting": self.suggested_setting,
            "installs": installs_shown(self.installs, changes),
            "plugins": list(self.plugins), "staged": self.staged, "screenshot": self.screenshot,
            "resumable": resumable, "conversation": self.conversation, "lane": self.lane,
            "lookOnly": self.look_only, "needsChange": self.needs_change,
            "routine": self.routine, "attention": self.attention, "queued": self.queued,
            "contextLost": self.context_lost,
            # What it was asked with, so Try again can ask the same way.
            "model": self.options.get("model"), "effort": self.options.get("effort"),
            # Fast: True, False, or None for Codex's own setting.
            "fast": self.options.get("fast") if isinstance(self.options.get("fast"), bool) else None,
        }

    def add_step(self, entry):
        """Records one tool use for the step list; a repeat of the last is skipped."""
        if not entry or self.finished or len(self.steps) >= steps.MAX_STEPS:
            return
        if self.steps and self.steps[-1] == entry:
            return
        self.steps.append(entry)

    def updated(self):
        self._publish("updated", self)

    def lose_context(self):
        """The agent started over in a new session (see context_lost)."""
        if not self.context_lost:
            self.context_lost = True
            self.updated()

    def delta(self, text):
        if text and not self.finished:
            self.text += text
            self._publish("delta", self, text)

    def reset_text(self):
        if self.text and not self.finished:
            self.text = ""
            self.updated()

    def set_step(self, step, kind=None):
        """The pill's line and its kind; without a kind the current one stays."""
        kind = self.step_kind if kind is None else kind
        if step and (step, kind) != (self.step, self.step_kind) and not self.finished \
                and self.status != "waiting":
            self.step, self.step_kind = step, kind
            self.updated()

    def finish(self, status, text=None, error="", kind=""):
        self.status = status
        if text is not None:
            self.text = text
        self.error = error or ""
        self.error_kind = kind or (classify(error) if status == "failed" else "")
        self.step = ""
        self.step_kind = ""
        self.finished_at = now_ms()
        self.deny_all()

    # ---- approvals ---------------------------------------------------------

    async def authorize(self, decision, cancel_key=None):
        """("allow" | "always" | "deny" | "cancelled", message for a denial)."""
        if decision.action == "deny":
            # Only the ownership rules deny outright; the person's own Deny
            # on a card is not a refusal.
            if not self.refused and not self.finished:
                self.refused = True
                self.updated()
            return "deny", decision.message
        if self.stopping or self.finished:
            return "deny", STOPPED_MESSAGE
        if self.look_only and not looks(decision):
            if not self.needs_change:
                self.needs_change = True
                self.updated()
            return "deny", ROUTINE_MESSAGE if self.routine else LOOK_ONLY_MESSAGE
        if decision.action == "ask" and (self.approval_policy == "ask" or decision.always) \
                and not (decision.key and decision.key in self.memory):
            answer = await self.ask(decision.card, cancel_key)
            if answer == "cancelled":
                return "cancelled", ""
            if answer not in ("allow", "always"):
                return "deny", STOPPED_MESSAGE if self.stopping else DECLINED_MESSAGE
            if answer == "always" and decision.key:
                self.memory.add(decision.key)
            result = answer
        else:
            result = "allow"
        for path in decision.paths:
            self.snapshots.take(path)
        if decision.step:
            self.set_step(decision.step, decision.step_kind or None)
        return result, ""

    async def ask(self, card, cancel_key=None):
        self._counter += 1
        identifier = f"a-{self._counter}"
        future = asyncio.get_running_loop().create_future()
        self._approvals[identifier] = {"card": dict(card, id=identifier), "future": future, "cancel": cancel_key}
        previous = self.step
        self.status = "waiting"
        self.step = "Waiting for your review" if card.get("kind") == "apply" else "Waiting for your approval"
        self.updated()
        try:
            return await future
        finally:
            self._approvals.pop(identifier, None)
            if not self._approvals and self.status == "waiting":
                self.status = "running"
                self.step = previous or "Working"
            if not self.finished:
                self.updated()

    # Answers leave the card list at once, so the snapshot published for the
    # change never still shows the card that was just answered.
    def _resolve(self, identifier, answer):
        entry = self._approvals.pop(identifier, None)
        if entry is None or entry["future"].done():
            return False
        entry["future"].set_result(answer)
        return True

    def respond(self, identifier, decision):
        return self._resolve(identifier, decision)

    def cancel(self, cancel_key):
        for identifier, entry in list(self._approvals.items()):
            if entry["cancel"] is not None and entry["cancel"] == cancel_key:
                self._resolve(identifier, "cancelled")

    def deny_all(self):
        for identifier in list(self._approvals):
            self._resolve(identifier, "deny")
