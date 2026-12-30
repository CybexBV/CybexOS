"""Prebuilt-only staging: dry-run parsing, build classification, engine guard.

Fixture tests at the command boundary; real cache behaviour is covered by
scripts/check-prebuilt and installation qualification.
"""
import json
from pathlib import Path
import shutil
import tempfile
import unittest
import unittest.mock
from unittest.mock import patch

import test_lifecycle as lifecycle
from cybexos import cli, prebuilt
from cybexos.common import CommandFailure, Failure, atomic, read
from cybexos.engine import NotBuilt, NotPrebuilt
from cybexos.staging import PersonalBuild


def store(letter, name):
    return '/nix/store/' + letter * 32 + '-' + name


ROOT = store('r', 'nixos-system-cybexos.drv')
CONFIG = store('c', 'etc.drv')
HELLO = store('h', 'hello-2.12.drv')
VENDOR = store('v', 'spotify-1.2.drv')
SOURCE = store('s', 'spotify.deb.drv')
TOOL = store('t', 'patchelf-wrapper.drv')
KERNEL = store('k', 'linux-7.3.drv')
IMAGE = store('i', 'linux-image-7.3.drv')
WRAPPER = store('l', 'chatgpt-wayland-26.1.drv')
APP = store('a', 'chatgpt-26.1.drv')
CODEX = store('q', 'codex-0.167.0.drv')
VOXTYPE = store('b', 'voxtype-1.1.1.drv')
SYSTEM = store('m', 'nixos-system.drv')
ZLIB = store('n', 'zlib-1.3.drv')
GCC = store('p', 'gcc-15.drv')


def node(*inputs, **env):
    return {'outputs': {'out': {'path': store('o', 'out')}}, 'env': env, 'inputDrvs': {i: {} for i in inputs}}


GRAPH = {
    ROOT: node(CONFIG, VENDOR, preferLocalBuild='1'),
    CONFIG: node(HELLO),                                        # no source: configuration
    HELLO: node(src=store('x', 'hello.tar.gz')),                # a Nixpkgs package from source
    VENDOR: node(SOURCE, TOOL, src=store('y', 'spotify.deb')),  # unfree, expected
    SOURCE: {'outputs': {'out': {'path': store('z', 'deb'), 'hash': 'abc'}}, 'env': {}, 'inputDrvs': {}},
    TOOL: node(src=store('w', 'tool')),                         # needed only by the vendor package
}


def shown(graph):
    def run(*args, **kwargs):
        assert args[:3] == ('nix', 'derivation', 'show'), args
        return json.dumps({path: graph[path] for path in args[3:] if path in graph})
    return run


class Parsing(unittest.TestCase):
    def test_plural_and_singular_dry_run_output(self):
        plan = prebuilt.parse_dry_run(
            'these 2 derivations will be built:\n'
            f'  {HELLO}\n  {VENDOR}\n'
            'these 231 paths will be fetched (233.03 MiB download, 798.93 MiB unpacked):\n'
            f'  {store("a", "gtk4")}\n')
        self.assertEqual(plan['build'], [HELLO, VENDOR])
        self.assertEqual(plan['fetch'], [store('a', 'gtk4')])
        self.assertEqual(plan['downloadBytes'], int(233.03 * 1024 ** 2))
        single = prebuilt.parse_dry_run(f'this derivation will be built:\n  {HELLO}\n'
                                        f'this path will be fetched (1.50 GiB download, 4 GiB unpacked):\n  {store("b", "x")}\n')
        self.assertEqual((single['build'], single['downloadBytes']), ([HELLO], int(1.5 * 1024 ** 3)))
        self.assertEqual(prebuilt.parse_dry_run('warning: Git tree is dirty\n'), {'build': [], 'fetch': [], 'downloadBytes': 0})

    def test_a_plan_in_other_words_is_never_an_empty_plan(self):
        for text in (f'the following 2 derivations will be built:\n  {HELLO}\n',
                     f'2 paths will be substituted:\n  {HELLO}\n',
                     f"don't know how to build these paths:\n  {HELLO}\n",
                     f'these 2 derivations will be built:\n  {HELLO}\n',
                     f'this derivation will be built:\n* {HELLO}\n'):
            with self.subTest(text=text), self.assertRaisesRegex(Failure, 'could not be read'):
                prebuilt.parse_dry_run(text)

    def test_a_changed_download_is_told_from_an_unreachable_one(self):
        drv = '/nix/store/' + 'f' * 32 + '-source.drv'
        self.assertEqual(prebuilt.mismatched(f"error: hash mismatch in fixed-output derivation '{drv}':\n"), [drv])
        self.assertEqual(prebuilt.mismatched(f"error: builder for '{drv}' failed with exit code 1"), [])

    def test_kinds_include_structured_attributes(self):
        self.assertEqual(prebuilt.kind(GRAPH[SOURCE]), 'fetch')
        self.assertEqual(prebuilt.kind(GRAPH[ROOT]), 'trivial')
        structured = {'outputs': {}, 'env': {'__json': json.dumps({'allowSubstitutes': False, 'src': 'x'})}}
        self.assertEqual(prebuilt.kind(structured), 'trivial')
        # Nix 2.34 (format version 4) keeps only output paths in `env`.
        package = {'outputs': {}, 'env': {'out': store('o', 'out')}, 'structuredAttrs': {'src': store('x', 'source')}}
        self.assertEqual(prebuilt.kind(package), 'compile')
        local = {'outputs': {}, 'env': {'out': store('o', 'out')}, 'structuredAttrs': {'preferLocalBuild': True}}
        self.assertEqual(prebuilt.kind(local), 'trivial')
        self.assertEqual(prebuilt.kind(GRAPH[CONFIG]), 'configuration')
        self.assertEqual(prebuilt.kind(GRAPH[HELLO]), 'compile')
        self.assertEqual(prebuilt.name(HELLO), 'hello-2.12')


