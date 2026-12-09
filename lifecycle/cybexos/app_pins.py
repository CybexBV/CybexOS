"""Machine-managed upstream release pins for Cybex OS vendor applications.

Cybex OS bundles six vendor applications whose upstream releases live outside
Nixpkgs (Folio, Omasnap, Omawrite, Codex, Claude Code and Brave Origin). Each
machine can discover, verify and pin newer releases locally in
/etc/nixos/app-pins.json without waiting for a Cybex OS release.

- Codex and Brave Origin are accepted only when GitHub's asset digest and the
  vendor's own published checksum file agree.
- Claude Code is accepted only when Anthropic's pinned OpenPGP release key has
  signed both release manifests (packed download and unpacked executable).
- Folio, Omasnap and Omawrite resolve their latest GitHub release tag to an
  exact commit tarball URL and prefetch it into the Nix store for its SRI hash.

Staging builds candidate pins with per-app fallback: if an upstream release
breaks a patch or build, only that app stays at its previous working version.
"""
import base64
import hashlib
import http.client
from pathlib import Path
import re
import subprocess
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

from .common import Failure, atomic, parse, read
from .trust import CHECK_MAX_AGE, rate_limited

HOSTS = {
    'api.github.com',
    'github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
    'codeload.github.com',
    'downloads.claude.ai',
}
API = 'https://api.github.com'
SRI = re.compile(r'^sha256-[A-Za-z0-9+/]{43}=$')
HEX64 = re.compile(r'^[0-9a-f]{64}$')
HEX40 = re.compile(r'^[0-9a-f]{40}$')
SEMVER = re.compile(r'^\d+\.\d+\.\d+$')
# A pin whose build failed on this machine is skipped by automatic discovery
# for a week unless upstream ships a newer version or Cybex OS itself updates.
FAILED_PINS_TTL = 7 * 24 * 3600
FAILED_PINS_FILE = 'failed-app-pins.json'
APP_PINS_NIX = (
    '{ ... }:\n'
    'let data = builtins.fromJSON (builtins.readFile ./app-pins.json);\n'
    'in {\n'
    '  assertions = [{ assertion = data.schema == 1; message = "Unsupported machine app-pins declaration"; }];\n'
    '  cybexos.apps.pins = data.pins;\n'
    '}\n'
)


class RateLimited(Failure):
    """GitHub's anonymous rate limit was reached."""


def https(url):
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme != 'https' or parsed.hostname not in HOSTS or parsed.username or parsed.password or parsed.fragment:
        raise Failure(f'App update URL is outside the trusted endpoints: {url}')
    return url


def sri(hex_digest):
    if not HEX64.fullmatch(hex_digest or ''):
        raise Failure(f'Invalid SHA-256 digest: {hex_digest!r}')
    return 'sha256-' + base64.b64encode(bytes.fromhex(hex_digest)).decode()


def version_key(value):
    if not isinstance(value, str) or not value:
        return ()
    return tuple(int(part) for part in re.findall(r'\d+', value))


def newer(candidate, current):
    left, right = version_key(candidate), version_key(current)
    return bool(left) and (not right or left > right)


def signed(data, signature, key, fingerprint):
    """Verify a detached OpenPGP signature against one pinned primary key."""
    with tempfile.TemporaryDirectory(prefix='cybexos-app-pins-gpg.') as home:
        files = {name: Path(home, name) for name in ('data', 'data.sig', 'key.gpg')}
        files['data'].write_bytes(data)
        files['data.sig'].write_bytes(signature)
        gpg = ['gpg', '--homedir', home, '--batch', '--no-tty', '--no-autostart']
        try:
            dearmored = subprocess.run(gpg + ['--dearmor'], input=key, capture_output=True, timeout=30)
            files['key.gpg'].write_bytes(dearmored.stdout)
            verified = subprocess.run(
                gpg + ['--no-default-keyring', '--keyring', str(files['key.gpg']),
                       '--trust-model', 'always', '--status-fd', '1',
                       '--verify', str(files['data.sig']), str(files['data'])],
                capture_output=True, text=True, timeout=30,
            )
        except (FileNotFoundError, subprocess.SubprocessError) as error:
            raise Failure('gpg is required to verify signed release manifests') from error
    if dearmored.returncode or verified.returncode:
        return False
    return any(fields[:2] == ['[GNUPG:]', 'VALIDSIG'] and fields[-1] == fingerprint
               for fields in (line.split() for line in verified.stdout.splitlines()))


