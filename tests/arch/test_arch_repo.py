"""Offline repository checks. All private keys and package files are disposable."""
from datetime import UTC, datetime, timedelta
import hashlib
import io
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[2]
REPO = ROOT / 'arch/repo'
sys.path[:0] = [str(ROOT / 'release'), str(ROOT / 'lifecycle')]
from cybexos import trust
from cybexos.common import Failure
import r2_manifest

BUILD = runpy.run_path(str(REPO / 'build-repo'))
PUBLISH = runpy.run_path(str(REPO / 'publish-repo'))
FILENAME = 'omawrite-1.0-1-x86_64.pkg.tar.zst'
SNAPSHOT = 'https://archive.archlinux.org/repos/2026/12/19/$repo/os/$arch'
NOW = datetime(2026, 12, 19, tzinfo=UTC)
ZSTD = sys.version_info >= (3, 14) or shutil.which('zstd')


def tar_bytes(members, mode='w'):
    stream = io.BytesIO()
    with tarfile.open(fileobj=stream, mode=mode) as archive:
        for name, data in members.items():
            entry = tarfile.TarInfo(name)
            entry.size = len(data)
            archive.addfile(entry, io.BytesIO(data))
    return stream.getvalue()


def package_bytes(members):
    data = tar_bytes(members)
    if sys.version_info >= (3, 14):
        from compression import zstd
        return zstd.compress(data)
    return subprocess.check_output(['zstd', '-qc'], input=data)


