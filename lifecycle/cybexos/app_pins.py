"""Machine-managed upstream release pins for Cybex OS vendor applications.

Cybex OS bundles vendor applications whose upstream releases live outside
Nixpkgs (Folio, Omasnap, Omawrite, Brave Origin and Ardia, Stable or
Nightly), or reach Nixpkgs later than their makers' own users (Google Chrome
and 1Password). Each machine discovers, verifies and pins newer releases
locally in /etc/nixos/app-pins.json without waiting for a Cybex OS release.
Claude Code and Codex are not pinned: each account keeps its own newer copy
(tools.py), verified with the classes here.

GitHub-hosted apps use github.com's /releases/latest redirect, git ls-remote
and direct release checksum files rather than api.github.com so they consume
zero anonymous GitHub API quota (preserving the shared 60 req/hr IP budget for
Cybex OS releases) and avoid multi-megabyte release-list JSON responses.

- Codex, Brave Origin and Ardia verify their release archive against the vendor's
  published SHA-256 checksum file over HTTPS; Nix checks the downloaded bytes.
- Claude Code is accepted only when Anthropic's pinned OpenPGP release key has
  signed both release manifests (packed download and unpacked executable).
- Google Chrome and 1Password come from their makers' APT repositories: the
  pinned OpenPGP key signs the Release file, which names the package index,
  which names the package's SHA-256. An older Release than one an update
  already used, or one past its age limit, is refused as a replay.
- Folio, Omasnap and Omawrite resolve their latest release tag to an immutable
  commit tarball URL via git ls-remote and prefetch it into the Nix store.

Staging builds candidate pins with per-app fallback: if an upstream release
breaks a patch or build, only that app stays at its previous working version.
"""
import base64
from email.utils import parsedate_to_datetime
import hashlib
from pathlib import Path
import re
import threading
import time
from urllib.parse import unquote, urljoin, urlsplit

from .common import Failure, atomic, locked, parse, read
from .trust import CHECK_MAX_AGE

HOSTS = {
    'github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
    'codeload.github.com',
    'downloads.claude.ai',
    'dl.google.com',
    'downloads.1password.com',
}
SRI = re.compile(r'^sha256-[A-Za-z0-9+/]{43}=$')
HEX64 = re.compile(r'^[0-9a-f]{64}$')
HEX40 = re.compile(r'^[0-9a-f]{40}$')
SEMVER = re.compile(r'^\d+\.\d+\.\d+$')
NIGHTLY = re.compile(r'^\d+\.\d+\.\d+(-nightly\.\d+)?$')
# Versions that are not X.Y.Z.
VERSIONS = {'ardia-nightly': NIGHTLY, 'google-chrome': re.compile(r'^\d+\.\d+\.\d+\.\d+$')}
# Nixpkgs' own packages: a machine's pin reaches only the copy Cybex OS
# installs, which software.json marks (nix/packages/vendor-apps.nix). A
# personal module's own pkgs.google-chrome stays with Nixpkgs.
FROM_NIXPKGS = {'google-chrome', '1password'}
# Cybex OS's own packages around one, which take its version along
# (nix/packages/native-wayland.nix).
WRAPPERS = {'1password': {'1password-wayland'}}
# A pin whose build failed on this machine is skipped by automatic discovery
# for a week unless upstream ships a newer version or Cybex OS itself updates.
FAILED_PINS_TTL = 7 * 24 * 3600
FAILED_PINS_FILE = 'failed-app-pins.json'
ROLLED_BACK = 'rolled-back-apps.json'
SIGNED_DATES = 'signed-lists.json'
REDIRECTS = 4
APP_PINS_NIX = (
    '{ ... }:\n'
    'let data = builtins.fromJSON (builtins.readFile ./app-pins.json);\n'
    'in {\n'
    '  assertions = [{ assertion = data.schema == 1; message = "Unsupported machine app-pins declaration"; }];\n'
    '  cybexos.apps.pins = data.pins;\n'
    '}\n'
)


def _no_redirect_handler():
    import urllib.request

    class _NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, req, fp, code, msg, headers, newurl):
            return None

    return _NoRedirect


