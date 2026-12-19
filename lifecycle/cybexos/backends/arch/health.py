"""Read-only Arch Linux system, Btrfs root and desktop health probes."""
from __future__ import annotations

import os
from pathlib import Path
from typing import Any

from ... import health as shared_health
from ... import paths
from ...common import Failure, Runner, read
from . import btrfs


def expected_runtime(
    updater_share: Path,
    *,
    run: Any,
    etc_dir: Path = Path('/etc/cybexos'),
) -> dict[str, Any]:
    """Resolve expected Hyprland runtime version on Arch from metadata or `pacman -Q hyprland`."""
    for candidate in (updater_share / 'desktop-runtime.json', etc_dir / 'desktop-runtime.json'):
        data = read(candidate)
        if isinstance(data, dict) and isinstance(data.get('hyprland'), str) and data['hyprland']:
            return data
    output = run('pacman', '-Q', 'hyprland').strip()
    parts = output.split()
    if len(parts) < 2:
        raise Failure('Installed Hyprland package version is unavailable.')
    raw_version = parts[1].split(':', 1)[-1].split('-', 1)[0]
    for policy_path in (
        updater_share / 'desktop-compatibility.json',
        etc_dir / 'desktop-compatibility.json',
    ):
        policy = read(policy_path)
        if isinstance(policy, dict) and isinstance(policy.get('hyprland'), list):
            series = '.'.join(raw_version.split('.')[:2])
            if series not in policy['hyprland']:
                raise Failure(f'hyprland {raw_version} is outside the reviewed runtime series.')
            break
    return {'hyprland': raw_version}


def conflicts_summary(state: str | Path = Path('/var/lib/cybexos')) -> list[dict[str, Any]]:
    """Return unresolved `/etc/*.cybexos-conflict` entries for `cybex doctor` and status."""
    doc = read(Path(state) / 'etc-conflicts.json', {}) or {}
    if not isinstance(doc, dict) or not isinstance(doc.get('conflicts'), list):
        return []
    return [item for item in doc['conflicts'] if isinstance(item, dict)]


def check(
    mode: str = 'system',
    *,
    preexisting: tuple[str, ...] = (),
    run: Any = None,
    declaration: dict[str, Any] | None = None,
    runtime: str | Path = Path('/run/user'),
    mountinfo_path: str | Path = '/proc/self/mountinfo',
    expected_root_id: str | None = None,
    share_dir: str | Path | None = None,
    etc_dir: str | Path = Path('/etc/cybexos'),
) -> dict[str, Any]:
    """Run read-only Arch system, Btrfs root subvolume, and Hyprland + Quickshell checks."""
    runner = run or Runner()
    etc_path = Path(etc_dir)
    decl = read(etc_path / 'health-services.json') if declaration is None else declaration
    runtime_path = Path(runtime)

    if mode == 'baseline':
        return shared_health.baseline(
            runner, decl, shared_health.desktop_sessions(runner, runtime_path),
        )
    if mode == 'report':
        return shared_health.reported(
            runner, decl, shared_health.desktop_sessions(runner, runtime_path),
        )
    if mode == 'system':
        shared_health.system_services(runner, decl, set(preexisting))
        active_id = btrfs.active_root_id(mountinfo_path=mountinfo_path, run=runner)
        if expected_root_id is not None and active_id != expected_root_id:
            raise Failure(
                f'Booted Btrfs root snapshot "{active_id}" does not match expected '
                f'"{expected_root_id}".'
            )
        return {'ok': True, 'activeRootId': active_id}
    if mode in ('desktop', 'desktop-required'):
        sessions = shared_health.desktop_sessions(runner, runtime_path)
        resolved_share = Path(
            share_dir
            or os.environ.get('CYBEXOS_UPDATER_SHARE')
            or paths.share_dir('arch')
        )
        guard = str(resolved_share / 'lib/quickshell-live')
        expected = (
            expected_runtime(resolved_share, run=runner, etc_dir=etc_path)
            if mode == 'desktop-required' else None
        )
        for _, prefix in sessions:
            shared_health.user_services(prefix, runner, decl, set(preexisting))
            shared_health.desktop(prefix, runner, guard, expected)
        if not sessions and mode == 'desktop-required':
            raise Failure(
                'No authenticated Cybex OS desktop session. Sign in before confirming.'
            )
        return {'ok': True, 'sessions': len(sessions)}
    raise Failure('Unknown health mode: ' + mode)
