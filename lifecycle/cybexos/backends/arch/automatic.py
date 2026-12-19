"""Weekly background update scheduling and calm hold handling for Arch Linux."""
from __future__ import annotations

from pathlib import Path
import time
from typing import Any

from ... import automatic as shared_automatic
from ...common import Failure, read

WEEKLY_SECONDS = shared_automatic.ARCH_CADENCE_SECONDS  # 7 * 24 * 3600
DAILY_SECONDS = 24 * 3600
CADENCE_MAP = {
    'weekly': WEEKLY_SECONDS,
    'daily': DAILY_SECONDS,
    'manual': None,
}


def cadence_seconds(machine_path: str | Path = Path('/etc/cybexos/machine.json')) -> int | None:
    """Resolve background cadence in seconds from `machine.json` (defaults to 7 days)."""
    data = read(Path(machine_path), {}) or {}
    if not isinstance(data, dict):
        return WEEKLY_SECONDS
    cadence = data.get('updateCadence', 'weekly')
    if cadence not in CADENCE_MAP:
        return WEEKLY_SECONDS
    return CADENCE_MAP[cadence]


def is_held(record: Any) -> bool:
    """True when either a signed manifest `hold` or a Hyprland `rebuildHold` is active."""
    if shared_automatic.held_flag(record):
        return True
    if not isinstance(record, dict):
        return False
    rebuild = record.get('rebuildHold')
    if isinstance(rebuild, dict) and rebuild.get('active'):
        return True
    for source in ('arch', 'upstream'):
        section = record.get(source)
        if isinstance(section, dict) and section.get('state') == 'held':
            return True
    return False


def tick(
    backend: Any,
    action: str = 'prepare',
    *,
    enqueue: Any = None,
    status: Any = None,
    is_metered: Any = shared_automatic.metered,
    now: Any = time.time,
    **kwargs: Any,
) -> dict[str, Any]:
    """Run an Arch automatic preparation or trial-boot confirmation tick."""
    read_status = status or backend.update_status
    if action in ('confirm', 'update-confirm'):
        return shared_automatic.confirm(backend, enqueue, read_status)
    if action not in ('prepare', 'update-auto'):
        raise Failure(f'Unknown automatic action: {action}')

    machine_path = getattr(backend, 'machine_path', Path('/etc/cybexos/machine.json'))
    cadence = kwargs.pop('cadence', None)
    if cadence is None:
        cadence = cadence_seconds(machine_path)
        if cadence is None:
            return {'skipped': 'manual'}

    discover = kwargs.pop('discover', None) or (lambda: backend.check_updates(cached=False))
    return shared_automatic.prepare(
        backend,
        enqueue,
        read_status,
        lambda _w: backend.update_status().get('installedIdentity', ''),
        discover=discover,
        is_metered=is_metered,
        now=now,
        cadence=cadence,
        is_held=is_held,
        **kwargs,
    )