class Classification(unittest.TestCase):
    def test_kernel_image_rebuild_is_refused_even_below_expected_builds(self):
        # Nixpkgs rebuild-image.nix uses the kernel dev build tree and only
        # runs the image install target: no karch or modules_install marker.
        attrs = {'pname': 'linux-image', 'src': store('d', 'linux-7.3-dev') + '/lib/modules/7.3/build',
                 'installTargets': ['install'], 'preferLocalBuild': True}
        for image in (node(**attrs), dict(node(), structuredAttrs=attrs),
                      node(__json=json.dumps(attrs))):
            with self.subTest(image=image):
                graph = {ROOT: node(VENDOR), VENDOR: node(IMAGE, src='module'), IMAGE: image}
                self.assertEqual(prebuilt.kind(image), 'compile')
                for root in (None, ROOT):
                    for kernel_only in (False, True):
                        self.assertEqual(prebuilt.compiles(shown(graph), list(graph), root=root,
                            expected=[VENDOR, IMAGE], kernel_only=kernel_only), ['linux-image-7.3'])

    def test_kernel_attribution_follows_each_root_without_pruning_compiled_dependencies(self):
        graph = {ROOT: node(VENDOR), VENDOR: node(KERNEL, src='package'),
                 KERNEL: node(pname='linux'), HELLO: node(preferLocalBuild='1')}
        for root, expected in ((ROOT, ['linux-7.3']), (HELLO, []), (CONFIG, [])):
            with self.subTest(root=root):
                self.assertEqual(prebuilt.compiles(shown(graph), list(graph), root=root,
                                                  kernel_only=True), expected)
        # Ordinary classification still reports the package as well as its
        # kernel dependency; expected builds cannot suppress that dependency.
        self.assertEqual(prebuilt.compiles(shown(graph), list(graph), root=ROOT), ['linux-7.3', 'spotify-1.2'])
        self.assertEqual(prebuilt.compiles(shown(graph), list(graph), root=ROOT, expected=[VENDOR]), ['linux-7.3'])

    def test_kernel_cannot_hide_behind_expected_builds_or_local_flags(self):
        for env in ({'pname': 'linux', 'src': 'source'},
                    {'pname': 'linux', 'preferLocalBuild': '1'},
                    {'pname': 'linux', 'allowSubstitutes': ''},
                    {'pname': 'renamed-kernel', 'karch': 'x86_64', 'installTargets': ['install', 'modules_install']}):
            with self.subTest(env=env):
                # Even an expected external module can depend on a kernel
                # that the dry run would compile. Scan before pruning it.
                graph = {ROOT: node(VENDOR), VENDOR: node(KERNEL, src='module'), KERNEL: node(**env)}
                self.assertEqual(prebuilt.kind(graph[KERNEL]), 'compile')
                for root in (None, ROOT):
                    self.assertEqual(prebuilt.compiles(shown(graph), list(graph), root=root,
                                                      expected=[VENDOR, KERNEL]), ['linux-7.3'])

    def test_structured_kernel_is_protected_but_external_modules_stay_allowed(self):
        kernel = dict(node(), structuredAttrs={'pname': 'linux', 'preferLocalBuild': True})
        graph = {ROOT: node(KERNEL, VENDOR), KERNEL: kernel, VENDOR: node(src='nvidia-source')}
        self.assertEqual(prebuilt.compiles(shown(graph), list(graph), root=ROOT,
                                          expected=[KERNEL, VENDOR]), ['linux-7.3'])
        graph.pop(KERNEL)
        graph[ROOT] = node(VENDOR)
        self.assertEqual(prebuilt.compiles(shown(graph), list(graph), root=ROOT, expected=[VENDOR]), [])

    def test_versioned_nix_metadata_cannot_hide_an_uncached_dependency(self):
        # Captured installed Nix format: version 4 wraps the graph, uses
        # store basenames, moves inputDrvs to inputs.drvs, and moves a
        # structured-attributes package's attributes (here opencode 2.2.5,
        # missed on 2026-11-04) from env to structuredAttrs.
        structured = store('p', 'opencode-2.2.5.drv')
        source = dict(GRAPH, **{CONFIG: node(HELLO, structured), structured: {
            'outputs': {'out': {'path': store('q', 'opencode-2.2.5')}}, 'inputDrvs': {},
            'env': {'out': store('q', 'opencode-2.2.5')}, 'structuredAttrs': {'src': store('x', 'source')}}})
        graph = {}
        for path, info in source.items():
            value = dict(info)
            value['inputs'] = {'drvs': {Path(key).name: {'outputs': ['out'], 'dynamicOutputs': {}}
                                       for key in value.pop('inputDrvs')}}
            value['outputs'] = {'out': {'path': Path(info['outputs']['out']['path']).name}}
            graph[Path(path).name] = value
        def run(*args, **kwargs):
            return json.dumps({'version': 4, 'derivations': graph})
        self.assertEqual(prebuilt.compiles(run, list(source), root=ROOT, expected=[VENDOR, TOOL]), ['hello-2.12', 'opencode-2.2.5'])
        self.assertEqual(prebuilt.show(run, [ROOT])[ROOT]['outputs']['out']['path'], store('o', 'out'))

    def test_missing_or_malformed_metadata_never_passes_as_prebuilt(self):
        malformed = dict(GRAPH[ROOT], structuredAttrs='{}')
        for data in ({}, {'version': 4, 'derivations': []}, {ROOT: {}}, [], {ROOT: malformed}):
            with self.subTest(data=data), self.assertRaises(Failure):
                prebuilt.compiles(lambda *args, **kwargs: json.dumps(data), [ROOT], root=ROOT)

    def test_compiles_below_configuration_and_below_expected_builds(self):
        # An expected build is allowed itself; what it needs is checked like
        # everything else. TOOL is needed only by the vendor package.
        self.assertEqual(prebuilt.compiles(shown(GRAPH), list(GRAPH), root=ROOT, expected=[VENDOR]),
                         ['hello-2.12', 'patchelf-wrapper'])
        self.assertEqual(prebuilt.compiles(shown(GRAPH), list(GRAPH), root=ROOT, expected=[VENDOR, TOOL, HELLO]), [])

    def test_only_a_declared_build_covers_what_it_needs(self):
        # cybexos.updates.expectedBuilds: built here with what it needs.
        self.assertEqual(prebuilt.compiles(shown(GRAPH), list(GRAPH), root=ROOT, expected=[VENDOR],
                                           declared=[VENDOR]), ['hello-2.12'])
        # An unfree download listed there is still a vendor download.
        self.assertEqual(prebuilt.compiles(shown(GRAPH), list(GRAPH), root=ROOT, expected=[VENDOR],
                                           vendor=[VENDOR], declared=[VENDOR]), ['hello-2.12', 'patchelf-wrapper'])
        # Declaring a package doesn't make it expected.
        self.assertEqual(prebuilt.compiles(shown(GRAPH), list(GRAPH), root=ROOT, declared=[VENDOR]),
                         ['hello-2.12', 'spotify-1.2'])

    def test_no_expected_build_covers_an_uncached_package_below_it(self):
        # 2026-11-10: the channel's ChatGPT needed a codex and a tectonic
        # NixOS had failed to build. Its launcher and the download are
        # expected; codex is a Nixpkgs package and must come prebuilt.
        mesa = store('m', 'mesa-26.0.drv')
        graph = {
            ROOT: node(CONFIG, WRAPPER, preferLocalBuild='1'),
            CONFIG: node(),
            WRAPPER: node(APP, mesa),                            # a launcher: no source of its own
            APP: node(SOURCE, CODEX, src=store('y', 'chatgpt.deb')),
            SOURCE: GRAPH[SOURCE],
            CODEX: node(src=store('x', 'codex.tar.gz')),
            mesa: node(src=store('x', 'mesa.tar.xz')),
        }
        for expected in ([WRAPPER, APP], [WRAPPER]):
            with self.subTest(expected=expected):
                # The launcher carries its own download; another package it
                # needs, and what the download needs, must be prebuilt.
                self.assertEqual(prebuilt.compiles(shown(graph), list(graph), root=ROOT, expected=expected,
                                                   vendor=expected), ['codex-0.167.0', 'mesa-26.0'])
        # Only a vendor wrapper carries a download; Cybex OS's own don't.
        self.assertEqual(prebuilt.compiles(shown(graph), list(graph), root=ROOT, expected=[WRAPPER]),
                         ['chatgpt-26.1', 'mesa-26.0'])
        # A download reached outside its launcher is still a compile.
        graph[CONFIG] = node(APP)
        self.assertEqual(prebuilt.compiles(shown(graph), list(graph), root=ROOT, expected=[WRAPPER],
                                           vendor=[WRAPPER]), ['chatgpt-26.1', 'codex-0.167.0', 'mesa-26.0'])

    def test_family_of_a_package(self):
        self.assertEqual(prebuilt.family(store('a', 'discord-unwrapped-1.0.166.drv'), node()), 'discord')
        self.assertEqual(prebuilt.family(store('a', 'x.drv'), node(pname='spotify-wayland')), 'spotify')
        self.assertEqual(prebuilt.family(store('a', '1password-8.12.42.drv'), node()), '1password')
        self.assertEqual(prebuilt.family(store('a', 'zoom-7.2.1.5760.drv'), dict(node(), structuredAttrs={'pname': 'zoom'})), 'zoom')

    def test_only_what_the_root_needs_counts(self):
        graph = dict(GRAPH, **{CODEX: node(src=store('x', 'codex.tar.gz'))})
        self.assertEqual(prebuilt.compiles(shown(graph), list(graph), root=ROOT, expected=[VENDOR, TOOL]), ['hello-2.12'])
        self.assertEqual(prebuilt.compiles(shown(graph), list(graph), root=VENDOR, expected=[VENDOR]), ['patchelf-wrapper'])

    def test_a_kernel_never_hides_below_a_declared_build(self):
        graph = {ROOT: node(VENDOR), VENDOR: node(KERNEL, src='module'), KERNEL: node(pname='linux')}
        self.assertEqual(prebuilt.compiles(shown(graph), list(graph), root=ROOT, expected=[VENDOR],
                                           declared=[VENDOR]), ['linux-7.3'])

