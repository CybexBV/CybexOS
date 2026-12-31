#!/usr/bin/env python3
"""Read a bounded event window from Evolution Data Server as JSON.

GNOME Online Accounts owns authentication and Evolution Data Server owns the
calendar cache.  This process never asks for, stores, or prints credentials;
it only returns the presentation fields used by the Quickshell calendar.
"""

from __future__ import annotations

import base64
import binascii
from concurrent.futures import ThreadPoolExecutor
import json
import os
import re
import sys
import threading
from typing import Any
from urllib.parse import unquote


MAX_RANGE_SECONDS = 370 * 24 * 60 * 60
DEFAULT_COLOR = "#62a0ea"
# Online accounts whose calendars Evolution Data Server reads (Settings →
# Online accounts lists the same kinds), and the backends their calendars
# use: Microsoft 365 and Exchange come from evolution-ews. Nextcloud and
# WebDAV calendars are CalDAV ones, known by their account link instead.
CALENDAR_PROVIDERS = frozenset(("google", "ms_graph", "owncloud", "exchange", "webdav"))
CALENDAR_BACKENDS = frozenset(("google", "microsoft365", "ews"))
COLOR_RE = re.compile(r"^#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?$")
# One of Google's public holiday calendars: "en.dutch#holiday@…" has the Dutch
# holidays in English, "nl.dutch#holiday@…" the same days in Dutch.
HOLIDAY_ID_RE = re.compile(
    r"([a-z]{2,3})(?:[-_][a-z0-9]+)?\.([a-z0-9_-]+)(?:\.official)?"
    r"#holiday@group\.v\.calendar\.google\.com",
    re.IGNORECASE,
)
# Where calendar services keep the link of an event's video call.
CONFERENCE_PROPERTIES = frozenset(
    ("X-GOOGLE-CONFERENCE", "X-MICROSOFT-SKYPETEAMSMEETINGURL", "X-MICROSOFT-ONLINEMEETINGEXTERNALLINK")
)
# The whole request, not each call: SourceRegistry/Goa new_sync can block for
# tens of seconds when their D-Bus services are slow to activate, and every
# calendar source adds its own connect timeout.  The shell's poll must always
# receive an answer, so past this point the process reports "timed out".
DEADLINE_SECONDS = 15.0
# How long each source may wait for its backend to report "connected" before
# its cache is read.  A local calendar never reports it, so this is the floor
# of every request.  0 does not mean "no wait": EDS then waits without any
# timeout, which was measured hanging.
CONNECT_WAIT_SECONDS = 1
# Sources are read side by side, so a request costs its slowest calendar
# rather than the sum of every connect wait.
MAX_PARALLEL_SOURCES = 16

_emit_lock = threading.Lock()
_emitted = False
# Set once the calendar sources are being read, so the deadline can answer
# with what has arrived instead of blanking every event.
_results: Results | None = None


def emit(payload: dict[str, Any]) -> None:
    global _emitted
    with _emit_lock:
        if _emitted:
            return
        _emitted = True
        json.dump(payload, sys.stdout, ensure_ascii=False, separators=(",", ":"))
        sys.stdout.write("\n")
        sys.stdout.flush()


def unavailable(message: str) -> int:
    emit(
        {
            "available": False,
            "error": message,
            "onlineAccounts": 0,
            "onlineCalendarAccounts": 0,
            "calendars": [],
            "events": [],
            "sourceErrors": [],
        }
    )
    return 0


class Results:
    """Calendars and events read so far.

    Source threads add results as they finish and the deadline thread may
    report them at any moment, so every access holds the lock.
    """

    def __init__(self, start: int, end: int, header: dict[str, Any]) -> None:
        self.lock = threading.Lock()
        self.range_start = start
        self.range_end = end
        self.header = header
        self.calendars: list[dict[str, Any]] = []
        self.calendars_by_uid: dict[str, dict[str, Any]] = {}
        self.events: list[dict[str, Any]] = []
        self.source_errors: list[dict[str, str]] = []
        self.pending: dict[str, str] = {}

    def add_calendar(self, calendar: dict[str, Any]) -> None:
        with self.lock:
            self.calendars.append(calendar)
            self.calendars_by_uid[calendar["uid"]] = calendar
            self.pending[calendar["uid"]] = calendar["name"]

    def finish(
        self,
        source_uid: str,
        source_name: str,
        events: list[dict[str, Any]],
        error: Any = None,
        readonly: bool | None = None,
    ) -> None:
        with self.lock:
            self.pending.pop(source_uid, None)
            if readonly is not None and source_uid in self.calendars_by_uid:
                self.calendars_by_uid[source_uid]["readonly"] = bool(readonly)
            self.events.extend(events)
            if error is not None:
                self.source_errors.append(
                    {
                        "calendar": source_name,
                        "message": text(error, "calendar could not be read", 200),
                    }
                )

    def payload(self, timed_out: bool = False) -> dict[str, Any]:
        with self.lock:
            events = sorted(
                self.events,
                key=lambda event: (event["startMs"], event["endMs"], event["summary"]),
            )
            calendars = sorted(
                self.calendars, key=lambda calendar: calendar["name"].casefold()
            )
            source_errors = list(self.source_errors)
            if timed_out:
                # A calendar that did not answer in time is reported like any
                # other unreadable source; the ones that did answer still show.
                source_errors.extend(
                    {"calendar": name, "message": "Calendar request timed out"}
                    for name in self.pending.values()
                )
        return {
            "available": True,
            "error": "",
            **self.header,
            "calendars": calendars,
            "events": events,
            "sourceErrors": source_errors,
            "rangeStartMs": self.range_start * 1000,
            "rangeEndMs": self.range_end * 1000,
        }


