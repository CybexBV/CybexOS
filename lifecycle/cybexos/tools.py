"""Claude Code and Codex for one account, kept current outside the system.

Every Cybex OS release ships a pinned copy of both. This keeps a newer one in
the account's own data folder within hours of a vendor's release: no password,
no system rebuild, no boot entry, no restart. The `claude` and `codex` commands
(nix/packages/agent-tools) start whichever is newer.

    ${XDG_DATA_HOME:-~/.local/share}/cybexos/tools/<name>/
      current          the version the command starts, one line
      record.json      what this module made, refused and last failed at
      versions/<v>/    one complete, verified release

Nobody but this account and root may be able to change any of it, or a folder
above it; otherwise the system's own copy runs.

A release counts only after its publisher's check (app_pins.TOOLS), a size
limit, a safe unpacking and one run in an empty home. It becomes a folder in
one rename and the chosen one in another, so an interrupted update leaves the
working version alone. Nothing here runs as root, and nothing it did not make
is replaced or removed.
"""
import contextlib
import hashlib
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import time

# The desktop asks for the choice with every status poll (cli.with_tools), so
# what only an update needs (app_pins, tarfile) is imported there.
from . import paths
from .common import Failure, atomic, locked, read, syncdir

# The tools this system ships and their versions (nix/modules/agent-tools.nix).
SHIPPED = Path('/etc/cybexos/tools.json')
# The launcher reads the same shape (nix/packages/agent-tools/launch.sh).
VERSION = re.compile(r'(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})')
WORK = re.compile(r'\.work-[0-9a-f]{16}')
BLOCK = 1024 * 1024
DOWNLOAD_LIMIT = 1024 ** 3
UNPACKED_LIMIT = 3 * 1024 ** 3
MEMBERS_LIMIT = 5000
DOWNLOAD_SECONDS = 3600
# A release that failed its check or doesn't run here is not downloaded again
# by the timer for a day. Asking by hand always tries.
RETRY_SECONDS = 24 * 3600
FOREIGN = 'Files that Cybex OS did not make, or that other accounts can change, are in the way. They were left unchanged.'


class Foreign(Failure):
    """Something this module did not make is where its files belong."""


class Interrupted(Failure):
    """The network's fault: the next run may simply try again."""


def home(variable, default):
    """An XDG folder. Relative paths don't count: they would depend on where a command runs."""
    value = os.environ.get(variable, '')
    if value.startswith('/'):
        return Path(value)
    value = os.environ.get('HOME', '')
    if not value.startswith('/'):
        raise Foreign('HOME does not name a folder of this account, so Cybex OS keeps no tools for it.')
    return Path(value) / default


def data_home():
    return home('XDG_DATA_HOME', '.local/share')


def config_home():
    return home('XDG_CONFIG_HOME', '.config')


def key(version):
    match = VERSION.fullmatch(version) if isinstance(version, str) else None
    return tuple(int(part) for part in match.groups()) if match else ()


# ---- the account's choice ---------------------------------------------------

def automatic(choice=None):
    """Whether this account's tools update on their own: yes, unless turned off.

    The choice belongs to the account; an unreadable one counts as off. The
    machine-wide policy from before 24 December 2026 says nothing: its "off"
    was the default, written with every other update choice.
    """
    try:
        own = read(choice or config_home() / 'cybexos/tools.json', {})
        return own.get('automatic') is True if own else True
    except (Failure, OSError, AttributeError):
        return False


def choose(enabled, choice=None):
    account()
    atomic(choice or config_home() / 'cybexos/tools.json', {'schema': 1, 'automatic': bool(enabled)}, 0o644)
    return bool(enabled)


def is_root():
    """Root's commands always run the copy the system ships (launch.sh)."""
    return 0 in (os.getuid(), os.geteuid()) or os.getuid() != os.geteuid()


def account():
    if is_root():
        raise Failure('Claude Code and Codex update for each account. Run this as yourself, without sudo.')


# ---- downloading and unpacking ----------------------------------------------

