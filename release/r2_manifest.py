"""Build, sign and publish Cybex OS channel manifests and source tarballs to Cloudflare R2."""
import datetime
import hashlib
import hmac
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT / 'lifecycle') not in sys.path:
    sys.path.insert(0, str(ROOT / 'lifecycle'))

from cybexos.common import Failure  # noqa: E402
from cybexos.inputs import pin  # noqa: E402
from cybexos.trust import (  # noqa: E402
    ARCH_BASE,
    ARCH_CANARY_KEY_ID,
    ARCH_CANARY_KEYS,
    _validate_arch_hold,
    MANIFEST_LIMIT,
    NOTES_LIMIT,
    SRC_BASE,
    TRUSTED_KEYS,
    sign_manifest,
    verify_arch_hold,
    verify_arch_manifest,
    verify_manifest,
    version,
)

DEFAULT_BUCKET = 'cybexos-downloads'
DEFAULT_KEY_ID = 'cybexos-release-1'
CANARY_KEY_PATH = Path.home() / '.config/cybexos/arch-canary-1.key'
DEFAULT_KEY_PATH = Path.home() / '.config/cybexos/release-signing.key'
DEFAULT_CREDENTIALS = Path.home() / '.config/cloudflare-r2/credentials.env'
DEFAULT_PUBLIC_BASE = 'https://download.cybex.net'
EMPTY_SHA256 = hashlib.sha256(b'').hexdigest()


def parse_env_file(path):
    """Read KEY=VALUE lines from a credentials file (ignoring comments/blanks)."""
    values = {}
    for raw in Path(path).read_text().splitlines():
        line = raw.strip()
        if not line or line.startswith('#') or '=' not in line:
            continue
        key, val = line.split('=', 1)
        key = key.strip()
        val = val.strip()
        if len(val) >= 2 and val[0] == val[-1] and val[0] in ('"', "'"):
            val = val[1:-1]
        values[key] = val
    return values


def load_r2_config(credentials_path=None, bucket=None, endpoint=None):
    """Load Cloudflare R2 credentials for the default-jurisdiction downloads bucket."""
    env_file = Path(credentials_path or os.environ.get('CYBEXOS_R2_CREDENTIALS') or DEFAULT_CREDENTIALS)
    file_vals = parse_env_file(env_file) if env_file.is_file() else {}
    account_id = os.environ.get('R2_ACCOUNT_ID') or file_vals.get('R2_ACCOUNT_ID', '')
    access_key = os.environ.get('R2_ACCESS_KEY_ID') or file_vals.get('R2_ACCESS_KEY_ID', '')
    secret_key = os.environ.get('R2_SECRET_ACCESS_KEY') or file_vals.get('R2_SECRET_ACCESS_KEY', '')
    endpoint = endpoint or os.environ.get('CYBEXOS_R2_ENDPOINT')
    if not ((account_id or endpoint) and access_key and secret_key):
        raise Failure(f'Cloudflare R2 credentials missing (checked environment and {env_file})')
    resolved_endpoint = (
        endpoint or f'https://{account_id}.r2.cloudflarestorage.com'
    ).rstrip('/')
    resolved_bucket = bucket or os.environ.get('CYBEXOS_R2_BUCKET') or DEFAULT_BUCKET
    return {
        'account_id': account_id,
        'access_key': access_key,
        'secret_key': secret_key,
        'endpoint': resolved_endpoint,
        'bucket': resolved_bucket,
    }


def _sign_hmac(key, msg):
    return hmac.new(key, msg.encode('utf-8'), hashlib.sha256).digest()


