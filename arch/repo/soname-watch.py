#!/usr/bin/env python3
"""Compare build-manifest.json to a mirror snapshot or offline upstream JSON.

Offline format: {"versions":{"qt6-base":"6.10.1-1"}, "sonames":["libQt6Core.so.6"],
"hyprlandBuildId":"..."}. Use --installed to check local files of the matching
installed package versions. Live checks read the core and extra file databases
and, for titlebars, the matching Hyprland package. They never install packages.
"""
import argparse
import json
from pathlib import Path
import re
import runpy
import subprocess
import sys
import tarfile
import tempfile
import urllib.request

sys.dont_write_bytecode = True
builder = runpy.run_path(str(Path(__file__).with_name('build-repo')))
from cybexos.common import Failure, parse  # noqa: E402


def python_minor(version):
    match = re.match(r'(?:\d+:)?(\d+\.\d+)', version)
    if not match:
        raise Failure(f'Invalid Python version {version}')
    return match[1]


def compare(packages, upstream):
    available = set(upstream['sonames'])
    versions = upstream['versions']
    for item in packages.values():
        available.update(item.get('libraries', []))
    rebuild = []
    for item in packages.values():
        reasons = []
        for lib in sorted(set(item['needed']) - available):
            reasons.append(f'missing SONAME {lib}')
        for name, old in sorted(item['versions'].items()):
            new = versions.get(name)
            if name == 'python' and new:
                old, new = python_minor(old), python_minor(new)
            if new != old:
                reasons.append(f'{name}: {old} -> {new or "missing"}')
        if 'hyprlandBuildId' in item:
            old, new = item['hyprlandBuildId'], upstream.get('hyprlandBuildId')
            if new != old:
                reasons.append(f'Hyprland Build ID: {old} -> {new or "missing"}')
        if reasons:
            rebuild.append({'pkgname': item['pkgname'], 'reasons': reasons})
    return {'rebuild': sorted(rebuild, key=lambda row: row['pkgname'])}


def mirror_package_id(base, package):
    filename = package['FILENAME']
    if not re.fullmatch(r'hyprland-[\w.+:@~-]+-x86_64\.pkg\.tar\.zst', filename):
        raise Failure('Invalid Hyprland package filename')
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / filename
        with urllib.request.urlopen(f'{base}/{filename}', timeout=90) as response:
            with path.open('wb') as out:
                while chunk := response.read(1024 * 1024):
                    out.write(chunk)
        if builder['digest'](path) != package['SHA256SUM']:
            raise Failure('Hyprland package disagrees with mirror metadata')
        with builder['archive'](path) as tar:
            for member in tar:
                if member.name.removeprefix('./') == 'usr/bin/Hyprland' and member.isfile():
                    build_id = builder['elf_info'](tar.extractfile(member))[1]
                    if build_id:
                        return build_id
    raise Failure('Missing Hyprland Build ID in mirror package')


def mirror_metadata(mirror, packages):
    if not mirror.startswith('https://'):
        raise Failure('Use an HTTPS Arch mirror')
    needed = {lib for item in packages.values() for lib in item['needed']}
    versions, sonames, hyprland = {}, set(), None
    for repo in ('core', 'extra'):
        base = f'{mirror.rstrip("/")}/{repo}/os/x86_64'
        with (urllib.request.urlopen(f'{base}/{repo}.files', timeout=90) as response,
              tarfile.open(fileobj=response, mode='r|*') as tar):
            for member in tar:
                if not member.isfile():
                    continue
                if member.name.endswith('/desc'):
                    data = tar.extractfile(member).read().decode()
                    fields = dict(re.findall(r'^%(\w+)%\n([^\n]+)', data, re.MULTILINE))
                    name = fields['NAME']
                    versions.setdefault(name, fields['VERSION'])
                    if name == 'hyprland':
                        hyprland = base, fields
                elif member.name.endswith('/files'):
                    for path in tar.extractfile(member):
                        cleaned = path.rstrip()
                        # Only top-level /usr/lib/<soname> satisfies dynamic linker DT_NEEDED;
                        # private shared objects under /usr/lib/<pkg>/... must not mask drops.
                        if cleaned.startswith(b'usr/lib/') and cleaned.count(b'/') == 2 and b'.so' in cleaned:
                            lib = cleaned.rsplit(b'/', 1)[-1].decode()
                            if lib in needed:
                                sonames.add(lib)
    upstream = {'versions': versions, 'sonames': sonames}
    if hyprland and any('hyprlandBuildId' in item for item in packages.values()):
        upstream['hyprlandBuildId'] = mirror_package_id(*hyprland)
    return upstream


def installed(packages):
    """Keep the original private ABI baseline, but rescan installed ELF objects."""
    local = dict(line.split() for line in subprocess.check_output(
        ['pacman', '-Q'], text=True).splitlines())
    selected = {}
    for filename, item in packages.items():
        name = item['pkgname']
        if name not in local:
            continue
        if local[name] != item['pkgver']:
            raise Failure(f'Provide build metadata for installed {name} {local[name]}')
        needed = set()
        paths = subprocess.check_output(['pacman', '-Qlq', name], text=True)
        for line in paths.splitlines():
            path = Path(line)
            if path.is_file() and not path.is_symlink():
                with path.open('rb') as stream:
                    prefix = stream.read(4)
                    if prefix == b'\x7fELF':
                        needed.update(builder['elf_info'](stream, prefix)[0])
        selected[filename] = item | {'needed': sorted(needed)}
    return selected


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('manifest', type=Path)
    parser.add_argument('--installed', action='store_true')
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument('--upstream', type=Path)
    source.add_argument('--mirror', help='HTTPS mirror root, preferably a dated snapshot')
    args = parser.parse_args()
    packages = parse(args.manifest.read_bytes())['packages']
    if args.installed:
        packages = installed(packages)
    upstream = (parse(args.upstream.read_bytes()) if args.upstream
                else mirror_metadata(args.mirror, packages))
    print(json.dumps(compare(packages, upstream), indent=2))


if __name__ == '__main__':
    try:
        main()
    except (Failure, KeyError, ValueError, OSError, tarfile.TarError,
            subprocess.SubprocessError) as error:
        sys.exit(f'soname-watch: {error}')