class PinFetcher:
    """Cached HTTPS client restricted to the app release hosts."""

    def __init__(self, cache, max_age=0):
        self.cache = Path(cache)
        self.cache.mkdir(parents=True, exist_ok=True)
        self.max_age = max_age

    def get(self, url, *, limit=2 * 1024 * 1024, accept=None, max_age=None):
        https(url)
        host = urllib.parse.urlsplit(url).hostname
        effective_accept = accept or ('application/vnd.github+json' if host == 'api.github.com' else '*/*')
        name = hashlib.sha256((effective_accept + ' ' + url).encode()).hexdigest()
        body, meta = self.cache / name, self.cache / (name + '.json')
        old = read(meta, {}) or {}
        now = time.time()
        fetched = old.get('at')
        age_limit = self.max_age if max_age is None else max_age
        if (body.exists() and isinstance(fetched, (int, float)) and not isinstance(fetched, bool)
                and 0 <= now - fetched < age_limit):
            return body.read_bytes()
        headers = {'User-Agent': 'CybexOS-updater/1', 'Accept': effective_accept}
        if host == 'api.github.com':
            headers['X-GitHub-Api-Version'] = '2022-11-28'
        if old.get('etag') and body.exists():
            headers['If-None-Match'] = old['etag']
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=30) as response:
                https(response.url)
                data = response.read(limit + 1)
                if len(data) > limit:
                    raise Failure('App release metadata exceeds its size limit')
                atomic(body, data)
                atomic(meta, {'etag': response.headers.get('ETag', ''), 'at': int(now)})
                return data
        except urllib.error.HTTPError as error:
            if error.code == 304 and body.exists():
                atomic(meta, old | {'at': int(now)})
                return body.read_bytes()
            if host == 'api.github.com' and error.code in (403, 429):
                raise RateLimited(str(rate_limited(error.headers or {}, now))) from error
            raise Failure(f'App release endpoint unavailable (HTTP {error.code}).') from error
        except (urllib.error.URLError, http.client.HTTPException, TimeoutError, OSError) as error:
            raise Failure('App release endpoint unreachable. Retry when connected.') from error

    def github(self, path, *, max_age=None):
        return parse(self.get(API + path, max_age=max_age))

    def text(self, url, *, max_age=None):
        return self.get(url, max_age=max_age).decode()


class GitHubSource:
    """A source-built app pinned to its latest GitHub release tag's commit tarball."""
    uses_github = True

    def __init__(self, name, title, repository):
        self.name, self.title, self.repository = name, title, repository

    def latest(self, fetcher):
        release = fetcher.github(f'/repos/{self.repository}/releases/latest')
        if not isinstance(release, dict) or release.get('draft') or release.get('prerelease'):
            raise Failure(f'No stable release found for {self.title}')
        tag = release.get('tag_name') or ''
        ver = tag.removeprefix('v')
        if not SEMVER.fullmatch(ver):
            raise Failure(f'Unexpected {self.title} release tag {tag!r}')
        return {'version': ver, 'tag': tag}

    def resolve(self, info, fetcher, run):
        ver, tag = info['version'], info['tag']
        encoded_tag = urllib.parse.quote(tag, safe='')
        ref = fetcher.github(f'/repos/{self.repository}/git/ref/tags/{encoded_tag}', max_age=0)
        obj = (ref.get('object') or {}) if isinstance(ref, dict) else {}
        sha, kind = obj.get('sha') or '', obj.get('type') or ''
        if kind == 'tag' and HEX40.fullmatch(sha):
            tag_obj = fetcher.github(f'/repos/{self.repository}/git/tags/{sha}', max_age=0)
            inner = (tag_obj.get('object') or {}) if isinstance(tag_obj, dict) else {}
            sha = inner.get('sha') or ''
        if not HEX40.fullmatch(sha):
            raise Failure(f'Could not resolve commit for {self.title} {tag}')
        url = f'https://codeload.github.com/{self.repository}/tar.gz/{sha}'
        https(url)
        fetched = parse(run('nix', 'store', 'prefetch-file', '--json', url, timeout=300))
        digest = fetched.get('hash') if isinstance(fetched, dict) else None
        if not isinstance(digest, str) or not SRI.fullmatch(digest):
            raise Failure(f'Prefetched {self.title} {ver} archive has no valid content hash')
        return {'version': ver, 'url': url, 'hash': digest}