def _sigv4_headers(method, endpoint, bucket, key, access_key, secret_key, payload_hash, extra_headers=None, now=None):
    now = now or datetime.datetime.now(datetime.UTC)
    amz_date = now.strftime('%Y%m%dT%H%M%SZ')
    date_stamp = now.strftime('%Y%m%d')
    region, service = 'auto', 's3'
    parsed = urllib.parse.urlsplit(endpoint)
    host = parsed.netloc
    canonical_uri = '/' + '/'.join(urllib.parse.quote(part, safe='-_.~') for part in (bucket, *key.lstrip('/').split('/')))
    headers = {'host': host, 'x-amz-content-sha256': payload_hash, 'x-amz-date': amz_date}
    for name, value in (extra_headers or {}).items():
        headers[name.lower()] = value
    signed_keys = sorted(headers)
    canonical_headers = ''.join(f'{k}:{headers[k].strip()}\n' for k in signed_keys)
    signed_headers = ';'.join(signed_keys)
    canonical_request = '\n'.join((method, canonical_uri, '', canonical_headers, signed_headers, payload_hash))
    scope = f'{date_stamp}/{region}/{service}/aws4_request'
    string_to_sign = '\n'.join(('AWS4-HMAC-SHA256', amz_date, scope, hashlib.sha256(canonical_request.encode('utf-8')).hexdigest()))
    signing_key = _sign_hmac(
        _sign_hmac(
            _sign_hmac(_sign_hmac(('AWS4' + secret_key).encode('utf-8'), date_stamp), region),
            service,
        ),
        'aws4_request',
    )
    signature = hmac.new(signing_key, string_to_sign.encode('utf-8'), hashlib.sha256).hexdigest()
    auth = f'AWS4-HMAC-SHA256 Credential={access_key}/{scope}, SignedHeaders={signed_headers}, Signature={signature}'
    out = {k: v for k, v in headers.items() if k != 'host'}
    out['Authorization'] = auth
    url = f'{parsed.scheme}://{host}{canonical_uri}'
    return url, out


class R2Client:
    """Minimal stdlib S3/R2 SigV4 uploader for cybexos-downloads."""

    def __init__(self, config):
        self.endpoint = config['endpoint']
        self.bucket = config['bucket']
        self.access_key = config['access_key']
        self.secret_key = config['secret_key']

    def head_object(self, key):
        url, headers = _sigv4_headers('HEAD', self.endpoint, self.bucket, key,
                                      self.access_key, self.secret_key, EMPTY_SHA256)
        req = urllib.request.Request(url, headers=headers, method='HEAD')
        try:
            with urllib.request.urlopen(req, timeout=30) as response:
                return True, int(response.headers.get('Content-Length') or 0), response.headers.get('ETag', '')
        except urllib.error.HTTPError as error:
            if error.code == 404:
                return False, 0, ''
            raise Failure(f'R2 HEAD {key} failed (HTTP {error.code})') from error
        except OSError as error:
            raise Failure(f'R2 HEAD {key} unreachable: {error}') from error

    def read_channel(self, key):
        """Read the current object and its ETag together, directly from R2."""
        url, headers = _sigv4_headers('GET', self.endpoint, self.bucket, key,
                                      self.access_key, self.secret_key, EMPTY_SHA256)
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=headers),
                                        timeout=30) as response:
                etag = response.headers.get('ETag')
                if not etag:
                    raise Failure('Missing R2 channel ETag')
                return response.read(MANIFEST_LIMIT + 1), etag
        except urllib.error.HTTPError as error:
            if error.code == 404:
                return None, None
            raise Failure(f'R2 GET {key} failed (HTTP {error.code})') from error
        except OSError as error:
            raise Failure(f'R2 GET {key} unreachable: {error}') from error

    def put_object(self, key, data, *, content_type, cache_control, condition=None):
        payload_hash = hashlib.sha256(data).hexdigest()
        extra = {'content-type': content_type, 'cache-control': cache_control}
        if condition is not None:
            extra.update(condition)
        url, headers = _sigv4_headers('PUT', self.endpoint, self.bucket, key,
                                      self.access_key, self.secret_key, payload_hash, extra_headers=extra)
        req = urllib.request.Request(url, data=data, headers=headers, method='PUT')
        try:
            with urllib.request.urlopen(req, timeout=300) as response:
                return response.status, response.headers.get('ETag', '')
        except urllib.error.HTTPError as error:
            detail = error.read().decode('utf-8', 'replace')[:400]
            raise Failure(f'R2 PUT {key} failed (HTTP {error.code}): {detail}') from error
        except OSError as error:
            raise Failure(f'R2 PUT {key} unreachable: {error}') from error


