"""Staging, prebuilt guards and Nixpkgs compatibility checks for Engine."""
import hashlib
import json
from pathlib import Path
import re
import shutil
import time
import uuid

from . import app_pins, closure, compatibility, firmware, inputs, prebuilt, review, snapshots
from .activation import EXPLICIT_ROLLBACK
from .common import CommandFailure, Failure, atomic, locked, parse, read
from .config_tree import config_digest, copy_config
from .trust import FORMER_REPOS, REPO

SCOPES = ('upstream', 'cybexos', 'both', 'apps', 'local', 'firmware')
# A derivation that failed to build here doesn't build again for this long
# unless Nixpkgs or Cybex OS changes it (a new derivation path): a held
# update is checked again daily without compiling the same failure each time.
FAILED_BUILDS = 7 * 24 * 3600
# Seconds to wait before asking the caches again about packages they seem not to
# have. cache.nixos.org now and then answers "not found" once for a package it
# has held for hours (three in one check on 2026-12-25).
ASK_AGAIN = (10, 30)
# On a stable NixOS branch, installed machines follow its system.stateVersion
# (John's decision, 2026-11-28; docs/nixos-26.11-move.md): the one literal in
# the machine-owned machine.nix moves from the previous release's value, only
# when the system it describes stays exactly the same. A personal database
# whose defaults the value gates (PostgreSQL, MySQL) keeps the old one.
FOLLOW_STATE_VERSION = {'nixos-26.11': ('26.05', '26.11')}


class _AlreadyCurrent(Exception):
    """Internal signal: there is nothing to install, and why."""


class NotPrebuilt(Failure):
    """A candidate would compile Nixpkgs packages NixOS has not built yet."""
    def __init__(self, names, *, kernel=False):
        self.names = list(names)
        self.kernel = kernel
        shown = ', '.join(self.names[:5]) + (f' and {len(self.names) - 5} more' if len(self.names) > 5 else '')
        if kernel:
            super().__init__(f'The candidate would compile a Linux kernel ({shown}). '
                             'Cybex OS requires stock prebuilt kernels. No build was started; '
                             'personal declarations and machine locks were kept. '
                             'Use an unmodified cached Nixpkgs kernel before retrying.')
            return
        super().__init__(f"NixOS hasn't finished building {len(self.names)} "
                         f"package{'s' if len(self.names) != 1 else ''} in this change yet ({shown}). "
                         'Nothing was changed. Cybex OS installs prebuilt packages only; '
                         'try again after NixOS has built them.')


class NotBuilt(NotPrebuilt):
    """Packages of a new Nixpkgs that failed to build on this computer.

    The prebuilt check can't foresee every failure: Cybex OS's own packages
    build here and may not build against a new Nixpkgs yet (Voxtype on
    2026-11-10), and configuration builds are never cached. The update waits
    as a prebuilt hold does, and the same derivations don't build again
    (FAILED_BUILDS) until Nixpkgs or Cybex OS changes them.
    """
    def __init__(self, names):
        self.names, self.kernel = list(names), False
        shown = ', '.join(self.names[:5]) + (f' and {len(self.names) - 5} more' if len(self.names) > 5 else '')
        Failure.__init__(self, f"{len(self.names)} package{'s' if len(self.names) != 1 else ''} "
                         f"failed to build with the new NixOS packages ({shown}). Nothing was changed. "
                         'Cybex OS tries again when NixOS or Cybex OS publishes a fix.')


class PersonalBuild(Failure):
    """New NixOS packages would build a package of the person's own again.

    It comes from another source than Nixpkgs, so NixOS never prebuilds it
    and waiting doesn't help: the person removes it or allows the build.
    """
    def __init__(self, names):
        self.names = list(names)
        one = len(self.names) == 1
        super().__init__(f"{', '.join(self.names)} {'comes' if one else 'come'} from your own NixOS configuration, and this update "
                         f"would build {'it' if one else 'them'} again on this computer. Nothing was changed. "
                         f"Cybex OS installs prebuilt packages only: remove {'it' if one else 'them'} from /etc/nixos/local, "
                         f"or add {'it' if one else 'them'} there to cybexos.updates.expectedBuilds to allow the build.")


class IncompatibleNixpkgs(Failure):
    """The candidate Nixpkgs no longer evaluates with this configuration.

    Confirmed by evaluating the same candidate with the installed Nixpkgs.
    `details` (origin, file, message) is safe to publish; see compatibility.
    """
    def __init__(self, details, version):
        self.details = details
        super().__init__(compatibility.describe(details, version))

    @property
    def held(self):
        """Waiting for a Cybex OS release, rather than for the person."""
        return self.details['origin'] != 'personal'


class WentBack(Failure):
    """The candidate is a system this computer already went back from.

    `details` is safe to publish: the deployment, whether the person chose to
    go back, and otherwise the check that failed.
    """
    def __init__(self, tx, identifier):
        def recorded(name, key):
            try:
                value = (read(tx / name, {}) or {}).get(key)
            except Failure:
                return ''
            return value.rstrip('.') if isinstance(value, str) else ''
        ended = recorded('failed.json', 'reason')
        chosen = ended == EXPLICIT_ROLLBACK
        reason = '' if chosen else recorded('activation-error.json', 'error') or ended
        self.details = {'id': identifier, 'chosen': chosen, 'reason': reason}
        super().__init__('This update was installed here before and '
                         + ('you went back from it' if chosen else 'the computer went back from it')
                         + (f': {reason}' if reason else '')
                         + '. Nothing was changed. To allow this same update once more: cybex update retry-failed ' + identifier)


