"""Release discovery. Signed channel manifests on download.cybex.net are the trust root.

A Cybex OS release is listed in an Ed25519-signed channel manifest
(channels/stable.json or channels/beta.json) on download.cybex.net. Machines
verify the manifest against pinned public keys before reading any release
metadata, and verify downloaded release archives against the manifest's content
hash (narHash) and the release's own VERSION and compatibility declarations.
No GitHub API calls, credentials, Nix evaluation or privilege escalation here.
"""
import base64
import binascii
import hashlib
import json
import math
import os
from pathlib import Path
import re
import stat
import subprocess
import tempfile
import time
from urllib.parse import urlsplit

from .common import Failure, atomic, parse, read


def __getattr__(name):
    # Lazy-load urllib.request/urllib.error/http.client on first network call
    # (or test patch('cybexos.trust.urllib.request.urlopen')), so cached checks
    # and status reads never pay ~30 ms importing http.client + ssl + email.
    if name == 'urllib':
        import urllib
        import urllib.error
        import urllib.request
        globals()['urllib'] = urllib
        return urllib
    if name == 'http':
        import http.client
        globals()['http'] = http
        return http
    raise AttributeError(f'module {__name__!r} has no attribute {name!r}')

API = 1
REPO = 'CybexBV/CybexOS'
# Earlier names of REPO. Installed machines that were installed or last updated
# from a former name are accepted and rewritten to REPO on their next Cybex OS update.
FORMER_REPOS = ('CybexHQ/CybexOS',)
UPDATES_BASE = 'https://download.cybex.net/cybexos'
CHANNELS_BASE = f'{UPDATES_BASE}/channels'
SRC_BASE = f'{UPDATES_BASE}/src'
HOSTS = {'download.cybex.net'}
TRUSTED_KEYS = {
    'cybexos-release-1': (
        '-----BEGIN PUBLIC KEY-----\n'
        'MCowBQYDK2VwAyEAH3Hw0M4Epnv0BATKi0mtwAaqghaoHZC2GViIdHxkk+c=\n'
        '-----END PUBLIC KEY-----\n'
    ),
}
# Ship the public half with the updater once the canary signer is provisioned.
# An unprovisioned build must never fall back to a release key for holds.
ARCH_CANARY_KEY_ID = 'arch-canary-1'
ARCH_CANARY_KEYS = {}
_canary_pin = Path(__file__).with_name('arch-canary-1.pub')
if _canary_pin.is_file():
    ARCH_CANARY_KEYS[ARCH_CANARY_KEY_ID] = _canary_pin.read_text()
# The list of NixOS package snapshots a daily workflow tested has a signer of
# its own too (snapshots.py). It lives with that workflow, online, so it may
# sign nothing else: never a release, a channel or an Arch hold.
SNAPSHOT_KEY_ID = 'nixpkgs-snapshots-1'
SNAPSHOT_KEYS = {}
_snapshot_pin = Path(__file__).with_name('nixpkgs-snapshots-1.pub')
if _snapshot_pin.is_file():
    SNAPSHOT_KEYS[SNAPSHOT_KEY_ID] = _snapshot_pin.read_text()
# Ephemeral root-only key override on /run tmpfs (used by upgrade qualification
# in disposable VMs; cleared automatically on every reboot).
RUNTIME_KEYS_PATH = Path('/run/cybexos/trust-keys.json')
SEMVER = re.compile(r'^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-(beta|rc)\.([1-9][0-9]*))?$')
COMPATIBILITY = {'schema', 'configurationApi', 'pluginApi', 'minUpdater', 'architectures', 'nixos'}


class EndpointNotFound(Failure):
    """An HTTP 404, distinguished from network failures."""


class ArchHoldStaleFailure(Failure):
    """A required Arch canary hold record is missing/404 or has expired."""


class NoPublishedRelease(Failure):
    """No release has been published for this channel yet."""


class AheadOfChannel(Failure):
    """This machine runs a newer version than its channel's newest release.

    It is on a beta release and now follows stable, or its release was
    withdrawn. It is never moved back: Cybex OS updates resume once the
    channel publishes a newer version. Explicit generation rollback is separate.
    """

    def __init__(self, channel, installed, newest):
        super().__init__(f'Cybex OS {installed} is newer than the newest {channel} release ({newest}). '
                         f'Cybex OS updates resume with the next {channel} release after {installed}.')
        self.channel, self.installed, self.newest = channel, installed, newest