def build_arch_manifest(*, channel, serial, db_sha256, packages, db_sig_sha256=None,
                        repo_url=None, hold=False, hold_reason=None, published_at=None,
                        expires_at=None):
    """Create an offline-signed Arch generation independent of daily canary runs."""
    now = datetime.datetime.now(datetime.UTC)
    if published_at is None:
        published_at = now.strftime('%Y-%m-%dT%H:%M:%SZ')
    if expires_at is None:
        start = datetime.datetime.fromisoformat(published_at)
        expires_at = (start + datetime.timedelta(days=90)).strftime('%Y-%m-%dT%H:%M:%SZ')
    return {
        'schema': 1, 'channel': channel, 'serial': serial,
        'publishedAt': published_at, 'expiresAt': expires_at,
        'hold': hold, 'holdReason': hold_reason,
        'repoUrl': repo_url or f'{ARCH_BASE}/{channel}/gen/{serial}/x86_64/',
        'dbSha256': db_sha256, 'dbSigSha256': db_sig_sha256, 'packages': packages,
    }


def sign_arch_manifest(manifest, *, key_id=DEFAULT_KEY_ID, private_key_path=DEFAULT_KEY_PATH,
                       keys=TRUSTED_KEYS, now=None, require_db_sig=True):
    """Verify the exact signed envelope with the updater before publication."""
    if key_id == ARCH_CANARY_KEY_ID:
        raise Failure('A canary key cannot sign Arch generations')
    data = sign_manifest(manifest, key_id, private_key_path)
    verify_arch_manifest(data, channel=manifest['channel'], keys=keys, now=now,
                         require_db_sig=require_db_sig)
    return data


def build_arch_hold(*, channel, serial, hold, reason=None, tested_snapshot_url=None,
                    last_tested_snapshot_url=None, tested_repo_url=None, last_tested_repo_url=None,
                    issued_at=None, expires_at=None):
    if issued_at is None:
        issued_at = datetime.datetime.now(datetime.UTC).strftime('%Y-%m-%dT%H:%M:%SZ')
    if expires_at is None:
        start = datetime.datetime.fromisoformat(issued_at)
        expires_at = (start + datetime.timedelta(hours=48)).strftime('%Y-%m-%dT%H:%M:%SZ')
    record = {
        'schema': 1, 'kind': 'arch-hold', 'channel': channel, 'serial': serial,
        'issuedAt': issued_at, 'expiresAt': expires_at, 'hold': hold, 'reason': reason,
        'testedSnapshotUrl': tested_snapshot_url,
    }
    if hold and last_tested_snapshot_url is not None:
        record['lastTestedSnapshotUrl'] = last_tested_snapshot_url
    if tested_repo_url is not None:
        record['testedRepoUrl'] = tested_repo_url
    if last_tested_repo_url is not None:
        record['lastTestedRepoUrl'] = last_tested_repo_url
    _validate_arch_hold(record, channel)
    return record


def sign_arch_hold(record, *, key_id=ARCH_CANARY_KEY_ID, private_key_path=CANARY_KEY_PATH,
                   keys=ARCH_CANARY_KEYS, now=None):
    if key_id != ARCH_CANARY_KEY_ID:
        raise Failure('Only the Arch canary key can sign holds')
    data = sign_manifest(record, key_id, private_key_path)
    verify_arch_hold(data, channel=record['channel'], keys=keys, now=now)
    return data


def build_source_archive(repo_root, revision, dest_path):
    """Create a source tar.gz matching GitHub's archive layout and Nix NAR hash."""
    if not re.fullmatch('[0-9a-f]{40}', revision):
        raise Failure(f'Invalid commit revision: {revision}')
    result = subprocess.run(
        ['git', '-C', str(repo_root), 'archive', '--format=tar.gz',
         f'--prefix=CybexOS-{revision}/', '-o', str(dest_path), revision],
        capture_output=True, text=True,
    )
    if result.returncode != 0:
        raise Failure(f'git archive failed for {revision}: {(result.stderr or result.stdout).strip()}')
    return Path(dest_path)


def compute_nar_hash(archive_path):
    """Compute the Nix unpacked NAR hash for a source tarball."""
    result = subprocess.run(
        ['nix', '--extra-experimental-features', 'nix-command flakes',
         'store', 'prefetch-file', '--unpack', '--name', 'source', '--json',
         'file://' + str(Path(archive_path).resolve())],
        capture_output=True, text=True, timeout=300,
    )
    if result.returncode != 0:
        raise Failure(f'nix store prefetch-file failed: {(result.stderr or result.stdout).strip()}')
    data = json.loads(result.stdout)
    nar_hash = data.get('hash')
    if not isinstance(nar_hash, str) or not re.fullmatch(r'sha256-[A-Za-z0-9+/]{43}=', nar_hash):
        raise Failure(f'Invalid narHash from nix store prefetch-file: {nar_hash!r}')
    return nar_hash


