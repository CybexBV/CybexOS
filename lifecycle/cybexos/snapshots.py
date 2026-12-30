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
(`published`), with the content and date GitHub gives for that revision
(`confirm`), on the branch the machine follows, newer than what it has and
tested with the exact release it will run. A list that can't be read, doesn't
verify or has expired means "unknown": the machine says so, and takes what its
release pins.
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

# The newest list this machine has verified, and when it read it. An older one
# could hide that a snapshot was withdrawn, so it is refused; this copy stands
# in while the network is away.
SEEN = 'snapshots-list.json'
# How long that copy may still vouch for a prepared snapshot.
STAND_IN = 3 * 24 * 3600
# When this machine last installed a snapshot, for the weekly schedule.
INSTALLED = 'snapshot-installed.json'
# Snapshots that failed on this machine, so the next one is tried instead.
FAILED = 'failed-snapshots.json'
FAILED_SECONDS = 7 * 24 * 3600
WEEK = 7 * 24 * 3600
# The newest packages that changed nothing on this machine, so they and older
# ones aren't offered (owner's decision, 2026-12-30).
UNCHANGED = 'unchanged-packages.json'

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
    if (not isinstance(record, dict) or set(record) != {'schema', 'kind', 'serial', 'publishedAt', 'expiresAt', 'snapshots'}
            or type(record['schema']) is not int or record['schema'] != 1 or record['kind'] != KIND
            or type(record['serial']) is not int or record['serial'] <= 0
            or not isinstance(record['snapshots'], list)):
        raise Failure('Invalid NixOS package snapshot list')
    if _arch_timestamp(record['publishedAt']) >= _arch_timestamp(record['expiresAt']):
        raise Failure('Invalid NixOS package snapshot list')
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


def verify(data, keys=None, min_serial=0, now=None):
    if not isinstance(data, (bytes, str)) or len(data) > LIMIT:
        raise Failure('Invalid NixOS package snapshot list size')
    record = validate(_verified_payload(data, keys, snapshots=True))
    if record['serial'] < min_serial:
        raise Failure('The NixOS package snapshot list is older than one this computer already read')
    if (time.time() if now is None else now) >= _arch_timestamp(record['expiresAt']):
        raise Failure('The NixOS package snapshot list has expired')
    return record


def last_seen(state):
    """(when, raw list, serial) of the newest list verified here; zeros without one."""
    try:
        seen = read(state / SEEN, {}) or {}
        when, data, serial = seen['at'], seen['list'], seen['serial']
        if type(serial) is int and serial > 0 and isinstance(data, str) and isinstance(when, (int, float)):
            return when, data, serial
    except (Failure, OSError, KeyError, TypeError):
        pass
    return 0, '', 0


def fetch(state, max_age=0, keys=None, now=None):
    """The verified current list, kept as the newest seen."""
    if not active_snapshot_keys(keys):
        raise Failure('The NixOS package snapshot key has not been provisioned')
    _, _, least = last_seen(state)
    data = Fetcher(state / 'cache', max_age).get(URL, limit=LIMIT)
    record = verify(data, keys, least, now)
    atomic(state / SEEN, {'serial': record['serial'], 'at': time.time() if now is None else now,
                          'list': data.decode() if isinstance(data, bytes) else data}, 0o644)
    return record


class Unauthorized(Failure):
    """A prepared snapshot the list no longer vouches for."""


def authorize(state, entry, release, keys=None, now=None):
    """Raise unless the list still vouches for a prepared snapshot.

    Right before it is installed. A list read in the last days stands in while
    this one can't be reached; without that the person connects first.
    """
    now = time.time() if now is None else now
    try:
        record = fetch(state, keys=keys, now=now)
    except Failure as error:
        when, data, serial = last_seen(state)
        if not 0 <= now - when < STAND_IN:
            raise Failure('These NixOS packages could not be checked for problems found since they were prepared. '
                          'Connect to the internet, then install them.') from error
        record = verify(data, keys, serial, now)
    listed = next((item for item in record['snapshots'] if item['rev'] == entry['rev']), None)
    if listed and 'yanked' in listed:
        raise Unauthorized('These NixOS packages were withdrawn after they were prepared '
                           f"({listed['yanked'].rstrip('.')}). Prepare again.")
    if not listed or not understood(listed) or release not in listed['releases']:
        raise Unauthorized('These NixOS packages are too old to install now. Prepare again.')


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


def forget_failure(state, rev):
    known = failed(state)
    if known.pop(rev, None) is not None:
        atomic(state / FAILED, known, 0o644)


def remember_unchanged(state, pin, release, system):
    """`system`, running `release`, stays what it is with these packages."""
    atomic(state / UNCHANGED, {'rev': pin['rev'], 'lastModified': pin['lastModified'], 'release': release, 'system': str(system)}, 0o644)


def unchanged(state, pin, release, system):
    """Whether these packages change nothing on this system: they, or newer ones, were tried."""
    try:
        known = read(state / UNCHANGED, {}) or {}
        return (known['release'] == release and known['system'] == str(system)
                and (known['rev'] == pin['rev'] or pin['lastModified'] < known['lastModified']))
    except (Failure, OSError, KeyError, TypeError):
        return False


def remember_installed(state, rev, now=None):
    atomic(state / INSTALLED, {'rev': rev, 'at': time.time() if now is None else now}, 0o644)


def last_installed(state):
    try:
        when = (read(state / INSTALLED, {}) or {}).get('at')
    except (Failure, OSError, AttributeError):
        return 0
    return when if isinstance(when, (int, float)) and not isinstance(when, bool) else 0


def pick(record, *, chosen, lock, release, pinned=None, nvidia=False, skip=(), installed_at=0, now=None):
    """The snapshot to move to, or None: the release's own packages stay.

    `release` is the Cybex OS version the machine will run with it and
    `pinned` that release's Nixpkgs, which the snapshot must be newer than.
    A release that moves the machine to a later NixOS branch does so with its
    own, fully checked revision; snapshots of that branch follow after it.
    Weekly means a week after the last one installed here, and a week tested.
    """
    if chosen not in ('daily', 'weekly'):
        return None
    now = time.time() if now is None else now
    if chosen == 'weekly' and 0 <= now - installed_at < WEEK:
        return None
    branch = inputs.resolved(lock, 'nixpkgs')['original'].get('ref')
    if pinned is not None and pinned['ref'] != branch:
        return None
    for entry in sorted(record['snapshots'], key=lambda item: item['lastModified'], reverse=True):
        if (not understood(entry) or entry['ref'] != branch or 'yanked' in entry or nvidia and 'nvidia' in entry.get('without', ())
                or release not in entry['releases'] or entry['rev'] in skip
                or not inputs.newer(inputs.pin(entry), lock)
                or pinned is not None and entry['lastModified'] <= pinned['lastModified']):
            continue
        if chosen == 'weekly' and now - _arch_timestamp(entry['testedAt']) < WEEK:
            continue
        return entry
    return None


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


def confirm(entry, found):
    """The revision's own content hash and date are the listed ones.

    Nix takes a source it already has, or finds in a cache, by the lock's
    content hash alone, and only the date keeps a machine from moving back. So
    neither may come from the list: `found` is what `nix flake prefetch` got
    from GitHub for the bare revision.
    """
    locked = found.get('locked') or {}
    if (found.get('hash'), locked.get('lastModified')) != (entry['narHash'], entry['lastModified']):
        raise Failure(f"The listed content of {entry['release']} is not what NixOS published")
    return entry
