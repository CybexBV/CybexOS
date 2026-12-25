"""Claude Code and Codex per account: verified, atomic, never a downgrade, nobody else's files."""
import contextlib
import email.message
import functools
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import threading
import unittest
from unittest.mock import patch
import urllib.request
import urllib.response

import test_lifecycle  # noqa: F401  (puts the updater on sys.path)
from test_sigstore import Authority
from cybexos import app_pins, cli, cli_flows, cli_format, software, tools
from cybexos.common import Failure, atomic, read

ROOT = Path(__file__).resolve().parents[2]
CLAUDE, CODEX = app_pins.TOOLS['claude-code'], app_pins.TOOLS['codex']
SHIPPED = {'claude-code': '2.1.400', 'codex': '0.180.0'}
TOOLS_THERE = shutil.which('gpg') and shutil.which('zstd') and shutil.which('openssl')


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def program(answer):
    return f'#!/bin/sh\nif [ "$1" = --version ]; then echo "{answer}"; else echo "{answer}" "$@"; fi\n'.encode()


class Key:
    """A signing key of the test's own, made once."""
    made = {}

    def __new__(cls, name):
        if name not in cls.made:
            cls.made[name] = key = super().__new__(cls)
            key.home = tempfile.TemporaryDirectory(prefix='k')
            unittest.addModuleCleanup(key.close)
            key.gpg('--passphrase', '', '--pinentry-mode', 'loopback', '--quick-gen-key', name, 'ed25519', 'sign', 'never')
            listed = key.gpg('--with-colons', '--list-keys').decode()
            key.fingerprint = next(line.split(':')[9] for line in listed.splitlines() if line.startswith('fpr:'))
            key.public = key.gpg('--armor', '--export')
        return cls.made[name]

    def close(self):
        subprocess.run(['gpgconf', '--homedir', self.home.name, '--kill', 'all'], capture_output=True)
        self.home.cleanup()
        self.made.clear()

    def gpg(self, *arguments, data=None):
        return subprocess.run(['gpg', '--homedir', self.home.name, '--batch', '--yes', *arguments],
                              input=data, capture_output=True, check=True).stdout

    def detach(self, data):
        return self.gpg('--detach-sign', data=data)

    def clear(self, data):
        return self.gpg('--clear-sign', data=data)


class Site:
    """The makers' hosts, answering through urllib's own redirect handling."""

    def __init__(self, case):
        self.files, self.redirects, self.requests, self.before, self.cut = {}, {}, [], {}, {}
        self.case, self.bodies = case, {}
        site = self

        def https_open(_, request):
            return site.answer(request)

        case.enterContext(patch.object(urllib.request.HTTPSHandler, 'https_open', https_open))

    @functools.cached_property
    def openai(self):
        return Authority(self.case)

    def answer(self, request):
        url = request.full_url
        self.requests.append(url)
        self.before.get(url, lambda: None)()
        headers, code, body = email.message.Message(), 200, b''
        if url in self.redirects:
            code, headers['Location'] = 302, self.redirects[url]
        elif url in self.files:
            body = self.files[url]
            headers['Content-Length'] = str(len(body))
            body = body[:self.cut.get(url, len(body))]
        else:
            code = 404
        response = urllib.response.addinfourl(self.bodies.get(url) or io.BytesIO(body), headers, url, code)
        response.msg = 'answer'
        return response

    def claude(self, version, answer=None, key=None, says=None, **changes):
        binary = program(answer or f'{version} (Claude Code)')
        packed = subprocess.run(['zstd', '-qc'], input=binary, capture_output=True, check=True).stdout
        base = f'{CLAUDE.base}/{version}'
        key = key or Key('Anthropic')
        for name, file, data in (('manifest.json', 'claude', binary), ('manifest.zst.json', 'claude.zst', packed)):
            entry = {'binary': file, 'checksum': sha256(data), 'size': len(data)} | changes.get(file.replace('.', '_'), {})
            manifest = json.dumps({'version': says or version, 'platforms': {'linux-x64': entry}}).encode()
            self.files[f'{base}/{name}'], self.files[f'{base}/{name}.sig'] = manifest, key.detach(manifest)
        self.files[f'{base}/linux-x64/claude.zst'] = packed
        self.files[f'{CLAUDE.base}/latest'] = version.encode()
        self.files[CLAUDE.key] = Key('Anthropic').public

    def codex(self, version, members=None, layout=None, answer=None):
        layout = {'version': version, 'entrypoint': 'bin/codex', 'execServer': 'bin/codex-exec-server',
                  'resourcesDir': 'codex-resources', 'pathDir': 'codex-path'} | (layout or {})
        content = io.BytesIO()
        with tarfile.open(fileobj=content, mode='w') as archive:
            def add(name, data=b'', mode=0o644, **changes):
                member = tarfile.TarInfo(name)
                member.size, member.mode = len(data), mode
                for field, value in changes.items():
                    setattr(member, field, value)
                archive.addfile(member, io.BytesIO(data))
            add('bin/codex', program(answer or f'codex-cli {version}'), 0o755)
            add('bin/codex-exec-server', b'x', 0o755)
            add('codex-package.json', json.dumps(layout).encode())
            add('codex-path/rg', b'x', 0o755)
            add('codex-resources/voice/lib/libgst.so', b'x', 0o555)
            for name, options in (members or {}).items():
                add(name, **options)
        self.archive(version, gzip.compress(content.getvalue()))

    def archive(self, version, packed, digest=None, signer=None):
        base = 'https://github.com/openai/codex/releases'
        self.redirects[f'{base}/latest'] = f'{base}/tag/rust-v{version}'
        self.files[f'{base}/tag/rust-v{version}'] = b'page'
        asset = f'{base}/download/rust-v{version}/{CODEX.asset}'
        stored = f'https://release-assets.githubusercontent.com/{version}'
        self.redirects[asset], self.files[stored] = stored, packed
        self.files[f'{base}/download/rust-v{version}/{CODEX.sums}'] = f'{digest or sha256(packed)}  {CODEX.asset}\n'.encode()
        self.files[asset + '.sigstore'] = self.openai.bundle(
            digest or sha256(packed), signer or getattr(CODEX, 'signer', '{}').format(f'rust-v{version}'))
        self.asset, self.stored = asset, stored