class StagingMixin:
    """Staging a candidate deployment, checking prebuilt status and compatibility."""

    def stage(self, scope, region=None, software=None, maintenance=None, request_id=None, channel_max_age=0, snapshot=True):
        if scope not in SCOPES:
            raise Failure('Select upstream, cybexos, both, apps, firmware, or local')
        with locked(self.state / 'operation.lock'):
            self.finish_cleanup()
            if self.pending_path.exists():
                raise Failure('A deployment awaits recovery or boot/login health. Confirm it or roll it back before staging another.')
            identifier = uuid.uuid4().hex
            tx = self.tx(identifier)
            tx.mkdir(mode=0o700)
            kind = ('software' if software is not None else 'maintenance' if maintenance is not None
                    else 'region' if region is not None else 'update' if scope != 'local' else 'configuration')
            # Preparing an update again replaces the prepared one only once
            # the new one is ready; until then that one stays installable.
            previous = read(self.status_path, {})
            replacing = kind == 'update' and scope != 'firmware' and self.replaceable(previous)
            if not replacing:
                # Its preview can no longer be applied: the status names this one.
                self.conclude(previous.get('transaction'), 'superseded')
            candidate = None
            # Whether this attempt moves to a tested NixOS package snapshot,
            # for the caller's fallback (cli.stage_update).
            self.snapshot_used = False
            # The prepared update this one replaces: if the worker dies before
            # either is concluded, recovery still knows it ended (recover).
            self.status(transaction=identifier, state='discovering', scope=scope, error='', progress=None,
                        phase='Checking selected sources and preparing your configuration',
                        changeKind=kind, requestId=request_id, software=None,
                        replaces=previous.get('transaction') if replacing else None)
            self.run.log = tx / 'build.log'
            try:
                # An apps-only change never flashes hardware. Firmware keeps
                # its own review, without another fwupd scan on this path.
                device_firmware = firmware.discover(self.run) if kind == 'update' and scope != 'apps' else None
                if scope == 'firmware':
                    return self._stage_firmware(identifier, tx, kind, device_firmware)
                # Release selection and compatibility precede lock mutation,
                # evaluation of selected code, and activation.
                # A retry within the same command may reuse GitHub's answer to
                # the lookup it just made (cli.stage_update); every first
                # lookup asks again.
                candidate = self.channel(max_age=channel_max_age) if scope in ('cybexos', 'both') else None
                if candidate:
                    # Lock generation evaluates the selected flake to learn its
                    # inputs. Pin its content and check its declarations first.
                    candidate = self.release_source(candidate)
                config, baseline, old, new, selections, app_state = self._prepare_staged_config(
                    tx, scope, candidate, region, software, maintenance, request_id, snapshot)
                system = self._build_with_app_fallback(kind, scope, config, tx, old, new, candidate, request_id, region, app_state)
                return self._validate_and_publish_stage(
                    identifier, tx, scope, kind, request_id, baseline, config, new,
                    candidate, selections, device_firmware, system, replacing, previous, app_state)
            except _AlreadyCurrent as notice:
                self.conclude(identifier, 'current')
                # In the background, what the last update said (What's New, a
                # suggested restart) stays as well: nothing came after it.
                if replacing or (previous.get('state') == 'done' and self.background(request_id)):
                    atomic(self.status_path, previous | {'updatedAt': time.time()}, 0o644)
                else:
                    self.status(transaction=None, state='idle', changeKind=None, scope=None,
                                phase=str(notice), error='', retry='')
                return None
            except IncompatibleNixpkgs as error:
                self.conclude(identifier, 'failed')
                self.skip_snapshot(tx)
                if replacing:
                    self.keep_prepared(previous, scope, request_id, candidate, error,
                                       incompatible=error.details, waiting=error.held)
                    raise
                self.status(state='failed', error=str(error), incompatible=error.details,
                            phase='Waiting for a Cybex OS release that supports the new Nixpkgs' if error.held
                                else 'Staging failed; working system retained',
                            retry='Cybex OS prepares the update again when a newer release or Nixpkgs arrives.'
                                if error.held else 'Update the named file in your configuration, then prepare again.')
                raise
            except NotPrebuilt as error:
                self.conclude(identifier, 'failed')
                self.skip_snapshot(tx)
                if replacing:
                    self.keep_prepared(previous, scope, request_id, candidate, error, error.names)
                    raise
                self.status(state='failed', error=str(error), notPrebuilt=error.names,
                            phase=('Waiting for a fix to the new NixOS packages' if isinstance(error, NotBuilt)
                                   else 'Waiting for NixOS to finish building this change') if kind == 'update'
                                else 'Staging failed; working system retained',
                            retry='Prepare again after NixOS has built these packages.' if kind == 'update'
                                else 'Correct the failure and prepare this change again.')
                raise
            except BaseException as error:
                self.conclude(identifier, 'failed')
                if replacing:
                    self.keep_prepared(previous, scope, request_id, candidate, error)
                    raise
                self.status(state='failed', phase='Staging failed; working system retained', error=str(error),
                            wentBack=error.details if isinstance(error, WentBack) else None,
                            personalBuilds=error.names if isinstance(error, PersonalBuild) else None,
                            retry='Allow this update once more, or wait for a newer one.' if isinstance(error, WentBack)
                                else 'Stage cybexos to install the release on the NixOS packages in use.' if scope == 'both'
                                else 'Correct the failure and stage again.')
                raise
            finally:
                self.run.log = None

    def _stage_firmware(self, identifier, tx, kind, device_firmware):
        if device_firmware['state'] != 'available':
            raise Failure(device_firmware.get('error') or 'No device firmware updates are available. Check again.')
        record = {'id': identifier, 'scope': 'firmware', 'changeKind': kind,
                  'createdAt': int(time.time()), 'firmware': device_firmware,
                  'packageChanges': [], 'highlights': None}
        record['reviewToken'] = hashlib.sha256(review.identity(device_firmware).encode()).hexdigest()
        atomic(tx / 'deployment.json', record)
        self.status(state='ready', phase='Device firmware ready for review', firmware=device_firmware,
                    packageChanges=[], changes='', reviewToken=record['reviewToken'])
        return record

    def skip_snapshot(self, tx):
        """A snapshot that failed here isn't tried again: the next one is (snapshots.FAILED)."""
        entry = read(tx / 'snapshot.json', None)
        if entry:
            snapshots.remember_failure(self.channel_state, entry['rev'])

    def _choose_snapshot(self, lock, pinned, scope, candidate):
        """The snapshot this update moves to, its content confirmed, or None."""
        release = candidate['version'] if candidate else read(self.release)['version']
        try:
            entry = self.snapshot(lock, pinned, release)
        except Failure:
            # The release's own packages still update; without them there is
            # nothing to prepare, and the reason to say.
            if scope == 'upstream' and not (pinned and inputs.newer(pinned, lock)):
                raise
            return None
        if not entry:
            return None
        found = parse(self.nix('flake', 'prefetch', '--json', f"github:NixOS/nixpkgs/{entry['rev']}", step='inputs'))
        try:
            snapshots.confirm(entry, found)
        except Failure:
            snapshots.remember_failure(self.channel_state, entry['rev'])
            if scope == 'upstream' and not (pinned and inputs.newer(pinned, lock)):
                raise
            return None
        # The release it was tested with, for the check before installing.
        return entry | {'for': release}

    def _prepare_staged_config(self, tx, scope, candidate, region, software, maintenance, request_id=None, snapshot=True):
        config = tx / 'config'
        baseline = config_digest(self.working)
        copy_config(self.working, config)
        if config_digest(config) != baseline or config_digest(self.working) != baseline:
            raise Failure('Personal configuration changed while it was being staged. Stage again.')
        if region is not None:
            if scope != 'local':
                raise Failure('Regional changes require a separate local preview')
            from .configuration import region as prepare_region
            prepare_region(config, region, self.run)
        selections = None
        if software is not None or maintenance is not None:
            if scope != 'local' or (software is not None and maintenance is not None):
                raise Failure('Personal software and maintenance changes require separate local previews.')
            if software is not None:
                from .software import prepare
                selections = prepare(config, software)
            else:
                from .maintenance import prepare
                prepare(config, maintenance)
        old = read(config / 'flake.lock')
        inputs.validate_machine(old)
        if scope in ('upstream', 'both'):
            # Never the channel head: the newest snapshot tested with the
            # release (the candidate, else the installed one) that this
            # machine takes (snapshots.py), else the Nixpkgs revision the
            # release was checked with. Only forwards. Without a newer one
            # the machine's Nixpkgs stays.
            pinned = candidate['nixpkgs'] if candidate else self.installed_pin()
            if snapshot and (entry := self._choose_snapshot(old, pinned, scope, candidate)):
                pinned = inputs.pin(entry)
                atomic(tx / 'snapshot.json', entry)
                self.snapshot_used = True
            if pinned and inputs.newer(pinned, old):
                self.move_nixpkgs(config, old, pinned)
            elif scope == 'upstream' and (bringing := self.release_brings_nixpkgs(old)):
                raise Failure(f'These NixOS packages come with Cybex OS {bringing}. '
                              'Prepare them together with it.')
        if candidate:
            flake = config / 'flake.nix'
            # A machine installed from its medium's bundled source names
            # that content-addressed store path until its first release.
            expression = (r'(cybexos\.url\s*=\s*")(?:github:(?:'
                          + '|'.join(map(re.escape, (REPO, *FORMER_REPOS)))
                          + r')/[^"]+|path:/nix/store/[^"]+)("\s*;)')
            text, count = re.subn(expression, lambda m: m[1] + f'github:{REPO}/' + candidate['revision'] + m[2],
                                  flake.read_text())
            if count != 1:
                raise Failure('Machine flake must declare one literal cybexos.url. Keep personal modules in local/.')
            atomic(flake, text.encode())
            # The Nixpkgs chosen above, which this update must not move.
            intended = inputs.resolved(read(config / 'flake.lock'), 'nixpkgs')
            if (candidate.get('sourceUrl') and candidate.get('_onlyNixpkgs')
                    and type(candidate.get('lastModified')) is int and candidate['lastModified'] > 0):
                declared_nixpkgs = re.findall(r'\bnixpkgs\.url\s*=\s*"([^"]+)"\s*;', text)
                if declared_nixpkgs and declared_nixpkgs != ['github:NixOS/nixpkgs/' + intended['original']['ref']]:
                    raise Failure('Updating Cybex OS also moved NixOS packages: /etc/nixos/flake.nix names '
                                  'another Nixpkgs than its lock. Restore its nixpkgs.url.')
                atomic(config / 'flake.lock', inputs.take_cybexos(
                    read(config / 'flake.lock'), candidate['revision'], candidate['narHash'], candidate['lastModified']))
            else:
                self.nix('flake', 'update', 'cybexos', '--flake', f'path:{config}', step='inputs')
                final = inputs.resolved(read(config / 'flake.lock'), 'nixpkgs')
                # Nix locks an input again when the flake names it otherwise
                # than the lock (an edited nixpkgs.url): that would be the
                # channel head after all.
                if (final['original'] != intended['original']
                        or {key: final['locked'].get(key) for key in ('rev', 'narHash')}
                        != {key: intended['locked'].get(key) for key in ('rev', 'narHash')}):
                    raise Failure('Updating Cybex OS also moved NixOS packages: /etc/nixos/flake.nix names '
                                  'another Nixpkgs than its lock. Restore its nixpkgs.url.')
        new = read(config / 'flake.lock')
        inputs.validate_delta(old, new, scope)
        if candidate:
            selected = inputs.identity(new, 'cybexos')
            if selected.get('rev') != candidate['revision'] or selected.get('narHash') != candidate['narHash']:
                raise Failure('Selected source does not match the release revision and its downloaded content')
            atomic(tx / 'release.json', {k: v for k, v in candidate.items() if not k.startswith('_')})
        if region is None and software is None and maintenance is None and scope in ('upstream', 'cybexos', 'both'):
            state_version = self.follow_state_version(config, new)
            if state_version:
                atomic(tx / 'state-version.json', state_version)
        app_state = {'previous': {}, 'candidates': {}, 'defaults': {}, 'skipped': [], 'release': ''}
        if region is None and software is None and maintenance is None and scope in ('apps', 'upstream', 'cybexos', 'both'):
            app_state = self._prepare_app_pins(config, scope, request_id)
        # Retain the attempted identities even when the prebuilt guard
        # holds this candidate, so discovery can recognise it after reboot.
        self.status(inputs={name: inputs.identity(new, name) for name in ('nixpkgs', 'cybexos')},
                    baseline=baseline)
        self.status(state='building', phase='Downloading inputs and building the complete system')
        self.archive(config, tx)
        return config, baseline, old, new, selections, app_state

    def _prepare_app_pins(self, config, scope, request_id):
        """Resolve and write verified machine-managed app pins to the staged config."""
        previous_pins = app_pins.read_pins(config)
        defaults = app_pins.release_defaults(self.app_defaults)
        try:
            installed_release = (read(self.release, {}) or {}).get('version') or ''
        except Failure:
            installed_release = ''
        background = self.background(request_id)
        include_failed = scope == 'apps' and not background
        resolved, failed = app_pins.resolve_updates(
            self.state / 'cache',
            self.software,
            self.run,
            state=self.state,
            release_version=installed_release,
            include_failed=include_failed,
            max_age=120 if background else 0,
        )
        if background and scope == 'apps' and self._apps_install_themselves():
            # Alone, the apps their makers vouch for can install themselves.
            # The others are prepared next, for a person.
            resolved = {name: pin for name, pin in resolved.items() if name in app_pins.VOUCHED} or resolved
        skipped = []
        for name, (ver, err) in sorted(failed.items()):
            app_pins.remember_failure(self.state, name, ver, err, release_version=installed_release)
            skipped.append({'name': name, 'version': ver, 'error': err[:256]})
        merged = app_pins.prune_pins(previous_pins | resolved, defaults)
        if resolved or merged != previous_pins or app_pins.retired(config):
            app_pins.write_pins(config, merged)
        if scope == 'apps' and not resolved:
            if skipped:
                raise NotBuilt([f"{item['name']}-{item['version']}" for item in skipped])
            raise _AlreadyCurrent('All managed apps are already up to date.')
        return {'previous': previous_pins, 'candidates': resolved, 'defaults': defaults,
                'skipped': skipped, 'release': installed_release}

    def _apps_install_themselves(self):
        from . import automatic
        policy = automatic.policy(self.state)
        return policy['prepare'] and policy['apps']

    def _build_with_app_fallback(self, kind, scope, config, tx, old, new, candidate, request_id, region, app_state):
        """Build the candidate system, dropping only an app pin whose own build fails."""
        while True:
            root = self._verify_prebuilt(kind, scope, config, tx, old, new, candidate, request_id)
            if region is not None:
                from .configuration import verify_region
                verify_region(config, region, self.run)
            try:
                system = self._build_candidate_system(kind, scope, config, old, new, root=root)
                for name in app_state['candidates']:
                    app_pins.clear_failure(self.state, name)
                return system
            except (CommandFailure, NotBuilt) as error:
                if not app_state['candidates']:
                    raise
                output = getattr(error, 'output', '') or getattr(getattr(error, '__cause__', None), 'output', '')
                failed_drvs = prebuilt.failed_builds(output)
                culprits = app_pins.match_failed_derivations(failed_drvs, app_state['candidates'])
                if not culprits:
                    raise
                wrong = prebuilt.mismatched(output)
                for name in culprits:
                    broken = app_state['candidates'].pop(name)
                    # A download that failed can be the network's fault, so it is
                    # tried again. One with other content than its maker says isn't.
                    if any(path in wrong or not app_pins.is_download(path, name, broken) for path in failed_drvs
                           if app_pins.match_failed_derivations([path], {name: broken})):
                        app_pins.remember_failure(self.state, name, broken['version'], str(error),
                                                  release_version=app_state['release'])
                    app_state['skipped'].append({'name': name, 'version': broken['version'],
                                                 'error': str(error)[:256]})
                remaining = app_pins.prune_pins(app_state['previous'] | app_state['candidates'], app_state['defaults'])
                if remaining or (config / 'app-pins.json').exists():
                    app_pins.write_pins(config, remaining)
                self.archive(config, tx)
                if scope == 'apps' and not app_state['candidates']:
                    raise NotBuilt([f"{item['name']}-{item['version']}" for item in app_state['skipped']]) from error

    def follow_state_version(self, config, lock):
        """Move machine.nix's system.stateVersion with a stable NixOS branch.

        Only the one literal of the previous release's value, and only when the
        system is exactly the same with either value: then nothing changes now,
        and the machine's state follows the branch's defaults from here on.
        Otherwise the old value stays and the record says why. Returns the
        record, or None when there is nothing to move.
        """
        step = FOLLOW_STATE_VERSION.get(inputs.resolved(lock, 'nixpkgs')['original'].get('ref'))
        machine = config / 'machine.nix'
        if not step or not machine.is_file():
            return None
        before, target = step
        text = machine.read_text()
        literal = re.compile(r'(\bsystem\.stateVersion\s*=\s*")' + re.escape(before) + r'("\s*;)')
        if len(literal.findall(text)) != 1:
            return None
        attribute = f'path:{config}#nixosConfigurations.cybexos.config.system.build.toplevel.drvPath'
        mode = machine.stat().st_mode & 0o777
        self.status(phase='Checking that the machine can follow NixOS ' + target)
        try:
            kept = self.nix('eval', '--raw', '--no-update-lock-file', attribute).strip()
            atomic(machine, literal.sub(lambda m: m[1] + target + m[2], text).encode(), mode)
            moved = self.nix('eval', '--raw', '--no-update-lock-file', attribute).strip()
        except CommandFailure:
            # The candidate doesn't evaluate: the prebuilt check reports why.
            atomic(machine, text.encode(), mode)
            return None
        if moved != kept:
            atomic(machine, text.encode(), mode)
            return {'from': before, 'to': target, 'moved': False,
                    'reason': f'system.stateVersion stays "{before}": this configuration uses services whose '
                              'defaults it decides, such as a database. Change it yourself once their data is moved.'}
        return {'from': before, 'to': target, 'moved': True}

    def _verify_prebuilt(self, kind, scope, config, tx, old, new, candidate, request_id):
        if kind in ('update', 'software'):
            self.status(phase='Checking that every package is prebuilt')
            try:
                # Builds that failed here wait only where they failed:
                # with a Nixpkgs move. The release alone (the fallback)
                # and Software changes build on the Nixpkgs in use.
                # Background preparation skips them; a person who
                # prepares again builds them again (a full disk, say).
                root = self.require_prebuilt(config, remembered=kind == 'update' and scope in ('upstream', 'both')
                                             and self.background(request_id))
            except CommandFailure as error:
                if kind != 'update' or scope not in ('upstream', 'both'):
                    raise
                self.status(phase='Checking whether the new Nixpkgs is the cause')
                held = self.incompatibility(error, old, new, config, tx,
                                            candidate['version'] if candidate else read(self.release)['version'])
                if held:
                    raise held from error
                raise
            self.status(phase='Downloading inputs and building the complete system')
            return root
        self.status(phase='Checking that the Linux kernel is prebuilt')
        root = self.require_prebuilt(config, kernel_only=True)
        self.status(phase='Downloading inputs and building the complete system')
        return root

    def _build_candidate_system(self, kind, scope, config, old, new, root=None):
        # Reuse the toplevel derivation already instantiated during prebuilt
        # verification instead of evaluating the full NixOS flake again.
        target = (f'{root}^out' if isinstance(root, str) and re.fullmatch(r'/nix/store/[a-z0-9]{32}-[^/]+\.drv', root)
                  else f'path:{config}#nixosConfigurations.cybexos.config.system.build.toplevel')
        try:
            out = parse(self.nix('build', '--no-link', '--json', '--no-update-lock-file', target))
        except CommandFailure as error:
            # A new Nixpkgs that doesn't build here waits like one
            # NixOS hasn't built yet; anything else is a failure.
            if (kind == 'update' and scope in ('upstream', 'both')
                    and inputs.identity(old, 'nixpkgs') != inputs.identity(new, 'nixpkgs')):
                failed = self.failed(error)
                if failed:
                    raise failed from error
            raise
        system = out[0]['outputs']['out']
        if not re.fullmatch(r'/nix/store/[a-z0-9]{32}-[^/]+', system):
            raise Failure('Invalid system build output')
        return system

    def _apps_only(self, record, tx, candidates):
        """Whether this may install itself: only apps their makers vouch for, and nothing beside them."""
        if (not candidates or not candidates.keys() <= app_pins.VOUCHED
                or record['restartRequired'] or record['sessionRestarts']
                or record['highlights']['components'] or record['firmware']
                or len(record['packageChanges']) != len(candidates)):
            return False
        changes = record['packageChanges']
        if ({item['name'] for item in changes} != candidates.keys()
                or any(item['kind'] != 'updated' or item['after'] != candidates[item['name']]['version']
                       or not app_pins.newer(item['after'], item['before']) for item in changes)):
            return False
        # The working tree must already be deployed. Even the first addition
        # of the app-pins module, or pruning a different pin, needs review.
        before, after = tx / 'previous-config', tx / 'config'
        if not (config_digest(before) == record['baseline']
                and config_digest(before, omit_app_pins=True) == config_digest(after, omit_app_pins=True)
                and app_pins.read_pins(after) == app_pins.read_pins(before) | candidates):
            return False
        # What was built has the last word: the whole of both systems, compared.
        moved = {item['name']: {'before': item['before'], 'after': item['after'],
                                'names': {item['name']} | app_pins.WRAPPERS.get(item['name'], set())} for item in changes}
        try:
            closure.only_apps(self.run, record['previousSystem'], record['system'], moved)
        except Failure as error:
            with (tx / 'build.log').open('a') as log:
                log.write(f'\nThis update waits for its review: {error}.\n')
            return False
        return True

    def _validate_and_publish_stage(self, identifier, tx, scope, kind, request_id, baseline, config, new,
                                    candidate, selections, device_firmware, system, replacing, previous, app_state=None):
        retry_authorizations = []
        for failed in (self.state / 'transactions').glob('*/failed.json'):
            prior = read(failed.parent / 'deployment.json', {})
            if prior.get('system') == system:
                authorization = failed.parent / 'retry-authorized.json'
                if not authorization.exists():
                    raise WentBack(failed.parent, prior['id'])
                retry_authorizations.append(authorization)
        self.root(system, 'system', tx)
        previous_system = str(self.current_system.resolve())
        self.root(previous_system, 'previous-system', tx)
        # Keep a separate immutable copy of the active personal configuration.
        copy_config(self.state / 'deployed', tx / 'previous-config')
        (tx / 'previous-inputs').mkdir()
        self.archive(tx / 'previous-config', tx / 'previous-inputs')
        self.status(state='validating', phase='Checking desktop and plugin compatibility', progress=None)
        try:
            self.run(system + '/sw/bin/cybexos-desktop-check', '--system', system, timeout=180)
        except CommandFailure:
            # Built and found wanting: it would fail the same way tomorrow.
            self.skip_snapshot(tx)
            raise
        changes = self.run('nix', 'store', 'diff-closures', previous_system, system)
        package_changes = review.compare(
            self.run('cat', previous_system + '/etc/cybexos/software.json', sensitive=True),
            self.run('cat', system + '/etc/cybexos/software.json', sensitive=True))
        before, after = self.components(previous_system), self.components(system)
        highlights = review.highlights(package_changes, before, after, changes, again=self.rebuilt(previous_system, system))
        if (scope == 'upstream' and kind == 'update' and (device_firmware or {}).get('state') != 'available'
                and self._changes_nothing(tx, previous_system, system, highlights, (before.get('nixos'), after.get('nixos')), new)):
            snapshots.remember_unchanged(self.channel_state, inputs.resolved(new, 'nixpkgs')['locked'],
                                         read(self.release)['version'], previous_system)
            raise _AlreadyCurrent('Up to date. The newest NixOS packages change nothing on this computer.')
        session = self.session_restarts(previous_system, system)
        atomic(tx / 'changes.txt', changes.encode())
        app_updates = ','.join(f"{name}={pin['version']}" for name, pin in sorted(((app_state or {}).get('candidates') or {}).items()))
        skipped_apps = list((app_state or {}).get('skipped') or [])
        record = {'id': identifier, 'scope': scope, 'system': system, 'previousSystem': previous_system,
                  'baseline': baseline, 'configDigest': config_digest(config), 'createdAt': int(time.time()),
                  'inputs': {name: inputs.identity(new, name) for name in ('nixpkgs', 'cybexos')},
                  'changeKind': kind, 'requestId': request_id, 'software': selections,
                  'packageChanges': package_changes, 'highlights': highlights,
                  'firmware': device_firmware, 'appUpdates': app_updates, 'skippedApps': skipped_apps,
                  'sessionRestarts': session,
                  'channel': candidate.get('channel') if candidate else None,
                  'stateVersion': read(tx / 'state-version.json', None),
                  'snapshot': read(tx / 'snapshot.json', None)}
        record['reviewToken'] = hashlib.sha256((record['configDigest'] + changes + review.identity(package_changes)
                                                + review.identity(highlights) + review.identity(device_firmware)
                                                + review.identity(session)).encode()).hexdigest()
        restart_required = not (self.packages_only(record, tx) or self.boot_unchanged(record))
        record['restartRequired'] = restart_required
        record['appsOnly'] = (scope == 'apps' and not replacing and not retry_authorizations
                               and self._apps_only(record, tx, app_state['candidates']))
        atomic(tx / 'deployment.json', record)
        self.status(state='ready', phase='Built and checked; review changes before applying',
                    changes=changes, packageChanges=package_changes, highlights=highlights, firmware=device_firmware,
                    appUpdates=app_updates, skippedApps=skipped_apps,
                    reviewToken=record['reviewToken'], inputs=record['inputs'],
                    installedVersion=read(self.release)['version'],
                    availableVersion=candidate['version'] if candidate else read(self.release)['version'],
                    notes=candidate['notes'] if candidate else '', software=selections,
                    releases=candidate.get('releases', []) if candidate else [],
                    sessionRestarts=session, desktopRestart=review.session_notice(session),
                    stateVersion=record['stateVersion'],
                    restartRequired=restart_required,
                    restart='Reboot may be required; no reboot is automatic.' if restart_required
                        else 'No restart required.')
        # A failed preview must not spend explicit retry permission.
        for authorization in retry_authorizations:
            authorization.unlink(missing_ok=True)
        if replacing:
            self.conclude(previous.get('transaction'), 'superseded')
            self.status(replaces=None)
        return record

    def _changes_nothing(self, tx, previous, system, highlights, versions, lock):
        """Whether new NixOS packages leave this computer as it is, but for NixOS's own version and manual.

        Most package sets NixOS publishes change nothing on a given computer.
        Those are no update to review or restart for (owner's decision,
        2026-12-30). The lists of changes only rule out the others quickly;
        the content of both systems decides (closure.only_nixos), so a changed
        setting or service in NixOS itself still arrives.
        """
        if (any(highlights[group] for group in ('apps', 'tools', 'packages')) or highlights['rebuilt'] != 0
                or any(row['id'] != 'nixos' for row in highlights['components'])):
            return False
        try:
            sides = []
            for path, version, locked, archive in (
                    (previous, versions[0], read(tx / 'previous-config/flake.lock'), tx / 'previous-inputs/archive.json'),
                    (system, versions[1], lock, tx / 'archive.json')):
                nixpkgs = inputs.resolved(locked, 'nixpkgs')['locked']
                sides.append({'system': path, 'source': read(archive)['inputs']['nixpkgs']['path'],
                              'stamps': (version, nixpkgs['rev'], nixpkgs['rev'][:12], nixpkgs['rev'][:7],
                                         nixpkgs['narHash'], str(nixpkgs['lastModified']))})
            closure.only_nixos(self.run, *sides)
        except (Failure, OSError, KeyError, TypeError, AttributeError) as error:
            with (tx / 'build.log').open('a') as log:
                log.write(f'\nThese packages list no change, but are not the same: {error}.\n')
            return False
        return True

    def replaceable(self, status):
        """A prepared, unapplied update of Nixpkgs and/or Cybex OS (operation lock held)."""
        transaction = status.get('transaction')
        if (status.get('state') != 'ready' or status.get('changeKind') != 'update'
                or status.get('scope') not in ('upstream', 'cybexos', 'both', 'apps')
                or not isinstance(transaction, str) or self.pending_path.exists()):
            return False
        try:
            return (read(self.tx(transaction) / 'deployment.json', {}) or {}).get('reviewToken') == status.get('reviewToken')
        except Failure:
            return False

    def keep_prepared(self, previous, scope, request_id, candidate, error, names=None, incompatible=None, waiting=False):
        """Preparing again failed: the update it would have replaced stays ready.

        The attempt is recorded beside it, so the review can say why the newer
        set is not ready yet; the request still fails with its error. The
        attempt's transaction and log stay for inspection.
        """
        now = time.time()
        attempt = {'scope': scope, 'requestId': request_id, 'state': 'waiting' if names or waiting else 'failed',
                   'version': candidate['version'] if candidate else None,
                   'error': str(error) or 'Preparation stopped.', 'notPrebuilt': names,
                   'incompatible': incompatible, 'finishedAt': now}
        atomic(self.status_path, previous | {'replacement': attempt, 'updatedAt': now}, 0o644)

    def incompatibility(self, error, old, new, config, tx, version):
        """An IncompatibleNixpkgs if the new Nixpkgs alone stops evaluation, else None.

        Evaluates the same candidate (configuration and Cybex OS) with the
        installed Nixpkgs. Only when that succeeds is Nixpkgs the cause.
        """
        found = compatibility.evaluation_error(getattr(error, 'output', ''))
        if not found:
            return None
        upstream, installed = inputs.root_inputs(new)['nixpkgs'], inputs.root_inputs(old)['nixpkgs']
        if new['nodes'][upstream] == old['nodes'][installed]:
            return None
        probe = tx / 'nixpkgs-probe'
        copy_config(config, probe)
        lock = parse(json.dumps(new))
        lock['nodes'][upstream] = old['nodes'][installed]
        # A release on another branch also moved the flake's nixpkgs.url;
        # the installed Nixpkgs needs its own back for the lock to match.
        if old['nodes'][installed]['original'].get('ref') != new['nodes'][upstream]['original'].get('ref'):
            self.nixpkgs_branch(probe, old['nodes'][installed]['original']['ref'])
        atomic(probe / 'flake.lock', lock)
        try:
            self.nix('eval', '--raw', '--no-update-lock-file',
                     f'path:{probe}#nixosConfigurations.cybexos.config.system.build.toplevel.drvPath')
        except CommandFailure:
            return None
        finally:
            shutil.rmtree(probe, ignore_errors=True)
        details = compatibility.origin(found[1], read(tx / 'archive.json', {}))
        if details['origin'] == 'cybexos' and found[0]:
            details['message'] = compatibility.public(found[0])
        return IncompatibleNixpkgs(details, version)

    def require_prebuilt(self, config, *, kernel_only=False, remembered=True):
        """Refuse a candidate that would compile Nixpkgs packages here.

        A dry run against this computer's store and configured caches; nothing
        is built. Configuration, fixed-output downloads and the system's
        expected local builds (Cybex OS's own packages, unfree vendor
        downloads, kernel modules, `cybexos.updates.expectedBuilds`) are fine;
        every other package must come prebuilt, including the inputs of those
        expected builds (prebuilt.compile_paths). A derivation that failed to build
        here before waits too (FAILED_BUILDS). Personal previews allow other package builds,
        but never a kernel build.
        """
        build = f'path:{config}#nixosConfigurations.cybexos.config.system.build'
        root, lists = None, {'expected': [], 'vendor': [], 'declared': []}
        if not kernel_only:
            # One evaluation of the candidate system for its derivation and the
            # builds it declares (nix/modules/prebuilt.nix).
            lists = parse(self.nix('eval', '--json', '--no-update-lock-file', build, '--apply',
                                   'build: { root = build.toplevel.drvPath; expected = build.cybexosExpectedBuilds;'
                                   ' vendor = build.cybexosVendorBuilds; declared = build.cybexosDeclaredBuilds;'
                                   ' personal = build.cybexosPersonalBuilds or [ ]; }'))
            root = lists.get('root') if isinstance(lists, dict) else None
            if (not isinstance(root, str) or not re.fullmatch(r'/nix/store/[a-z0-9]{32}-[^/]+\.drv', root)
                    or any(not isinstance(lists.get(key), list) or any(not isinstance(item, str) for item in lists[key])
                           for key in ('expected', 'vendor', 'declared', 'personal') if key in lists or key != 'personal')):
                raise Failure('The candidate system has no valid build plan.')
        target = f'{root}^out' if root else build + '.toplevel'
        options = ('--no-update-lock-file',)
        for wait in (*ASK_AGAIN, None):
            plan = prebuilt.dry_run(self.run, target, options=options)
            # A system no cache holds is always in its own plan. One that is not,
            # and isn't here yet either, means Nix's answer was not understood.
            if root and root not in plan['build'] and not self.built(root):
                raise Failure("Nix's plan for this update could not be read. Nothing was changed; "
                              'a newer Cybex OS may be needed first.')
            if not kernel_only and remembered:
                known = self.failed_before()
                again = sorted(prebuilt.name(path) for path in plan['build'] if path in known)
                if again:
                    raise NotBuilt(again)
            found = prebuilt.compile_paths(self.run, plan['build'], root=root, expected=lists['expected'], vendor=lists['vendor'],
                                           declared=lists['declared'], kernel_only=kernel_only) if plan['build'] else set()
            if not found:
                return root
            # No cache will ever have these: asking again or waiting is no use.
            own = found.intersection(lists.get('personal', ()))
            if own and not kernel_only:
                raise PersonalBuild(sorted({prebuilt.name(path) for path in own}))
            if wait is None:
                raise NotPrebuilt(sorted({prebuilt.name(path) for path in found}), kernel=kernel_only)
            time.sleep(wait)
            # Nix remembers a "not found" for an hour; this asks the cache itself.
            options = ('--no-update-lock-file', '--option', 'narinfo-cache-negative-ttl', '0')

    def built(self, root):
        """Whether this computer already has the system a derivation builds."""
        outputs = prebuilt.show(self.run, [root])[root]['outputs'].values()
        return all(output.get('path') and Path(output['path']).exists() for output in outputs)

    def background(self, request_id):
        """Whether automatic preparation made this request (automatic.submitted)."""
        from . import automatic
        try:
            return request_id in automatic.submitted(read(self.state / automatic.LAST_RUN, {}) or {})
        except Failure:
            return False

    def failed_before(self):
        """Derivations that failed to build here recently (FAILED_BUILDS)."""
        try:
            known = read(self.state / 'failed-builds.json', {}) or {}
        except Failure:
            return {}
        now = time.time()
        return {path: when for path, when in known.items() if isinstance(when, (int, float))
                and now - when < FAILED_BUILDS} if isinstance(known, dict) else {}

    def failed(self, error):
        """A NotBuilt for the builds that failed in `error`, or None.

        Remembers them for a week, for background preparation only (a person
        who prepares again builds them again), except downloads: a
        fixed-output derivation fails when the network does, so a failure of
        downloads alone stays an ordinary failure and is tried again. A
        download that arrived with other content than Nixpkgs names is no
        network failure: it waits like a failed build.
        """
        output = getattr(error, 'output', '')
        paths, changed = prebuilt.failed_builds(output), prebuilt.mismatched(output)
        if not paths:
            return None
        try:
            graph = prebuilt.show(self.run, paths)
        except Failure:
            graph = {}
        remembered = [path for path in paths if path in graph and (path in changed or prebuilt.kind(graph[path]) != 'fetch')]
        if not remembered:
            return None
        atomic(self.state / 'failed-builds.json', self.failed_before() | {path: time.time() for path in remembered})
        return NotBuilt([prebuilt.name(path) for path in remembered])
