"""The socket, the conversation history and the questions in progress.

The service owns the agent processes so a Quickshell restart, including one
the assistant's own change caused, never ends a turn. Clients reconcile with
`hello`; nothing is replayed after a reconnect. Every question belongs to a
conversation in the history (history.py): `turn.start` names the one it
continues, or starts a new one.

Two questions can be in progress at once (docs/assistant.md). The main lane
runs the question that may change things. A question asked while it runs
goes to the side lane, where it may only look; if it needs a change it waits
in the queue ("Up next") and runs in the main lane once that is free. One
question waits at most. Routines (routines.py) run in the main lane, looking
only, when it is free.

Everything a turn changed is recorded in the change log (changes.py), so it
can be undone from the reply or from Settings later. The desktop tools
(desktop.py, served to the agents by mcp.py) arrive here as `desktop.call`;
the ones only the desktop can carry out go to the shell as `desktop.request`.

Activation never restarts this service (nix/modules/desktop.nix), so an update
the assistant applies cannot end the answer that reports it. When an update
changes the service's own unit, it restarts itself into the new one once it
has been idle for a while (`renewable`), and otherwise at the next login.
"""

from __future__ import annotations

import asyncio
import contextlib
import os
from pathlib import Path
import re
import secrets
import shutil
import signal
import socket
import time

from . import auth, history as history_module, mcp, policy, prompt, routines, speech, steps
from .changes import ChangeLog
from .troubleshooting import Notebook
from .claude import ClaudeAgent, media_type
from .codex import CodexAgent
from .conversations import ConversationsMixin
from .desktop_tools import DesktopToolsMixin
from .history import History
from .protocol import (
    BUSY, LOG, MAX_LINE, MAX_PROMPT, NOT_FOUND, PROTOCOL, UNAVAILABLE, RpcFault,
    default_state_dir, encode, error_frame, iter_lines, notification, now_ms, parse_json,
    result_frame, screenshot_dir, write_private,
)
from .transport import (
    Client, Lane, collect_attachments, has_screenshot, turn_context, unit_identity, validate_screenshot,
)
from .turn import FINAL, Turn

AGENTS = {"claude": ClaudeAgent, "codex": CodexAgent}
LABELS = {"claude": "Claude Code", "codex": "Codex"}
DISCOVERY_SECONDS = 30.0
STOP_WAIT = 8.0
MODEL = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._:/\[\]-]{0,79}$")
RESTARTED = "The assistant service restarted."
# turn.start's error when the agent is not signed in (the shell refreshes sign-in).
SIGN_IN = -32004
LANES = ("main", "side")
# Renewal after an update changed this service's unit: how often to look, how
# long nothing must have run first, and the exit status systemd answers with
# a start of the new unit (RestartForceExitStatus in nix/modules/desktop.nix).
UNIT = "/etc/systemd/user/cybexos-assistant.service"
UNIT_FALLBACKS = (UNIT, "/usr/lib/systemd/user/cybexos-assistant.service")
RENEW_TICK = 5.0
RENEW_QUIET = 120.0
RENEW_EXIT = 75