def open_trusted(request, timeout=30):
    """Open an HTTPS request; every redirect must stay on the trusted hosts."""
    import urllib.error
    import urllib.request
    # Followed here: Python's own handler reads a redirect's whole body, of
    # any size, before it goes on.
    opener, url = urllib.request.build_opener(_no_redirect_handler()), request.full_url
    for _ in range(REDIRECTS + 1):
        https(url)
        try:
            return opener.open(urllib.request.Request(url, headers=dict(request.headers)), timeout=timeout)
        except urllib.error.HTTPError as error:
            location = error.headers.get('Location') if error.code in (301, 302, 303, 307, 308) else None
            if not location:
                raise
            error.close()
            url = urljoin(url, location)
    raise Failure('App release endpoint redirects too often')


def https(url):
    parsed = urlsplit(url)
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
    # A nightly comes before the release it leads to: 0.2.53-nightly.9 < 0.2.53.
    base, _, nightly = value.partition('-nightly.')
    return (*(int(part) for part in re.findall(r'\d+', base)), *((-1, int(nightly)) if nightly.isdigit() else (0,)))


def newer(candidate, current):
    left, right = version_key(candidate), version_key(current)
    return bool(left) and (not right or left > right)


def _verified(arguments, key, fingerprint, files):
    """Whether gpg reports one good signature by the pinned primary key.

    The key file comes from its owner's site and may hold newer signing
    subkeys; the pinned primary fingerprint decides. An expired or revoked key
    or signature is never good.
    """
    import subprocess
    home = files['key'].parent
    gpg = ['gpg', '--homedir', str(home), '--batch', '--no-tty', '--no-autostart']
    try:
        dearmored = subprocess.run(gpg + ['--dearmor'], input=key, capture_output=True, timeout=30)
        files['key'].write_bytes(dearmored.stdout)
        verified = subprocess.run(
            gpg + ['--no-default-keyring', '--keyring', str(files['key']),
                   '--trust-model', 'always', '--status-fd', '1', *arguments],
            capture_output=True, text=True, timeout=30,
        )
    except (FileNotFoundError, subprocess.SubprocessError) as error:
        raise Failure('gpg is required to verify signed release manifests') from error
    if dearmored.returncode or verified.returncode:
        return False
    status = [line.split() for line in verified.stdout.splitlines() if line.startswith('[GNUPG:] ')]
    results = [fields[1] for fields in status if len(fields) > 1]
    if results.count('GOODSIG') != 1 or {'BADSIG', 'ERRSIG', 'EXPSIG', 'EXPKEYSIG', 'REVKEYSIG'} & set(results):
        return False
    return any(fields[1] == 'VALIDSIG' and fields[-1] == fingerprint for fields in status if len(fields) > 1)


def signed(data, signature, key, fingerprint):
    """Verify a detached OpenPGP signature against one pinned primary key."""
    import tempfile
    with tempfile.TemporaryDirectory(prefix='cybexos-app-pins-gpg.') as home:
        files = {name: Path(home, name) for name in ('data', 'data.sig', 'key')}
        files['data'].write_bytes(data)
        files['data.sig'].write_bytes(signature)
        return _verified(['--verify', str(files['data.sig']), str(files['data'])], key, fingerprint, files)


def clearsigned(message, key, fingerprint):
    """The text a pinned primary key signed inside a clear-signed message, or None.

    Only gpg's own output counts: what stands around the signed part of the
    file is not covered by the signature.
    """
    import tempfile
    with tempfile.TemporaryDirectory(prefix='cybexos-app-pins-gpg.') as home:
        files = {name: Path(home, name) for name in ('message', 'text', 'key')}
        files['message'].write_bytes(message)
        good = _verified(['--output', str(files['text']), '--decrypt', str(files['message'])], key, fingerprint, files)
        return files['text'].read_bytes() if good and files['text'].is_file() else None


class SignedDates:
    """The date of the newest signed list an update used, per vendor.

    One record for the machine, written only by the updater that installs. A
    check the desktop makes reads it, so a list that is too old for an update
    isn't offered, but never moves it: what an account saw decides nothing.
    """

    # The lists are read at once, a thread each; the file's own lock is for
    # other updaters and doesn't wait.
    turn = threading.Lock()

    def __init__(self, state=None, *, record=False):
        self.path = Path(state) / SIGNED_DATES if state else None
        self.record = record

    def _dates(self):
        value = read(self.path, {})
        if not isinstance(value, dict) or any(type(date) not in (int, float) for date in value.values()):
            raise Failure(f'{self.path} is unreadable. No app was updated from a signed list.')
        return value

    def accept(self, app, date):
        """Refuse a list older than the newest one used, and remember a newer one."""
        if self.path is None:
            return
        if not self.record:
            self._compare(app, date, self._dates())
            return
        with self.turn, locked(self.path.with_suffix('.lock')):
            dates = self._dates()
            self._compare(app, date, dates)
            if date > dates.get(app.name, 0):
                atomic(self.path, dates | {app.name: date}, 0o644)

    @staticmethod
    def _compare(app, date, dates):
        if date < dates.get(app.name, 0):
            raise Failure(f'The {app.title} package list is older than one already used')