def _deadline_expired() -> None:
    # The main thread may be parked inside a GI call that never returns to
    # the interpreter, so a signal handler would not run.  PyGObject releases
    # the GIL around those calls; this thread answers and ends the process.
    results = _results
    if results is None:
        unavailable("Calendar request timed out")
    else:
        emit(results.payload(timed_out=True))
    os._exit(0)


def arm_deadline(seconds: float) -> threading.Timer:
    timer = threading.Timer(seconds, _deadline_expired)
    timer.daemon = True
    timer.start()
    return timer


def parse_range(arguments: list[str]) -> tuple[int, int]:
    if len(arguments) != 2:
        raise ValueError("expected a start and end Unix timestamp")
    start, end = (int(value) for value in arguments)
    if start < 0 or end <= start:
        raise ValueError("the event window is not valid")
    if end - start > MAX_RANGE_SECONDS:
        raise ValueError("the event window is larger than 370 days")
    return start, end


def text(value: Any, fallback: str = "", limit: int = 500) -> str:
    cleaned = str(value or fallback).replace("\x00", "").strip()
    return cleaned[:limit]


def holiday_calendar(resource_path: str) -> tuple[str, str]:
    """The language and country in a CalDAV path to a public holiday calendar.

    Google names a subscribed calendar by its id, or by that id in base32hex
    before "@virtual". Empty strings for every other calendar.
    """
    for part in unquote(resource_path).split("/"):
        name, _, domain = part.partition("@")
        if domain == "virtual":
            padded = name.upper() + "=" * (-len(name) % 8)
            try:
                part = base64.b32hexdecode(padded).decode("ascii")
            except (binascii.Error, ValueError):
                continue
        match = HOLIDAY_ID_RE.fullmatch(part)
        if match:
            return match[1].lower(), match[2].lower()
    return "", ""


def require_icalglib(gi_module: Any) -> None:
    last_error: ValueError | None = None
    for version in ("4.0", "3.0"):
        try:
            gi_module.require_version("ICalGLib", version)
            return
        except ValueError as error:
            last_error = error
    if last_error is not None:
        raise last_error