@unittest.skipUnless(TOOLS_THERE, 'gpg and zstd are not installed')
class ToolsCase(unittest.TestCase):
    def setUp(self):
        # A dropped-privilege launcher cannot traverse nix develop's
        # root-only TMPDIR. Keep its private home under the sticky /tmp.
        directory = tempfile.TemporaryDirectory(prefix='cybexos-tools-', dir='/tmp')
        self.addCleanup(directory.cleanup)
        self.home = Path(directory.name)
        self.enterContext(patch.dict(os.environ, {'HOME': str(self.home), 'XDG_DATA_HOME': '', 'XDG_CONFIG_HOME': '',
                                                  'XDG_CACHE_HOME': ''}))
        # The Beast's test container runs as root, which the updater refuses.
        self.enterContext(patch.object(tools, 'is_root', return_value=False))
        self.enterContext(patch.object(CLAUDE.__class__, 'fingerprint', Key('Anthropic').fingerprint))
        self.enterContext(patch.object(tools, 'SHIPPED', self.home / 'tools.json'))
        self.enterContext(patch.object(tools.paths, 'is_arch', return_value=False))
        self.ship(SHIPPED)
        self.base = self.home / '.local/share/cybexos/tools'
        self.site = Site(self)

    def ship(self, versions):
        atomic(self.home / 'tools.json', {'schema': 1, 'tools': versions})

    def update(self, *names, **options):
        return {row['name']: row for row in tools.update(names or None, **options)['tools']}

    def claude(self, **options):
        return self.update('claude-code', **options)['claude-code']

    def codex(self, **options):
        return self.update('codex', **options)['codex']

    def clean(self):
        if self.base.is_symlink():
            self.base.unlink()
        shutil.rmtree(self.base, ignore_errors=True)

    def tree(self):
        return sorted(str(path.relative_to(self.base)) for path in self.base.rglob('*')
                      if path.name not in ('.lock', 'record.json'))

    def record(self, name='claude-code'):
        return read(self.base / name / 'record.json')