def ask(source, question, *arguments):
    """One source's answer. Whatever it published, its fault stays its own."""
    try:
        return getattr(source, question)(*arguments)
    except Failure:
        raise
    except OSError as error:
        raise Failure(f'{source.title} could not be checked ({error.strerror or type(error).__name__}).') from error
    except Exception as error:
        raise Failure(f'{source.title} published something that could not be read.') from error


class PinFetcher:
    """Cached HTTPS client restricted to the app release hosts."""

    def __init__(self, cache, max_age=0, seen=None):
        self.cache = Path(cache)
        self.cache.mkdir(parents=True, exist_ok=True)
        self.max_age = max_age
        self.seen = seen or SignedDates()

    @staticmethod
    def _remembered(meta):
        """What the cache knows of an answer; a damaged note counts as none."""
        try:
            value = read(meta, {})
        except Failure:
            return {}
        return value if isinstance(value, dict) else {}

    def get(self, url, *, limit=2 * 1024 * 1024, accept='*/*', max_age=None):
        https(url)
        name = hashlib.sha256((accept + ' ' + url).encode()).hexdigest()
        body, meta = self.cache / name, self.cache / (name + '.json')
        old = self._remembered(meta)
        now = time.time()
        fetched = old.get('at')
        age_limit = self.max_age if max_age is None else max_age
        if (body.exists() and isinstance(fetched, (int, float)) and not isinstance(fetched, bool)
                and 0 <= now - fetched < age_limit):
            return body.read_bytes()
        headers = {'User-Agent': 'CybexOS-updater/1', 'Accept': accept}
        if old.get('etag') and body.exists():
            headers['If-None-Match'] = old['etag']
        import http.client
        import urllib.error
        import urllib.request
        try:
            with open_trusted(urllib.request.Request(url, headers=headers)) as response:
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
            raise Failure(f'App release endpoint unavailable (HTTP {error.code}).') from error
        except (urllib.error.URLError, http.client.HTTPException, TimeoutError, OSError) as error:
            raise Failure('App release endpoint unreachable. Retry when connected.') from error

    def latest_tag(self, repository, *, max_age=None):
        """Resolve a GitHub repository's /releases/latest redirect tag without api.github.com."""
        url = f'https://github.com/{repository}/releases/latest'
        https(url)
        name = hashlib.sha256(('redirect ' + url).encode()).hexdigest()
        meta = self.cache / (name + '.json')
        old = self._remembered(meta)
        now = time.time()
        fetched = old.get('at')
        age_limit = self.max_age if max_age is None else max_age
        if (isinstance(old.get('tag'), str) and old['tag']
                and isinstance(fetched, (int, float)) and not isinstance(fetched, bool)
                and 0 <= now - fetched < age_limit):
            return old['tag']
        import http.client
        import urllib.error
        import urllib.request
        opener = urllib.request.build_opener(_no_redirect_handler())
        request = urllib.request.Request(url, method='HEAD', headers={'User-Agent': 'CybexOS-updater/1'})
        location = ''
        try:
            with opener.open(request, timeout=30) as response:
                location = response.headers.get('Location') or response.url or ''
        except urllib.error.HTTPError as error:
            if error.code in (301, 302, 303, 307, 308):
                location = error.headers.get('Location') or ''
            else:
                raise Failure(f'App release endpoint unavailable (HTTP {error.code}).') from error
        except (urllib.error.URLError, http.client.HTTPException, TimeoutError, OSError) as error:
            raise Failure('App release endpoint unreachable. Retry when connected.') from error
        https(location)
        prefix = f'/{repository}/releases/tag/'
        path = urlsplit(location).path
        if not path.startswith(prefix):
            raise Failure(f'Unexpected release redirect for {repository}')
        tag = unquote(path[len(prefix):]).strip('/')
        if not tag or '/' in tag:
            raise Failure(f'Unexpected release tag for {repository}')
        atomic(meta, {'tag': tag, 'at': int(now)})
        return tag

    def text(self, url, *, max_age=None):
        try:
            return self.get(url, max_age=max_age).decode()
        except UnicodeDecodeError as error:
            raise Failure('App release metadata is not text') from error