class Server(ConversationsMixin, DesktopToolsMixin):
    def __init__(self, socket_path, state_dir=None, home=None, env=None):
        self.env = dict(os.environ if env is None else env)
        self.home = Path(home or self.env.get("HOME") or Path.home())
        # Exactly the file the shell writes (Common/Settings.qml), which is
        # always under HOME, whatever XDG_CONFIG_HOME says.
        self.settings_path = self.home / ".config" / "cybexos" / "shell.json"
        self.socket_path = Path(socket_path)
        state = Path(state_dir or default_state_dir(self.home))
        self.state_path = state / "state.json"
        read_settings = lambda: policy.read_json(self.settings_path)  # noqa: E731
        self.notebook = Notebook(state / "troubleshooting.json", read_settings)
        self.history = History(state / "conversations", read_settings)
        self.changes = ChangeLog(state / "changes", read_settings, self.home, self.settings_path)
        self.routines = routines.Routines(state / "routines.json")
        self.status_path = self.env.get("CYBEXOS_ASSISTANT_STATUS") or "/var/lib/cybexos/status.json"
        self.release_path = self.env.get("CYBEXOS_ASSISTANT_RELEASE") or "/etc/cybexos/release.json"
        self.shots = screenshot_dir(self.env)
        self.instructions = prompt.build(release_path=self.release_path)
        self.clients = set()
        self.tasks = set()
        self.lanes = {name: Lane(name) for name in LANES}
        # "Always in this conversation" answers, per conversation.
        self.memories = {}
        # The question waiting for the main lane ("Up next"), or None.
        self.queue = None
        # Routines whose time came while the main lane was busy.
        self.waiting_routines = []
        self.desktop_pending = {}
        # App installs under way (desktop_tools._install), also after their
        # turn ended: Try again, or a stopped answer's install.
        self.installs_running = 0
        self.wallpapers = {}
        self.discovered = (0.0, {})
        self.authentication = {}
        self.auth_lock = asyncio.Lock()
        self.speaker = speech.Speaker(speech.default_socket(self.env), self.publish)
        self.listener = None
        self.scheduler = None
        self.closing = False
        # The unit this process runs, and when a question last started or ended.
        self.unit_path = self.env.get("CYBEXOS_ASSISTANT_UNIT") or next(
            (candidate for candidate in UNIT_FALLBACKS if Path(candidate).exists()), UNIT
        )
        self.unit = unit_identity(self.unit_path)
        self.quiet_since = time.monotonic()
        self.stopping = None
        self.renewing = False
        self.methods = {
            "hello": self.hello, "turn.start": self.turn_start, "turn.stop": self.turn_stop,
            "approval.respond": self.approval_respond, "turn.undo": self.turn_undo,
            "conversation.list": self.conversation_list, "conversation.open": self.conversation_open,
            "conversation.delete": self.conversation_delete, "conversation.restore": self.conversation_restore,
            "conversation.clear": self.conversation_clear, "conversation.handoff": self.conversation_handoff,
            "speech.say": self.speech_say, "speech.stop": self.speech_stop,
            "auth.status": self.auth_status, "auth.login": self.auth_login,
            "queue.remove": self.queue_remove, "queue.run": self.queue_run,
            "change.list": self.change_list, "change.undo": self.change_undo,
            "routine.list": self.routine_list, "routine.create": self.routine_create,
            "routine.update": self.routine_update, "routine.delete": self.routine_delete,
            "routine.run": self.routine_run,
            "desktop.call": self.desktop_call, "desktop.respond": self.desktop_respond,
            "app.retry": self.app_retry,
        }
        self._load()

    # ---- compatibility: the main lane ---------------------------------------

    @property
    def turn(self):
        return self.lanes["main"].turn

    @turn.setter
    def turn(self, value):
        self.lanes["main"].turn = value

    def busy(self, lane="main"):
        return self.lanes[lane].busy()

    # ---- agents ------------------------------------------------------------

    def agent_env(self):
        # The island follows the person's own sessions, not these
        # (desktop/quickshell/scripts/agent-hook.py).
        env = {**self.env, "CYBEXOS_BACKGROUND_AGENT": "1"}
        local = str(self.home / ".local" / "bin")
        if local not in env.get("PATH", "").split(os.pathsep):
            env["PATH"] = os.pathsep.join(filter(None, [env.get("PATH", ""), local]))
        return env

    def agents(self):
        stamp, found = self.discovered
        if time.monotonic() - stamp < DISCOVERY_SECONDS and found:
            return found
        found = {}
        search = self.agent_env()["PATH"]
        for name in AGENTS:
            override = self.env.get("CYBEXOS_ASSISTANT_" + name.upper())
            if override:
                found[name] = override if os.path.isfile(override) and os.access(override, os.X_OK) else None
            else:
                found[name] = shutil.which(name, path=search)
        self.discovered = (time.monotonic(), found)
        return found

    def preferred(self):
        config = Path(self.env.get("XDG_CONFIG_HOME") or self.home / ".config")
        try:
            value = (config / "cybexos" / "defaults" / "agent").read_text(encoding="utf-8").strip()
        except (OSError, UnicodeDecodeError):
            return None
        return value if value in AGENTS else None

    def resolve(self, requested, statuses=None):
        if requested in AGENTS:
            return requested
        found = self.agents()
        preferred = self.preferred()
        order = ([preferred] if preferred else []) + list(AGENTS)
        if statuses:
            for name in order:
                if statuses.get(name, {}).get('auth') == 'ready':
                    return name
        for name in order:
            if found.get(name):
                return name
        return preferred or "claude"

    def adapter(self, lane, name, executable):
        # The instructions name today's date and the installed release: the
        # service outlives both, so an agent started on another day or
        # before an update starts again with current ones (the session
        # resumes, as for another model).
        self.instructions = prompt.build(release_path=self.release_path)
        adapter = lane.adapters.get(name)
        if adapter is not None and (adapter.executable != executable or adapter.instructions != self.instructions):
            self._spawn(adapter.close())
            adapter = None
        if adapter is None:
            tools = None if self.env.get("CYBEXOS_ASSISTANT_NO_TOOLS") else mcp.command(self.socket_path, lane.name)
            adapter = AGENTS[name](executable, self.home, self.instructions, status_path=self.status_path,
                                   on_conversation=lambda agent, identifier: self._conversation_id(lane, agent, identifier),
                                   env=self.agent_env(), mcp=tools, look_only=lane.name == "side")
            lane.adapters[name] = adapter
        return adapter

    def _conversation_id(self, lane, agent, identifier):
        record = lane.active
        if record is None or record["agent"] != agent:
            return
        self.history.set_session(record, identifier or None)
        if lane.turn is not None:
            self._turn_event("updated", lane.turn)

    async def _close_adapters(self):
        for lane in self.lanes.values():
            adapters, lane.adapters = list(lane.adapters.values()), {}
            for adapter in adapters:
                await adapter.close()

    # ---- notifications -----------------------------------------------------

    def _spawn(self, coroutine):
        task = asyncio.create_task(coroutine)
        self.tasks.add(task)
        task.add_done_callback(self.tasks.discard)
        return task

    def publish(self, method, params):
        frame = encode(notification(method, params))
        for client in list(self.clients):
            client.send(frame)

    def resumable(self, turn):
        record = self.history.get(turn.conversation)
        return bool(record and record["session"] and record["agent"] == turn.agent)

    def summaries(self, query=""):
        live = [self.snapshot(lane.turn) for lane in self.lanes.values() if lane.turn is not None]
        return self.history.summaries(query, live)

    def publish_history(self):
        self.publish("conversations.updated", {"conversations": self.summaries()})

    def _exists(self, kind, identifier, op):
        if kind == "routine":
            present = self.routines.get(identifier) is not None
            return present if op == "created" else not present
        return True

    def snapshot(self, turn):
        if turn is None:
            return None
        return turn.snapshot(self.resumable(turn), changes=self.changes.summaries(self._exists, turn=turn.id))

    def _turn_event(self, kind, turn, text=None):
        lane = self.lanes.get(turn.lane)
        if lane is None or turn is not lane.turn:
            return
        if kind == "delta":
            self.publish("turn.delta", {"id": turn.id, "text": text, "lane": lane.name})
        else:
            self.publish("turn.updated", {"turn": self.snapshot(turn), "lane": lane.name})

    def queue_summary(self):
        if self.queue is None:
            return None
        return {key: self.queue[key] for key in ("id", "text", "conversation", "createdAt", "reason")}

    def publish_queue(self):
        self.publish("queue.updated", {"queue": self.queue_summary()})

    def publish_changes(self):
        self.publish("changes.updated", {"count": len(self.changes.entries)})
        for lane in self.lanes.values():
            if lane.turn is not None:
                self._turn_event("updated", lane.turn)

    def publish_routines(self):
        self.publish("routines.updated", {"routines": self.routines.summaries()})

    # ---- methods -----------------------------------------------------------

    async def hello(self, params):
        return {
            "protocol": PROTOCOL,
            "agents": await self.agent_status(),
            "turn": self.snapshot(self.lanes["main"].turn),
            "side": self.snapshot(self.lanes["side"].turn),
            "queue": self.queue_summary(),
            "conversations": self.summaries(),
            "routines": self.routines.summaries(),
            "speech": {"available": self.speaker.available},
        }

    async def agent_status(self, refresh=False):
        async with self.auth_lock:
            if refresh:
                self.discovered = (0.0, {})
            found = self.agents()

            async def inspect(name):
                executable = found.get(name)
                if not executable:
                    self.authentication.pop(name, None)
                    return name, {"available": False, "label": LABELS[name], "auth": "missing"}
                stamp, previous_executable, state, plan = self.authentication.get(
                    name, (0.0, None, "unknown", None))
                if refresh or previous_executable != executable or time.monotonic() - stamp >= DISCOVERY_SECONDS:
                    state, plan = await auth.status(name, executable, self.home, self.agent_env())
                    self.authentication[name] = (time.monotonic(), executable, state, plan)
                found_status = {"available": True, "label": LABELS[name], "auth": state}
                # Codex's Fast tier comes with a ChatGPT plan, not an API key;
                # unknown when Codex did not say how it is signed in.
                if name == "codex" and plan is not None:
                    found_status["fast"] = plan == "chatgpt"
                return name, found_status

            return dict(await asyncio.gather(*(inspect(name) for name in AGENTS)))

    async def auth_status(self, params):
        agents = await self.agent_status(refresh=True)
        self.publish("agents.updated", {"agents": agents})
        return {"agents": agents}

    async def auth_login(self, params):
        name = params.get('agent')
        if name not in AGENTS:
            raise RpcFault(-32602, 'Choose Claude Code or Codex to sign in.')
        if any(lane.busy() for lane in self.lanes.values()):
            raise RpcFault(BUSY, 'Wait for the current question before signing in.')
        self.discovered = (0.0, {})
        executable = self.agents().get(name)
        if not executable:
            raise RpcFault(UNAVAILABLE, f'{LABELS[name]} is not installed. Enable it in Software first.')
        for lane in self.lanes.values():
            adapter = lane.adapters.pop(name, None)
            if adapter is not None:
                await adapter.close()
        self.authentication.pop(name, None)
        # The shell runs the agent's own browser authentication in the
        # background, its output discarded. Credentials never pass through the
        # assistant, QML or the JSON-RPC connection.
        return {"argv": [executable, *auth.LOGIN_ARGS[name]], "cwd": str(self.home)}

    def screenshot(self, value):
        return validate_screenshot(self.shots, value)

    def attachments(self, value):
        return collect_attachments(self.shots, value, validate=self.screenshot)

    def _model(self, value):
        if value in (None, "", "default"):
            return None
        if not isinstance(value, str) or not MODEL.fullmatch(value):
            raise RpcFault(-32602, "Invalid model")
        return value

    @staticmethod
    def _effort(value):
        """An effort either agent knows; which one answers is settled later."""
        if value in (None, "", "default"):
            return None
        if not isinstance(value, str) or not any(value in agent.efforts for agent in AGENTS.values()):
            raise RpcFault(-32602, "Invalid effort")
        return value

    @staticmethod
    def _fast(value):
        """Codex's Fast tier: True, False, or None to leave Codex's own setting."""
        if value is not None and not isinstance(value, bool):
            raise RpcFault(-32602, "Invalid fast")
        return value

    def _codex_fast_allowed(self):
        """Fast is a ChatGPT plan's tier; with an API key it would bill more."""
        return self.authentication.get("codex", (0.0, None, "unknown", None))[3] != "other"

    async def turn_start(self, params):
        text = params.get("text")
        if not isinstance(text, str) or not text.strip():
            raise RpcFault(-32602, "Ask a question first.")
        text = text.strip()
        if len(text) > MAX_PROMPT:
            raise RpcFault(-32602, "That question is too long.")
        requested = params.get("agent") or "auto"
        if requested not in ("auto", *AGENTS):
            raise RpcFault(-32602, "Unknown agent")
        continued = params.get("conversation")
        if continued not in (None, "") and not isinstance(continued, str):
            raise RpcFault(-32602, "Invalid conversation")
        continued = continued or None
        if continued and self.history.get(continued) is None:
            raise RpcFault(NOT_FOUND, "That conversation is no longer in your history.")
        model = self._model(params.get("model"))
        effort = self._effort(params.get("effort"))
        fast = self._fast(params.get("fast"))
        context = turn_context(params.get("context"))
        shot = self.screenshot(params.get("screenshot"))
        notes, images = self.attachments(params.get("attachments"))
        screenshot = has_screenshot(shot, notes)
        if shot is not None:
            images.insert(0, shot)
        main, side = self.lanes["main"], self.lanes["side"]
        if main.changing_app() and main.turn.finished:
            raise RpcFault(BUSY, "Wait for the app change to finish.")

        def runs(lane):
            # One conversation runs in one lane at a time: its agent session
            # can only be continued by one process.
            return continued is not None and lane.busy() and lane.turn is not None \
                and lane.turn.conversation == continued

        if not main.busy() and not runs(side):
            lane = main
        elif side.busy() or runs(main):
            if self.queue is not None:
                raise RpcFault(BUSY, "The assistant is still working on the previous question.")
            self.queue = {"id": "q-" + secrets.token_hex(6), "text": text, "agent": requested, "model": model,
                          "effort": effort, "fast": fast, "conversation": continued, "context": context, "notes": notes,
                          "images": [str(path) for path in images], "screenshot": screenshot,
                          "createdAt": now_ms(), "reason": "busy"}
            self.publish_queue()
            return {"queued": self.queue_summary()}
        else:
            lane = side
        try:
            turn = await self._begin(lane, text, requested, continued, model, context, notes, images,
                                     effort=effort, fast=fast, screenshot=screenshot)
        except RpcFault as fault:
            # The shell keeps the draft of a question asked now; a queued one
            # or a routine is not kept, so only this answer says so.
            if fault.code == SIGN_IN:
                raise RpcFault(SIGN_IN, fault.message + " Your question has been kept.") from None
            raise
        return {"turn": self.snapshot(turn)}

    async def _begin(self, lane, text, requested, continued, model, context, notes, images, routine=None,
                     queued=False, effort=None, fast=None, screenshot=False):
        """Starts a question in `lane`. `screenshot` says whether a desktop
        screenshot is among `images`; the others are images the person attached."""
        statuses = await self.agent_status()
        # Auth probing yields to other clients; a second start may have won.
        if lane.busy():
            raise RpcFault(BUSY, "The assistant is still working on the previous question.")
        # A conversation continues with the agent it started with.
        record = self.history.get(continued) if continued else None
        if continued and record is None:
            raise RpcFault(NOT_FOUND, "That conversation is no longer in your history.")
        agent = record["agent"] if record else (routine.get("agent") if routine and routine.get("agent")
                                                else self.resolve(requested, statuses))
        if statuses[agent]['available'] and statuses[agent]['auth'] != 'ready':
            raise RpcFault(SIGN_IN, f'Sign in to {LABELS[agent]} before asking the assistant.')
        if record is None:
            record = self.history.create(agent, routine={"id": routine["id"], "title": routine["title"]}
                                         if routine else None)
        settings = policy.read_json(self.settings_path)
        approval_policy = "ask" if settings.get("assistantApprovalPolicy") == "ask" else "always"
        turn = Turn("t-" + secrets.token_hex(8), agent, text, self.home,
                    self.memories.setdefault(record["id"], set()), self._turn_event,
                    screenshot=bool(screenshot), approval_policy=approval_policy, conversation=record["id"],
                    lane=lane.name, look_only=lane.name == "side",
                    routine={"id": routine["id"], "title": routine["title"]} if routine else None, queued=queued)
        # What the question was asked with, so a side question that needs a
        # change runs again with all of it (_settle).
        turn.options = {"model": model, "effort": effort, "fast": fast, "context": dict(context or {}),
                        "notes": list(notes or [])}
        look_only = turn.look_only
        if not look_only:
            turn.snapshots.begin()
        plugins = policy.plugin_manifests(self.home)
        status = policy.read_json(self.status_path)
        lane.turn = turn
        lane.active = record
        self.quiet_since = time.monotonic()
        self.history.begin(record, turn)
        lane.task = asyncio.create_task(self._run(lane, turn, record, text, images, model, context, notes,
                                                  plugins, status, requested, effort, fast))
        if lane.name == "main":
            self.save()
        self._turn_event("updated", turn)
        self.publish_history()
        return turn

    async def _run(self, lane, turn, record, text, images, model, context, notes, plugins, status, requested,
                   effort=None, fast=None):
        try:
            executable = self.agents().get(turn.agent)
            if not executable:
                message = (f"{LABELS[turn.agent]} is not installed." if requested != "auto"
                           else "Neither Claude Code nor Codex is installed.")
                turn.finish("failed", error=message, kind="missing")
                return
            pictures = [(path.read_bytes(), media_type(path)) if turn.agent == "claude" else str(path)
                        for path in images]
            adapter = self.adapter(lane, turn.agent, executable)
            await adapter.use(record["session"])
            question = prompt.turn_text(text, context, turn.screenshot, notes, look_only=lane.name == "side",
                                        routine=(turn.routine or {}).get("title"), queued=turn.queued)
            # A conversation keeps its agent, so an effort only the other
            # one knows ("none" is Codex's) is left to the agent's default.
            if effort not in AGENTS[turn.agent].efforts:
                effort = None
            if turn.agent != "codex" or (fast and not self._codex_fast_allowed()):
                fast = None if turn.agent != "codex" else False
            outcome = await adapter.run(turn, question, pictures, model, effort=effort, fast=fast)
            turn.finish(outcome.get("status", "failed"), outcome.get("text"), outcome.get("error", ""),
                        outcome.get("kind", ""))
            if turn.error_kind == 'auth':
                self.authentication[turn.agent] = (time.monotonic(), executable, 'required', None)
                self.publish('agents.updated', {'agents': await self.agent_status()})
        except FileNotFoundError:
            turn.finish("failed", error=f"{LABELS[turn.agent]} is not installed.", kind="missing")
        except asyncio.CancelledError:
            if self.closing:
                turn.finish("failed", error=RESTARTED, kind="crashed")
            else:
                turn.finish("stopped")
            raise
        except Exception as error:
            LOG.exception("turn failed")
            turn.finish("failed", error=str(error) or "The assistant could not finish.", kind="crashed")
        finally:
            if not turn.finished:
                turn.finish("failed", error="The assistant could not finish.", kind="crashed")
            self._settle(lane, turn, record, plugins, status, images)

    def _settle(self, lane, turn, record, plugins, status, images=()):
        """What a finished turn left behind, and what runs next. Its images
        are deleted, unless the question waits to run again with them."""
        kept = False
        try:
            kept = self._settle_turn(lane, turn, record, plugins, status, images)
        finally:
            if not kept:
                for path in images:
                    with contextlib.suppress(OSError):
                        Path(path).unlink()
        if turn.routine:
            self._routine_finished(turn, record)
        if not self.closing:
            self._spawn(self._next())

    def _settle_turn(self, lane, turn, record, plugins, status, images):
        """Records the finished turn; True when it waits in the queue to run
        again in the main lane, which then owns its images."""
        self.quiet_since = time.monotonic()
        recorded = []
        if not turn.look_only:
            turn.snapshots.finish()
            recorded = self.changes.from_snapshots(turn, turn.snapshots)
            turn.plugins = policy.new_plugins(plugins, policy.plugin_manifests(self.home))
            turn.staged = policy.staged_transaction(status, policy.read_json(self.status_path))
            if turn.staged:
                recorded.append(self.changes.add(turn, "system", "system:" + turn.staged, transaction=turn.staged))
        if recorded or any(entry["turn"] == turn.id for entry in self.changes.entries):
            self.changes.save()
        if turn.routine:
            attention, rest = routines.split_attention(turn.text)
            turn.text = rest
            turn.attention = True if turn.status == "failed" else bool(attention)
        self.history.finish(record, turn)
        if lane.name == "main":
            self.save()
        self._turn_event("updated", turn)
        self.publish_history()
        if recorded:
            self.publish("changes.updated", {"count": len(self.changes.entries)})
        if lane.name == "side" and turn.needs_change and turn.status == "completed" and self.queue is None \
                and self.history.get(record["id"]) is not None:
            # Asked again as the person asked it: their model, effort and
            # speed, the context, attachments and screenshots.
            options = getattr(turn, "options", None) or {}
            self.queue = {"id": "q-" + secrets.token_hex(6), "text": turn.prompt, "agent": record["agent"],
                          "model": options.get("model"), "effort": options.get("effort"),
                          "fast": options.get("fast"), "conversation": record["id"],
                          "context": dict(options.get("context") or {}), "notes": list(options.get("notes") or []),
                          "images": [str(path) for path in images], "screenshot": turn.screenshot,
                          "createdAt": now_ms(), "reason": "change"}
            self.publish_queue()
            return True
        return False

    async def _next(self):
        """Starts what waits for the main lane: the queued question first, then routines."""
        await asyncio.sleep(0)
        main = self.lanes["main"]
        if main.busy() or self.closing:
            return
        if self.queue is not None:
            if self.lanes["side"].busy() and self.lanes["side"].turn.conversation == self.queue["conversation"]:
                return
            item, self.queue = self.queue, None
            self.publish_queue()
            continued = item["conversation"] if self.history.get(item["conversation"]) else None
            try:
                await self._begin(main, item["text"], item["agent"], continued, item["model"], item["context"],
                                  item["notes"], [Path(path) for path in item["images"]], queued=True,
                                  effort=item.get("effort"), fast=item.get("fast"),
                                  screenshot=bool(item.get("screenshot")))
            except RpcFault as fault:
                for path in item["images"]:
                    with contextlib.suppress(OSError):
                        os.unlink(path)
                self.publish("notice", {"text": fault.message})
            return
        while self.waiting_routines and not main.busy():
            routine = self.routines.get(self.waiting_routines.pop(0))
            if routine is not None and await self._start_routine(routine):
                return

    async def turn_stop(self, params):
        lane = self.lanes.get(params.get("lane") or "main")
        if lane is None:
            raise RpcFault(-32602, "Unknown lane")
        turn, task = lane.turn, lane.task
        if task is None or task.done():
            return {"stopped": False}
        turn.stopping = True
        turn.deny_all()
        adapter = lane.adapters.get(turn.agent)
        if adapter is not None:
            await adapter.interrupt()
        try:
            await asyncio.wait_for(asyncio.shield(task), STOP_WAIT)
        except TimeoutError:
            task.cancel()
            with contextlib.suppress(asyncio.CancelledError, Exception):
                await task
        return {"stopped": True}

    async def approval_respond(self, params):
        decision = params.get("decision")
        if decision not in ("allow", "always", "deny"):
            raise RpcFault(-32602, "Invalid decision")
        for lane in self.lanes.values():
            if lane.turn is not None and lane.turn.respond(params.get("id"), decision):
                return {"ok": True}
        raise RpcFault(NOT_FOUND, "That approval is no longer pending.")

    # ---- the queue ------------------------------------------------------------

    async def queue_remove(self, params):
        item, self.queue = self.queue, None
        if item is not None:
            for path in item["images"]:
                with contextlib.suppress(OSError):
                    os.unlink(path)
            self.publish_queue()
        return {"ok": item is not None}

    async def queue_run(self, params):
        """Stops the main question, so the waiting one starts now."""
        if self.queue is None:
            raise RpcFault(NOT_FOUND, "Nothing is waiting.")
        if self.lanes["main"].busy():
            await self.turn_stop({"lane": "main"})
        else:
            await self._next()
        return {"ok": True}

    # ---- renewal after an update -------------------------------------------------

    def outdated(self):
        """An update replaced this service's unit since it started."""
        current = unit_identity(self.unit_path)
        return self.unit is not None and current is not None and current != self.unit

    def renewable(self):
        """A restart now loses nothing the person is using: no question runs
        or waits, nothing is spoken, the last answer has had time to be read
        (the main lane's is kept across the restart, see save), and
        conversations are kept on disk rather than only for this session."""
        return (not any(lane.busy() for lane in self.lanes.values())
                and self.queue is None and not self.waiting_routines and not self.desktop_pending
                and not self.installs_running
                and not self.auth_lock.locked() and not self.speaker.speaking
                and history_module.retention(policy.read_json(self.settings_path)) != "session"
                and time.monotonic() - self.quiet_since >= RENEW_QUIET)

    async def _renew(self):
        while not self.closing:
            await asyncio.sleep(RENEW_TICK)
            try:
                if self.outdated() and self.renewable():
                    LOG.info("the assistant service was updated; restarting into it")
                    self.renewing = True
                    if self.stopping is not None:
                        self.stopping.set()
                    return
            except Exception:
                LOG.exception("renewal check failed")

    # ---- persistence -------------------------------------------------------

    def _load(self):
        self.history.load(("failed", RESTARTED, "crashed"))
        self.notebook.load()
        self.changes.load()
        self.routines.load()
        data = policy.read_json(self.state_path)
        stored = data.get("turn")
        if isinstance(stored, dict) and stored.get("agent") in AGENTS and isinstance(stored.get("id"), str):
            conversation = stored.get("conversation") if self.history.get(stored.get("conversation")) else None
            turn = Turn(stored["id"], stored["agent"], str(stored.get("prompt") or ""), self.home,
                        self.memories.setdefault(conversation, set()) if conversation else set(),
                        self._turn_event, screenshot=bool(stored.get("screenshot")), conversation=conversation)
            turn.text = str(stored.get("text") or "")
            turn.context_lost = stored.get("contextLost") is True
            # What it was asked with, for Try again: the conversation's own
            # record keeps fast's "Codex's setting" apart from off.
            entry = next((entry for entry in (self.history.get(conversation) or {}).get("turns", [])
                          if entry["id"] == turn.id), None)
            turn.options = history_module.asked_with(entry if entry is not None else stored) \
                | {"context": {}, "notes": []}
            turn.started_at = history_module.stored_time(stored.get("startedAt"))
            if stored.get("status") in FINAL:
                turn.status = stored["status"]
                turn.error = str(stored.get("error") or "")
                turn.error_kind = str(stored.get("errorKind") or "")
                turn.finished_at = history_module.stored_time(stored.get("finishedAt"))
            else:
                turn.status, turn.error, turn.error_kind, turn.finished_at = "failed", RESTARTED, "crashed", now_ms()
            turn.step, turn.step_kind = "", ""
            plugins = stored.get("plugins")
            turn.plugins = [entry for entry in plugins if isinstance(entry, dict)
                            and isinstance(entry.get("id"), str) and policy.PLUGIN_ID.fullmatch(entry["id"])] \
                if isinstance(plugins, list) else []
            turn.staged = stored.get("staged") if isinstance(stored.get("staged"), str) else ""
            stored_steps = stored.get("steps")
            turn.steps = [step for step in stored_steps if isinstance(step, dict)
                          and isinstance(step.get("label"), str)][:steps.MAX_STEPS] \
                if isinstance(stored_steps, list) else []
            self.turn = turn

    def save(self):
        """The last answer, for the box after a restart. It is kept only while
        its conversation is, and only when conversations are saved."""
        turn = self.snapshot(self.lanes["main"].turn)
        if turn is not None:
            turn["approvals"] = []
            turn["changes"] = []
            # An install's card follows a running Flathub change, which a
            # restart no longer sees; the change log keeps its Undo.
            turn["installs"] = []
            if self.history.mode == "session" or self.history.get(turn["conversation"]) is None:
                turn = None
        document = {"version": 2, "turn": turn}
        try:
            write_private(self.state_path, encode(document), ".state-")
        except OSError as error:
            LOG.warning("could not save assistant state: %s", error)

    # ---- socket ------------------------------------------------------------

    async def _connection(self, reader, writer):
        client = Client(writer)
        self.clients.add(client)
        try:
            async for line in iter_lines(reader, MAX_LINE):
                message = parse_json(line)
                if message is None:
                    client.send(encode(error_frame(None, -32700, "Parse error")))
                    continue
                self._spawn(self._request(client, message))
        except (ConnectionError, OSError):
            pass
        finally:
            self.clients.discard(client)
            client.close()

    async def _request(self, client, message):
        identifier = message.get("id")
        method = message.get("method")
        params = message.get("params") if message.get("params") is not None else {}
        try:
            if not isinstance(method, str) or not isinstance(params, dict):
                raise RpcFault(-32600, "Invalid request")
            handler = self.methods.get(method)
            if handler is None:
                raise RpcFault(-32601, f"Unknown method {method}")
            if method == "hello" and isinstance(params.get("client"), str):
                client.kind = params["client"][:40]
            result = await handler(params)
        except RpcFault as fault:
            if identifier is not None:
                client.send(encode(error_frame(identifier, fault.code, fault.message)))
        except Exception:
            LOG.exception("%s failed", method)
            if identifier is not None:
                client.send(encode(error_frame(identifier, -32603, "Internal error")))
        else:
            if identifier is not None:
                client.send(encode(result_frame(identifier, result)))

    def _prepare(self):
        for directory in (self.socket_path.parent, self.shots):
            directory.mkdir(parents=True, exist_ok=True, mode=0o700)
            with contextlib.suppress(OSError):
                os.chmod(directory, 0o700)
        # A screenshot belongs to one question; none survives the service.
        for leftover in self.shots.iterdir():
            if leftover.is_file() or leftover.is_symlink():
                with contextlib.suppress(OSError):
                    leftover.unlink()
        if self.socket_path.exists() or self.socket_path.is_symlink():
            probe = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            try:
                probe.settimeout(1)
                probe.connect(str(self.socket_path))
            except OSError:
                self.socket_path.unlink()
            else:
                raise SystemExit(f"cybexos-assistant: already running at {self.socket_path}")
            finally:
                probe.close()

    async def start(self):
        self._prepare()
        self.listener = await asyncio.start_unix_server(self._connection, path=str(self.socket_path))
        os.chmod(self.socket_path, 0o600)
        self.scheduler = asyncio.create_task(self._schedule())

    async def shutdown(self):
        self.closing = True
        if self.scheduler is not None:
            self.scheduler.cancel()
        if self.listener is not None:
            self.listener.close()
        for client in list(self.clients):
            client.close()
        await self.speaker.stop()
        for lane in self.lanes.values():
            if lane.task is not None and not lane.task.done():
                lane.task.cancel()
                with contextlib.suppress(asyncio.CancelledError, Exception):
                    await lane.task
        await self._close_adapters()
        self.save()
        with contextlib.suppress(OSError):
            self.socket_path.unlink()
        for task in list(self.tasks):
            task.cancel()

    async def serve(self):
        """Runs until stopped; RENEW_EXIT asks systemd to start the updated unit."""
        await self.start()
        self.stopping = asyncio.Event()
        loop = asyncio.get_running_loop()
        for number in (signal.SIGTERM, signal.SIGINT):
            loop.add_signal_handler(number, self.stopping.set)
        renewal = self._spawn(self._renew()) if self.unit is not None else None
        LOG.info("listening on %s", self.socket_path)
        await self.stopping.wait()
        if renewal is not None:
            renewal.cancel()
        await self.shutdown()
        return RENEW_EXIT if self.renewing else 0