class Codex:
    """OpenAI Codex stable releases (rust-vX.Y.Z), dual-checksum verified."""
    name = 'codex'
    title = 'Codex'
    uses_github = True
    asset = 'codex-package-x86_64-unknown-linux-musl.tar.gz'
    sums = 'codex-package_SHA256SUMS'

    def latest(self, fetcher):
        releases = []
        for page in range(1, 6):
            listed = fetcher.github(f'/repos/openai/codex/releases?per_page=20&page={page}')
            if not isinstance(listed, list):
                raise Failure('Unexpected response from Codex releases')
            releases += [
                r for r in listed
                if isinstance(r, dict) and not r.get('prerelease') and not r.get('draft')
                and re.fullmatch(r'rust-v\d+\.\d+\.\d+', r.get('tag_name') or '')
            ]
            if releases or len(listed) < 20:
                break
        if not releases:
            raise Failure('No Codex stable release found')
        newest = max(releases, key=lambda r: version_key(r['tag_name']))
        return {'version': newest['tag_name'].removeprefix('rust-v'), 'release': newest}

    def resolve(self, info, fetcher, run):
        del run
        ver, release = info['version'], info['release']
        assets = {asset['name']: asset for asset in release.get('assets', []) if isinstance(asset, dict) and 'name' in asset}
        if self.asset not in assets or self.sums not in assets:
            raise Failure(f'Codex {ver} has no {self.asset} with a checksum list')
        asset = assets[self.asset]
        digest = (asset.get('digest') or '').removeprefix('sha256:').lower()
        published = {}
        for line in fetcher.text(assets[self.sums]['browser_download_url'], max_age=0).splitlines():
            fields = line.split()
            if len(fields) == 2:
                published[fields[1].lstrip('*')] = fields[0].lower()
        if not HEX64.fullmatch(digest) or published.get(self.asset) != digest:
            raise Failure(f'Codex {ver} checksums disagree or are missing')
        url = f'https://github.com/openai/codex/releases/download/rust-v{ver}/{self.asset}'
        if asset.get('browser_download_url') != url:
            raise Failure(f'Unexpected download location for Codex {ver}')
        return {'version': ver, 'url': url, 'hash': sri(digest)}


class ClaudeCode:
    """Anthropic Claude Code native releases, OpenPGP manifest verified."""
    name = 'claude-code'
    title = 'Claude Code'
    uses_github = False
    base = 'https://downloads.claude.ai/claude-code-releases'
    platform = 'linux-x64'
    key = 'https://downloads.claude.ai/keys/claude-code.asc'
    fingerprint = '31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE'

    def latest(self, fetcher):
        ver = fetcher.text(f'{self.base}/latest').strip()
        if not SEMVER.fullmatch(ver):
            raise Failure(f'Unexpected Claude Code version {ver[:40]!r}')
        return {'version': ver}

    def _manifest(self, ver, name, key, fetcher):
        data = fetcher.get(f'{self.base}/{ver}/{name}', max_age=0)
        sig = fetcher.get(f'{self.base}/{ver}/{name}.sig', max_age=0)
        if not signed(data, sig, key, self.fingerprint):
            raise Failure(f'Claude Code {ver} {name} is not signed by Anthropic release key')
        manifest = parse(data)
        entry = (manifest.get('platforms') or {}).get(self.platform) or {}
        if manifest.get('version') != ver or not HEX64.fullmatch((entry.get('checksum') or '').lower()):
            raise Failure(f'Claude Code {ver} {name} has no valid {self.platform} checksum')
        return entry

    def resolve(self, info, fetcher, run):
        del run
        ver = info['version']
        key = fetcher.get(self.key, max_age=CHECK_MAX_AGE)
        binary = self._manifest(ver, 'manifest.json', key, fetcher)
        packed = self._manifest(ver, 'manifest.zst.json', key, fetcher)
        if binary.get('binary') != 'claude' or packed.get('binary') != 'claude.zst':
            raise Failure(f'Unexpected Claude Code {ver} manifest entries')
        url = f'{self.base}/{ver}/{self.platform}/claude.zst'
        return {
            'version': ver,
            'url': url,
            'hash': sri(packed['checksum'].lower()),
            'binarySha256': binary['checksum'].lower(),
        }


