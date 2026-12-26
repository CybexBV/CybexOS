"""Small, per-symptom comparisons. Never put doctor text or raw settings in a tool result."""

from __future__ import annotations

import contextlib
import math
from pathlib import Path
import re
import time

from .history import MONTH_MS, retention
from .policy import read_json
from .protocol import LOG, encode, now_ms, write_private

# These names are also the only repair descriptions the notebook accepts.
PLANS = {
    "pause-work": "Pause a busy task, then resume it after the test.",
    "saver": "Note the power profile, try Saver in the power menu, then restore the old profile.",
    "reconnect": "Reconnect the same sound output and test playback.",
    "move-files": "Move large files to another drive temporarily, keeping a way to move them back.",
    "undo": "Review the related change in Settings → Assistant and use Undo if still available. Note the current value first.",
}
TOPICS = {
    "heat": ("pause-work", "saver", "undo"),
    "audio": ("reconnect", "undo"),
    "storage": ("move-files",),
    "desktop": ("undo",),
    "services": ("undo",),
}
FIELDS = {
    "heat": ("cpuC", "cpuBusyPercent"),
    "audio": ("outputs", "soundCards"),
    "storage": ("leastFreeGiB",),
    "desktop": ("configErrors", "safeMode"),
    "services": ("failedSystem", "failedUser"),
}
VERSIONS = {"cybexOS": r"\d+\.\d+\.\d+", "kernel": r"\d+\.\d+\.\d+", "packages": r"[a-f0-9]{12}"}
PREFERENCES = ("glassEnabled", "reducedMotion")
STATES = ("ok", "problem", "suggestion", "unknown", "info")


def card(topic, repair=None):
    facts = [{"label": "Check", "value": topic.capitalize()},
             {"label": "Share", "value": "Readings, versions, update time"},
             {"label": "Include", "value": "Past checks and fixes for this issue"}]
    if topic in ("heat", "desktop"):
        facts.append({"label": "Settings", "value": "Glass effect and reduced motion"})
    if repair:
        facts.append({"label": "Test", "value": repair})
    return {"kind": "other", "glyph": "monitor_heart", "remember": False,
            "title": "Share with your AI provider?",
            "detail": "Save a summary with Assistant history. No logs, app names or files. This check makes no repairs.",
            "facts": facts}


def _read(path):
    try:
        return path.read_text().strip()
    except OSError:
        return ""


def _ticks(path):
    fields = _read(path).split("\n", 1)[0].split()
    if len(fields) >= 6 and fields[0] == "cpu" and all(x.isdecimal() for x in fields[1:9]):
        ticks = list(map(int, fields[1:9]))
        return sum(ticks), sum(ticks[3:5])


def heat(hwmon=Path("/sys/class/hwmon"), stat=Path("/proc/stat")):
    """Sample before starting doctor so its probes don't inflate CPU use."""
    first = _ticks(stat)
    time.sleep(1)
    last = _ticks(stat)
    readings = {}
    if first and last and last[0] > first[0]:
        idle = last[1] - first[1]
        total = last[0] - first[0]
        if 0 <= idle <= total:
            readings["cpuBusyPercent"] = round(100 * (1 - idle / total))
    temperatures = []
    for chip in hwmon.glob("hwmon*"):
        if _read(chip / "name") in ("coretemp", "k10temp", "zenpower"):
            for sensor in chip.glob("temp*_input"):
                with contextlib.suppress(ValueError):
                    value = int(_read(sensor))
                    if 0 < value <= 130000:
                        temperatures.append(value)
    if temperatures:
        readings["cpuC"] = round(max(temperatures) / 1000, 1)
    return readings


def _count(value):
    return len(value) if isinstance(value, list) else None


def _number(value):
    return type(value) in (float, int) and 0 <= value <= 10**15 and math.isfinite(value)