class FailedBuilds(unittest.TestCase):
    # Captured from Nix 2.26 and 2.35 (--log-format internal-json) and from
    # the Nix on a Cybex OS laptop on 2026-11-10.
    INTERNAL = (
        '@nix {"action":"msg","level":3,"msg":"these 2 derivations will be built:"}\n'
        '@nix {"action":"msg","level":0,"msg":"\\u001b[31;1merror:\\u001b[0m builder for \'\\u001b[35;1m'
        '/nix/store/lm5wny2kdj7xyw881vbki56nr9wjnq4l-tectonic-0.17.0.drv\\u001b[0m\' failed with exit code 101;'
        '\\n       last 1 log lines:\\n       > compiling"}\n'
        '@nix {"action":"msg","column":null,"file":null,"level":0,"line":null,"msg":"\\u001b[31;1merror:\\u001b[0m '
        '\\u001b[0m\\u001b[35;1m1\\u001b[0m dependencies of derivation \'\\u001b[35;1m'
        '/nix/store/zkjj2h0f2cn8insm6mkzhvwijbfwg0g4-chatgpt-26.1.drv\\u001b[0m\' failed to build"}\n')
    PLAIN = ("error: Cannot build '/nix/store/i887anlwq50nc3r7si2cbf9nvdvd8n0d-tectonic-0.17.0.drv'.\n"
             "       Reason: builder failed with exit code 101.\n"
             "       Output paths:\n         /nix/store/asnf7y5jmfj9k5kqfl4vhv0l98ilmgli-tectonic-0.17.0\n"
             "error: Cannot build '/nix/store/lxlnk83jcw4bavhmm8mhf1wlk09wfxiv-chatgpt-26.1029.61003.drv'.\n"
             "       Reason: 1 dependency failed.\n")

    def test_only_derivations_whose_own_builder_failed(self):
        self.assertEqual(prebuilt.failed_builds(self.INTERNAL),
                         ['/nix/store/lm5wny2kdj7xyw881vbki56nr9wjnq4l-tectonic-0.17.0.drv'])
        self.assertEqual(prebuilt.failed_builds(self.PLAIN),
                         ['/nix/store/i887anlwq50nc3r7si2cbf9nvdvd8n0d-tectonic-0.17.0.drv'])
        mismatch = ("error: hash mismatch in fixed-output derivation "
                    "'/nix/store/" + 'f' * 32 + "-source.drv':\n  specified: sha256-A\n     got: sha256-B")
        self.assertEqual(prebuilt.failed_builds(mismatch), ['/nix/store/' + 'f' * 32 + '-source.drv'])

    def test_no_build_failure_in_other_errors(self):
        for output in ('', None, "error: attribute 'brave' missing", '@nix {not json',
                       "error: 1 dependencies of derivation '/nix/store/" + 'a' * 32 + "-x.drv' failed to build"):
            with self.subTest(output=output):
                self.assertEqual(prebuilt.failed_builds(output), [])