def download(url, target, *, sha256, size=None, limit=DOWNLOAD_LIMIT, clock=time.monotonic):
    """Fetch one file from a trusted host, never past its size, and check it."""
    import http.client
    import urllib.error
    import urllib.request

    from . import app_pins
    digest, done, started = hashlib.sha256(), 0, clock()
    request = urllib.request.Request(url, headers={'User-Agent': 'CybexOS-updater/1', 'Accept': '*/*'})

    def received(response):
        try:
            return response.read(BLOCK)
        except (OSError, http.client.HTTPException) as error:
            raise Interrupted('The download was interrupted') from error

    try:
        with app_pins.open_trusted(request) as response, open(target, 'xb') as sink:
            length = response.headers.get('Content-Length') or ''
            expected = size if size is not None else int(length) if length.isdecimal() else None
            if (expected or 0) > limit:
                raise Failure('The download exceeds its size limit')
            if shutil.disk_usage(target.parent).free < 4 * (expected or limit // 4):
                raise Failure('There is not enough free space for this update')
            while block := received(response):
                done += len(block)
                if done > (limit if expected is None else expected):
                    raise Failure('The download is larger than its publisher says')
                if clock() - started > DOWNLOAD_SECONDS:
                    raise Interrupted('The download took too long')
                digest.update(block)
                sink.write(block)
    except urllib.error.HTTPError as error:
        raise Interrupted(f'The download is unavailable (HTTP {error.code})') from error
    except (urllib.error.URLError, http.client.HTTPException, TimeoutError, ConnectionError) as error:
        raise Interrupted('The download was interrupted') from error
    if expected is not None and done < expected:
        raise Interrupted('The download was interrupted')
    if digest.hexdigest() != sha256:
        raise Failure('The download differs from the published release')


def unpack_claude(packed, folder, *, sha256, size):
    """Unpack the single program, never past its signed size, and check it."""
    digest, done = hashlib.sha256(), 0
    with (subprocess.Popen(['zstd', '-dcq', '--', str(packed)], stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as unpacker,
          open(folder / 'claude', 'xb') as sink):
        while block := unpacker.stdout.read(BLOCK):
            done += len(block)
            if done > size:
                unpacker.kill()
                break
            digest.update(block)
            sink.write(block)
        os.fchmod(sink.fileno(), 0o755)
        sink.flush()
        os.fsync(sink.fileno())
    if done != size or digest.hexdigest() != sha256 or unpacker.returncode:
        raise Failure('The unpacked program differs from the signed release')


def unpack_codex(packed, folder, version):
    """Unpack OpenAI's package whole: plain files and folders inside `folder` only."""
    import tarfile
    total = 0
    try:
        with tarfile.open(packed, 'r|gz') as archive:
            for count, member in enumerate(archive, 1):
                parts = [part for part in member.name.split('/') if part not in ('', '.')]
                total += member.size
                if (count > MEMBERS_LIMIT or total > UNPACKED_LIMIT or member.name.startswith('/') or '..' in parts
                        or not (member.isreg() or member.isdir())):
                    raise Failure('The Codex package holds something unexpected')
                target = folder.joinpath(*parts)
                if member.isdir():
                    target.mkdir(parents=True, exist_ok=True)
                    continue
                target.parent.mkdir(parents=True, exist_ok=True)
                with archive.extractfile(member) as source, open(target, 'xb') as sink:
                    shutil.copyfileobj(source, sink, BLOCK)
                    os.fchmod(sink.fileno(), 0o755 if member.mode & 0o111 else 0o644)
                    sink.flush()
                    os.fsync(sink.fileno())
    except (tarfile.TarError, EOFError, OSError, ValueError) as error:
        raise Failure('The Codex package could not be unpacked') from error
    # Codex finds its helpers through this file, so they must all be there.
    layout = read(folder / 'codex-package.json', {}) or {}
    named = [layout.get(name) for name in ('entrypoint', 'execServer', 'resourcesDir', 'pathDir')] if isinstance(layout, dict) else [None]
    if layout.get('version') != version or named[0] != 'bin/codex' or not all(
            isinstance(name, str) and name and not name.startswith('/') and '..' not in name.split('/')
            and (folder / name).exists() for name in named):
        raise Failure('The Codex package is not complete')


class Tool:
    """How one tool is found, fetched and started."""

    def __init__(self, name, title, command, program, answer):
        self.name, self.title, self.command, self.program, self.answer = name, title, command, program, answer

    @property
    def vendor(self):
        from . import app_pins
        return app_pins.TOOLS[self.name]

    def latest(self, fetcher):
        info = self.vendor.latest(fetcher)
        if not VERSION.fullmatch(info['version']):
            raise Failure(f'Unexpected {self.title} version {info["version"][:40]!r}')
        return info

    def fetch(self, info, fetcher, work, folder):
        """Put one verified release in `folder`."""
        version, packed = info['version'], work / 'download'
        if self.name == 'claude-code':
            binary, listed = self.vendor.signed_entries(version, fetcher)
            for entry in (binary, listed):
                if type(entry.get('size')) is not int or not 0 < entry['size'] <= DOWNLOAD_LIMIT:
                    raise Failure(f'Claude Code {version} has an unexpected size')
            download(f'{self.vendor.base}/{version}/{self.vendor.platform}/claude.zst', packed,
                     sha256=listed['checksum'].lower(), size=listed['size'])
            unpack_claude(packed, folder, sha256=binary['checksum'].lower(), size=binary['size'])
        else:
            pin = self.vendor.resolve(info, fetcher, None)
            download(pin['url'], packed, sha256=pin['sha256'])
            unpack_codex(packed, folder, version)
        packed.unlink()

    def runs(self, folder, work, version):
        """One run in an empty home: no account, settings or question to its maker.

        The environment is empty too, so a release is tried as a systemd user
        service starts it, through nix-ld's own defaults.
        """
        home = work / 'home'
        home.mkdir()
        try:
            result = subprocess.run(
                [str(folder / self.program), '--version'], cwd=home, stdin=subprocess.DEVNULL, capture_output=True,
                text=True, errors='replace', timeout=60,
                env={'HOME': str(home), 'TMPDIR': str(home), 'PATH': os.environ.get('PATH', '/usr/bin:/bin'), 'LANG': 'C.UTF-8',
                     'DISABLE_AUTOUPDATER': '1', 'CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC': '1'})
        except (OSError, subprocess.SubprocessError):
            return False
        return result.returncode == 0 and result.stdout.strip() == self.answer.format(version)


TOOLS = {tool.name: tool for tool in (
    Tool('claude-code', 'Claude Code', 'claude', 'claude', '{} (Claude Code)'),
    Tool('codex', 'Codex', 'codex', 'bin/codex', 'codex-cli {}'))}


# ---- one tool's folder ------------------------------------------------------

def root_here():
    """Whose files are root's: in a sandbox that doesn't know root, the kernel's stand-in."""
    try:
        mapped = [line.split() for line in Path('/proc/self/uid_map').read_text().splitlines()]
        if not any(first == '0' and int(count) for first, _, count in mapped):
            return int(Path('/proc/sys/kernel/overflowuid').read_text())
    except (OSError, ValueError):
        pass
    return 0


def exposed(folder):
    """The first folder from the root down to this one that others can change, or None.

    As it is written and as it really is, past any links. A folder everybody
    may write to, such as /tmp, is fine when only owners may rename in it.
    """
    root = root_here()
    for whole in dict.fromkeys((Path(folder), Path(os.path.realpath(folder)))):
        for path in reversed((whole, *whole.parents)):
            try:
                found = os.lstat(path)
            except FileNotFoundError:
                break  # Made by this account later, inside what was just checked.
            except OSError:
                return path
            shared = found.st_mode & 0o022 and not stat.S_ISLNK(found.st_mode)
            if found.st_uid not in (root, os.geteuid()) or shared and not (found.st_uid == root and found.st_mode & stat.S_ISVTX):
                return path
    return None


def kind(path):
    """What is at this very path, or 'foreign' when it isn't plainly this account's alone."""
    try:
        found = os.lstat(path)
    except FileNotFoundError:
        return None
    except OSError:  # Somebody else's home, or a file where a folder belongs.
        return 'foreign'
    if found.st_uid != os.geteuid() or not stat.S_ISLNK(found.st_mode) and found.st_mode & 0o022:
        return 'foreign'
    return 'folder' if stat.S_ISDIR(found.st_mode) else 'file' if stat.S_ISREG(found.st_mode) else 'foreign'


def expect(path, wanted):
    if kind(path) not in (None, wanted):
        raise Foreign(FOREIGN)
    return kind(path) is not None


class Copies:
    """This account's own copies of one tool."""

    def __init__(self, tool, shipped, base=None):
        self.tool, self.shipped = tool, shipped
        self.base = Path(base) if base else data_home() / 'cybexos/tools'
        self.root = self.base / tool.name
        self.current, self.versions, self.file = self.root / 'current', self.root / 'versions', self.root / 'record.json'

    def record(self):
        """Our record, after checking that everything it names is still ours."""
        empty = {'schema': 1, 'versions': [], 'refused': [], 'work': '', 'failed': None}
        if path := exposed(self.base.parent):
            raise Foreign(f'Other accounts can change {path}, so Cybex OS keeps no tools below it.')
        if not expect(self.base, 'folder') or not expect(self.root, 'folder'):
            return empty
        # A first run killed while it wrote its record leaves only that write's
        # own temporary file (common.atomic).
        try:
            if all(name.startswith('.publish-') and kind(self.root / name) == 'file' for name in os.listdir(self.root)):
                return empty
        except OSError as error:
            raise Foreign(f'{self.root} can not be read, so {self.tool.title} does not update.') from error
        if not expect(self.file, 'file'):
            raise Foreign(FOREIGN)
        try:
            record = read(self.file)
            if (record.keys() != empty.keys() or record['schema'] != 1
                    or any(not VERSION.fullmatch(item) for name in ('versions', 'refused') for item in record[name])
                    or not (record['work'] == '' or WORK.fullmatch(record['work']))
                    or not isinstance(record['failed'], (dict, type(None)))):
                raise ValueError
        except (Failure, OSError, AttributeError, TypeError, ValueError):
            raise Foreign(FOREIGN) from None
        expect(self.current, 'file')
        expect(self.versions, 'folder')
        for version in record['versions']:
            expect(self.versions / version, 'folder')
        return record

    def save(self, record):
        atomic(self.file, record)

    def complete(self, version):
        """Whether every part of a copy is there and this account's alone, as the launcher asks."""
        folder, program = self.versions / version, self.versions / version / self.tool.program

        def unreadable(error):
            raise error

        try:
            parts = [Path(directory, name) for directory, folders, files in os.walk(folder, onerror=unreadable)
                     for name in (*folders, *files)]
        except OSError:
            return False
        return (kind(self.versions) == kind(folder) == 'folder' and kind(program) == 'file' and os.access(program, os.X_OK)
                and all(kind(part) in ('folder', 'file') for part in parts))

    def chosen(self):
        """The copy the command starts, or None when it starts the system's own."""
        try:
            versions = self.record()['versions']
            version = self.current.read_text(errors='replace')[:64].strip()
        except (Failure, OSError):
            return None
        if version not in versions:
            return None
        return version if key(version) > key(self.shipped) and self.complete(version) else None

    def running(self):
        return self.chosen() or self.shipped

    def install(self, record, info, fetcher):
        """Fetch one release beside the working one, then switch in one step."""
        version = info['version']
        if version not in record['versions'] and kind(self.versions / version):
            raise Foreign(FOREIGN)
        import secrets
        # Recorded first, so the next run may clear what a cut-off run leaves.
        record['work'] = f'.work-{secrets.token_hex(8)}'
        self.save(record)
        work = self.root / record['work']
        work.mkdir(mode=0o700)
        try:
            folder = work / 'release'
            folder.mkdir(mode=0o755)
            self.tool.fetch(info, fetcher, work, folder)
            if not self.tool.runs(folder, work, version):
                raise Failure(f'{self.tool.title} {version} does not run on this computer')
            for directory, _, _ in os.walk(folder, topdown=False):
                syncdir(directory)
            if version not in record['versions']:
                record['versions'].append(version)
                self.save(record)
            self.versions.mkdir(mode=0o755, exist_ok=True)
            if kind(self.versions / version):
                os.rename(self.versions / version, work / 'replaced')
            os.rename(folder, self.versions / version)
            syncdir(self.versions)
            atomic(self.current, f'{version}\n'.encode(), 0o644)
        finally:
            self.clear(record)

    def clear(self, record):
        """Remove the unfinished download our record names."""
        if record['work']:
            work = self.root / record['work']
            if kind(work) == 'folder':
                shutil.rmtree(work, ignore_errors=True)
            record['work'] = ''
            self.save(record)

    def previous(self, record):
        """The newest working copy older than the chosen one, or None for the system's own."""
        now = self.chosen()
        older = [version for version in record['versions'] if version not in record['refused']
                 and key(self.shipped) < key(version) < key(now) and self.complete(version)]
        return max(older, key=key, default=None)

    def prune(self, record):
        """Keep the chosen copy and the one before it; the rest go once unused."""
        chosen = self.chosen()
        if chosen is None and kind(self.current):
            self.current.unlink()
        keep = {chosen, self.previous(record)} if chosen else set()
        running = set()
        for process in filter(str.isdigit, os.listdir('/proc')):
            with contextlib.suppress(OSError):
                running.add(os.readlink(f'/proc/{process}/exe'))
        for version in [version for version in record['versions'] if version not in keep]:
            folder = self.versions / version
            if any(path.startswith(f'{folder.resolve()}/') for path in running):
                continue
            shutil.rmtree(folder, ignore_errors=True)
            if not kind(folder):
                record['versions'].remove(version)
        self.save(record)

    def rollback(self, record):
        """Go back one version and never take this one again. Returns (from, to)."""
        version = self.chosen()
        if version is None:
            raise Failure(f'{self.tool.title} already runs the version that comes with Cybex OS.')
        target = self.previous(record)
        # For good: its maker can point back at it after a newer one, or that
        # newer one can be rolled back too.
        record['refused'] = sorted({*record['refused'], version}, key=key)
        self.save(record)
        if target:
            atomic(self.current, f'{target}\n'.encode(), 0o644)
        else:
            self.current.unlink()
            syncdir(self.root)
        self.prune(record)
        return version, target or self.shipped


# ---- what the commands ask --------------------------------------------------

def shipped(path=None):
    """The tools this system ships: name -> version. Empty without per-account copies."""
    try:
        value = read(path or SHIPPED, {})
    except (Failure, OSError):
        return {}
    if not isinstance(value, dict) or value.get('schema') != 1 or not isinstance(value.get('tools'), dict):
        return {}
    return {name: version for name, version in value['tools'].items() if name in TOOLS and key(version)}


def versions(path=None, base=None):
    """What `claude` and `codex` really start for this account: name -> version."""
    found = shipped(path)
    if is_root():
        return found
    return {row['name']: row['installed'] for row in status(path, base)}


def overlay(packages, path=None, base=None):
    """Inventory rows with the versions this account really runs."""
    running = versions(path, base)
    return [row | {'version': running[row['name']], 'systemVersion': row.get('version', '')}
            if isinstance(row, dict) and row.get('name') in running and row.get('version') != running[row['name']]
            else row for row in packages]


def status(path=None, base=None):
    """One row per tool, from this account's files alone."""
    rows = []
    for name, version in sorted(shipped(path).items()):
        row = {'name': name, 'title': TOOLS[name].title, 'command': TOOLS[name].command, 'installed': version,
               'shipped': version, 'source': 'system', 'state': 'current', 'available': '', 'error': ''}
        rows.append(row)
        if is_root():
            continue
        try:
            copies = Copies(TOOLS[name], version, base)
            if chosen := copies.chosen():
                row |= {'installed': chosen, 'source': 'account'}
            row['error'] = str((copies.record()['failed'] or {}).get('error') or '')
        except Foreign as error:
            row |= {'state': 'foreign', 'error': str(error)}
        except OSError as error:
            # The desktop asks this with every status: an odd folder is said, not raised.
            row |= {'state': 'foreign', 'error': f'The folder of {TOOLS[name].title} can not be read ({error.strerror}).'}
    return rows


def discover(cache=None, *, max_age=0, path=None, base=None, fetcher=None):
    """Which newer versions exist. Changes nothing that is installed."""
    from . import app_pins
    rows = status(path, base)
    client = fetcher or fetching(cache, max_age)

    def look(row):
        if row['state'] == 'foreign':
            return
        try:
            version = app_pins.ask(TOOLS[row['name']], 'latest', client)['version']
        except Failure as error:
            row |= {'state': 'unreachable', 'error': str(error)}
            return
        if key(version) > key(row['installed']):
            refused = Copies(TOOLS[row['name']], row['shipped'], base).record()['refused']
            row |= {'available': version, 'state': 'refused' if version in refused else 'available'}

    from concurrent.futures import ThreadPoolExecutor
    with ThreadPoolExecutor(max_workers=max(1, len(rows))) as pool:
        list(pool.map(look, rows))
    states = {row['state'] for row in rows}
    return {'state': 'available' if 'available' in states else 'unreachable' if states == {'unreachable'} else 'current',
            'automatic': not is_root() and automatic(), 'tools': rows}


def fetching(cache=None, max_age=0):
    from . import app_pins
    return app_pins.PinFetcher(Path(cache or home('XDG_CACHE_HOME', '.cache') / 'cybexos/cache') / 'apps', max_age=max_age)


@contextlib.contextmanager
def working(base=None):
    """The one lock all of this account's tool changes take; yields False when busy."""
    account()
    base = Path(base) if base else data_home() / 'cybexos/tools'
    # Whatever this account's own mask, others can't change what is made here.
    before = os.umask(0o022)
    os.umask(before | 0o022)
    try:
        base.parent.mkdir(parents=True, exist_ok=True)
        with contextlib.suppress(FileExistsError):
            base.mkdir(mode=0o700)
        if kind(base) != 'folder' or kind(base / '.lock') not in (None, 'file'):
            raise Foreign(FOREIGN)
        with locked(base / '.lock', skip_busy=True) as free:
            yield free
    finally:
        os.umask(before)


def update(names=None, *, background=False, path=None, base=None, fetcher=None, progress=None, is_metered=None,
           now=time.time):
    """Bring this account's tools up to date. One tool's failure never stops the other."""
    account()
    if paths.is_arch():
        raise Failure('On Arch Linux, Claude Code and Codex come with the system updates.')
    if background:
        if not automatic():
            return {'skipped': 'off', 'tools': status(path, base)}
        from .automatic import metered
        if (is_metered or metered)():
            return {'skipped': 'metered', 'tools': status(path, base)}
    with working(base) as free:
        if not free:
            if background:
                return {'skipped': 'busy', 'tools': status(path, base)}
            raise Failure('Claude Code and Codex are already being updated.')
        rows = {row['name']: row for row in status(path, base)}
        client = fetcher or fetching()
        for name, row in rows.items():
            if names and name not in names:
                continue
            _update(TOOLS[name], row, client, background, base, progress, now)
        return {'tools': list(rows.values())}


def _update(tool, row, client, background, base, progress, now):
    from . import app_pins
    copies, version = Copies(tool, row['shipped'], base), ''
    try:
        record = copies.record()
    except Foreign as error:
        row |= {'state': 'foreign', 'error': str(error)}
        return
    try:
        copies.root.mkdir(mode=0o700, exist_ok=True)
        copies.clear(record)
        before = copies.running()
        info = app_pins.ask(tool, 'latest', client)
        version = info['version']
        failed = record['failed'] or {}
        if key(version) <= key(before):
            state = 'current'
        elif version in record['refused']:
            state = 'refused'
        elif (background and failed.get('version') == version and failed.get('retry') is not True
              and 0 <= now() - failed.get('at', 0) < RETRY_SECONDS):
            row |= {'state': 'failed', 'available': version, 'error': str(failed.get('error') or '')}
            return
        else:
            if progress:
                progress(tool.title, before, version)
            copies.install(record, info, client)
            state = 'updated'
        record['failed'] = None
        copies.prune(record)
        row |= {'state': state, 'installed': copies.running(), 'source': 'account' if copies.chosen() else 'system',
                'available': version if state == 'refused' else '', 'error': '', 'before': before}
    except Exception as error:
        # Whatever one maker published, the other tool and the system go on.
        message = (str(error) if isinstance(error, Failure)
                   else f'The update did not finish ({error.strerror or type(error).__name__})' if isinstance(error, OSError)
                   else 'The update did not finish' if isinstance(error, subprocess.SubprocessError)
                   else f'{tool.title} published something that could not be read.')
        # Without a version the vendor could not even be asked.
        row |= {'state': 'failed' if version else 'unreachable', 'available': version, 'error': message}
        record['failed'] = {'version': version, 'error': message[:300], 'at': int(now()),
                            'retry': not version or isinstance(error, Interrupted)}
        with contextlib.suppress(OSError):
            copies.save(record)


def named(value):
    """A tool by its name or its command."""
    for tool in TOOLS.values():
        if value in (tool.name, tool.command):
            return tool
    raise Failure('Choose claude-code or codex.')


def rollback(name, path=None, base=None):
    tool = named(name)
    account()
    version = shipped(path).get(tool.name)
    if version is None:
        raise Failure(f'{tool.title} does not update by itself on this computer.')
    with working(base) as free:
        if not free:
            raise Failure('Claude Code and Codex are already being updated.')
        copies = Copies(tool, version, base)
        before, after = copies.rollback(copies.record())
    return {'name': tool.name, 'title': tool.title, 'before': before, 'installed': after,
            'source': 'system' if after == version else 'account'}