class BraveOrigin:
    """Brave Origin stable releases, dual-checksum verified."""
    name = 'brave-origin'
    title = 'Brave Origin'
    uses_github = True

    def latest(self, fetcher):
        listed = fetcher.github('/repos/brave/brave-browser/releases?per_page=100')
        if not isinstance(listed, list):
            raise Failure('Unexpected response from Brave releases')
        releases = [
            r for r in listed
            if isinstance(r, dict) and not r.get('prerelease') and not r.get('draft')
            and re.fullmatch(r'Release v\d+\.\d+\.\d+ .*', (r.get('name') or '').strip(), re.S)
        ]
        if not releases:
            raise Failure('No Brave Origin stable release found')
        newest = max(releases, key=lambda r: version_key(r['tag_name']))
        ver = (newest.get('tag_name') or '').removeprefix('v')
        if not SEMVER.fullmatch(ver):
            raise Failure(f'Unexpected Brave Origin version {ver!r}')
        return {'version': ver, 'release': newest}

    def resolve(self, info, fetcher, run):
        del run
        ver, release = info['version'], info['release']
        asset_name = f'brave-origin_{ver}_amd64.deb'
        assets = {asset['name']: asset for asset in release.get('assets', []) if isinstance(asset, dict) and 'name' in asset}
        if asset_name not in assets or asset_name + '.sha256' not in assets:
            raise Failure(f'Brave Origin {ver} has no {asset_name} with a checksum')
        asset = assets[asset_name]
        digest = (asset.get('digest') or '').removeprefix('sha256:').lower()
        published = fetcher.text(assets[asset_name + '.sha256']['browser_download_url'], max_age=0).split()
        if not HEX64.fullmatch(digest) or not published or published[0].lower() != digest:
            raise Failure(f'Brave Origin {ver} checksums disagree or are missing')
        url = f'https://github.com/brave/brave-browser/releases/download/v{ver}/{asset_name}'
        if asset.get('browser_download_url') != url:
            raise Failure(f'Unexpected download location for Brave Origin {ver}')
        return {'version': ver, 'url': url, 'hash': sri(digest)}


APPS = {
    app.name: app
    for app in (
        GitHubSource('folio', 'Files', 'omacom/folio'),
        GitHubSource('omasnap', 'Omasnap', 'omacom/omasnap'),
        GitHubSource('omawrite', 'Omawrite', 'omacom/omawrite'),
        Codex(),
        ClaudeCode(),
        BraveOrigin(),
    )
}


def installed_apps(software_path=Path('/etc/cybexos/software.json')):
    """Installed managed apps and their running versions from software.json."""
    try:
        data = read(Path(software_path), {})
    except Failure:
        return {}
    if not isinstance(data, dict) or data.get('schema') != 1 or not isinstance(data.get('packages'), list):
        return {}
    found = {}
    for entry in data['packages']:
        if not isinstance(entry, dict):
            continue
        name, ver = entry.get('name'), entry.get('version')
        if name in APPS and isinstance(ver, str) and ver:
            if name not in found or newer(ver, found[name]):
                found[name] = ver
    return found


def release_defaults(path=Path('/etc/cybexos/app-pins.json')):
    """Built-in release default versions declared by the installed system."""
    try:
        data = read(Path(path), {})
    except Failure:
        return {}
    if not isinstance(data, dict) or data.get('schema') != 1 or not isinstance(data.get('defaults'), dict):
        return {}
    return {k: v for k, v in data['defaults'].items() if k in APPS and isinstance(v, str) and v}