def resolve_git_tag(repository, tag, run):
    """Resolve a GitHub tag to its immutable commit SHA via git ls-remote."""
    url = f'https://github.com/{repository}.git'
    https(url)
    output = run('git', 'ls-remote', url, f'refs/tags/{tag}^{{}}', f'refs/tags/{tag}', timeout=60)
    peeled, direct = '', ''
    for line in output.splitlines():
        fields = line.split()
        if len(fields) != 2 or not HEX40.fullmatch(fields[0]):
            continue
        if fields[1] == f'refs/tags/{tag}^{{}}':
            peeled = fields[0]
        elif fields[1] == f'refs/tags/{tag}':
            direct = fields[0]
    sha = peeled or direct
    if not HEX40.fullmatch(sha):
        raise Failure(f'Could not resolve commit for {repository} {tag}')
    return sha


class GitHubSource:
    """A source-built app pinned to its latest GitHub release tag's commit tarball.

    Its hash is this computer's own, of what it downloaded: no statement by
    the maker backs it, so its updates always wait for a person (VOUCHED).
    """
    vouched = False

    def __init__(self, name, title, repository):
        self.name, self.title, self.repository = name, title, repository

    def latest(self, fetcher):
        tag = fetcher.latest_tag(self.repository)
        ver = tag.removeprefix('v')
        if not SEMVER.fullmatch(ver):
            raise Failure(f'Unexpected {self.title} release tag {tag!r}')
        return {'version': ver, 'tag': tag}

    def resolve(self, info, fetcher, run):
        del fetcher
        ver, tag = info['version'], info['tag']
        sha = resolve_git_tag(self.repository, tag, run)
        url = f'https://codeload.github.com/{self.repository}/tar.gz/{sha}'
        https(url)
        fetched = parse(run('nix', 'store', 'prefetch-file', '--json', url, timeout=300))
        digest = fetched.get('hash') if isinstance(fetched, dict) else None
        if not isinstance(digest, str) or not SRI.fullmatch(digest):
            raise Failure(f'Prefetched {self.title} {ver} archive has no valid content hash')
        return {'version': ver, 'url': url, 'hash': digest}


class Codex:
    """OpenAI Codex stable releases (rust-vX.Y.Z), signed by their release workflow.

    The checksum list and the archive come from the same GitHub release, so
    the archive's Sigstore signature decides: only OpenAI's own release
    workflow, run for exactly this version's tag, can have made it.
    """
    name = 'codex'
    title = 'Codex'
    repository = 'openai/codex'
    asset = 'codex-package-x86_64-unknown-linux-musl.tar.gz'
    sums = 'codex-package_SHA256SUMS'
    signer = 'https://github.com/openai/codex/.github/workflows/rust-release.yml@refs/tags/{}'

    def latest(self, fetcher):
        tag = fetcher.latest_tag(self.repository)
        if not re.fullmatch(r'rust-v\d+\.\d+\.\d+', tag):
            raise Failure(f'Unexpected Codex release tag {tag!r}')
        return {'version': tag.removeprefix('rust-v'), 'tag': tag}

    def resolve(self, info, fetcher, run):
        del run
        ver, tag = info['version'], info['tag']
        sums_url = f'https://github.com/{self.repository}/releases/download/{tag}/{self.sums}'
        published = {}
        for line in fetcher.text(sums_url, max_age=0).splitlines():
            fields = line.split()
            if len(fields) == 2:
                published[fields[1].lstrip('*')] = fields[0].lower()
        digest = published.get(self.asset, '')
        if not HEX64.fullmatch(digest):
            raise Failure(f'Codex {ver} checksum list has no valid entry for {self.asset}')
        url = f'https://github.com/{self.repository}/releases/download/{tag}/{self.asset}'
        from . import sigstore
        try:
            sigstore.verify(fetcher.get(url + '.sigstore', limit=256 * 1024, max_age=0), digest, self.signer.format(tag))
        except sigstore.Unsigned as error:
            raise Failure(f"Codex {ver} is not signed by OpenAI's release workflow. {error}.") from error
        return {'version': ver, 'url': url, 'sha256': digest}