class EngineGuard(unittest.TestCase):
    setUp = lifecycle.EngineTests.setUp

    def plan(self, expected, graph=None, vendor=None, declared=None, root=ROOT, personal=None):
        graph = graph or {ROOT: node(HELLO, preferLocalBuild='1'), HELLO: GRAPH[HELLO]}
        original = self.engine.run
        def run(*args, **kwargs):
            args = tuple(map(str, args))
            if args[:2] == ('nix', 'build') and '--dry-run' in args:
                self.assertTrue(kwargs.get('diagnostics'))
                self.assertIn('--no-update-lock-file', args)
                return f'these {len(graph)} derivations will be built:\n' + ''.join(f'  {d}\n' for d in graph)
            self.assertNotEqual(args[:3], ('nix', 'eval', '--raw'), 'one evaluation names the root and its lists')
            if args[:3] == ('nix', 'eval', '--json') and '--apply' in args:
                apply = args.index('--apply')
                self.assertTrue(args[apply - 1].endswith('#nixosConfigurations.cybexos.config.system.build'))
                self.assertIn('root = build.toplevel.drvPath;', args[apply + 1])
                # Every release an updater stages declares both lists.
                self.assertIn('vendor = build.cybexosVendorBuilds;', args[apply + 1])
                self.assertIn('declared = build.cybexosDeclaredBuilds;', args[apply + 1])
                return json.dumps({'root': root, 'expected': expected, 'vendor': [] if vendor is None else vendor,
                                   'declared': [] if declared is None else declared}
                                  # Releases before 1.0.91 have no such list; the updater asks with `or [ ]`.
                                  | ({} if personal is None else {'personal': personal}))
            if args[:3] == ('nix', 'derivation', 'show'):
                return shown(graph)(*args)
            return original(*args, **kwargs)
        run.observer = None
        run.log = None
        self.engine.run = run

    def test_upstream_candidate_that_would_compile_is_refused_before_building(self):
        self.plan([])
        with self.assertRaises(NotPrebuilt) as raised:
            self.engine.stage('upstream')
        self.assertEqual(raised.exception.names, ['hello-2.12'])
        status = read(self.engine.status_path)
        self.assertEqual((status['state'], status['notPrebuilt']), ('failed', ['hello-2.12']))
        self.assertIn("NixOS hasn't finished building 1 package", status['error'])
        self.assertIn('Nothing was changed', status['error'])
        self.assertEqual(status['inputs']['nixpkgs']['rev'], lifecycle.REV_NEW)
        self.assertEqual(status['baseline'], self.sentinel)
        self.assertEqual(lifecycle.config_digest(self.config), self.sentinel)
        builds = [c for c in self.runner.calls if c[:2] == ('nix', 'build') and '--dry-run' not in c]
        self.assertEqual(builds, [], 'the full build never starts')

    def test_a_package_of_the_persons_own_never_waits_for_nixos(self):
        # John's laptop, 2026-12-25: Ardia from its maker's flake "waited" for NixOS.
        self.plan([], personal=[HELLO])
        with self.assertRaises(PersonalBuild) as raised:
            self.engine.stage('upstream')
        self.assertEqual(raised.exception.names, ['hello-2.12'])
        status = read(self.engine.status_path)
        self.assertEqual((status['state'], status['personalBuilds'], status['notPrebuilt']), ('failed', ['hello-2.12'], None))
        self.assertFalse(prebuilt.held(status), 'the person has something to do')
        self.assertIn('from your own NixOS configuration', status['error'])
        self.assertIn('cybexos.updates.expectedBuilds', status['error'])
        # Someone else's missing package is still what it was.
        self.plan([], personal=['/nix/store/' + 'p' * 32 + '-other-1.drv'])
        with self.assertRaises(NotPrebuilt):
            self.engine.stage('upstream')
        self.assertIsNone(read(self.engine.status_path)['personalBuilds'])

    def test_another_build_of_the_same_version_is_not_a_personal_package(self):
        own = store('f', 'hello-2.12.drv')
        graph = {ROOT: node(HELLO, own), HELLO: GRAPH[HELLO], own: GRAPH[HELLO]}
        self.plan([own], graph, declared=[own], personal=[own])
        with self.assertRaises(NotPrebuilt):
            self.engine.stage('upstream')
        self.assertIsNone(read(self.engine.status_path)['personalBuilds'])

    def test_a_package_the_cache_missed_once_is_asked_for_again(self):
        whole = {ROOT: node(HELLO, preferLocalBuild='1'), HELLO: GRAPH[HELLO]}
        self.plan([], whole)
        planned, asked = self.engine.run, []
        def run(*args, **kwargs):
            if args[:2] == ('nix', 'build') and '--dry-run' in args:
                asked.append(args)
                if len(asked) == 2:
                    # Now the cache has it: only the system itself is built.
                    del whole[HELLO]
            return planned(*args, **kwargs)
        run.observer = None
        run.log = None
        self.engine.run = run
        self.engine.stage('upstream')
        self.assertEqual(read(self.engine.status_path)['state'], 'ready')
        self.assertEqual(len(asked), 2)
        # Nix would repeat its own remembered "not found" for an hour.
        ttl = ('--option', 'narinfo-cache-negative-ttl', '0')
        self.assertEqual([any(call[i:i + 3] == ttl for i in range(len(call))) for call in asked], [False, True])

    def test_expected_local_builds_pass(self):
        self.plan([HELLO])
        record = self.engine.stage('upstream')
        self.assertEqual(read(self.engine.status_path)['state'], 'ready')
        self.assertIsNone(read(self.engine.status_path)['notPrebuilt'])
        self.assertTrue(record['reviewToken'])

    def test_vendor_download_waits_for_the_nixpkgs_packages_it_needs(self):
        self.plan([VENDOR], {ROOT: node(VENDOR, preferLocalBuild='1'), VENDOR: GRAPH[VENDOR], TOOL: GRAPH[TOOL]}, vendor=[VENDOR])
        with self.assertRaises(NotPrebuilt) as raised:
            self.engine.stage('upstream')
        self.assertEqual(raised.exception.names, ['patchelf-wrapper'])
        builds = [c for c in self.runner.calls if c[:2] == ('nix', 'build') and '--dry-run' not in c]
        self.assertEqual(builds, [], 'the full build never starts')

    def test_malformed_build_lists_are_no_build_plan(self):
        for expected, vendor, declared in (({VENDOR: True}, [], []), ([VENDOR, 1], [], []), (None, [], []),
                                           ([VENDOR], {VENDOR: True}, []), ([VENDOR], [], 'all')):
            with self.subTest(expected=expected, vendor=vendor, declared=declared):
                self.plan(expected, vendor=vendor, declared=declared)
                with self.assertRaisesRegex(Failure, 'no valid build plan'):
                    self.engine.stage('upstream')

    def test_a_missing_or_malformed_root_is_no_build_plan(self):
        for root in (None, '', 'nixos-system.drv', '/nix/store/' + 'a' * 32 + '-nixos-system', ['/nix/store/x.drv']):
            with self.subTest(root=root):
                self.plan([], root=root)
                with self.assertRaisesRegex(Failure, 'no valid build plan'):
                    self.engine.stage('upstream')

    def failing(self, output, graph):
        """The guard passes; the system build then fails with Nix's own output."""
        self.plan([VOXTYPE], graph)
        checked = self.engine.run
        def run(*args, **kwargs):
            if args[:2] == ('nix', 'build') and '--dry-run' not in args:
                self.builds += 1
                raise CommandFailure('nix', 1, output)
            return checked(*args, **kwargs)
        run.observer = None
        run.log = None
        self.builds = 0
        self.engine.run = run

    def test_a_new_nixpkgs_that_fails_to_build_waits_and_is_not_built_again(self):
        # Cybex OS's own Voxtype didn't build against the channel's new Rust
        # hook (2026-11-10). It is an expected build, so no cache check sees it.
        graph = {ROOT: node(VOXTYPE, preferLocalBuild='1'), VOXTYPE: node(src=store('x', 'voxtype.tar.gz'))}
        self.failing(f"error: Cannot build '{VOXTYPE}'.\n       Reason: builder failed with exit code 101.\n", graph)
        with self.assertRaises(NotBuilt) as raised:
            self.engine.stage('upstream')
        self.assertEqual(raised.exception.names, ['voxtype-1.1.1'])
        status = read(self.engine.status_path)
        self.assertEqual((status['state'], status['notPrebuilt'], status['phase']),
                         ('failed', ['voxtype-1.1.1'], 'Waiting for a fix to the new NixOS packages'))
        self.assertIn('failed to build with the new NixOS packages (voxtype-1.1.1)', status['error'])
        self.assertEqual(prebuilt.waiting_packages(status), ['voxtype-1.1.1'])
        self.assertEqual(list(read(self.engine.state / 'failed-builds.json')), [VOXTYPE])
        self.assertEqual(lifecycle.config_digest(self.config), self.sentinel)
        # Background preparation checks again daily: it waits without
        # compiling the same failure again.
        atomic(self.engine.state / 'update-automatic-run.json', {'requests': ['background']})
        with self.assertRaises(NotBuilt):
            self.engine.stage('upstream', request_id='background')
        self.assertEqual(self.builds, 1)
        # A person who prepares again builds it again (a full disk, say).
        with self.assertRaises(NotBuilt):
            self.engine.stage('upstream', request_id='person')
        self.assertEqual(self.builds, 2)
        # A week later background preparation builds it again too.
        atomic(self.engine.state / 'failed-builds.json', {VOXTYPE: 1})
        with self.assertRaises(NotBuilt):
            self.engine.stage('upstream', request_id='background')
        self.assertEqual(self.builds, 3)
        # The release alone builds on the Nixpkgs in use: the record of a
        # Nixpkgs move doesn't hold it.
        with self.assertRaises(CommandFailure) as raised:
            self.engine.stage('cybexos', request_id='background')
        self.assertNotIsInstance(raised.exception, NotBuilt)
        self.assertEqual(self.builds, 4)

    def download(self, output):
        fetch = store('f', 'voxtype-source.drv')
        graph = {ROOT: node(VOXTYPE, preferLocalBuild='1'), VOXTYPE: node(fetch, src=store('x', 'voxtype.tar.gz')),
                 fetch: {'outputs': {'out': {'path': store('z', 'source'), 'hash': 'abc'}}, 'env': {}, 'inputDrvs': {}}}
        self.failing(output.format(fetch), graph)
        return fetch

    def test_a_download_with_other_content_waits_like_a_failed_build(self):
        fetch = self.download("error: hash mismatch in fixed-output derivation '{}':\n")
        with self.assertRaises(NotBuilt):
            self.engine.stage('upstream')
        self.assertEqual(list(read(self.engine.state / 'failed-builds.json')), [fetch])

    def test_a_failed_download_is_not_remembered(self):
        self.download("error: builder for '{}' failed with exit code 1;\n")
        # The network may be the cause: an ordinary failure, tried again.
        with self.assertRaises(CommandFailure) as raised:
            self.engine.stage('upstream')
        self.assertNotIsInstance(raised.exception, NotBuilt)
        self.assertFalse((self.engine.state / 'failed-builds.json').exists())

    def test_a_build_failure_without_new_nixpkgs_is_an_ordinary_failure(self):
        graph = {ROOT: node(VOXTYPE, preferLocalBuild='1'), VOXTYPE: node(src=store('x', 'voxtype.tar.gz'))}
        self.failing(f"error: Cannot build '{VOXTYPE}'.\n       Reason: builder failed with exit code 101.\n", graph)
        for scope in ('cybexos', 'local'):
            with self.subTest(scope=scope):
                with self.assertRaises(CommandFailure):
                    self.engine.stage(scope)
                status = read(self.engine.status_path)
                self.assertEqual((status['state'], status['notPrebuilt']), ('failed', None))
        self.assertFalse((self.engine.state / 'failed-builds.json').exists())

    def test_other_build_errors_stay_failures(self):
        graph = {ROOT: node(VOXTYPE, preferLocalBuild='1'), VOXTYPE: node(src=store('x', 'voxtype.tar.gz'))}
        self.failing('error: writing to file: No space left on device\n', graph)
        with self.assertRaises(CommandFailure):
            self.engine.stage('upstream')
        self.assertEqual(read(self.engine.status_path)['notPrebuilt'], None)

    def kernel_plan(self, pname='linux'):
        self.plan([HELLO])
        original = self.engine.run
        def run(*args, **kwargs):
            if args[:3] == ('nix', 'derivation', 'show'):
                return shown({ROOT: node(HELLO), HELLO: node(pname=pname, preferLocalBuild='1')})(*args)
            return original(*args, **kwargs)
        run.observer = None
        run.log = None
        self.engine.run = run

    def test_kernel_build_is_refused_before_any_build_even_when_expected(self):
        self.kernel_plan()
        with self.assertRaises(NotPrebuilt):
            self.engine.stage('upstream')
        builds = [c for c in self.runner.calls if c[:2] == ('nix', 'build') and '--dry-run' not in c]
        self.assertEqual(builds, [])
        self.assertEqual(prebuilt.waiting_packages(read(self.engine.status_path)), ['hello-2.12'])

    def test_personal_configuration_preview_also_refuses_kernel_compile(self):
        self.kernel_plan()
        with self.assertRaisesRegex(NotPrebuilt, 'would compile a Linux kernel'):
            self.engine.stage('local')
        builds = [c for c in self.runner.calls if c[:2] == ('nix', 'build') and '--dry-run' not in c]
        self.assertEqual(builds, [])
        self.assertEqual(lifecycle.config_digest(self.config), self.sentinel)
        status = read(self.engine.status_path)
        self.assertEqual(status['changeKind'], 'configuration')
        self.assertEqual(prebuilt.waiting_packages(status), [])
        self.assertEqual(status['phase'], 'Staging failed; working system retained')
        self.assertIn('would compile a Linux kernel', status['error'])
        self.assertNotIn('after NixOS', status['retry'])

    def test_personal_image_rebuild_is_refused_before_building_or_changing_locks(self):
        self.kernel_plan(pname='linux-image')
        locked = (self.config / 'flake.lock').read_bytes()
        with self.assertRaisesRegex(NotPrebuilt, 'would compile a Linux kernel'):
            self.engine.stage('local')
        self.assertEqual((self.config / 'flake.lock').read_bytes(), locked)
        self.assertEqual(lifecycle.config_digest(self.config), self.sentinel)
        self.assertFalse(any(call[:2] == ('nix', 'build') and '--dry-run' not in call for call in self.runner.calls))
        self.assertEqual(prebuilt.waiting_packages(read(self.engine.status_path)), [])

    def test_personal_configuration_previews_keep_other_package_build_choices(self):
        self.plan([])
        self.engine.stage('local')
        self.assertEqual(read(self.engine.status_path)['state'], 'ready')


