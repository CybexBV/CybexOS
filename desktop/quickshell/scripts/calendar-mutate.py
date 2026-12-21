#!/usr/bin/env python3
"""Create, modify, or delete an event in Evolution Data Server.

Reads one newline-delimited JSON request from stdin and emits one JSON reply to
stdout.  GNOME Online Accounts and Evolution Data Server own authentication and
remote calendar sync; this helper never touches credentials.
"""

from __future__ import annotations

from datetime import datetime, timedelta
import json
import os
import re
import sys
import threading
from typing import Any


DEADLINE_SECONDS = 20.0
CONNECT_WAIT_SECONDS = 5
DATE_RE = re.compile(r"^(\d{4})-(\d{2})-(\d{2})$")

_emit_lock = threading.Lock()
_emitted = False


def emit(payload: dict[str, Any]) -> None:
    global _emitted
    with _emit_lock:
        if _emitted:
            return
        _emitted = True
        json.dump(payload, sys.stdout, ensure_ascii=False, separators=(",", ":"))
        sys.stdout.write("\n")
        sys.stdout.flush()


def fail(message: str) -> int:
    emit({"ok": False, "error": text(message, "Calendar change failed", 300)})
    return 0


def _deadline_expired() -> None:
    emit({"ok": False, "error": "Calendar update timed out"})
    os._exit(0)


def arm_deadline(seconds: float) -> threading.Timer:
    timer = threading.Timer(seconds, _deadline_expired)
    timer.daemon = True
    timer.start()
    return timer


def text(value: Any, fallback: str = "", limit: int = 500) -> str:
    cleaned = str(value or fallback).replace("\x00", "").strip()
    return cleaned[:limit]


def parse_date_parts(value: Any) -> tuple[int, int, int] | None:
    if not isinstance(value, str):
        return None
    match = DATE_RE.fullmatch(value.strip())
    if not match:
        return None
    year, month, day = (int(part) for part in match.groups())
    try:
        datetime(year, month, day)
    except ValueError:
        return None
    return year, month, day


def remove_properties(component: Any, prop_kind: Any) -> None:
    if prop_kind is None:
        return
    get_first = getattr(component, "get_first_property", None)
    remove_prop = getattr(component, "remove_property", None)
    if get_first is None or remove_prop is None:
        return
    while True:
        prop = get_first(prop_kind)
        if prop is None:
            break
        remove_prop(prop)


def set_text_property(
    component: Any,
    ICalGLib: Any,
    prop_kind_name: str,
    setter_name: str,
    value: str,
) -> None:
    prop_kind = getattr(getattr(ICalGLib, "PropertyKind", None), prop_kind_name, None)
    if prop_kind is not None:
        remove_properties(component, prop_kind)
    if not value:
        return
    setter = getattr(component, setter_name, None)
    if setter is not None:
        setter(value)


def timezone_id(zone: Any) -> str:
    if zone is None:
        return ""
    for attr in ("get_tzid", "get_location"):
        fn = getattr(zone, attr, None)
        if fn is None:
            continue
        raw = text(fn(), "", 120)
        if raw and raw.upper() != "UTC":
            return raw
    return ""


