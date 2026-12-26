"""release/publish against a throwaway Git origin and a recording gh; no network."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))
from cybexos.trust import NOTES_LIMIT  # noqa: E402


class PublishTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-publish-')
        self.addCleanup(directory.cleanup)
        base = Path(directory.name)
        self.origin, self.work, self.log = base / 'origin.git', base / 'work', base / 'gh.log'
        self.git('init', '--quiet', '--bare', '--initial-branch=main', str(self.origin), cwd=base)
        self.git('init', '--quiet', '--initial-branch=main', str(self.work), cwd=base)
        for name, value in (('user.name', 'Release Test'), ('user.email', 'release@example.invalid')):
            self.git('config', name, value)
        (self.work / 'release').mkdir()
        shutil.copy2(ROOT / 'release/publish', self.work / 'release/publish')
        # --stable runs release/promote's compatibility check.
        shutil.copy2(ROOT / 'release/promote', self.work / 'release/promote')
        shutil.copytree(ROOT / 'lifecycle/cybexos', self.work / 'lifecycle/cybexos',
                        ignore=shutil.ignore_patterns('__pycache__'))
        shutil.copy2(ROOT / 'release/compatibility.json', self.work / 'release/compatibility.json')
        # --stable reads the stable release's NixOS branch from its flake.lock.
        shutil.copy2(ROOT / 'flake.lock', self.work / 'flake.lock')
        (self.work / 'release/notes.md').write_text('# Cybex OS 1.0.1\n')
        (self.work / 'VERSION').write_text('1.0.1\n')
        (self.work / 'cybexos.iso').write_bytes(b'iso')
        self.git('add', '.')
        self.git('commit', '--quiet', '-m', 'Release fixture')
        self.git('remote', 'add', 'origin', str(self.origin))
        self.git('push', '--quiet', 'origin', 'main')
        tools = base / 'bin'; tools.mkdir()
        # Answers whether the full check passed (GH_PASSED, default yes),
        # serves the release listing (GH_LISTING) and the draft flags of the
        # release's tag (GH_DRAFTS), and logs everything else.
        (tools / 'gh').write_text(
            '#!/bin/sh\nif [ "$1 $2" = "run list" ]; then printf "%s\\n" "$*" >> "$GH_RUNS";'
            ' echo "${GH_PASSED-1}"; exit; fi\n'
            'if [ "$1" = api ]; then printf "%s\\n" "$*" >> "$GH_API"; case "$*" in'
            ' *--jq*) printf "%s" "${GH_DRAFTS-}" ;; *) printf "%s\\n" "${GH_LISTING-[]}" ;; esac; exit; fi\n'
            'printf "%s\\n" "$*" >> "$GH_LOG"\n')
        (tools / 'gh').chmod(0o755)
        self.runs, self.api = base / 'runs.log', base / 'api.log'
        self.environment = os.environ | {'PATH': f'{tools}:{os.environ["PATH"]}', 'GH_LOG': str(self.log),
                                         'GH_RUNS': str(self.runs), 'GH_API': str(self.api),
                                         'CYBEXOS_RELEASE_REPO': 'CybexBV/CybexOS', 'PYTHONDONTWRITEBYTECODE': '1',
                                         'CYBEXOS_SKIP_R2': '1'}

    def git(self, *arguments, cwd=None):
        return subprocess.run(['git', *arguments], cwd=cwd or self.work, check=True, capture_output=True, text=True).stdout

    def publish(self, *arguments):
        return subprocess.run([str(self.work / 'release/publish'), *arguments], cwd=self.work,
                              env=self.environment, capture_output=True, text=True)

    def assert_refused(self, pattern, *arguments):
        result = self.publish(*arguments)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(pattern, result.stderr)
        self.assertFalse(self.log.exists(), 'gh ran for a refused release')
        self.assertEqual(self.git('ls-remote', '--tags', 'origin'), '')

    def test_a_release_goes_to_beta_first(self):
        result = self.publish('1.0.1', 'cybexos.iso')
        self.assertEqual(result.returncode, 0, result.stderr)
        revision = self.git('rev-parse', 'HEAD').strip()
        self.assertEqual(self.git('rev-parse', 'v1.0.1^{commit}').strip(), revision)
        self.assertEqual(self.git('cat-file', '-t', 'v1.0.1').strip(), 'tag')
        self.assertIn('refs/tags/v1.0.1', self.git('ls-remote', '--tags', 'origin'))
        self.assertEqual(self.log.read_text().splitlines(), [
            'release create v1.0.1 --repo CybexBV/CybexOS --verify-tag --title Cybex OS 1.0.1 '
            '--notes-file release/notes.md --prerelease --latest=false cybexos.iso'])
        self.assertIn('for beta', result.stdout)
        self.assertIn('release/promote 1.0.1', result.stdout)

    def test_only_a_commit_that_passed_the_full_check_is_published(self):
        revision = self.git('rev-parse', 'HEAD').strip()
        self.environment['GH_PASSED'] = '0'
        self.assert_refused('the full check has not passed for ' + revision, '1.0.1')
        self.assertIn(f'run list --repo CybexBV/CybexOS --workflow nixos.yml --commit {revision} '
                      '--status success --limit 100 --json event,displayTitle --jq [.[] | select((.event == '
                      '"workflow_dispatch" or .event == "push") and .displayTitle == "NixOS qualification")] | length',
                      self.runs.read_text())
        self.assertNotIn('--workflow arch.yml', self.runs.read_text())
        self.environment['GH_PASSED'] = ''
        self.assert_refused('the full check has not passed', '1.0.1', '--dry-run')

    def test_stable_release_is_tagged_pushed_and_marked_latest(self):
        result = self.publish('1.0.1', '--stable', 'cybexos.iso')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.log.read_text().splitlines(), [
            'release create v1.0.1 --repo CybexBV/CybexOS --verify-tag --title Cybex OS 1.0.1 '
            '--notes-file release/notes.md --prerelease=false --latest cybexos.iso'])
        self.assertIn('for stable and beta', result.stdout)
        self.assertNotIn('release/promote', result.stdout)

    def test_prerelease_reaches_beta_only(self):
        (self.work / 'VERSION').write_text('1.0.2-beta.1\n')
        self.git('commit', '--quiet', '-am', 'Beta')
        self.git('push', '--quiet', 'origin', 'main')
        self.assert_refused('can only reach the beta channel', '1.0.2-beta.1', '--stable')
        result = self.publish('1.0.2-beta.1')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('--prerelease --latest=false', self.log.read_text())
        self.assertNotIn('release/promote', result.stdout)

    def test_dry_run_changes_nothing(self):
        result = self.publish('1.0.1', '--dry-run')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('Would publish v1.0.1', result.stdout)
        self.assertIn('for beta (--prerelease --latest=false)', result.stdout)
        result = self.publish('1.0.1', '--dry-run', '--stable')
        self.assertIn('for stable and beta (--prerelease=false --latest)', result.stdout)
        self.assertEqual(self.git('tag'), '')
        self.assertFalse(self.log.exists())

    def test_inconsistent_or_unpublished_sources_are_refused(self):
        self.assert_refused('not a semantic release version', '1.0')
        self.assert_refused('VERSION is 1.0.1, not 1.0.2', '1.0.2')
        self.assert_refused('asset missing.iso does not exist', '1.0.1', 'missing.iso')
        self.assert_refused('unknown option --beta', '1.0.1', '--beta')
        (self.work / 'untracked').write_text('local change')
        self.assert_refused('commit or stash local changes', '1.0.1')
        (self.work / 'untracked').unlink()
        (self.work / 'release/notes.md').write_text('# Cybex OS 1.0.1\n\nMore.\n')
        self.git('commit', '--quiet', '-am', 'Local only')
        self.assert_refused('main must equal origin/main', '1.0.1')
        self.git('reset', '--quiet', '--hard', 'origin/main')
        self.git('checkout', '--quiet', '-b', 'feature')
        self.assert_refused('publish from release-1.0.1 or main', '1.0.1')
        # A release branch must be pushed as it is: the full check ran on origin's.
        self.git('checkout', '--quiet', '-b', 'release-1.0.1')
        self.assert_refused('cannot fetch release-1.0.1 from origin', '1.0.1')
        self.git('push', '--quiet', 'origin', 'release-1.0.1')
        (self.work / 'release/notes.md').write_text('# Cybex OS 1.0.1\n\nUnpushed.\n')
        self.git('commit', '--quiet', '-am', 'Unpushed')
        self.assert_refused('release-1.0.1 must equal origin/release-1.0.1', '1.0.1')
        self.git('checkout', '--quiet', 'main')
        (self.work / 'release/compatibility.json').write_text(json.dumps({'schema': 2}))
        self.git('commit', '--quiet', '-am', 'Broken declaration')
        self.git('push', '--quiet', 'origin', 'main')
        self.assert_refused('compatibility.json is missing or invalid', '1.0.1')

    def test_release_branch_publishes_while_main_moves_on(self):
        # The full check ran on release-1.0.1; work that lands on main meanwhile
        # waits for the next release instead of forcing another check.
        self.git('checkout', '--quiet', '-b', 'release-1.0.1')
        (self.work / 'release/notes.md').write_text('# Cybex OS 1.0.1\n\nChecked.\n')
        self.git('commit', '--quiet', '-am', 'Prepare Cybex OS 1.0.1 release')
        self.git('push', '--quiet', 'origin', 'release-1.0.1')
        checked = self.git('rev-parse', 'HEAD').strip()
        self.git('checkout', '--quiet', 'main')
        (self.work / 'later.txt').write_text('landed during the check')
        self.git('add', 'later.txt')
        self.git('commit', '--quiet', '-m', 'Later work on main')
        self.git('push', '--quiet', 'origin', 'main')
        self.git('checkout', '--quiet', 'release-1.0.1')
        result = self.publish('1.0.1')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.git('ls-remote', 'origin', 'refs/tags/v1.0.1^{}').split()[0], checked)
        self.assertIn(f'--commit {checked} ', self.runs.read_text())
        self.assertIn('git merge --no-ff release-1.0.1', result.stdout)

    def test_a_published_version_is_never_reused(self):
        # A tag on another commit is another release, local or on origin.
        self.git('tag', 'v1.0.1', 'HEAD')
        (self.work / 'release/notes.md').write_text('# Cybex OS 1.0.1\n\nMore.\n')
        self.git('commit', '--quiet', '-am', 'Later')
        self.git('push', '--quiet', 'origin', 'main')
        result = self.publish('1.0.1')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('v1.0.1 already exists at', result.stderr)
        self.git('push', '--quiet', 'origin', 'v1.0.1')
        self.git('tag', '--delete', 'v1.0.1')
        result = self.publish('1.0.1')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('v1.0.1 already exists at', result.stderr)
        self.assertIn('a published version is never reused', result.stderr)
        self.assertFalse(self.log.exists())
        self.git('push', '--quiet', '--force', 'origin', 'HEAD:refs/tags/v1.0.1')
        self.environment['GH_DRAFTS'] = 'true\ntrue\n'
        result = self.publish('1.0.1')
        self.assertIn('2 draft releases for v1.0.1', result.stderr)
        self.assertFalse(self.log.exists())

    def test_a_publish_that_failed_after_its_tag_resumes(self):
        revision = self.git('rev-parse', 'HEAD').strip()
        # The push failed: the local tag is pushed and the release created.
        self.git('tag', '--annotate', 'v1.0.1', '--message', 'Cybex OS 1.0.1')
        result = self.publish('1.0.1')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.git('ls-remote', 'origin', 'refs/tags/v1.0.1^{}').split()[0], revision)
        self.assertNotIn('--jq', self.api.read_text(), 'a new tag has no draft release to look for')
        self.log.unlink()
        # gh failed before creating the release: it is created at the same tag.
        self.git('tag', '--delete', 'v1.0.1')
        result = self.publish('1.0.1', '--dry-run', 'cybexos.iso')
        self.assertIn('Would finish publishing v1.0.1 at ' + revision, result.stdout)
        self.assertFalse(self.log.exists())
        result = self.publish('1.0.1', 'cybexos.iso')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('Resuming: v1.0.1 already names ' + revision, result.stdout)
        self.assertIn('api --paginate repos/CybexBV/CybexOS/releases?per_page=100 --jq', self.api.read_text())
        self.assertEqual(self.log.read_text().splitlines(), [
            'release create v1.0.1 --repo CybexBV/CybexOS --verify-tag --title Cybex OS 1.0.1 '
            '--notes-file release/notes.md --prerelease --latest=false cybexos.iso'])
        self.log.unlink()
        # An upload failed and gh left a draft: its assets and release are completed.
        self.environment['GH_DRAFTS'] = 'true\n'
        result = self.publish('1.0.1', 'cybexos.iso')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.log.read_text().splitlines(), [
            'release upload v1.0.1 --repo CybexBV/CybexOS --clobber cybexos.iso',
            'release edit v1.0.1 --repo CybexBV/CybexOS --draft=false --title Cybex OS 1.0.1 '
            '--notes-file release/notes.md --prerelease --latest=false'])
        self.assertEqual(self.git('tag', '--list', 'v1.0.1').strip(), '', 'no new local tag is made')

    def test_after_1_0_32_the_full_check_must_run_the_upgrade(self):
        (self.work / 'VERSION').write_text('1.0.33\n')
        (self.work / 'release/notes.md').write_text('# Cybex OS 1.0.33\n')
        self.git('commit', '--quiet', '-am', 'Cybex OS 1.0.33')
        self.git('push', '--quiet', 'origin', 'main')
        self.assert_refused('does not run the upgrade; a release after 1.0.32 needs it', '1.0.33', '--dry-run')
        workflow = self.work / '.github/workflows/nixos.yml'
        workflow.parent.mkdir(parents=True)
        # The image job's script runs it (since 1.0.38) ...
        workflow.write_text('jobs:\n  image:\n    steps:\n      - run: scripts/full-check-image\n')
        image = self.work / 'scripts/full-check-image'
        image.parent.mkdir(exist_ok=True)
        image.write_text('nix build .#iso\n')
        self.git('add', '.')
        self.git('commit', '--quiet', '-m', 'An image job without the upgrade')
        self.git('push', '--quiet', 'origin', 'main')
        self.assert_refused('does not run the upgrade', '1.0.33', '--dry-run')
        image.write_text('nix build .#iso\nscripts/qualify-upgrade run "$previous" --from "$from"\n')
        self.git('commit', '--quiet', '-am', 'The upgrade in the image job')
        self.git('push', '--quiet', 'origin', 'main')
        result = self.publish('1.0.33', '--dry-run')
        self.assertEqual(result.returncode, 0, result.stderr)
        # ... or, until 1.0.37, a job of its own in the workflow.
        image.unlink()
        workflow.write_text('jobs:\n  upgrade:\n    steps:\n      - run: scripts/qualify-upgrade run iso\n')
        self.git('commit', '--quiet', '-am', 'The upgrade job')
        self.git('push', '--quiet', 'origin', 'main')
        result = self.publish('1.0.33', '--dry-run')
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_a_release_must_be_newer_than_every_published_one(self):
        self.environment['GH_LISTING'] = json.dumps([{'tag_name': 'v1.0.2', 'prerelease': True, 'draft': False}])
        for arguments in (('1.0.1',), ('1.0.1', '--stable')):
            result = self.publish(*arguments)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('it is not newer than v1.0.2', result.stderr)
        self.assertFalse(self.log.exists())
        self.assertNotIn('v1.0.1', self.git('ls-remote', '--tags', 'origin'))

    def test_no_release_drops_a_nixos_branch_the_newest_one_lists(self):
        # 1.0.0 (a beta) lists unstable and 26.11; 1.0.1 lists 26.11 only.
        compatibility = json.loads((self.work / 'release/compatibility.json').read_text())
        (self.work / 'release/compatibility.json').write_text(json.dumps(compatibility | {'nixos': ['unstable', '26.11']}))
        self.git('commit', '--quiet', '-am', 'Both branches')
        self.git('tag', '--annotate', 'v1.0.0', '--message', 'Cybex OS 1.0.0')
        self.git('push', '--quiet', 'origin', 'v1.0.0')
        self.git('tag', '--delete', 'v1.0.0')
        (self.work / 'release/compatibility.json').write_text(json.dumps(compatibility | {'nixos': ['26.11']}))
        self.git('commit', '--quiet', '-am', 'Drop unstable')
        self.git('push', '--quiet', 'origin', 'main')
        self.environment['GH_LISTING'] = json.dumps([{'tag_name': 'v1.0.0', 'prerelease': True, 'draft': False}])
        result = self.publish('1.0.1')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('it drops NixOS unstable, which v1.0.0 supports', result.stderr)
        self.assertFalse(self.log.exists())
        self.assertNotIn('v1.0.1', self.git('ls-remote', '--tags', 'origin'))

    def test_stable_needs_what_promotion_to_stable_needs(self):
        # 1.0.0 is stable; 1.0.1 changes the configuration API it installed.
        self.git('tag', '--annotate', 'v1.0.0', '--message', 'Cybex OS 1.0.0')
        self.git('push', '--quiet', 'origin', 'v1.0.0')
        self.git('tag', '--delete', 'v1.0.0')
        compatibility = json.loads((self.work / 'release/compatibility.json').read_text())
        (self.work / 'release/compatibility.json').write_text(json.dumps(compatibility | {'configurationApi': 2}))
        self.git('commit', '--quiet', '-am', 'New configuration API')
        self.git('push', '--quiet', 'origin', 'main')
        self.environment['GH_LISTING'] = json.dumps([{'tag_name': 'v1.0.0', 'prerelease': False, 'draft': False}])
        result = self.publish('1.0.1', '--stable')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('stable machines on v1.0.0 cannot install it: its configurationApi 2 differs', result.stderr)
        self.assertFalse(self.log.exists())
        self.assertNotIn('v1.0.1', self.git('ls-remote', '--tags', 'origin'))
        # Beta machines on 1.0.0 run the same updater, which refuses it too.
        result = self.publish('1.0.1')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('machines on v1.0.0 cannot install it: its configurationApi 2 differs', result.stderr)
        self.assertFalse(self.log.exists())

    def test_beta_machines_must_be_able_to_install_it(self):
        # 1.0.0 is a beta whose updater provides API 1; 1.0.1 requires API 2.
        self.git('tag', '--annotate', 'v1.0.0', '--message', 'Cybex OS 1.0.0')
        self.git('push', '--quiet', 'origin', 'v1.0.0')
        self.git('tag', '--delete', 'v1.0.0')
        compatibility = json.loads((self.work / 'release/compatibility.json').read_text())
        self.environment['GH_LISTING'] = json.dumps([{'tag_name': 'v1.0.0', 'prerelease': True, 'draft': False}])
        for change, message in (({'minUpdater': 2}, 'it requires updater API 2, but v1.0.0 provides 1'),
                                ({'architectures': ['aarch64-linux']}, 'it drops architectures x86_64-linux')):
            with self.subTest(change=change):
                (self.work / 'release/compatibility.json').write_text(json.dumps(compatibility | change))
                self.git('commit', '--quiet', '-am', 'Incompatible')
                self.git('push', '--quiet', 'origin', 'main')
                result = self.publish('1.0.1')
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('machines on v1.0.0 cannot install it: ' + message, result.stderr)
                self.assertFalse(self.log.exists())
                self.assertNotIn('v1.0.1', self.git('ls-remote', '--tags', 'origin'))
        # The same declarations as 1.0.0: beta machines install it.
        (self.work / 'release/compatibility.json').write_text(json.dumps(compatibility))
        self.git('commit', '--quiet', '-am', 'Compatible')
        self.git('push', '--quiet', 'origin', 'main')
        result = self.publish('1.0.1')
        self.assertEqual(result.returncode, 0, result.stderr)

    def fake_sync(self):
        sync_log = self.work.parent / 'sync-r2.log'
        sync = self.work / 'release/sync-r2'
        sync.write_text(f'#!/bin/sh\necho "$*" >> "{sync_log}"\nexit "${{SYNC_STATUS:-0}}"\n')
        sync.chmod(0o755)
        self.git('add', 'release/sync-r2')
        self.git('commit', '--quiet', '-m', 'Add fake sync-r2')
        self.git('push', '--quiet', 'origin', 'main')
        del self.environment['CYBEXOS_SKIP_R2']
        return sync_log

    def test_publish_runs_sync_r2_unless_skipped(self):
        sync_log = self.fake_sync()
        result = self.publish('1.0.1')
        self.assertEqual(result.returncode, 0, result.stderr)
        # It names the release, so sync-r2 waits until GitHub's listing has it.
        self.assertEqual(sync_log.read_text().splitlines(), ['--expect beta=1.0.1'])

    def test_a_release_published_before_its_channels_were_synced_is_finished(self):
        sync_log = self.fake_sync()
        self.environment['SYNC_STATUS'] = '1'
        result = self.publish('1.0.1')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('download.cybex.net does not list it', result.stderr)
        self.assertIn('Run this command again from the same commit', result.stderr)
        self.log.unlink()
        # Running it again neither refuses the published version nor creates
        # another release: it only brings the channels up to date.
        self.environment['SYNC_STATUS'] = '0'
        self.environment['GH_DRAFTS'] = 'false\n'
        # It is published, so it is no longer newer than GitHub's newest.
        self.environment['GH_LISTING'] = json.dumps([{'tag_name': 'v1.0.1', 'draft': False, 'prerelease': True}])
        result = self.publish('1.0.1', '--dry-run')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('Would finish publishing v1.0.1', result.stdout)
        result = self.publish('1.0.1')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('v1.0.1 is already published at', result.stdout)
        self.assertFalse(self.log.exists(), 'gh changed the published release')
        self.assertEqual(sync_log.read_text().splitlines(), ['--expect beta=1.0.1'] * 2)


# A recording gh that serves the release listing as installed machines read it
# and applies `release edit` to it, as GitHub does.
FAKE_GH = r"""#!/usr/bin/env python3
import json, os, sys
state = os.environ['GH_STATE']
listing = json.load(open(state))
arguments = sys.argv[1:]
with open(os.environ['GH_LOG'], 'a') as log:
    log.write(' '.join(arguments) + '\n')