def version(value):
    match = SEMVER.fullmatch(value) if isinstance(value, str) else None
    if not match:
        raise Failure('Invalid semantic release version')
    a, b, c, pre, number = match.groups()
    return int(a), int(b), int(c), {'beta': 0, 'rc': 1, None: 2}[pre], int(number or 0)


def https(url, hosts):
    p = urlsplit(url)
    if p.scheme != 'https' or p.hostname not in hosts or p.username or p.password or p.fragment:
        raise Failure('Release URL is outside the trusted update endpoints')
    return url


# Background checks the desktop makes on its own reuse a recent manifest for a
# short window (CHECK_MAX_AGE); a check someone asks for, and every update,
# revalidates immediately via ETag / If-None-Match.
CHECK_MAX_AGE = 15 * 60
# What a URL naming an exact commit returns never changes.
FOREVER = math.inf
MANIFEST_LIMIT = 8 * 1024 * 1024
# The most of a release's notes an update shows.
NOTES_LIMIT = 100000


def _load_key_map(path):
    try:
        data = parse(Path(path).read_bytes())
    except (OSError, Failure) as error:
        raise Failure('Release trust key override is invalid') from error
    if (not isinstance(data, dict) or not data
            or any(not isinstance(k, str) or not k or not isinstance(v, str) or 'BEGIN PUBLIC KEY' not in v
                   for k, v in data.items())):
        raise Failure('Release trust key override is invalid')
    return data


def _root_owned_safe(path):
    """True only when `path` and its parent exist, are not symlinks, are owned
    by root, and cannot be modified by non-root users."""
    try:
        parent = path.parent
        pstat = os.lstat(parent)
        fstat = os.lstat(path)
    except OSError:
        return False
    return (stat.S_ISDIR(pstat.st_mode) and pstat.st_uid == 0 and (pstat.st_mode & 0o022) == 0
            and stat.S_ISREG(fstat.st_mode) and fstat.st_uid == 0 and (fstat.st_mode & 0o022) == 0)


def trusted_keys(override=None):
    """Pinned Ed25519 public keys trusted to sign Cybex OS channel manifests."""
    if override is not None:
        if (not isinstance(override, dict) or not override
                or any(not isinstance(k, str) or not k or not isinstance(v, str) for k, v in override.items())):
            raise Failure('Invalid release trust keys')
        return dict(override)
    env_path = os.environ.get('CYBEXOS_TRUST_KEYS')
    if env_path:
        return _load_key_map(env_path)
    if _root_owned_safe(RUNTIME_KEYS_PATH):
        return _load_key_map(RUNTIME_KEYS_PATH)
    return dict(TRUSTED_KEYS)


def _single_purpose_key(key_id, pinned, keys=None):
    """`{key_id: pem}` for a signer that may sign one kind of record, or `{}`."""
    if keys is not None:
        found = trusted_keys(keys) if keys else {}
    elif _root_owned_safe(RUNTIME_KEYS_PATH):
        found = _load_key_map(RUNTIME_KEYS_PATH)
    elif os.environ.get('CYBEXOS_TRUST_KEYS'):
        found = _load_key_map(os.environ['CYBEXOS_TRUST_KEYS'])
    else:
        found = pinned
    return {key_id: found[key_id]} if key_id in found else {}


def active_arch_canary_keys(keys=None):
    """Return the active Arch canary public key mapping (`{ARCH_CANARY_KEY_ID: pem}` or `{}`)."""
    return _single_purpose_key(ARCH_CANARY_KEY_ID, ARCH_CANARY_KEYS, keys)


def active_snapshot_keys(keys=None):
    """The same for the signer of the tested NixOS package snapshots."""
    return _single_purpose_key(SNAPSHOT_KEY_ID, SNAPSHOT_KEYS, keys)


