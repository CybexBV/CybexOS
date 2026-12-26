"""Desktop tool execution, shell RPC forwarding, Flathub and Wallhaven helpers.

An app install the agent proposes (flatpak_install) always waits for the
person, whatever the tool permissions: a review card names the app with
Flathub's own details, their question and the agent's reason, and only its
Install button installs it. The install then runs through Software's own
Flathub worker (`cybex software flathub`), and the turn's `installs` carry
how it goes, for the card that follows: installing, failed (with Try again
when that can help) or done (with Open and Undo).
"""

from __future__ import annotations

import asyncio
import contextlib
import json
import re
import secrets
import shutil
import time
import urllib.parse
import urllib.request

from . import desktop, policy, prompt, steps, troubleshooting
from .protocol import BUSY, LOG, NOT_FOUND, UNAVAILABLE, RpcFault, encode, notification, now_ms
from .turn import DECLINED_MESSAGE, INSTALL_DECLINED_MESSAGE

SHELL_TIMEOUT = 30.0
# Downloading a wallpaper takes longer than flipping a setting.
SHELL_SLOW_TIMEOUT = 180.0
FLATHUB_TIMEOUT = 900.0
# How often a running Flathub change is looked at.
FLATHUB_POLL = 2.0
WALLHAVEN = "https://wallhaven.cc/api/v1"
# Failures Try again cannot fix: lifecycle/cybexos/flathub.py's own words,
# and this module's for a change that outlasted FLATHUB_TIMEOUT.
LASTING = ("Flathub is turned off on this computer.", "Proprietary apps are turned off on this computer.",
           "Flathub doesn't offer this app for this computer.", "Invalid Flathub app ID.",
           "Use native 1Password", "The install is still running")
# What the review card keeps from Flathub's answer (`cybex software flathub app ID`).
APP_FACTS = ("id", "name", "summary", "developer", "license", "free", "verified", "icon", "version",
             "downloadBytes", "installedBytes", "permissions", "eol")
MAX_INSTALLS = 8


class DesktopError(Exception):
    pass