def main(arguments: list[str]) -> int:
    global _results
    try:
        start, end = parse_range(arguments)
    except (TypeError, ValueError) as error:
        return unavailable(f"calendar-events.py: {error}")

    try:
        import gi

        gi.require_version("EDataServer", "1.2")
        gi.require_version("ECal", "2.0")
        gi.require_version("Goa", "1.0")
        from gi.repository import ECal, EDataServer, Goa

        require_icalglib(gi)
        from gi.repository import ICalGLib
    except (ImportError, ValueError) as error:
        return unavailable(
            "GNOME calendar support is not installed "
            f"({text(error, 'missing Python GI bindings', 160)})"
        )

    online_accounts = 0
    online_calendar_accounts = 0
    online_account_ids: set[str] = set()
    goa_error = ""
    try:
        goa_client = Goa.Client.new_sync(None)
        for account_object in goa_client.get_accounts():
            account = account_object.get_account()
            kind = text(account.get_provider_type()).lower()
            if kind not in CALENDAR_PROVIDERS:
                continue
            # A WebDAV account may serve contacts only, and GOA marks that one
            # exactly like one whose calendars are switched off: it counts
            # only while GOA offers a calendar on it.
            if kind == "webdav" and account_object.get_calendar() is None:
                continue
            online_accounts += 1
            online_account_ids.add(text(account.get_id()))
            if not account.get_calendar_disabled():
                online_calendar_accounts += 1
    except Exception as error:  # GOA status must not hide otherwise usable EDS data.
        goa_error = text(error, "GNOME Online Accounts could not be read", 200)

    try:
        registry = EDataServer.SourceRegistry.new_sync(None)
        system_timezone = ECal.util_get_system_timezone()
        if system_timezone is None:
            system_timezone = ICalGLib.Timezone.get_utc_timezone()
    except Exception as error:
        return unavailable(
            "Evolution Data Server could not be opened "
            f"({text(error, 'source registry unavailable', 160)})"
        )

    def source_is_online(source: Any, calendar_extension: Any) -> bool:
        backend = text(calendar_extension.get_backend_name()).lower()
        if backend in CALENDAR_BACKENDS:
            return True

        current = source
        visited: set[str] = set()
        while current is not None:
            uid = text(current.get_uid())
            if uid in visited:
                break
            visited.add(uid)

            if current.has_extension(EDataServer.SOURCE_EXTENSION_GOA):
                goa = current.get_extension(EDataServer.SOURCE_EXTENSION_GOA)
                account_id = text(goa.get_account_id())
                if account_id in online_account_ids:
                    return True
            if current.has_extension(EDataServer.SOURCE_EXTENSION_COLLECTION):
                collection = current.get_extension(
                    EDataServer.SOURCE_EXTENSION_COLLECTION
                )
                if text(collection.get_backend_name()).lower() in CALENDAR_BACKENDS:
                    return True

            parent_uid = text(current.get_parent())
            current = registry.ref_source(parent_uid) if parent_uid else None
        return False

    def timestamp_ms(value: Any) -> int | None:
        if value is None or value.is_null_time():
            return None
        # libical's `as_timet_with_zone()` interprets floating values in the
        # supplied zone.  Values carrying a TZID (including UTC) must use their
        # own zone instead, otherwise 10:00Z becomes 10:00 local time.
        zone = value.get_timezone() or system_timezone
        return int(value.as_timet_with_zone(zone)) * 1000

    def ical_time_string(value: Any) -> str:
        if value is None or value.is_null_time():
            return ""
        formatter = getattr(value, "as_ical_string", None)
        if formatter is None:
            return ""
        return text(formatter(), "", 80)

    def strip_mailto(value: str) -> str:
        if value.lower().startswith("mailto:"):
            return value[7:].strip()
        return value.strip()

    def property_param(prop: Any, kind_name: str) -> str:
        param_kind = getattr(getattr(ICalGLib, "ParameterKind", None), kind_name, None)
        getter = getattr(prop, "get_first_parameter", None)
        if param_kind is None or getter is None:
            return ""
        param = getter(param_kind)
        if param is None:
            return ""
        if kind_name == "CN_PARAMETER":
            attrs = ("get_cn", "get_value_as_string", "as_ical_string")
        elif kind_name == "PARTSTAT_PARAMETER":
            attrs = ("get_partstat", "get_value_as_string", "as_ical_string")
        else:
            attrs = ("get_value_as_string", "as_ical_string")
        for attr in attrs:
            fn = getattr(param, attr, None)
            if fn is None:
                continue
            try:
                raw = fn()
            except Exception:
                continue
            if raw is None:
                continue
            # Enum values (e.g. PARTSTAT) expose value_nick (libical 3) or
            # IntEnum.name (libical 4 / PyGObject).
            nick = getattr(raw, "value_nick", None) or getattr(raw, "name", None)
            if nick:
                normalized = text(nick, "", 60).upper().replace("_", "-")
                normalized = {
                    "NEEDSACTION": "NEEDS-ACTION",
                    "INPROCESS": "IN-PROCESS",
                }.get(normalized, normalized)
                if normalized in ("NONE", "X"):
                    continue
                return normalized
            if isinstance(raw, int):
                continue
            val = text(raw, "", 200)
            if val:
                return val
        return ""

    def extract_component_meta(component: Any, instance_start: Any) -> dict[str, Any]:
        description = ""
        get_desc = getattr(component, "get_description", None)
        if get_desc is not None:
            description = text(get_desc(), "", 4000)

        recurrence_id = ""
        get_rid = getattr(component, "get_recurrenceid", None)
        if get_rid is not None:
            try:
                recurrence_id = ical_time_string(get_rid())
            except Exception:
                recurrence_id = ""

        url = ""
        conference = ""
        rrule = ""
        has_rdate = False
        organizer = ""
        attendees: list[dict[str, str]] = []

        prop_kind = getattr(ICalGLib, "PropertyKind", None)
        get_first = getattr(component, "get_first_property", None)
        get_next = getattr(component, "get_next_property", None)

        if prop_kind is not None and get_first is not None:
            url_kind = getattr(prop_kind, "URL_PROPERTY", None)
            if url_kind is not None:
                prop = get_first(url_kind)
                if prop is not None:
                    getter = getattr(prop, "get_url", None) or getattr(
                        prop, "get_value_as_string", None
                    )
                    if getter is not None:
                        url = text(getter(), "", 500)

            x_kind = getattr(prop_kind, "X_PROPERTY", None)
            if x_kind is not None and get_next is not None:
                prop = get_first(x_kind)
                while prop is not None and not conference:
                    if text(prop.get_x_name()).upper() in CONFERENCE_PROPERTIES:
                        conference = text(prop.get_x(), "", 500)
                    prop = get_next(x_kind)

            rrule_kind = getattr(prop_kind, "RRULE_PROPERTY", None)
            if rrule_kind is not None:
                prop = get_first(rrule_kind)
                if prop is not None:
                    getter = getattr(prop, "get_value_as_string", None)
                    if getter is not None:
                        rrule = text(getter(), "", 240)
                    elif hasattr(prop, "get_rrule"):
                        rule_obj = prop.get_rrule()
                        formatter = getattr(rule_obj, "to_string", None) or getattr(
                            rule_obj, "as_ical_string", None
                        )
                        if formatter is not None:
                            rrule = text(formatter(), "", 240)

            rdate_kind = getattr(prop_kind, "RDATE_PROPERTY", None)
            if rdate_kind is not None and get_first(rdate_kind) is not None:
                has_rdate = True

            org_kind = getattr(prop_kind, "ORGANIZER_PROPERTY", None)
            if org_kind is not None:
                prop = get_first(org_kind)
                if prop is not None:
                    cn = property_param(prop, "CN_PARAMETER")
                    getter = getattr(prop, "get_organizer", None) or getattr(
                        prop, "get_value_as_string", None
                    )
                    email = strip_mailto(text(getter() if getter else "", "", 200))
                    organizer = text(cn or email, "", 200)

            att_kind = getattr(prop_kind, "ATTENDEE_PROPERTY", None)
            if att_kind is not None:
                prop = get_first(att_kind)
                while prop is not None and len(attendees) < 40:
                    getter = getattr(prop, "get_attendee", None) or getattr(
                        prop, "get_value_as_string", None
                    )
                    email = strip_mailto(text(getter() if getter else "", "", 200))
                    cn = property_param(prop, "CN_PARAMETER")
                    partstat = property_param(prop, "PARTSTAT_PARAMETER")
                    if cn or email:
                        attendees.append(
                            {
                                "name": text(cn or email, "", 160),
                                "email": text(email, "", 200),
                                "status": text(partstat, "", 32),
                            }
                        )
                    prop = get_next(att_kind) if get_next is not None else None

        recurring = bool(recurrence_id or rrule or has_rdate)
        occurrence_id = recurrence_id or (
            ical_time_string(instance_start) if recurring else ""
        )
        return {
            "description": description,
            "url": url,
            "conference": conference,
            "recurrenceId": recurrence_id,
            "occurrenceId": occurrence_id,
            "recurring": recurring,
            "recurrenceRule": rrule,
            "organizer": organizer,
            "attendees": attendees,
        }

    default_calendar_uid = ""
    try:
        ref_default = getattr(registry, "ref_default_calendar", None)
        if ref_default is not None:
            default_source = ref_default()
            if default_source is not None:
                default_calendar_uid = text(default_source.get_uid(), "", 300)
    except Exception:
        default_calendar_uid = ""

    results = Results(
        start,
        end,
        {
            "goaError": goa_error,
            "onlineAccounts": online_accounts,
            "onlineCalendarAccounts": online_calendar_accounts,
        },
    )

    def read_source(
        source: Any,
        source_uid: str,
        source_name: str,
        source_color: str,
        is_online: bool,
    ) -> None:
        events: list[dict[str, Any]] = []
        seen_events: set[tuple[str, int, int]] = set()
        first_error: Any = None
        source_readonly: bool = False

        def add_instance(
            component: Any,
            instance_start: Any,
            instance_end: Any,
            _user_data: Any,
            _cancellable: Any,
        ) -> bool:
            nonlocal first_error
            try:
                status = component.get_status()
                if status in (
                    ICalGLib.PropertyStatus.CANCELLED,
                    ICalGLib.PropertyStatus.DELETED,
                ):
                    return True

                start_ms = timestamp_ms(instance_start)
                end_ms = timestamp_ms(instance_end)
                if start_ms is None:
                    return True
                all_day = bool(instance_start.is_date())
                if end_ms is None or end_ms <= start_ms:
                    end_ms = start_ms + (86_400_000 if all_day else 3_600_000)

                event_uid = text(component.get_uid(), "", 300)
                identity = (event_uid, start_ms, end_ms)
                if identity in seen_events:
                    return True
                seen_events.add(identity)
                meta = extract_component_meta(component, instance_start)
                events.append(
                    {
                        "id": f"{source_uid}:{event_uid}:{start_ms}",
                        "uid": event_uid,
                        "calendarUid": source_uid,
                        "calendar": source_name,
                        "color": source_color,
                        "isOnline": is_online,
                        "readonly": source_readonly,
                        "summary": text(
                            component.get_summary(), "(Untitled event)", 500
                        ),
                        "location": text(component.get_location(), "", 500),
                        "description": meta["description"],
                        "url": meta["url"],
                        "conference": meta["conference"],
                        "recurrenceId": meta["recurrenceId"],
                        "occurrenceId": meta["occurrenceId"],
                        "recurring": meta["recurring"],
                        "recurrenceRule": meta["recurrenceRule"],
                        "organizer": meta["organizer"],
                        "attendees": meta["attendees"],
                        "startMs": start_ms,
                        "endMs": end_ms,
                        "allDay": all_day,
                    }
                )
            except Exception as error:
                if first_error is None:
                    first_error = error
            return True

        connected_readonly: bool | None = None
        try:
            client = ECal.Client.connect_sync(
                source, ECal.ClientSourceType.EVENTS, CONNECT_WAIT_SECONDS, None
            )
            if client is None:
                raise RuntimeError("calendar backend did not return a client")
            is_ro_fn = getattr(client, "is_readonly", None)
            source_readonly = bool(is_ro_fn()) if is_ro_fn is not None else False
            connected_readonly = source_readonly
            client.set_default_timezone(system_timezone)
            # EDS expands RRULE/RDATE recurrence, exclusions and detached
            # exceptions before invoking the callback.  Doing this here avoids
            # the subtly incorrect hand-written recurrence loops calendar
            # widgets often grow.
            client.generate_instances_sync(start, end, None, add_instance, None)
        except Exception as error:
            if first_error is None:
                first_error = error
        results.finish(source_uid, source_name, events, first_error, connected_readonly)

    jobs: list[tuple[Any, str, str, str, bool]] = []
    sources = registry.list_sources(EDataServer.SOURCE_EXTENSION_CALENDAR)
    for source in sources:
        if not source.get_enabled():
            continue
        extension = source.get_extension(EDataServer.SOURCE_EXTENSION_CALENDAR)
        # This is the same visibility flag GNOME Calendar and Evolution use.
        if not extension.get_selected():
            continue

        source_uid = text(source.get_uid())
        source_name = text(source.get_display_name(), "Calendar", 160)
        source_color = text(extension.get_color(), DEFAULT_COLOR, 16)
        if not COLOR_RE.fullmatch(source_color):
            source_color = DEFAULT_COLOR
        is_online = source_is_online(source, extension)
        webdav = getattr(EDataServer, "SOURCE_EXTENSION_WEBDAV_BACKEND", None)
        holiday_language, holiday_region = "", ""
        if webdav is not None and source.has_extension(webdav):
            holiday_language, holiday_region = holiday_calendar(
                text(source.get_extension(webdav).get_resource_path())
            )
        results.add_calendar(
            {
                "uid": source_uid,
                "name": source_name,
                "color": source_color,
                "isOnline": is_online,
                "readonly": True,
                "isDefault": source_uid == default_calendar_uid,
                "holidayLanguage": holiday_language,
                "holidayRegion": holiday_region,
            }
        )
        jobs.append((source, source_uid, source_name, source_color, is_online))

    # Each connect waits up to CONNECT_WAIT_SECONDS on its own backend, so
    # one slow or offline calendar no longer delays the others.  A source
    # still running at the deadline is reported as timed out by
    # _deadline_expired, together with every calendar that did answer.
    _results = results
    if jobs:
        with ThreadPoolExecutor(
            max_workers=min(MAX_PARALLEL_SOURCES, len(jobs)),
            thread_name_prefix="calendar-source",
        ) as pool:
            for job in jobs:
                pool.submit(read_source, *job)

    emit(results.payload())
    return 0


if __name__ == "__main__":
    deadline = arm_deadline(DEADLINE_SECONDS)
    status = main(sys.argv[1:])
    deadline.cancel()
    raise SystemExit(status)