def sign_payload(payload_bytes, private_key_path):
    """Sign raw bytes with an Ed25519 private key PEM using openssl pkeyutl."""
    with tempfile.TemporaryDirectory(prefix='cybexos-sign-') as directory:
        root = Path(directory)
        msg_path, sig_path = root / 'payload', root / 'sig'
        msg_path.write_bytes(payload_bytes)
        result = subprocess.run(
            ['openssl', 'pkeyutl', '-sign', '-inkey', str(private_key_path), '-rawin',
             '-in', str(msg_path), '-out', str(sig_path)],
            capture_output=True, text=True, timeout=30,
        )
        if result.returncode != 0:
            raise Failure('Could not sign release manifest: ' + (result.stderr or result.stdout).strip())
        return base64.b64encode(sig_path.read_bytes()).decode('ascii')


def verify_signature(payload_bytes, signature_b64, public_key_pem):
    """Verify a base64 Ed25519 signature against a PEM public key."""
    if not isinstance(signature_b64, str) or not signature_b64:
        raise Failure('Release manifest signature is missing or invalid')
    try:
        signature = base64.b64decode(signature_b64, validate=True)
    except (binascii.Error, ValueError) as error:
        raise Failure('Release manifest signature is malformed') from error
    if len(signature) != 64:
        raise Failure('Release manifest signature has an invalid length')
    with tempfile.TemporaryDirectory(prefix='cybexos-verify-') as directory:
        root = Path(directory)
        key_path, msg_path, sig_path = root / 'pub.pem', root / 'payload', root / 'sig'
        key_path.write_text(public_key_pem)
        msg_path.write_bytes(payload_bytes)
        sig_path.write_bytes(signature)
        try:
            result = subprocess.run(
                ['openssl', 'pkeyutl', '-verify', '-pubin', '-inkey', str(key_path), '-rawin',
                 '-in', str(msg_path), '-sigfile', str(sig_path)],
                capture_output=True, text=True, timeout=30,
            )
        except (OSError, subprocess.SubprocessError) as error:
            raise Failure('Release manifest signature could not be checked') from error
        if result.returncode != 0:
            raise Failure('Release manifest signature is invalid')


def sign_manifest(manifest, key_id, private_key_path):
    """Encode and sign a channel manifest into its wire envelope JSON bytes."""
    if key_id == ARCH_CANARY_KEY_ID:
        _validate_arch_hold(manifest, manifest.get('channel') if isinstance(manifest, dict) else None)
    payload = json.dumps(manifest, sort_keys=True, separators=(',', ':'), ensure_ascii=False)
    signature = sign_payload(payload.encode('utf-8'), private_key_path)
    envelope = {'schema': 1, 'keyId': key_id, 'signature': signature, 'payload': payload}
    return (json.dumps(envelope, indent=2, ensure_ascii=False) + '\n').encode('utf-8')


def _verified_payload(data, keys, *, canary=False, snapshots=False):
    envelope = parse(data)
    if not isinstance(envelope, dict) or set(envelope) != {'schema', 'keyId', 'signature', 'payload'}:
        raise Failure('Invalid signed release manifest envelope')
    if type(envelope['schema']) is not int or envelope['schema'] != 1:
        raise Failure('Unsupported release manifest envelope schema')
    key_id = envelope['keyId']
    if (key_id == ARCH_CANARY_KEY_ID) != canary or (key_id == SNAPSHOT_KEY_ID) != snapshots:
        raise Failure('Signing key is not authorized for this record')
    if canary:
        if keys is None:
            key_map = active_arch_canary_keys(None)
        elif isinstance(keys, dict) and not keys:
            key_map = {}
        else:
            key_map = trusted_keys(keys)
    elif snapshots:
        key_map = active_snapshot_keys(keys)
        if not key_map:
            raise Failure('The NixOS package snapshot key has not been provisioned')
    else:
        key_map = trusted_keys(keys)
    if canary and ARCH_CANARY_KEY_ID not in key_map:
        raise Failure('The Arch canary public key has not been provisioned')
    if not isinstance(key_id, str) or key_id not in key_map:
        raise Failure('Release manifest was signed with an unknown key')
    payload_text = envelope['payload']
    if not isinstance(payload_text, str) or not payload_text:
        raise Failure('Release manifest payload is empty')
    verify_signature(payload_text.encode('utf-8'), envelope['signature'], key_map[key_id])
    return parse(payload_text)


def verify_manifest(data, expected_channel, keys=None):
    """Verify a signed channel manifest envelope and return its parsed payload."""
    manifest = _verified_payload(data, keys)
    if (not isinstance(manifest, dict) or type(manifest.get('schema')) is not int or manifest.get('schema') != 1
            or manifest.get('channel') != expected_channel or not isinstance(manifest.get('releases'), list)):
        raise Failure('Invalid release channel manifest')
    return manifest


