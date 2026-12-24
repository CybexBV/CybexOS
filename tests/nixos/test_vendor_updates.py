"""scripts/vendor-pins and release/vendor-branch with recorded upstream answers, a
throwaway Git origin and a recording release/publish; no network."""
import base64
import importlib.machinery
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
loader = importlib.machinery.SourceFileLoader('vendor_pins', str(ROOT / 'scripts/vendor-pins'))
spec = importlib.util.spec_from_loader(loader.name, loader)
pins = importlib.util.module_from_spec(spec)
loader.exec_module(pins)
from cybexos import sigstore  # noqa: E402  (vendor-pins puts the updater on sys.path)

CODEX_DIGEST = 'ab' * 32
CLAUDE_BINARY = 'cd' * 32
CLAUDE_PACKED = 'ef' * 32
CLAUDE = 'https://downloads.claude.ai/claude-code-releases'


def sri(digest):
    return 'sha256-' + base64.b64encode(bytes.fromhex(digest)).decode()


def codex_release(version, digest=CODEX_DIGEST, listed=None, **flags):
    tag = f'rust-v{version}'
    base = f'https://github.com/openai/codex/releases/download/{tag}/'
    asset = 'codex-package-x86_64-unknown-linux-musl.tar.gz'
    return dict({'tag_name': tag, 'prerelease': False, 'draft': False, 'published_at': '2026-11-06T01:40:00Z',
                 'assets': [{'name': asset, 'digest': 'sha256:' + digest, 'browser_download_url': base + asset},
                            {'name': 'codex-package_SHA256SUMS', 'digest': 'sha256:' + '0' * 64,
                             'browser_download_url': base + 'codex-package_SHA256SUMS'}]}, **flags)


def claude_manifest(version, binary, checksum, **overrides):
    return json.dumps(dict({'version': version, 'buildDate': '2026-11-10T00:53:25Z',
                            'platforms': {'linux-x64': {'binary': binary, 'checksum': checksum, 'size': 1},
                                          'darwin-arm64': {'binary': binary, 'checksum': '1' * 64}}},
                           **overrides)).encode()


class VendorPinTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-vendor-pins-')
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        for name, record in (('codex', {'version': '0.166.0', 'url': 'old', 'hash': 'old'}),
                             ('claude-code', {'version': '2.1.311', 'url': 'old', 'hash': 'old', 'binarySha256': 'old'}),
                             ('brave', {'version': '1.99.55', 'url': 'old', 'hash': 'old'})):
            (self.root / 'nix/packages' / name).mkdir(parents=True)
            (self.root / 'nix/packages' / name / 'release.json').write_text(json.dumps(record) + '\n')
        (self.root / 'arch/vendor').mkdir(parents=True)
        for name in ('ardia.json', 'ardia-nightly.json'):
            shutil.copy2(ROOT / 'arch/vendor' / name, self.root / 'arch/vendor' / name)
        patch = mock.patch.object(pins, 'ROOT', self.root)
        patch.start()
        self.addCleanup(patch.stop)
        # Upstream as recorded: GitHub's release pages and plain downloads.
        self.pages = {}
        self.files = {}
        self.signatures = {}
        # The signature itself is test_sigstore.py's part.
        patch = mock.patch('cybexos.sigstore.verify', self.sigstore)
        patch.start()
        self.addCleanup(patch.stop)
        for target, function in (('github', self.github), ('fetch', self.fetch), ('signed', self.signed)):
            patch = mock.patch.object(pins, target, function)
            patch.start()
            self.addCleanup(patch.stop)
        self.serve_codex([codex_release('0.169.0-alpha.7', prerelease=True), codex_release('0.167.0'),
                          codex_release('0.166.0')])
        self.serve_claude('2.1.322')

    def github(self, path):
        return self.pages[path]

    def sigstore(self, bundle, digest, identity):
        tag = identity.rsplit('/', 1)[-1]
        self.assertEqual(identity, f'https://github.com/openai/codex/.github/workflows/rust-release.yml@refs/tags/{tag}')
        if bundle != b'signed ' + tag.encode() or digest != CODEX_DIGEST:
            raise sigstore.Unsigned('The archive was signed by somebody else')

    def fetch(self, url, limit=1 << 20):
        if url not in self.files:
            raise pins.urllib.error.URLError(f'not recorded: {url}')
        return self.files[url]

    def signed(self, data, signature, key, fingerprint):
        self.assertEqual(key, b'anthropic key')
        self.assertEqual(fingerprint, '31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE')
        return self.signatures.get(signature) == data

    def serve_codex(self, releases, digest=CODEX_DIGEST):
        self.pages = {'/repos/openai/codex/releases?per_page=20&page=1': releases}
        for release in releases:
            sums = release['assets'][1]['browser_download_url']
            self.files[release['assets'][0]['browser_download_url'] + '.sigstore'] = b'signed ' + release['tag_name'].encode()
            self.files[sums] = (f'{digest}  codex-package-x86_64-unknown-linux-musl.tar.gz\n'
                                f'{"9" * 64}  codex-package-aarch64-apple-darwin.tar.gz\n').encode()

    def serve_claude(self, version, binary=None, packed=None):
        binary = binary or claude_manifest(version, 'claude', CLAUDE_BINARY)
        packed = packed or claude_manifest(version, 'claude.zst', CLAUDE_PACKED)
        self.files.update({
            f'{CLAUDE}/latest': f'{version}\n'.encode(),
            'https://downloads.claude.ai/keys/claude-code.asc': b'anthropic key',
            f'{CLAUDE}/{version}/manifest.json': binary,
            f'{CLAUDE}/{version}/manifest.json.sig': b'sig:' + binary,
            f'{CLAUDE}/{version}/manifest.zst.json': packed,
            f'{CLAUDE}/{version}/manifest.zst.json.sig': b'sig:' + packed,
        })
        self.signatures = {b'sig:' + binary: binary, b'sig:' + packed: packed}

    def pin(self, name):
        return next(pin for pin in pins.PINS if pin.name == name)

    def record(self, name):
        return json.loads((self.root / 'nix/packages' / name / 'release.json').read_text())

    def test_ardia_updates_only_the_verified_stable_pin_for_both_bases(self):
        pin = self.pin('ardia')
        recipe = self.root / pin.file
        original = json.loads(recipe.read_text())
        asset = 'Ardia-2.0.1-linux-x64.tar.xz'
        url = f'https://github.com/ardia-browser/ardia/releases/download/v2.0.1/{asset}'
        digest = 'bc' * 32
        page = self.pages['/repos/ardia-browser/ardia/releases/latest'] = {
            'tag_name': 'v2.0.1-nightly.1',
            'assets': [{'name': asset, 'digest': 'sha256:' + digest, 'browser_download_url': url},
                       {'name': asset + '.sha256', 'browser_download_url': url + '.sha256'}]}
        with self.assertRaisesRegex(SystemExit, 'unexpected Ardia release'):
            pin.latest()
        page['tag_name'] = 'v2.0.1'
        self.files[url + '.sha256'] = b'0' * 64
        with self.assertRaisesRegex(SystemExit, 'checksums disagree'):
            pins.update(['ardia'])
        self.assertEqual(json.loads(recipe.read_text()), original)
        self.files[url + '.sha256'] = f'{digest}  {asset}'.encode()
        change, = pins.update(['ardia'])
        self.assertEqual(change['checks'], ['packages.x86_64-linux.ardia', 'checks.x86_64-linux.browser-ardia'])
        original.update(version='2.0.1', sha256=digest, url=url)
        original['source'].update(tag='v2.0.1', checksumAsset=asset + '.sha256')
        self.assertEqual(json.loads(recipe.read_text()), original)

    def test_ardia_nightly_moves_its_own_pin_through_nightlies_and_stable_releases(self):
        pin = self.pin('ardia-nightly')
        recipe, stable = self.root / pin.file, self.root / 'arch/vendor/ardia.json'
        record = json.loads(recipe.read_text()) | {'version': '3.0.0-nightly.9'}
        recipe.write_text(json.dumps(record))
        before = stable.read_text()
        digest = 'bc' * 32

        def offer(*versions, linux):
            self.files[pin.feed] = ''.join(
                f'<sparkle:shortVersionString>{v}</sparkle:shortVersionString>' for v in versions).encode()
            for version in versions:
                asset = f'Ardia-{version}-linux-x64.tar.xz'
                url = f'https://github.com/ardia-browser/ardia/releases/download/v{version}/{asset}'
                self.files[url + '.sha256'] = f'{digest}  {asset}'.encode()
                self.pages[f'/repos/ardia-browser/ardia/releases/tags/v{version}'] = {'assets': [
                    {'name': asset, 'digest': 'sha256:' + digest, 'browser_download_url': url},
                    {'name': asset + '.sha256', 'browser_download_url': url + '.sha256'}] if version in linux else []}

        offer('2.9.0', '3.0.0-nightly.9', linux=('3.0.0-nightly.9',))
        with self.assertRaisesRegex(SystemExit, 'already current'):
            pins.update(['ardia-nightly'])
        offer('3.0.0-nightly.11', '3.0.0-nightly.10', '3.0.0-nightly.9', linux=('3.0.0-nightly.10',))
        change, = pins.update(['ardia-nightly'])
        self.assertEqual((change['to'], change['file']), ('3.0.0-nightly.10', 'arch/vendor/ardia-nightly.json'))
        offer('3.0.0-nightly.10', '3.0.0', linux=('3.0.0',))
        change, = pins.update(['ardia-nightly'])
        self.assertEqual((change['from'], change['to']), ('3.0.0-nightly.10', '3.0.0'))
        written = json.loads(recipe.read_text())
        self.assertEqual((written['version'], written['source']['tag'], written['package']['name']), ('3.0.0', 'v3.0.0', 'ardia-nightly'))
        self.assertEqual(stable.read_text(), before)

    def test_codex_follows_stable_releases_only(self):
        self.serve_codex([codex_release('0.169.0-alpha.7', prerelease=True), dict(codex_release('0.168.0'), draft=True),
                          dict(codex_release('0.167.0'), tag_name='libcap-v2.75'), codex_release('0.166.0'),
                          codex_release('0.165.0')])
        self.assertEqual(self.pin('codex').latest()['version'], '0.166.0')

    def test_codex_reads_further_pages_until_a_stable_release(self):
        alphas = [codex_release(f'0.169.0-alpha.{n}', prerelease=True) for n in range(20)]
        self.pages = {'/repos/openai/codex/releases?per_page=20&page=1': alphas,
                      '/repos/openai/codex/releases?per_page=20&page=2': [codex_release('0.167.0')]}
        self.assertEqual(self.pin('codex').latest()['version'], '0.167.0')
        self.pages = {'/repos/openai/codex/releases?per_page=20&page=1': alphas[:5]}
        with self.assertRaisesRegex(SystemExit, 'no Codex stable release'):
            self.pin('codex').latest()

    def test_codex_needs_matching_github_and_openai_checksums(self):
        pin = self.pin('codex')
        change = pin.update(pin.latest())
        self.assertEqual(change['record'], {
            'version': '0.167.0', 'hash': sri(CODEX_DIGEST),
            'url': 'https://github.com/openai/codex/releases/download/rust-v0.167.0/'
                   'codex-package-x86_64-unknown-linux-musl.tar.gz'})
        self.assertIn('Codex', change['notes'])
        self.assertIn('0.167.0', change['notes'])
        self.files[change['record']['url'] + '.sigstore'] = b'signed rust-v0.166.0'
        with self.assertRaisesRegex(SystemExit, "not signed by OpenAI's release workflow"):
            pin.update(pin.latest())
        self.serve_codex([codex_release('0.167.0')], digest='12' * 32)
        with self.assertRaisesRegex(SystemExit, 'checksums disagree'):
            pin.update(pin.latest())
        release = codex_release('0.167.0')
        release['assets'] = release['assets'][:1]
        with self.assertRaisesRegex(SystemExit, 'with a checksum'):
            pin.update({'version': '0.167.0', 'release': release})
        self.serve_codex([codex_release('0.167.0')])
        release = codex_release('0.167.0')
        release['assets'][0]['browser_download_url'] = 'https://example.invalid/codex.tar.gz'
        with self.assertRaisesRegex(SystemExit, 'unexpected download location'):
            pin.update({'version': '0.167.0', 'release': release})

    def test_claude_code_follows_the_latest_channel_and_its_signed_manifests(self):
        pin = self.pin('claude-code')
        latest = pin.latest()
        self.assertEqual((latest['version'], latest['release']['published_at']), ('2.1.322', '2026-11-10T00:53:25Z'))
        change = pin.update(latest)
        self.assertEqual(change['record'], {
            'version': '2.1.322', 'url': f'{CLAUDE}/2.1.322/linux-x64/claude.zst',
            'hash': sri(CLAUDE_PACKED), 'binarySha256': CLAUDE_BINARY})
        self.assertIn('Claude Code', change['notes'])

    def test_claude_code_refuses_unsigned_or_inconsistent_manifests(self):
        pin = self.pin('claude-code')
        self.signatures.pop(next(iter(self.signatures)))
        with self.assertRaisesRegex(SystemExit, "not signed by Anthropic's release key"):
            pin.update({'version': '2.1.322'})
        self.serve_claude('2.1.322', binary=claude_manifest('2.1.321', 'claude', CLAUDE_BINARY))
        with self.assertRaisesRegex(SystemExit, 'no linux-x64 checksum'):
            pin.update({'version': '2.1.322'})
        self.serve_claude('2.1.322', packed=claude_manifest('2.1.322', 'claude.zst', 'not a digest'))
        with self.assertRaisesRegex(SystemExit, 'no linux-x64 checksum'):
            pin.update({'version': '2.1.322'})
        self.serve_claude('2.1.322', packed=claude_manifest('2.1.322', 'claude', CLAUDE_PACKED))
        with self.assertRaisesRegex(SystemExit, 'file names'):
            pin.update({'version': '2.1.322'})
        self.files[f'{CLAUDE}/latest'] = b'<html>unavailable</html>'
        with self.assertRaisesRegex(SystemExit, 'unexpected Claude Code version'):
            pin.latest()

    def test_status_reports_every_pin_behind_upstream(self):
        self.pages['/repos/brave/brave-browser/releases?per_page=100'] = []
        self.pages['/repos/ardia-browser/ardia/releases/latest'] = {'tag_name': 'v2.0.1'}
        self.files[self.pin('ardia-nightly').feed] = b'<sparkle:shortVersionString>9.0.0-nightly.2</sparkle:shortVersionString>'
        self.pages['/repos/ardia-browser/ardia/releases/tags/v9.0.0-nightly.2'] = {
            'assets': [{'name': 'Ardia-9.0.0-nightly.2-linux-x64.tar.xz'}]}
        for name in ('t3-code', 'omawrite', 'folio'):
            pin = self.pin(name)
            patch = mock.patch.object(pin, 'pinned', return_value='1.0.0')
            patch.start()
            self.addCleanup(patch.stop)
            self.pages[f'/repos/{pin.repository}/releases/latest'] = {'tag_name': 'v1.0.0', 'published_at': ''}
        with mock.patch.object(self.pin('brave-origin'), 'latest', return_value={'version': '1.99.55', 'release': {}}):
            rows = {row['name']: row for row in pins.status()}
        self.assertTrue(rows['codex']['behind'])
        self.assertTrue(rows['claude-code']['behind'])
        self.assertTrue(rows['ardia-nightly']['behind'])
        self.assertFalse(rows['brave-origin']['behind'])
        self.assertEqual(rows['claude-code']['published'], '2026-11-10')
        report = pins.markdown(list(rows.values()))
        self.assertIn('| Codex (`nix/packages/codex/release.json`) | 0.166.0 | 0.167.0 | 2026-11-06 | automatic, on the vendor-update branch |', report)
        self.assertIn('| Claude Code (`nix/packages/claude-code/release.json`) | 2.1.311 | 2.1.322 |', report)

    def test_update_rewrites_every_named_pin_and_lists_the_changes(self):
        changes = pins.update(['codex', 'claude-code'])
        self.assertEqual([(c['name'], c['title'], c['from'], c['to'], c['file']) for c in changes], [
            ('codex', 'Codex', '0.166.0', '0.167.0', 'nix/packages/codex/release.json'),
            ('claude-code', 'Claude Code', '2.1.311', '2.1.322', 'nix/packages/claude-code/release.json')])
        self.assertTrue(all(change['notes'] and change['checks'] for change in changes))
        self.assertEqual(self.record('codex')['version'], '0.167.0')
        self.assertEqual(self.record('claude-code')['binarySha256'], CLAUDE_BINARY)
        self.assertTrue((self.root / 'nix/packages/codex/release.json').read_text().endswith('}\n'))

    def test_update_changes_nothing_unless_every_pin_checks_out(self):
        self.signatures.clear()
        with self.assertRaisesRegex(SystemExit, 'not signed'):
            pins.update(['codex', 'claude-code'])
        self.assertEqual(self.record('codex')['version'], '0.166.0')
        self.assertEqual(self.record('claude-code')['version'], '2.1.311')
        with self.assertRaisesRegex(SystemExit, 'is not an automatically updated pin'):
            pins.update(['codex', 't3-code'])
        self.serve_claude('2.1.311')
        with self.assertRaisesRegex(SystemExit, 'Claude Code 2.1.311 is already current'):
            pins.update(['codex', 'claude-code'])
        self.assertEqual(self.record('codex')['version'], '0.166.0')

    def test_update_prints_a_json_list(self):
        with mock.patch('sys.stdout') as stdout:
            self.assertEqual(pins.main(['update', 'codex']), 0)
        printed = json.loads(''.join(call.args[0] for call in stdout.write.call_args_list))
        self.assertEqual([change['to'] for change in printed], ['0.167.0'])
        with self.assertRaises(SystemExit):
            pins.main(['update'])