class Waiting(unittest.TestCase):
    def setUp(self):
        self.status = {'state': 'failed', 'changeKind': 'update', 'notPrebuilt': ['opencode-2.2.5'], 'inputs': {
            'nixpkgs': {'rev': 'nixpkgs-revision'}, 'cybexos': {'rev': 'cybexos-revision'}}}
        self.sources = {'upstream': {'state': 'available', 'available': 'nixpkgs-revision'},
                        'cybexos': {'state': 'current'}}

    def test_only_a_typed_prebuilt_refusal_is_waiting(self):
        self.assertEqual(prebuilt.waiting_packages(self.status), ['opencode-2.2.5'])
        for names in (None, [], 'opencode', [None], ['']):
            self.assertEqual(prebuilt.waiting_packages(self.status | {'notPrebuilt': names}), [])
        for state in ('ready', 'activating', 'interrupted', 'recovery-failed'):
            self.assertEqual(prebuilt.waiting_packages(self.status | {'state': state}), [])

    def test_a_hold_matches_exact_sources_and_never_hides_new_ones(self):
        self.assertEqual(prebuilt.hold_target(self.status, self.sources), 'same')
        for name, source in (('upstream', {'state': 'available', 'available': 'new-nixpkgs'}),
                             ('cybexos', {'state': 'available', 'revision': 'new-cybexos'}),
                             ('firmware', {'state': 'available'})):
            self.assertEqual(prebuilt.hold_target(self.status, self.sources | {name: source}), 'changed')
        self.assertEqual(prebuilt.hold_target(self.status | {'inputs': {}}, self.sources), 'unknown')
        self.assertEqual(prebuilt.hold_target(self.status, {}), 'unknown')
        self.assertEqual(prebuilt.hold_target(self.status | {'notPrebuilt': []}, self.sources), '')

    def test_personal_failures_never_become_update_holds(self):
        for kind in ('configuration', 'region', 'maintenance', 'software', None):
            status = self.status | {'changeKind': kind}
            with self.subTest(kind=kind):
                self.assertEqual(prebuilt.waiting_packages(status), [])
                self.assertEqual(prebuilt.hold_target(status, self.sources), '')


class PackagesOnly(unittest.TestCase):
    def setUp(self):
        lifecycle.EngineTests.setUp(self)
        atomic(self.config / 'local/software.json', {'schema': 1, 'packages': []})
        shutil.rmtree(self.base / 'deployed')
        lifecycle.copy_config(self.config, self.base / 'deployed')

    def systems(self, base, params=('quiet', 'quiet')):
        kernel = base / 'kernel-image'; kernel.write_text('k')
        paths = []
        for name, value in zip(('old', 'new'), params):
            system = base / name; system.mkdir()
            (system / 'kernel').symlink_to(kernel)
            (system / 'initrd').symlink_to(kernel)
            (system / 'kernel-params').write_text(value)
            paths.append(str(system))
        return paths

    def test_only_software_declaration_and_same_boot_qualify(self):
        tx = self.base / 'tx'
        lifecycle.copy_config(self.base / 'deployed', tx / 'config')
        atomic(tx / 'config/local/software.json', {'schema': 1, 'packages': ['gimp']})
        with tempfile.TemporaryDirectory() as directory:
            old, new = self.systems(Path(directory))
            record = {'changeKind': 'software', 'system': new, 'previousSystem': old}
            self.assertTrue(self.engine.packages_only(record, tx))
            self.assertFalse(self.engine.packages_only(record | {'changeKind': 'update'}, tx))
            (tx / 'config/local/personal.nix').write_text('{ services.foo.enable = true; }')
            self.assertFalse(self.engine.packages_only(record, tx), 'other personal edits need a trial boot')
        with tempfile.TemporaryDirectory() as directory:
            (tx / 'config/local/personal.nix').write_text('# packages, VPN, services sentinel\n{}')
            old, new = self.systems(Path(directory), ('quiet', 'quiet splash'))
            self.assertFalse(self.engine.packages_only({'changeKind': 'software', 'system': new, 'previousSystem': old}, tx))

    def test_software_install_becomes_the_default_without_a_trial_boot(self):
        record = self.engine.stage('local', software={'packages': ['gimp'], 'previous': []}, request_id='c' * 32)
        with patch.object(type(self.engine), 'packages_only', return_value=True):
            self.engine.apply(record['id'], record['reviewToken'])
        calls = self.runner.calls
        self.assertIn(('cybexos-boot-trial', '--commit', lifecycle.NEW_SYSTEM), calls)
        self.assertNotIn(('cybexos-boot-trial', lifecycle.NEW_SYSTEM, lifecycle.OLD_SYSTEM), calls)
        status = read(self.engine.status_path)
        self.assertEqual((status['state'], status['restart'], status['restartRecommended']), ('done', 'None', None))
        self.assertFalse(self.engine.pending_path.exists())
        self.assertTrue((self.engine.tx(record['id']) / 'good.json').is_file())
        self.assertEqual(read(self.working / 'local/software.json')['packages'], ['gimp'])

    def test_other_software_changes_still_use_a_trial_boot(self):
        record = self.engine.stage('local', software={'packages': ['gimp'], 'previous': []}, request_id='c' * 32)
        self.engine.apply(record['id'], record['reviewToken'])
        self.assertIn(('cybexos-boot-trial', lifecycle.NEW_SYSTEM, lifecycle.OLD_SYSTEM), self.runner.calls)
        self.assertEqual(read(self.engine.status_path)['state'], 'awaiting-boot')


