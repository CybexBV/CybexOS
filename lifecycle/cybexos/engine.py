"""Serialized staged NixOS deployments with durable recovery boundaries."""
import io
from pathlib import Path
import re
import threading
import time

from . import channel as channels
from . import app_pins, closure, firmware, inputs, review, schedule, snapshots
from .activation import BUSY, ActivationMixin
from .common import Failure, Runner, atomic, parse, read, syncdir
from .config_tree import (
    LOGIN_SCREEN,
    ConfigTreeMixin,
    boot_path,
    config_digest,
    configuration_paths,
    copy_config,
    installed_identity,
)
from .progress import NixProgress
from .staging import (
    FAILED_BUILDS,
    SCOPES,
    IncompatibleNixpkgs,
    NotBuilt,
    NotPrebuilt,
    StagingMixin,
)
from .trust import (
    FOREVER,
    HOSTS,
    REPO,
    SRC_BASE,
    AheadOfChannel,
    Fetcher,
    NoPublishedRelease,
    discover,
    https,
    validate_source,
    version,
)

__all__ = [
    'BUSY',
    'Engine',
    'FAILED_BUILDS',
    'IncompatibleNixpkgs',
    'LOGIN_SCREEN',
    'NotBuilt',
    'NotPrebuilt',
    'SCOPES',
    'boot_path',
    'config_digest',
    'configuration_paths',
    'copy_config',
    'installed_identity',
]