class Policy(unittest.TestCase):
    def test_allowed_and_forbidden(self):
        rules = BUILD['policy']()
        for name in rules['allowedPackages']:
            self.check(name)
        for name in ('glibc', 'hyprland', 'google-chrome', '1password', 'claude-code',
                     'linux', 'unknown', 'ipu75xa-camera-bins'):
            with self.subTest(name=name), self.assertRaises(Failure):
                self.check(name)

    def check(self, name, extra=''):
        info = f'pkgname = {name}\npkgver = 1.0-1\narch = any\n{extra}'
        BUILD['validate'](BUILD['metadata'](info.encode()), BUILD['policy']())

    def test_disguised_shadowing(self):
        for key in ('replaces', 'provides', 'conflict', 'conflicts'):
            with self.subTest(key=key), self.assertRaises(Failure):
                self.check('folio', f'{key} = folio-old\n{key} = systemd>=250')
        with self.assertRaises(Failure):
            self.check('folio', 'PATH = unsafe')

    def test_no_build_credentials(self):
        for name in ('AWS_SECRET_ACCESS_KEY', 'R2_ACCESS_KEY_ID', 'CYBEXOS_SIGNING_KEY'):
            with patch.dict(os.environ, {name: 'fixture'}), self.assertRaises(Failure):
                BUILD['check_worker']()

    def test_build_order_and_dependency_installation(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for name in ('system', 'keyring', 'lifecycle', 'encryption-check'):
                (root / f'cybexos-{name}').mkdir()
            get_info = {
                'cybexos-lifecycle': 'depends = cybexos-system>=1\n makedepends = cybexos-encryption-check\n',
                'cybexos-system': 'depends = cybexos-keyring\noptdepends = cybexos-desktop\n',
                'cybexos-encryption-check': '',
            }
            commands = []

            def run(cmd, **kwargs):
                if cmd[0] == 'systemd-detect-virt':
                    return SimpleNamespace(returncode=0)
                work = Path(kwargs['cwd'])
                self.assertEqual(kwargs['env']['CYBEXOS_LOCAL_SOURCE'], str(root))
                if '--install' in cmd:
                    self.assertIn('provides=(cybexos-keyring)', (work / 'PKGBUILD').read_text())
                    return
                commands.append((work.name, cmd))
                if cmd[0] == 'makepkg':
                    self.assertIn('--syncdeps', cmd)
                    self.assertIn('--rmdeps', cmd)
                    (work / f'{work.name}-1-1-any.pkg.tar.zst').touch()

            argv = ['build-repo', '--output', str(root / 'out'), '--makepkg', '--syncdeps',
                    '--local-source', str(root), '--exclude', 'cybexos-keyring',
                    str(root / 'cybexos-lifecycle'), str(root / 'cybexos-keyring')]
            def fake_srcinfo(*a, **kw):
                self.assertTrue(Path(kw['env']['BUILDDIR']).is_dir())
                self.assertNotEqual(Path(kw['env']['BUILDDIR']), kw['cwd'])
                return get_info[kw['cwd'].name]

            with (patch.dict(BUILD['main'].__globals__, check_worker=lambda: None,
                             inspect_bundle=lambda _: {}),
                  patch.object(sys, 'argv', argv), patch('subprocess.run', side_effect=run),
                  patch('subprocess.check_output', side_effect=fake_srcinfo)):
                BUILD['main']()
            self.assertEqual(commands[-1][0], 'cybexos-lifecycle')
            self.assertEqual({name for name, cmd in commands if cmd[:3] == ['sudo', 'pacman', '-U']},
                             {'cybexos-encryption-check', 'cybexos-system'})
            self.assertFalse(any('keyring' in name for name, _ in commands))

    def test_watch(self):
        packages = {
            'a': {'pkgname': 'folio', 'versions': {'qt6-base': '6.10-1'},
                  'needed': ['libQt6Core.so.6']},
            'b': {'pkgname': 'cybexos-titlebars', 'versions': {'aquamarine': '1.0-1'},
                  'hyprlandBuildId': 'a' * 40, 'needed': ['libaquamarine.so.7']},
            'c': {'pkgname': 'voxtype-cybexos', 'versions': {'onnxruntime': '1.22-1'},
                  'needed': ['libonnxruntime.so.1']},
            'd': {'pkgname': 'cybexos-lifecycle', 'versions': {'python': '3.13.4-1'},
                  'needed': []},
            'e': {'pkgname': 'mdview', 'versions': {'python': '3.14.1-1'}, 'needed': []},
        }
        upstream = {
            'versions': {'qt6-base': '6.11-1', 'python': '3.14.2-1', 'aquamarine': '1.1-1',
                         'onnxruntime': '1.23-1'},
            'sonames': ['libQt6Core.so.6', 'libonnxruntime.so.1'],
            'hyprlandBuildId': 'b' * 40,
        }
        with tempfile.TemporaryDirectory() as tmp:
            manifest, fixture = Path(tmp) / 'manifest', Path(tmp) / 'upstream'
            manifest.write_text(json.dumps({'packages': packages}))
            fixture.write_text(json.dumps(upstream))
            out = subprocess.check_output([REPO / 'soname-watch.py', manifest,
                                           '--upstream', fixture])
        reasons = {r['pkgname']: r['reasons'] for r in json.loads(out)['rebuild']}
        self.assertEqual(set(reasons), {packages[n]['pkgname'] for n in 'abcd'})
        self.assertEqual(reasons['folio'], ['qt6-base: 6.10-1 -> 6.11-1'])
        self.assertEqual(reasons['cybexos-lifecycle'], ['python: 3.13 -> 3.14'])
        self.assertIn('onnxruntime:', reasons['voxtype-cybexos'][0])
        titlebars = reasons['cybexos-titlebars']
        self.assertIn('missing SONAME libaquamarine.so.7', titlebars)
        self.assertIn('aquamarine: 1.0-1 -> 1.1-1', titlebars)
        self.assertIn('Hyprland Build ID:', titlebars[-1])

    def test_mirror_file_databases(self):
        watch = runpy.run_path(str(REPO / 'soname-watch.py'))
        packages = {'a': {'pkgname': 'folio', 'versions': {'qt6-base': '6.10-1'},
                          'needed': ['libQt6Core.so.6']}}
        extra = tar_bytes({
            'qt6-base-6.10-1/desc': b'%NAME%\nqt6-base\n\n%VERSION%\n6.10-1\n',
            'qt6-base-6.10-1/files': b'%FILES%\nusr/lib/libQt6Core.so.6\n',
        }, 'w:gz')
        with patch('urllib.request.urlopen', side_effect=[
                io.BytesIO(tar_bytes({}, 'w:gz')), io.BytesIO(extra)]):
            upstream = watch['mirror_metadata']('https://mirror.invalid', packages)
        self.assertEqual(watch['compare'](packages, upstream), {'rebuild': []})

    def test_inferred_build_dependencies(self):
        build = BUILD['metadata'](
            b'installed = qt6-base-6.10-1-x86_64\ninstalled = qt6-tools-6.10-1-x86_64\n'
            b'installed = icu-77.2-1-x86_64\ninstalled = ffmpeg-2:8.0-2-x86_64\n'
            b'installed = onnxruntime-cpu-1.32.0-1-x86_64\n')
        info = BUILD['metadata'](b'depend = onnxruntime\n')
        libs = ['libicuuc.so.77', 'libavcodec.so.62', 'libQt6Gui.so.6']
        versions = BUILD['build_versions'](info, build, libs, False)
        self.assertEqual(versions, {
            'icu': '77.2-1', 'ffmpeg': '2:8.0-2', 'onnxruntime-cpu': '1.32.0-1',
            'qt6-base': '6.10-1',
        })

    @unittest.skipUnless(ZSTD and shutil.which('readelf'), 'needs zstd and readelf')
    def test_titlebars_elf_and_build_id(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'cybexos-titlebars-1.0-1-x86_64.pkg.tar.zst'
            path.write_bytes(package_bytes({
                '.PKGINFO': b'pkgname = cybexos-titlebars\npkgver = 1.0-1\narch = x86_64\n',
                '.BUILDINFO': b'installed = python-3.14.0-1-x86_64\n',
                'usr/share/cybexos/titlebars-build-id': b'CYBEXOS_HYPRLAND_BUILD_ID=' + b'a' * 40,
                'usr/lib/cybexos/titlebars.so': Path('/proc/self/exe').read_bytes(),
            }))
            record = BUILD['inspect_package'](path, BUILD['policy']())
        self.assertIn('libc.so.6', record['needed'])
        self.assertEqual(record['hyprlandBuildId'], 'a' * 40)


class Signing(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # Only the two read-only signers are shared. Each test still signs and
        # verifies its own manifest, with its own trust maps and empty root.
        directory = Path(cls.enterClassContext(tempfile.TemporaryDirectory()))
        cls.key, cls.canary = directory / 'sign.key', directory / 'canary.key'
        for key in (cls.key, cls.canary):
            subprocess.run(['openssl', 'genpkey', '-algorithm', 'ED25519', '-out', key], check=True)
            key.chmod(0o400)
        cls.public = subprocess.check_output(['openssl', 'pkey', '-in', cls.key, '-pubout'], text=True)
        cls.canary_public = subprocess.check_output(['openssl', 'pkey', '-in', cls.canary, '-pubout'], text=True)

    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.keys = {'arch-2': self.public}
        self.canary_keys = {'arch-canary-1': self.canary_public}
        self.manifest = r2_manifest.build_arch_manifest(
            channel='beta', serial=5, published_at='2026-12-19T00:00:00Z',
            packages={FILENAME: {'pkgname': 'omawrite', 'pkgver': '1.0-1', 'sha256': 'a' * 64}},
            db_sha256='b' * 64, db_sig_sha256='c' * 64, hold=True, hold_reason='canary failed',
        )

    def verify(self, data, **kwargs):
        options = dict(channel='beta', keys=self.keys, now=NOW)
        return trust.verify_arch_manifest(data, **(options | kwargs))

    def test_signature_freshness_and_rollback(self):
        data = r2_manifest.sign_arch_manifest(self.manifest, key_id='arch-2',
                                              private_key_path=self.key, keys=self.keys, now=NOW)
        self.assertEqual(self.verify(data, min_serial=5), self.manifest)
        for change in (dict(channel='stable'), dict(min_serial=6), dict(keys=trust.TRUSTED_KEYS),
                       dict(now=NOW + timedelta(days=90)), dict(now=NOW.timestamp() - 1)):
            with self.subTest(change=change), self.assertRaises(Failure):
                self.verify(data, **change)
        with self.assertRaises(Failure):
            self.verify(data.replace(b'b' * 64, b'd' * 64))
        envelope = json.loads(data)
        envelope['signature'] = 'A' * 86 + '=='
        with self.assertRaises(Failure):
            self.verify(json.dumps(envelope))

    def test_invalid_but_signed(self):
        for change in (dict(serial=0), dict(serial=True), dict(schema=True), dict(hold='yes'),
                       dict(holdReason=None), dict(repoUrl='https://other.invalid/'),
                       dict(dbSigSha256='bad'), dict(packages={'../escape': {}})):
            with self.subTest(change=change), self.assertRaises(Failure):
                self.verify(trust.sign_manifest(self.manifest | change, 'arch-2', self.key))

    def bundle(self):
        self.input = self.root / 'input'
        self.input.mkdir()
        self.package = self.input / FILENAME
        self.source = self.input / 'omawrite-1.0-1.src.tar.gz'
        self.source.write_bytes(tar_bytes({'omawrite/PKGBUILD': b'pkgname=omawrite\n',
                                           'omawrite/source.c': b'int main(void) {}'}, 'w:gz'))
        self.make_package()
        self.inventory = self.input / 'build-manifest.json'
        self.inventory.write_text(json.dumps(BUILD['inspect_bundle'](self.input)))
        (self.root / 'keys').write_text(json.dumps(self.keys))

    def make_package(self, extra=''):
        recipe = hashlib.sha256(b'pkgname=omawrite\n').hexdigest()
        data = package_bytes({
            '.PKGINFO': ('pkgname = omawrite\npkgver = 1.0-1\narch = x86_64\n'
                         'depend = qt6-base\n' + extra).encode(),
            '.BUILDINFO': (f'pkgbuild_sha256sum = {recipe}\n'
                           'installed = qt6-base-6.10-1-x86_64\n').encode(),
            'usr/bin/omawrite': b'fixture',
        })
        self.package.write_bytes(data)

    def dry_run(self, *args, error=None):
        env = os.environ.copy()
        if not shutil.which('repo-add'):
            # The NixOS test shell has no pacman. Emit its on-disk database format.
            script = self.root / 'repo-add'
            script.write_text(
                '#!/usr/bin/env python3\nimport io, sys, tarfile\n'
                f'data = {self.desc()!r}\n'
                'with tarfile.open(sys.argv[1], "w:gz") as tar:\n'
                '    entry = tarfile.TarInfo("omawrite-1.0-1/desc")\n'
                '    entry.size = len(data)\n'
                '    tar.addfile(entry, io.BytesIO(data))\n')
            script.chmod(0o755)
            env['PATH'] = f'{self.root}:{env["PATH"]}'
        proc = subprocess.run([REPO / 'publish-repo', '--channel', 'beta', '--dry-run',
                               '--allow-unsigned-db',
                               '--key', self.key, '--key-id', 'arch-2', '--keys',
                               self.root / 'keys', *args], env=env, capture_output=True)
        if error:
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn(error, proc.stderr.decode())
            return
        self.assertEqual(proc.returncode, 0, proc.stderr)
        path = self.root / 'previous'
        path.write_bytes(proc.stdout)
        return trust.verify_arch_manifest(proc.stdout, channel='beta', keys=self.keys,
                                          require_db_sig=False)

    def desc(self):
        sha = hashlib.sha256(self.package.read_bytes()).hexdigest()
        return (f'%FILENAME%\n{FILENAME}\n\n%NAME%\nomawrite\n\n%VERSION%\n1.0-1\n\n'
                f'%SHA256SUM%\n{sha}\n\n').encode()

    @unittest.skipUnless(ZSTD, 'needs zstd for native Arch packages')
    def test_dry_run_and_hold(self):
        self.bundle()
        initial = self.dry_run('--bundle', self.input)
        self.assertEqual(initial['repoUrl'], 'https://download.cybex.net/arch/beta/gen/1/x86_64/')
        self.assertEqual(initial['serial'], 1)
        self.assertEqual(initial['packages'][FILENAME]['sha256'], BUILD['digest'](self.package))
        self.assertNotIn('testedSnapshotUrl', initial)
        self.assertIsNone(initial['dbSigSha256'])
        with self.assertRaises(Failure):
            trust.verify_arch_manifest((self.root / 'previous').read_bytes(), channel='beta',
                                       keys=self.keys)
        previous = self.root / 'previous'
        opts = ['--bundle', self.input, '--previous', previous]
        self.dry_run(*opts, '--offline-hold', error='--hold-reason')
        self.dry_run(*opts, '--hold-reason', 'alone', error='--offline-hold')
        held = self.dry_run(*opts, '--offline-hold', '--hold-reason', 'emergency')
        self.assertEqual((held['hold'], held['holdReason']), (True, 'emergency'))
        preserved = self.dry_run(*opts)
        self.assertEqual((preserved['hold'], preserved['holdReason']), (True, 'emergency'))
        cleared = self.dry_run(*opts, '--clear-offline-hold')
        self.assertEqual((cleared['hold'], cleared['holdReason']), (False, None))

    def test_live_bundle_requires_gpg_before_accessing_r2(self):
        for extra in ([], ['--allow-unsigned-db']):
            cmd = [REPO / 'publish-repo', '--channel', 'stable', '--approve-signing',
                   '--bundle', self.root, *extra]
            with self.subTest(extra=extra):
                result = subprocess.run(cmd, text=True, capture_output=True)
                self.assertEqual(result.returncode, 2)
                self.assertIn('--gpg-key', result.stderr)

    def test_live_bundle_requires_canary_pin_before_accessing_r2(self):
        main = PUBLISH['main']
        argv = ['publish-repo', '--channel', 'stable', '--approve-signing', '--bundle',
                str(self.root), '--gpg-key', 'fixture']
        load = Mock(side_effect=Failure('reached R2 configuration'))
        with (patch.dict(main.__globals__, ARCH_CANARY_KEYS={}, load_r2_config=load),
              patch.object(sys, 'argv', argv)):
            with self.assertRaisesRegex(Failure, '--allow-unprovisioned-canary'):
                main()
            load.assert_not_called()
            argv.append('--allow-unprovisioned-canary')
            with self.assertRaisesRegex(Failure, 'reached R2 configuration'):
                main()
            load.assert_called_once_with()

    def test_signing_requires_database_signature_by_default(self):
        with self.assertRaises(Failure):
            r2_manifest.sign_arch_manifest(self.manifest | {'dbSigSha256': None}, key_id='arch-2',
                                           private_key_path=self.key, keys=self.keys, now=NOW)

    def test_canary_dry_run_and_scope(self):
        keys = self.root / 'canary.keys'
        keys.write_text(json.dumps(self.canary_keys))
        cmd = [REPO / 'publish-repo', '--channel', 'beta', '--dry-run', '--key', self.canary,
               '--key-id', 'arch-canary-1', '--keys', keys, '--hold-only']
        previous = self.root / 'previous-hold'
        hold = ['--mode', 'set', '--hold-reason', 'canary failed']
        snapshot = ['--tested-snapshot-url', SNAPSHOT]
        for invalid in ([*hold, *snapshot], ['--mode', 'clear'], ['--mode', 'set'],
                        [*hold, '--offline-hold'], [*hold, '--clear-offline-hold']):
            with self.subTest(invalid=invalid):
                self.assertEqual(subprocess.run([*cmd, *invalid], capture_output=True).returncode, 2)
        previous.write_bytes(subprocess.check_output([*cmd, *hold]))
        held = trust.verify_arch_hold(previous.read_bytes(), channel='beta', keys=self.canary_keys)
        self.assertEqual((held['serial'], held['hold'], held['reason']), (1, True, 'canary failed'))
        self.assertIsNone(held['testedSnapshotUrl'])
        data = subprocess.check_output([*cmd, '--previous', previous, '--mode', 'clear', *snapshot])
        clear = trust.verify_arch_hold(data, channel='beta', keys=self.canary_keys)
        self.assertEqual((clear['serial'], clear['hold'], clear['reason']), (2, False, None))
        self.assertEqual(clear['testedSnapshotUrl'], SNAPSHOT)
        self.assertEqual(set(clear), trust.ARCH_HOLD_FIELDS)
        merged = trust.merge_arch_hold(self.manifest, clear)
        self.assertTrue(merged['hold'], 'canary cannot lift an offline hold')
        self.assertEqual(merged['serial'], 5)
        self.assertEqual(merged['holdSerial'], 2)
        self.assertEqual(merged['testedSnapshotUrl'], SNAPSHOT)
        unheld = self.manifest | {'hold': False, 'holdReason': None}
        self.assertTrue(trust.merge_arch_hold(unheld, held)['hold'])
        self.assertFalse(trust.merge_arch_hold(unheld, clear)['hold'])
        with self.assertRaises(Failure):
            trust.merge_arch_hold(self.manifest, clear | {'channel': 'stable'})

    def test_canary_clear_cannot_move_a_tested_snapshot_backwards(self):
        keys = self.root / 'canary.keys'
        keys.write_text(json.dumps(self.canary_keys))
        cmd = [REPO / 'publish-repo', '--channel', 'beta', '--dry-run', '--key', self.canary,
               '--keys', keys, '--hold-only']
        clear = [*cmd, '--mode', 'clear', '--tested-snapshot-url']
        previous = self.root / 'previous-hold'
        repo = 'https://download.cybex.net/arch/beta/gen/17/x86_64/'
        previous.write_bytes(subprocess.check_output([*clear, SNAPSHOT, '--tested-repo-url', repo]))
        # `--clear-hold` shorthand also accepts `--tested-repo-url`.
        shorthand_cmd = [
            REPO / 'publish-repo', '--channel', 'beta', '--dry-run', '--key', self.canary,
            '--keys', keys, '--clear-hold', '--tested-snapshot-url', SNAPSHOT,
            '--tested-repo-url', repo, '--previous', previous,
        ]
        shorthand_out = subprocess.check_output(shorthand_cmd)
        shorthand_rec = trust.verify_arch_hold(shorthand_out, channel='beta', keys=self.canary_keys)
        self.assertEqual(shorthand_rec['testedRepoUrl'], repo)
        passed = trust.verify_arch_hold(previous.read_bytes(), channel='beta', keys=self.canary_keys)
        self.assertEqual(passed['testedRepoUrl'], repo)
        invalid = subprocess.run([*cmd, '--mode', 'set', '--hold-reason', 'failed',
                                  '--tested-repo-url', repo], capture_output=True)
        self.assertEqual(invalid.returncode, 2)
        for holds in range(3):
            if holds:
                previous.write_bytes(subprocess.check_output([
                    *cmd, '--mode', 'set', '--hold-reason', 'failed', '--previous', previous,
                ]))
                held = trust.verify_arch_hold(previous.read_bytes(), channel='beta', keys=self.canary_keys)
                self.assertTrue(held['hold'])
                self.assertIsNone(held['testedSnapshotUrl'])
                self.assertEqual(held['lastTestedSnapshotUrl'], SNAPSHOT)
                self.assertEqual(held['lastTestedRepoUrl'], repo)
                self.assertNotIn('testedRepoUrl', held)
            for day in (18, 19, 20):
                url = SNAPSHOT.replace('/19/', f'/{day}/')
                result = subprocess.run([*clear, url, '--previous', previous], capture_output=True)
                with self.subTest(holds=holds, day=day):
                    if day == 18:
                        self.assertNotEqual(result.returncode, 0)
                        self.assertIn(b'Cannot publish a tested snapshot older than the previous hold record',
                                      result.stderr)
                        self.assertEqual(result.stdout, b'')
                    else:
                        self.assertEqual(result.returncode, 0, result.stderr)
                        record = trust.verify_arch_hold(result.stdout, channel='beta', keys=self.canary_keys)
                        self.assertEqual((record['serial'], record['testedSnapshotUrl']), (2 + holds, url))
                        self.assertNotIn('lastTestedSnapshotUrl', record)
                        self.assertNotIn('lastTestedRepoUrl', record)
                        self.assertNotIn('testedRepoUrl', record)

    def test_passing_generation_is_strictly_scoped_and_never_selects_the_machine_repo(self):
        prefix = 'https://download.cybex.net/arch/beta/gen/'
        repo = prefix + '12345678901234567890/x86_64'
        clear = r2_manifest.build_arch_hold(channel='beta', serial=1, hold=False,
                                            tested_snapshot_url=SNAPSHOT, tested_repo_url=repo)
        held = r2_manifest.build_arch_hold(channel='beta', serial=2, hold=True, reason='failed',
                                           last_tested_snapshot_url=SNAPSHOT, last_tested_repo_url=repo + '/')
        for record, field, wrong in ((clear, 'testedRepoUrl', 'lastTestedRepoUrl'),
                                     (held, 'lastTestedRepoUrl', 'testedRepoUrl')):
            merged = trust.merge_arch_hold(self.manifest, record)
            self.assertEqual(merged['repoUrl'], self.manifest['repoUrl'])
            self.assertNotIn(field, merged)
            self.assertNotIn(wrong, merged)
            with self.assertRaises(Failure):
                trust.merge_arch_hold(self.manifest, record | {wrong: repo})
            for url in (None, 42, repo.replace('https:', 'http:'), repo.replace('beta', 'stable'),
                        repo.replace('download.', 'other.'), repo + '//', repo + '?x', repo + '#x',
                        prefix + '0/x86_64', prefix + '01/x86_64', prefix + '1/aarch64',
                        prefix + '1' * 21 + '/x86_64', prefix + '1/../2/x86_64'):
                with self.subTest(field=field, url=url), self.assertRaises(Failure):
                    trust.merge_arch_hold(self.manifest, record | {field: url})
        with self.assertRaises(Failure):
            trust.merge_arch_hold(self.manifest, held | {'lastTestedSnapshotUrl': None})

    def test_canary_key_cannot_sign_repositories_or_releases_even_in_combined_key_map(self):
        combined = self.keys | self.canary_keys
        release = {'schema': 1, 'channel': 'beta', 'releases': []}
        for payload in (self.manifest, release):
            with self.assertRaises(Failure):
                trust.sign_manifest(payload, 'arch-canary-1', self.canary)
            # A malicious signer can always bypass publisher checks.
            envelope = json.loads(trust.sign_manifest(payload, 'other', self.canary))
            envelope['keyId'] = 'arch-canary-1'
            with self.assertRaises(Failure):
                self.verify(json.dumps(envelope), keys=combined)
            with self.assertRaises(Failure):
                trust.verify_manifest(json.dumps(envelope), 'beta', keys=combined)
        with self.assertRaises(Failure):
            r2_manifest.sign_arch_manifest(self.manifest, key_id='arch-canary-1',
                                           private_key_path=self.canary, keys=combined, now=NOW)

    def test_hold_authentication_freshness_and_strict_schema(self):
        record = r2_manifest.build_arch_hold(channel='beta', serial=8, hold=False,
                                            issued_at='2026-12-19T00:00:00Z',
                                            tested_snapshot_url=SNAPSHOT)
        keys = self.keys | self.canary_keys
        data = r2_manifest.sign_arch_hold(record, keys=keys, private_key_path=self.canary, now=NOW)
        options = dict(channel='beta', keys=keys, now=NOW)
        self.assertEqual(trust.verify_arch_hold(data, **options), record)
        for change in (dict(channel='stable'), dict(min_serial=9), dict(now=NOW - timedelta(seconds=1)),
                       dict(now=NOW + timedelta(days=2)), dict(keys=self.keys)):
            with self.subTest(change=change), self.assertRaises(Failure):
                trust.verify_arch_hold(data, **(options | change))
        with self.assertRaises(Failure):
            trust.verify_arch_hold(trust.sign_manifest(record, 'arch-2', self.key), **options)
        with self.assertRaises(Failure):
            r2_manifest.sign_arch_hold(record, key_id='arch-2', private_key_path=self.key, keys=keys)
        for change in (dict(kind='repo'), dict(packages={}), dict(repoUrl='https://invalid'),
                       dict(dbSha256='a' * 64), dict(hold=1), dict(serial=True), dict(hold=True),
                       dict(reason='bad'), dict(testedSnapshotUrl=None), dict(hold=True, reason='bad'),
                       dict(testedSnapshotUrl='https://other.invalid/$repo/os/$arch'),
                       dict(testedSnapshotUrl=SNAPSHOT.replace('/12/', '/13/'))):
            with self.subTest(change=change):
                envelope = json.loads(trust.sign_manifest(record | change, 'other', self.canary))
                envelope['keyId'] = 'arch-canary-1'
                with self.assertRaises(Failure):
                    trust.verify_arch_hold(json.dumps(envelope), **options)
                with self.assertRaises(Failure):
                    r2_manifest.sign_arch_hold(record | change, keys=keys, private_key_path=self.canary, now=NOW)

    def test_canary_only_writes_one_object_even_after_expiry(self):
        publish, client = PUBLISH['publish'], Mock()
        old = r2_manifest.build_arch_hold(channel='beta', serial=9, hold=False,
                                         tested_snapshot_url=SNAPSHOT,
                                         issued_at='2020-01-01T00:00:00Z')
        previous = trust.sign_manifest(old, 'arch-canary-1', self.canary)
        client.read_channel.side_effect = lambda _: (
            (client.put_object.call_args.args[1], 'new') if client.put_object.called else (previous, 'old'))
        args = SimpleNamespace(channel='beta', bundle=None, key=self.canary, key_id='arch-canary-1',
                               dry_run=False, mode='set', hold_reason='failed', tested_snapshot_url=None,
                               tested_repo_url=None)
        with patch.dict(publish.__globals__, ARCH_CANARY_KEYS=self.canary_keys, load_r2_config=dict,
                        R2Client=lambda _: client, prepare=Mock(side_effect=AssertionError)):
            data = publish(args, self.root)
        client.head_object.assert_not_called()
        client.put_object.assert_called_once()
        self.assertEqual(client.put_object.call_args.args[0], 'arch/channels/beta-hold.json')
        self.assertEqual(client.put_object.call_args.kwargs['condition'], {'if-match': 'old'})
        self.assertEqual({call.args[0] for call in client.read_channel.call_args_list},
                         {'arch/channels/beta-hold.json'})
        self.assertEqual(trust.verify_arch_hold(data, channel='beta', keys=self.canary_keys)['serial'], 10)

    @unittest.skipUnless(ZSTD, 'needs zstd for native Arch packages')
    def test_recheck_at_publication(self):
        self.bundle()
        self.source.unlink()
        self.dry_run('--bundle', self.input, error='corresponding source')
        self.source.write_bytes(tar_bytes({'omawrite/PKGBUILD': b'only a recipe'}, 'w:gz'))
        self.dry_run('--bundle', self.input, error='Incomplete corresponding source')
        self.make_package('replaces = systemd\n')
        self.dry_run('--bundle', self.input, error='Forbidden replaces')
        self.make_package('pkgdesc = changed\n')
        self.source.write_bytes(tar_bytes({'omawrite/PKGBUILD': b'pkgname=omawrite\n',
                                           'omawrite/source.c': b'int main(void) {}'}, 'w:gz'))
        self.dry_run('--bundle', self.input, error='disagrees')

    @unittest.skipUnless(ZSTD, 'needs zstd for native Arch packages')
    def test_vm_signing_rechecks_bundle_and_exports_public_keys_only(self):
        from arch.tests import vm_harness
        self.bundle()
        keyring = self.root / 'cybexos-keyring-1-1-any.pkg.tar.zst'
        keyring.write_bytes(package_bytes({
            '.PKGINFO': b'pkgname = cybexos-keyring\npkgver = 1-1\narch = any\n',
            'usr/share/pacman/keyrings/cybexos.gpg': b'test public key',
        }))
        output = self.root / 'out'
        output.mkdir()
        original = subprocess.run

        def run(cmd, **kwargs):
            if cmd[0] == 'gpg':
                self.assertIn('test-signer', cmd)
                Path(str(cmd[-1]) + '.sig').write_bytes(b'test signature')
            elif cmd[0] == 'repo-add':
                self.assertIn('--include-sigs', cmd)
                desc = (f'%FILENAME%\n{keyring.name}\n\n%NAME%\ncybexos-keyring\n\n%VERSION%\n1-1\n\n'
                        f'%SHA256SUM%\n{BUILD["digest"](keyring)}\n\n').encode()
                (kwargs['cwd'] / 'cybexos.db.tar.gz').write_bytes(tar_bytes({
                    'omawrite-1.0-1/desc': self.desc(), 'cybexos-keyring-1-1/desc': desc,
                }, 'w:gz'))
            else:
                return original(cmd, **kwargs)

        with patch('subprocess.run', side_effect=run):
            vm_harness.create_test_repo(self.input, keyring, output, 'test-signer')
        keys = json.loads((output / 'trust-keys.json').read_bytes())
        self.assertEqual(set(keys), {'arch-canary-1', 'arch-vm-test'})
        self.assertEqual({p.name for p in output.iterdir()}, {'repo', 'channels', 'trust-keys.json'})
        self.assertEqual((output / 'repo' / FILENAME).read_bytes(), self.package.read_bytes())
        for channel in ('stable', 'beta'):
            repo_data = (output / 'channels' / f'{channel}.json').read_bytes()
            repo = trust.verify_arch_manifest(repo_data, keys=keys, channel=channel)
            self.assertEqual(repo['repoUrl'], f'https://download.cybex.net/arch/{channel}/gen/2/x86_64/')
            self.assertEqual(set(repo['packages']), {FILENAME, keyring.name})
            self.assertEqual(repo['dbSigSha256'], BUILD['digest'](output / 'repo/cybexos.db.sig'))
            hold_data = (output / 'channels' / f'{channel}-hold.json').read_bytes()
            record = trust.verify_arch_hold(hold_data, keys=keys, channel=channel)
            self.assertFalse(record['hold'])
            self.assertTrue(record['testedSnapshotUrl'].endswith('/$repo/os/$arch'))

    def test_canary_credentials_use_the_explicit_bucket_endpoint(self):
        env = {'CYBEXOS_R2_ENDPOINT': 'https://storage.invalid', 'R2_ACCESS_KEY_ID': 'fixture',
               'R2_SECRET_ACCESS_KEY': 'fixture'}
        with patch.dict(os.environ, env, clear=True):
            config = r2_manifest.load_r2_config(credentials_path=self.root / 'absent')
        self.assertEqual(config['endpoint'], 'https://storage.invalid')

    def test_canary_baseline_verifies_history_and_the_exact_offline_generation(self):
        from arch.tests import vm_harness
        # pacman asks the baseline for each package's own signature too, as from the real repository.
        blobs = {'cybexos.db': b'database', 'cybexos.db.sig': b'signature', FILENAME: b'package',
                 FILENAME + '.sig': b'package signature'}
        digest = lambda name: hashlib.sha256(blobs[name]).hexdigest()
        manifest = r2_manifest.build_arch_manifest(
            channel='beta', serial=17, db_sha256=digest('cybexos.db'),
            db_sig_sha256=digest('cybexos.db.sig'),
            packages={FILENAME: {'pkgname': 'omawrite', 'pkgver': '1.0-1', 'sha256': digest(FILENAME)}},
        )
        signed = trust.sign_manifest(manifest, 'arch-2', self.key)
        newer = trust.sign_manifest(manifest | {
            'serial': 18, 'repoUrl': manifest['repoUrl'].replace('/17/', '/18/'),
        }, 'arch-2', self.key)
        clear = r2_manifest.build_arch_hold(channel='beta', serial=90, hold=False, tested_snapshot_url=SNAPSHOT,
                                            tested_repo_url=manifest['repoUrl'])
        held = r2_manifest.build_arch_hold(channel='beta', serial=91, hold=True, reason='failed',
                                           last_tested_snapshot_url=SNAPSHOT, last_tested_repo_url=manifest['repoUrl'])
        previous = trust.sign_manifest(clear, 'arch-canary-1', self.canary)
        history = trust.sign_manifest(held, 'arch-canary-1', self.canary)
        target = SNAPSHOT.replace('/19/', '/20/')
        cache = self.root / 'cache'
        cache.mkdir()

        def download(request, **kwargs):
            self.assertEqual(request.get_header('User-agent'), 'CybexOS-Updater/1')
            url = request.full_url
            self.assertTrue(url.startswith(manifest['repoUrl']))
            response = io.BytesIO(blobs[url.rsplit('/', 1)[1]])
            response.url = url
            return response

        with (patch.dict(trust.TRUSTED_KEYS, self.keys), patch.dict(trust.ARCH_CANARY_KEYS, self.canary_keys),
              patch.object(trust.Fetcher, 'get') as fetch,
              patch('urllib.request.urlopen', side_effect=download) as get):
            def prepare(name, channel_data, hold_data, url=target, archive=None):
                fetch.side_effect = [channel_data, hold_data, archive]
                return vm_harness.prepare_canary_baseline(self.root / name, 'beta', url, cache)

            self.assertEqual(prepare('day-zero', signed, trust.EndpointNotFound('404')), '')
            initial_hold = r2_manifest.build_arch_hold(channel='beta', serial=1, hold=True, reason='failed')
            self.assertEqual(prepare('held-day-zero', signed,
                                     trust.sign_manifest(initial_hold, 'arch-canary-1', self.canary)), '')
            self.assertEqual(prepare('same', signed, previous, SNAPSHOT), '')
            get.assert_not_called()
            # Same-day generation bump MUST reconstruct the previous passing generation!
            root = SNAPSHOT.removesuffix(vm_harness.MIRROR_SUFFIX)
            self.assertEqual(prepare('held-same-new-gen', newer, history, SNAPSHOT, archive=signed), root)
            self.assertEqual((self.root / 'held-same-new-gen/baseline/channels/beta.json').read_bytes(), signed)
            self.assertGreater(get.call_count, 0)
            # Archived baseline older than 90 days still authenticates via _arch_publication.
            old_manifest = r2_manifest.build_arch_manifest(
                channel='beta', serial=manifest['serial'], db_sha256=manifest['dbSha256'],
                db_sig_sha256=manifest['dbSigSha256'], packages=manifest['packages'],
                published_at='2025-01-01T00:00:00Z', expires_at='2025-04-01T00:00:00Z',
            )
            old_signed = trust.sign_manifest(old_manifest, 'arch-2', self.key)
            self.assertEqual(prepare('expired-archive-baseline', newer, history, archive=old_signed), root)
            # Refreshed VM-only baseline envelope passes strict verify_arch_manifest using
            # baseline/trust-keys.json while preserving exact generation identity & digests!
            exp_base = self.root / 'expired-archive-baseline/baseline'
            exp_keys = json.loads((exp_base / 'trust-keys.json').read_text())
            exp_verified = trust.verify_arch_manifest(
                (exp_base / 'channels/beta.json').read_bytes(), channel='beta', keys=exp_keys,
            )
            self.assertEqual(exp_verified['serial'], manifest['serial'])
            self.assertEqual(exp_verified['repoUrl'], manifest['repoUrl'])
            self.assertEqual(exp_verified['dbSha256'], manifest['dbSha256'])
            self.assertEqual(exp_verified['dbSigSha256'], manifest['dbSigSha256'])
            self.assertEqual(exp_verified['packages'], manifest['packages'])
            self.assertFalse(exp_verified['hold'])
            # Baseline within 6 hours of expiry is also re-signed to avoid expiring mid-install.
            soon_dt = time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime(time.time() + 2 * 3600))
            soon_manifest = r2_manifest.build_arch_manifest(
                channel='beta', serial=manifest['serial'], db_sha256=manifest['dbSha256'],
                db_sig_sha256=manifest['dbSigSha256'], packages=manifest['packages'],
                expires_at=soon_dt,
            )
            soon_signed = trust.sign_manifest(soon_manifest, 'arch-2', self.key)
            self.assertEqual(prepare('near-expiry-baseline', newer, history, archive=soon_signed), root)
            near_keys = json.loads((self.root / 'near-expiry-baseline/baseline/trust-keys.json').read_text())
            self.assertIn('baseline-rel-1', near_keys)
            self.assertFalse((self.root / 'near-expiry-baseline/baseline/baseline-rel.key').exists())
            # Signing failure still cleans up disposable baseline-rel.key via try/finally!
            with patch.object(r2_manifest, 'sign_arch_manifest', side_effect=RuntimeError('sign boom')):
                with self.assertRaisesRegex(RuntimeError, 'sign boom'):
                    prepare('failed-resign-baseline', newer, history, archive=old_signed)
            self.assertFalse((self.root / 'failed-resign-baseline/baseline/baseline-rel.key').exists())
            trial_fail_dir = self.root / 'failed-trial-key'
            trial_fail_dir.mkdir()
            with patch.object(r2_manifest, 'sign_arch_hold', side_effect=RuntimeError('hold boom')):
                with self.assertRaisesRegex(RuntimeError, 'hold boom'):
                    vm_harness.create_canary_trial(trial_fail_dir, 'beta', SNAPSHOT)
            self.assertFalse((trial_fail_dir / 'trial.key').exists())
            with self.assertRaises(Failure):
                prepare('invalid-hold', signed, signed)
            with self.assertRaises(Failure):
                prepare('invalid-repo', history, previous)
            with self.assertRaisesRegex(vm_harness.HarnessError, 'predates'):
                prepare('older', signed, previous, SNAPSHOT.replace('/19/', '/18/'))
            legacy = {}
            for record, field in ((held, 'lastTestedRepoUrl'), (clear, 'testedRepoUrl')):
                legacy[field] = trust.sign_manifest({k: v for k, v in record.items() if k != field},
                                                    'arch-canary-1', self.canary)
                with self.assertRaisesRegex(vm_harness.BaselineError, 'Missing repository identity'):
                    prepare('legacy-' + field, newer, legacy[field])
            for name, archive in (('missing', trust.EndpointNotFound('404')), ('wrong', newer),
                                  ('unsigned', b'{}'), ('canary-signed', history)):
                with self.subTest(name=name), self.assertRaises(vm_harness.BaselineError):
                    prepare(name, newer, history, archive=archive)
            self.assertEqual(prepare('same-generation', signed, previous), root)
            self.assertEqual(prepare('held-same-generation', signed, history), root)
            for name, record in (('rebuild', previous), ('held-rebuild', history)):
                self.assertEqual(prepare(name, newer, record, archive=signed), root)
                fetch.assert_called_with(manifest['repoUrl'] + 'manifest.json')
                self.assertEqual((self.root / name / 'baseline/channels/beta.json').read_bytes(), signed)
            (cache / '2026-12-19.json').write_bytes(newer)
            self.assertEqual(prepare('stale-cache', newer, history, archive=signed), root)
            self.assertEqual((self.root / 'stale-cache/baseline/channels/beta.json').read_bytes(), signed)
            (cache / '2026-12-19.json').write_bytes(signed)
            for field, record in legacy.items():
                self.assertEqual(prepare('legacy-cached-' + field, newer, record), root)
            self.assertEqual(prepare('held', newer, history), SNAPSHOT.removesuffix(vm_harness.MIRROR_SUFFIX))
            baseline = self.root / 'held/baseline'
            self.assertEqual((self.root / 'held/candidate.json').read_bytes(), newer)
            self.assertEqual((baseline / 'channels/beta.json').read_bytes(), signed)
            keys = json.loads((baseline / 'trust-keys.json').read_bytes())
            trial = trust.verify_arch_hold((baseline / 'channels/beta-hold.json').read_bytes(),
                                           keys=keys, channel='beta')
            self.assertEqual(trial['testedSnapshotUrl'], SNAPSHOT)
            self.assertEqual({p.name: p.read_bytes() for p in (baseline / 'repo').iterdir()}, blobs)
            signature = blobs.pop(FILENAME + '.sig')
            with self.assertRaisesRegex(vm_harness.BaselineError, 'Cannot reconstruct the passing Arch baseline'):
                prepare('unsigned-package', newer, history)
            blobs.update({FILENAME: b'changed', FILENAME + '.sig': signature})
            with self.assertRaisesRegex(vm_harness.HarnessError, 'digest mismatch'):
                prepare('corrupt', newer, history)
            (cache / '2026-12-19.json').write_bytes(history)
            with self.assertRaises(vm_harness.BaselineError):
                prepare('bad-cache', newer, history)

    def test_baseline_requests_identify_the_updater_and_download_failures_stop_the_trial(self):
        from arch.tests import vm_harness
        manifest = self.manifest | {'hold': False, 'holdReason': None,
                                    'publishedAt': '2020-01-01T00:00:00Z', 'expiresAt': '2099-01-01T00:00:00Z'}
        hold = r2_manifest.build_arch_hold(channel='beta', serial=1, hold=False,
                                           tested_snapshot_url=SNAPSHOT, tested_repo_url=manifest['repoUrl'])
        objects = {
            'beta.json': trust.sign_manifest(manifest, 'arch-2', self.key),
            'beta-hold.json': trust.sign_manifest(hold, 'arch-canary-1', self.canary),
        }

        def download(request, **kwargs):
            self.assertEqual(request.get_header('User-agent'), 'CybexOS-Updater/1')
            url = request.full_url
            if url.endswith('/cybexos.db'):
                raise OSError('download interrupted')
            response = io.BytesIO(objects[url.rsplit('/', 1)[1]])
            response.url = url
            response.headers = {}
            return response

        with (patch.dict(trust.TRUSTED_KEYS, self.keys), patch.dict(trust.ARCH_CANARY_KEYS, self.canary_keys),
              patch('urllib.request.urlopen', side_effect=download) as get,
              self.assertRaisesRegex(vm_harness.BaselineError, 'download interrupted')):
            vm_harness.prepare_canary_baseline(self.root, 'beta', SNAPSHOT.replace('/19/', '/20/'), self.root)
        self.assertEqual(get.call_count, 3)

    def test_trial_replaces_only_the_hold_in_the_disposable_guest(self):
        from arch.tests import vm_harness
        vm_harness.create_canary_trial(self.root, 'beta', SNAPSHOT.removesuffix('/$repo/os/$arch'))
        keys = json.loads((self.root / 'trust-keys.json').read_bytes())
        data = (self.root / 'channels/beta-hold.json').read_bytes()
        self.assertEqual(trust.verify_arch_hold(data, keys=keys, channel='beta')['testedSnapshotUrl'],
                         SNAPSHOT)
        self.assertTrue(keys.pop('arch-canary-1').startswith('-----BEGIN PUBLIC KEY-----'))
        self.assertEqual(keys, trust.TRUSTED_KEYS)
        self.assertFalse((self.root / 'trial.key').exists())
        self.assertEqual([p.name for p in (self.root / 'channels').iterdir()], ['beta-hold.json'])

    def test_database_must_match_packages(self):
        self.package = self.root / FILENAME
        self.package.write_bytes(b'changed')
        db = self.root / 'cybexos.db'
        db.write_bytes(tar_bytes({'omawrite-1.0-1/desc': self.desc()}, 'w:gz'))
        with self.assertRaises(Failure):
            PUBLISH['check_database'](db, self.manifest['packages'])

    def test_conditional_publication_and_interruption(self):
        publish = PUBLISH['publish']
        client = Mock()
        previous = trust.sign_manifest(self.manifest, 'arch-2', self.key)
        client.read_channel.return_value = previous, '"v5"'
        args = SimpleNamespace(channel='beta', bundle=self.root, key=self.key, key_id='arch-2',
                               dry_run=False, gpg_key='fixture', offline_hold=False,
                               clear_offline_hold=False, allow_unsigned_db=False)
        metadata = {'packages': self.manifest['packages'], 'db_sha256': 'd' * 64,
                    'db_sig_sha256': None}
        db = self.root / 'db'
        db.write_bytes(b'fixture')
        objects = {'cybexos.db': db, 'cybexos.db.sig': db, FILENAME: db, 'build-manifest.json': db}
        with patch.dict(publish.__globals__, TRUSTED_KEYS=self.keys, ARCH_CANARY_KEYS=self.canary_keys,
                        load_r2_config=dict,
                        R2Client=lambda _: client, prepare=lambda *_: (metadata, objects)):
            client.head_object.return_value = (False, 0, '')
            with self.assertRaisesRegex(Failure, 'signed pacman database'):
                publish(args, self.root)
            client.put_object.assert_not_called()
            metadata['db_sig_sha256'] = BUILD['digest'](db)
            client.put_object.side_effect = [None, Failure('interrupted')]
            with self.assertRaisesRegex(Failure, 'interrupted'):
                publish(args, self.root)
            for call in client.put_object.call_args_list:
                self.assertIn('arch/beta/gen/6/x86_64/', call.args[0])
                self.assertEqual(call.kwargs['condition'], {'if-none-match': '*'})
            client.reset_mock()
            client.put_object.side_effect = None
            client.head_object.side_effect = [(True, 1, 'reserved'), (False, 0, ''), (True, 1, 'prior')]

            def read_channel(key):
                if key.endswith('/manifest.json'):
                    return None, None
                if client.put_object.called:
                    return client.put_object.call_args.args[1], '"v7"'
                return previous, '"v5"'
            client.read_channel.side_effect = read_channel
            signed = publish(args, self.root)
        calls = {call.args[0]: call for call in client.put_object.call_args_list}
        self.assertEqual(calls['arch/channels/beta.json'].kwargs['condition'], {'if-match': '"v5"'})
        self.assertEqual(calls['arch/beta/build-manifest.json'].kwargs['condition'], {'if-match': 'prior'})
        self.assertEqual(calls['arch/beta/gen/7/x86_64/build-manifest.json'].args[1], b'fixture')
        archive = 'arch/beta/gen/5/x86_64/manifest.json'
        self.assertEqual(calls[archive].args[1], previous)
        self.assertEqual(calls[archive].kwargs['condition'], {'if-none-match': '*'})
        self.assertLess(list(calls).index(archive), list(calls).index('arch/channels/beta.json'))
        current = trust.verify_arch_manifest(signed, channel='beta', keys=self.keys)
        self.assertEqual(current['serial'], 7)
        self.assertTrue(current['hold'])

    def test_onnxruntime_opt_providers_and_top_level_soname_watch(self):
        providers = BUILD['WATCH_PROVIDERS']['onnxruntime']
        self.assertIn('onnxruntime-opt-cuda', providers)
        self.assertIn('onnxruntime-opt-rocm', providers)
        watch = runpy.run_path(str(REPO / 'soname-watch.py'))
        # Private shared libraries in /usr/lib/<pkg>/... must not satisfy top-level SONAMEs.
        files_tar = tar_bytes({
            'extra-pkg-1.0-1/desc': b'%NAME%\nextra-pkg\n\n%VERSION%\n1.0-1\n',
            'extra-pkg-1.0-1/files': b'%FILES%\nusr/lib/private-app/libfoo.so.1\nusr/lib/libbar.so.2\n',
        }, mode='w:gz')

        class _Resp(io.BytesIO):
            def __enter__(self): return self
            def __exit__(self, *a): pass

        with patch.object(watch['urllib'].request, 'urlopen', side_effect=lambda *a, **k: _Resp(files_tar)):
            upstream = watch['mirror_metadata'](
                'https://mirror.example.invalid',
                {'p.pkg.tar.zst': {'pkgname': 'p', 'needed': ['libfoo.so.1', 'libbar.so.2'], 'versions': {}}},
            )
        self.assertIn('libbar.so.2', upstream['sonames'])
        self.assertNotIn('libfoo.so.1', upstream['sonames'])


if __name__ == '__main__':
    unittest.main()
