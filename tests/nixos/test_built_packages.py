"""scripts/built-packages: which store paths are kept between runs, and what the cache leaves to cache.nixos.org.
A recorded `nix path-info` and a fake `nix copy`; no Nix, no network."""
import contextlib
import importlib.machinery
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
loader = importlib.machinery.SourceFileLoader('built_packages', str(ROOT / 'scripts/built-packages'))
built = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
loader.exec_module(built)


def path(letter, name):
    return f'/nix/store/{letter * 32}-{name}'


VOXTYPE, QT = path('a', 'voxtype-1.1.1'), path('b', 'qtbase-6.12.0')
STORE = {VOXTYPE: {'signatures': []},
         path('c', 'voxtype-1.1.1.drv'): {'signatures': []},
         path('d', 'mdview-0.4'): {'signatures': ['cache.nixos.org-1:xyz']},
         path('e', 'google-chrome-143'): {'signatures': []},
         path('f', 'NetworkManager-libreswan-gnome-1.2.24'): {'ultimate': True},
         QT: {'signatures': ['cache.nixos.org-1:abc']}}


class BuiltPackagesTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix='cybexos-built-')
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name) / 'built-packages'

    def nix(self, command, **_):
        if command[:2] == ['nix', 'path-info']:
            return subprocess.CompletedProcess(command, 0, json.dumps(STORE))
        if command[:2] == ['nix', 'copy']:
            # The whole closure, as Nix does.
            cache = Path(command[command.index('--to') + 1].removeprefix('file://').split('?')[0])
            (cache / 'nar').mkdir(parents=True)
            for name, signature in (('a', ''), ('b', 'Sig: cache.nixos.org-1:abc\n')):
                (cache / f'{name * 32}.narinfo').write_text(f'StorePath: x\nURL: nar/{name}.nar.zst\n{signature}')
                (cache / f'nar/{name}.nar.zst').write_text(name)
            return subprocess.CompletedProcess(command, 0)
        return subprocess.CompletedProcess(command, 0 if subprocess.call(['rm', '-rf', command[-1]]) == 0 else 1)

    def save(self):
        with mock.patch.object(built.subprocess, 'run', side_effect=self.nix), contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(built.save(self.directory), 0)
        return dict(line.split('=', 1) for line in out.getvalue().splitlines())

    def test_only_own_compiled_packages_are_kept(self):
        self.assertEqual(built.chosen(json.dumps(STORE)), [VOXTYPE, path('f', 'NetworkManager-libreswan-gnome-1.2.24')])

    def test_what_nixos_has_is_left_out_and_the_same_set_is_not_saved_again(self):
        first = self.save()
        self.assertEqual(first['changed'], 'true')
        self.assertEqual([p.name for p in self.directory.glob('*.narinfo')], ['a' * 32 + '.narinfo'])
        self.assertEqual([p.name for p in (self.directory / 'nar').iterdir()], ['a.nar.zst'])
        self.assertEqual(self.save(), {**first, 'changed': 'false'})

    def test_only_superseded_caches_are_deleted(self):
        calls = []

        def gh(command, **_):
            calls.append(command)
            return subprocess.CompletedProcess(command, 0, 'built-packages-new\nbuilt-packages-old\n')
        with mock.patch.object(built.subprocess, 'run', side_effect=gh):
            built.prune('built-packages-new')
        self.assertEqual([call[3] for call in calls[1:]], ['built-packages-old'])


if __name__ == '__main__':
    unittest.main()