if arguments[0] == 'api':
    # GitHub's pages; gh prints them all with --paginate, one array each.
    size = int(os.environ.get('GH_PAGE_SIZE', '100'))
    pages = [listing[start:start + size] for start in range(0, len(listing), size)] or [[]] \
        if isinstance(listing, list) else [listing]
    for page in pages if '--paginate' in arguments else pages[:1]:
        print(json.dumps(page))
elif arguments[:2] == ['run', 'list']:
    print(os.environ.get('GH_PASSED', '1'))
elif arguments[:2] == ['release', 'edit']:
    item = next(item for item in listing if item['tag_name'] == arguments[2])
    if os.environ.get('GH_IGNORE_EDIT'):
        sys.exit(0)
    if '--prerelease=false' in arguments:
        item['prerelease'] = False
    item['body'] = open(arguments[arguments.index('--notes-file') + 1]).read()
    json.dump(listing, open(state, 'w'))
else:
    sys.exit('unexpected gh ' + ' '.join(arguments))
"""


class PromoteTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-promote-')
        self.addCleanup(directory.cleanup)
        base = Path(directory.name)
        self.origin, self.work = base / 'origin.git', base / 'work'
        self.log, self.state = base / 'gh.log', base / 'releases.json'
        subprocess.run(['git', 'init', '--quiet', '--bare', '--initial-branch=main', str(self.origin)], check=True)
        subprocess.run(['git', 'init', '--quiet', '--initial-branch=main', str(self.work)], check=True)
        for name, value in (('user.name', 'Release Test'), ('user.email', 'release@example.invalid')):
            self.git('config', name, value)
        (self.work / 'release').mkdir()
        shutil.copy2(ROOT / 'release/promote', self.work / 'release/promote')
        shutil.copytree(ROOT / 'lifecycle/cybexos', self.work / 'lifecycle/cybexos',
                        ignore=shutil.ignore_patterns('__pycache__'))
        shutil.copy2(ROOT / 'flake.lock', self.work / 'flake.lock')
        self.git('remote', 'add', 'origin', str(self.origin))
        self.listing = []
        tools = base / 'bin'; tools.mkdir()
        # A Nix build sandbox has no /usr/bin/env.
        (tools / 'gh').write_text(FAKE_GH.replace('#!/usr/bin/env python3', f'#!{sys.executable}', 1))
        (tools / 'gh').chmod(0o755)
        self.environment = {key: value for key, value in os.environ.items() if key not in ('VISUAL', 'EDITOR')}
        self.environment |= {'PATH': f'{tools}:{os.environ["PATH"]}', 'GH_LOG': str(self.log),
                             'GH_STATE': str(self.state), 'CYBEXOS_RELEASE_REPO': 'CybexBV/CybexOS',
                             'PYTHONDONTWRITEBYTECODE': '1', 'CYBEXOS_SKIP_R2': '1'}
        # 1.0.1 is stable, on NixOS unstable; 1.0.2 and 1.0.3 have been on
        # beta for over a week.
        self.release('1.0.1', prerelease=False, hours=400, branch='nixos-unstable')
        self.release('1.0.2', hours=200)
        self.release('1.0.3', hours=199)

    def git(self, *arguments):
        return subprocess.run(['git', *arguments], cwd=self.work, check=True, capture_output=True, text=True).stdout

    def release(self, version, prerelease=True, hours=200, compatibility=None, draft=False, branch=None):
        import datetime
        (self.work / 'VERSION').write_text(version + '\n')
        if branch is not None:
            # The release's own flake.lock names the NixOS branch it follows.
            lock = json.loads((self.work / 'flake.lock').read_text())
            lock['nodes'][lock['nodes'][lock['root']]['inputs']['nixpkgs']]['original']['ref'] = branch
            (self.work / 'flake.lock').write_text(json.dumps(lock))
        declared = json.loads((ROOT / 'release/compatibility.json').read_text()) | (compatibility or {})
        (self.work / 'release/compatibility.json').write_text(json.dumps(declared))
        self.git('add', '.')
        self.git('commit', '--quiet', '-m', f'Cybex OS {version}')
        self.git('tag', '--annotate', 'v' + version, '--message', f'Cybex OS {version}')
        self.git('push', '--quiet', 'origin', 'main', 'v' + version)
        # The local tag is fetched from origin, as on a fresh checkout.
        self.git('tag', '--delete', 'v' + version)
        published = datetime.datetime.now(datetime.UTC) - datetime.timedelta(hours=hours)
        if self.state.exists():
            # Promotions edit the published listing.
            self.listing = json.loads(self.state.read_text())
        self.listing.insert(0, {'tag_name': 'v' + version, 'prerelease': prerelease, 'draft': draft,
                                'published_at': published.strftime('%Y-%m-%dT%H:%M:%SZ'),
                                'body': f'# Cybex OS {version}\n\n- Change in {version}.\n'})
        self.state.write_text(json.dumps(self.listing))

    def promote(self, *arguments, **environment):
        return subprocess.run([str(self.work / 'release/promote'), *arguments], cwd=self.work,
                              env=self.environment | environment, capture_output=True, text=True,
                              stdin=subprocess.DEVNULL)

    def published(self, version):
        return next(item for item in json.loads(self.state.read_text()) if item['tag_name'] == 'v' + version)

    def edits(self):
        return [line for line in self.log.read_text().splitlines() if line.startswith('release edit')] \
            if self.log.exists() else []

    def assert_refused(self, pattern, *arguments):
        before, listing = self.edits(), self.state.read_text()
        result = self.promote(*arguments)
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn(pattern, result.stderr)
        self.assertEqual(self.edits(), before, 'a refused promotion changed a release')
        self.assertEqual(self.state.read_text(), listing)

    def test_promotion_moves_the_same_release_to_stable_with_combined_notes(self):
        revision = self.git('rev-parse', 'HEAD').strip()
        result = self.promote('1.0.3', '--yes')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(self.edits()), 1)
        self.assertTrue(self.edits()[0].startswith(
            'release edit v1.0.3 --repo CybexBV/CybexOS --prerelease=false --latest --notes-file '))
        promoted = self.published('1.0.3')
        self.assertFalse(promoted['prerelease'])
        # Nothing about the release's source changes: same tag, same commit.
        self.assertEqual(self.git('rev-parse', 'v1.0.3^{commit}').strip(), revision)
        self.assertEqual(promoted['body'], '# Cybex OS 1.0.3\n\n'
                         'This stable release also includes 1.0.2, published on the beta channel since Cybex OS 1.0.1.\n\n'
                         '- Change in 1.0.3.\n\n## From Cybex OS 1.0.2\n\n- Change in 1.0.2.\n')
        # The skipped beta release stays beta-only.
        self.assertTrue(self.published('1.0.2')['prerelease'])
        self.assertIn('including 1.0.2', result.stdout)
        self.assert_refused('already on the stable channel', '1.0.3', '--yes')
        self.assert_refused('not newer than the current stable release v1.0.3', '1.0.2', '--yes')

    def test_combined_notes_leave_out_the_oldest_sections_past_the_limit(self):
        listing = json.loads(self.state.read_text())
        for item in listing:
            if item['tag_name'] == 'v1.0.2':
                item['body'] = '# Cybex OS 1.0.2\n\n' + 'x' * (NOTES_LIMIT // 2) + '\n'
        self.state.write_text(json.dumps(listing))
        self.release('1.0.4', hours=198)
        listing = json.loads(self.state.read_text())
        listing[0]['body'] = '# Cybex OS 1.0.4\n\n' + 'y' * (NOTES_LIMIT // 2) + '\n'
        self.state.write_text(json.dumps(listing))
        result = self.promote('1.0.4', '--yes')
        self.assertEqual(result.returncode, 0, result.stderr)
        body = self.published('1.0.4')['body']
        self.assertLessEqual(len(body), NOTES_LIMIT + 1)
        self.assertIn('This stable release also includes 1.0.2, 1.0.3,', body)
        self.assertIn('## From Cybex OS 1.0.3\n\n- Change in 1.0.3.', body)
        self.assertNotIn('## From Cybex OS 1.0.2', body)

    def test_the_whole_listing_is_read_beyond_its_first_page(self):
        # With one release per page, the current stable 1.0.1 is on page 3.
        self.environment['GH_PAGE_SIZE'] = '1'
        result = self.promote('1.0.3', '--yes')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('Stable machines on v1.0.1 receive it, including 1.0.2.', result.stdout)
        self.assertIn('since Cybex OS 1.0.1', self.published('1.0.3')['body'])
        self.assertTrue(all('--paginate' in line for line in self.log.read_text().splitlines() if line.startswith('api')))
        self.environment['GH_PAGE_SIZE'] = '100'
        self.state.write_text('{"message": "Not Found"}')
        self.assert_refused('invalid release listing', '1.0.3', '--yes')

    def test_soak_time_on_beta(self):
        self.release('1.0.4', hours=2)
        self.assert_refused('on beta for 2.0 hours, less than 168', '1.0.4', '--yes')
        self.assert_refused('less than 3', '1.0.4', '--yes', '--soak', '3')
        result = self.promote('1.0.4', '--yes', '--soak', '1')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.release('1.0.5', hours=0)
        result = self.promote('1.0.5', '--yes', '--now')
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_only_a_release_that_passed_the_full_check_reaches_stable(self):
        revision = self.git('rev-parse', 'HEAD').strip()  # 1.0.3's commit
        before, listing = self.edits(), self.state.read_text()
        result = self.promote('1.0.3', '--yes', '--now', GH_PASSED='0')
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn(f'the full check (nixos.yml) has not passed for v1.0.3 ({revision[:12]})', result.stderr)
        self.assertEqual(self.edits(), before)
        self.assertEqual(self.state.read_text(), listing)
        self.assertIn(f'run list --repo CybexBV/CybexOS --workflow nixos.yml --commit {revision} ',
                      self.log.read_text())

    def test_dry_run_and_confirmation(self):
        result = self.promote('1.0.3', '--dry-run')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('## From Cybex OS 1.0.2', result.stdout)
        self.assertIn('Dry run: nothing was changed.', result.stdout)
        self.assertEqual(self.edits(), [])
        self.assert_refused('confirm with --yes', '1.0.3')

    def test_only_published_final_versions_reach_stable(self):
        self.assert_refused('not a semantic release version', '1.0')
        self.assert_refused('prerelease version', '1.0.4-beta.1')
        self.assert_refused('not a published release', '1.0.9')
        self.release('1.0.4', draft=True)
        self.assert_refused('not a published release', '1.0.4')
        self.assert_refused('v1.0.1 is already on the stable channel', '1.0.1')

    def test_every_stable_machine_must_be_able_to_install_it(self):
        self.release('1.0.4', compatibility={'minUpdater': 2})
        self.assert_refused('requires updater API 2, but v1.0.1 provides 1', '1.0.4', '--yes')
        self.release('1.0.5', compatibility={'nixos': ['26.11']})
        self.assert_refused('does not support NixOS unstable', '1.0.5', '--yes')
        self.release('1.0.6', compatibility={'configurationApi': 2})
        self.assert_refused('configurationApi 2 differs from 1', '1.0.6', '--yes')

    def test_the_stable_release_s_own_lock_names_the_branch_its_machines_run(self):
        # 1.0.4 moves to NixOS 26.11 and still supports unstable machines.
        self.release('1.0.4', compatibility={'nixos': ['unstable', '26.11']}, branch='nixos-26.11')
        result = self.promote('1.0.4', '--yes')
        self.assertEqual(result.returncode, 0, result.stderr)
        # Now stable follows 26.11: a release without it can't reach stable,
        # whatever the updater source of either release declares.
        self.release('1.0.5', compatibility={'nixos': ['unstable']}, branch='nixos-unstable')
        self.assert_refused('does not support NixOS 26.11, which machines on v1.0.4 run', '1.0.5', '--yes')
        self.release('1.0.6', compatibility={'nixos': ['unstable', '26.11']}, branch='nixos-26.11')
        result = self.promote('1.0.6', '--yes')
        self.assertEqual(result.returncode, 0, result.stderr)
        # Machines that installed 1.0.4 or 1.0.6 alone may still run unstable:
        # a release can't reach stable while it drops a branch stable accepts.
        self.release('1.0.7', compatibility={'nixos': ['26.11']}, branch='nixos-26.11')
        self.assert_refused('it drops NixOS unstable, which v1.0.6 supports', '1.0.7', '--yes')

    def test_a_stable_release_without_a_supported_nixos_branch_is_refused(self):
        self.release('1.0.4', prerelease=False, hours=300, branch='nixos-26.05')
        self.release('1.0.5', branch='nixos-unstable')
        self.assert_refused('v1.0.4 has no valid Nixpkgs branch in its flake.lock', '1.0.5', '--yes')

    def test_after_1_0_32_its_full_check_must_run_the_upgrade(self):
        self.release('1.0.33', hours=200)
        self.assert_refused('the full check of v1.0.33 does not run the upgrade', '1.0.33', '--yes')
        workflow = self.work / '.github/workflows/nixos.yml'
        workflow.parent.mkdir(parents=True)
        # Until 1.0.37 in a job of its own.
        workflow.write_text('jobs:\n  upgrade:\n    steps:\n      - run: scripts/qualify-upgrade run iso\n')
        self.release('1.0.34', hours=199)
        result = self.promote('1.0.34', '--yes')
        self.assertEqual(result.returncode, 0, result.stderr)
        # Since then in the image job's script.
        workflow.write_text('jobs:\n  image:\n    steps:\n      - run: scripts/full-check-image\n')
        image = self.work / 'scripts/full-check-image'
        image.parent.mkdir(exist_ok=True)
        image.write_text('nix build .#iso\n')
        self.release('1.0.35', hours=198)
        self.assert_refused('the full check of v1.0.35 does not run the upgrade', '1.0.35', '--yes')
        image.write_text('nix build .#iso\nscripts/qualify-upgrade run "$previous" --from "$from"\n')
        self.release('1.0.36', hours=197)
        result = self.promote('1.0.36', '--yes')
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_github_must_confirm_the_promotion(self):
        result = self.promote('1.0.3', '--yes', GH_IGNORE_EDIT='1')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('still lists v1.0.3 as a prerelease', result.stderr)


class FullCheckRunTests(unittest.TestCase):
    """Which nixos.yml runs count for a commit, with the filter the scripts give gh."""

    @unittest.skipUnless(shutil.which('jq'), 'jq is not installed')
    def test_dispatched_and_push_runs_count_and_pull_requests_do_not(self):
        title = 'NixOS qualification'
        # A dispatch whose upgrade started from another release doesn't count.
        runs = [{'event': 'pull_request', 'displayTitle': title}, {'event': 'schedule', 'displayTitle': title},
                {'event': 'workflow_dispatch', 'displayTitle': title + ' (upgrade from v1.0.25)'}]
        for name in ('release/publish', 'release/promote'):
            source = (ROOT / name).read_text()
            start = source.index('[.[] | select(')
            query = source[start:source.index('length', start) + len('length')]
            def count(listing):
                return subprocess.run(['jq', query], input=json.dumps(listing), capture_output=True,
                                      text=True, check=True).stdout.strip()
            with self.subTest(name):
                self.assertEqual(count(runs), '0')
                self.assertEqual(count(runs + [{'event': 'workflow_dispatch', 'displayTitle': title}]), '1')
                self.assertEqual(count(runs + [{'event': 'push', 'displayTitle': title},
                                               {'event': 'workflow_dispatch', 'displayTitle': title}]), '2')


if __name__ == '__main__':
    unittest.main()