# gpg as vendor-pins runs it: --dearmor copies the key; --verify answers with
# the status lines and exit status the test chooses.
FAKE_GPG = r"""#!/bin/sh
for argument in "$@"; do
  case $argument in
    --dearmor) cat; exit 0 ;;
    --verify) printf '%s\n' "$FAKE_GPG_STATUS"; exit "$FAKE_GPG_EXIT" ;;
  esac
done
exit 2
"""


class SignatureTests(unittest.TestCase):
    fingerprint = '31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE'

    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-vendor-gpg-')
        self.addCleanup(directory.cleanup)
        (Path(directory.name) / 'gpg').write_text(FAKE_GPG)
        (Path(directory.name) / 'gpg').chmod(0o755)
        self.path = f'{directory.name}:{os.environ["PATH"]}'

    def verify(self, status, exit_status=0):
        environment = {'PATH': self.path, 'FAKE_GPG_STATUS': status, 'FAKE_GPG_EXIT': str(exit_status)}
        with mock.patch.dict(os.environ, environment):
            return pins.signed(b'manifest', b'signature', b'key', self.fingerprint)

    def test_only_a_valid_signature_by_the_pinned_primary_key_counts(self):
        valid = f'[GNUPG:] GOODSIG BAA929FF1A7ECACE Anthropic\n[GNUPG:] VALIDSIG {"1" * 40} 2026-11-10 0 4 0 1 10 00 {self.fingerprint}'
        self.assertTrue(self.verify(valid))
        self.assertFalse(self.verify(valid, exit_status=1))
        self.assertFalse(self.verify(valid.replace(self.fingerprint, '2' * 40)))
        self.assertFalse(self.verify(f'[GNUPG:] GOODSIG {self.fingerprint}'))

    def test_missing_gpg_is_an_error(self):
        with mock.patch.dict(os.environ, {'PATH': '/nonexistent'}), self.assertRaisesRegex(SystemExit, 'gpg is needed'):
            pins.signed(b'manifest', b'signature', b'key', self.fingerprint)