def snapshot(topic, report, settings, status, readings):
    checks = {row["id"]: row for row in report["checks"]}
    check = checks.get(topic, {})
    facts = check.get("facts", {})
    system = checks.get("hardware-support", {}).get("facts", {})
    data = {"atMs": now_ms(), "state": check.get("state", "unknown"),
            "cybexOS": system.get("release", {}).get("version"), "kernel": system.get("kernel"),
            "packages": system.get("nixpkgs", {}).get("rev", "")[:12]}
    if status.get("state") == "done" and _number(status.get("finishedAt")):
        data["updateFinishedMs"] = int(status["finishedAt"] * 1000)
    if topic in ("heat", "desktop"):
        data.update({key: settings.get(key) for key in PREFERENCES})
    if topic == "heat":
        data.update(readings)
        # A screening threshold, not a hardware limit. Never mark an absent sensor healthy.
        if "cpuC" in readings:
            data["state"] = "suggestion" if readings["cpuC"] >= 80 else "ok"
    elif topic == "audio":
        data.update(outputs=_count(facts.get("outputs")), soundCards=facts.get("soundCards"))
    elif topic == "services":
        data.update(failedSystem=_count(facts.get("system")), failedUser=_count(facts.get("user")))
    elif topic == "desktop":
        data.update(configErrors=_count(facts.get("hyprland", {}).get("configErrors")),
                    safeMode=facts.get("shell", {}).get("safeMode"))
    elif topic == "storage":
        free = [fs["freeBytes"] for fs in facts.get("filesystems", []) if _number(fs.get("freeBytes"))]
        if free:
            data["leastFreeGiB"] = round(min(free) / 2**30, 2)
    if data["state"] == "ok" and any(data.get(key) is None for key in FIELDS[topic]):
        data["state"] = "unknown"
    return clean(topic, data)


def clean(topic, data):
    """Apply the same allowlist when reading a saved sample as when taking one."""
    if not isinstance(data, dict) or not _number(data.get("atMs")) or data.get("state") not in STATES:
        return {}
    result = {"state": data["state"], "atMs": data["atMs"]}
    for key, pattern in VERSIONS.items():
        value = data.get(key)
        if isinstance(value, str) and re.fullmatch(pattern, value):
            result[key] = value
    for key in (*FIELDS[topic], "updateFinishedMs", *PREFERENCES):
        value = data.get(key)
        if isinstance(value, bool) if key in (*PREFERENCES, "safeMode") else _number(value):
            result[key] = value
    if data.get("repair") in TOPICS[topic]:
        result["repair"] = data["repair"]
    return result


class Notebook:
    """One healthy reference, latest reading and latest verified recovery per topic."""

    def __init__(self, path, read_settings):
        self.path = path
        self.read_settings = read_settings
        self.records = {}

    def load(self):
        if retention(self.read_settings()) != "session":
            self.records = read_json(self.path)
        self.enforce()

    def clear(self):
        self.records = {}
        self.path.unlink(missing_ok=True)

    def enforce(self):
        mode = retention(self.read_settings())
        cutoff = now_ms() - MONTH_MS if mode == "month" else 0
        kept = {}
        for topic in TOPICS:
            group = self.records.get(topic)
            if isinstance(group, dict):
                for key in ("healthy", "last", "recovery"):
                    item = clean(topic, group.get(key))
                    if item and item["atMs"] >= cutoff:
                        kept.setdefault(topic, {})[key] = item
        changed = kept != self.records
        self.records = kept
        if mode == "session" or not kept:
            self.path.unlink(missing_ok=True)
        elif changed:
            self.save()

    def save(self):
        if retention(self.read_settings()) != "session":
            try:
                write_private(self.path, encode(self.records))
            except OSError:
                LOG.warning("Could not save troubleshooting history")

    def compare(self, topic, current, repair=None):
        self.enforce()
        group = self.records.setdefault(topic, {})
        reference, last = group.get("healthy"), group.get("last")
        result = {"now": current, "lastHealthy": reference, "previousRecovery": group.get("recovery")}
        if reference:
            result["changedSinceHealthy"] = [
                key for key in (*VERSIONS, *PREFERENCES, "updateFinishedMs", *FIELDS[topic])
                if key in reference and key in current and current[key] != reference[key]]
        if repair:
            result["beforeRepair"] = last
            verdict = "inconclusive"
            if last and 0 < current["atMs"] - last["atMs"] <= 3600000 and last["state"] in ("problem", "suggestion"):
                if current["state"] == "ok":
                    verdict = "check recovered"
                    group["recovery"] = dict(current, repair=repair)
                elif current["state"] in ("problem", "suggestion"):
                    verdict = "still flagged"
            result["verification"] = verdict
        if current["state"] == "ok":
            group["healthy"] = current
        elif current["state"] in ("problem", "suggestion"):
            result["possibleTrials"] = {name: PLANS[name] for name in TOPICS[topic]}
        group["last"] = current
        self.save()
        return result