class ClaudeCode:
    """Anthropic Claude Code native releases, OpenPGP manifest verified."""
    name = 'claude-code'
    title = 'Claude Code'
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

    def signed_entries(self, ver, fetcher):
        """The unpacked program's and the packed download's signed entries."""
        key = fetcher.get(self.key, max_age=CHECK_MAX_AGE)
        # The signed manifests are independent. Verify both before using
        # either digest, without waiting for one network round trip to start the other.
        from concurrent.futures import ThreadPoolExecutor
        with ThreadPoolExecutor(max_workers=2) as pool:
            unpacked = pool.submit(self._manifest, ver, 'manifest.json', key, fetcher)
            packed = self._manifest(ver, 'manifest.zst.json', key, fetcher)
            binary = unpacked.result()
        if binary.get('binary') != 'claude' or packed.get('binary') != 'claude.zst':
            raise Failure(f'Unexpected Claude Code {ver} manifest entries')
        return binary, packed


class BraveOrigin:
    """Brave Origin stable releases, checksum verified."""
    name = 'brave-origin'
    title = 'Brave Origin'
    repository = 'brave/brave-browser'

    def latest(self, fetcher):
        tag = fetcher.latest_tag(self.repository)
        ver = tag.removeprefix('v')
        if not SEMVER.fullmatch(ver):
            raise Failure(f'Unexpected Brave Origin release tag {tag!r}')
        return {'version': ver, 'tag': tag}

    def resolve(self, info, fetcher, run):
        del run
        ver, tag = info['version'], info['tag']
        asset_name = f'brave-origin_{ver}_amd64.deb'
        sums_url = f'https://github.com/{self.repository}/releases/download/{tag}/{asset_name}.sha256'
        fields = fetcher.text(sums_url, max_age=0).split()
        digest = fields[0].lower() if fields else ''
        if not HEX64.fullmatch(digest) or (len(fields) > 1 and fields[1].lstrip('*') != asset_name):
            raise Failure(f'Brave Origin {ver} checksum file is invalid')
        url = f'https://github.com/{self.repository}/releases/download/{tag}/{asset_name}'
        return {'version': ver, 'url': url, 'hash': sri(digest)}


class Ardia:
    """Ardia's releases, checksum verified, on the channel that is installed.

    Nightly users get stable releases too (ardia.dev/docs, "Stable or
    Nightly"). Ardia's own Linux updater finds nightlies in the feed attached
    to its latest stable release, which names every version, without GitHub's
    API; a version can be there before, or without, its Linux download.
    """
    repository = 'ardia-browser/ardia'
    feed = 'https://github.com/ardia-browser/ardia/releases/latest/download/appcast.xml'
    listed = re.compile(r'<sparkle:shortVersionString>([^<]{1,40})</sparkle:shortVersionString>')

    def __init__(self, name, title, nightly):
        self.name, self.title, self.nightly = name, title, nightly

    def asset(self, ver):
        return f'Ardia-{ver}-linux-x64.tar.xz'

    def download(self, ver):
        return f'https://github.com/{self.repository}/releases/download/v{ver}/{self.asset(ver)}'

    def latest(self, fetcher):
        if not self.nightly:
            tag = fetcher.latest_tag(self.repository)
            ver = tag.removeprefix('v')
            if not SEMVER.fullmatch(ver):
                raise Failure(f'Unexpected {self.title} release tag {tag!r}')
            return {'version': ver, 'tag': tag}
        feed = fetcher.get(self.feed, limit=8 * 1024 * 1024).decode(errors='replace')
        versions = sorted({ver for ver in self.listed.findall(feed) if NIGHTLY.fullmatch(ver)}, key=version_key, reverse=True)
        error = Failure(f'{self.title} release feed lists no versions')
        for ver in versions[:5]:
            try:
                fetcher.text(self.download(ver) + '.sha256')
            except Failure as missing:
                error = missing
                continue
            return {'version': ver, 'tag': 'v' + ver}
        raise error

    def resolve(self, info, fetcher, run):
        del run
        ver = info['version']
        fields = fetcher.text(self.download(ver) + '.sha256', max_age=0).split()
        digest = fields[0].lower() if fields else ''
        if not HEX64.fullmatch(digest) or (len(fields) > 1 and fields[1].lstrip('*') != self.asset(ver)):
            raise Failure(f'{self.title} {ver} checksum file is invalid')
        return {'version': ver, 'url': self.download(ver), 'hash': sri(digest)}