class UpdateTests(ToolsCase):
    def test_both_tools_update_to_verified_complete_releases_and_switch(self):
        self.site.claude('2.1.401')
        self.site.codex('0.181.0')
        seen = []
        rows = self.update(progress=lambda *step: seen.append(step))
        self.assertEqual([(row['state'], row['before'], row['installed'], row['source']) for row in rows.values()],
                         [('updated', '2.1.400', '2.1.401', 'account'), ('updated', '0.180.0', '0.181.0', 'account')])
        self.assertEqual(seen, [('Claude Code', '2.1.400', '2.1.401'), ('Codex', '0.180.0', '0.181.0')])
        self.assertEqual(tools.versions(), {'claude-code': '2.1.401', 'codex': '0.181.0'})
        # Codex's package stays whole, and nothing of the download is left.
        folder = self.base / 'codex/versions/0.181.0'
        self.assertTrue(all((folder / name).is_file() for name in ('codex-path/rg', 'codex-package.json',
                                                                   'codex-resources/voice/lib/libgst.so')))
        self.assertTrue(os.access(folder / 'codex-path/rg', os.X_OK))
        self.assertEqual([name for name in self.tree() if '.work' in name], [])
        # Again: nothing newer, so no download.
        self.site.requests.clear()
        self.assertEqual({row['state'] for row in self.update().values()}, {'current'})
        self.assertFalse([url for url in self.site.requests if url.endswith('.zst') or url == self.site.stored])

    def test_one_tools_failure_never_stops_the_other(self):
        self.site.codex('0.181.0')
        rows = self.update()
        self.assertEqual((rows['claude-code']['state'], rows['codex']['state']), ('unreachable', 'updated'))
        self.assertEqual(tools.versions(), {'claude-code': '2.1.400', 'codex': '0.181.0'})

    def test_never_a_downgrade_below_the_account_or_the_system(self):
        self.site.claude('2.1.399')
        self.assertEqual(self.claude()['state'], 'current')
        self.site.claude('2.1.405')
        self.claude()
        self.site.claude('2.1.402')
        row = self.claude()
        self.assertEqual((row['state'], row['installed']), ('current', '2.1.405'))
        # A newer Cybex OS release ships a newer one: it runs, and the copy goes.
        self.ship({'claude-code': '2.1.406'})
        self.assertEqual(tools.versions(), {'claude-code': '2.1.406'})
        self.assertEqual(self.claude()['source'], 'system')
        self.assertEqual([name for name in self.tree() if name.startswith('claude-code/')], ['claude-code/versions'])

    def test_refusals_leave_the_working_version_and_record_why(self):
        self.site.claude('2.1.401')
        self.claude()
        packed = f'{CLAUDE.base}/2.1.402/linux-x64/claude.zst'
        cases = {
            'not signed': lambda: self.site.claude('2.1.402', key=Key('Somebody')),
            'no valid linux-x64 checksum': lambda: self.site.claude('2.1.402', says='2.1.401'),
            'unexpected size': lambda: self.site.claude('2.1.402', claude_zst={'size': 0}),
            'larger than its publisher says': lambda: self.site.claude('2.1.402', claude_zst={'size': 5}),
            'differs from the published release': lambda: self.site.claude('2.1.402', claude_zst={'checksum': 'ab' * 32}),
            'program differs from the signed release': lambda: self.site.claude('2.1.402', claude={'checksum': 'ab' * 32}),
            'program differs': lambda: self.site.claude('2.1.402', claude={'size': 5}),
            'does not run on this computer': lambda: self.site.claude('2.1.402', answer='2.1.399 (Claude Code)'),
            'was interrupted': lambda: (self.site.claude('2.1.402'), self.site.cut.update({packed: 20})),
        }
        for reason, prepare in cases.items():
            with self.subTest(reason=reason):
                self.site.cut.clear()
                prepare()
                row = self.claude()
                self.assertEqual((row['state'], row['installed'], row['available']), ('failed', '2.1.401', '2.1.402'))
                self.assertIn(reason, row['error'])
                self.assertIn(reason, self.record()['failed']['error'])
                self.assertIn(reason, tools.status()[0]['error'])
                self.assertEqual(self.tree(), ['claude-code', 'claude-code/current', 'claude-code/versions',
                                               'claude-code/versions/2.1.401', 'claude-code/versions/2.1.401/claude'])
        self.site.cut.clear()
        self.site.claude('2.1.402')
        self.assertEqual(self.claude()['state'], 'updated')
        self.assertIsNone(self.record()['failed'])

    def test_redirects_leave_the_trusted_hosts_for_nobody(self):
        self.site.codex('0.181.0')
        for target in ('https://example.com/codex.tar.gz', 'http://github.com/codex.tar.gz', 'https://github.com:x@evil.example/'):
            with self.subTest(target=target):
                self.site.redirects[self.site.asset] = target
                self.site.requests.clear()
                row = self.codex()
                self.assertEqual((row['state'], row['installed']), ('failed', '0.180.0'))
                self.assertIn('outside the trusted endpoints', row['error'])
                self.assertNotIn(target, self.site.requests, 'refused before it was asked')
        self.site.claude('2.1.401')
        manifest = f'{CLAUDE.base}/2.1.401/manifest.json'
        self.site.redirects[manifest] = 'https://example.com/manifest.json'
        self.assertIn('outside the trusted endpoints', self.claude()['error'])

    def test_codex_packages_unpack_plain_files_inside_their_folder_only(self):
        outside = self.home / 'outside'
        cases = {
            '../../../escape': {'data': b'x'},
            '/' + str(outside).lstrip('/'): {'data': b'x'},
            'bin/link': {'type': tarfile.SYMTYPE, 'linkname': str(outside)},
            'bin/hard': {'type': tarfile.LNKTYPE, 'linkname': 'bin/codex'},
            'bin/pipe': {'type': tarfile.FIFOTYPE},
        }
        for name, options in cases.items():
            with self.subTest(member=name):
                self.site.codex('0.181.0', {name: options})
                self.assertIn('something unexpected', self.codex()['error'])
        self.site.codex('0.181.0', {'bin/codex': {'data': b'twice'}})
        self.assertIn('could not be unpacked', self.codex()['error'])
        self.assertFalse(outside.exists())
        self.assertEqual(list(self.home.rglob('escape')), [])
        for layout in ({'version': '0.180.0'}, {'execServer': 'bin/gone'}, {'pathDir': '../..'}, {'entrypoint': 'bin/other'}):
            with self.subTest(layout=layout):
                self.site.codex('0.181.0', layout=layout)
                self.assertIn('not complete', self.codex()['error'])
        with patch.object(tools, 'UNPACKED_LIMIT', 20):
            self.site.codex('0.181.0')
            self.assertIn('something unexpected', self.codex()['error'])
        self.site.archive('0.181.0', b'not an archive')
        self.assertIn('could not be unpacked', self.codex()['error'])
        self.site.archive('0.181.0', b'x', digest='ab' * 32)
        self.assertIn('differs from the published release', self.codex()['error'])
        # Whoever can replace the archive can replace its checksum too, but not
        # sign as OpenAI's release workflow.
        for signer in ('https://github.com/evil/codex/.github/workflows/rust-release.yml@refs/tags/rust-v0.181.0',
                       CODEX.signer.format('rust-v0.180.0')):
            self.site.archive('0.181.0', b'x', signer=signer)
            self.assertIn("not signed by OpenAI's release workflow", self.codex()['error'])
        del self.site.files[self.site.asset + '.sigstore']
        self.assertEqual(self.codex()['state'], 'failed')
        self.site.archive('0.181.0', b'x')
        with patch.object(tools, 'DOWNLOAD_LIMIT', 1), patch.object(tools.download, '__kwdefaults__',
                                                                    tools.download.__kwdefaults__ | {'limit': 0}):
            self.assertIn('exceeds its size limit', self.codex()['error'])
        self.assertEqual(tools.versions()['codex'], '0.180.0')

    def test_a_run_that_was_cut_off_is_cleared_and_repeated(self):
        self.site.claude('2.1.401')

        def killed(*_):
            raise SystemExit

        with patch.object(tools.Copies, 'clear', lambda *_: None), patch.object(tools.Tool, 'runs', killed), \
                self.assertRaises(SystemExit):
            self.claude()
        left = self.base / 'claude-code' / self.record()['work']
        self.assertTrue(left.is_dir())
        self.assertEqual(tools.versions()['claude-code'], '2.1.400')
        self.assertEqual(self.claude()['state'], 'updated')
        self.assertFalse(left.exists())
        # Killed while it wrote its very first record.
        self.clean()
        (self.base / 'claude-code').mkdir(parents=True)
        (self.base / 'claude-code/.publish-abc').write_text('{')
        self.assertEqual(self.claude()['state'], 'updated')

    def test_the_second_of_two_runs_stops(self):
        self.site.claude('2.1.401')
        started, go = threading.Event(), threading.Event()
        self.site.before[f'{CLAUDE.base}/latest'] = lambda: (started.set(), go.wait(20))
        first = threading.Thread(target=self.claude)
        first.start()
        try:
            self.assertTrue(started.wait(20))
            with self.assertRaisesRegex(Failure, 'already being updated'):
                tools.update()
            with self.assertRaisesRegex(Failure, 'already being updated'):
                tools.rollback('claude')
            with patch('cybexos.automatic.metered', return_value=False):
                self.assertEqual(tools.update(background=True)['skipped'], 'busy')
        finally:
            go.set()
            first.join()
        self.assertEqual(tools.versions()['claude-code'], '2.1.401')

    def test_somebody_elses_files_are_never_touched(self):
        elsewhere = self.home / 'elsewhere'
        elsewhere.mkdir()
        (elsewhere / 'claude').write_text('mine')
        folder = self.base / 'claude-code'

        def link(path, target):
            path.parent.mkdir(parents=True, exist_ok=True)
            path.symlink_to(target)

        cases = {
            'a folder of their own': lambda: (folder.mkdir(parents=True), (folder / 'notes').write_text('mine')),
            'a link for the folder': lambda: link(folder, elsewhere),
            'a link for all tools': lambda: link(self.base, elsewhere),
            'a version of their own': lambda: (folder / 'versions/2.1.401').mkdir(parents=True),
        }
        for name, prepare in cases.items():
            with self.subTest(name):
                self.clean()
                prepare()
                self.site.claude('2.1.401')
                if name == 'a link for all tools':
                    with self.assertRaises(tools.Foreign):
                        self.claude()
                else:
                    self.assertEqual(self.claude()['state'], 'foreign')
                self.assertEqual(tools.versions()['claude-code'], '2.1.400')
                self.assertEqual((elsewhere / 'claude').read_text(), 'mine')
                self.assertEqual(sorted(os.listdir(elsewhere)), ['claude'])
        for name, target in {'current': elsewhere / 'claude', 'versions': elsewhere, 'record.json': elsewhere / 'claude',
                             'invalid': None}.items():
            with self.subTest(replaced=name):
                self.clean()
                self.site.claude('2.1.401')
                self.claude()
                if target:
                    (folder / name).rename(self.home / f'real-{name}')
                    (folder / name).symlink_to(target)
                else:
                    (folder / 'record.json').write_text('{"schema": 1}')
                self.site.claude('2.1.402')
                self.assertEqual(self.claude()['state'], 'foreign')
                self.assertEqual((elsewhere / 'claude').read_text(), 'mine')
        # A home this account can't look into, as `runuser -u NAME` leaves root's.
        with patch.object(tools.os, 'lstat', side_effect=PermissionError):
            self.assertEqual(tools.status()[0]['state'], 'foreign')
            self.assertEqual(tools.versions()['claude-code'], '2.1.400')
        with patch.object(tools.os, 'geteuid', return_value=os.geteuid() + 1):
            self.assertEqual(tools.versions()['claude-code'], '2.1.400', "another account's copy")

    def test_rollback_goes_back_one_version_and_never_takes_that_one_again(self):
        for version in ('2.1.401', '2.1.402'):
            self.site.claude(version)
            self.claude()
        self.assertEqual(tools.rollback('claude'), {'name': 'claude-code', 'title': 'Claude Code', 'before': '2.1.402',
                                                    'installed': '2.1.401', 'source': 'account'})
        self.assertEqual(tools.versions()['claude-code'], '2.1.401')
        self.assertEqual(self.claude()['state'], 'refused')
        self.assertEqual(tools.discover()['tools'][0]['state'], 'refused')
        self.assertEqual(tools.rollback('claude-code')['source'], 'system')
        self.assertEqual(tools.versions()['claude-code'], '2.1.400')
        with self.assertRaisesRegex(Failure, 'already runs the version that comes with Cybex OS'):
            tools.rollback('claude-code')
        self.assertEqual(self.record()['refused'], ['2.1.401', '2.1.402'])
        self.site.claude('2.1.403')
        self.assertEqual(self.claude()['installed'], '2.1.403')
        # Rolled back as well, and its maker points at the older one again.
        tools.rollback('claude')
        self.site.claude('2.1.402')
        self.assertEqual(self.claude()['state'], 'refused')
        self.assertEqual((tools.versions()['claude-code'], self.record()['refused']), ('2.1.400', ['2.1.401', '2.1.402', '2.1.403']))
        with self.assertRaisesRegex(Failure, 'Choose claude-code or codex'):
            tools.rollback('folio')

    def test_only_the_previous_version_and_running_ones_are_kept(self):
        self.site.claude('2.1.401')
        self.claude()
        # A real program, so /proc names it: a session that stays open.
        running = self.base / 'claude-code/versions/2.1.401/claude'
        shutil.copy(os.path.realpath(shutil.which('sleep')), running)
        # Named sleep: in Nix's coreutils every command is one program that asks its name.
        with subprocess.Popen(['sleep', '60'], executable=running) as session:
            try:
                for version in ('2.1.402', '2.1.403', '2.1.404'):
                    self.site.claude(version)
                    self.claude()
                self.assertIsNone(session.poll(), 'the session is still open')
                self.assertEqual(self.record()['versions'], ['2.1.401', '2.1.403', '2.1.404'])
            finally:
                session.kill()
        self.claude()
        self.assertEqual(sorted(os.listdir(self.base / 'claude-code/versions')), ['2.1.403', '2.1.404'])

    def test_the_timer_asks_the_choice_and_the_connection_and_waits_a_day_after_a_bad_release(self):
        self.site.claude('2.1.401', answer='broken')
        background = {'background': True, 'is_metered': lambda: False}
        self.assertEqual(tools.update(background=True, is_metered=lambda: True)['skipped'], 'metered')
        tools.choose(False)
        self.assertEqual(tools.update(**background)['skipped'], 'off')
        self.assertEqual(self.site.requests, [])
        tools.choose(True)
        self.assertEqual(self.claude(**background)['state'], 'failed')
        self.site.requests.clear()
        self.assertIn('does not run', self.claude(**background)['error'])
        self.assertEqual(self.site.requests, [f'{CLAUDE.base}/latest'])
        self.claude()
        self.assertIn(f'{CLAUDE.base}/2.1.401/linux-x64/claude.zst', self.site.requests, 'by hand always tries')
        self.site.claude('2.1.401')
        day = 25 * 3600 + self.record()['failed']['at']
        self.assertEqual(self.claude(**background, now=lambda: day)['state'], 'updated')

    def test_an_interrupted_download_is_tried_again_at_the_next_run(self):
        self.site.claude('2.1.401')
        self.site.cut[f'{CLAUDE.base}/2.1.401/linux-x64/claude.zst'] = 10
        background = {'background': True, 'is_metered': lambda: False}
        self.assertEqual(self.claude(**background)['state'], 'failed')
        self.site.cut.clear()
        self.assertEqual(self.claude(**background)['state'], 'updated')

    def test_a_folder_that_cannot_be_read_is_said_and_breaks_nothing(self):
        self.site.claude('2.1.401')
        self.claude()
        for name in ('listdir', 'walk'):
            with self.subTest(name), patch.object(tools.os, name, side_effect=PermissionError(13, 'Permission denied')):
                row = tools.status()[0]
                self.assertEqual(row['installed'], '2.1.400')
                self.assertEqual(self.claude()['installed'], '2.1.400')
        self.assertEqual(tools.versions()['claude-code'], '2.1.401')
        record = self.base / 'claude-code/record.json'
        record.unlink()
        record.mkdir()
        self.assertEqual(tools.status()[0]['state'], 'foreign')

    def test_what_one_maker_publishes_never_stops_the_other_or_the_system(self):
        self.site.codex('0.181.0')
        manifest = f'{CLAUDE.base}/2.1.401/manifest.json'
        cases = {
            'latest is not text': {f'{CLAUDE.base}/latest': b'\xff\xfe'},
            'a manifest is a list': {manifest: b'[]', manifest + '.sig': None},
            'its platforms are text': {manifest: b'{"version": "2.1.401", "platforms": "x"}', manifest + '.sig': None},
            'its checksum is a number': {manifest: b'{"version": "2.1.401", "platforms": {"linux-x64": {"checksum": 5}}}', manifest + '.sig': None},
            'it is not text': {manifest: b'\xff\xfe', manifest + '.sig': None},
        }
        for name, files in cases.items():
            with self.subTest(name):
                self.clean()
                self.site.claude('2.1.401')
                for url, data in files.items():
                    self.site.files[url] = data if data is not None else Key('Anthropic').detach(files[url.removesuffix('.sig')])
                found = {row['name']: row['state'] for row in tools.discover()['tools']}
                self.assertEqual(found['codex'], 'available')
                rows = self.update()
                self.assertIn(rows['claude-code']['state'], ('failed', 'unreachable'))
                self.assertTrue(rows['claude-code']['error'])
                self.assertEqual(rows['codex']['state'], 'updated')
        with patch.object(tools, 'update', side_effect=ValueError('odd')), patch('sys.stdout', io.StringIO()) as out:
            cli_flows.update_tools_first()
        self.assertIn('were not updated', out.getvalue())

    def test_a_redirects_body_is_never_read(self):
        class Endless(io.BytesIO):
            def read(self, *_):
                raise AssertionError('read a redirect')

        self.site.codex('0.181.0')
        self.site.bodies[self.site.asset] = Endless()
        self.assertEqual(self.codex()['state'], 'updated')
        loop = f'{CLAUDE.base}/latest'
        self.site.redirects[loop] = loop
        self.assertIn('redirects too often', self.claude()['error'])

    def test_root_and_arch_are_refused(self):
        with patch.object(tools, 'is_root', return_value=True):
            for refused in (tools.update, lambda: tools.rollback('codex'), lambda: tools.choose(True)):
                with self.assertRaisesRegex(Failure, 'without sudo'):
                    refused()
            self.assertEqual(tools.versions(), SHIPPED)
        with patch.object(tools.paths, 'is_arch', return_value=True), self.assertRaisesRegex(Failure, 'Arch Linux'):
            tools.update()
        self.assertFalse(self.base.exists())


