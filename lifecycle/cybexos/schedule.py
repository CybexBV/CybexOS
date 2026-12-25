"""How often this machine takes NixOS packages (`cybex update packages`).

`daily` and `weekly` follow the tested snapshots between Cybex OS releases
(snapshots.py); `release` waits for the packages a release was checked with.
Kept apart from them: every status read needs this, and nothing else of it.
"""
from pathlib import Path

from .common import Failure, atomic, read

SCHEDULES = ('daily', 'weekly', 'release')
DEFAULT = 'daily'
POLICY = 'update-packages.json'


def schedule(state):
    """The choice in effect. An unreadable one waits for releases."""
    try:
        value = read(Path(state) / POLICY, {})
    except (Failure, OSError):
        return 'release'
    if value == {}:
        return DEFAULT
    chosen = value.get('packages') if isinstance(value, dict) else None
    return chosen if chosen in SCHEDULES else 'release'


def choose(state, name):
    if name not in SCHEDULES:
        raise Failure('Choose daily, weekly or release')
    atomic(Path(state) / POLICY, {'schema': 1, 'packages': name}, 0o644)
    return name