class Engine(ConfigTreeMixin, StagingMixin, ActivationMixin):
    def __init__(self, state='/var/lib/cybexos', working='/etc/nixos', run=None,
                 release='/etc/cybexos/release.json', policy='/etc/cybexos/update.json',
                 system='/run/current-system', booted='/run/booted-system', channel_state=None,
                 software=None, app_defaults=None):
        self.state, self.working = Path(state), Path(working)
        self.release, self.policy = map(Path, (release, policy))
        release_dir = self.release.parent
        self.software = Path(software) if software is not None else release_dir / 'software.json'
        self.app_defaults = Path(app_defaults) if app_defaults is not None else release_dir / 'app-pins.json'
        # The administrator's channel choice; discovery as the signed-in
        # person uses its own cache directory as state, so it is separate.
        self.channel_state = Path(channel_state or state)
        self.current_system = Path(system)
        self.booted_system = Path(booted)
        self.run = run or Runner()
        self.status_path = self.state / 'status.json'
        self.pending_path = self.state / 'pending.json'
        self.snapshot_used = False
        self.state.mkdir(parents=True, exist_ok=True)
        (self.state / 'transactions').mkdir(exist_ok=True, mode=0o700)

    def _syncdir(self, path):
        syncdir(path)

    def status(self, **values):
        previous = read(self.status_path, {})
        now = time.time()
        if 'transaction' in values and values['transaction'] != previous.get('transaction'):
            previous = {'schema': 1, 'startedAt': now, 'phase': '', 'error': '', 'notes': '', 'releases': [],
                        'replacement': None, 'replaces': None,
                        'changes': '', 'packageChanges': [], 'highlights': None, 'reviewToken': None, 'inputs': {},
                        'recovery': '', 'retry': '', 'restart': '', 'restartRecommended': None, 'restartRequired': None, 'requestId': None,
                        'workerUnit': None, 'software': None, 'firmware': None, 'appUpdates': '', 'skippedApps': [], 'notPrebuilt': None,
                        'incompatible': None, 'notStarted': None, 'wentBack': None, 'personalBuilds': None,
                        'sessionRestarts': [], 'desktopRestart': ''}
        if (values.get('state', previous.get('state')) != previous.get('state')
                or values.get('phase', previous.get('phase')) != previous.get('phase')):
            previous['phaseStartedAt'] = now
        state = values.get('state', previous.get('state'))
        if state in BUSY and previous.get('state') not in BUSY:
            previous.update(operationStartedAt=now, finishedAt=None, progress=None)
        elif state not in BUSY:
            if previous.get('state') in BUSY:
                previous['finishedAt'] = now
            values['progress'] = None
        context = getattr(self, 'request_context', {})
        record = previous | values | context | {'updatedAt': now}
        atomic(self.status_path, record, 0o644)
        return record

    def nix(self, *args, step='evaluating', **kwargs):
        monitor = NixProgress(lambda value: self.status(progress=value), step)
        observer = getattr(self.run, 'observer', None)
        self.run.observer = monitor.feed
        try:
            return self.run('nix', *args, '--log-format', 'internal-json', **kwargs)
        finally:
            self.run.observer = observer
            # Observation failures must not replace the command's result/error.
            try:
                monitor.close()
            except Exception:
                pass

    def boot_id(self):
        return Path('/proc/sys/kernel/random/boot_id').read_text().strip()

    def tx(self, identifier):
        if not re.fullmatch('[0-9a-f]{32}', identifier):
            raise Failure('Invalid deployment identifier')
        return self.state / 'transactions' / identifier

    def conclude(self, identifier, outcome):
        """Record how an unconfirmed transaction ended (operation lock held).

        Storage cleanup releases the GC roots of a transaction that ended this
        way once it is a few days old (maintenance.ABANDONED). A confirmed
        one follows recovery-point retention instead; a rolled-back one
        already has failed.json. The first outcome stays.
        """
        if not isinstance(identifier, str) or not re.fullmatch('[0-9a-f]{32}', identifier):
            return
        tx = self.tx(identifier)
        try:
            if not tx.is_dir() or (tx / 'good.json').exists() or (tx / 'outcome.json').exists():
                return
            atomic(tx / 'outcome.json', {'outcome': outcome, 'at': int(time.time())})
        except OSError:
            # Bookkeeping must not replace the error being reported. Without
            # an outcome, cleanup keeps the transaction's roots.
            pass

    def selected_channel(self):
        return channels.selected(self.channel_state, self.policy)['selected']

    def channel(self, max_age=0):
        """The newest release on the selected channel; `max_age` lets a check
        the desktop makes on its own reuse a recent manifest."""
        installed, selected = read(self.release), self.selected_channel()
        candidate = discover(Fetcher(self.state / 'cache', max_age), selected, installed['version'])
        if self.replaced(candidate, installed, candidate['revision'] != installed.get('revision')):
            raise Failure('Published version was replaced with different source content. Update rejected.')
        return candidate | {'channel': selected}

    def left_channel(self, record):
        """A Cybex OS release prepared on beta, after the machine moved to stable.

        Every stable release is also on beta, so moving to beta keeps a preview.
        """
        try:
            return record.get('channel') == 'beta' and self.selected_channel() == 'stable'
        except Failure:
            return True

    def channel_changed(self):
        """Mark a beta preview stale once the machine follows stable (operation lock held)."""
        status = read(self.status_path, {})
        if status.get('state') != 'ready' or not status.get('transaction'):
            return False
        record = read(self.tx(status['transaction']) / 'deployment.json', {}) or {}
        if not self.left_channel(record):
            return False
        message = 'The update channel changed to stable after this beta release was prepared. Prepare again.'
        self.status(state='stale', phase=message, error=message, reviewToken=None)
        return True

    @staticmethod
    def replaced(candidate, installed, differs):
        """The installed version now names other source content."""
        return (candidate['version'] == installed['version'] and differs
                and bool(re.fullmatch('[0-9a-f]{40}', installed.get('revision', ''))))

    def release_source(self, candidate):
        """Download the selected release once, pin its content and read its own declarations."""
        installed = read(self.release)
        source_url = candidate.get('sourceUrl')
        expected_hash = candidate.get('narHash')
        if source_url:
            https(source_url, HOSTS)
            prefetch_args = ['store', 'prefetch-file', '--unpack', '--name', 'source', '--json']
            if expected_hash:
                prefetch_args += ['--expected-hash', expected_hash]
            prefetch_args.append(source_url)
            fetched = parse(self.nix(*prefetch_args, step='inputs'))
        else:
            fetched = parse(self.nix('flake', 'prefetch', '--json', f'github:{REPO}/' + candidate['revision'], step='inputs'))
        nar_hash, store = fetched.get('hash'), fetched.get('storePath')
        if (not isinstance(nar_hash, str) or not re.fullmatch(r'sha256-[A-Za-z0-9+/]{43}=', nar_hash)
                or not isinstance(store, str) or not re.fullmatch(r'/nix/store/[a-z0-9]{32}-[^/]+', store)):
            raise Failure('Downloaded release source has no valid content identity')
        if expected_hash and nar_hash != expected_hash:
            raise Failure('Downloaded release source does not match its signed content hash')
        validate_source(self.run('cat', store + '/VERSION', sensitive=True),
                        parse(self.run('cat', store + '/release/compatibility.json', sensitive=True)),
                        candidate, installed | {'nixos': self.installed_branch()})
        if self.replaced(candidate, installed, nar_hash != installed.get('narHash')):
            raise Failure('Published version was replaced with different source content. Update rejected.')
        # The Nixpkgs revision this release was checked with, from its own
        # content-addressed source: what the machine's Nixpkgs moves to.
        release_lock = parse(self.run('cat', store + '/flake.lock', sensitive=True))
        pinned = inputs.pin(release_lock)
        if candidate.get('nixpkgs') is not None and inputs.pin(candidate['nixpkgs']) != pinned:
            raise Failure('Release manifest Nixpkgs revision disagrees with its source flake.lock')
        root_inputs = (release_lock.get('nodes') or {}).get(release_lock.get('root', ''), {}).get('inputs') or {}
        result = candidate | {'narHash': nar_hash, 'nixpkgs': pinned}
        if source_url and set(root_inputs) == {'nixpkgs'}:
            result['_onlyNixpkgs'] = True
        return result

    def installed_branch(self):
        """The NixOS branch this machine's Nixpkgs follows ("unstable", "26.11").

        Its own flake.lock, not its release's: a release prepared alone keeps
        the machine's Nixpkgs, also when the release itself moved to a later
        branch, so only the machine's lock knows the branch it runs.
        """
        try:
            ref = inputs.resolved(read(self.working / 'flake.lock'), 'nixpkgs')['original'].get('ref')
        except (KeyError, TypeError, AttributeError, ValueError, OSError) as error:
            raise Failure('The machine configuration names no NixOS branch. Check /etc/nixos/flake.lock.') from error
        return inputs.release_name(ref)

    def release_pin(self, revision):
        """The Nixpkgs revision a published release was checked with: its
        flake.lock inside the immutable source archive on download.cybex.net.
        Used only when a candidate does not already include its signed pin."""
        if not isinstance(revision, str) or not re.fullmatch('[0-9a-f]{40}', revision):
            raise Failure('Release revision is invalid')
        archive = Fetcher(self.state / 'cache').get(
            f'{SRC_BASE}/{revision}.tar.gz', limit=64 * 1024 * 1024,
            accept='application/gzip', max_age=FOREVER)
        import tarfile
        try:
            with tarfile.open(fileobj=io.BytesIO(archive), mode='r:gz') as tar:
                member = next((m for m in tar.getmembers()
                               if m.isfile() and len(Path(m.name).parts) == 2 and Path(m.name).parts[1] == 'flake.lock'),
                              None)
                if member is None or member.size > 1024 * 1024:
                    raise Failure('Release archive has no valid flake.lock')
                extracted = tar.extractfile(member)
                if extracted is None:
                    raise Failure('Release archive has no valid flake.lock')
                return inputs.pin(parse(extracted.read(1024 * 1024 + 1)))
        except (tarfile.TarError, OSError, EOFError) as error:
            raise Failure('Release archive could not be read') from error

    def release_brings_nixpkgs(self, lock):
        """The newer release whose Nixpkgs revision is newer than the lock's, or None.

        NixOS packages alone move only to the installed release's revision;
        a newer one belongs to the release that was checked with it.
        """
        try:
            candidate = self.channel()
            if version(candidate['version']) <= version(read(self.release)['version']):
                return None
            pinned = (inputs.pin(candidate['nixpkgs']) if candidate.get('nixpkgs') is not None
                      else self.release_pin(candidate['revision']))
            return candidate['version'] if inputs.newer(pinned, lock) else None
        except (Failure, KeyError, TypeError, ValueError):
            return None

    def nvidia(self):
        """Whether this system runs NVIDIA's driver, whose modules build on the machine."""
        return 'nvidia' in self.components(str(self.current_system))

    def snapshot(self, lock, pinned, release, max_age=0):
        """The tested NixOS package snapshot this machine moves to, or None.

        `pinned` and `release` are the Nixpkgs revision and version of the
        Cybex OS release it will run. Fails when that can't be known: the list
        can't be read or verified, or NixOS doesn't confirm the revision.
        """
        chosen = schedule.schedule(self.channel_state)
        if chosen == 'release':
            return None
        try:
            record = snapshots.fetch(self.state, max_age)
            entry = snapshots.pick(record, chosen=chosen, lock=lock, release=release, pinned=pinned, nvidia=self.nvidia(),
                                   skip=snapshots.failed(self.channel_state),
                                   installed_at=snapshots.last_installed(self.channel_state))
            return entry and snapshots.published(entry, Fetcher(self.state / 'cache', hosts=snapshots.NIXOS_HOSTS))
        except (KeyError, TypeError, ValueError, OSError) as error:
            raise Failure('The list of tested NixOS packages could not be read') from error

    def installed_pin(self):
        """The installed release's Nixpkgs revision, or None for a release without one."""
        value = read(self.release).get('nixpkgs')
        return inputs.pin(value) if value is not None else None

    def prepared_covers(self, scope):
        """Whether the update still prepared here holds the release `scope` would bring.

        Then a fallback to that release's older packages would take it back.
        """
        current = read(self.status_path, {}) or {}
        if current.get('state') != 'ready' or current.get('changeKind') != 'update':
            return False
        if scope == 'upstream':
            return True
        try:
            return (current.get('scope') in ('cybexos', 'both')
                    and version(current.get('availableVersion')) >= version(self.channel(max_age=600)['version']))
        except (Failure, KeyError, TypeError):
            return False

    def release_pin_newer(self):
        """Whether the installed release's own Nixpkgs is newer than the machine's."""
        try:
            pinned = self.installed_pin()
            return pinned is not None and inputs.newer(pinned, read(self.working / 'flake.lock'))
        except (Failure, KeyError, TypeError, ValueError):
            return False

    def authorize_snapshot(self, record):
        """Raise unless a prepared snapshot may still be installed (snapshots.authorize)."""
        entry = record.get('snapshot')
        if not entry:
            return
        if schedule.schedule(self.channel_state) == 'release':
            raise snapshots.Unauthorized('This computer now takes NixOS packages only with Cybex OS releases. Prepare again.')
        snapshots.authorize(self.state, entry, entry['for'])

    def schedule_changed(self):
        """Mark a prepared snapshot stale once the machine waits for releases (operation lock held)."""
        status = read(self.status_path, {})
        if (status.get('state') != 'ready' or not status.get('transaction')
                or schedule.schedule(self.channel_state) != 'release'
                or not (read(self.tx(status['transaction']) / 'deployment.json', {}) or {}).get('snapshot')):
            return False
        message = 'This computer now takes NixOS packages only with Cybex OS releases. Prepare again.'
        self.status(state='stale', phase=message, error=message, reviewToken=None)
        return True

    @staticmethod
    def nixpkgs_branch(config, ref):
        """Name a NixOS branch in the machine flake's literal nixpkgs.url."""
        flake = config / 'flake.nix'
        text, count = re.subn(r'(nixpkgs\.url\s*=\s*")github:NixOS/nixpkgs/[A-Za-z0-9._-]+("\s*;)',
                              lambda m: m[1] + 'github:NixOS/nixpkgs/' + ref + m[2], flake.read_text())
        if count != 1:
            raise Failure('Machine flake must declare one literal nixpkgs.url. Keep personal modules in local/.')
        atomic(flake, text.encode(), flake.stat().st_mode & 0o777)

    @classmethod
    def move_nixpkgs(cls, config, old, pinned):
        """Lock the staged configuration's Nixpkgs to a release's revision.

        When the release follows another NixOS branch (nixos-unstable to
        nixos-26.11), the machine flake's literal nixpkgs.url names it too, so
        the lock stays what the flake declares.
        """
        if pinned['ref'] != inputs.resolved(old, 'nixpkgs')['original']['ref']:
            cls.nixpkgs_branch(config, pinned['ref'])
        atomic(config / 'flake.lock', inputs.take(read(config / 'flake.lock'), pinned))

    def check_apps(self, max_age=0):
        try:
            installed_release = (read(self.release, {}) or {}).get('version')
        except Failure:
            installed_release = None
        result = app_pins.discover(
            self.state / 'cache',
            self.software,
            max_age=max_age,
            state=self.channel_state,
            release_version=installed_release,
        )
        return app_pins.after_rollback(result, self.channel_state, self.working, self.current_system)

    def check(self, max_age=0):
        # Snapshot app pins and installed packages before discovery so an
        # in-place activation during check() yields a mismatched identity and
        # forces the desktop to discard the stale result.
        pins_path = self.working / 'app-pins.json'
        pins_body = pins_path.read_bytes() if pins_path.is_file() else None
        software_body = self.software.read_bytes() if self.software.is_file() else None
        try:
            lock_body = (self.working / 'flake.lock').read_bytes()
            old = parse(lock_body)
            inputs.validate_machine(old)
        except (Failure, KeyError, TypeError, ValueError, OSError):
            old = None
        # App pins, device firmware and the release channel each wait on the
        # network or fwupd, not on each other: they are asked at once. The
        # channel is asked only of a machine whose lock is valid, as before.
        # A check the desktop makes on its own (max_age) leaves fwupd's
        # metadata as fwupd last refreshed it; a check someone asks for
        # refreshes it.
        outcomes = {'apps': [None, None], 'device': [None, None], 'release': [None, None]}

        def _run_task(key, fn, *a, **kw):
            try:
                outcomes[key][0] = fn(*a, **kw)
            except BaseException as exc:
                outcomes[key][1] = exc

        threads = [
            threading.Thread(target=_run_task, args=('apps', self.check_apps, max_age), daemon=True),
            threading.Thread(target=_run_task, args=('device', firmware.discover, self.run),
                             kwargs={'refresh': max_age == 0}, daemon=True),
        ]
        if old is not None:
            threads.append(threading.Thread(target=_run_task, args=('release', self.channel, max_age), daemon=True))
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        if outcomes['apps'][1] is not None:
            raise outcomes['apps'][1]
        if outcomes['device'][1] is not None:
            raise outcomes['device'][1]
        result = {'upstream': {}, 'cybexos': {}, 'apps': outcomes['apps'][0], 'firmware': outcomes['device'][0],
                  'checkedAt': int(time.time())}
        if old is None:
            message = 'The machine update configuration is invalid or unavailable. Check /etc/nixos/flake.nix and flake.lock; no inputs were changed.'
            return result | {'upstream': {'state': 'unavailable', 'error': message},
                             'cybexos': {'state': 'unavailable'}, 'error': message}
        result['installedIdentity'] = installed_identity(
            self.working, lock_body=lock_body, pins_body=pins_body, software_body=software_body)
        try:
            selected = self.selected_channel()
        except (Failure, KeyError, TypeError, ValueError):
            selected = ''
        candidate = None
        try:
            if outcomes['release'][1] is not None:
                raise outcomes['release'][1]
            candidate = outcomes['release'][0]
            result['cybexos'] = {'state': 'available' if version(candidate['version']) > version(read(self.release)['version']) else 'current',
                                 'installed': read(self.release)['version'], 'available': candidate['version'],
                                 'revision': candidate['revision'], 'notes': candidate['notes'],
                                 'releases': candidate.get('releases', [])}
        except AheadOfChannel as error:
            # Not an error: the next release on this channel will be offered.
            result['cybexos'] = {'state': 'ahead', 'installed': error.installed, 'available': error.newest}
        except NoPublishedRelease:
            result['cybexos'] = {'state': 'unpublished', 'installed': read(self.release)['version']}
        except (Failure, KeyError, TypeError, ValueError) as error:
            result['cybexos'] = {'state': 'unavailable', 'installed': read(self.release)['version'], 'error': str(error)}
        result['cybexos']['channel'] = selected
        result['upstream'] = self.upstream(old, result['cybexos'], candidate=candidate, max_age=max_age)
        return result

    def upstream(self, lock, vendor, candidate=None, max_age=0):
        """The NixOS packages an update would bring.

        Not the channel head: the newest snapshot tested with the release it
        installs (the available release, else the installed one), as often as
        the machine takes them, or the Nixpkgs revision that release was
        checked with. Only when it is newer than the machine's.
        """
        installed = inputs.identity(lock, 'nixpkgs')['rev']
        available = vendor.get('state') == 'available'
        source = vendor.get('available') if available else read(self.release).get('version')
        try:
            if available:
                if isinstance(candidate, dict) and candidate.get('nixpkgs') is not None:
                    pinned = inputs.pin(candidate['nixpkgs'])
                else:
                    pinned = self.release_pin(vendor['revision'])
            else:
                pinned = self.installed_pin()
        except (Failure, KeyError, TypeError, ValueError):
            return {'state': 'unreachable', 'installed': installed, 'error':
                    f'NixOS package status is unknown: the Nixpkgs revision of Cybex OS {source} could not be read. '
                    'Retry when connected; no account or token is required.'}
        if pinned is not None and (held := inputs.held_back(pinned, lock)):
            return {'state': 'current', 'installed': installed, 'available': installed, 'held': held}
        unknown = ''
        try:
            entry = self.snapshot(lock, pinned, source, max_age)
        except Failure as error:
            # The release's own packages can still be offered; without newer
            # ones there, "up to date" would be a guess.
            entry, unknown = None, str(error)
        # Packages that change nothing here are no update. With a new release
        # they come along: that one is an update by itself.
        target = entry or (pinned if pinned is not None and inputs.newer(pinned, lock) else None)
        if target and not available and snapshots.unchanged(self.channel_state, target, source, self.current_system.resolve()):
            return {'state': 'current', 'installed': installed, 'available': installed, 'unchanged': target['rev']}
        if entry:
            return {'state': 'available', 'installed': installed, 'available': entry['rev'], 'release': source,
                    'snapshot': entry['release'], 'testedAt': entry['testedAt'],
                    'detail': f'These NixOS packages were tested with Cybex OS {source}. '
                              'Prepare them to build and review the actual package changes.'}
        if not target:
            if unknown:
                return {'state': 'unreachable', 'installed': installed,
                        'error': f'NixOS package status is unknown: {unknown.rstrip(".")}. Retry when connected.'}
            return {'state': 'current', 'installed': installed, 'available': installed}
        return {'state': 'available', 'installed': installed, 'available': pinned['rev'], 'release': source,
                'detail': f'Cybex OS {source} was checked with these NixOS packages. '
                          'Prepare them to build and review the actual package changes.'}

    def components(self, system):
        # A system built before the manifest existed simply lists no components.
        try:
            return review.components(self.run('cat', system + '/etc/cybexos/components.json', sensitive=True))
        except Failure:
            return {}

    def rebuilt(self, previous, system):
        """How many packages `system` builds again at the same version (review.rebuilt), None if unreadable."""
        try:
            return review.rebuilt(closure.paths(self.run, previous), closure.paths(self.run, system))
        except Failure:
            return None

    def session_restarts(self, previous, system):
        """The desktop services applying `system` over `previous` restarts (review.session_restarts)."""
        read_file = lambda path: self.run('cat', path, sensitive=True)  # noqa: E731
        units = [unit for _, unit in review.SESSION_UNITS]
        return review.session_restarts({unit: review.session_unit(read_file, previous, unit) for unit in units},
                                       {unit: review.session_unit(read_file, system, unit) for unit in units})

    def root(self, path, name, tx):
        roots = tx / 'roots'
        roots.mkdir(exist_ok=True)
        self.run('nix-store', '--add-root', roots / name, '--indirect', '-r', path)

    def archive(self, config, tx):
        data = parse(self.nix('flake', 'archive', '--json', '--no-update-lock-file', f'path:{config}', step='inputs'))

        def retain(node, name):
            self.root(node['path'], name, tx)
            for i, value in enumerate(node.get('inputs', {}).values()):
                retain(value, f'{name}-{i}')

        retain(data, 'configuration')
        atomic(tx / 'archive.json', data)