class DesktopToolsMixin:
    """Desktop tool dispatch for agent MCP calls."""

    async def desktop_call(self, params):
        """A desktop tool the agent called through mcp.py: {isError, text}."""
        name = desktop.tool_name(params.get("tool"))
        arguments = params.get("arguments") if isinstance(params.get("arguments"), dict) else {}
        lane = self.lanes.get(params.get("lane") or "main")
        if lane is None or not lane.busy() or lane.turn is None:
            return {"isError": True, "text": "No question is in progress, so the desktop tools are not available."}
        turn = lane.turn
        problem = desktop.validate(name, arguments)
        if problem:
            return {"isError": True, "text": problem}
        spec = desktop.TOOLS[name]
        if name == "flatpak_install":
            return await self._install_call(turn, spec, arguments)
        try:
            decision = await self._desktop_decision(name, spec, arguments, turn)
        except DesktopError as error:
            return {"isError": True, "text": str(error)}
        answer, note = await turn.authorize(decision)
        if answer not in ("allow", "always"):
            return {"isError": True, "text": note or "The person declined this."}
        turn.add_step(steps.entry(spec["label"], desktop.detail(name, arguments), tool=True))
        turn.set_step(desktop.PRESENT.get(name, "Working"), steps.desktop_kind(name))
        try:
            result = await self._desktop(name, arguments, turn)
        except DesktopError as error:
            return {"isError": True, "text": str(error)}
        except Exception as error:
            LOG.exception("desktop tool %s failed", name)
            if name == "troubleshoot":
                return {"isError": True, "text": "The system check could not run."}
            return {"isError": True, "text": str(error) or "The tool failed."}
        text = result if isinstance(result, str) else json.dumps(result, ensure_ascii=False)
        return {"isError": False, "text": text[:60000]}

    async def _desktop_decision(self, name, spec, arguments, turn=None):
        kind = spec["kind"]
        if name == "troubleshoot":
            topic, repair = arguments["topic"], arguments.get("repair")
            if topic not in troubleshooting.TOPICS or (repair is not None and repair not in troubleshooting.TOPICS[topic]):
                raise DesktopError("Unknown symptom or trial for this symptom.")
            return policy.Decision("ask", card=troubleshooting.card(topic, repair), always=True, changes=True)
        if kind == desktop.LOOK:
            return policy.allow()
        if name in ("desktop_save", "desktop_restore"):
            label = arguments["name"]
            if not 1 <= len(label) <= 64 or not label.isprintable() or label != label.strip():
                raise DesktopError("Use a desktop name of 1 to 64 printable characters without outer spaces.")
            save = name == "desktop_save"
            card = {"kind": "other", "glyph": "save", "remember": False,
                    "title": "Save this desktop?" if save else "Open this saved desktop?",
                    "detail": ("Save app names, layouts and terminal folders on this computer." if save else
                               "This can move open windows, change layouts and open apps. No windows will close."),
                    "facts": [{"label": "Desktop", "value": label}]}
            return policy.Decision("ask", card=card, always=True, changes=True)
        if kind == desktop.INSTALL:
            # A removal; an install has its own review (_install_call). It
            # always asks too, naming the app as this account has it.
            if turn is not None and turn.look_only:
                return policy.Decision("ask", always=True, changes=True)
            app = arguments.get("id", "")
            row = await self._installed_here(app)
            if row is None:
                raise DesktopError(f"{app} is not installed for this account, so it cannot be removed here.")
            label = row.get("name") or app
            # The change log keeps the app's own name, not the agent's.
            arguments["name"] = label
            card = {"kind": "other", "title": f"Remove {label}?", "detail": "",
                    "facts": [{"label": "App", "value": f"{label} · {app}" if label != app else app},
                              {"label": "From", "value": "Flathub"},
                              {"label": "For", "value": "Your account only"}],
                    "glyph": "delete", "remember": False}
            return policy.Decision("ask", card=card, always=True, changes=True)
        if spec.get("always_ask"):
            window = {}
            with contextlib.suppress(DesktopError, TimeoutError):
                window = await self._ask_shell("window_info", {"address": arguments.get("address", "")}, 5)
            title = window.get("title") if isinstance(window, dict) else ""
            card = {"kind": "other", "title": "Close this window?",
                    "detail": "The app may have unsaved work.",
                    "facts": [{"label": "Window", "value": title or arguments.get("address", "")}]
                    + ([{"label": "App", "value": window["app"]}] if isinstance(window, dict) and window.get("app") else []),
                    "glyph": "close"}
            return policy.Decision("ask", card=card, always=True, changes=True)
        return policy.Decision("allow", changes=True)

    async def _desktop(self, name, arguments, turn):
        spec = desktop.TOOLS[name]
        if spec["where"] == "shell":
            if name == "wallpaper_set" and arguments.get("wallhaven"):
                arguments = dict(arguments, record=await self._wallpaper_record(arguments["wallhaven"]))
            timeout = SHELL_SLOW_TIMEOUT if name == "wallpaper_set" else SHELL_TIMEOUT
            result = await self._ask_shell(name, arguments, timeout)
            if name == "settings_suggest" and isinstance(result, dict):
                turn.suggested_setting = result.get("row", "")
            return result
        if name == "wallpaper_search":
            return await asyncio.to_thread(self._wallhaven_search, arguments["query"])
        if name == "software_search":
            found = await self._cybex(["software", "flathub", "search", arguments["query"]], 60)
            rows = found.get("results") if isinstance(found, dict) else []
            return {"results": [{key: row.get(key) for key in ("id", "name", "summary", "developer")
                                 if key in row} for row in (rows or [])[:12] if isinstance(row, dict)]}
        if name == "flatpak_remove":
            app = arguments["id"]
            label = arguments.get("name") or app
            await self._flathub("remove", app, label)
            entry = self.changes.add(turn, "app", "app:" + app, app={"id": app, "name": label}, op="removed")
            self.changes.save()
            self.publish_changes()
            return {"done": True, "change": entry["id"]}
        if name in ("desktop_sessions", "desktop_save", "desktop_restore"):
            args = ["list"] if name == "desktop_sessions" else [name.removeprefix("desktop_"), "--", arguments["name"]]
            reply = await self._json_helper("cybexos-sessions", args, 40)
            if not isinstance(reply, dict) or reply.get("ok") is not True:
                reason = reply.get("error") if isinstance(reply, dict) else None
                raise DesktopError(reason or "Saved desktops are unavailable.")
            if name == "desktop_sessions":
                return {"sessions": [{key: row[key] for key in ("name", "windows", "workspaces")}
                                     for row in reply["sessions"]]}
            return {key: reply[key] for key in ("message", "skipped", "placed", "launched", "reused") if key in reply}
        if name == "troubleshoot":
            topic = arguments["topic"]
            readings = await asyncio.to_thread(troubleshooting.heat_check) if topic == "heat" else {}
            try:
                report = await self._cybex(["doctor", "--json"], 30)
                current = troubleshooting.snapshot(topic, report, policy.read_json(self.settings_path),
                                                   policy.read_json(self.status_path), readings)
            except (DesktopError, KeyError, TypeError, AttributeError, ValueError):
                # Doctor's stderr and malformed output must never reach the provider.
                raise DesktopError("The system check could not run.") from None
            if turn.stopping or turn.finished or not current:
                raise DesktopError("The check did not finish.")
            return self.notebook.compare(topic, current, arguments.get("repair"), self.changes.entries)
        if name == "doctor_run":
            return await self._cybex(["doctor", "--json"], 180)
        if name == "routine_list":
            return {"routines": self.routines.summaries()}
        if name == "routine_create":
            routine, error = self.routines.create(arguments["question"], arguments["schedule"],
                                                  arguments.get("title"), arguments.get("notify"), turn.agent,
                                                  version=prompt.release(self.release_path))
            if error:
                raise DesktopError(error)
            turn.routines.append({"id": routine["id"], "title": routine["title"],
                                  "schedule": routine["schedule"], "notify": routine["notify"]})
            self.changes.add(turn, "routine", "routine:" + routine["id"], op="created",
                             routine={"id": routine["id"], "title": routine["title"]})
            self.changes.save()
            self.publish_routines()
            self.publish_changes()
            return {"routine": routine}
        if name == "routine_delete":
            routine = self.routines.delete(arguments["id"])
            if routine is None:
                raise DesktopError("That routine no longer exists.")
            self.changes.add(turn, "routine", "routine:" + routine["id"], op="deleted",
                             routine={"id": routine["id"], "title": routine["title"], "data": routine})
            self.changes.save()
            self.publish_routines()
            self.publish_changes()
            return {"deleted": routine["id"]}
        raise DesktopError(f"{name} is not available.")

    async def _ask_shell(self, tool, arguments, timeout):
        shells = [client for client in self.clients if client.kind == "quickshell" and not client.closed]
        if not shells:
            raise DesktopError("The desktop shell is not running, so this cannot be done now.")
        identifier = "d-" + secrets.token_hex(8)
        future = asyncio.get_running_loop().create_future()
        self.desktop_pending[identifier] = future
        frame = encode(notification("desktop.request", {"id": identifier, "tool": tool, "arguments": arguments}))
        for client in shells:
            client.send(frame)
        try:
            answer = await asyncio.wait_for(future, timeout)
        except TimeoutError:
            raise DesktopError("The desktop did not answer in time.") from None
        finally:
            self.desktop_pending.pop(identifier, None)
        if not answer.get("ok"):
            raise DesktopError(str(answer.get("error") or "The desktop could not do that."))
        return answer.get("result")

    async def desktop_respond(self, params):
        future = self.desktop_pending.get(params.get("id"))
        if future is None or future.done():
            return {"ok": False}
        future.set_result({"ok": bool(params.get("ok")), "result": params.get("result"),
                           "error": params.get("error")})
        return {"ok": True}

    async def _cybex(self, args, timeout):
        """`cybex …` with JSON output, run as the person."""
        return await self._json_helper("cybex", args, timeout)

    async def _json_helper(self, command, args, timeout):
        executable = shutil.which(command, path=self.agent_env()["PATH"]) or command
        try:
            process = await asyncio.create_subprocess_exec(
                executable, *args, cwd=str(self.home), env=self.agent_env(), stdin=asyncio.subprocess.DEVNULL,
                stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE)
        except OSError as error:
            raise DesktopError(f"{command} could not run: {error}") from None
        try:
            output, errors = await asyncio.wait_for(process.communicate(), timeout)
        except TimeoutError:
            with contextlib.suppress(ProcessLookupError):
                process.kill()
            await process.wait()
            raise DesktopError(f"{command} took too long.") from None
        text = output.decode("utf-8", "replace")
        try:
            value = json.loads(text)
        except json.JSONDecodeError:
            value = None
        if process.returncode != 0 and value is None:
            message = errors.decode("utf-8", "replace").strip()
            # cybex's JSON commands say why on stderr as {"error": "…"}
            # (lifecycle/cybexos/cli.py's entry): its own plain words.
            with contextlib.suppress(json.JSONDecodeError):
                said = json.loads(message)
                if isinstance(said, dict) and isinstance(said.get("error"), str) and said["error"].strip():
                    message = said["error"].strip()
            raise DesktopError((message or text.strip() or f"{command} failed with status {process.returncode}.")[:800])
        return value if value is not None else text[:30000]

    async def _flathub(self, action, app, label, progress=None):
        """One change through Software's Flathub worker, waited for. PROGRESS
        hears its task's state ("queued", "running") as it changes."""
        if not re.fullmatch(r"[A-Za-z0-9_.-]{3,255}", app or ""):
            raise DesktopError("That is not a Flathub app id.")
        started = await self._cybex(["software", "flathub", action, "--names", json.dumps({app: label}), app], 60)
        task = started.get("task") if isinstance(started, dict) else None
        if not task:
            raise DesktopError(f"The {action} could not start.")
        deadline = time.monotonic() + FLATHUB_TIMEOUT
        while time.monotonic() < deadline:
            await asyncio.sleep(FLATHUB_POLL)
            status = await self._cybex(["software", "flathub", "status"], 30)
            current = status.get("task") if isinstance(status, dict) else None
            if isinstance(current, dict) and current.get("id") == task:
                if current.get("state") == "done":
                    return
                if current.get("state") == "failed":
                    raise DesktopError(current.get("error") or f"The {action} failed.")
                if progress is not None and current.get("state") in ("queued", "running"):
                    progress(current["state"])
        raise DesktopError(f"The {action} is still running; Software shows how it ends.")

    # ---- app installs: review, install, try again ---------------------------

    async def _install_call(self, turn, spec, arguments):
        """flatpak_install: the person reviews the app by name, then it installs."""
        if turn.look_only:
            # Denied before anything is looked up: a question answered
            # alongside, or a routine, may only look.
            _, note = await turn.authorize(policy.Decision("ask", always=True, changes=True))
            return {"isError": True, "text": note}
        try:
            review = await self._install_review(turn, arguments)
        except DesktopError as error:
            return {"isError": True, "text": str(error)}
        if "card" not in review:
            return {"isError": False, "text": json.dumps(review, ensure_ascii=False)}
        card = review["card"]
        app = card["app"]
        # No key: an answer is never remembered, so each app is approved by name.
        answer, note = await turn.authorize(policy.Decision("ask", card=card, always=True, changes=True))
        if answer not in ("allow", "always"):
            if note == DECLINED_MESSAGE:
                note = INSTALL_DECLINED_MESSAGE.format(name=app["name"])
            return {"isError": True, "text": note or "The person declined this."}
        turn.add_step(steps.entry(spec["label"], app["name"], tool=True))
        turn.set_step(f"Installing {app['name']}", steps.INSTALL)
        install = self._new_install(turn, card)
        await self._install(turn, install)
        if install["state"] == "done":
            return {"isError": False, "text": json.dumps(
                {"done": True, "installed": app["id"], "name": app["name"], "change": install["change"],
                 "note": "The card confirms installation and offers Open and Undo. Only add useful next steps, if any."},
                ensure_ascii=False)}
        hint = (" The card explains the error and offers Try again. Only add useful next steps."
                if install["retry"] else " The card explains the error. Only add useful next steps.")
        return {"isError": True, "text": install["error"] + hint}

    async def _install_review(self, turn, arguments):
        """The review card for an install, from this computer's Flathub
        status and Flathub's own page for the app: nothing on it is the
        agent's but its reason. Or, when the app is already installed, what
        to tell the agent instead."""
        app_id = arguments["id"].strip()
        if not policy.FLATHUB_ID.fullmatch(app_id) or len(app_id) > 255:
            raise DesktopError("That is not a Flathub app id. Use an id from software_search.")
        reason = " ".join(arguments.get("reason", "").split())
        if not reason:
            raise DesktopError("reason is required: one short sentence on what the app does for what the "
                               "person asked.")
        status = await self._cybex(["software", "flathub", "status"], 30)
        if not isinstance(status, dict) or status.get("schema") != 1:
            raise DesktopError("Software could not tell whether Flathub apps can be installed.")
        if not status.get("available"):
            raise DesktopError("Flatpak is not installed on this computer, so Flathub apps cannot be installed.")
        if not status.get("enabled"):
            raise DesktopError("Flathub is turned off on this computer.")
        here = [row for row in status.get("installed") or [] if isinstance(row, dict) and row.get("id") == app_id]
        if here:
            return self._already_installed(here[0])
        details = await self._cybex(["software", "flathub", "app", app_id], 90)
        if not isinstance(details, dict) or details.get("id") != app_id:
            raise DesktopError("Flathub did not describe this app. Try again later.")
        if details.get("unavailable") == "unfree":
            raise DesktopError("Proprietary apps are turned off on this computer.")
        if details.get("supported") is False:
            raise DesktopError("Flathub doesn't offer this app for this computer.")
        if isinstance(details.get("installed"), dict):
            return self._already_installed(details["installed"])
        app = {key: details[key] for key in APP_FACTS if key in details}
        app["name"] = str(app.get("name") or app_id)
        app["permissions"] = [key for key in app.get("permissions") or [] if isinstance(key, str)]
        question = policy.clip(" ".join(str(turn.prompt or "").split()), 300)
        reason = policy.clip(reason, 300)
        card = {"kind": "install", "op": "install", "title": f"Install {app['name']}?", "detail": reason,
                "question": question, "reason": reason, "app": app, "source": "flathub", "account": "user",
                # Each app is approved by name: there is no "Always in this conversation".
                "remember": False, "glyph": "download",
                "facts": [{"label": "App", "value": f"{app['name']} · {app_id}"},
                          {"label": "From", "value": "Flathub"},
                          {"label": "For", "value": "Your account only"}]}
        return {"card": card}

    @staticmethod
    def _already_installed(row):
        where = "for everyone on this computer" if row.get("installation") == "system" else "for this account"
        return {"done": False, "alreadyInstalled": True, "id": row.get("id"), "name": row.get("name") or row.get("id"),
                "installation": row.get("installation") or "user",
                "note": f"It is already installed {where}; nothing was changed. Offer to open it with app_open."}

    def _new_install(self, turn, card):
        install = {"id": "in-" + secrets.token_hex(6), "op": "install", "state": "installing", "phase": "",
                   "app": dict(card["app"]), "question": card["question"], "reason": card["reason"],
                   "source": card["source"], "account": card["account"], "error": "", "retry": False,
                   "change": None, "desktop": "", "attempts": 0, "startedAt": now_ms(), "finishedAt": 0}
        turn.installs.append(install)
        del turn.installs[:-MAX_INSTALLS]
        return install

    async def _install(self, turn, install):
        """Installs one approved app, keeping its card up to date."""
        self.installs_running += 1
        try:
            await self._install_once(turn, install)
        finally:
            self.installs_running -= 1
            if turn.finished:
                self._spawn(self._next())

    async def _install_once(self, turn, install):
        app = install["app"]
        install.update(state="installing", phase="queued", error="", retry=False, startedAt=now_ms(), finishedAt=0,
                       attempts=install["attempts"] + 1)
        turn.updated()

        def progress(phase):
            if install["phase"] != phase:
                install["phase"] = phase
                turn.updated()

        try:
            await self._flathub("install", app["id"], app["name"], progress)
        except DesktopError as error:
            message = str(error)
            if message.startswith("The install is still running"):
                message = "The install is still running; Software shows how it ends."
            install.update(state="failed", phase="", error=message, finishedAt=now_ms(),
                           retry=not any(message.startswith(lasting) for lasting in LASTING))
            turn.updated()
            return
        except Exception as error:
            LOG.exception("installing %s failed", app["id"])
            install.update(state="failed", phase="", error=str(error) or "The install failed.", retry=True,
                           finishedAt=now_ms())
            turn.updated()
            return
        entry = self.changes.add(turn, "app", "app:" + app["id"], app={"id": app["id"], "name": app["name"]},
                                 op="installed")
        self.changes.save()
        install.update(state="done", phase="", change=entry["id"], finishedAt=now_ms(),
                       desktop=await self._launcher(app["id"]))
        self.publish_changes()

    async def _installed_here(self, app_id):
        """This account's Flatpak row for APP_ID (flathub.installed), or None."""
        status = await self._cybex(["software", "flathub", "status"], 30)
        for row in (status.get("installed") or []) if isinstance(status, dict) else []:
            if isinstance(row, dict) and row.get("id") == app_id and row.get("installation") == "user":
                return row
        return None

    async def _launcher(self, app_id):
        """The desktop entry id that opens an app installed for this account,
        once Flatpak lists one; "" when it has none (or can't be asked)."""
        try:
            status = await self._cybex(["software", "flathub", "status"], 30)
        except DesktopError:
            return ""
        for row in (status.get("installed") or []) if isinstance(status, dict) else []:
            if isinstance(row, dict) and row.get("id") == app_id and row.get("installation") == "user":
                return app_id if row.get("desktop") is True else ""
        return ""

    def _installs_of(self, change_id):
        """The shown turns' installs that recorded CHANGE_ID: (turn, install)."""
        return [(lane.turn, install) for lane in self.lanes.values() if lane.turn is not None
                for install in lane.turn.installs if install.get("change") == change_id]

    async def app_retry(self, params):
        """Try again on a failed install's card: the same app, approved by
        name already, through the same Flathub worker. Answers at once; the
        turn's updates follow it."""
        turn = next((lane.turn for lane in self.lanes.values()
                     if lane.turn is not None and lane.turn.id == params.get("turn")), None)
        install = next((item for item in turn.installs if item["id"] == params.get("id")), None) \
            if turn is not None else None
        if install is None:
            raise RpcFault(NOT_FOUND, "That install is no longer shown. Ask again to install the app.")
        if install["state"] == "installing":
            raise RpcFault(BUSY, "It is still installing.")
        if install["state"] != "failed":
            raise RpcFault(UNAVAILABLE, "It is already installed.")
        if not install.get("retry"):
            raise RpcFault(UNAVAILABLE, install["error"] or "Trying again would not help.")
        install["state"] = "installing"
        self._spawn(self._install(turn, install))
        return {"ok": True}

    def _wallhaven_get(self, path, query=None):
        url = f"{WALLHAVEN}/{path}" + ("?" + urllib.parse.urlencode(query) if query else "")
        request = urllib.request.Request(url, headers={"User-Agent": "Cybex OS Assistant"})
        try:
            with urllib.request.urlopen(request, timeout=15) as response:
                return json.loads(response.read(2 * 1024 * 1024).decode("utf-8"))
        except (OSError, ValueError) as error:
            raise DesktopError(f"Wallhaven could not be reached: {error}") from None

    def _wallhaven_search(self, query):
        data = self._wallhaven_get("search", {"q": query, "categories": "100", "purity": "100",
                                              "sorting": "relevance", "atleast": "1920x1080"})
        rows = data.get("data") if isinstance(data, dict) else []
        results = []
        for row in (rows or [])[:10]:
            if not isinstance(row, dict) or not isinstance(row.get("id"), str):
                continue
            self.wallpapers[row["id"]] = row
            results.append({"id": row["id"], "resolution": row.get("resolution"), "colors": row.get("colors"),
                            "page": row.get("url"), "thumbnail": (row.get("thumbs") or {}).get("small")})
        return {"results": results}

    async def _wallpaper_record(self, identifier):
        if not re.fullmatch(r"[a-z0-9]{4,12}", identifier or ""):
            raise DesktopError("That is not a Wallhaven id.")
        record = self.wallpapers.get(identifier)
        if record is None:
            data = await asyncio.to_thread(self._wallhaven_get, f"w/{identifier}")
            record = data.get("data") if isinstance(data, dict) else None
            if not isinstance(record, dict):
                raise DesktopError("Wallhaven has no such wallpaper.")
            if record.get("purity") != "sfw":
                raise DesktopError("Only safe-for-work wallpapers can be set.")
        return record