ARCH_BASE = 'https://download.cybex.net/arch'
ARCH_FIELDS = {
    'schema', 'channel', 'serial', 'publishedAt', 'expiresAt', 'hold', 'holdReason',
    'repoUrl', 'dbSha256', 'dbSigSha256', 'packages',
}


def _arch_timestamp(value):
    import datetime
    try:
        return datetime.datetime.strptime(value, '%Y-%m-%dT%H:%M:%SZ').replace(
            tzinfo=datetime.UTC).timestamp()
    except (TypeError, ValueError, OverflowError) as error:
        raise Failure('Invalid Arch manifest timestamp') from error


def _arch_hash(value):
    return isinstance(value, str) and re.fullmatch('[a-f0-9]{64}', value)


ARCH_SNAPSHOT_URL_RE = re.compile(
    r'https://archive\.archlinux\.org/repos/([0-9]{4})/([0-9]{2})/([0-9]{2})/\$repo/os/\$arch'
)


def arch_snapshot_date(url):
    """Extract 'YYYY-MM-DD' from a verified Arch Linux Archive snapshot URL, else None."""
    if not isinstance(url, str):
        return None
    match = ARCH_SNAPSHOT_URL_RE.fullmatch(url)
    if not match:
        return None
    date_str = f'{match[1]}-{match[2]}-{match[3]}'
    try:
        _arch_timestamp(date_str + 'T00:00:00Z')
    except Failure:
        return None
    return date_str


def verify_arch_manifest(data, *, channel, now=None, min_serial=0, keys=TRUSTED_KEYS,
                         require_db_sig=True):
    """Authenticate the channel before trusting its hold flag, generation or hashes."""
    if keys is TRUSTED_KEYS or keys is None:
        if _root_owned_safe(RUNTIME_KEYS_PATH):
            keys = _load_key_map(RUNTIME_KEYS_PATH)
        elif os.environ.get('CYBEXOS_TRUST_KEYS'):
            keys = None
    manifest = _arch_publication(data, channel=channel, keys=keys, require_db_sig=require_db_sig)
    _arch_freshness(manifest, 'publishedAt', now, min_serial)
    return manifest


def _arch_freshness(manifest, timestamp, now, min_serial, *, hold=False):
    if type(min_serial) is not int or min_serial < 0 or manifest['serial'] < min_serial:
        raise Failure('Invalid Arch manifest serial or rollback')
    when = time.time() if now is None else now
    if hasattr(when, 'timestamp'):
        when = when.timestamp()
    published = _arch_timestamp(manifest[timestamp])
    expires = _arch_timestamp(manifest['expiresAt'])
    if hold and when >= expires:
        raise ArchHoldStaleFailure('Arch canary safety check record has expired')
    if not published <= when < expires:
        raise Failure('Arch manifest has expired or is not current yet')


ARCH_HOLD_FIELDS = {
    'schema', 'kind', 'channel', 'serial', 'issuedAt', 'expiresAt', 'hold', 'reason',
    'testedSnapshotUrl',
}


def _arch_generation(url, channel):
    prefix = f'{ARCH_BASE}/{channel}/gen/'
    match = (re.fullmatch(re.escape(prefix) + r'([1-9][0-9]{0,19})/x86_64/?', url)
             if isinstance(url, str) else None)
    if not match:
        raise Failure('Invalid Arch repository generation URL')
    return int(match[1])