class ChoiceTests(ToolsCase):
    def test_on_by_default_and_the_accounts_choice_alone_decides(self):
        self.assertTrue(tools.automatic())
        tools.choose(False)
        self.assertFalse(tools.automatic())
        tools.choose(True)
        self.assertTrue(tools.automatic())
        (self.home / '.config/cybexos/tools.json').write_text('{not json')
        self.assertFalse(tools.automatic())

    def test_the_earlier_machine_policy_is_dropped_with_the_next_choice(self):
        # Its "off" was the default, written along with every other choice.
        from cybexos import automatic
        machine = self.home / 'update-automatic.json'
        atomic(machine, {'prepare': True, 'tools': False, 'confirm': True})
        self.assertEqual(automatic.choose(self.home, 'apps', True), {'prepare': True, 'apps': True, 'confirm': True})
        self.assertNotIn('tools', json.loads(machine.read_text()))

    def test_the_command_line_needs_no_administrator(self):
        out = io.StringIO()
        with patch.object(cli.sys, 'argv', ['cybex', 'update', 'automatic', 'tools', 'off', '--json']), \
                patch.object(cli, 'LIVE_MARKER', self.home / 'none'), patch.object(cli.os, 'execv') as privileged, \
                patch.object(cli_flows, 'run_privileged') as asked, patch('sys.stdout', out):
            cli.main()
        privileged.assert_not_called()
        asked.assert_not_called()
        self.assertIs(json.loads(out.getvalue())['automatic']['tools'], False)
        with patch.object(cli_flows.subprocess, 'run') as started:
            cli_flows.choose_tools(True)
        self.assertEqual(started.call_args.args[0], ['systemctl', '--user', 'start', '--no-block', 'cybexos-tools-update.service'])

    def test_versions_shown_are_the_ones_this_account_runs(self):
        self.site.claude('2.1.401')
        self.claude()
        row = {'name': 'claude-code', 'version': '2.1.400', 'path': '/nix/store/x', 'attributes': []}
        atomic(self.home / 'software.json', {'schema': 1, 'selected': [], 'packages': [row, {'name': 'git', 'version': '2'}]})
        with patch.object(software, 'document', return_value={'packages': []}):
            shown = software.inventory(self.home / 'software.json', self.home)['packages']
        self.assertEqual((shown[0]['version'], shown[0]['systemVersion'], shown[1]), ('2.1.401', '2.1.400', {'name': 'git', 'version': '2'}))
        self.site.claude('2.1.402')
        found = tools.discover()
        self.assertEqual((found['state'], [row['state'] for row in found['tools']]), ('available', ['available', 'unreachable']))
        text = cli_format.format_update_check({'cybexos': {'state': 'current', 'installed': '1.0.0'}, 'tools': found})
        self.assertIn('Claude Code 2.1.401 → 2.1.402', text)
        self.assertIn("Run 'cybex update tools'", text)
        self.assertIn('your account', cli_format.format_tools(found))
        self.assertEqual(self.tree()[1:3], ['claude-code/current', 'claude-code/versions'], 'checking installs nothing')


