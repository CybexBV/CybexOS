"""Static and hermetic checks of the Arch Linux packaging: arch/system, arch/packages,
arch/vendor and arch/hardware. Nothing here builds a package or touches the machine."""
import configparser
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import shutil
import stat
import subprocess
import tempfile
import unittest
from unittest import mock
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
ARCH = ROOT / 'arch'
SYSTEM = ARCH / 'system'
PACKAGES = ARCH / 'packages'
VENDOR = ARCH / 'vendor'
HARDWARE = ARCH / 'hardware'
GENERATOR = SYSTEM / 'generators/cybexos-boot-ordering-generator'
ALLOWLIST = json.loads((ARCH / 'repo/allowlist.json').read_text())

# Never built into [cybexos] or hosted on R2 (AGENTS.md).
VENDOR_ONLY = {
    'google-chrome', 'google-chrome-stable', '1password', 'spotify', 'chatgpt', 'chatgpt-desktop',
    'claude-code', 'claude-code-bin', 'ipu75xa-camera-bins', 'brave-origin', 'ardia',
    'ardia-nightly',
}
VENDOR_HOSTS = ('dl.google.com', 'downloads.1password.com', 'downloads.claude.ai',
                     'oaistatic.com', 'spotify.com', 'brave-browser/releases', 'ardia-browser/ardia/releases')
# Arch's own packages a [cybexos] package may never stand in for.
SHADOWED = {'hyprland', 'qt6-base', 'qt6-declarative', 'linux', 'systemd', 'pacman', 'aquamarine',
            'hyprutils', 'hyprlang', 'hyprcursor', 'hyprgraphics', 'quickshell-git'}
SCALARS = ('pkgname', 'pkgver', 'pkgrel', 'pkgdesc', 'url', 'epoch')
ARRAYS = ('arch', 'license', 'depends', 'makedepends', 'checkdepends', 'optdepends', 'provides',
          'conflicts', 'replaces', 'source', 'sha256sums', 'b2sums', 'backup', 'noextract', 'options')
RELATIONS = ('depends', 'makedepends', 'checkdepends', 'provides', 'conflicts', 'replaces')

READ_PKGBUILD = r'''
set -e
cd "$(dirname "$1")"
source "$1"
for name in ''' + ' '.join(SCALARS) + r'''; do
  printf 'S\x1f%s\x1f%s\0' "$name" "${!name-}"
done
for name in ''' + ' '.join(ARRAYS) + r'''; do
  if declare -p "$name" >/dev/null 2>&1; then
    eval "values=(\"\${${name}[@]}\")"
    printf 'A\x1f%s\0' "$name"
    for value in "${values[@]}"; do printf 'V\x1f%s\x1f%s\0' "$name" "$value"; done
  fi
done
for name in prepare build check package; do
  if declare -F "$name" >/dev/null; then printf 'F\x1f%s\0' "$name"; fi
done
'''


def read_pkgbuild(path, env=None):
    """The PKGBUILD's variables, as bash sees them after sourcing it (with `env` added)."""
    out = subprocess.run(['bash', '--noprofile', '--norc', '-c', READ_PKGBUILD, 'read', str(path)],
                         check=True, capture_output=True,
                         env={'PATH': os.environ.get('PATH', '/usr/bin:/bin'), **(env or {})}).stdout
    info = {'functions': set()}
    for record in out.decode().split('\0'):
        if not record:
            continue
        kind, *rest = record.split('\x1f')
        if kind == 'S':
            info[rest[0]] = rest[1]
        elif kind == 'A':
            info[rest[0]] = []
        elif kind == 'V':
            info[rest[0]].append(rest[1])
        else:
            info['functions'].add(rest[0])
    return info


def recipes():
    return sorted(p.parent for p in PACKAGES.glob('*/PKGBUILD'))


def bare_name(relation):
    return re.split('[<>=:]', relation, maxsplit=1)[0].strip()


def shell_files():
    """Every shell script under arch/: PKGBUILDs, .install files and #!/bin/sh-style programs."""
    files = []
    for path in sorted(ARCH.rglob('*')):
        if not path.is_file() or path.is_symlink() or 'repo' in path.relative_to(ARCH).parts[:1]:
            continue
        if path.name == 'PKGBUILD' or path.suffix == '.install':
            files.append(path)
            continue
        with path.open('rb') as stream:
            head = stream.readline()
        if re.match(rb'#!\s*(/usr)?/bin/(env )?(ba)?sh\b', head) or head.startswith(b'#!@bash@'):
            files.append(path)
    return files


def python_files():
    files = [Path(__file__)]
    for path in sorted(ARCH.rglob('*')):
        if not path.is_file() or 'repo' in path.relative_to(ARCH).parts[:1]:
            continue
        if path.suffix == '.py':
            files.append(path)
            continue
        with path.open('rb') as stream:
            if re.match(rb'#!\s*\S*python3?\b', stream.readline()):
                files.append(path)
    return files


def ruff():
    found = os.environ.get('RUFF') or shutil.which('ruff')
    if found:
        return found
    candidates = sorted(Path('/nix/store').glob('*-ruff-*/bin/ruff')) if Path('/nix/store').is_dir() else []
    return str(candidates[-1]) if candidates else None


def write(path, text, mode=0o644):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    path.chmod(mode)
    return path