def _validate_arch_hold(record, channel):
    if (not isinstance(record, dict)
            or (set(record) - {'lastTestedSnapshotUrl', 'testedRepoUrl', 'lastTestedRepoUrl'}) != ARCH_HOLD_FIELDS
            or type(record['schema']) is not int or record['schema'] != 1
            or record['kind'] != 'arch-hold' or channel not in ('stable', 'beta')
            or record['channel'] != channel or type(record['serial']) is not int
            or record['serial'] <= 0 or type(record['hold']) is not bool):
        raise Failure('Invalid Arch canary hold record')
    reason = record['reason']
    if ((record['hold'] and (not isinstance(reason, str) or not reason.strip()))
            or (not record['hold'] and reason is not None)):
        raise Failure('Invalid Arch canary hold reason')
    snapshot = record['testedSnapshotUrl']
    if record['hold']:
        if snapshot is not None:
            raise Failure('Invalid Arch canary snapshot URL')
    elif arch_snapshot_date(snapshot) is None:
        raise Failure('Invalid Arch canary snapshot URL')
    if 'lastTestedSnapshotUrl' in record:
        last_snapshot = record['lastTestedSnapshotUrl']
        if record['hold']:
            if last_snapshot is not None and arch_snapshot_date(last_snapshot) is None:
                raise Failure('Invalid Arch canary last tested snapshot URL')
        elif last_snapshot is not None:
            raise Failure('Invalid Arch canary last tested snapshot URL')
    for field in ('testedRepoUrl', 'lastTestedRepoUrl'):
        if field in record:
            if (field == 'lastTestedRepoUrl') != record['hold'] or (
                    record['hold'] and not record.get('lastTestedSnapshotUrl')):
                raise Failure('Invalid Arch canary generation provenance')
            _arch_generation(record[field], channel)
    if _arch_timestamp(record['issuedAt']) >= _arch_timestamp(record['expiresAt']):
        raise Failure('Invalid Arch canary freshness window')


def _arch_hold_publication(data, *, channel, keys):
    # The publisher must be able to advance the serial even after an outage.
    if not isinstance(data, (bytes, str)) or len(data) > MANIFEST_LIMIT:
        raise Failure('Invalid Arch canary record size')
    resolved_keys = active_arch_canary_keys() if (keys is ARCH_CANARY_KEYS or keys is None) else keys
    record = _verified_payload(data, resolved_keys, canary=True)
    _validate_arch_hold(record, channel)
    return record


def verify_arch_hold(data, *, channel, now=None, min_serial=0, keys=ARCH_CANARY_KEYS):
    if keys is ARCH_CANARY_KEYS or keys is None:
        keys = active_arch_canary_keys()
    record = _arch_hold_publication(data, channel=channel, keys=keys)
    _arch_freshness(record, 'issuedAt', now, min_serial, hold=True)
    return record


def merge_arch_hold(manifest, hold_record):
    """Combine verified records without changing the generation or lifting an offline hold."""
    _validate_arch_hold(hold_record, manifest['channel'])
    return manifest | {
        'hold': manifest['hold'] or hold_record['hold'],
        'holdReason': manifest['holdReason'] or hold_record['reason'],
        'holdSerial': hold_record['serial'],
        'testedSnapshotUrl': hold_record['testedSnapshotUrl'],
        'testedSnapshotDate': arch_snapshot_date(hold_record['testedSnapshotUrl']),
    }


def fetch_arch_channel_state(
    fetcher,
    *,
    channel,
    now=None,
    min_serial=0,
    min_hold_serial=0,
    min_snapshot_date=None,
    manifest_url=None,
    hold_url=None,
    keys=None,
    hold_keys=None,
    max_age=0,
    require_db_sig=True,
    allow_missing_snapshot_pin=False,
    allow_unprovisioned_canary=False,
):
    """Fetch, verify and merge an Arch channel manifest and its canary hold record."""
    if channel not in ('stable', 'beta'):
        raise Failure('Unknown release channel')
    m_url = manifest_url or f'{ARCH_BASE}/channels/{channel}.json'
    try:
        raw = fetcher.get(m_url, limit=MANIFEST_LIMIT, max_age=max_age)
    except EndpointNotFound as error:
        raise Failure(
            f'Signed Arch {channel} channel manifest is unavailable (HTTP 404).'
        ) from error
    manifest = verify_arch_manifest(
        raw,
        channel=channel,
        now=now,
        min_serial=min_serial,
        keys=keys,
        require_db_sig=require_db_sig,
    )
    effective_hold_keys = active_arch_canary_keys(hold_keys if hold_keys is not None else keys)
    if not effective_hold_keys:
        if hold_url:
            raise Failure('The Arch canary public key has not been provisioned')
        if (not allow_unprovisioned_canary
                and os.environ.get('CYBEXOS_ALLOW_UNPROVISIONED_CANARY') != '1'):
            raise Failure(
                'The Arch canary public key has not been provisioned; '
                'refusing unverified Arch update.'
            )
        return manifest
    h_url = hold_url or f'{ARCH_BASE}/channels/{channel}-hold.json'
    try:
        hold_raw = fetcher.get(h_url, limit=MANIFEST_LIMIT, max_age=max_age)
    except EndpointNotFound as error:
        raise ArchHoldStaleFailure(
            f'Signed Arch {channel} canary hold record is unavailable (HTTP 404).'
        ) from error
    hold_record = verify_arch_hold(
        hold_raw,
        channel=channel,
        now=now,
        min_serial=min_hold_serial,
        keys=effective_hold_keys,
    )
    new_date = arch_snapshot_date(hold_record['testedSnapshotUrl'])
    if min_snapshot_date and new_date and new_date < min_snapshot_date:
        raise Failure('Arch canary tested snapshot date moved backwards')
    manifest = merge_arch_hold(manifest, hold_record)
    if (not manifest['hold'] and not manifest.get('testedSnapshotUrl')
            and not allow_missing_snapshot_pin):
        raise Failure('Signed Arch canary hold record is missing a tested snapshot URL.')
    return manifest