class VendorBranchTests(unittest.TestCase):
    """release/vendor-branch: verified pins go to a branch, never to main or a release."""
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-vendor-branch-')
        self.addCleanup(directory.cleanup)
        base = Path(directory.name)
        self.origin, self.work = base / 'origin.git', base / 'work'
        self.git('init', '--quiet', '--bare', '--initial-branch=main', str(self.origin), cwd=base)
        self.git('init', '--quiet', '--initial-branch=main', str(self.work), cwd=base)
        for name, value in (('user.name', 'Release Test'), ('user.email', 'release@example.invalid')):
            self.git('config', name, value)
        (self.work / 'release').mkdir()
        shutil.copy2(ROOT / 'release/vendor-branch', self.work / 'release/vendor-branch')
        # A publish that must never run.
        (self.work / 'release/publish').write_text('#!/bin/sh\necho published >> "$PUBLISH_LOG"\nexit 1\n')
        (self.work / 'release/publish').chmod(0o755)
        (self.work / 'VERSION').write_text('1.0.27\n')
        for name, version in (('codex', '0.166.0'), ('claude-code', '2.1.311')):
            (self.work / 'nix/packages' / name).mkdir(parents=True)
            (self.work / 'nix/packages' / name / 'release.json').write_text(json.dumps({'version': version}) + '\n')
        self.git('add', '.')
        self.git('commit', '--quiet', '-m', 'Release fixture')
        self.git('remote', 'add', 'origin', str(self.origin))
        self.git('push', '--quiet', 'origin', 'main')
        self.main = self.git('rev-parse', 'HEAD').strip()
        self.changes, self.log = base / 'changes.json', base / 'publish.log'
        self.environment = os.environ | {'PUBLISH_LOG': str(self.log)}

    def git(self, *arguments, cwd=None):
        return subprocess.run(['git', *arguments], cwd=cwd or self.work, check=True, capture_output=True, text=True).stdout

    def update(self, *pins_):
        changes = []
        for name, title, version, notes in pins_:
            file = f'nix/packages/{name}/release.json'
            before = json.loads((self.work / file).read_text())['version']
            (self.work / file).write_text(json.dumps({'version': version}) + '\n')
            changes.append({'name': name, 'title': title, 'from': before, 'to': version, 'file': file,
                            'checks': [], 'notes': notes})
        self.changes.write_text(json.dumps(changes))

    def branch(self, *arguments):
        return subprocess.run([str(self.work / 'release/vendor-branch'), str(self.changes), *arguments],
                              cwd=self.work, env=self.environment, capture_output=True, text=True)

    def both(self):
        self.update(('codex', 'Codex', '0.167.0', 'Codex moves to 0.167.0.'),
                    ('claude-code', 'Claude Code', '2.1.322', 'Claude Code moves to 2.1.322.'))

    def test_verified_pins_go_to_a_branch_and_never_to_main_or_a_release(self):
        self.both()
        result = self.branch()
        self.assertEqual(result.returncode, 0, result.stderr)
        branch = result.stdout.strip()
        self.assertEqual(branch, 'vendor-update')
        self.assertEqual(self.git('log', '--format=%s', 'origin/' + branch, '-3').splitlines(), [
            'Update Claude Code to 2.1.322', 'Update Codex to 0.167.0', 'Release fixture'])
        self.assertIn('Claude Code moves to 2.1.322.', self.git('log', '--format=%b', '-1', 'origin/' + branch))
        self.assertEqual(self.git('show', '--stat', '--format=', 'origin/' + branch).split()[0],
                         'nix/packages/claude-code/release.json')
        self.assertEqual(self.git('rev-parse', 'origin/main').strip(), self.main)
        self.assertEqual(self.git('show', 'origin/' + branch + ':VERSION'), '1.0.27\n')
        self.assertEqual(self.git('ls-remote', '--tags', 'origin'), '')
        self.assertFalse(self.log.exists())

    def test_shared_ardia_recipes_are_allowed_pins(self):
        (self.work / 'arch/vendor').mkdir(parents=True)
        changes = []
        for name, title in (('ardia', 'Ardia'), ('ardia-nightly', 'Ardia Nightly')):
            recipe = f'arch/vendor/{name}.json'
            (self.work / recipe).write_text('{"version":"2.0.1"}')
            changes.append({'file': recipe, 'title': title, 'to': '2.0.1', 'notes': f'Update {title}.'})
        self.changes.write_text(json.dumps(changes))
        result = self.branch('--dry-run')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('Update Ardia to 2.0.1', result.stdout)
        self.assertIn('Update Ardia Nightly to 2.0.1', result.stdout)

    def test_dry_run_pushes_nothing(self):
        self.both()
        result = self.branch('--dry-run')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('Update Claude Code to 2.1.322', result.stdout)
        self.assertEqual(self.git('ls-remote', '--heads', 'origin').count('\n'), 1)
        self.assertEqual(self.git('rev-parse', 'origin/main').strip(), self.main)

    def test_unexpected_input_or_changes_are_refused(self):
        self.both()
        (self.work / 'VERSION').write_text('9.9.9\n')
        result = self.branch()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('may be changed', result.stderr)
        self.git('checkout', '--quiet', 'VERSION')
        for changes, message in (([], 'lists no changes'),
                                 ([{'file': 'VERSION', 'title': 'X', 'to': '1', 'notes': 'n'}], 'unexpected pin file'),
                                 ([{'file': 'nix/packages/codex/release.json', 'title': 'Codex', 'to': '1',
                                    'notes': ''}], 'incomplete change')):
            self.changes.write_text(json.dumps(changes))
            result = self.branch()
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(message, result.stderr)
        self.assertEqual(self.git('ls-remote', '--heads', 'origin').count('\n'), 1)
        self.assertEqual(self.git('log', '--format=%s', '-1'), 'Release fixture\n')


if __name__ == '__main__':
    unittest.main()