def git_commit_info(repo_root, tag_or_rev):
    """Return (40-hex revision, unix lastModified timestamp, optional nixpkgs pin) for a git ref."""
    rev = subprocess.run(
        ['git', '-C', str(repo_root), 'rev-parse', '--verify', '--quiet', f'{tag_or_rev}^{{commit}}'],
        capture_output=True, text=True,
    )
    if rev.returncode != 0:
        raise Failure(f'Git commit for {tag_or_rev} is not available locally; fetch tags first')
    revision = rev.stdout.strip()
    if not re.fullmatch('[0-9a-f]{40}', revision):
        raise Failure(f'{tag_or_rev} does not resolve to an exact commit')
    ts = subprocess.run(
        ['git', '-C', str(repo_root), 'log', '-1', '--format=%ct', revision],
        capture_output=True, text=True, check=True,
    ).stdout.strip()
    last_modified = int(ts)
    nixpkgs_pin = None
    lock_res = subprocess.run(
        ['git', '-C', str(repo_root), 'show', f'{revision}:flake.lock'],
        capture_output=True, text=True,
    )
    if lock_res.returncode == 0:
        try:
            nixpkgs_pin = pin(json.loads(lock_res.stdout))
        except (Failure, ValueError, KeyError, TypeError):
            nixpkgs_pin = None
    return revision, last_modified, nixpkgs_pin


def published_releases(github_releases):
    """Yield `(item, key, version, prerelease)` for each published release a channel can list."""
    for item in github_releases:
        if not isinstance(item, dict) or item.get('draft') is not False:
            continue
        tag = item.get('tag_name')
        if not isinstance(tag, str) or not tag.startswith('v'):
            continue
        try:
            key = version(tag[1:])
        except Failure:
            continue
        prerelease = item.get('prerelease')
        if not isinstance(prerelease, bool):
            continue
        yield item, key, tag[1:], prerelease


def on_stable(ver, prerelease):
    return not prerelease and '-' not in ver


def channel_versions(github_releases):
    """Map each channel to the versions its manifest would list, read from a GitHub release listing."""
    channels = {'beta': set(), 'stable': set()}
    for _, _, ver, prerelease in published_releases(github_releases):
        channels['beta'].add(ver)
        if on_stable(ver, prerelease):
            channels['stable'].add(ver)
    return channels


def missing_releases(channels, expected):
    """The `(channel, version)` pairs of `expected` that `channels` does not list yet."""
    return [(channel, ver) for channel, ver in expected if ver not in channels.get(channel, ())]


def wait_for_releases(read_listing, expected, *, timeout, interval=10, sleep=time.sleep, clock=time.monotonic,
                      say=print):
    """Read GitHub's release listing until every expected `(channel, version)` is on it, and return it.

    GitHub can answer a listing without a release created seconds earlier. A
    manifest built from that listing would leave the new release off its
    channel without any error, so a publish names what it published and this
    waits for it instead of signing a stale manifest.
    """
    deadline = clock() + timeout
    while True:
        listing = read_listing()
        missing = missing_releases(channel_versions(listing), expected)
        if not missing:
            return listing
        remaining = deadline - clock()
        names = ', '.join(f'{ver} on {channel}' for channel, ver in missing)
        if remaining <= 0:
            raise Failure(f"GitHub's release listing still lacks {names} after {timeout:g} s; nothing was uploaded. "
                          'Check the release on GitHub, then run release/sync-r2 again')
        say(f"GitHub's release listing lacks {names} yet; reading it again.")
        sleep(min(interval, remaining))