def make_ical_time(
    ICalGLib: Any,
    timestamp_ms: int,
    all_day: bool,
    date_iso: str,
    zone: Any,
) -> tuple[Any, str]:
    if all_day:
        parts = parse_date_parts(date_iso)
        if parts is not None:
            compact = f"{parts[0]:04d}{parts[1]:02d}{parts[2]:02d}"
        else:
            local = datetime.fromtimestamp(timestamp_ms / 1000.0)
            compact = local.strftime("%Y%m%d")
        return ICalGLib.Time.new_from_string(compact), ""

    tzid = timezone_id(zone)
    chosen_zone = zone if tzid else ICalGLib.Timezone.get_utc_timezone()
    ical_time = ICalGLib.Time.new_from_timet_with_zone(
        int(timestamp_ms // 1000), False, chosen_zone
    )
    if hasattr(ical_time, "is_utc") and ical_time.is_utc():
        tzid = ""
    return ical_time, tzid


def set_time_property(
    component: Any,
    ICalGLib: Any,
    prop_kind_name: str,
    factory_name: str,
    setter_name: str,
    ical_time: Any,
    tzid: str,
) -> None:
    prop_kind = getattr(getattr(ICalGLib, "PropertyKind", None), prop_kind_name, None)
    if prop_kind is not None:
        remove_properties(component, prop_kind)
    prop_cls = getattr(ICalGLib, "Property", None)
    factory = getattr(prop_cls, factory_name, None) if prop_cls is not None else None
    add_prop = getattr(component, "add_property", None)
    if factory is not None and add_prop is not None:
        prop = factory(ical_time)
        if tzid and hasattr(ICalGLib, "Parameter") and hasattr(ICalGLib.Parameter, "new_tzid"):
            prop.add_parameter(ICalGLib.Parameter.new_tzid(tzid))
        add_prop(prop)
        return
    setter = getattr(component, setter_name, None)
    if setter is not None:
        setter(ical_time)


def touch_dtstamp(component: Any, ICalGLib: Any) -> None:
    utc = ICalGLib.Timezone.get_utc_timezone()
    now_fn = getattr(ICalGLib.Time, "new_current_with_zone", None)
    if now_fn is None:
        return
    try:
        now = now_fn(utc)
        set_time_property(
            component, ICalGLib, "DTSTAMP_PROPERTY", "new_dtstamp", "set_dtstamp", now, ""
        )
    except Exception:
        pass


def unpack_object_result(result: Any) -> Any:
    if isinstance(result, tuple):
        if len(result) >= 2:
            return result[1] if result[0] else None
        return result[0] if result else None
    return result


def unpack_create_result(result: Any, component: Any) -> tuple[bool, str]:
    if isinstance(result, tuple):
        ok = bool(result[0]) if len(result) > 0 else False
        uid = text(result[1], "", 300) if len(result) > 1 else ""
        return ok, uid or text(getattr(component, "get_uid", lambda: "")(), "", 300)
    return bool(result), text(getattr(component, "get_uid", lambda: "")(), "", 300)


def component_time_ms(value: Any, system_timezone: Any) -> int | None:
    if value is None:
        return None
    is_null = getattr(value, "is_null_time", None)
    if is_null is not None and is_null():
        return None
    zone = (value.get_timezone() if hasattr(value, "get_timezone") else None) or system_timezone
    return int(value.as_timet_with_zone(zone)) * 1000


def apply_event_fields(
    component: Any,
    ICalGLib: Any,
    *,
    summary: str,
    location: str,
    description: str,
    start_ms: int,
    end_ms: int,
    all_day: bool,
    start_date: str,
    end_date: str,
    system_timezone: Any,
) -> None:
    set_text_property(component, ICalGLib, "SUMMARY_PROPERTY", "set_summary", summary)
    set_text_property(component, ICalGLib, "LOCATION_PROPERTY", "set_location", location)
    set_text_property(component, ICalGLib, "DESCRIPTION_PROPERTY", "set_description", description)

    # RFC 5545 forbids carrying both DTEND and DURATION on the same VEVENT.
    dur_kind = getattr(getattr(ICalGLib, "PropertyKind", None), "DURATION_PROPERTY", None)
    remove_properties(component, dur_kind)

    dt_start, start_tzid = make_ical_time(
        ICalGLib, start_ms, all_day, start_date, system_timezone
    )
    dt_end, end_tzid = make_ical_time(
        ICalGLib, end_ms, all_day, end_date, system_timezone
    )
    set_time_property(
        component, ICalGLib, "DTSTART_PROPERTY", "new_dtstart", "set_dtstart", dt_start, start_tzid
    )
    set_time_property(
        component, ICalGLib, "DTEND_PROPERTY", "new_dtend", "set_dtend", dt_end, end_tzid
    )
    touch_dtstamp(component, ICalGLib)


def register_timezone(client: Any, zone: Any) -> None:
    add_tz = getattr(client, "add_timezone_sync", None)
    if add_tz is None or not timezone_id(zone):
        return
    try:
        add_tz(zone, None)
    except Exception:
        pass


def open_writable_client(
    registry: Any,
    ECal: Any,
    calendar_uid: str,
    system_timezone: Any,
) -> Any:
    source = registry.ref_source(calendar_uid)
    if source is None:
        raise RuntimeError("Selected calendar is no longer available")
    if not source.get_enabled():
        raise RuntimeError("Selected calendar is disabled")
    client = ECal.Client.connect_sync(
        source, ECal.ClientSourceType.EVENTS, CONNECT_WAIT_SECONDS, None
    )
    if client is None:
        raise RuntimeError("Calendar backend did not return a client")
    if getattr(client, "is_readonly", lambda: False)():
        raise RuntimeError("This calendar is read-only")
    client.set_default_timezone(system_timezone)
    register_timezone(client, system_timezone)
    return client


def fetch_component(client: Any, uid: str, recurrence_id: str | None) -> Any:
    result = client.get_object_sync(uid, recurrence_id or None, None)
    comp = unpack_object_result(result)
    if comp is None:
        raise RuntimeError("Event could not be found in this calendar")
    return comp


def validate_times(request: dict[str, Any]) -> tuple[int, int, bool, str, str]:
    all_day = request.get("allDay") is True
    try:
        start_ms = int(request["startMs"])
        end_ms = int(request["endMs"])
    except (KeyError, TypeError, ValueError) as error:
        raise ValueError("Start and end times are required") from error
    if end_ms <= start_ms:
        raise ValueError("End time must be after start time")
    start_date = text(request.get("startDate"), "", 16)
    end_date = text(request.get("endDate"), "", 16)
    if all_day:
        start_parts = parse_date_parts(start_date)
        end_parts = parse_date_parts(end_date)
        if start_parts is None:
            start_dt = datetime.fromtimestamp(start_ms / 1000.0)
            start_date = start_dt.strftime("%Y-%m-%d")
            start_parts = (start_dt.year, start_dt.month, start_dt.day)
        if end_parts is None:
            end_dt = datetime.fromtimestamp(end_ms / 1000.0)
            end_date = end_dt.strftime("%Y-%m-%d")
            end_parts = (end_dt.year, end_dt.month, end_dt.day)
        if datetime(*end_parts) <= datetime(*start_parts):
            next_day = datetime(*start_parts) + timedelta(days=1)
            end_date = next_day.strftime("%Y-%m-%d")
    return start_ms, end_ms, all_day, start_date, end_date


def shift_master_times(
    master: Any,
    request: dict[str, Any],
    start_ms: int,
    end_ms: int,
    all_day: bool,
    start_date: str,
    end_date: str,
    system_timezone: Any,
) -> tuple[int, int, str, str]:
    """Preserve a recurring series' first date when editing 'All events'."""
    orig_raw = request.get("originalStartMs")
    if orig_raw is None:
        return start_ms, end_ms, start_date, end_date
    try:
        original_start_ms = int(orig_raw)
    except (TypeError, ValueError):
        return start_ms, end_ms, start_date, end_date

    get_dtstart = getattr(master, "get_dtstart", None)
    if get_dtstart is None:
        return start_ms, end_ms, start_date, end_date
    master_start_ical = get_dtstart()
    master_start_ms = component_time_ms(master_start_ical, system_timezone)
    if master_start_ms is None:
        return start_ms, end_ms, start_date, end_date

    delta_ms = start_ms - original_start_ms
    duration_ms = max(60_000, end_ms - start_ms)
    shifted_start_ms = master_start_ms + delta_ms
    shifted_end_ms = shifted_start_ms + duration_ms

    if all_day:
        master_dt = datetime.fromtimestamp(master_start_ms / 1000.0)
        orig_dt = datetime.fromtimestamp(original_start_ms / 1000.0)
        new_start_parts = parse_date_parts(start_date)
        new_end_parts = parse_date_parts(end_date)
        if new_start_parts is not None and new_end_parts is not None:
            day_delta = (datetime(*new_start_parts).date() - orig_dt.date()).days
            day_span = max(1, (datetime(*new_end_parts).date() - datetime(*new_start_parts).date()).days)
            shifted_date = master_dt.date() + timedelta(days=day_delta)
            shifted_end_date = shifted_date + timedelta(days=day_span)
            return (
                shifted_start_ms,
                shifted_end_ms,
                shifted_date.strftime("%Y-%m-%d"),
                shifted_end_date.strftime("%Y-%m-%d"),
            )
    return shifted_start_ms, shifted_end_ms, start_date, end_date


def main(raw_line: str) -> int:
    if not raw_line.strip():
        return fail("No calendar request was received")
    try:
        request = json.loads(raw_line)
    except json.JSONDecodeError:
        return fail("Calendar request could not be read")
    if not isinstance(request, dict):
        return fail("Calendar request must be an object")

    action = text(request.get("action"), "", 32).lower()
    if action not in ("create", "update", "delete"):
        return fail(f"Unknown calendar action: {action or 'none'}")

    calendar_uid = text(request.get("calendarUid"), "", 300)
    if not calendar_uid:
        return fail("Choose a calendar first")

    try:
        import gi

        gi.require_version("EDataServer", "1.2")
        gi.require_version("ECal", "2.0")
        from gi.repository import ECal, EDataServer

        last_error: ValueError | None = None
        for version in ("4.0", "3.0"):
            try:
                gi.require_version("ICalGLib", version)
                last_error = None
                break
            except ValueError as err:
                last_error = err
        if last_error is not None:
            raise last_error
        from gi.repository import ICalGLib
    except (ImportError, ValueError) as error:
        return fail(
            "GNOME calendar support is not installed "
            f"({text(error, 'missing Python GI bindings', 160)})"
        )

    try:
        registry = EDataServer.SourceRegistry.new_sync(None)
        system_timezone = ECal.util_get_system_timezone()
        if system_timezone is None:
            system_timezone = ICalGLib.Timezone.get_utc_timezone()
    except Exception as error:
        return fail(f"Evolution Data Server could not be opened ({text(error, 'unavailable', 160)})")

    try:
        if action == "create":
            summary = text(request.get("summary"), "", 500)
            if not summary:
                return fail("Add a title before saving")
            location = text(request.get("location"), "", 500)
            description = text(request.get("description"), "", 4000)
            start_ms, end_ms, all_day, start_date, end_date = validate_times(request)

            client = open_writable_client(registry, ECal, calendar_uid, system_timezone)
            new_vevent = getattr(ICalGLib.Component, "new_vevent", None)
            if new_vevent is not None:
                comp = new_vevent()
            else:
                comp = ICalGLib.Component.new(ICalGLib.ComponentKind.VEVENT_COMPONENT)

            apply_event_fields(
                comp,
                ICalGLib,
                summary=summary,
                location=location,
                description=description,
                start_ms=start_ms,
                end_ms=end_ms,
                all_day=all_day,
                start_date=start_date,
                end_date=end_date,
                system_timezone=system_timezone,
            )
            ok, out_uid = unpack_create_result(
                client.create_object_sync(comp, ECal.OperationFlags.NONE, None), comp
            )
            if not ok:
                return fail("The calendar backend refused to create the event")
            emit({"ok": True, "action": "create", "uid": out_uid, "calendarUid": calendar_uid})
            return 0

        uid = text(request.get("uid"), "", 300)
        if not uid:
            return fail("Event identifier is missing")
        recurrence_id = text(request.get("recurrenceId"), "", 80)
        scope = text(request.get("scope"), "all", 16).lower()
        if scope not in ("this", "all"):
            scope = "all"

        if action == "delete":
            client = open_writable_client(registry, ECal, calendar_uid, system_timezone)
            use_this = scope == "this" and bool(recurrence_id)
            rid_arg = recurrence_id if use_this else None
            mod = ECal.ObjModType.THIS if use_this else ECal.ObjModType.ALL
            ok = bool(
                client.remove_object_sync(uid, rid_arg, mod, ECal.OperationFlags.NONE, None)
            )
            if not ok:
                return fail("The calendar backend refused to delete the event")
            emit({"ok": True, "action": "delete", "uid": uid, "calendarUid": calendar_uid})
            return 0

        # action == "update"
        summary = text(request.get("summary"), "", 500)
        if not summary:
            return fail("Add a title before saving")
        location = text(request.get("location"), "", 500)
        description = text(request.get("description"), "", 4000)
        start_ms, end_ms, all_day, start_date, end_date = validate_times(request)
        target_calendar_uid = text(request.get("targetCalendarUid"), calendar_uid, 300) or calendar_uid
        is_recurring = request.get("recurring") is True

        source_client = open_writable_client(registry, ECal, calendar_uid, system_timezone)
        use_this = is_recurring and scope == "this" and bool(recurrence_id)

        if target_calendar_uid != calendar_uid:
            target_client = open_writable_client(registry, ECal, target_calendar_uid, system_timezone)
            comp = None
            if use_this:
                try:
                    comp = fetch_component(source_client, uid, recurrence_id)
                except Exception:
                    comp = None
            if comp is None:
                comp = fetch_component(source_client, uid, None)

            if is_recurring and scope == "all":
                start_ms, end_ms, start_date, end_date = shift_master_times(
                    comp,
                    request,
                    start_ms,
                    end_ms,
                    all_day,
                    start_date,
                    end_date,
                    system_timezone,
                )
            elif use_this:
                prop_kind = getattr(ICalGLib, "PropertyKind", None)
                for kind_name in (
                    "RRULE_PROPERTY",
                    "RDATE_PROPERTY",
                    "EXDATE_PROPERTY",
                    "RECURRENCEID_PROPERTY",
                ):
                    remove_properties(comp, getattr(prop_kind, kind_name, None))

            # Let the target calendar assign a fresh UID so cross-backend moves
            # do not collide with cached objects.
            prop_kind = getattr(ICalGLib, "PropertyKind", None)
            remove_properties(comp, getattr(prop_kind, "UID_PROPERTY", None))

            apply_event_fields(
                comp,
                ICalGLib,
                summary=summary,
                location=location,
                description=description,
                start_ms=start_ms,
                end_ms=end_ms,
                all_day=all_day,
                start_date=start_date,
                end_date=end_date,
                system_timezone=system_timezone,
            )
            created_ok, new_uid = unpack_create_result(
                target_client.create_object_sync(comp, ECal.OperationFlags.NONE, None), comp
            )
            if not created_ok:
                return fail("Could not copy the event to the chosen calendar")

            rid_arg = recurrence_id if use_this else None
            mod = ECal.ObjModType.THIS if use_this else ECal.ObjModType.ALL
            removed_ok = bool(
                source_client.remove_object_sync(uid, rid_arg, mod, ECal.OperationFlags.NONE, None)
            )
            if not removed_ok:
                return fail(
                    "Event was copied to the new calendar, but the old copy could not be removed"
                )
            emit(
                {
                    "ok": True,
                    "action": "update",
                    "uid": new_uid,
                    "calendarUid": target_calendar_uid,
                }
            )
            return 0

        # Modify in place inside the same calendar.
        comp = None
        if use_this:
            try:
                comp = fetch_component(source_client, uid, recurrence_id)
            except Exception:
                comp = None
            if comp is None:
                comp = fetch_component(source_client, uid, None)
                prop_kind = getattr(ICalGLib, "PropertyKind", None)
                for kind_name in ("RRULE_PROPERTY", "RDATE_PROPERTY", "EXDATE_PROPERTY"):
                    remove_properties(comp, getattr(prop_kind, kind_name, None))
                rid_time = ICalGLib.Time.new_from_string(recurrence_id)
                rid_tzid = ""
                if (
                    not (hasattr(rid_time, "is_date") and rid_time.is_date())
                    and not (hasattr(rid_time, "is_utc") and rid_time.is_utc())
                ):
                    rid_tzid = timezone_id(system_timezone)
                set_time_property(
                    comp,
                    ICalGLib,
                    "RECURRENCEID_PROPERTY",
                    "new_recurrenceid",
                    "set_recurrenceid",
                    rid_time,
                    rid_tzid,
                )
        else:
            comp = fetch_component(source_client, uid, None)
            if is_recurring and scope == "all":
                start_ms, end_ms, start_date, end_date = shift_master_times(
                    comp,
                    request,
                    start_ms,
                    end_ms,
                    all_day,
                    start_date,
                    end_date,
                    system_timezone,
                )

        apply_event_fields(
            comp,
            ICalGLib,
            summary=summary,
            location=location,
            description=description,
            start_ms=start_ms,
            end_ms=end_ms,
            all_day=all_day,
            start_date=start_date,
            end_date=end_date,
            system_timezone=system_timezone,
        )
        mod = ECal.ObjModType.THIS if use_this else ECal.ObjModType.ALL
        ok = bool(source_client.modify_object_sync(comp, mod, ECal.OperationFlags.NONE, None))
        if not ok:
            return fail("The calendar backend refused to save the changes")
        emit({"ok": True, "action": "update", "uid": uid, "calendarUid": calendar_uid})
        return 0
    except ValueError as error:
        return fail(str(error))
    except Exception as error:
        return fail(text(error, "Calendar update failed", 240))


if __name__ == "__main__":
    deadline = arm_deadline(DEADLINE_SECONDS)
    line = sys.stdin.readline()
    status = main(line)
    deadline.cancel()
    raise SystemExit(status)
