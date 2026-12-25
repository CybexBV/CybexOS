"""Background preparation and post-restart confirmation of system updates.

Both run as root from fixed system units the signed-in desktop may start.
They take no input: each reads the machine policy and the updater's own state,
then submits an ordinary supervised request or does nothing. Preparation
downloads and builds. Only verified app updates that need no restart may also
install, with prior administrator consent.
"""
import hashlib
import json
from pathlib import Path
import re
import subprocess
import time

from .common import Failure, atomic, read
from . import paths, prebuilt
from .trust import version

POLICY = 'update-automatic.json'
LAST_RUN = 'update-automatic-run.json'
DEFAULTS = {'prepare': True, 'apps': False, 'confirm': True}
# A failed automatic preparation of the same target is retried at most daily.
RETRY_SECONDS = 24 * 3600
# Default background update cadence per OS base.
NIXOS_CADENCE_SECONDS = 6 * 3600
ARCH_CADENCE_SECONDS = 7 * 24 * 3600
# Tolerance subtracted from >=24h cadences so RandomizedDelaySec=2h does not skip runs.
CADENCE_JITTER_SECONDS = 3 * 3600
# A prepared update is prepared again for newer apps alone, and on Arch for
# newer packages alone, only once it is this old, so a review doesn't keep
# being rebuilt. A new Cybex OS release replaces it straight away.
OUTDATED_SECONDS = 3 * 24 * 3600
# NixOS packages come almost daily (snapshots.py): one that waits for its
# review is brought up to date once a day.
OUTDATED_PACKAGES_SECONDS = 24 * 3600
# The requests background preparation submitted, newest last; their previews
# may take in every available source, the person's own keep their sources.
REMEMBERED = 8
SOURCES = {'upstream': ('upstream',), 'cybexos': ('cybexos',), 'both': ('upstream', 'cybexos'), 'apps': ('apps',)}


def policy(state=Path('/var/lib/cybexos')):
    """Defaults apply when no choice was made; an unreadable choice disables."""
    try:
        value = read(Path(state) / POLICY, {})
    except (Failure, OSError):
        value = None
    if not isinstance(value, dict) or any(not isinstance(value.get(key, True), bool) for key in DEFAULTS):
        return {key: False for key in DEFAULTS}
    return {key: value.get(key, default) for key, default in DEFAULTS.items()}


def choose(state, name, enabled):
    if name not in DEFAULTS or not isinstance(enabled, bool):
        raise Failure('Invalid automatic update choice')
    value = policy(state) | {name: enabled}
    atomic(Path(state) / POLICY, value, 0o644)
    return value


def metered(run=subprocess.run):
    """NetworkManager's metered guess; unknown or unavailable is not metered."""
    try:
        result = run(['busctl', 'get-property', 'org.freedesktop.NetworkManager',
                      '/org/freedesktop/NetworkManager', 'org.freedesktop.NetworkManager', 'Metered'],
                     capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.SubprocessError):
        return False
    match = re.fullmatch(r'u ([0-9]+)\s*', result.stdout or '') if result.returncode == 0 else None
    # NM_METERED_YES and NM_METERED_GUESS_YES.
    return bool(match) and int(match[1]) in (1, 3)


def default_cadence(base=None):
    """Default background update cadence in seconds (weekly on Arch, 6h on NixOS)."""
    resolved = paths.os_base() if base is None else base
    return ARCH_CADENCE_SECONDS if resolved == 'arch' else NIXOS_CADENCE_SECONDS


def held_flag(record):
    """Whether a discovery or status record declares an active update hold."""
    if not isinstance(record, dict):
        return False
    value = record.get('hold')
    if isinstance(value, bool):
        return value
    if isinstance(value, dict):
        active = value.get('active', True)
        return bool(active and (value.get('reason') or active is True))
    return isinstance(value, str) and bool(value.strip())