class AptPackage:
    """A vendor's package from its own signed APT repository.

    Trust runs from the pinned OpenPGP primary key to the clear-signed Release
    file, from there to the package index and from there to the package, each
    by SHA-256. Neither vendor's Release says how long it is valid, so a
    replayed one is recognised by its date: it may not be older than one an
    update already used (SignedDates), nor older than `max_age`.
    """
    index = 'main/binary-amd64/Packages'

    def __init__(self, name, title, *, base, package, key, fingerprint, filename, revision, max_age):
        self.name, self.title, self.base, self.package = name, title, base, package
        self.key, self.fingerprint, self.max_age = key, fingerprint, max_age
        # The package's file name in the pool, and what follows the program's
        # own version in the package's version.
        self.filename, self.revision = filename, revision

    def _release(self, fetcher, max_age):
        """The signed Release file's fields, checked for a replay."""
        key = fetcher.get(self.key, max_age=CHECK_MAX_AGE)
        text = clearsigned(fetcher.get(f'{self.base}/dists/stable/InRelease', max_age=max_age), key, self.fingerprint)
        if text is None:
            raise Failure(f'The {self.title} package list is not signed by its pinned release key')
        fields, name = {}, ''
        for line in text.decode(errors='replace').splitlines():
            if line[:1] in (' ', '\t'):
                fields.setdefault(name, []).append(line.split())
            elif ':' in line:
                name, _, value = line.partition(':')
                if name in fields:
                    raise Failure(f'The {self.title} package list repeats {name}')
                fields[name] = [value.split()] if value.strip() else []
        dates = {}
        for name in ('Date', 'Valid-Until'):
            if name in fields:
                try:
                    dates[name] = parsedate_to_datetime(' '.join(fields[name][0])).timestamp()
                except (IndexError, TypeError, ValueError) as error:
                    raise Failure(f'The {self.title} package list has no valid {name}') from error
        now, dated = time.time(), dates.get('Date')
        if dated is None or dated > now + 24 * 3600:
            raise Failure(f'The {self.title} package list has no valid date')
        if now - dated > self.max_age or dates.get('Valid-Until', now) < now:
            raise Failure(f'The {self.title} package list is out of date')
        fetcher.seen.accept(self, dated)
        return fields

    def _entry(self, fetcher, max_age):
        """The package's newest entry in the signed index."""
        listed = [row for row in self._release(fetcher, max_age).get('SHA256', []) if row[-1:] == [self.index]]
        if len(listed) != 1 or len(listed[0]) != 3 or not HEX64.fullmatch(listed[0][0]) or not listed[0][1].isdecimal():
            raise Failure(f'The {self.title} package list names no package index')
        body = fetcher.get(f'{self.base}/dists/stable/{self.index}', max_age=max_age)
        if len(body) != int(listed[0][1]) or hashlib.sha256(body).hexdigest() != listed[0][0]:
            raise _IndexChanged(f'The {self.title} package index differs from its signed list')
        found = []
        for paragraph in body.decode(errors='replace').split('\n\n'):
            fields = dict(line.split(': ', 1) for line in paragraph.splitlines() if ': ' in line and line[:1] not in ' \t')
            if fields.get('Package') == self.package and fields.get('Architecture') == 'amd64':
                found.append(fields)
        for fields in sorted(found, key=lambda item: version_key(item.get('Version', '')), reverse=True):
            ver, revision = re.fullmatch(r'(.*?)(-\d+)?', fields.get('Version', ''), re.DOTALL).groups()
            if not VERSIONS.get(self.name, SEMVER).fullmatch(ver) or bool(revision) != self.revision:
                raise Failure(f'Unexpected {self.title} version {fields.get("Version", "")[:40]!r}')
            if fields.get('Filename') != self.filename.format(ver + (revision or '')):
                raise Failure(f'Unexpected {self.title} {ver} package file')
            return ver, fields
        raise Failure(f'The {self.title} package index does not list {self.package}')

    def _current(self, fetcher, max_age=None):
        try:
            return self._entry(fetcher, max_age)
        except _IndexChanged:
            # Published between the two downloads, or one came from a cache.
            return self._entry(fetcher, 0)

    def latest(self, fetcher):
        return {'version': self._current(fetcher)[0]}

    def resolve(self, info, fetcher, run):
        del run
        ver, fields = self._current(fetcher, 0)
        if ver != info['version']:
            raise Failure(f'{self.title} {info["version"]} is no longer the published version')
        return {'version': ver, 'url': f'{self.base}/{fields["Filename"]}', 'hash': sri(fields.get('SHA256', '').lower())}