class UnchangedBoot(unittest.TestCase):
    """An update that leaves starting the computer and logging in alone."""
    def setUp(self):
        lifecycle.EngineTests.setUp(self)

    def generation(self, base, name, changes=None):
        """A generation's boot path as files: (relative path, content) changes apply."""
        system = base / name
        files = {'kernel-params': 'quiet', 'etc/systemd/system/display-manager.service': '[Service]\nExecStart=sddm',
                 'etc/sddm.conf.d/00-nixos.conf': '[General]\nSessionDir=/nix/store/sessions',
                 'etc/pam.d/login': 'auth unix', 'etc/pam.d/sddm': 'auth unix', 'etc/pam.d/sddm-greeter': 'auth permit',
                 'etc/pam.d/sddm-autologin': 'auth requisite pam_exec.so quiet /nix/store/check/bin/check',
                 'desktop/bin/.cybexos-session-wrapped': 'exec Hyprland', 'desktop/bin/cybexos-session': 'wrapper ' + name,
                 'desktop/bin/.cybexos-session-start-wrapped': 'dd of=/run/cybexos-splash-quit',
                 'desktop/bin/cybexos-session-start': 'wrapper ' + name}
        files.update(changes or {})
        for relative, value in files.items():
            if value is None:
                continue
            path = system / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(value)
        for link, target in (('kernel', base / 'kernel-image'), ('initrd', base / (files.get('@initrd') or 'initrd-image')),
                             ('kernel-modules', base / (files.get('@modules') or 'modules'))):
            target.touch()
            (system / link).symlink_to(target)
        (system / 'sw/bin').mkdir(parents=True)
        (system / 'sw/bin/cybexos-session').symlink_to(system / 'desktop/bin/cybexos-session')
        (system / 'sw/bin/cybexos-session-start').symlink_to(system / 'desktop/bin/cybexos-session-start')
        return str(system)

    def test_only_an_unchanged_kernel_image_options_login_screen_and_session_qualify(self):
        cases = {
            'the session wrapper alone': ({'desktop/bin/cybexos-session': 'another release wrapper'}, True),
            'the session start wrapper alone': ({'desktop/bin/cybexos-session-start': 'another release wrapper'}, True),
            'boot options': ({'kernel-params': 'quiet video=DP-2:d'}, False),
            'early-boot image': ({'@initrd': 'other-initrd-image'}, False),
            'automatic-login check': ({'etc/pam.d/sddm-autologin': 'auth requisite pam_exec.so quiet /nix/store/new/bin/check'}, False),
            'password login': ({'etc/pam.d/login': 'auth unix nullok'}, False),
            'login screen configuration': ({'etc/sddm.conf.d/00-nixos.conf': '[General]\nSessionDir=/nix/store/other'}, False),
            'another configuration file': ({'etc/sddm.conf.d/10-theme.conf': '[Theme]'}, False),
            'login screen unit': ({'etc/systemd/system/display-manager.service': '[Service]\nExecStart=other'}, False),
            'when logins may start': ({'etc/systemd/system/systemd-user-sessions.service': '[Unit]\nAfter=network.target'}, False),
            'the splash handing over': ({'etc/systemd/system/plymouth-quit.service.d/overrides.conf': '[Service]\nExecStart=quit'}, False),
            'the splash letting go': ({'etc/systemd/system/cybexos-splash-quit.service': '[Service]\nExecStart=quit'}, False),
            'the settings logins start with': ({'etc/systemd/system/systemd-user-sessions.service.d/overrides.conf': '[Service]\nX-RestartIfChanged=false'}, False),
            'when the splash goes by itself': ({'etc/systemd/system/cybexos-splash-quit.timer': '[Timer]\nOnActiveSec=10s'}, False),
            'how the desktop lets the splash go': ({'etc/systemd/system/cybexos-splash-quit.socket': '[Socket]\nListenFIFO=/run/x'}, False),
            'what starts the splash timer': ({'etc/systemd/system/plymouth-quit.service.wants/cybexos-splash-quit.timer': '[Timer]'}, False),
            'what starts the desktop\'s pipe': ({'etc/systemd/system/sockets.target.wants/cybexos-splash-quit.socket': '[Socket]'}, False),
            'what starts logins': ({'etc/systemd/system/multi-user.target.d/overrides.conf': '[Unit]\nWants=machines.target'}, False),
            'the session\'s first command': ({'desktop/bin/.cybexos-session-start-wrapped': 'systemctl start x'}, False),
            'session script': ({'desktop/bin/.cybexos-session-wrapped': 'exec Hyprland --verbose'}, False),
            'kernel modules': ({'@modules': 'other-modules'}, False),
        }
        for name, (changes, expected) in cases.items():
            with self.subTest(change=name), tempfile.TemporaryDirectory() as directory:
                base = Path(directory)
                record = {'changeKind': 'update', 'system': self.generation(base, 'new', changes),
                          'previousSystem': self.generation(base, 'old')}
                self.assertEqual(self.engine.boot_unchanged(record), expected)
                if expected:
                    for kind in ('configuration', 'software', 'region', 'maintenance'):
                        self.assertFalse(self.engine.boot_unchanged(record | {'changeKind': kind}), kind)
                    firmware = {'devices': [{'id': 'bios', 'needsReboot': True}]}
                    self.assertFalse(self.engine.boot_unchanged(record | {'firmware': firmware}), 'firmware restarts')
                    self.assertTrue(self.engine.boot_unchanged(record | {'firmware': {'devices': []}}))
        self.assertFalse(self.engine.boot_unchanged({'changeKind': 'update', 'system': '/missing/new',
                                                     'previousSystem': '/missing/old'}))

    def test_update_with_an_unchanged_boot_path_recommends_a_restart(self):
        record = self.engine.stage('upstream')
        with patch.object(type(self.engine), 'boot_unchanged', return_value=True):
            self.engine.apply(record['id'], record['reviewToken'])
        calls = self.runner.calls
        self.assertIn(('cybexos-boot-trial', '--commit', lifecycle.NEW_SYSTEM), calls)
        self.assertNotIn(('cybexos-boot-trial', lifecycle.NEW_SYSTEM, lifecycle.OLD_SYSTEM), calls)
        status = read(self.engine.status_path)
        self.assertEqual((status['state'], status['restart']), ('done', 'Recommended'))
        self.assertEqual(status['restartRecommended'], {'bootId': self.engine.boot_id()})
        self.assertIn('logging in are unchanged', status['phase'])
        self.assertEqual(cli.update_status(self.engine.state, self.working)['restartRecommended'],
                         {'bootId': self.engine.boot_id()})
        self.engine.status(restartRecommended={'bootId': 'previous-boot'})
        self.assertIsNone(cli.update_status(self.engine.state, self.working)['restartRecommended'], 'cleared by a boot')
        self.engine.status(restartRecommended={'bootId': self.engine.boot_id()}, state='ready')
        self.assertIsNone(cli.update_status(self.engine.state, self.working)['restartRecommended'], 'only once done')
        self.assertFalse(self.engine.pending_path.exists())
        self.assertTrue((self.engine.tx(record['id']) / 'good.json').is_file())

    def test_stage_reports_restart_required_from_boot_path(self):
        with patch.object(type(self.engine), 'boot_unchanged', return_value=True):
            record = self.engine.stage('upstream')
        self.assertFalse(record['restartRequired'])
        self.assertFalse(read(self.engine.status_path)['restartRequired'])
        with patch.object(type(self.engine), 'boot_unchanged', return_value=False):
            record = self.engine.stage('upstream')
        self.assertTrue(record['restartRequired'])
        self.assertTrue(read(self.engine.status_path)['restartRequired'])

def check_prebuilt():
    """scripts/check-prebuilt as a module; its main() does not run."""
    import importlib.machinery
    import importlib.util
    path = lifecycle.ROOT / 'scripts/check-prebuilt'
    loader = importlib.machinery.SourceFileLoader('check_prebuilt', str(path))
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader('check_prebuilt', loader))
    loader.exec_module(module)
    return module