def _arch_publication(data, *, channel, keys, require_db_sig=True):
    """Authenticate publisher history even after an outage longer than the expiry window."""
    if not isinstance(data, (bytes, str)) or len(data) > MANIFEST_LIMIT:
        raise Failure('Invalid Arch manifest size')
    manifest = _verified_payload(data, keys)
    if (not isinstance(manifest, dict) or set(manifest) != ARCH_FIELDS
            or type(manifest['schema']) is not int or manifest['schema'] != 1
            or channel not in ('stable', 'beta') or manifest['channel'] != channel):
        raise Failure('Invalid Arch channel manifest')
    serial = manifest['serial']
    if type(serial) is not int or serial <= 0:
        raise Failure('Invalid Arch manifest serial')
    if _arch_timestamp(manifest['publishedAt']) >= _arch_timestamp(manifest['expiresAt']):
        raise Failure('Invalid Arch manifest freshness window')
    reason = manifest['holdReason']
    if (type(manifest['hold']) is not bool
            or (manifest['hold'] and (not isinstance(reason, str) or not reason.strip()))
            or (not manifest['hold'] and reason is not None)):
        raise Failure('Invalid Arch hold information')
    # A hold changes the serial while keeping the same immutable generation.
    if _arch_generation(manifest['repoUrl'], channel) > serial:
        raise Failure('Invalid Arch repository generation URL')
    if not _arch_hash(manifest['dbSha256']) or (
            not _arch_hash(manifest['dbSigSha256'])
            if require_db_sig
            else (manifest['dbSigSha256'] is not None and not _arch_hash(manifest['dbSigSha256']))):
        raise Failure('Invalid Arch database digest')
    packages = manifest['packages']
    if not isinstance(packages, dict) or not packages:
        raise Failure('Invalid Arch package list')
    seen = set()
    for filename, item in packages.items():
        if (not isinstance(item, dict) or set(item) - {'sha256', 'pkgname', 'pkgver',
                                                       'hyprlandBuildId'}
                or not _arch_hash(item.get('sha256'))):
            raise Failure('Invalid Arch package entry')
        name, ver = item.get('pkgname'), item.get('pkgver')
        if (not isinstance(name, str) or not re.fullmatch(r'[a-z0-9@_+][a-z0-9@._+-]*', name)
                or name in seen or not isinstance(ver, str)
                or not re.fullmatch(r'[a-zA-Z0-9_+.@:~]+-[0-9.]+', ver)
                or filename not in (f'{name}-{ver}-{arch}.pkg.tar.zst'
                                    for arch in ('x86_64', 'any'))):
            raise Failure('Invalid Arch package identity')
        seen.add(name)
        if 'hyprlandBuildId' in item or name == 'cybexos-titlebars':
            build_id = item.get('hyprlandBuildId')
            if not isinstance(build_id, str) or not re.fullmatch('[a-f0-9]{8,128}', build_id):
                raise Failure('Invalid Hyprland Build ID')
    return manifest