class _IndexChanged(Failure):
    """The package index and the signed list that names it don't belong together."""


# Where each key was read, and what it was compared with, on 2026-12-24:
# docs/updates.md, "Signing keys".
CHROME = AptPackage(
    'google-chrome', 'Google Chrome', base='https://dl.google.com/linux/chrome/deb', package='google-chrome-stable',
    key='https://dl.google.com/linux/linux_signing_key.pub', fingerprint='EB4C1BFD4F042F6DDDCCEC917721F63BD38B4796',
    filename='pool/main/g/google-chrome-stable/google-chrome-stable_{}_amd64.deb', revision=True,
    # The same list names Canary, which Google publishes about daily.
    max_age=30 * 24 * 3600)
ONEPASSWORD = AptPackage(
    '1password', '1Password', base='https://downloads.1password.com/linux/debian/amd64', package='1password',
    key='https://downloads.1password.com/linux/keys/1password.asc', fingerprint='3FEF9748469ADBE15DA7CA80AC2D62742012EA22',
    filename='pool/main/1/1password/1password-{}.amd64.deb', revision=False,
    # Signed again only with a release, which can be weeks apart.
    max_age=180 * 24 * 3600)

# Claude Code and Codex, which every account updates for itself (tools.py).
# Machines had pins for them until this moved out of the system; read_pins
# leaves those out and the next prepared update drops them.
TOOLS = {tool.name: tool for tool in (Codex(), ClaudeCode())}
APPS = {
    app.name: app
    for app in (
        GitHubSource('folio', 'Files', 'omacom/folio'),
        GitHubSource('omasnap', 'Omasnap', 'omacom/omasnap'),
        GitHubSource('omawrite', 'Omawrite', 'omacom/omawrite'),
        BraveOrigin(),
        CHROME,
        ONEPASSWORD,
        Ardia('ardia', 'Ardia', nightly=False),
        Ardia('ardia-nightly', 'Ardia Nightly', nightly=True),
    )
}
# Apps whose maker states what the download must be, by a signature or a
# published checksum. Only these may ever install themselves.
VOUCHED = {name for name, app in APPS.items() if getattr(app, 'vouched', True)}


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
        if name in FROM_NIXPKGS and entry.get('pin') != name:
            continue
        # The person's own copy (Ardia from its maker's flake): no pin reaches
        # it, so an update offered here would be offered forever.
        if entry.get('origins') == ['personal']:
            continue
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


def remember_rollback(state, record):
    """Keep the exact rejected combination visible to unprivileged discovery.

    A desktop failure does not establish that either individual package is
    broken. A different set of updates or a different system can still work.
    """
    if record.get('scope') == 'apps' and record.get('appUpdates'):
        try:
            atomic(state / ROLLED_BACK, {key: record[key] for key in
                                        ('id', 'appUpdates', 'previousSystem', 'baseline')}, 0o644)
        except OSError:
            # This discovery hint must never prevent recovery. The private
            # failed.json record still blocks staging the rejected system.
            pass


def after_rollback(result, state, working, system):
    if result.get('state') != 'available':
        return result
    from .config_tree import config_digest
    try:
        held = read(state / ROLLED_BACK, {})
        if (isinstance(held, dict) and held.get('appUpdates') == result['available']
                and held.get('previousSystem') == str(system.resolve())
                and held.get('baseline') == config_digest(working)):
            return result | {'state': 'rolled-back', 'available': '', 'transaction': held['id']}
    except (Failure, OSError, KeyError):
        # Discovery is advisory. Staging still enforces the failed-system guard.
        pass
    return result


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
    if not isinstance(ver, str) or not VERSIONS.get(name, SEMVER).fullmatch(ver):
        raise Failure(f'Invalid version for {name}: {ver!r}')
    if not isinstance(url, str):
        raise Failure(f'Missing URL for {name}')
    https(url)
    if not isinstance(digest, str) or not SRI.fullmatch(digest):
        raise Failure(f'Invalid hash for {name}: {digest!r}')
    extra = set(record) - {'version', 'url', 'hash'}
    if extra:
        raise Failure(f'Unexpected fields in {name} pin: {", ".join(sorted(extra))}')
    return {key: record[key] for key in sorted(record)}