class CheckPrebuilt(unittest.TestCase):
    """The cache walk of scripts/check-prebuilt, without a network."""

    @classmethod
    def setUpClass(cls):
        cls.script = check_prebuilt()

    def plan(self, graph, cached):
        from concurrent.futures import ThreadPoolExecutor
        asked = []
        def check(path):
            asked.append(path)
            return path in cached
        with ThreadPoolExecutor(4) as pool:
            return self.script.plan(graph, SYSTEM, check, pool), asked

    def test_every_output_a_dependency_needs_is_checked(self):
        # The system uses zlib's out; a package built here needs its dev too.
        def outputs(letter, *names):
            return {name: {'path': store(letter, 'zlib-' + name)} for name in names}
        graph = {
            SYSTEM: {'outputs': outputs('s', 'out'), 'env': {}, 'inputDrvs': {ZLIB: {'outputs': ['out'], 'dynamicOutputs': {}},
                                                                             TOOL: {'outputs': ['out'], 'dynamicOutputs': {}}}},
            TOOL: {'outputs': outputs('t', 'out'), 'env': {}, 'inputDrvs': {ZLIB: ['dev']}},
            ZLIB: {'outputs': outputs('z', 'out', 'dev', 'static'), 'env': {}, 'inputDrvs': {GCC: {'outputs': ['out']}}},
            GCC: {'outputs': outputs('g', 'out'), 'env': {}, 'inputDrvs': {}},
        }
        zlib = graph[ZLIB]['outputs']
        # Every needed output cached: the tool's and zlib's subtrees are covered.
        missing, asked = self.plan(graph, {zlib['out']['path'], zlib['dev']['path'], graph[TOOL]['outputs']['out']['path']})
        self.assertEqual(missing, {SYSTEM})
        self.assertNotIn(zlib['static']['path'], asked, 'an output nothing needs is not asked for')
        self.assertNotIn(graph[GCC]['outputs']['out']['path'], asked)
        # The tool is built here. A cached out no longer hides the dev
        # output it needs: zlib is built here too.
        out, gcc = zlib['out']['path'], graph[GCC]['outputs']['out']['path']
        missing, asked = self.plan(graph, {out, gcc})
        self.assertEqual(missing, {SYSTEM, TOOL, ZLIB})
        self.assertEqual(asked.count(out), 1, 'each output is asked for once')
        self.assertIn(gcc, asked)
        missing, _ = self.plan(graph, {out, zlib['dev']['path']})
        self.assertEqual(missing, {SYSTEM, TOOL})
        # An input without its output list counts every output; one without a path is never cached.
        graph[TOOL]['inputDrvs'] = {ZLIB: {}}
        missing, asked = self.plan(graph, {out, zlib['dev']['path'], gcc})
        self.assertEqual(missing, {SYSTEM, TOOL, ZLIB})
        self.assertIn(zlib['static']['path'], asked)
        graph[TOOL]['inputDrvs'] = {ZLIB: ['dev']}
        graph[ZLIB]['outputs']['dev'] = {}
        missing, _ = self.plan(graph, {out, gcc})
        self.assertEqual(missing, {SYSTEM, TOOL, ZLIB})

    def walk(self, *answers):
        """What the check reports when the cache answers these rounds about hello."""
        graph = {ROOT: node(HELLO, preferLocalBuild='1'), HELLO: GRAPH[HELLO]}
        for letter, drv in (('s', ROOT), ('h', HELLO)):
            graph[drv] = graph[drv] | {'outputs': {'out': {'path': store(letter, 'out')}}}
        hello, asked, sleeps = graph[HELLO]['outputs']['out']['path'], [], []
        def cached(path):
            if path != hello:
                return False
            asked.append(path)
            return answers[len(asked) - 1]
        with patch.object(self.script, 'nix', lambda *a, **k: shown(graph)('nix', 'derivation', 'show', *graph)), patch.object(self.script, 'cached', cached), \
                patch.object(self.script.time, 'sleep', sleeps.append), patch.object(self.script.sys, 'stderr'):
            return self.script.walk(ROOT, [], [], [])[0], sleeps

    def test_a_missing_package_is_asked_for_again_before_it_fails_the_check(self):
        self.assertEqual(self.walk(True), ([], []))
        self.assertEqual(self.walk(False, True), ([], [10]))
        self.assertEqual(self.walk(False, False, False), (['hello-2.12'], [10, 30]))

    def answers(self, *answers):
        import urllib.error
        requests, sleeps = [], []
        def urlopen(request, timeout):
            requests.append((request.full_url, request.get_method()))
            answer = answers[len(requests) - 1]
            if isinstance(answer, int) and answer != 200:
                raise urllib.error.HTTPError(request.full_url, answer, 'status', {}, None)
            if isinstance(answer, BaseException):
                raise answer
            response = unittest.mock.MagicMock()
            return response
        return requests, sleeps, patch.object(self.script.urllib.request, 'urlopen', urlopen), \
            patch.object(self.script.time, 'sleep', sleeps.append)

    def test_cache_queries_retry_transient_failures(self):
        import urllib.error
        path = store('h', 'hello-2.12')
        requests, sleeps, opener, sleeper = self.answers(503, TimeoutError(), urllib.error.URLError(ConnectionResetError()), 200)
        with opener, sleeper:
            self.assertTrue(self.script.cached(path))
        self.assertEqual(requests, [('https://cache.nixos.org/' + 'h' * 32 + '.narinfo', 'HEAD')] * 4)
        self.assertEqual(sleeps, [1, 2, 4])
        # 404 is an answer; walk() asks again when it would fail the check.
        requests, sleeps, opener, sleeper = self.answers(404)
        with opener, sleeper:
            self.assertFalse(self.script.cached(path))
        self.assertEqual((len(requests), sleeps), (1, []))
        # A rate limit is retried; a lasting failure still fails the check.
        requests, sleeps, opener, sleeper = self.answers(429, 502, 503, 504)
        with opener, sleeper, self.assertRaises(urllib.error.HTTPError):
            self.script.cached(path)
        self.assertEqual(len(requests), self.script.ATTEMPTS)
        # Other client errors are not transient.
        requests, sleeps, opener, sleeper = self.answers(403)
        with opener, sleeper, self.assertRaises(urllib.error.HTTPError):
            self.script.cached(path)
        self.assertEqual(len(requests), 1)

    def test_batch_mode_deduplicates_cache_lookups_and_pointers(self):
        import contextlib
        import io
        # All variants share HELLO and the same two pointer paths; only nvidia adds VENDOR.
        shared_drv = store('h', 'hello-2.12.drv')
        shared_out = store('h', 'hello-2.12')
        extra_drv = store('e', 'extra-1.0.drv')
        extra_out = store('e', 'extra-1.0')
        pointers = [store('p', 'pointer-a'), store('q', 'pointer-b')]
        variants = self.script.all_variants()
        approved = [p['id'] for p in json.loads((lifecycle.ROOT / 'lifecycle/cybexos/hardware-profiles.json').read_text())['profiles'] if p.get('approved')]
        self.assertEqual([v['name'] for v in variants], ['default', 'nvidia', 'catalogue', *approved])
        graph = {
            shared_drv: {'outputs': {'out': {'path': shared_out}}, 'env': {'src': store('x', 'hello.tar.gz')}, 'inputDrvs': {}},
            extra_drv: {'outputs': {'out': {'path': extra_out}}, 'env': {'src': store('x', 'extra.tar.gz')}, 'inputDrvs': {}},
        }
        infos = []
        for idx, variant in enumerate(variants):
            root = store(chr(ord('a') + idx), f'nixos-system-{variant["name"]}.drv')
            inputs = {shared_drv: {'outputs': ['out']}}
            if variant['name'] == 'nvidia':
                inputs[extra_drv] = {'outputs': ['out']}
            graph[root] = {'outputs': {'out': {'path': store(chr(ord('a') + idx), f'sys-{idx}')}},
                           'env': {'preferLocalBuild': '1'}, 'inputDrvs': inputs}
            infos.append({'name': variant['name'], 'root': root, 'expected': [], 'vendor': [],
                          'declared': [], 'pointers': list(pointers)})
        nix_calls, asked = [], []
        def fake_nix(*args):
            nix_calls.append(args)
            return shown(graph)('nix', 'derivation', 'show', *graph)
        def fake_cached(path):
            asked.append(path)
            return path in {shared_out, extra_out, *pointers}
        stdout, stderr = io.StringIO(), io.StringIO()
        with patch.object(self.script, 'evaluate_all', return_value=infos) as eval_mock, \
                patch.object(self.script, 'nix', fake_nix), \
                patch.object(self.script, 'cached', fake_cached), \
                contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            code = self.script.main(['--all'])
        self.assertEqual(code, 0)
        self.assertEqual(stdout.getvalue(), '')
        eval_mock.assert_called_once_with(variants)
        # Single `nix derivation show -r` call with all unique roots.
        self.assertEqual(len(nix_calls), 1)
        self.assertEqual(nix_calls[0][:3], ('derivation', 'show', '-r'))
        self.assertEqual(list(nix_calls[0][3:]), [info['root'] for info in infos])
        # Shared store paths and pointer themes are each queried once across all variants.
        self.assertEqual(asked.count(shared_out), 1)
        self.assertEqual(asked.count(extra_out), 1)
        for ptr in pointers:
            self.assertEqual(asked.count(ptr), 1)
        err = stderr.getvalue()
        for variant in variants:
            self.assertIn(f'== {variant["name"]}\n', err)
        self.assertIn('2 pointer theme downloads checked.', err)

    def test_batch_mode_reports_all_failures_across_variants_and_pointers(self):
        import contextlib
        import io
        pkg_a, pkg_b = store('a', 'pkg-a-1.0.drv'), store('b', 'pkg-b-2.0.drv')
        out_a, out_b = store('a', 'pkg-a-1.0'), store('b', 'pkg-b-2.0')
        root_ok, root_1, root_2 = store('r', 'sys-ok.drv'), store('s', 'sys-1.drv'), store('t', 'sys-2.drv')
        ptr_ok, ptr_bad = store('p', 'ptr-ok'), store('q', 'ptr-missing')
        graph = {
            root_ok: {'outputs': {'out': {'path': store('r', 'sys-ok')}}, 'env': {'preferLocalBuild': '1'}, 'inputDrvs': {}},
            root_1: {'outputs': {'out': {'path': store('s', 'sys-1')}}, 'env': {'preferLocalBuild': '1'}, 'inputDrvs': {pkg_a: {'outputs': ['out']}}},
            root_2: {'outputs': {'out': {'path': store('t', 'sys-2')}}, 'env': {'preferLocalBuild': '1'}, 'inputDrvs': {pkg_b: {'outputs': ['out']}}},
            pkg_a: {'outputs': {'out': {'path': out_a}}, 'env': {'src': store('x', 'a.tar.gz')}, 'inputDrvs': {}},
            pkg_b: {'outputs': {'out': {'path': out_b}}, 'env': {'src': store('x', 'b.tar.gz')}, 'inputDrvs': {}},
        }
        infos = [
            {'name': 'default', 'root': root_ok, 'expected': [], 'vendor': [], 'declared': [], 'pointers': [ptr_ok, ptr_bad]},
            {'name': 'nvidia', 'root': root_1, 'expected': [], 'vendor': [], 'declared': [], 'pointers': [ptr_ok, ptr_bad]},
            {'name': 'dell-xps-14-da14260', 'root': root_2, 'expected': [], 'vendor': [], 'declared': [], 'pointers': [ptr_ok, ptr_bad]},
        ]
        # pkg_a is permanently missing; pkg_b recovers on retry; ptr_bad is missing.
        b_calls, sleeps = [0], []
        def fake_cached(path):
            if path == ptr_ok:
                return True
            if path == out_b:
                b_calls[0] += 1
                return b_calls[0] >= 2
            return False
        stdout, stderr = io.StringIO(), io.StringIO()
        with patch.object(self.script, 'all_variants', return_value=[{'name': i['name']} for i in infos]), \
                patch.object(self.script, 'evaluate_all', return_value=infos), \
                patch.object(self.script, 'nix', lambda *a: shown(graph)('nix', 'derivation', 'show', *graph)), \
                patch.object(self.script, 'cached', fake_cached), \
                patch.object(self.script.time, 'sleep', sleeps.append), \
                contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            code = self.script.main(['--all'])
        self.assertEqual(code, 1)
        out = stdout.getvalue()
        self.assertIn('== nvidia\npkg-a-1.0\n', out)
        self.assertNotIn('pkg-b-2.0', out, 'recovered on retry')
        self.assertIn(f'pointer theme: {ptr_bad}\n', out)
        # Also verify two permanent failures both appear.
        stdout2, stderr2 = io.StringIO(), io.StringIO()
        with patch.object(self.script, 'all_variants', return_value=[{'name': i['name']} for i in infos]), \
                patch.object(self.script, 'evaluate_all', return_value=infos), \
                patch.object(self.script, 'nix', lambda *a: shown(graph)('nix', 'derivation', 'show', *graph)), \
                patch.object(self.script, 'cached', lambda path: path == ptr_ok), \
                patch.object(self.script.time, 'sleep', lambda _: None), \
                contextlib.redirect_stdout(stdout2), contextlib.redirect_stderr(stderr2):
            code2 = self.script.main(['--all'])
        self.assertEqual(code2, 1)
        self.assertIn('== nvidia\npkg-a-1.0\n== dell-xps-14-da14260\npkg-b-2.0\n', stdout2.getvalue())

    def test_batch_mode_rejects_empty_profiles_and_conflicting_flags(self):
        import contextlib
        import io
        with patch.object(self.script, 'approved_profiles', return_value=[]):
            with self.assertRaises(SystemExit):
                self.script.all_variants()
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            self.script.main(['--all', '--nvidia'])

    def test_keepalive_reuses_connection_and_reconnects_after_drop(self):
        import http.server
        import threading
        accepted, requests, drop_next = [0], [], [False]

        class Handler(http.server.BaseHTTPRequestHandler):
            protocol_version = 'HTTP/1.1'

            def log_message(self, format, *args):
                pass

            def do_HEAD(self):
                requests.append(self.path)
                if drop_next[0]:
                    drop_next[0] = False
                    self.close_connection = True
                    return
                hit = self.path.endswith('a' * 32 + '.narinfo')
                self.send_response(200 if hit else 404)
                self.send_header('Content-Length', '128' if hit else '0')
                self.end_headers()

        class Server(http.server.ThreadingHTTPServer):
            def get_request(self):
                accepted[0] += 1
                return super().get_request()

        server = Server(('127.0.0.1', 0), Handler)
        self.addCleanup(server.server_close)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        self.addCleanup(server.shutdown)
        self.addCleanup(self.script.close_connections)

        hit_path = store('a', 'cached-pkg')
        miss_path = store('b', 'missing-pkg')
        sleeps = []
        url = f'http://127.0.0.1:{server.server_port}'
        with patch.object(self.script, 'CACHE', url), \
                patch.object(self.script.urllib.request, 'getproxies', return_value={}), \
                patch.object(self.script.time, 'sleep', sleeps.append):
            self.assertTrue(self.script.cached(hit_path))
            self.assertFalse(self.script.cached(miss_path))
            self.assertTrue(self.script.cached(hit_path))
            self.assertEqual(accepted[0], 1, 'keep-alive reuses a single TCP connection')
            # Server drops the idle/reused connection abruptly without sending headers;
            # client reconnects transparently without sleeping.
            drop_next[0] = True
            self.assertTrue(self.script.cached(hit_path))
            self.assertEqual(accepted[0], 2)
            self.assertEqual(sleeps, [])


if __name__ == '__main__':
    unittest.main()