class Fetcher:
    def __init__(self, cache, max_age=0, *, user_agent='CybexOS-updater/1', hosts=None):
        self.cache = Path(cache)
        self.user_agent = user_agent
        # The hosts this fetcher may ask, redirects included.
        self.hosts = HOSTS if hosts is None else hosts
        self.cache.mkdir(parents=True, exist_ok=True)
        # Seconds an earlier answer is used again without revalidating.
        self.max_age = max_age

    def get(self, url, limit=MANIFEST_LIMIT, accept='application/json', max_age=None):
        https(url, self.hosts)
        name = hashlib.sha256((accept + ' ' + url).encode()).hexdigest()
        body, meta = self.cache / name, self.cache / (name + '.json')
        old = read(meta, {})
        now = time.time()
        fetched = old.get('at')
        if (body.exists() and isinstance(fetched, (int, float)) and not isinstance(fetched, bool)
                and 0 <= now - fetched < (self.max_age if max_age is None else max_age)):
            return body.read_bytes()
        headers = {'User-Agent': self.user_agent, 'Accept': accept}
        if old.get('etag') and body.exists():
            headers['If-None-Match'] = old['etag']
        import http.client
        import urllib.error
        import urllib.request
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=30) as response:
                https(response.url, self.hosts)
                data = response.read(limit + 1)
                if len(data) > limit:
                    raise Failure('Release response exceeds its size limit')
                atomic(body, data)
                atomic(meta, {'etag': response.headers.get('ETag', ''), 'at': int(now)})
                return data
        except urllib.error.HTTPError as error:
            if error.code == 304 and body.exists():
                atomic(meta, old | {'at': int(now)})
                return body.read_bytes()
            if error.code == 404:
                raise EndpointNotFound('Release endpoint unavailable (HTTP 404); its status is unknown.') from error
            raise Failure(f'Release endpoint unavailable (HTTP {error.code}); its status is unknown.') from error
        except (urllib.error.URLError, http.client.HTTPException, TimeoutError, OSError) as error:
            raise Failure('Release endpoint unreachable; its status is unknown. Retry when connected.') from error


def _validate_release_entry(item, channel):
    if not isinstance(item, dict):
        raise Failure('Invalid release listing')
    ver = item.get('version')
    key = version(ver)
    prerelease = item.get('prerelease')
    if not isinstance(prerelease, bool):
        raise Failure('Invalid release listing')
    if channel == 'stable' and (prerelease or '-' in ver):
        return None
    revision = item.get('revision')
    if not isinstance(revision, str) or not re.fullmatch('[0-9a-f]{40}', revision):
        raise Failure('Release manifest does not name an exact Git commit')
    notes = item.get('notes') if isinstance(item.get('notes'), str) else ''
    if channel == 'beta':
        # Beta lists every release itself; what promotion added for stable would repeat them.
        notes = without_promotion(notes)
    entry = {'key': key, 'version': ver, 'tag': 'v' + ver, 'revision': revision, 'notes': notes[:NOTES_LIMIT]}
    source_url = item.get('sourceUrl')
    if source_url is not None:
        if not isinstance(source_url, str):
            raise Failure('Invalid release source URL')
        https(source_url, HOSTS)
        if urlsplit(source_url).path != f'/cybexos/src/{revision}.tar.gz':
            raise Failure('Release source URL does not match its commit revision')
        entry['sourceUrl'] = source_url
    nar_hash = item.get('narHash')
    if nar_hash is not None:
        if not isinstance(nar_hash, str) or not re.fullmatch(r'sha256-[A-Za-z0-9+/]{43}=', nar_hash):
            raise Failure('Invalid release content hash in manifest')
        entry['narHash'] = nar_hash
    last_modified = item.get('lastModified')
    if last_modified is not None:
        if type(last_modified) is not int or last_modified <= 0:
            raise Failure('Invalid release timestamp in manifest')
        entry['lastModified'] = last_modified
    if item.get('nixpkgs') is not None:
        entry['nixpkgs'] = item['nixpkgs']
    return entry


