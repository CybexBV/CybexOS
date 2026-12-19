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
            b'installed = icu-77.2-1-x86_64\ninstalled = ffmpeg-2:8.0-2-x86_64\n')
        libs = ['libicuuc.so.77', 'libavcodec.so.62', 'libQt6Gui.so.6']
        versions = BUILD['build_versions'](BUILD['metadata'](b''), build, libs, False)
        self.assertEqual(versions, {'icu': '77.2-1', 'ffmpeg': '2:8.0-2', 'qt6-base': '6.10-1'})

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
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.key = self.root / 'sign.key'
        subprocess.run(['openssl', 'genpkey', '-algorithm', 'ED25519', '-out', self.key],
                       check=True)
        pem = subprocess.check_output(['openssl', 'pkey', '-in', self.key, '-pubout'], text=True)
        self.keys = {'arch-2': pem}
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
                       dict(now=NOW + timedelta(days=7)), dict(now=NOW.timestamp() - 1)):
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
                               '--key', self.key, '--key-id', 'arch-2', '--keys',
                               self.root / 'keys', *args], env=env, capture_output=True)
        if error:
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn(error, proc.stderr.decode())
            return
        self.assertEqual(proc.returncode, 0, proc.stderr)
        path = self.root / 'previous'
        path.write_bytes(proc.stdout)
        return trust.verify_arch_manifest(proc.stdout, channel='beta', keys=self.keys)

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
        previous = ['--previous', self.root / 'previous']
        held = self.dry_run(*previous, '--set-hold', 'canary')
        self.assertEqual((held['serial'], held['hold'], held['holdReason']), (2, True, 'canary'))
        cleared = self.dry_run(*previous, '--clear-hold')
        self.assertEqual((cleared['serial'], cleared['hold'], cleared['holdReason']),
                         (3, False, None))
        for key in ('packages', 'repoUrl', 'dbSha256', 'dbSigSha256'):
            self.assertEqual(initial[key], held[key])
            self.assertEqual(initial[key], cleared[key])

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
                               dry_run=False, gpg_key=None)
        metadata = {'packages': self.manifest['packages'], 'db_sha256': 'd' * 64}
        db = self.root / 'db'
        db.write_bytes(b'fixture')
        objects = {'cybexos.db': db, FILENAME: db}
        with patch.dict(publish.__globals__, TRUSTED_KEYS=self.keys, load_r2_config=dict,
                        R2Client=lambda _: client, prepare=lambda *_: (metadata, objects)):
            client.head_object.return_value = (False, 0, '')
            client.put_object.side_effect = [None, Failure('interrupted')]
            with self.assertRaisesRegex(Failure, 'interrupted'):
                publish(args, self.root)
            for call in client.put_object.call_args_list:
                self.assertIn('arch/beta/gen/6/x86_64/', call.args[0])
                self.assertEqual(call.kwargs['condition'], {'if-none-match': '*'})
            client.reset_mock()
            client.put_object.side_effect = None
            client.head_object.side_effect = [(True, 1, 'reserved'), (False, 0, '')]
            client.read_channel.side_effect = lambda _: (
                (client.put_object.call_args.args[1], '"v7"') if client.put_object.called
                else (previous, '"v5"'))
            signed = publish(args, self.root)
        self.assertEqual(client.put_object.call_args.args[0], 'arch/channels/beta.json')
        self.assertEqual(client.put_object.call_args.kwargs['condition'], {'if-match': '"v5"'})
        current = trust.verify_arch_manifest(signed, channel='beta', keys=self.keys)
        self.assertEqual(current['serial'], 7)
        self.assertTrue(current['hold'])


if __name__ == '__main__':
    unittest.main()