def target(config, discovery):
    sources = {name: (discovery.get(name) or {}).get('available')
               if (discovery.get(name) or {}).get('state') == 'available' else None
               for name in ('upstream', 'cybexos')}
    apps = discovery.get('apps') or {}
    apps_available = apps.get('available') if apps.get('state') == 'available' else None
    scope = 'both' if all(sources.values()) else 'upstream' if sources['upstream'] else 'cybexos' if sources['cybexos'] else ''
    # The release's Nixpkgs revision couldn't be read (GitHub's rate limit):
    # preparing both still takes it from the release's own source, where
    # the release alone would leave the new packages for a second review.
    if scope == 'cybexos' and (discovery.get('upstream') or {}).get('state') == 'unreachable':
        scope = 'both'
    if not scope and apps_available:
        scope = 'apps'
    devices = (discovery.get('firmware') or {}).get('devices', [])
    if not scope and devices:
        scope = 'firmware'
    if not scope and (discovery.get('arch') or {}).get('state') == 'available':
        supplied_scope = discovery.get('scope')
        scope = supplied_scope if isinstance(supplied_scope, str) and supplied_scope else 'both'
    supplied_identity = discovery.get('targetIdentity')
    if isinstance(supplied_identity, str) and supplied_identity:
        if not scope and isinstance(discovery.get('scope'), str) and discovery.get('scope'):
            scope = discovery['scope']
        return scope, supplied_identity
    payload = {'config': config, **sources, 'firmware': devices}
    if apps_available:
        payload['apps'] = apps_available
    if (discovery.get('arch') or {}).get('state') == 'available':
        payload['arch'] = discovery['arch'].get('available')
    identity = hashlib.sha256(json.dumps(payload, sort_keys=True).encode()).hexdigest()
    return scope, identity


def alone(discovery):
    """The discovery with its app updates only, when a system update came along; else None."""
    if ((discovery.get('apps') or {}).get('state') != 'available'
            or not any((discovery.get(name) or {}).get('state') == 'available' for name in ('upstream', 'cybexos'))):
        return None
    return discovery | {name: (discovery.get(name) or {}) | {'state': 'left-out'} for name in ('upstream', 'cybexos')} | {'firmware': {}}


def later(available, prepared):
    try:
        return version(available) > version(prepared)
    except Failure:
        return False


def refresh(current, discovery, automatic, now):
    """The discovery a prepared update is prepared again for, or None.

    A newer Cybex OS release replaces the prepared update; newer NixOS
    packages alone do once it is a day old (OUTDATED_PACKAGES_SECONDS). A preview the person
    prepared keeps its sources (they may have left one out); one background
    preparation made takes in every available source.
    """
    wanted = (('upstream', 'cybexos', 'apps') if current.get('requestId') in automatic
              else SOURCES.get(current.get('scope'), ()))
    vendor, upstream, apps = discovery.get('cybexos') or {}, discovery.get('upstream') or {}, discovery.get('apps') or {}
    release = ('cybexos' in wanted and vendor.get('state') == 'available'
               and later(vendor.get('available'), current.get('availableVersion')))
    prepared_at = current.get('finishedAt') or current.get('updatedAt') or now
    is_arch_target = current.get('base') == 'arch' or 'arch' in discovery
    if is_arch_target:
        staged_upstream = ((current.get('inputs') or {}).get('arch') or {}).get('snapshot')
        if not staged_upstream:
            for comp in (current.get('highlights') or {}).get('components') or []:
                if isinstance(comp, dict) and comp.get('id') == 'arch' and comp.get('after'):
                    staged_upstream = comp['after']
                    break
    else:
        staged_upstream = ((current.get('inputs') or {}).get('nixpkgs') or {}).get('rev')
    packages = ('upstream' in wanted and upstream.get('state') == 'available'
                and upstream.get('available') != staged_upstream
                and now - prepared_at >= (OUTDATED_SECONDS if is_arch_target else OUTDATED_PACKAGES_SECONDS))
    app_updates = ('apps' in wanted and apps.get('state') == 'available'
                   and apps.get('available') != (current.get('appUpdates') or '')
                   and now - prepared_at >= OUTDATED_SECONDS)
    if not (release or packages or app_updates):
        return None
    return discovery | {name: (discovery.get(name) or {}) | {'state': 'left-out'}
                        for name in ('upstream', 'cybexos', 'apps') if name not in wanted}