def failed_pins(state, release_version=None, now=None):
    """Recently failed (app -> record) entries, pruned by TTL and Cybex OS release."""
    if state is None:
        return {}
    try:
        raw = read(Path(state) / FAILED_PINS_FILE, {}) or {}
    except Failure:
        return {}
    if not isinstance(raw, dict):
        return {}
    current_time = time.time() if now is None else now
    kept = {}
    for name, entry in raw.items():
        if name not in APPS or not isinstance(entry, dict):
            continue
        at = entry.get('at')
        if not isinstance(at, (int, float)) or isinstance(at, bool) or current_time - at >= FAILED_PINS_TTL:
            continue
        if release_version and entry.get('release') and entry.get('release') != release_version:
            continue
        if isinstance(entry.get('version'), str) and entry['version']:
            kept[name] = entry
    return kept


def remember_failure(state, name, ver, error, release_version=None, now=None):
    if state is None or name not in APPS:
        return
    current_time = time.time() if now is None else now
    records = failed_pins(state, release_version=release_version, now=current_time)
    records[name] = {
        'version': ver,
        'error': str(error)[:512],
        'release': release_version or '',
        'at': int(current_time),
    }
    atomic(Path(state) / FAILED_PINS_FILE, records, 0o644)


def clear_failure(state, name):
    if state is None:
        return
    path = Path(state) / FAILED_PINS_FILE
    if not path.exists():
        return
    try:
        records = read(path, {}) or {}
    except Failure:
        return
    if isinstance(records, dict) and name in records:
        records.pop(name, None)
        atomic(path, records, 0o644)


def validate_pin(name, record):
    if name not in APPS:
        raise Failure(f'Unsupported app pin {name!r}')
    if not isinstance(record, dict):
        raise Failure(f'Invalid pin record for {name}')
    ver, url, digest = record.get('version'), record.get('url'), record.get('hash')
    if not isinstance(ver, str) or not SEMVER.fullmatch(ver):
        raise Failure(f'Invalid version for {name}: {ver!r}')
    if not isinstance(url, str):
        raise Failure(f'Missing URL for {name}')
    https(url)
    if not isinstance(digest, str) or not SRI.fullmatch(digest):
        raise Failure(f'Invalid hash for {name}: {digest!r}')
    allowed = {'version', 'url', 'hash'}
    if name == 'claude-code':
        binary = record.get('binarySha256')
        if not isinstance(binary, str) or not HEX64.fullmatch(binary):
            raise Failure(f'Invalid binary checksum for {name}')
        allowed.add('binarySha256')
    extra = set(record) - allowed
    if extra:
        raise Failure(f'Unexpected fields in {name} pin: {", ".join(sorted(extra))}')
    return {key: record[key] for key in sorted(record)}


def read_pins(config):
    """Read /etc/nixos/app-pins.json; returns {} when absent."""
    path = Path(config) / 'app-pins.json'
    if not path.exists():
        return {}
    if path.is_symlink():
        raise Failure('The machine app-pins.json must be a regular file.')
    data = read(path)
    if not isinstance(data, dict) or set(data) != {'schema', 'pins'} or data['schema'] != 1 or not isinstance(data['pins'], dict):
        raise Failure('The machine-owned app-pins.json declaration is invalid. Preserve personal modules.')
    return {name: validate_pin(name, value) for name, value in data['pins'].items()}


def ensure_config(config):
    """Ensure the staged configuration imports ./app-pins.nix without touching personal modules."""
    config = Path(config)
    nix_path = config / 'app-pins.nix'
    json_path = config / 'app-pins.json'
    flake = config / 'flake.nix'
    if not json_path.exists():
        atomic(json_path, {'schema': 1, 'pins': {}}, 0o644)
    if not nix_path.exists():
        atomic(nix_path, APP_PINS_NIX.encode(), 0o644)
    if flake.exists():
        text = flake.read_text()
        if './app-pins.nix' not in text:
            updated, count = re.subn(r'(?<!\S)\./settings\.nix(?!\S)', './settings.nix ./app-pins.nix', text)
            if count != 1:
                raise Failure('Machine flake does not import ./app-pins.nix or ./settings.nix. '
                              'Import ./app-pins.nix in /etc/nixos/flake.nix to enable automatic app updates.')
            atomic(flake, updated.encode(), flake.stat().st_mode & 0o777)


