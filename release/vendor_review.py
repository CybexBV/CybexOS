"""Prepare and test one report-only Qt package in a clean, disposable checkout."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / 'lifecycle'), str(ROOT / 'release')]
from cybexos import app_pins  # noqa: E402
from maintenance import upstream_change  # noqa: E402

APPS = ('folio', 'omawrite')
SPLIT = ('plugins', 'media', 'fileops')
SUITES = (*SPLIT, 'ui', 'places_disks', 'theme_chooser', 'i18n')


def once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f'Expected exactly one occurrence of {old!r}. Review the recipe.')
    return text.replace(old, new)


def source_text(tree, path):
    file = tree / path
    if file.resolve() != file or not file.is_file() or file.stat().st_size > 2 << 20:
        raise ValueError(f'Unexpected upstream file {path}')
    return file.read_text()


def folio_split(revision):
    def split(files):
        return (files.get('tests/folio_tests.cpp', {}).get('status') == 'removed' and
                all(files.get(f'tests/test_{name}.cpp', {}).get('status') == 'added' for name in SUITES))

    return upstream_change('omacom/folio', revision, 'tests/folio_tests.cpp', split)


def adapt_folio(recipe, tree):
    """Recognise Folio's split into CTest executables. Never drop a patch or test."""
    old = 'tests/folio_tests.cpp'
    if old not in recipe or (tree / old).exists():
        return recipe, []
    cmake = source_text(tree, 'CMakeLists.txt')
    for name in SUITES:
        path = f'tests/test_{name}.cpp'
        if cmake.count(f'folio_add_test(NAME test_{name} SOURCES {path})') != 1:
            raise ValueError(f'Unrecognised Folio test layout for {path}')
    anchors = {
        'plugins': [r'{{"localsend", "#!/bin/sh\n"}}', 'QStringList({"localsend", "--headless", "send"})'],
        'media': ['/bin/cp', '/bin/true', '/bin/false'],
        'fileops': ['i < 20000; ++i)\n            write(big.filePath'],
    }
    if recipe.count(old) != len(anchors):
        raise ValueError('Unexpected Folio patch count')
    notes = []
    for name, patterns in anchors.items():
        path = f'tests/test_{name}.cpp'
        text = source_text(tree, path)
        for pattern in patterns:
            if pattern not in text or (name != 'media' and text.count(pattern) != 1):
                raise ValueError(f'Upstream changed the patch target in {path} for {pattern!r}')
        recipe = recipe.replace(old, path, 1)
        notes.append(f'Matched the patch from `{old}` in `{path}`.')
    # The plugin suite needs two real, trusted absolute executables. On a
    # multi-user Nix store /nix/store is writable by the build group. Keep
    # every permission check and supply the same binaries under the private
    # build directory. This only changes PATH while running the tests.
    commands = '''# Folio checks every ancestor of absolute commands. The Nix store
    # can be group writable. Give the plugin tests private copies.
    install -Dm755 -t "$TMPDIR/commands" ${coreutils}/bin/{env,true}
    export PATH="$TMPDIR/commands:$PATH"
    ctest --output-on-failure --no-tests=error'''
    recipe = once(recipe, './folio_tests', commands)
    notes.append('Run all registered tests with private copies of coreutils env and true for the plugin checks.')
    recipe = once(recipe, 'Run the suite directly: ctest hides its output.', 'Run every registered CTest suite.')
    return recipe, notes


def output(*args, timeout=300):
    return subprocess.check_output(args, text=True, timeout=timeout).removesuffix('\n')


def prepare(name, version, recipe):
    app = app_pins.APPS[name]
    if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version):
        raise ValueError('Unexpected release version')
    before, = re.findall(r'\bversion = "([0-9.]+)";', recipe)
    if app_pins.version_key(version) <= app_pins.version_key(before):
        raise ValueError('Expected a newer release')
    revision = app_pins.resolve_git_tag(app.repository, 'v' + version, output)
    url = f'https://codeload.github.com/{app.repository}/tar.gz/{revision}'
    unpack = ['--unpack'] if name == 'folio' else []
    fetched = json.loads(output('nix', 'store', 'prefetch-file', '--json', *unpack, url))
    digest = fetched['hash']
    if not app_pins.SRI.fullmatch(digest):
        raise ValueError('Invalid source hash')
    old_hash, = re.findall(r'hash = "(sha256-[^"]+)";', recipe)
    recipe = once(recipe, f'version = "{before}";', f'version = "{version}";')
    recipe = once(recipe, old_hash, digest)
    notes = []
    if name == 'folio':
        old_ref, = re.findall(r'(?:tag = "v\$\{default.version\}";|rev = "[a-f0-9]{40}";)', recipe)
        recipe = once(recipe, old_ref, f'rev = "{revision}";')
        recipe, notes = adapt_folio(recipe, Path(fetched['storePath']))
        if notes and (link := folio_split(revision)):
            notes.insert(0, f'[This commit split the original Folio test file into seven suites]({link}).')
    else:
        previous, = re.findall(r'https://codeload.github.com/omacom/omawrite/tar.gz/[0-9a-f]{40}', recipe)
        recipe = once(recipe, previous, url)
    return recipe, [
        f'[{name} {before} → {version}](https://github.com/{app.repository}/compare/v{before}...{revision})',
        f'Upstream commit `{revision}`, locally computed hash `{digest}`.', *notes,
    ]


def verify(name, work):
    subprocess.run([sys.executable, '-B', 'scripts/check-prebuilt'], check=True)
    subprocess.run(['nix', 'build', '--no-link', '-L', f'.#packages.x86_64-linux.{name}',
                    f'.#checks.x86_64-linux.{name}'], check=True)
    driver = output('nix', 'build', '-L', '--no-link', '--print-out-paths',
                    '.#checks.x86_64-linux.hyprland-pointer.driver', timeout=5400)
    with tempfile.TemporaryDirectory(dir=work, prefix='vr.') as short:
        subprocess.run([driver + '/bin/nixos-test-driver', '-o', short], cwd=short, check=True,
                       stdin=subprocess.DEVNULL, env=dict(os.environ, TMPDIR=short, XDG_RUNTIME_DIR=short),
                       timeout=900)


def review(name, version, work, destination):
    if name not in APPS or output('git', 'status', '--porcelain'):
        raise ValueError('Review needs a clean checkout')
    path = Path(f'nix/packages/{name}.nix')
    original = path.read_text()
    recipe, notes = prepare(name, version, original)
    notes.append('Cybex OS base commit `' + output('git', 'rev-parse', 'HEAD') + '`.')
    print('\n\n'.join(notes), flush=True)
    try:
        path.write_text(recipe)
        patch = output('git', 'diff', '--binary', '--', str(path))
        verify(name, work)
        if not patch or output('git', 'diff', '--binary') != patch or output('git', 'diff', '--cached'):
            raise ValueError('The verified changes differ from the planned patch')
        notes.append('Prebuilt check, package, upstream tests and the Hyprland desktop VM passed. '
                     'Review this patch on its base commit before landing. The normal release checks still apply.')
        destination.mkdir()
        (destination / 'review.md').write_text('\n\n'.join(notes) + '\n')
        (destination / f'{name}.patch').write_text(patch + '\n')
    finally:
        path.write_text(original)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', choices=APPS)
    parser.add_argument('version')
    parser.add_argument('--work', type=Path, required=True)
    parser.add_argument('--destination', type=Path, required=True)
    options = parser.parse_args()
    review(options.app, options.version, options.work, options.destination)
