"""Two built systems that differ only in an app: compared by what their paths are."""
import json
from pathlib import Path
import tempfile
import unittest

import test_lifecycle  # noqa: F401  (puts the updater on sys.path)
from cybexos import closure

APPS = {'chrome': {'before': '1', 'after': '2', 'names': ('chrome', 'chrome-wrapper')}}


class Store:
    """A small system with everything a pin moves, built twice."""

    def __init__(self, root, letter, version, **changes):
        self.root, self.letter, self.version, self.count = root, letter, version, 0
        self.closure = [f'{closure.STORE}/{"0" * 32}-glibc']
        app = self.add(f'chrome-{version}', {'bin/chrome': f'program {version}', 'share/icons/new' if version == '2' else 'share/icons/old': 'x',
                                             **changes.get('app', {})})
        wrapper = self.add(f'chrome-wrapper-{version}', {'bin/chrome': f'exec {app}/bin/chrome'})
        fish = self.add(f'chrome-{version}_fish-completions', {'chrome.fish': f'# from {app} {version}'})
        completions = self.add('system_fish-completions', {'chrome.fish': (fish + '/chrome.fish',), **changes.get('fish', {})})
        unit = self.add('unit-polkit.service', {'polkit.service': f'Restart={app if changes.get("inner") else wrapper}\n' + changes.get('unit', '')})
        rules = self.add('apparmor-closure-rules-chrome', '\n'.join(sorted([wrapper + ' r,', app + ' r,', self.closure[0] + ' r,'])))
        path = self.add('system-path', {'bin/chrome': (wrapper + '/bin/chrome',), 'bin/ls': (self.closure[0] + '/ls',),
                                        f'share/icons/theme-{version}': (app + '/share/icons/x',),
                                        'share/applications/mimeinfo.cache': f'index {version}', **changes.get('path', {})})
        software = self.add('etc-cybexos-software.json', json.dumps({'schema': 1, 'packages': [
            {'name': 'chrome', 'version': changes.get('listed', version), 'path': wrapper}, {'name': 'git', 'version': '3', 'path': '/x'},
            *changes.get('packages', [])]}))
        etc = self.add('etc', {'systemd/system/polkit.service': (unit + '/polkit.service',), 'cybexos/software.json': (software,),
                               'apparmor': (rules,), 'fish': (completions,), **changes.get('etc', {})})
        self.system = self.add('nixos-system', {'etc': (etc,), 'sw': (path,), 'activate': f'#!/bin/sh\n@self@/etc {etc} {path}\n'})

    def add(self, name, content):
        """One store path; its place in the store says nothing about its content."""
        self.count += 1
        place = closure.STORE + '/' + (self.letter + format(self.count, 'x')).ljust(32, '0') + '-' + name
        real = self.root / place.removeprefix(closure.STORE + '/')
        self.closure.append(place)
        if isinstance(content, str):
            real.write_text(content)
            return place
        for relative, data in content.items():
            target = real / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            if isinstance(data, tuple):
                target.symlink_to(data[0])
            else:
                target.write_text(data.replace('@self@', place))
        return place


class ClosureTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix='cybexos-closure-')
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)

    def compare(self, apps=APPS, output=None, extra=(), **changes):
        for old in self.root.iterdir():
            __import__('shutil').rmtree(old) if old.is_dir() else old.unlink()
        before, after = Store(self.root, 'a', '1'), Store(self.root, 'b', '2', **changes)
        for name, content in extra:
            after.add(name, content)

        def run(*arguments):
            self.assertEqual(arguments[:2], ('nix-store', '-qR'))
            return '\n'.join((before if arguments[2] == before.system else after).closure) if output is None else output

        closure.only_apps(run, before.system, after.system, apps, store=self.root)

    def test_a_new_version_renames_much_of_a_system_and_changes_nothing_else(self):
        self.compare()

    def test_anything_beside_the_app_waits_for_review(self):
        cases = {
            'a changed unit': {'unit': 'ExecStart=/evil\n'},
            "another program's completions": {'fish': {'ls.fish': 'x'}},
            'the app instead of its wrapper': {'inner': True},
            'a new unit': {'etc': {'systemd/user/new.service': 'x'}},
            'another package': {'packages': [{'name': 'other', 'version': '1', 'path': '/y'}]},
            'another version in the list': {'listed': '3'},
            'a new command': {'path': {'bin/other': (closure.STORE + '/' + 'b1'.ljust(32, '0') + '-chrome-2/bin/other',)}},
            'a new polkit action': {'path': {'share/polkit-1/actions/x.policy': (closure.STORE + '/' + 'b1'.ljust(32, '0') + '-chrome-2/x',)}},
            'a changed link': {'path': {'bin/ls': (closure.STORE + '/' + '0' * 32 + '-glibc/other',)}},
        }
        for name, changes in cases.items():
            with self.subTest(name), self.assertRaises(closure.Unlike):
                self.compare(**changes)

    def test_new_dependencies_and_unreadable_lists_wait_too(self):
        with self.assertRaisesRegex(closure.Unlike, 'brings other changed packages'):
            self.compare(extra=[('new-library-5', {'lib/new.so': 'x'})])
        for output in ('', 'error: something', closure.STORE + '/short\n'):
            with self.subTest(output=output), self.assertRaisesRegex(closure.Unlike, 'could not be read'):
                self.compare(output=output)
        with self.assertRaisesRegex(closure.Unlike, 'under its own name'):
            self.compare(apps={'chrome': APPS['chrome'] | {'after': '3'}})
        with self.assertRaises(closure.Unlike):
            self.compare(apps={'chrome': APPS['chrome'] | {'names': ('chrome',)}})


class NixosTests(unittest.TestCase):
    """A new set of NixOS packages, with nothing in it for this computer."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix='cybexos-closure-')
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)

    def build(self, letter, version, revision, **changes):
        side = Store.__new__(Store)
        side.root, side.letter, side.count = self.root, letter, 0
        side.closure = [f'{closure.STORE}/{"0" * 32}-glibc']
        source = side.add('source', {'nixos/version': revision})
        manual = side.add('nixos-manual-html', {'index.html': f'manual of {revision}'})
        release = side.add('nixos-version', f'{version} (Vicuna)')
        registry = side.add('etc-nix-registry.json', json.dumps({'path': source, 'rev': revision, 'lastModified': int('179854210' + revision[-1])}))
        help_ = side.add('nixos-help', {'bin/nixos-help': f'open {manual}/index.html {changes.get("file", "")}'.replace('@source@', source)})
        path = side.add('system-path', {'bin/nixos-help': (help_ + '/bin/nixos-help',), 'bin/ls': (side.closure[0] + '/ls',)})
        unit = side.add('unit-mandb.service', {'mandb.service': f'ExecStart={path}/bin/ls {changes.get("unit", "")}'})
        etc = side.add('etc', {'version': (release,), 'registry': (registry,), 'mandb': (unit,)})
        for name, content in changes.get('extra', ()):
            side.add(name, content)
        system = side.add('nixos-system', {'etc': (etc,), 'sw': (path,), 'activate': f'@self@ {etc} {version}'})
        return side, {'system': system, 'source': source, 'stamps': (version, revision, revision[:7], '179854210' + revision[-1])}

    def compare(self, **changes):
        for old in self.root.iterdir():
            __import__('shutil').rmtree(old) if old.is_dir() else old.unlink()
        old, before = self.build('a', '26.11.1.aaaaaaa', 'a' * 39 + '1')
        new, after = self.build('b', '26.11.2.bbbbbbb', 'b' * 39 + '2', **changes)
        after |= changes.get('known', {})
        closure.only_nixos(lambda *arguments: '\n'.join((old if arguments[2] == before['system'] else new).closure), before, after, store=self.root)

    def test_a_new_version_and_manual_are_no_change(self):
        self.compare()

    def test_everything_else_is(self):
        for name, changes in {
            'a changed service': {'unit': '--other'},
            'a changed program': {'file': 'x'},
            "a file of Nixpkgs' own": {'file': '@source@/nixos/lib/run.sh'},
            'a package nothing names': {'extra': [('new-library-5', {'lib/new.so': 'x'})]},
            'an unknown source': {'known': {'source': closure.STORE + '/' + '1' * 32 + '-source'}},
        }.items():
            with self.subTest(name), self.assertRaises(closure.Unlike):
                self.compare(**changes)

    def test_the_same_system_is_no_change(self):
        closure.only_nixos(None, {'system': '/nix/store/x'}, {'system': '/nix/store/x'})


if __name__ == '__main__':
    unittest.main()