def prune_pins(pins, defaults):
    """Drop pins whose version is no newer than the release's built-in default."""
    return {
        name: record
        for name, record in pins.items()
        if name not in defaults or newer(record['version'], defaults[name])
    }


def write_pins(config, pins):
    """Write validated machine app pins to the staged configuration."""
    validated = {name: validate_pin(name, pins[name]) for name in sorted(pins)}
    ensure_config(config)
    atomic(Path(config) / 'app-pins.json', {'schema': 1, 'pins': validated}, 0o644)
    return validated


def discover(cache, software_path=Path('/etc/cybexos/software.json'), *, max_age=0,
             state=None, release_version=None, fetcher=None, include_failed=False):
    """Discover upstream releases newer than the running system's installed apps."""
    installed = installed_apps(software_path)
    if not installed:
        return {'state': 'current', 'available': '', 'updates': []}
    client = fetcher or PinFetcher(Path(cache) / 'apps', max_age=max_age)
    failed = {} if include_failed else failed_pins(state, release_version=release_version)
    updates, skipped, errors = [], [], {}
    github_blocked = None
    checked = 0
    for name in sorted(installed):
        app = APPS[name]
        if app.uses_github and github_blocked is not None:
            errors[name] = github_blocked
            continue
        try:
            info = app.latest(client)
            checked += 1
        except RateLimited as error:
            github_blocked = str(error)
            errors[name] = github_blocked
            continue
        except Failure as error:
            errors[name] = str(error)
            continue
        if not newer(info['version'], installed[name]):
            continue
        prior = failed.get(name)
        if prior and prior.get('version') == info['version']:
            skipped.append({'name': name, 'title': app.title, 'version': info['version'],
                            'error': prior.get('error', '')})
            continue
        item = {'name': name, 'title': app.title, 'installed': installed[name], 'available': info['version']}
        if 'tag' in info:
            item['tag'] = info['tag']
        updates.append(item)
    if updates:
        summary = ','.join(f"{u['name']}={u['available']}" for u in updates)
        result = {'state': 'available', 'available': summary, 'updates': updates}
    elif checked == 0 and errors:
        result = {'state': 'unreachable', 'available': '', 'updates': [],
                  'error': next(iter(errors.values()))}
    else:
        result = {'state': 'current', 'available': '', 'updates': []}
    if skipped:
        result['skipped'] = skipped
    if errors:
        result['errors'] = errors
    return result


def resolve_updates(cache, software_path, run, *, state=None, release_version=None,
                    fetcher=None, include_failed=False):
    """Resolve and verify all available app updates into pin records.

    Returns (pins_dict, failed_dict) where failed_dict maps app name -> (version, error)
    for any app whose verification or prefetch failed; other apps still proceed.
    """
    installed = installed_apps(software_path)
    if not installed:
        return {}, {}
    client = fetcher or PinFetcher(Path(cache) / 'apps', max_age=0)
    failed_before = {} if include_failed else failed_pins(state, release_version=release_version)
    resolved, failed = {}, {}
    github_blocked = None
    for name in sorted(installed):
        app = APPS[name]
        if app.uses_github and github_blocked is not None:
            continue
        try:
            info = app.latest(client)
        except RateLimited as error:
            github_blocked = str(error)
            continue
        except Failure:
            continue
        if not newer(info['version'], installed[name]):
            continue
        prior = failed_before.get(name)
        if prior and prior.get('version') == info['version']:
            continue
        try:
            pin = validate_pin(name, app.resolve(info, client, run))
            resolved[name] = pin
        except Failure as error:
            failed[name] = (info['version'], str(error))
    return resolved, failed


def match_failed_derivations(derivation_paths, candidate_pins):
    """Return app names in candidate_pins whose derivation appears in derivation_paths."""
    matched = []
    for path in derivation_paths:
        base = path.rsplit('/', 1)[-1]
        drv_name = base.split('-', 1)[1] if '-' in base else base
        if drv_name.endswith('.drv'):
            drv_name = drv_name[:-4]
        for name, pin in candidate_pins.items():
            prefix = f'{name}-{pin["version"]}'
            if drv_name == prefix or drv_name.startswith(prefix + '-') or drv_name.startswith(prefix + '.'):
                if name not in matched:
                    matched.append(name)
    return matched