class PackageRecipes(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.info = {recipe.name: read_pkgbuild(recipe / 'PKGBUILD') for recipe in recipes()}

    def test_every_recipe_is_listed_and_named_after_its_folder(self):
        allowed, forbidden = set(ALLOWLIST['allowedPackages']), set(ALLOWLIST['forbiddenPackages'])
        self.assertGreaterEqual(len(self.info), 30)
        for name, info in self.info.items():
            with self.subTest(name):
                self.assertEqual(info['pkgname'], name)
                self.assertIn(name, allowed)
                self.assertNotIn(name, forbidden | VENDOR_ONLY)

    def test_metadata(self):
        for name, info in self.info.items():
            with self.subTest(name):
                self.assertRegex(info['pkgver'], r'^[A-Za-z0-9._+~]+$')
                self.assertRegex(info['pkgrel'], r'^[1-9][0-9]*$')
                self.assertTrue(info.get('pkgdesc'))
                self.assertTrue(info.get('url', '').startswith('https://'))
                self.assertTrue(info.get('arch'))
                self.assertLessEqual(set(info['arch']), {'any', 'x86_64'})
                self.assertTrue(info.get('license'))
                if 'build' in info['functions']:
                    self.assertIn('package', info['functions'])

    def test_cybexos_packages_build_from_the_release_tag(self):
        for name, info in self.info.items():
            for source in info.get('source', []):
                if 'github.com/CybexBV/CybexOS' in source:
                    with self.subTest(name):
                        self.assertTrue(source.endswith('#tag=v${pkgver}') or source.endswith('#tag=v1.0.71')
                                        or re.search(r'#tag=v\d+\.\d+\.\d+$', source), source)

    def test_ci_builds_the_checked_out_commit_instead_of_the_tag(self):
        # arch/repo/build-repo --local-source sets CYBEXOS_LOCAL_SOURCE (arch.yml); releases leave it unset.
        local = {'CYBEXOS_LOCAL_SOURCE': '/src'}
        cybexos = {name for name, info in self.info.items()
                   if any('github.com/CybexBV/CybexOS' in source for source in info.get('source', []))}
        self.assertGreaterEqual(len(cybexos), 15)
        self.assertIn('cybexos-titlebars', cybexos)
        for name in sorted(cybexos):
            release, checkout = self.info[name], read_pkgbuild(PACKAGES / name / 'PKGBUILD', local)
            with self.subTest(name):
                self.assertEqual(len(checkout['source']), len(release['source']))
                changed = [(a, b) for a, b in zip(release['source'], checkout['source']) if a != b]
                self.assertEqual(len(changed), 1, changed)
                tag, commit = changed[0]
                self.assertRegex(tag, r'^CybexOS::git\+https://github\.com/CybexBV/CybexOS\.git#tag=v[0-9.]+$')
                self.assertEqual(commit, 'CybexOS::git+file:///src')
                self.assertEqual(checkout['sha256sums'], release['sha256sums'])
                # Nothing else about the package changes with the source.
                for key in ('pkgname', 'pkgver', 'pkgrel', 'depends', 'makedepends'):
                    self.assertEqual(checkout.get(key), release.get(key), key)
        # An empty value is a release build.
        empty = read_pkgbuild(PACKAGES / 'cybexos-system/PKGBUILD', {'CYBEXOS_LOCAL_SOURCE': ''})
        self.assertEqual(empty['source'], self.info['cybexos-system']['source'])

    def test_login_screen_and_lifecycle_wrappers(self):
        # SDDM's Wayland greeter (DisplayServer=wayland) needs its compositor.
        self.assertIn('weston', self.info['cybexos-sddm-theme']['depends'])
        # Root's tools never read the caller's ~/.local site-packages.
        text = (PACKAGES / 'cybexos-lifecycle/PKGBUILD').read_text()
        self.assertIn('exec /usr/bin/python3 -s /usr/lib/cybexos/bin/$name', text)
        self.assertNotRegex(text, r'exec /usr/bin/python3 (?!-s )')
        # Software Update's unprivileged check runs pacman through fakeroot.
        self.assertIn('fakeroot', self.info['cybexos-lifecycle']['depends'])

    def test_every_python_program_a_package_installs_ignores_user_site_packages(self):
        # Each /usr/bin/python3 a recipe writes (a wrapper's exec, a rewritten
        # shebang) and each Python program arch/ ships runs with -s, -I or -S.
        isolated = r'/usr/bin/python3 -[A-Za-z]*[sIS][A-Za-z]*\b'
        found = {}
        for recipe in recipes():
            text = (recipe / 'PKGBUILD').read_text()
            for line in text.splitlines():
                if line.lstrip().startswith('#') or not re.search(r'/usr/bin/python3\b', line):
                    continue
                found.setdefault(recipe.name, []).append(line)
                with self.subTest(recipe=recipe.name, line=line.strip()):
                    self.assertRegex(line, isolated)
        for name in ('cybexos-lifecycle', 'cybexos-assistant', 'cybexos-password', 'cybexos-lid-guard',
                     'cybexos-encryption-check'):
            self.assertIn(name, found, f'{name} writes no python3 wrapper the check can see')
        text = (PACKAGES / 'cybexos-assistant/PKGBUILD').read_text()
        self.assertIn('exec /usr/bin/python3 -s -m cybexos_assistant "$@"', text)
        self.assertIn('exec /usr/bin/python3 -s /usr/lib/cybexos/cybexos-password.py "$@"',
                      (PACKAGES / 'cybexos-password/PKGBUILD').read_text())
        self.assertIn("sed -i '1s|^#!.*$|#!/usr/bin/python3 -s|'", (PACKAGES / 'cybexos-lid-guard/PKGBUILD').read_text())
        for path in python_files()[1:]:
            if 'tests' in path.relative_to(ARCH).parts:
                continue
            with path.open() as stream:
                head = stream.readline()
            if head.startswith('#!'):
                with self.subTest(program=str(path.relative_to(ARCH))):
                    self.assertRegex(head, isolated)

    def test_sources_are_pinned(self):
        for name, info in self.info.items():
            sources, sums = info.get('source', []), info.get('sha256sums', [])
            with self.subTest(name):
                self.assertEqual(len(sources), len(sums))
            for source, checksum in zip(sources, sums):
                with self.subTest(name, source=source):
                    url = source.split('::', 1)[-1]
                    if url.startswith('git+'):
                        # Git's own hash pins the tree: an exact commit, or a Cybex OS release tag.
                        self.assertRegex(url, r'#(commit=[0-9a-f]{40}|tag=v\$\{pkgver\}|tag=v[0-9.]+)$')
                        self.assertEqual(checksum, 'SKIP')
                    elif '://' in url:
                        self.assertTrue(url.startswith('https://'), url)
                        self.assertRegex(checksum, r'^[0-9a-f]{64}$')
                    else:
                        local = PACKAGES / name / url
                        if name == 'cybexos-keyring':
                            # The release keys are added offline; until then the build
                            # fails on purpose (its README).
                            self.assertEqual(checksum, 'SKIP')
                            continue
                        self.assertTrue(local.is_file(), f'{local} is missing')
                        self.assertEqual(hashlib.sha256(local.read_bytes()).hexdigest(), checksum)

    def test_no_proprietary_package_or_download(self):
        for name, info in self.info.items():
            text = (PACKAGES / name / 'PKGBUILD').read_text()
            with self.subTest(name):
                for key in (*RELATIONS, 'optdepends'):
                    names = {bare_name(r) for r in info.get(key, [])}
                    self.assertFalse(names & VENDOR_ONLY, f'{key}: {names & VENDOR_ONLY}')
                for source in info.get('source', []):
                    self.assertFalse(any(h in source for h in VENDOR_HOSTS), source)
                for host in VENDOR_HOSTS:
                    self.assertNotIn(host, text)
        for path in PACKAGES.rglob('*'):
            self.assertFalse(path.suffix in ('.deb', '.AppImage', '.rpm') and path.is_file(), path)

    def test_no_qt_or_hyprland_pin_and_no_shadowing(self):
        for name, info in self.info.items():
            with self.subTest(name):
                for key in RELATIONS:
                    for relation in info.get(key, []):
                        self.assertNotRegex(relation, r'^qt6-base\s*=')
                        self.assertNotRegex(relation, r'^hyprland\s*[=<]')
                        self.assertNotRegex(relation, r'^qt6-[a-z]+\s*[=<]')
                for key in ('provides', 'conflicts', 'replaces'):
                    self.assertFalse({bare_name(r) for r in info.get(key, [])} & SHADOWED)
                self.assertNotRegex((PACKAGES / name / 'PKGBUILD').read_text(), r"qt6-base=")

    def test_no_precompiled_qml_bytecode(self):
        for name in self.info:
            text = (PACKAGES / name / 'PKGBUILD').read_text()
            with self.subTest(name):
                self.assertNotIn('qmlcachegen', text)
                self.assertNotIn('--only-bytecode', text)
        desktop = (PACKAGES / 'cybexos-desktop/PKGBUILD').read_text()
        self.assertRegex(desktop, r"-name '\*\.qmlc' -o -name '\*\.jsc'")
        self.assertEqual([p for p in ARCH.rglob('*') if p.suffix in ('.qmlc', '.jsc')], [])

    def test_titlebars_record_the_hyprland_build_id(self):
        info = self.info['cybexos-titlebars']
        text = (PACKAGES / 'cybexos-titlebars/PKGBUILD').read_text()
        self.assertIn('hyprland', info['depends'])
        self.assertIn('-DCYBEXOS_HYPRLAND_BUILD_ID=', text)
        self.assertIn("printf 'CYBEXOS_HYPRLAND_BUILD_ID=%s\\n'", text)
        self.assertIn('/usr/lib/cybexos/titlebars.build-id', text)
        self.assertIn('readelf -n /usr/bin/Hyprland', text)
        self.assertIn('titlebars-native-057.patch', text)

    def test_gpl_packages_carry_their_source(self):
        for name, info in self.info.items():
            if any(lic.startswith(('GPL', 'AGPL', 'LGPL')) for lic in info['license']):
                with self.subTest(name):
                    self.assertIn(name, ALLOWLIST['gplCorrespondingSource'])
        for name in ALLOWLIST['gplCorrespondingSource']:
            self.assertTrue(self.info[name]['source'])

    def test_vendored_copies_match_the_nix_sources(self):
        pairs = [(PACKAGES / 'omasnap/omarchy-notification-send.in', ROOT / 'nix/packages/omasnap-notify.sh'),
                 (PACKAGES / 'mdview/Cargo.lock.expected', ROOT / 'nix/packages/mdview-Cargo.lock')]
        for patch in sorted((ROOT / 'nix/patches/voxtype').glob('*.patch')):
            pairs.append((PACKAGES / 'voxtype-cybexos' / patch.name, patch))
        self.assertEqual(len(pairs), 7)
        for copy, original in pairs:
            with self.subTest(copy.name):
                self.assertEqual(copy.read_bytes(), original.read_bytes())

    def test_voxtype_keeps_the_nixos_build(self):
        text = (PACKAGES / 'voxtype-cybexos/PKGBUILD').read_text()
        for flag in ('GGML_AVX2=ON', 'GGML_FMA=ON', 'GGML_F16C=ON', 'GGML_BMI2=ON', 'gpu-vulkan',
                     'parakeet-load-dynamic', 'ORT_DYLIB_PATH=/usr/lib/libonnxruntime.so'):
            self.assertIn(flag, text)
        unit = (PACKAGES / 'voxtype-cybexos/voxtype.service').read_text()
        for feature in ('sse4_2', 'avx', 'avx2', 'f16c', 'bmi2'):
            self.assertIn(f'ConditionCPUFeature={feature}\n', unit)

    def test_codex_config_matches_nixos(self):
        config = (PACKAGES / 'codex/config.toml').read_text()
        nix = (ROOT / 'nix/modules/applications.nix').read_text()
        for line in ('check_for_update_on_startup = false', '[features]', 'daemon_auto_start = false'):
            self.assertIn(line + '\n', config)
            self.assertIn(line, nix)

    def test_fonts_follow_desktop_fonts_json(self):
        info = self.info['cybexos-fonts']
        sources = dict(zip(info['source'], info['sha256sums']))
        urls = {s.split('::', 1)[1]: c for s, c in sources.items() if '::' in s}
        catalogue = json.loads((ROOT / 'desktop/fonts.json').read_text())['files']
        for font in catalogue:
            with self.subTest(font['name']):
                self.assertEqual(urls.get(font['url']), font['checksum'].removeprefix('sha256:'))
                # Identical licence texts are fetched once.
                self.assertIn(font['license_checksum'].removeprefix('sha256:'), info['sha256sums'])
                self.assertIn(f"{font['filename']}::{font['url']}", sources)

    def test_feature_and_hardware_packages(self):
        for name in ALLOWLIST['allowedPackages']:
            if name.startswith('cybexos-feature-'):
                self.assertIn(name, self.info)
        self.assertIn('steam', self.info['cybexos-feature-steam']['depends'])
        self.assertIn('nvidia-open-dkms', self.info['cybexos-hardware-nvidia-open']['depends'])
        environment = (SYSTEM / 'environment.d/90-cybexos.conf').read_text()
        for flag in ('CYBEXOS_ASSISTANT=0', 'CYBEXOS_DEVELOPER_TOOLS=0', 'CYBEXOS_PROPRIETARY_APPS=0'):
            self.assertIn(flag + '\n', environment)
        self.assertIn('CYBEXOS_DEVELOPER_TOOLS=1', (PACKAGES / 'cybexos-feature-developer/PKGBUILD').read_text())
        self.assertIn('CYBEXOS_ASSISTANT=1', (PACKAGES / 'cybexos-assistant/PKGBUILD').read_text())
        # Upstream hypridle.service orders After=graphical-session.target while
        # hyprland-session.target orders Before=graphical-session.target; the
        # drop-in must set After=hyprland-session.target to avoid a cycle.
        hypridle_dropin = (SYSTEM / 'systemd/user/hypridle.service.d/90-cybexos.conf').read_text()
        self.assertIn('PartOf=hyprland-session.target\n', hypridle_dropin)
        self.assertIn('After=hyprland-session.target\n', hypridle_dropin)


class Pacman(unittest.TestCase):
    def test_repository_order_and_database_path(self):
        text = (SYSTEM / 'pacman/pacman.conf.template').read_text()
        sections = re.findall(r'^\[([^\]]+)\]', text, re.M)
        self.assertEqual(sections[0], 'options')
        self.assertLess(sections.index('core'), sections.index('extra'))
        self.assertGreater(sections.index('cybexos'), sections.index('core'))
        self.assertGreater(sections.index('cybexos'), sections.index('extra'))
        self.assertEqual(sections[-1], 'cybexos')
        self.assertRegex(text, r'(?m)^DBPath\s*=\s*/usr/lib/sysimage/pacman\s*$')
        cybexos = text.split('[cybexos]', 1)[1]
        self.assertRegex(cybexos, r'(?m)^SigLevel\s*=\s*Required DatabaseRequired\s*$')
        self.assertRegex(cybexos, r'(?m)^Server\s*=\s*https://download\.cybex\.net/arch/stable/x86_64\s*$')
        options = re.split(r'(?m)^\[core\]$', text, maxsplit=1)[0]
        self.assertRegex(options, r'(?m)^DownloadUser\s*=\s*alpm\s*$')
        self.assertNotRegex(text, r'(?m)^\s*(IgnorePkg|HoldPkg)\s*=.*\b(qt6-base|hyprland)\b')

    def test_hooks(self):
        hooks = sorted([*(SYSTEM / 'pacman/hooks').glob('*.hook'), *(HARDWARE / 'pacman').glob('*.hook')])
        self.assertEqual(len(hooks), 4)
        for hook in hooks:
            with self.subTest(hook.name):
                parser = configparser.ConfigParser(strict=False, interpolation=None, allow_no_value=True)
                parser.optionxform = str
                text = hook.read_text()
                parser.read_string(re.sub(r'(?m)^(Target|Operation|Depends) = ', lambda m: f'{m[1]}_{m.start()} = ', text))
                action = parser['Action']
                self.assertIn(action['When'], ('PreTransaction', 'PostTransaction'))
                self.assertTrue(action['Exec'].startswith('/usr/lib/cybexos/'))
                if re.search(r'(?m)^AbortOnFail\s*$', text):
                    self.assertEqual(action['When'], 'PreTransaction')
        guard = (SYSTEM / 'pacman/hooks/95-cybexos-unmanaged-pacman.hook').read_text()
        self.assertIn('Target = *', guard)
        self.assertIn('AbortOnFail', guard)

    def test_pacman_guard_blocks_empty_and_dangling_pending(self):
        script = SYSTEM / 'bin/cybexos-pacman-guard'
        with tempfile.TemporaryDirectory() as tmp:
            state = Path(tmp) / 'state'
            state.mkdir()
            env = {k: v for k, v in os.environ.items() if not k.startswith('CYBEXOS_')}
            env['CYBEXOS_STATE_DIR'] = str(state)

            # Empty (0-byte) pending.json fails closed!
            (state / 'pending.json').write_bytes(b'')
            res_empty = subprocess.run([str(script)], env=env, capture_output=True, text=True)
            self.assertEqual(res_empty.returncode, 1)
            (state / 'pending.json').unlink()

            # Dangling symlink pending.json fails closed!
            os.symlink(state / 'nonexistent', state / 'pending.json')
            res_link = subprocess.run([str(script)], env=env, capture_output=True, text=True)
            self.assertEqual(res_link.returncode, 1)

            # Explicit override allows proceeding.
            res_allow = subprocess.run(
                [str(script)], env=env | {'CYBEXOS_ALLOW_PACMAN': '1'},
                capture_output=True, text=True,
            )
            self.assertEqual(res_allow.returncode, 0)
            (state / 'pending.json').unlink()

            # Stray or dangling arch-boot-journal.json fails closed!
            os.symlink(state / 'nonexistent-journal', state / 'arch-boot-journal.json')
            res_journal = subprocess.run([str(script)], env=env, capture_output=True, text=True)
            self.assertEqual(res_journal.returncode, 1)
            (state / 'arch-boot-journal.json').unlink()

            # recovery-failed, empty, corrupt, duplicate-key, non-dict, and dangling status.json fail closed!
            for label, content in (
                ('recovery-failed', '{"state": "recovery-failed"}\n'),
                ('duplicate-keys', '{"state": "recovery-failed", "state": "idle"}\n'),
                ('empty', ''),
                ('corrupt', '{corrupt'),
                ('non-dict', '[]\n'),
            ):
                with self.subTest(status_case=label):
                    (state / 'status.json').write_text(content)
                    res_bad = subprocess.run([str(script)], env=env, capture_output=True, text=True)
                    self.assertEqual(res_bad.returncode, 1)
            (state / 'status.json').unlink()
            os.symlink(state / 'missing-status', state / 'status.json')
            res_dangling_st = subprocess.run([str(script)], env=env, capture_output=True, text=True)
            self.assertEqual(res_dangling_st.returncode, 1)
            (state / 'status.json').unlink()

            (state / 'status.json').write_text('{"state": "idle"}\n')
            res_idle = subprocess.run([str(script)], env=env, capture_output=True, text=True)
            self.assertEqual(res_idle.returncode, 0)

            # Broken python3 (exit 127) falls back cleanly: allows valid idle status so pacman can
            # repair Python, while still blocking recovery-failed and malformed status framing!
            fake_bin = Path(tmp) / 'broken-py-bin'
            fake_bin.mkdir()
            fake_py = fake_bin / 'python3'
            fake_py.write_text('#!/bin/sh\nexit 127\n')
            fake_py.chmod(0o755)
            broken_env = env | {'PATH': f'{fake_bin}:{env.get("PATH", "")}'}
            res_broken_idle = subprocess.run([str(script)], env=broken_env, capture_output=True, text=True)
            self.assertEqual(res_broken_idle.returncode, 0)
            for label, content in (
                ('fallback-recovery-failed', '{"state": "recovery-failed"}\n'),
                ('fallback-corrupt', '{corrupt'),
                ('fallback-array', '[]\n'),
            ):
                with self.subTest(broken_py_case=label):
                    (state / 'status.json').write_text(content)
                    res_fb = subprocess.run([str(script)], env=broken_env, capture_output=True, text=True)
                    self.assertEqual(res_fb.returncode, 1)


class Generator(unittest.TestCase):
    SESSIONS = '''#  SPDX-License-Identifier: LGPL-2.1-or-later
#
#  This file is part of systemd.

[Unit]
Description=Permit User Sessions
Documentation=man:systemd-user-sessions.service(8)
After=remote-fs.target nss-user-lookup.target network.target home.mount
Before=shutdown.target
Conflicts=shutdown.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/lib/systemd/systemd-user-sessions start
ExecStop=/usr/lib/systemd/systemd-user-sessions stop
'''
    PPD = '''[Unit]
Description=Power Profiles daemon
After=multi-user.target display-manager.target

[Service]
Type=dbus
BusName=org.freedesktop.UPower.PowerProfiles
ExecStart=/usr/lib/power-profiles-daemon
Restart=on-failure
PrivateTmp=yes
ProtectSystem=strict

[Install]
WantedBy=graphical.target
Alias=dbus-org.freedesktop.UPower.PowerProfiles.service
'''
    PPD_NEWER = PPD.replace('After=multi-user.target display-manager.target\n', 'Before=multi-user.target\n')

    def setUp(self):
        self.tmp = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.vendor, self.admin, self.out = self.tmp / 'vendor', self.tmp / 'etc', self.tmp / 'run'
        self.vendor.mkdir()
        self.admin.mkdir()

    def generate(self, *args):
        env = {'PATH': os.environ.get('PATH', '/usr/bin:/bin'),
               'CYBEXOS_GENERATOR_UNIT_DIR': str(self.vendor),
               'CYBEXOS_GENERATOR_ETC_DIR': str(self.admin)}
        return subprocess.run(['sh', str(GENERATOR), *args], env=env, capture_output=True, text=True)

    def body(self, name):
        lines = (self.out / name).read_text().splitlines(keepends=True)
        self.assertTrue(lines[0].startswith('# Generated by cybexos-boot-ordering-generator'))
        return ''.join(lines[2:])

    def test_drops_network_and_boot_ordering(self):
        write(self.vendor / 'systemd-user-sessions.service', self.SESSIONS)
        write(self.vendor / 'power-profiles-daemon.service', self.PPD)
        result = self.generate(str(self.out))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.body('systemd-user-sessions.service'), self.SESSIONS.replace(
            'After=remote-fs.target nss-user-lookup.target network.target home.mount',
            'After=remote-fs.target nss-user-lookup.target home.mount'))
        self.assertEqual(self.body('power-profiles-daemon.service'),
                         self.PPD.replace('After=multi-user.target display-manager.target\n', ''))
        for name in ('systemd-user-sessions.service', 'power-profiles-daemon.service'):
            self.assertEqual(stat.S_IMODE((self.out / name).stat().st_mode), 0o644)
        self.assertEqual(sorted(p.name for p in self.out.iterdir()),
                         ['power-profiles-daemon.service', 'systemd-user-sessions.service'])

    def test_network_at_either_end_of_the_line(self):
        for line, expected in (('After=network.target remote-fs.target', 'After=remote-fs.target'),
                               ('After=remote-fs.target network.target', 'After=remote-fs.target')):
            with self.subTest(line):
                shutil.rmtree(self.out, ignore_errors=True)
                write(self.vendor / 'systemd-user-sessions.service',
                      self.SESSIONS.replace('After=remote-fs.target nss-user-lookup.target network.target home.mount', line))
                self.assertEqual(self.generate(str(self.out)).returncode, 0)
                self.assertIn(expected + '\n', self.body('systemd-user-sessions.service'))
                self.assertNotIn('network.target', self.body('systemd-user-sessions.service'))

    def test_leaves_changed_or_overridden_units_alone(self):
        # Upstream PPD without the ordering; a sessions unit that would lose remote-fs.
        write(self.vendor / 'power-profiles-daemon.service', self.PPD_NEWER)
        write(self.vendor / 'systemd-user-sessions.service',
              self.SESSIONS.replace('After=remote-fs.target nss-user-lookup.target network.target home.mount',
                                    'After=network.target'))
        result = self.generate(str(self.out))
        self.assertEqual(result.returncode, 0)
        self.assertEqual(list(self.out.iterdir()), [])
        self.assertIn('left as it is', result.stderr)
        self.assertIn('lost', result.stderr)
        # The administrator's own unit (or mask) wins.
        write(self.vendor / 'power-profiles-daemon.service', self.PPD)
        (self.admin / 'power-profiles-daemon.service').symlink_to('/dev/null')
        result = self.generate(str(self.out))
        self.assertFalse((self.out / 'power-profiles-daemon.service').exists())
        self.assertIn('leaving it to the administrator', result.stderr)

    def test_missing_units_and_missing_output(self):
        result = self.generate(str(self.out))
        self.assertEqual(result.returncode, 0)
        self.assertEqual(list(self.out.iterdir()), [])
        self.assertEqual(self.generate().returncode, 1)


