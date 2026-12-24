"""NixOS package snapshots tested with Cybex OS between two of its releases.

NixOS moves its channel (nixos-26.11) forward almost every day, to a revision
its build farm built and cached. A daily workflow tries each new one with the
Cybex OS releases machines run (release/nixpkgs-snapshot) and adds those that
pass to one signed list on download.cybex.net. A machine takes its packages
from that list on its own schedule (`cybex update packages`), so they no
longer wait for the next Cybex OS release (owner's decision, 2026-12-24;
docs/updates.md#nixos-packages-on-their-own-schedule).

The list's signing key lives online with that workflow, so the list alone
decides little: a snapshot must also be one NixOS itself published
(`published`), on the branch the machine follows, newer than what it has and
tested with the exact release it will run. A list that can't be read or
verified means "unknown": the machine then takes what its release pins.
"""
import re
import time

from . import inputs
from .common import Failure, atomic, read
from .trust import FOREVER, UPDATES_BASE, Fetcher, _arch_timestamp, _verified_payload, active_snapshot_keys, version

URL = f'{UPDATES_BASE}/snapshots/nixpkgs.json'
KIND = 'nixpkgs-snapshots'
LIMIT = 1024 * 1024
# Where NixOS publishes each channel release, with the revision it was built from.
NIXOS_HOSTS = {'releases.nixos.org'}
NIXOS_BASE = 'https://releases.nixos.org/nixos'

# The highest list serial this machine has accepted: an older list again
# could hide that a snapshot was withdrawn.
SERIAL = 'snapshots-serial.json'
# Snapshots that failed on this machine, so the next one is tried instead.
FAILED = 'failed-snapshots.json'
FAILED_SECONDS = 7 * 24 * 3600
WEEK = 7 * 24 * 3600

ENTRY = {'rev', 'narHash', 'lastModified', 'ref', 'release', 'testedAt', 'releases'}
# What a snapshot may be tested without: machines that have it wait for the next one.
WITHOUT = {'nvidia'}


def understood(entry):
    """Whether this updater knows everything an entry says about itself.

    A later list may say more, such as other hardware a snapshot doesn't fit.
    An older updater then passes that snapshot over, never the whole list.
    """
    return not set(entry) - ENTRY - {'yanked', 'without'} and set(entry.get('without', ())) <= WITHOUT


def validate(record):
    """The signed list's own shape: every entry complete, whatever else it says."""
    if (not isinstance(record, dict) or set(record) != {'schema', 'kind', 'serial', 'publishedAt', 'snapshots'}
            or type(record['schema']) is not int or record['schema'] != 1 or record['kind'] != KIND
            or type(record['serial']) is not int or record['serial'] <= 0
            or not isinstance(record['snapshots'], list)):
        raise Failure('Invalid NixOS package snapshot list')
    _arch_timestamp(record['publishedAt'])
    seen = set()
    for entry in record['snapshots']:
        if not isinstance(entry, dict) or not ENTRY <= set(entry):
            raise Failure('Invalid NixOS package snapshot')
        inputs.pin(entry)
        channel = re.fullmatch(r'nixos-([0-9]{2}\.(?:05|11))\.[0-9]+\.([0-9a-f]{12})', entry['release']
                               if isinstance(entry['release'], str) else '')
        if not channel or entry['ref'] != 'nixos-' + channel[1] or not entry['rev'].startswith(channel[2]):
            raise Failure('A NixOS package snapshot does not match its channel release')
        if (not isinstance(entry['releases'], list) or not entry['releases']
                or 'yanked' in entry and (not isinstance(entry['yanked'], str) or not entry['yanked'].strip())
                or 'without' in entry and (not isinstance(entry['without'], list) or not entry['without']
                                           or not all(isinstance(name, str) for name in entry['without']))
                or entry['rev'] in seen):
            raise Failure('Invalid NixOS package snapshot')
        for item in entry['releases']:
            version(item)
        _arch_timestamp(entry['testedAt'])
        seen.add(entry['rev'])
    return record