def discover(fetch, channel, installed, keys=None):
    """The newest published release on a channel: its version, exact commit,
    verified source identity, pinned Nixpkgs and combined notes.

    Reads the single Ed25519-signed channel manifest from download.cybex.net
    (channels/stable.json or channels/beta.json).
    """
    if channel not in ('stable', 'beta'):
        raise Failure('Unknown release channel')
    current = version(installed)
    url = f'{CHANNELS_BASE}/{channel}.json'
    try:
        data = fetch.get(url, limit=MANIFEST_LIMIT)
    except EndpointNotFound as error:
        raise Failure('The Cybex OS release channel is unavailable (HTTP 404).') from error
    manifest = verify_manifest(data, channel, keys=keys)
    eligible = []
    for item in manifest['releases']:
        entry = _validate_release_entry(item, channel)
        if entry is not None:
            eligible.append(entry)
    if not eligible:
        raise NoPublishedRelease('No Cybex OS release has been published for this channel yet.')
    newest = max(eligible, key=lambda item: item['key'])
    if newest['key'] < current:
        raise AheadOfChannel(channel, installed, newest['version'])
    # One update installs the newest release; it also brings every release
    # on this channel the machine skipped, so their notes come along.
    included = sorted(
        {item['key']: (item['key'], item['tag'], item['notes'])
         for item in eligible if current < item['key'] <= newest['key']}.values(),
        reverse=True,
    )
    result = {
        'version': newest['version'],
        'revision': newest['revision'],
        'notes': combined_notes(included) if included else newest['notes'],
        'releases': [item[1][1:] for item in included],
    }
    for field in ('sourceUrl', 'narHash', 'lastModified', 'nixpkgs'):
        if field in newest:
            result[field] = newest[field]
    return result


def without_promotion(notes):
    """A promoted release's own notes, without what release/promote added for
    stable: the "This stable release also includes" line and the "## From
    Cybex OS" sections of the betas it covers."""
    own = re.split(r'\n[ \t]*## From Cybex OS ', notes, maxsplit=1)[0]
    return re.sub(r'^(#[^\n]*\n+)?This stable release also includes [^\n]*\n*', r'\1', own, count=1)


def release_body(release, notes):
    """A release's notes without their own "# Cybex OS VERSION" heading."""
    return re.sub(rf'^#[ \t]+Cybex OS {re.escape(release)}[ \t]*(?:\n+|$)', '', notes.strip()).strip()


def combined_notes(included):
    """Notes for an update that installs the first release and includes the rest.

    The shape release/promote gives stable notes: the newest release's own
    notes, then each skipped release's under its own heading, newest first.
    The oldest sections are left out when the whole would exceed the limit.
    """
    (_, tag, notes), skipped = included[0], included[1:]
    if not skipped:
        return notes
    newest = tag[1:]
    names = [item[1][1:] for item in reversed(skipped)]
    listed = names[0] if len(names) == 1 else ', '.join(names[:-1]) + ' and ' + names[-1]
    parts = [f'# Cybex OS {newest}', f'This update also includes Cybex OS {listed}.', release_body(newest, notes)]
    text = '\n\n'.join(part for part in parts if part)
    for _, older, body in skipped:
        section = '\n\n'.join(part for part in (f'## From Cybex OS {older[1:]}', release_body(older[1:], body)) if part)
        if len(text) + 2 + len(section) > NOTES_LIMIT:
            break
        text += '\n\n' + section
    return text[:NOTES_LIMIT] + '\n'


def validate_source(version_text, compatibility, release, installed):
    """A release's own source declares its version and what it requires."""
    if not isinstance(version_text, str) or version_text.strip() != release['version']:
        raise Failure('Release tag and its VERSION file disagree')
    if not isinstance(compatibility, dict) or set(compatibility) != COMPATIBILITY:
        raise Failure('Unsupported or incomplete release compatibility metadata')
    for name in ('schema', 'configurationApi', 'pluginApi', 'minUpdater'):
        if type(compatibility[name]) is not int or compatibility[name] < 1:
            raise Failure('Invalid release API metadata type')
    for name in ('architectures', 'nixos'):
        if (not isinstance(compatibility[name], list) or not compatibility[name]
                or any(not isinstance(x, str) for x in compatibility[name])):
            raise Failure('Invalid supported platform metadata')
    if (compatibility['schema'] != 1 or compatibility['configurationApi'] != 1 or compatibility['pluginApi'] != 1
            or compatibility['minUpdater'] > API):
        raise Failure('Release requires a newer updater or incompatible configuration/plugin API')
    if installed['architecture'] not in compatibility['architectures'] or installed['nixos'] not in compatibility['nixos']:
        raise Failure('Release does not support this architecture or NixOS branch')