def prepare(engine, enqueue, status, config_digest, discover=None, is_metered=metered,
            now=time.time, *, target_fn=None, cadence=None, is_held=None):
    """Submit one preparation per available target; never repeat a reviewed one.

    A prepared update is prepared again when a newer release (or, after a
    while, newer packages) would supersede it, so updates arrive together
    instead of one restart each. It stays installable until the new one is.
    """
    state = engine.state
    if not policy(state)['prepare']:
        return {'skipped': 'disabled'}
    current = status()
    if (current.get('firmware') or {}).get('needsReboot'):
        return {'skipped': 'restart'}
    last = read(state / LAST_RUN, {}) or {}
    own_failure = (current.get('state') in ('failed', 'interrupted') and last.get('requestId')
                   and current.get('requestId') == last.get('requestId'))
    prebuilt_held = prebuilt.held(current) and current.get('changeKind') == 'update'
    status_held = held_flag(current) or (is_held is not None and bool(is_held(current)))
    held = prebuilt_held or status_held
    prepared = (current.get('state') == 'ready' and current.get('changeKind') == 'update'
                and current.get('scope') in SOURCES)
    # Anything else in progress, awaiting review/restart or needing attention
    # belongs to the person. Their own failures are dismissed in the app.
    if current.get('state', 'idle') not in ('idle', 'done') and not own_failure and not held and not prepared:
        return {'skipped': current.get('state')}
    if (current.get('request') or {}).get('state') in ('queued', 'running', 'unknown'):
        return {'skipped': 'request'}
    default_wait = ARCH_CADENCE_SECONDS if paths.is_arch() else 0
    effective_cadence = default_wait if cadence is None else cadence
    jitter = CADENCE_JITTER_SECONDS if effective_cadence >= 24 * 3600 else 0
    if (effective_cadence and last.get('at') and not own_failure and not held and not prepared
            and now() - last.get('at', 0) < effective_cadence - jitter):
        return {'skipped': 'cadence'}
    if is_metered():
        return {'skipped': 'metered'}
    discovery = (discover or engine.check)()
    if held_flag(discovery) or (is_held is not None and bool(is_held(discovery))):
        return {'skipped': 'held'}
    configuration = (config_digest(getattr(engine, 'working', None))
                     if config_digest is not None else '')
    if prepared:
        discovery = refresh(current, discovery, submitted(last), now())
        if discovery is None:
            return {'skipped': 'ready'}
    resolve_target = target_fn or getattr(engine, 'target_identity', None) or target
    if not prepared and policy(state).get('apps') and alone(discovery):
        # Apps that may install themselves go first. Together with a system
        # update, almost every day, they would wait for that one's review.
        scope, identity = resolve_target(configuration, alone(discovery))
        if scope == 'apps' and last.get('apps') != identity:
            return submit(state, enqueue, last, scope, identity, now, apps=identity)
    scope, identity = resolve_target(configuration, discovery)
    if not scope:
        return {'skipped': 'current'}
    if prepared:
        # Preparing again failed and left the prepared update in place:
        # the same newer set is tried again at most daily.
        if last.get('target') == identity and now() - last.get('at', 0) < RETRY_SECONDS:
            return {'skipped': 'prepared'}
        return submit(state, enqueue, last, scope, identity, now)
    # An unavailable package is safe to check again without dismissing the
    # result. Retry changed sources/configuration promptly, the same candidate
    # at most daily, including a hold first encountered by a manual request.
    if prebuilt_held and prebuilt.hold_target(current, discovery) != 'changed':
        changed_config = current.get('baseline') and current['baseline'] != configuration
        if not changed_config and now() - current.get('finishedAt', now()) < RETRY_SECONDS:
            return {'skipped': 'waiting'}
    hold_cleared = status_held and not prebuilt_held
    if last.get('target') == identity and not (
            hold_cleared or ((own_failure or held) and now() - last.get('at', 0) >= RETRY_SECONDS)):
        return {'skipped': 'prepared'}
    return submit(state, enqueue, last, scope, identity, now)


def submitted(last):
    """Requests background preparation submitted; a record from before the list names one."""
    values = last.get('requests') if isinstance(last.get('requests'), list) else [last.get('requestId')]
    return [value for value in values if isinstance(value, str) and value]


def submit(state, enqueue, last, scope, identity, now, apps=None):
    # `apps` names the app updates that had their turn alone: once each.
    accepted = enqueue(state, 'stage', [scope])
    requests = submitted(last)[-(REMEMBERED - 1):]
    atomic(state / LAST_RUN, {'target': identity, 'scope': scope, 'requestId': accepted['requestId'],
                              'requests': requests + [accepted['requestId']], 'at': now(),
                              'apps': apps or last.get('apps')}, 0o644)
    return accepted | {'scope': scope}


def confirm(engine, enqueue, status):
    """Confirm a trial boot from the signed-in desktop; health still decides."""
    if not policy(engine.state)['confirm']:
        return {'skipped': 'disabled'}
    current = status()
    if current.get('state') != 'awaiting-login':
        return {'skipped': current.get('state')}
    if (current.get('request') or {}).get('state') in ('queued', 'running', 'unknown'):
        return {'skipped': 'request'}
    return enqueue(engine.state, 'confirm', [])