def verify(data, keys=None, min_serial=0):
    if not isinstance(data, (bytes, str)) or len(data) > LIMIT:
        raise Failure('Invalid NixOS package snapshot list size')
    record = validate(_verified_payload(data, keys, snapshots=True))
    if record['serial'] < min_serial:
        raise Failure('The NixOS package snapshot list is older than one this computer already read')
    return record


def fetch(state, max_age=0, keys=None):
    """The verified list. Remembers its serial, so an older one is refused later."""
    if not active_snapshot_keys(keys):
        raise Failure('The NixOS package snapshot key has not been provisioned')
    seen = read(state / SERIAL, {}) or {}
    least = seen.get('serial') if isinstance(seen, dict) else 0
    least = least if type(least) is int and least > 0 else 0
    record = verify(Fetcher(state / 'cache', max_age).get(URL, limit=LIMIT), keys, least)
    if record['serial'] > least:
        atomic(state / SERIAL, {'serial': record['serial']}, 0o644)
    return record


def failed(state, now=None):
    """Snapshots that recently failed here: revision -> when."""
    try:
        known = read(state / FAILED, {}) or {}
    except Failure:
        return {}
    now = time.time() if now is None else now
    return {rev: when for rev, when in known.items() if isinstance(when, (int, float)) and not isinstance(when, bool)
            and 0 <= now - when < FAILED_SECONDS} if isinstance(known, dict) else {}


def remember_failure(state, rev, now=None):
    now = time.time() if now is None else now
    atomic(state / FAILED, failed(state, now) | {rev: now}, 0o644)


def pick(record, *, chosen, lock, release, pinned=None, nvidia=False, skip=(), now=None):
    """The snapshot to move to, or None: the release's own packages stay.

    `release` is the Cybex OS version the machine will run with it and
    `pinned` that release's Nixpkgs, which the snapshot must be newer than.
    A release that moves the machine to a later NixOS branch does so with its
    own, fully checked revision; snapshots of that branch follow after it.
    """
    if chosen not in ('daily', 'weekly'):
        return None
    now = time.time() if now is None else now
    installed = inputs.identity(lock, 'nixpkgs')
    branch = inputs.resolved(lock, 'nixpkgs')['original'].get('ref')
    if pinned is not None and pinned['ref'] != branch:
        return None
    for entry in sorted(record['snapshots'], key=lambda item: item['lastModified'], reverse=True):
        if (not understood(entry) or entry['ref'] != branch or 'yanked' in entry or nvidia and 'nvidia' in entry.get('without', ())
                or release not in entry['releases'] or entry['rev'] in skip
                or not inputs.newer(inputs.pin(entry), lock)
                or pinned is not None and entry['lastModified'] <= pinned['lastModified']):
            continue
        if chosen == 'weekly' and (now - _arch_timestamp(entry['testedAt']) < WEEK
                                   or entry['lastModified'] - installed['lastModified'] < WEEK):
            continue
        return entry
    return None


def withdrawn(record, rev):
    """Why a snapshot was withdrawn, or None."""
    return next((entry['yanked'] for entry in record['snapshots'] if entry['rev'] == rev and 'yanked' in entry), None)


def published(entry, fetcher):
    """NixOS itself names this revision as that channel release.

    A revision hash alone is no proof: GitHub serves commits of anyone's fork
    of Nixpkgs under NixOS/nixpkgs too. This record never changes, so one
    answer lasts.
    """
    branch = entry['ref'].removeprefix('nixos-')
    data = fetcher.get(f"{NIXOS_BASE}/{branch}/{entry['release']}/git-revision", limit=256, accept='*/*', max_age=FOREVER)
    if data.decode('ascii', 'replace').strip() != entry['rev']:
        raise Failure(f"NixOS did not publish {entry['release']} from this revision")
    return entry