def declared(config):
    """Every entry in /etc/nixos/app-pins.json, unchecked; {} when it is absent."""
    path = Path(config) / 'app-pins.json'
    if not path.exists():
        return {}
    if path.is_symlink():
        raise Failure('The machine app-pins.json must be a regular file.')
    data = read(path)
    if not isinstance(data, dict) or set(data) != {'schema', 'pins'} or data['schema'] != 1 or not isinstance(data['pins'], dict):
        raise Failure('The machine-owned app-pins.json declaration is invalid. Preserve personal modules.')
    return data['pins']


def read_pins(config):
    """The machine's valid pins, without the retired ones for Claude Code and Codex."""
    return {name: validate_pin(name, value) for name, value in declared(config).items() if name not in TOOLS}


def retired(config):
    """Whether the machine still declares pins that no longer do anything."""
    return any(name in TOOLS for name in declared(config))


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


def _check_latest(installed, client):
    """Query latest upstream versions for installed apps concurrently."""
    names = sorted(installed)

    def probe(name):
        try:
            return name, ask(APPS[name], 'latest', client), None
        except Failure as error:
            return name, None, str(error)

    if len(names) <= 1:
        return [probe(name) for name in names]
    from concurrent.futures import ThreadPoolExecutor
    with ThreadPoolExecutor(max_workers=len(names)) as pool:
        return list(pool.map(probe, names))


def discover(cache, software_path=Path('/etc/cybexos/software.json'), *, max_age=0,
             state=None, release_version=None, fetcher=None, include_failed=False):
    """Discover upstream releases newer than the running system's installed apps."""
    installed = installed_apps(software_path)
    if not installed:
        return {'state': 'current', 'available': '', 'updates': []}
    client = fetcher or PinFetcher(Path(cache) / 'apps', max_age=max_age, seen=SignedDates(state))
    failed = {} if include_failed else failed_pins(state, release_version=release_version)
    updates, skipped, errors = [], [], {}
    checked = 0
    for name, info, error in _check_latest(installed, client):
        app = APPS[name]
        if error is not None:
            errors[name] = error
            continue
        checked += 1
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
                    fetcher=None, include_failed=False, max_age=0):
    """Resolve and verify all available app updates into pin records.

    Returns (pins_dict, failed_dict) where failed_dict maps app name -> (version, error)
    for any app whose verification or prefetch failed; other apps still proceed.
    """
    installed = installed_apps(software_path)
    if not installed:
        return {}, {}
    # A background stage can reuse the latest tags it just discovered.
    # Per-version checksums and signed manifests are still verified afresh.
    client = fetcher or PinFetcher(Path(cache) / 'apps', max_age=max_age, seen=SignedDates(state, record=True))
    failed_before = {} if include_failed else failed_pins(state, release_version=release_version)
    resolved, failed = {}, {}
    for name, info, error in _check_latest(installed, client):
        if error is not None:
            continue
        if not newer(info['version'], installed[name]):
            continue
        prior = failed_before.get(name)
        if prior and prior.get('version') == info['version']:
            continue
        app = APPS[name]
        try:
            pin = validate_pin(name, ask(app, 'resolve', info, client, run))
            resolved[name] = pin
        except Failure as resolve_error:
            failed[name] = (info['version'], str(resolve_error))
    return resolved, failed


def _derivation(path):
    """The name of a store derivation, without its hash and suffix."""
    base = path.rsplit('/', 1)[-1]
    return (base.split('-', 1)[1] if '-' in base else base).removesuffix('.drv')


def is_download(path, name, pin):
    """Whether a derivation is a pin's download: named after its file, or as the recipe names it."""
    return _derivation(path) in (unquote(urlsplit(pin['url']).path).rsplit('/', 1)[-1], f"{name}-{pin['version']}.tar.gz")


def match_failed_derivations(derivation_paths, candidate_pins):
    """Return app names in candidate_pins whose derivation appears in derivation_paths."""
    matched = []
    for path in derivation_paths:
        found = _derivation(path)
        for name, pin in candidate_pins.items():
            prefix = f'{name}-{pin["version"]}'
            if name not in matched and (found == prefix or found.startswith((prefix + '-', prefix + '.'))
                                        or is_download(path, name, pin)):
                matched.append(name)
    return matched