def build_channel_manifests(github_releases, repo_root, *, archive_dir=None, nar_hash_fn=compute_nar_hash,
                            generated_at=None, all_archives=False):
    """Build beta and stable manifest payloads plus the list of source archives to upload.

    `github_releases` is the GitHub API release listing (newest or arbitrary order).
    Returns `(manifests_by_channel, archives_by_revision)` where:
      - `manifests_by_channel` maps `'beta'` and `'stable'` -> manifest dict
      - `archives_by_revision` maps `revision` -> `(archive_path, nar_hash)`
    """
    entries = []
    for item, key, ver, prerelease in published_releases(github_releases):
        tag = item['tag_name']
        revision, last_modified, nixpkgs_pin = git_commit_info(repo_root, tag)
        entry = {
            '_key': key,
            'version': ver,
            'revision': revision,
            'prerelease': prerelease,
            'publishedAt': item.get('published_at') or '',
            'lastModified': last_modified,
            'notes': (item.get('body') or '')[:NOTES_LIMIT],
        }
        if nixpkgs_pin is not None:
            entry['nixpkgs'] = nixpkgs_pin
        entries.append(entry)

    # Sort newest semantic version first.
    entries.sort(key=lambda item: item['_key'], reverse=True)
    stable_entries = [item for item in entries if on_stable(item['version'], item['prerelease'])]

    # Decide which revisions need full R2 source archives + narHash.
    archive_targets = set()
    if entries:
        archive_targets.add(entries[0]['revision'])
    if stable_entries:
        archive_targets.add(stable_entries[0]['revision'])
    if all_archives:
        archive_targets.update(item['revision'] for item in entries)

    archives = {}
    base_dir = Path(archive_dir) if archive_dir else Path(tempfile.mkdtemp(prefix='cybexos-r2-src-'))
    base_dir.mkdir(parents=True, exist_ok=True)
    for rev in sorted(archive_targets):
        tar_path = base_dir / f'{rev}.tar.gz'
        build_source_archive(repo_root, rev, tar_path)
        nar_hash = nar_hash_fn(tar_path)
        archives[rev] = (tar_path, nar_hash)

    def materialize(items, channel):
        out = []
        for idx, item in enumerate(items):
            rec = {k: v for k, v in item.items() if k != '_key'}
            if item['revision'] in archives:
                _, nar_hash = archives[item['revision']]
                rec['sourceUrl'] = f'{SRC_BASE}/{item["revision"]}.tar.gz'
                rec['narHash'] = nar_hash
                if idx == 0 and 'nixpkgs' not in rec:
                    raise Failure(f'Newest {channel} release {item["version"]} has no valid Nixpkgs pin in flake.lock')
            out.append(rec)
        return {
            'schema': 1,
            'channel': channel,
            'generatedAt': generated_at or datetime.datetime.now(datetime.UTC).strftime('%Y-%m-%dT%H:%M:%SZ'),
            'releases': out,
        }

    manifests = {
        'beta': materialize(entries, 'beta'),
        'stable': materialize(stable_entries, 'stable'),
    }
    return manifests, archives


def sign_and_verify_channels(manifests, *, key_id=DEFAULT_KEY_ID, private_key_path=DEFAULT_KEY_PATH, keys=None):
    """Sign both channel manifests and verify them with trust.verify_manifest before upload."""
    if key_id == ARCH_CANARY_KEY_ID:
        raise Failure('A canary key cannot sign release channels')
    signed = {}
    for channel, manifest in manifests.items():
        data = sign_manifest(manifest, key_id, private_key_path)
        verify_manifest(data, channel, keys=keys)
        signed[channel] = data
    return signed


def verify_public_channels(expected_versions, *, public_base=DEFAULT_PUBLIC_BASE, keys=None):
    """Fetch back live signed manifests from download.cybex.net and verify signatures & versions."""
    for channel, expected_version in expected_versions.items():
        url = f'{public_base.rstrip("/")}/cybexos/channels/{channel}.json'
        req = urllib.request.Request(url, headers={'User-Agent': 'CybexOS-release-verify/1', 'Cache-Control': 'no-cache'})
        try:
            with urllib.request.urlopen(req, timeout=30) as response:
                data = response.read()
        except OSError as error:
            raise Failure(f'Could not read back {url}: {error}') from error
        manifest = verify_manifest(data, channel, keys=keys)
        newest = manifest['releases'][0]['version'] if manifest['releases'] else None
        if newest != expected_version:
            raise Failure(f'Public {channel} manifest newest version is {newest!r}, expected {expected_version!r}')
        if manifest['releases']:
            source_url = manifest['releases'][0].get('sourceUrl')
            if source_url:
                head_req = urllib.request.Request(source_url, method='HEAD',
                                                  headers={'User-Agent': 'CybexOS-release-verify/1'})
                try:
                    with urllib.request.urlopen(head_req, timeout=30) as head_resp:
                        if head_resp.status != 200:
                            raise Failure(f'Public archive HEAD {source_url} returned HTTP {head_resp.status}')
                except OSError as error:
                    raise Failure(f'Could not verify public archive {source_url}: {error}') from error
