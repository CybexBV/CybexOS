#!/usr/bin/env python3
"""The charge history UPower keeps for each system battery, for the Power tab.

UPower records a battery's charge and charge state whenever the charge
changes and keeps a week of it in /var/lib/upower, across reboots. Asking it
over D-Bus needs no privileges. This prints the last span of that record for
every physical system battery as one JSON object:

    {"batteries": [{"path": ..., "energyFull": Wh, "history": [[time, %, state], ...]}]}

oldest first, `state` as UPower numbers it. A battery without history (UPower
can be told to keep none) is listed with an empty one. It exits 1 when it
cannot ask UPower at all.
"""
import json
import os
import subprocess
import sys

SERVICE = "org.freedesktop.UPower"
MANAGER = "/org/freedesktop/UPower"
DEVICE = "org.freedesktop.UPower.Device"
BATTERY = 2
# A day and an hour back, so the oldest hour on the chart has the reading
# before it; and few enough points that a fast-draining day stays small.
SPAN = 25 * 3600
POINTS = 1500


def busctl(*args):
    result = subprocess.run(
        ["busctl", "--system", "--no-pager", "--json=short", *args],
        capture_output=True, text=True, timeout=10, check=False,
        env={**os.environ, "LC_ALL": "C"})
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or f"busctl exited {result.returncode}")
    return json.loads(result.stdout)["data"]


def prop(path, name):
    return busctl("get-property", SERVICE, path, DEVICE, name)


def history(path):
    try:
        rows = busctl("call", SERVICE, path, DEVICE, "GetHistory", "suu", "charge", str(SPAN), str(POINTS))
    except RuntimeError:
        # "device has no history": nothing recorded yet, or history turned off.
        return []
    data = rows[0] if rows else []
    points = []
    for row in data:
        if not isinstance(row, list) or len(row) != 3:
            continue
        at, value, state = row
        if isinstance(at, int) and isinstance(value, (int, float)) and isinstance(state, int) and at > 0:
            points.append([at, round(float(value), 2), state])
    points.sort(key=lambda point: point[0])
    return points


def main() -> int:
    try:
        devices = busctl("call", SERVICE, MANAGER, SERVICE, "EnumerateDevices")[0]
        batteries = []
        for path in devices:
            if prop(path, "Type") != BATTERY or prop(path, "PowerSupply") is not True:
                continue
            try:
                energy_full = float(prop(path, "EnergyFull"))
            except (RuntimeError, TypeError, ValueError):
                energy_full = 0.0
            batteries.append({"path": path, "energyFull": energy_full, "history": history(path)})
    except (RuntimeError, OSError, ValueError, KeyError, IndexError, subprocess.TimeoutExpired) as error:
        print(f"Battery history unavailable: {error}", file=sys.stderr)
        return 1
    print(json.dumps({"batteries": batteries}, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    sys.exit(main())