class Scripts(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(self.enterContext(tempfile.TemporaryDirectory()))

    def run_script(self, path, *args, env=None):
        full = {'PATH': os.environ.get('PATH', '/usr/bin:/bin'),
                'TMPDIR': str(self.tmp), **(env or {})}
        return subprocess.run(['bash', str(path), *args], env=full, capture_output=True, text=True)

    def test_pacman_guard(self):
        guard, state = SYSTEM / 'bin/cybexos-pacman-guard', self.tmp / 'state'
        env = {'CYBEXOS_STATE_DIR': str(state)}
        self.assertEqual(self.run_script(guard, env=env).returncode, 0)
        state.mkdir()
        write(state / 'pending.json', '{"phase": "boot", "state": "awaiting-boot"}\n')
        self.assertEqual(self.run_script(guard, env=env).returncode, 1)
        self.assertEqual(self.run_script(guard, env={**env, 'CYBEXOS_ALLOW_PACMAN': '1'}).returncode, 0)
        self.assertEqual(self.run_script(guard, env={**env, 'CYBEXOS_STAGING': '1'}).returncode, 0)
        (state / 'pending.json').unlink()
        write(state / 'status.json', '{"state": "ready"}\n')
        self.assertEqual(self.run_script(guard, env=env).returncode, 0)
        stale = json.loads((state / 'staged-stale.json').read_text())
        self.assertEqual((stale['schema'], stale['reason']), (1, 'pacman'))

    def test_compile_qmlc(self):
        root = self.tmp / 'quickshell'
        for name in ('Main.qml', 'Common/Util.js', 'shell.qml', 'safe-mode/Safe.qml', 'scripts/x.qml',
                     'compat/Shim.qml'):
            write(root / name, 'import QtQuick\n')
        write(root / 'Gone.qmlc', 'old')
        compiler = write(self.tmp / 'qmlcachegen', '#!/bin/sh\n[ "$1" = --only-bytecode ] || exit 9\n'
                         'case $4 in *Util.js) exit 1 ;; esac\nprintf bytecode > "$3"\n', 0o755)
        env = {'CYBEXOS_QMLC_ROOT': str(root), 'CYBEXOS_QMLCACHEGEN': str(compiler)}
        result = self.run_script(SYSTEM / 'bin/cybexos-compile-qmlc', env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        compiled = sorted(str(p.relative_to(root)) for p in root.rglob('*.qmlc'))
        self.assertEqual(compiled, ['Main.qmlc'])
        self.assertIn('1 file(s) did not compile', result.stderr)
        self.assertEqual(self.run_script(SYSTEM / 'bin/cybexos-compile-qmlc', '--remove', env=env).returncode, 0)
        self.assertEqual(list(root.rglob('*.qmlc')), [])

    def test_lpmd_policy(self):
        policy = write(self.tmp / 'intel_lpmd_config_F6_M204.xml',
                       '<Config>\n<Mode>-1</Mode>\n<BalancedDef>-1</BalancedDef>\n'
                       '<PowersaverDef>-1</PowersaverDef>\n<PerformanceDef>-1</PerformanceDef>\n</Config>\n')
        script, env = HARDWARE / 'bin/cybexos-lpmd-policy', {'CYBEXOS_LPMD_DIR': str(self.tmp)}
        self.assertEqual(self.run_script(script, env=env).returncode, 0)
        text = policy.read_text()
        for line in ('<Mode>0</Mode>', '<BalancedDef>0</BalancedDef>', '<PowersaverDef>0</PowersaverDef>',
                     '<PerformanceDef>-1</PerformanceDef>'):
            self.assertIn(line, text)
        self.assertEqual(self.run_script(script, env=env).returncode, 0)
        self.assertEqual(policy.read_text(), text)
        changed = text.replace('<BalancedDef>0</BalancedDef>', '<BalancedDef>2</BalancedDef>')
        policy.write_text(changed.replace('<Mode>0</Mode>', '<Mode>-1</Mode>'))
        self.assertEqual(self.run_script(script, env=env).returncode, 1)

    def test_dkms_check_fails_closed(self):
        root, kernel = self.tmp / 'root', '7.3.9-arch1-1'
        write(root / f'usr/lib/modules/{kernel}/vmlinuz', '')
        write(root / 'usr/src/nvidia-620.85.02/dkms.conf', 'PACKAGE_NAME=nvidia\n')
        # Like dkms status -m NAME -v VERSION -k KERNEL: only that module's lines.
        dkms = write(self.tmp / 'dkms', '#!/bin/sh\n[ -f "$STATUS" ] && grep -F -- "$3/$5, $7," "$STATUS"\nexit 0\n', 0o755)
        status = self.tmp / 'status'
        env = {'CYBEXOS_DKMS_ROOT': str(root), 'CYBEXOS_DKMS': str(dkms), 'STATUS': str(status)}
        script = HARDWARE / 'bin/cybexos-dkms-check'
        failed = self.run_script(script, env=env)
        self.assertEqual(failed.returncode, 1)
        self.assertIn('not installed for kernel 7.3.9-arch1-1', failed.stderr)
        status.write_text(f'nvidia/620.85.02, {kernel}, x86_64: installed\n')
        self.assertEqual(self.run_script(script, env=env).returncode, 0)
        self.assertEqual(self.run_script(script, '--kernel', '7.4.0-arch1-1', env=env).returncode, 1)

    def test_dkms_check_reads_hyphenated_names_and_versions_from_dkms_conf(self):
        root, kernel = self.tmp / 'root', '7.3.9-arch1-1'
        write(root / f'usr/lib/modules/{kernel}/vmlinuz', '')
        # The folder is PACKAGE_NAME-PACKAGE_VERSION; both parts contain hyphens.
        write(root / 'usr/src/ipu7-drivers-2025.11-3/dkms.conf',
              '# IPU7 camera\nPACKAGE_NAME="ipu7-drivers"  # the module\nPACKAGE_VERSION=\'2025.11-3\'\n'
              'BUILT_MODULE_NAME[0]="intel-ipu7"\n')
        # A computed version: the folder still names it.
        write(root / 'usr/src/v4l2loopback-0.15.1-2/dkms.conf', 'PACKAGE_NAME=v4l2loopback\nPACKAGE_VERSION=$(cat VERSION)\n')
        dkms = write(self.tmp / 'dkms', '#!/bin/sh\n[ -f "$STATUS" ] && grep -F -- "$3/$5, $7," "$STATUS"\nexit 0\n', 0o755)
        status = self.tmp / 'status'
        env = {'CYBEXOS_DKMS_ROOT': str(root), 'CYBEXOS_DKMS': str(dkms), 'STATUS': str(status)}
        script = HARDWARE / 'bin/cybexos-dkms-check'
        failed = self.run_script(script, env=env)
        self.assertEqual(failed.returncode, 1)
        self.assertIn('ipu7-drivers 2025.11-3 is not installed for kernel 7.3.9-arch1-1', failed.stderr)
        self.assertIn('v4l2loopback 0.15.1-2 is not installed', failed.stderr)
        # Splitting the folder at its last hyphen would ask for ipu7-drivers-2025.11 version 3.
        status.write_text(f'ipu7-drivers-2025.11/3, {kernel}, x86_64: installed\n'
                          f'v4l2loopback-0.15.1/2, {kernel}, x86_64: installed\n')
        self.assertEqual(self.run_script(script, env=env).returncode, 1)
        status.write_text(f'ipu7-drivers/2025.11-3, {kernel}, x86_64: installed\n'
                          f'v4l2loopback/0.15.1-2, {kernel}, x86_64: installed\n')
        self.assertEqual(self.run_script(script, env=env).returncode, 0, self.run_script(script, env=env).stderr)
        # A dkms.conf that names neither part fails closed instead of guessing.
        write(root / 'usr/src/mystery-1-2/dkms.conf', 'PACKAGE_NAME=$NAME\nPACKAGE_VERSION=$VERSION\n')
        unknown = self.run_script(script, env=env)
        self.assertEqual(unknown.returncode, 1)
        self.assertIn('mystery-1-2/dkms.conf names no PACKAGE_NAME and PACKAGE_VERSION', unknown.stderr)


class Vendor(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tool = runpy.run_path(str(VENDOR / 'cybexos-vendor-install'))

    def test_browser_policy_leaves_password_extensions_to_each_account(self):
        policy = json.loads((SYSTEM / 'browser/policies.json').read_text())
        self.assertNotIn('ExtensionInstallForcelist', policy)
        self.assertEqual(set(policy['ExtensionSettings']), {'fcoeoabgfenejglbffodgkkbkcdhcgfn', 'hehggadaopoacecdllhhajmbjkdcmajg'})

    def test_native_onepassword_keeps_the_visible_launcher_and_browser_helper(self):
        recipe = self.tool['load_recipes']((VENDOR,))['1password']
        self.assertEqual(self.tool['package_version'](recipe), recipe['version'] + '-3')
        work = Path(self.enterContext(tempfile.TemporaryDirectory()))
        tree = work / 'tree'
        visible = 'usr/share/applications/com.onepassword.OnePassword.desktop'
        hidden = 'usr/share/applications/1password.desktop'
        write(tree / hidden, '[Desktop Entry]\nHidden=true\n')
        write(tree / visible, '[Desktop Entry]\nType=Application\nName=1Password\nExec=/opt/1Password/1password %U\n')
        for binary in ('1password', '1Password-BrowserSupport', 'chrome-sandbox', '1password-mcp', 'pam-mcp'):
            write(tree / 'opt/1Password' / binary, 'binary')
        write(tree / 'opt/1Password/com.1password.1Password.policy.tpl', '${POLICY_OWNERS}')
        layout = self.tool['lay_out']
        with mock.patch.dict(layout.__globals__, unpack_deb=lambda *_: tree):
            pkg = layout(recipe, None, work)
            self.assertEqual((pkg / visible).read_text(), (tree / visible).read_text())
            self.assertFalse((pkg / hidden).exists())
            host = json.loads((SYSTEM / 'browser/native-messaging/com.1password.1password.json').read_text())
            self.assertEqual(stat.S_IMODE((pkg / host['path'].lstrip('/')).stat().st_mode), 0o2755)
            self.assertIn('chgrp onepassword ' + host['path'], self.tool['install_script'](recipe))
            conf = pkg / 'usr/lib/sysusers.d/cybexos-vendor-1password.conf'
            self.assertEqual(conf.read_text(), 'g onepassword 59010 -\ng onepassword-mcp 59011 -\n')
            for helper in ('1password-mcp', 'pam-mcp'):
                self.assertEqual(stat.S_IMODE((pkg / 'opt/1Password' / helper).stat().st_mode), 0o2755)
            (tree / visible).unlink()
            missing = work / 'missing'
            missing.mkdir()
            with self.assertRaisesRegex(self.tool['Failure'], 'OnePassword.desktop is missing'):
                layout(recipe, None, missing)

    def test_fixed_group_ids_are_validated_across_recipes(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        recipe = json.loads((VENDOR / '1password.json').read_text())
        group = recipe['install']['groups'][0]
        for bad in (True, None, 999, 1000.0, '1500', 65534, 2**32 - 1):
            with self.subTest(gid=bad), self.assertRaisesRegex(self.tool['Failure'], 'invalid fixed GID'):
                group['gid'] = bad
                self.tool['check_recipe']('test', recipe)
        group['gid'] = 1000
        write(root / 'one.json', json.dumps(recipe))
        recipe['id'] = 'another'
        group['name'] = 'other'
        write(root / 'two.json', json.dumps(recipe))
        with self.assertRaisesRegex(self.tool['Failure'], 'GID 1000 already reserved'):
            self.tool['load_recipes']([root])

    def test_vendor_group_script_migrates_or_stops_before_touching_helpers(self):
        recipe = self.tool['load_recipes']([VENDOR])['1password']
        script = self.tool['install_script'](recipe)
        # Exercise the actual pacman script with no changes to host accounts.
        commands = r'''
getent() {
    case "$2" in
        59011) if [ "$COLLISION" = yes ]; then echo "other:x:59011:"; else return 2; fi ;;
        59010) return 2 ;;
        onepassword) echo "onepassword:x:$OLD:" ;;
        onepassword-mcp) echo "onepassword-mcp:x:59011:" ;;
    esac
}
systemd-sysusers() { echo "sysusers $*"; OLD=${OLD:-59010}; }
groupmod() { echo "move $*"; }
chgrp() { echo "group $*"; }
chmod() { echo "mode $*"; }
post_upgrade
'''
        for old in ('951', '1500', '59010', ''):
            result = subprocess.run(['bash', '-c', script + commands], env={**os.environ, 'OLD': old},
                                    text=True, capture_output=True, check=True)
            self.assertEqual('move -g 59010 onepassword\n' in result.stdout, old in ('951', '1500'))
            for group in recipe['install']['groups']:
                for path in group['setgid']:
                    self.assertIn(f"group {group['name']} /{path}\nmode 2755 /{path}\n", result.stdout)
        failed = subprocess.run(['bash', '-c', script + commands],
                                env={**os.environ, 'COLLISION': 'yes'}, text=True, capture_output=True)
        self.assertNotEqual(failed.returncode, 0)
        self.assertEqual(failed.stdout, '')
        self.assertIn('belongs to other', failed.stderr)
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        write(root / 'etc/group', 'other:x:59010:\n')
        with self.assertRaisesRegex(self.tool['Failure'], 'already belongs to other'):
            self.tool['check_groups'](root, recipe['install']['groups'])
        for group in recipe['install']['groups']:
            del group['gid']
        self.assertNotIn('groupmod', self.tool['install_script'](recipe))

    def test_ardia_keeps_the_browser_and_private_action_under_pacman(self):
        recipes = self.tool['load_recipes']((VENDOR,))
        recipe, nightly = recipes['ardia'], recipes['ardia-nightly']
        self.assertFalse(recipe['proprietary'])
        # Two channels, one set of install rules, and never both at once.
        self.assertEqual(nightly['install'], recipe['install'])
        self.assertEqual(nightly['package']['depends'], recipe['package']['depends'])
        for one, other in ((recipe, nightly), (nightly, recipe)):
            self.assertIn(f"conflict = {other['package']['name']}\n", self.tool['pkginfo'](one, ROOT / 'arch/vendor'))
        self.assertEqual(self.tool['package_version'](nightly | {'version': '0.2.53-nightly.9'}), '0.2.53nightly.9-1')
        work = Path(self.enterContext(tempfile.TemporaryDirectory()))

        def extract(*args):
            if args[:2] == ('bsdtar', '-xf') and args[2] == 'ardia.tar.xz':
                self.assertEqual(args, ('bsdtar', '-xf', 'ardia.tar.xz', '-C', str(work / 'pkg'),
                                        '--exclude=ardia/lib/ardia/chrome-sandbox',
                                        '--exclude=ardia/lib/ardia/libqt5_shim.so',
                                        '--exclude=ardia/lib/ardia/ardia-update-verify', '--',
                                        'ardia/lib', 'ardia/share/applications', 'ardia/share/icons',
                                        'ardia/share/polkit-1'))
                tree = work / 'pkg/ardia'
                write(tree / 'lib/ardia/ardia', 'binary')
                write(tree / 'lib/ardia/ardia-launch', 'if userns_ready || setuid_ready; then\n  exec "$browser" "$@"\nfi\n')
                removed = next(rule['from'] for rule in recipe['install']['substitute'] if 'polkit-1' in rule['files'][0])
                write(tree / 'share/polkit-1/actions/dev.ardia.linux.policy',
                      '<policyconfig>\n  <action id="dev.ardia.linux.reauthenticate">\n  </action>\n' + removed + '</policyconfig>\n')
                write(tree / f'lib/ardia/cli/ardia-cli-{recipe["version"]}-linux-x64.tar.gz', 'cli-tar')
                write(tree / 'share/icons/hicolor/256x256/apps/ardia.png', 'icon')
                write(tree / 'share/applications/ardia.desktop',
                      '[Desktop Entry]\nExec=ardia %U\nIcon=ardia\nStartupWMClass=ardia\n')
            else:
                dest = Path(args[args.index('-C') + 1])
                write(dest / 'bin/ardia', '#!/bin/sh\n', 0o755)

        layout = self.tool['lay_out']
        with mock.patch.dict(layout.__globals__, run=extract):
            pkg = layout(recipe, 'ardia.tar.xz', work)
        entry = configparser.ConfigParser(interpolation=None)
        entry.read(pkg / 'usr/share/applications/ardia.desktop')
        self.assertEqual(entry['Desktop Entry']['Exec'], '/usr/bin/ardia %U')
        self.assertEqual(entry['Desktop Entry']['Actions'], 'new-private-window;')
        self.assertEqual(entry['Desktop Action new-private-window']['Exec'], '/usr/bin/ardia --incognito')
        self.assertIn('exec /usr/lib/ardia/ardia-launch "$@"', (pkg / 'usr/bin/ardia').read_text())
        self.assertEqual(os.readlink(pkg / 'usr/bin/ardia-cli'), '/usr/lib/ardia-cli/current/bin/ardia')
        self.assertFalse((pkg / 'usr/lib/ardia/cli').exists())
        self.assertIn('echo managed', (pkg / 'usr/lib/ardia/ardia-update').read_text())
        # Neither pacman's nor Nix's own steps: updates come through Cybex OS.
        self.assertEqual((pkg / 'usr/lib/ardia/package-manager').read_text(), 'cybexos\n')
        self.assertIn('exec "$browser" --password-store=gnome-libsecret "$@"', (pkg / 'usr/lib/ardia/ardia-launch').read_text())
        policy = (pkg / 'usr/share/polkit-1/actions/dev.ardia.linux.policy').read_text()
        self.assertEqual(re.findall(r'action id="([^"]+)"', policy), ['dev.ardia.linux.reauthenticate'])
        self.assertNotIn('setuid', recipe['install'])
        profile = (pkg / 'etc/apparmor.d/cybexos.ardia').read_text()
        self.assertIn('profile ardia /usr/lib/ardia/ardia ', profile)
        self.assertIn('userns,', profile)

    def test_brave_and_chrome_vendor_recipes_use_wayland_icons_and_chromium_native_messaging(self):
        recipes = self.tool['load_recipes']((VENDOR,))
        chrome_args = recipes['chrome']['install']['wrappers'][0]['args']
        self.assertIn('--ozone-platform=wayland', chrome_args)
        self.assertIn('--enable-wayland-ime', chrome_args)
        brave = recipes['brave-origin']['install']
        file_paths = {entry['path'] for entry in brave['files']}
        self.assertIn('etc/chromium/native-messaging-hosts/com.1password.1password.json', file_paths)
        self.assertIn('etc/chromium/native-messaging-hosts/com.anthropic.claude_code_browser_extension.json', file_paths)
        self.assertNotIn('etc/brave/native-messaging-hosts/com.1password.1password.json', file_paths)
        self.assertEqual(brave['icons']['name'], 'brave-browser')
        self.assertIn('brave-origin', brave['icons'].get('aliases', []))
        self.assertIn(
            ['usr/share/gnome-control-center/default-apps/brave-origin.xml',
             'usr/share/gnome-control-center/default-apps/brave-browser.xml'],
            brave['renames'],
        )

    def test_recipes_are_pinned_and_never_built_into_the_repository(self):
        allowed = set(ALLOWLIST['allowedPackages'])
        forbidden = set(ALLOWLIST['forbiddenPackages'])
        recipes = self.tool['load_recipes']((VENDOR,))
        ids = {r['id'] for r in recipes.values()}
        self.assertEqual(ids, {'chrome', '1password', 'claude-code', 'brave-origin', 'chatgpt', 'ardia', 'ardia-nightly'})
        for recipe in {id(r): r for r in recipes.values()}.values():
            with self.subTest(recipe['id']):
                self.assertTrue(recipe['url'].startswith('https://'))
                self.assertRegex(recipe['sha256'], r'^[0-9a-f]{64}$')
                self.assertNotIn(recipe['package']['name'], allowed)
                self.assertIn(recipe['package']['name'], forbidden | {'brave-origin'})
        self.assertIn('google-chrome', recipes)
        self.assertRegex(recipes['claude-code']['binarySha256'], r'^[0-9a-f]{64}$')
        for source in ('chrome', '1password', 'claude-code'):
            self.assertRegex(recipes[source]['source']['fingerprint'], r'^[0-9A-F]{40}$')
        spotify = json.loads((VENDOR / 'spotify.json').read_text())
        self.assertNotIn('url', spotify)
        self.assertEqual({d['kind'] for d in spotify['delivery']}, {'pacman', 'flathub'})

    def test_sibling_loader_contract(self):
        # backends/arch/software.py reads *.json directly in the vendor folder.
        for path in VENDOR.glob('*.json'):
            data = json.loads(path.read_text())
            if 'url' in data:
                with self.subTest(path.name):
                    self.assertIsInstance(data['id'], str)
                    self.assertRegex(data['sha256'], r'^[0-9a-f]{64}$')
        self.assertFalse((VENDOR / 'recipes').exists())

    def test_wrapper_and_paths(self):
        text = self.tool['wrapper']({'exec': '/usr/lib/claude-code/claude', 'env': {'DISABLE_UPDATES': '1'},
                                     'envDefault': {'CLAUDE_CODE_CERT_STORE': 'system'}, 'args': ['--x y']})
        self.assertIn("export DISABLE_UPDATES=1\n", text)
        self.assertIn(': "${CLAUDE_CODE_CERT_STORE:=system}"; export CLAUDE_CODE_CERT_STORE\n', text)
        self.assertTrue(text.endswith("exec /usr/lib/claude-code/claude '--x y' \"$@\"\n"))
        failure = self.tool['Failure']
        with self.assertRaises(failure):
            self.tool['wrapper']({'exec': '/x', 'envDefault': {'A': '$(id)'}})
        for unsafe in ('/etc/passwd', '../x', 'a/../../b', ''):
            with self.assertRaises(failure):
                self.tool['inside'](Path('/tmp/root'), unsafe)
        self.assertEqual(self.tool['inside'](Path('/r'), 'opt/x'), Path('/r/opt/x'))

    def test_fetch_checks_the_pinned_hash(self):
        cache = Path(self.enterContext(tempfile.TemporaryDirectory()))
        payload = b'vendor download'
        recipe = {'id': 'x', 'url': 'https://example.invalid/x.deb',
                  'sha256': hashlib.sha256(payload).hexdigest()}

        class Response:
            def __init__(self, data):
                self.data = data

            def __enter__(self):
                return self

            def __exit__(self, *exc):
                return False

            def read(self, size=-1):
                data, self.data = self.data, b''
                return data

        fetch = self.tool['fetch']
        with mock.patch('urllib.request.urlopen', return_value=Response(payload)):
            target = fetch(recipe, cache)
        self.assertEqual(target.read_bytes(), payload)
        with mock.patch('urllib.request.urlopen', side_effect=AssertionError('cached')):
            self.assertEqual(fetch(recipe, cache), target)
        target.unlink()
        with mock.patch('urllib.request.urlopen', return_value=Response(b'tampered')):
            with self.assertRaises(self.tool['Failure']):
                fetch(recipe, cache)
        self.assertEqual(sorted(p.name for p in cache.iterdir()), [])

    def test_install_refuses_the_running_system(self):
        with mock.patch.dict(os.environ, {'CYBEXOS_STAGING': ''}):
            with self.assertRaises(self.tool['Failure']):
                self.tool['staged_root'](Path('/'))
        with self.assertRaises(self.tool['Failure']):
            self.tool['staged_root'](Path(self.enterContext(tempfile.TemporaryDirectory())))

    def test_pkginfo(self):
        recipe = self.tool['load_recipes']((VENDOR,))['chrome']
        pkg = Path(self.enterContext(tempfile.TemporaryDirectory()))
        write(pkg / 'opt/file', 'x' * 10)
        text = self.tool['pkginfo'](recipe, pkg)
        self.assertIn('pkgname = google-chrome\n', text)
        self.assertIn('pkgver = 159.0.8154.112_1-1\n', text)
        self.assertIn('size = 10\n', text)
        self.assertIn('depend = nss\n', text)


class Hardware(unittest.TestCase):
    PROFILES = json.loads((HARDWARE / 'profiles.json').read_text())

    def test_every_catalogue_profile_is_described(self):
        catalogue = json.loads((ROOT / 'lifecycle/cybexos/hardware-profiles.json').read_text())
        approved = {p['id'] for p in catalogue['profiles'] if p['approved']}
        self.assertEqual(set(self.PROFILES['profiles']), approved)

    def test_packages_units_and_templates_exist(self):
        recipes_by_name = {p.name for p in recipes()}
        units = {p.name for p in HARDWARE.glob('systemd/*/*') if p.is_file()}
        templates = {p.name for p in (HARDWARE / 'modprobe.d').iterdir()}
        upstream = {'thermald.service', 'intel_lpmd.service'}
        for name, profile in self.PROFILES['profiles'].items():
            with self.subTest(name):
                self.assertIn(profile['package'], recipes_by_name)
                for rule in [profile, *profile.get('panelRules', [])]:
                    for unit in [*rule.get('systemUnits', []), *rule.get('userUnits', [])]:
                        self.assertIn(unit, units | upstream)
                for modprobe in profile.get('modprobe', []):
                    self.assertIn(modprobe['template'], templates)
        drivers = self.PROFILES['drivers']
        self.assertIn(drivers['nvidia-open']['package'], recipes_by_name)
        self.assertFalse(drivers['nvidia-580']['available'])
        camera = self.PROFILES['optional']['xps-ipu7-camera']
        self.assertFalse(camera['autoSelect'])
        self.assertIn('ipu75xa-camera-bins', camera['neverPublished'])

    def test_xps_kernel_parameters_match_nixos(self):
        profiles = self.PROFILES['profiles']
        self.assertIn('xe.enable_panel_replay=0', profiles['dell-xps-13-dx13260-wcl']['kernelParams'])
        self.assertNotIn('options', profiles['dell-xps-13-dx13260-wcl'])
        self.assertEqual(profiles['dell-xps-13-dx13260-ptl']['kernelParams'],
                         ['xe.enable_psr=1', 'xe.enable_panel_replay=0', 'intel_iommu=on'])
        xps14 = profiles['dell-xps-14-da14260']
        self.assertIn({'panel': '30e4c607', 'kernelParams': ['xe.enable_psr=0'],
                       'systemUnits': ['xps-panel-link.service']}, xps14['panelRules'])
        for name in ('dell-xps-14-da14260', 'dell-xps-16-da16260'):
            self.assertEqual(profiles[name]['userUnits'], ['xps-speaker-tuning.service'])
            self.assertIn('intel_iommu=on', profiles[name]['kernelParams'])
        self.assertEqual(profiles['framework-13-amd-7040']['options']['disablePsr']['kernelParams'],
                         ['amdgpu.dcdebugmask=0x10'])
        self.assertEqual(profiles['lenovo-thinkpad-t14-gen5-amd']['options']['preventEcWakeup']['kernelParams'],
                         ['acpi.ec_no_wakeup=1'])
        framework_rule = (HARDWARE / 'udev/90-cybexos-framework-ethernet.rules').read_text()
        self.assertIn('ATTR{idVendor}=="0bda", ATTR{idProduct}=="8156", ATTR{power/autosuspend}="20"', framework_rule)
        self.assertIn('options amd_pmf smart_pc_support=0',
                      (HARDWARE / 'modprobe.d/cybexos-hp-zbook-ultra-g1a.conf').read_text())


class Files(unittest.TestCase):
    def test_json_and_xml_parse(self):
        for path in [*ARCH.rglob('*.json')]:
            if 'repo' not in path.relative_to(ARCH).parts[:1]:
                with self.subTest(path.name):
                    json.loads(path.read_text())
        policies = sorted((SYSTEM / 'polkit/actions').glob('*.policy'))
        self.assertEqual(len(policies), 6)
        for policy in policies:
            with self.subTest(policy.name):
                root = ET.parse(policy).getroot()
                self.assertEqual(root.tag, 'policyconfig')
                for action in root.iter('action'):
                    self.assertTrue(action.get('id', '').startswith('org.cybexos.'))
                    path = action.find("annotate[@key='org.freedesktop.policykit.exec.path']")
                    if path is not None:
                        self.assertRegex(path.text, r'^/usr/(bin|lib/cybexos)/')

    def test_units_parse_and_run_absolute_programs(self):
        units = [p for p in [*SYSTEM.glob('systemd/**/*'), *HARDWARE.glob('systemd/**/*'),
                             PACKAGES / 'voxtype-cybexos/voxtype.service']
                 if p.is_file() and 'preset' not in str(p)]
        self.assertGreater(len(units), 30)
        for unit in units:
            with self.subTest(unit.name):
                text = unit.read_text()
                sections = re.findall(r'(?m)^\[([A-Za-z]+)\]$', text)
                self.assertTrue(sections)
                # A blank line (or a comment) separates sections.
                self.assertNotRegex(text, r'(?m)^[^#\n].*\n\[[A-Za-z]+\]$')
                for command in re.findall(r'(?m)^Exec[A-Za-z]*=(.+)$', text):
                    program = command.lstrip('-@:+!').split()[0] if command.strip() else ''
                    if program:
                        self.assertTrue(program.startswith('/'), command)
                        self.assertNotIn('/nix/store', command)

    def test_nftables_keeps_container_forwarding(self):
        text = (SYSTEM / 'nftables/cybexos.nft').read_text()
        self.assertIn('policy drop', text)
        self.assertNotIn('flush ruleset', text)
        self.assertNotRegex(text, r'hook forward[^}]*policy drop')

    def test_pam_password_fallback_and_no_nullok_on_remote_logins(self):
        for name in ('sshd', 'login', 'cybexos-lock'):
            text = re.sub(r'(?m)^#.*\n', '', (SYSTEM / 'pam' / name).read_text())
            with self.subTest(name):
                self.assertIn('pam_unix.so', text)
                self.assertNotIn('nullok', text)
        for name in ('sudo', 'polkit-1'):
            text = (SYSTEM / 'pam' / name).read_text()
            with self.subTest(name):
                self.assertRegex(text, r'(?m)^-auth\s+sufficient\s+pam_u2f\.so')
                self.assertRegex(text, r'(?m)^-auth\s+sufficient\s+pam_fprintd\.so')

    def test_passwords_use_yescrypt(self):
        # Without a hash method pam_unix falls back to DES crypt: 8 characters of a password.
        text = (SYSTEM / 'pam/passwd').read_text()
        self.assertRegex(text, r'(?m)^password\s+required\s+pam_unix\.so\s+try_first_pass\s+shadow\s+yescrypt\s*$')
        self.assertLess(text.index('pam_unix.so'), text.index('pam_gnome_keyring.so'))

    def test_presets_leave_feature_services_to_machine_json(self):
        # machine.py's FEATURE_SERVICES switch these after preset-all; a preset must not fight them.
        text = (SYSTEM / 'systemd/system-preset/90-cybexos.preset').read_text()
        rules = re.findall(r'(?m)^(enable|disable)\s+(\S+)\s*$', text)
        named = {unit for _, unit in rules}
        for unit in ('avahi-daemon.service', 'fprintd.service'):
            self.assertNotIn(unit, named)
        for unit in ('sddm.service', 'NetworkManager.service', 'cybexos-update-auto.timer'):
            self.assertIn(('enable', unit), rules)
        # preset-all never starts networkd (and its wait-online) beside NetworkManager.
        for unit in ('systemd-networkd.service', 'systemd-networkd-wait-online.service'):
            self.assertIn(('disable', unit), rules)

    def test_orca_is_available_but_not_started_at_login_by_default(self):
        preset = (SYSTEM / 'systemd/user-preset/90-cybexos.preset').read_text()
        self.assertEqual(re.findall(r'(?m)^(enable|disable)\s+orca\.service$', preset), ['disable'])
        self.assertIn("'orca'", (PACKAGES / 'cybexos-desktop/PKGBUILD').read_text())

    def test_conflicting_upstream_user_units_are_disabled_by_preset(self):
        preset = (SYSTEM / 'systemd/user-preset/90-cybexos.preset').read_text()
        for unit in ('cliphist.service', 'hyprsunset.service', 'evolution-alarm-notify.service'):
            self.assertEqual(re.findall(rf'(?m)^(enable|disable)\s+{re.escape(unit)}$', preset), ['disable'])

    def test_arch_desktop_and_system_runtime_parity_contracts(self):
        desktop = (PACKAGES / 'cybexos-desktop/PKGBUILD').read_text()
        system = (PACKAGES / 'cybexos-system/PKGBUILD').read_text()
        xps = (PACKAGES / 'cybexos-hardware-dell-xps-2026/PKGBUILD').read_text()
        developer = (PACKAGES / 'cybexos-feature-developer/PKGBUILD').read_text()
        folio = (PACKAGES / 'folio/PKGBUILD').read_text()
        self.assertIn("'socat'", desktop)
        self.assertIn('/usr/share/unicode/emoji/emoji-test.txt', desktop)
        self.assertIn('org.freedesktop.IBus.session.generic.service', desktop)
        self.assertIn("'wireless-regdb'", system)
        self.assertIn("'dnsmasq'", system)
        self.assertIn('etc/firefox/policies/policies.json', system)
        self.assertIn('etc/spotify-launcher.conf', system)
        self.assertIn('avahi/avahi-daemon.conf', system)
        self.assertIn('modules-load/90-cybexos-network.conf', system)
        sysctl_text = (SYSTEM / 'sysctl/90-cybexos.conf').read_text()
        for line in (
            'vm.swappiness = 180',
            'vm.page-cluster = 0',
            'vm.watermark_boost_factor = 0',
            'vm.watermark_scale_factor = 125',
            'vm.dirty_background_bytes = 67108864',
            'vm.dirty_bytes = 268435456',
            'net.core.default_qdisc = fq',
            'net.ipv4.tcp_congestion_control = bbr',
        ):
            self.assertIn(line + '\n', sysctl_text + '\n')
        modules_load = (SYSTEM / 'modules-load/90-cybexos-network.conf').read_text().splitlines()
        self.assertIn('tcp_bbr', modules_load)
        self.assertIn('sch_fq', modules_load)
        self.assertIn('usr/bin/xps-speaker-tuning', xps)
        self.assertNotIn('Depends = intel-lpmd', (HARDWARE / 'pacman/92-cybexos-lpmd-policy.hook').read_text())
        self.assertNotIn('developer-enabled', developer.split('package()', 1)[1].split('#', 1)[0])
        self.assertNotIn('/etc/cybexos/developer-enabled"', developer)
        self.assertIn('plugins/localsend/manifest.json', folio)
        self.assertIn('/usr/lib/qt6/qmlcachegen', (SYSTEM / 'bin/cybexos-compile-qmlc').read_text())
        nft = (SYSTEM / 'nftables/cybexos.nft').read_text()
        self.assertIn('10.42.0.0/16', nft)
        self.assertIn('udp dport 67', nft)

    def test_apparmor_profile_names_the_vendor_path(self):
        self.assertIn('profile chatgpt /usr/lib/chatgpt/ChatGPT flags=(unconfined)',
                      (SYSTEM / 'apparmor/chatgpt').read_text())
        self.assertIn('usr/lib/chatgpt/ChatGPT',
                      json.dumps(json.loads((VENDOR / 'chatgpt.json').read_text())['install']['require']))


class Linters(unittest.TestCase):
    def test_shellcheck(self):
        shellcheck = shutil.which('shellcheck')
        if not shellcheck:
            self.skipTest('shellcheck is not installed')
        files = shell_files()
        self.assertGreater(len(files), 45)
        result = subprocess.run([shellcheck, '--severity=warning', *map(str, files)],
                                capture_output=True, text=True, cwd=ROOT)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_ruff(self):
        found = ruff()
        if not found:
            self.skipTest('ruff is not installed')
        files = python_files()
        self.assertGreaterEqual(len(files), 2)
        result = subprocess.run([found, 'check', '--no-cache', *map(str, files)],
                                capture_output=True, text=True, cwd=ROOT)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == '__main__':
    unittest.main()