class LauncherTests(ToolsCase):
    """nix/packages/agent-tools/launch.sh, filled in as the package does."""

    def setUp(self):
        super().setUp()
        self.launcher = self.home / 'launcher'
        shipped = self.home / 'shipped'
        shipped.write_bytes(program('shipped'))
        shipped.chmod(0o755)
        text = (ROOT / 'nix/packages/agent-tools/launch.sh').read_text()
        text = text.replace('#!/bin/bash', '#!' + os.path.realpath(shutil.which('bash')), 1)
        for name, value in {'find': os.path.realpath(shutil.which('find')), 'title': 'Claude Code', 'name': 'claude-code', 'program': 'claude',
                            'version': '2.1.400', 'shipped': str(shipped)}.items():
            text = text.replace(f'@{name}@', value)
        self.launcher.write_text(text)
        self.launcher.chmod(0o755)
        self.assertNotRegex(text, r'@[a-z]+@')

    def start(self, *arguments, before=(), **environment):
        options = {}
        if os.geteuid() == 0 and not before:
            # The Beast's test container: drop to an ordinary account.
            subprocess.run(['chown', '-hR', '65534:65534', str(self.home)], check=True)
            options = {'user': 65534, 'group': 65534, 'extra_groups': []}
        result = subprocess.run([*before, self.launcher, *arguments], capture_output=True, text=True,
                                env={'HOME': str(self.home), 'PATH': '/nonexistent'} | environment, **options)
        if os.geteuid() == 0 and not before:
            subprocess.run(['chown', '-hR', '0:0', str(self.home)], check=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.strip()

    def copy(self, version, content=None):
        folder = self.base / 'claude-code/versions' / version
        folder.mkdir(parents=True, exist_ok=True)
        (folder / 'claude').write_bytes(program(version) if content is None else content)
        (folder / 'claude').chmod(0o755)
        (self.base / 'claude-code/current').write_text(version + '\n')
        atomic(self.base / 'claude-code/record.json', {'schema': 1, 'versions': [version], 'refused': [], 'work': '', 'failed': None})
        for path in (self.home, *self.home.rglob('*')):
            if path.is_dir():
                path.chmod(0o755)
        return folder / 'claude'

    def test_it_starts_a_newer_complete_copy_and_otherwise_the_systems(self):
        self.assertEqual(self.start('a b', '$c'), 'shipped a b $c')
        for version, expected in (('2.1.401', '2.1.401'), ('2.2.0', '2.2.0'), ('3.0.0', '3.0.0'), ('2.1.1000', '2.1.1000'),
                                  ('2.1.400', 'shipped'), ('2.1.99', 'shipped'), ('2.0.999', 'shipped'), ('1.9.999', 'shipped')):
            with self.subTest(version=version):
                self.copy(version)
                self.assertEqual(self.start('a b', '$c'), f'{expected} a b $c')
                self.assertEqual(tools.versions()['claude-code'], '2.1.400' if expected == 'shipped' else version)

    def test_it_falls_back_when_the_copy_is_not_whole_or_not_ours(self):
        good = self.copy('2.1.401')
        current = self.base / 'claude-code/current'
        tricks = {
            'not a version': lambda: current.write_text('../../../../evil\n'),
            'octal and huge': lambda: current.write_text('2.1.0401\n'),
            'too long': lambda: current.write_text('2.1.99999999999999999999\n'),
            'no choice': lambda: current.unlink(),
            'a linked choice': lambda: (current.rename(self.home / 'real'), current.symlink_to(self.home / 'real')),
            'not executable': lambda: good.chmod(0o644),
            'a linked program': lambda: (good.rename(self.home / 'real'), good.symlink_to(self.home / 'real')),
            'a linked version': lambda: (good.parent.rename(self.home / 'real'), good.parent.symlink_to(self.home / 'real')),
            'no program': lambda: good.unlink(),
        }
        for name, trick in tricks.items():
            with self.subTest(name):
                shutil.rmtree(self.base)
                for left in (self.home / 'real',):
                    shutil.rmtree(left) if left.is_dir() else left.unlink(missing_ok=True)
                self.copy('2.1.401')
                self.assertEqual(self.start(), '2.1.401')
                trick()
                self.assertEqual(self.start(), 'shipped')
                self.assertEqual(tools.versions()['claude-code'], '2.1.400')
        shutil.rmtree(self.base)
        self.copy('2.1.401', b'#!/nonexistent/loader\n')
        self.assertEqual(self.start(), 'shipped', 'a copy that cannot start at all')

    def test_a_copy_others_can_change_never_starts(self):
        program = self.copy('2.1.401')
        (program.parent / 'helpers').mkdir()
        (program.parent / 'helpers/rg').write_text('x')
        parts = [self.home, self.home / '.local', self.home / '.local/share', self.home / '.local/share/cybexos', self.base,
                 self.base / 'claude-code', self.base / 'claude-code/current', self.base / 'claude-code/record.json',
                 self.base / 'claude-code/versions', program.parent, program, program.parent / 'helpers', program.parent / 'helpers/rg']
        for path in parts:
            mode = path.stat().st_mode & 0o777
            for extra in (0o020, 0o002):
                with self.subTest(path=path.relative_to(self.home), extra=oct(extra)):
                    path.chmod(mode | extra)
                    self.assertEqual(self.start(), 'shipped')
                    self.assertEqual(tools.versions()['claude-code'], '2.1.400')
                    path.chmod(mode)
        self.assertEqual((self.start(), tools.versions()['claude-code']), ('2.1.401', '2.1.401'))
        # The way there counts as well as where it leads.
        shared = self.home / 'shared'
        shared.mkdir()
        (shared / 'data').symlink_to(self.home / '.local/share')
        self.assertEqual(self.start(XDG_DATA_HOME=str(shared / 'data')), '2.1.401')
        shared.chmod(0o777)
        self.assertEqual(self.start(XDG_DATA_HOME=str(shared / 'data')), 'shipped')
        shared.chmod(0o755)
        (self.home / '.local/share').chmod(0o775)
        self.assertEqual(self.start(XDG_DATA_HOME=str(shared / 'data')), 'shipped')

    def test_a_copy_without_its_record_never_starts(self):
        self.copy('2.1.401')
        record = self.base / 'claude-code/record.json'
        for content in ('{"schema": 1, "versions": ["2.1.400"]}', '{"schema": 2, "versions": ["2.1.401"]}', 'x', None):
            with self.subTest(content=content):
                record.unlink(missing_ok=True)
                if content:
                    record.write_text(content)
                self.assertEqual(self.start(), 'shipped')
                self.assertEqual(tools.versions()['claude-code'], '2.1.400')

    def test_a_sandbox_that_does_not_know_root_starts_the_copy(self):
        self.copy('2.1.401')
        before = [shutil.which('unshare') or 'unshare', '--user', '--map-current-user']
        if os.geteuid() == 0 or subprocess.run([*before, 'true'], capture_output=True).returncode:
            self.skipTest('no user namespaces to be an ordinary account in')
        self.assertEqual(self.start(before=before), '2.1.401')

    def test_the_folder_a_command_runs_in_never_supplies_the_program(self):
        self.copy('2.1.401')
        with contextlib.chdir(self.home):
            self.assertEqual(self.start(HOME=str(self.home)), '2.1.401')
            for environment in ({'HOME': '.'}, {'HOME': ''}, {'HOME': '.', 'XDG_DATA_HOME': '.local/share'}):
                with self.subTest(environment), patch.dict(os.environ, environment):
                    self.assertEqual(self.start(**environment), 'shipped')
                    self.assertEqual(tools.versions()['claude-code'], '2.1.400')
                    with self.assertRaises(Failure):
                        tools.update()

    def test_the_data_folder_and_a_missing_home(self):
        self.copy('2.1.401')
        data = self.home / 'data'
        shutil.copytree(self.home / '.local/share', data)
        shutil.rmtree(self.base)
        self.assertEqual(self.start(), 'shipped')
        self.assertEqual(self.start(XDG_DATA_HOME=str(data)), '2.1.401')
        self.assertEqual(self.start(XDG_DATA_HOME='data'), 'shipped', 'a relative path is not one')
        self.assertEqual(self.start(HOME=''), 'shipped')

    def test_root_always_gets_the_systems_copy(self):
        self.copy('2.1.401')
        if os.geteuid() == 0:
            before = [shutil.which('env')]  # the launcher's PATH is deliberately empty
        else:
            before = [shutil.which('unshare') or 'unshare', '--user', '--map-root-user']
            if subprocess.run([*before, 'true'], capture_output=True).returncode:
                self.skipTest('no user namespaces to be root in')
        self.assertEqual(self.start(before=before), 'shipped')


if __name__ == '__main__':
    unittest.main()
