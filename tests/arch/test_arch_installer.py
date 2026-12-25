"""The Arch Linux path of the fresh installer (installer/cybexos-install), without disks or network.

Plans, the review token, the bootstrap's signature check, the disk and boot
layout an Arch installation writes, the files it generates, mirror overrides
and its refusals. A fake runner stands in for every command; nothing here
partitions, mounts or downloads anything.
"""
import contextlib
import copy
import hashlib
import importlib.machinery
import importlib.util
import io
import json
import os
from pathlib import Path
import re
import shutil
import stat
import struct
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))
loader = importlib.machinery.SourceFileLoader('cybexos_installer_arch', str(ROOT / 'installer/cybexos-install'))
spec = importlib.util.spec_from_loader(loader.name, loader)
installer = importlib.util.module_from_spec(spec)
loader.exec_module(installer)
# The record of what was written to a disk, beside /run on the medium.
RUN = tempfile.TemporaryDirectory(prefix='cybexos-installer-run-')
installer.WRITTEN = Path(RUN.name) / 'written'


class UnheldDisk:
    """The held disk for a made-up disk: tests/nixos/test_installer.py has the real one."""

    def __init__(self, plan):
        installer.disk_guard(plan)
        self.path = plan['disk']

    def __enter__(self):
        return self

    def __exit__(self, *_error):
        pass

    def guarded(self, run):
        return run

    def reread(self, run, *_partitions):
        run('blockdev', '--rereadpt', self.path)
        run('udevadm', 'settle')


installer.HeldDisk = UnheldDisk

from cybexos.common import CommandFailure, Failure  # noqa: E402
from cybexos.backends.arch import boot, machine as arch_machine  # noqa: E402

PROFILES = json.loads((ROOT / 'arch/hardware/profiles.json').read_text())
FINGERPRINT = '3E80CA1A8B89F69CBA57D98A76A5EF9054449A5C'
SUBKEY = 'F3E1A3C2D4B5A6978899AABBCCDDEEFF00112233'
DB = b'cybexos repository database'
KEYRING = b'cybexos keyring package'
SYSTEM = b'cybexos system package'
ONEPASSWORD = b'native 1Password download'
PASSWORD = 'private-arch-password'
KERNEL = '6.18.2-arch1-1'
HYPRLAND_BUILD_ID = '0123456789abcdef0123456789abcdef01234567'
VERIFIED = installer.ARCH_VERIFIED_REPO.lstrip('/')
SNAPSHOT = 'https://archive.archlinux.org/repos/2026/12/17/$repo/os/$arch'


def sha(data):
    return hashlib.sha256(data).hexdigest()


def manifest(serial=7, **changes):
    value = {'schema': 1, 'channel': 'stable', 'serial': serial, 'publishedAt': '2026-12-18T00:00:00Z',
             'expiresAt': '2026-12-25T00:00:00Z', 'hold': False, 'holdReason': None,
             'repoUrl': f'https://download.cybex.net/arch/stable/gen/{serial}/x86_64/',
             'dbSha256': sha(DB), 'dbSigSha256': None,
             'packages': {'cybexos-keyring-20261219-1-any.pkg.tar.zst':
                          {'sha256': sha(KEYRING), 'pkgname': 'cybexos-keyring', 'pkgver': '20261219-1'},
                          'cybexos-system-2.0.3-1-any.pkg.tar.zst':
                          {'sha256': sha(SYSTEM), 'pkgname': 'cybexos-system', 'pkgver': '2.0.3-1'}}}
    value.update(changes)
    return value


def plan(**changes):
    value = {'base': 'arch', 'disk': '/dev/vda', 'serial': 'QA-DISK', 'hostname': 'cybexos-test', 'username': 'tester',
             'timezone': 'UTC', 'locale': 'en_US.UTF-8', 'keyboard': 'us', 'desktopKeyboard': 'us',
             'encrypted': True, 'autoLogin': True, 'nvidiaOpen': True,
             'features': {key: key in ('developer', 'docker', 'assistant', 'proprietary') for key in installer.FEATURES},
             'software': {'apps': ['bruno', 'dbeaver', 'meld', 'zed']}}
    value.update(changes)
    return value


def binding(**changes):
    value = {'channel': 'stable', 'serial': 7, 'repoUrl': 'https://download.cybex.net/arch/stable/gen/7/x86_64/',
             'mirror': 'https://geo.mirror.pkgbuild.com/$repo/os/$arch'}
    value.update(changes)
    return value


def hardware(**changes):
    value = {'support': {'profileId': None, 'profileName': 'Generic PC', 'status': 'generic', 'summary': '',
                         'limitations': []},
             'nvidia': False, 'nvidiaOpen': None, 'nvidiaSelection': {'present': False},
             'nvidiaPrime': {'enable': False, 'nvidiaBusId': '', 'intelBusId': '', 'amdgpuBusId': ''},
             'xps': False, 'sku': '', 'panel': '', 'zbookUltraG1a': False, 'gpuVendors': ['intel'], 'blockers': []}
    value.update(changes)
    return value


def declaration(candidate, facts):
    """The machine.json the installer writes for this plan and hardware."""
    return installer.arch_machine(candidate, facts, PROFILES, channel='stable', version='2.0.3')


def desired(candidate, facts):
    """What the updater reconciles the same machine.json to (machine.desired_system_packages)."""
    return arch_machine.desired_system_packages(
        arch_machine.validate_machine_config(declaration(candidate, facts), profiles_doc=PROFILES), profiles_doc=PROFILES)


def gpg_status(primary=FINGERPRINT, kind='GOODSIG'):
    return ('[GNUPG:] NEWSIG\n'
            f'[GNUPG:] KEY_CONSIDERED {primary} 0\n'
            f'[GNUPG:] SIG_ID abc 2026-12-01 1764547200\n'
            f'[GNUPG:] {kind} 76A5EF9054449A5C Pierre Schmitz <pierre@archlinux.org>\n'
            f'[GNUPG:] VALIDSIG {SUBKEY} 2026-12-01 1764547200 0 4 0 1 10 00 {primary}\n')


def elf_with_build_id(build_id):
    """A minimal 64-bit ELF whose PT_NOTE carries this GNU Build-ID."""
    desc = bytes.fromhex(build_id)
    note = struct.pack('<III', 4, len(desc), 3) + b'GNU\x00' + desc
    header = bytearray(64)
    header[0:7] = b'\x7fELF\x02\x01\x01'
    struct.pack_into('<HHIQQQIHHHHHH', header, 16, 3, 62, 1, 0, 64, 0, 0, 64, 56, 1, 64, 0, 0)
    return bytes(header) + struct.pack('<IIQQQQQQ', 4, 4, 120, 0, 0, len(note), len(note), 4) + note


def pacman_package(root, name, version):
    """One package in the new root's local pacman database."""
    entry = Path(root) / 'usr/lib/sysimage/pacman/local' / f'{name}-{version}'
    entry.mkdir(parents=True, exist_ok=True)
    (entry / 'desc').write_text(f'%NAME%\n{name}\n\n%VERSION%\n{version}\n\n')


def verified_repo(bootstrap, db=DB):
    """The verified [cybexos] database arch_prepare leaves in the bootstrap, public for pacman's download user."""
    directory = installer.arch_public_chain(Path(bootstrap) / VERIFIED, bootstrap)
    (directory / 'cybexos.db').write_bytes(db)
    (directory / 'cybexos.db').chmod(0o644)
    return directory


def inner(args):
    """The command a call runs inside the bootstrap (or the new root), else the call itself."""
    if args and args[0] == 'unshare':
        args = args[args.index('cybexos-arch') + 3:]
        if args[:2] == ['arch-chroot', '/mnt']:
            args = args[2:]
    return args


class Runner:
    """Records every command; fakes what the installation reads back."""

    def __init__(self, workspace=None, target=None, *, status=None, db=DB, keyring=KEYRING, keep=None, vendor_fails=(),
                 locales=True, onepassword_recipe=None):
        self.calls, self.workspace, self.target, self.keep = [], workspace, target, keep
        self.onepassword_recipe = onepassword_recipe
        self.locales = locales
        self.status = gpg_status() if status is None else status
        self.db, self.keyring, self.vendor_fails = db, keyring, set(vendor_fails)
        self.at_pacstrap = None
        self.mirrorlist_at_pacstrap = None
        # The locales locale-gen built from the new root's /etc/locale.gen.
        self.generated = []

    def commands(self):
        return [inner(args) for args, _ in self.calls]

    def __call__(self, *args, **options):
        args = [str(arg) for arg in args]
        self.calls.append((args, options))
        command = inner(args)
        name = command[0]
        if name == 'curl':
            path, url = Path(command[command.index('--output') + 1]), command[-1]
            path.write_bytes(SYSTEM if path.name.startswith('cybexos-system-') else ONEPASSWORD if url.endswith('.deb')
                             else self.db if url.endswith('/cybexos.db') else self.keyring if url.endswith('.pkg.tar.zst')
                             else b'signature' if url.endswith('.sig') else b'bootstrap')
        elif name == 'gpg' and '--verify' in command:
            if 'BADSIG' in self.status:
                raise CommandFailure('gpg', 1, self.status)
            return self.status
        elif name == 'tar' and str(command[command.index('--file') + 1]).endswith(installer.ARCH_BOOTSTRAP):
            bootstrap = Path(command[command.index('--directory') + 1]) / 'root.x86_64'
            for relative in ('usr/bin/pacman', 'usr/bin/pacstrap', 'usr/bin/arch-chroot'):
                (bootstrap / relative).parent.mkdir(parents=True, exist_ok=True)
                (bootstrap / relative).write_text('')
            (bootstrap / 'etc/pacman.d').mkdir(parents=True)
        elif name == 'tar' and '--to-stdout' in command:
            assert command[-1] == 'usr/share/cybexos/vendor/1password.json'
            if self.onepassword_recipe is not None:
                return json.dumps(self.onepassword_recipe)
            return json.dumps(json.loads((ROOT / 'arch/vendor/1password.json').read_text()) | {'sha256': sha(ONEPASSWORD)})
        elif name == 'tar':
            keyrings = Path(command[command.index('--directory') + 1]) / 'usr/share/pacman/keyrings'
            keyrings.mkdir(parents=True, exist_ok=True)
            (keyrings / 'cybexos.gpg').write_text('keys')
        elif name == 'blkid':
            encrypted = any(args[:2] == ['cryptsetup', 'luksFormat'] for args, _ in self.calls)
            return {'/dev/mapper/cybexos-install-root': 'ROOT-UUID\n', '/dev/vda1': 'ESP-UUID\n',
                    '/dev/vda2': 'LUKS-UUID\n' if encrypted else 'PLAIN-UUID\n'}[command[-1]]
        elif name == 'openssl':
            return '$6$salt$hashed\n'
        elif name == 'pacstrap':
            self.at_pacstrap = {
                'dkms_symlink': (self.target / 'var/lib/dkms').is_symlink(),
                'pacman_symlink': (self.target / 'var/lib/pacman').is_symlink(),
                'dkms_dir': (self.target / 'usr/lib/sysimage/dkms').is_dir(),
                'pacman_dir': (self.target / 'usr/lib/sysimage/pacman').is_dir(),
            }
            mirrorlist = Path(args[args.index('cybexos-arch') + 1]) / 'etc/pacman.d/mirrorlist'
            self.mirrorlist_at_pacstrap = mirrorlist.read_text() if mirrorlist.is_file() else None
            self.pacstrap(Path(args[args.index('cybexos-arch') + 1]))
        elif command[:2] == ['env', 'CYBEXOS_STAGING=1'] and command[3] == 'install':
            if command[4] in self.vendor_fails:
                raise CommandFailure(command[2], 1, 'download has SHA-256 0000, expected 1111')
            pacman_package(self.target, {'chrome': 'google-chrome'}.get(command[4], command[4]), '1.0-1')
            if command[4] == '1password':
                launcher = self.target / installer.ARCH_ONEPASSWORD_ENTRY
                launcher.parent.mkdir(parents=True, exist_ok=True)
                launcher.write_text('[Desktop Entry]\nType=Application\nName=1Password\nExec=/opt/1Password/1password %U\n')
                binary = self.target / 'opt/1Password/1password'
                binary.parent.mkdir(parents=True)
                binary.touch(mode=0o755)
        elif name == 'stat' and command[-1] == '/opt/1Password/1Password-BrowserSupport':
            return 'root:onepassword:2755\n'
        elif name == 'locale-gen':
            listed = self.target / 'etc/locale.gen'
            self.generated = [line.split()[0] for line in (listed.read_text() if listed.is_file() else '').splitlines()
                              if self.locales and line.strip() and not line.lstrip().startswith('#')]
        elif command[:2] == ['locale', '-a']:
            # glibc's spelling: en_US.UTF-8 lists as en_US.utf8.
            return 'C\nC.utf8\nPOSIX\n' + ''.join(name.replace('.UTF-8', '.utf8') + '\n' for name in self.generated)
        elif name == 'useradd':
            with (self.target / 'etc/passwd').open('a') as passwd:
                passwd.write(f'{command[-1]}:x:{os.getuid()}:{os.getgid()}::/home/{command[-1]}:/usr/bin/fish\n')
        elif name == 'grub-mkstandalone':
            output = self.target / command[command.index('-o') + 1].lstrip('/')
            output.write_bytes(b'standalone grub')
        elif args[:2] == ['umount', '-R'] and self.keep is not None:
            # The workspace is removed after unmounting; keep what was written.
            shutil.copytree(self.target, self.keep, symlinks=True)
        return ''

    def pacstrap(self, bootstrap):
        # pacman refreshes [cybexos] from its only Server: the bootstrap's verified copy.
        conf = (bootstrap / installer.ARCH_TARGET_CONF.lstrip('/')).read_text().split('[cybexos]', 1)[1]
        server = next(line.split(' = ', 1)[1] for line in conf.splitlines() if line.startswith('Server = '))
        assert server.startswith('file:///'), server
        database = (bootstrap / server[len('file:///'):] / 'cybexos.db').read_bytes()
        files = {f'usr/lib/modules/{KERNEL}/vmlinuz': b'kernel', f'usr/lib/modules/{KERNEL}/pkgbase': b'linux\n',
                 f'usr/lib/modules/{KERNEL}/modules.dep': b'', f'usr/lib/modules/{KERNEL}/kernel/fs/btrfs.ko.zst': b'',
                 'boot/vmlinuz-linux': b'kernel', 'boot/initramfs-linux.img': b'initramfs',
                 'boot/initramfs-linux-fallback.img': b'fallback',
                 'usr/share/zoneinfo/UTC': b'TZif', 'etc/passwd': b'root:x:0:0::/root:/bin/bash\n',
                 'usr/lib/sysimage/pacman/sync/cybexos.db': database,
                 'usr/bin/Hyprland': elf_with_build_id(HYPRLAND_BUILD_ID),
                 # The plugin records the Hyprland it was built against (cybexos-titlebars).
                 'usr/lib/cybexos/titlebars.so': b'\x7fELF plugin CYBEXOS_HYPRLAND_BUILD_ID=' + HYPRLAND_BUILD_ID.encode() + b'\0',
                 'usr/lib/cybexos/titlebars.build-id': f'CYBEXOS_HYPRLAND_BUILD_ID={HYPRLAND_BUILD_ID}\n'.encode(),
                 'usr/lib/cybexos/cybexos-vendor-install': b'#!/usr/bin/python3 -I\n'}
        for recipe in (ROOT / 'arch/vendor').glob('*.json'):
            files['usr/share/cybexos/vendor/' + recipe.name] = recipe.read_bytes()
        for relative, data in files.items():
            (self.target / relative).parent.mkdir(parents=True, exist_ok=True)
            (self.target / relative).write_bytes(data)
        for name, version in (('linux', '6.18.2.arch1-1'), ('linux-firmware', '20261201-1'), ('hyprland', '0.57.1-1'),
                              ('cybexos-system', '2.0.3-1'), ('cybexos-titlebars', '0.3.0-1'), ('zed', '1.0-1')):
            pacman_package(self.target, name, version)


class PlanTests(unittest.TestCase):
    def setUp(self):
        timezone = patch.object(installer, 'known_timezone', return_value=True)
        timezone.start(); self.addCleanup(timezone.stop)

    def test_an_arch_plan_names_apps_by_id_and_a_plan_without_base_stays_nixos(self):
        self.assertEqual(installer.validate(plan()), plan())
        self.assertEqual(installer.validate(plan(arch=binding()))['arch'], binding())
        nixos = {key: value for key, value in plan().items() if key not in ('base', 'software')}
        self.assertNotIn('base', installer.validate(dict(nixos)))
        self.assertEqual(installer.validate({**nixos, 'base': 'nixos', 'software': {'packages': ['gimp']}})['base'], 'nixos')
        invalid = [plan(base='debian'), plan(base=None), plan(software={'packages': ['zed-editor']}),
                   plan(software={'apps': ['zed', 'zed']}), plan(software={'apps': ['../zed']}),
                   plan(software={'apps': [], 'packages': []}), plan(arch=binding(mirror='http://mirror/$repo/os/$arch')),
                   plan(arch=binding(serial=0)), plan(arch=binding(channel='nightly')),
                   plan(arch={**binding(), 'extra': True}),
                   {**nixos, 'arch': binding()},  # an Arch binding on a NixOS plan
                   {**nixos, 'software': {'apps': ['zed']}}]
        for candidate in invalid:
            with self.subTest(candidate=candidate), self.assertRaises(Failure):
                installer.validate(candidate)

    def test_a_binding_may_name_the_canary_s_hold_serial_and_tested_snapshot(self):
        bound = binding(holdSerial=3, testedSnapshotUrl=SNAPSHOT)
        self.assertEqual(installer.validate(plan(arch=bound))['arch'], bound)
        for invalid in (binding(holdSerial=0), binding(holdSerial='3'), binding(holdSerial=True),
                        binding(testedSnapshotUrl='https://archive.archlinux.org/repos/last/$repo/os/$arch'),
                        binding(testedSnapshotUrl='https://mirror.example/repos/2026/12/17/$repo/os/$arch')):
            with self.subTest(binding=invalid), self.assertRaises(Failure):
                installer.validate(plan(arch=invalid))

    def test_extra_kernel_parameters_add_to_the_boot_entry_and_never_replace_cybex_os_s_own(self):
        self.assertEqual(installer.validate(plan(extraKernelParams=['console=ttyS0,115200n8']))['extraKernelParams'],
                         ['console=ttyS0,115200n8'])
        nixos = {key: value for key, value in plan().items() if key not in ('base', 'software')}
        with self.assertRaisesRegex(Failure, 'missing or unknown fields'):
            installer.validate({**nixos, 'extraKernelParams': ['console=ttyS0']})
        self.assertEqual(installer.arch_extra_kernel_params(plan(serialConsole=True, extraKernelParams=['loglevel=7']),
                                                            {'CYBEXOS_EXTRA_KERNEL_PARAMS': ' console=ttyS0,115200n8\tdebug '}),
                         ['console=tty0', 'console=ttyS0,115200n8', 'debug', 'loglevel=7'])
        self.assertEqual(installer.arch_extra_kernel_params(plan(), {}), [])
        for param in ('root=/dev/sda1', 'init=/bin/sh', 'lsm=landlock', 'apparmor=0', 'rootflags=subvol=@', 'rw',
                      'ROOT=/dev/sda1', 'mitigations=off', 'S', 'module.sig_enforce=0', 'lockdown=none',
                      'rd.luks.name=x=y', 'systemd.unit=emergency.target', 'systemd.debug_shell', 'single', '1',
                      'console=tty0;reboot', 'quiet splash', '$(reboot)', '"console"', '', '=x'):
            with self.subTest(param=param), self.assertRaisesRegex(Failure, 'not allowed|Invalid'):
                installer.arch_extra_kernel_params(plan(extraKernelParams=[param]), {})
            with self.subTest(param=param), self.assertRaises(Failure):
                installer.validate(plan(extraKernelParams=[param]))
        with self.assertRaisesRegex(Failure, 'not allowed'):
            installer.arch_extra_kernel_params(plan(), {'CYBEXOS_EXTRA_KERNEL_PARAMS': 'console=ttyS0 init=/bin/sh'})
        with self.assertRaisesRegex(Failure, 'Too many'):
            installer.arch_extra_kernel_params(plan(extraKernelParams=[f'loglevel{n}=1' for n in range(17)]), {})
        with self.assertRaises(Failure):
            installer.validate(plan(extraKernelParams='console=ttyS0'))
        for invalid in ([7], [['console=ttyS0']], [None]):
            with self.subTest(invalid=invalid), self.assertRaisesRegex(Failure, 'Invalid extra kernel parameters'):
                installer.arch_extra_kernel_params(plan(extraKernelParams=invalid), {})

    def test_extra_kernel_parameters_are_checked_by_machine_json_s_own_validator(self):
        # One check for the installer and every later root (machine.json's extraKernelParams).
        with patch.object(arch_machine, 'validate_extra_kernel_params', side_effect=lambda params: list(params)) as check:
            self.assertEqual(installer.arch_extra_kernel_params(plan(serialConsole=True, extraKernelParams=['loglevel=7']),
                                                                {'CYBEXOS_EXTRA_KERNEL_PARAMS': 'console=ttyS0,115200n8'}),
                             ['console=tty0', 'console=ttyS0,115200n8', 'loglevel=7'])
        check.assert_called_once_with(['console=tty0', 'console=ttyS0,115200n8', 'loglevel=7'])
        with patch.object(arch_machine, 'validate_extra_kernel_params', side_effect=Failure('Refused parameter: quiet.')), \
                self.assertRaisesRegex(Failure, r'not allowed \(Refused parameter: quiet\): .*Nothing has been erased\.$'):
            installer.arch_extra_kernel_params(plan(extraKernelParams=['quiet']), {})
        for param in ('root=/dev/sda1', 'init=/bin/sh', 'lsm=landlock', 'apparmor=0', 'security=none', 'selinux=0',
                      'lockdown=none', 'mitigations=off', 'rd.luks.name=x=y', 'rd.break', 'rd.shell', 'systemd.debug_shell',
                      'systemd.unit=rescue.target', 'single', 'rescue', 'emergency', '1', 's'):
            with self.subTest(param=param):
                with self.assertRaises(Failure):
                    arch_machine.validate_extra_kernel_params([param])
                with self.assertRaisesRegex(Failure, 'not allowed.*Nothing has been erased'):
                    installer.arch_extra_kernel_params(plan(extraKernelParams=[param]), {})

    def test_the_review_token_binds_the_base_and_the_repository_generation(self):
        reviewed = plan(arch=binding())
        with patch.object(installer.random_secrets, 'token_urlsafe', return_value='random'):
            token = installer.review_token(reviewed)
            self.assertEqual(installer.review_token({**reviewed, 'base': 'nixos'}), 'random')
        self.assertTrue(token.startswith('random.') and len(token) == len('random.') + 16)
        self.assertTrue(installer.token_matches(reviewed, token, token))
        self.assertFalse(installer.token_matches(reviewed, token, 'random'))
        self.assertFalse(installer.token_matches(reviewed, token, None))
        # Another generation, mirror or base under the same token never installs.
        for changed in (plan(arch=binding(serial=8, repoUrl='https://download.cybex.net/arch/stable/gen/8/x86_64/')),
                        plan(arch=binding(mirror='https://mirror.example/$repo/os/$arch')),
                        {**reviewed, 'base': 'nixos'}, {**reviewed, 'encrypted': False}):
            with self.subTest(changed=changed):
                self.assertFalse(installer.token_matches(changed, token, token))

    def test_terminal_and_plan_file_bases_must_agree(self):
        self.assertEqual(installer.plan_base(None, None), 'nixos')
        self.assertEqual(installer.plan_base(None, 'arch'), 'arch')
        self.assertEqual(installer.plan_base({'base': 'arch'}, None), 'arch')
        self.assertEqual(installer.plan_base({'base': 'arch'}, 'arch'), 'arch')
        with self.assertRaisesRegex(Failure, 'differs'):
            installer.plan_base({'base': 'nixos'}, 'arch')
        with patch.object(sys, 'argv', ['cybexos-install', '--terminal', '--base', 'debian']), \
                contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            installer.main()


class SignatureTests(unittest.TestCase):
    def test_only_a_good_signature_by_a_pinned_arch_release_key_is_trusted(self):
        self.assertTrue(installer.arch_signature_trusted(gpg_status()))
        self.assertTrue(installer.arch_signature_trusted(gpg_status(FINGERPRINT.lower())))
        for status in (gpg_status(primary='0' * 40), gpg_status(kind='BADSIG'), gpg_status(kind='EXPKEYSIG'),
                       gpg_status(kind='REVKEYSIG'), gpg_status().replace('[GNUPG:] VALIDSIG', '[GNUPG:] IGNORED'),
                       '[GNUPG:] ERRSIG 76A5EF9054449A5C 1 10 00 1764547200 9 -\n[GNUPG:] NO_PUBKEY 76A5EF9054449A5C\n',
                       gpg_status() + '[GNUPG:] VALIDSIG ' + SUBKEY + ' 2026-12-01 0 0 4 0 1 10 00 ' + '1' * 40 + '\n', ''):
            with self.subTest(status=status):
                self.assertFalse(installer.arch_signature_trusted(status))


class PrepareTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-arch-prepare-')
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.workspace = self.root / 'workspace'
        etc = patch.object(installer, 'ETC', self.root / 'etc')
        etc.start(); self.addCleanup(etc.stop)
        environment = patch.dict(os.environ)
        environment.start(); self.addCleanup(environment.stop)
        os.environ.pop('CYBEXOS_TEST_CA_FILE', None)

    def prepare(self, run, **changes):
        return installer.arch_prepare(run, binding(**changes), manifest(), self.workspace)

    def test_a_verified_bootstrap_and_keyring_are_ready_before_any_disk_is_touched(self):
        run = Runner(self.workspace)
        bootstrap = self.prepare(run, mirror='https://mirror.example/archlinux/$repo/os/$arch')
        commands = run.commands()
        urls = [command[-1] for command in commands if command[0] == 'curl']
        self.assertEqual(urls[:2], ['https://mirror.example/archlinux/iso/latest/archlinux-bootstrap-x86_64.tar.zst.sig',
                                    'https://mirror.example/archlinux/iso/latest/archlinux-bootstrap-x86_64.tar.zst'])
        self.assertEqual(urls[2:], ['https://download.cybex.net/arch/stable/gen/7/x86_64/cybexos.db',
                                    'https://download.cybex.net/arch/stable/gen/7/x86_64/cybexos-keyring-20261219-1-any.pkg.tar.zst'])
        self.assertTrue(all('=https' in command for command in commands if command[0] == 'curl'))
        self.assertIn(['gpg', '--batch', '--homedir', str(self.workspace / 'gnupg'), '--auto-key-locate', 'clear,wkd',
                       '--locate-external-keys', 'pierre@archlinux.org'], commands)
        self.assertEqual(bootstrap, self.workspace / 'root.x86_64')
        self.assertFalse((self.workspace / installer.ARCH_BOOTSTRAP).exists(), 'the tarball is freed after unpacking')
        self.assertEqual((bootstrap / 'etc/pacman.d/mirrorlist').read_text(),
                         'Server = https://mirror.example/archlinux/$repo/os/$arch\n')
        # The checked [cybexos] database stays in the bootstrap for pacstrap, never deleted for a second download.
        self.assertEqual((bootstrap / VERIFIED / 'cybexos.db').read_bytes(), DB)
        self.assertEqual(installer.arch_verified_repo(bootstrap, manifest()), bootstrap / VERIFIED)
        # Keyring first: initialise, populate archlinux and cybexos, refresh archlinux-keyring.
        isolated = [inner(args) for args, _ in run.calls if args[0] == 'unshare']
        self.assertEqual(isolated, [['pacman-key', '--init'], ['pacman-key', '--populate'],
                                    ['pacman', '-Sy', '--noconfirm', 'archlinux-keyring']])
        for args, _ in run.calls:
            self.assertNotIn('sgdisk', args)
            self.assertNotIn('mkfs.btrfs', args)

    def test_the_medium_s_own_arch_key_replaces_the_wkd_lookup(self):
        (self.root / 'etc').mkdir()
        (self.root / 'etc/arch-release-keys.asc').write_text('key')
        run = Runner(self.workspace)
        self.prepare(run)
        self.assertIn(['gpg', '--batch', '--homedir', str(self.workspace / 'gnupg'), '--import',
                       str(self.root / 'etc/arch-release-keys.asc')], run.commands())
        self.assertFalse(any('--locate-external-keys' in command for command in run.commands()))

    def test_a_tampered_or_foreign_bootstrap_stops_before_unpacking(self):
        for status in (gpg_status(kind='BADSIG'), gpg_status(primary='0' * 40), ''):
            with self.subTest(status=status):
                run = Runner(self.workspace, status=status)
                with self.assertRaisesRegex(Failure, "not signed by Arch's release key. Nothing has been erased"):
                    self.prepare(run)
                self.assertFalse(any(command[0] == 'tar' for command in run.commands()))
                self.assertIn(['gpgconf', '--homedir', str(self.workspace / 'gnupg'), '--kill', 'all'], run.commands())

    def test_a_signed_database_signature_is_kept_beside_the_database(self):
        signed = manifest(dbSigSha256=sha(b'signature'))
        run = Runner(self.workspace)
        bootstrap = installer.arch_prepare(run, binding(), signed, self.workspace)
        urls = [command[-1] for command in run.commands() if command[0] == 'curl']
        self.assertIn('https://download.cybex.net/arch/stable/gen/7/x86_64/cybexos.db.sig', urls)
        self.assertEqual((bootstrap / VERIFIED / 'cybexos.db.sig').read_bytes(), b'signature')
        (bootstrap / VERIFIED / 'cybexos.db.sig').write_bytes(b'another signature')
        with self.assertRaisesRegex(Failure, 'does not match its signed manifest'):
            installer.arch_verified_repo(bootstrap, signed)

    def test_a_repository_or_keyring_the_manifest_does_not_vouch_for_is_refused(self):
        run = Runner(self.workspace, db=b'other database')
        with self.assertRaisesRegex(Failure, 'repository does not match its signed manifest'):
            self.prepare(run)
        self.assertFalse(any(command[0] == 'pacman-key' for command in run.commands()))
        with self.assertRaisesRegex(Failure, 'keyring does not match its signed manifest'):
            self.prepare(Runner(self.workspace, keyring=b'other keyring'))
        without = manifest()
        without['packages'] = {name: item for name, item in without['packages'].items() if item['pkgname'] != 'cybexos-keyring'}
        with self.assertRaisesRegex(Failure, 'lists no cybexos-keyring'):
            installer.arch_prepare(Runner(self.workspace), binding(), without, self.workspace)

    def test_the_verified_repository_is_readable_by_pacman_s_download_user_under_a_private_umask(self):
        # pacstrap reads file:///var/lib/cybexos-install/repo as DownloadUser (alpm), after the disk is erased.
        signed = manifest(dbSigSha256=sha(b'signature'))
        previous = os.umask(0o077)
        try:
            bootstrap = installer.arch_prepare(Runner(self.workspace), binding(), signed, self.workspace)
        finally:
            os.umask(previous)
        for relative in ('', 'var', 'var/lib', 'var/lib/cybexos-install', VERIFIED):
            with self.subTest(path='/' + relative):
                self.assertEqual(stat.S_IMODE((bootstrap / relative).stat().st_mode), 0o755)
        for name in ('cybexos.db', 'cybexos.db.sig'):
            with self.subTest(name=name):
                self.assertEqual(stat.S_IMODE((bootstrap / VERIFIED / name).stat().st_mode), 0o644)
        self.assertEqual(stat.S_IMODE(self.workspace.stat().st_mode), 0o700, 'the workspace around the bootstrap stays private')
        self.assertEqual(installer.arch_check_repo_access(bootstrap, signed), bootstrap / VERIFIED)

    def test_a_verified_repository_pacman_s_download_user_cannot_read_is_refused(self):
        bootstrap = self.root / 'bootstrap'
        bootstrap.mkdir()
        directory = verified_repo(bootstrap)
        self.assertEqual(installer.arch_check_repo_access(bootstrap, manifest()), directory)
        for path, mode in ((bootstrap, 0o700), (bootstrap / 'var/lib', 0o751), (bootstrap / 'var/lib/cybexos-install', 0o711),
                           (directory, 0o700), (directory / 'cybexos.db', 0o600)):
            shown = '/' + ('' if path == bootstrap else str(path.relative_to(bootstrap)))
            with self.subTest(path=shown):
                original = stat.S_IMODE(path.stat().st_mode)
                path.chmod(mode)
                try:
                    with self.assertRaisesRegex(Failure, "download user cannot read the verified Cybex OS repository: the "
                                                f"bootstrap's {re.escape(shown)} has mode {mode:04o}.*Nothing has been erased"):
                        installer.arch_check_repo_access(bootstrap, manifest())
                finally:
                    path.chmod(original)
        # The database signature the manifest vouches for must be readable too, and a link is never followed.
        with self.assertRaisesRegex(Failure, 'cybexos.db.sig has mode 0000'):
            installer.arch_check_repo_access(bootstrap, manifest(dbSigSha256=sha(b'signature')))
        (directory / 'cybexos.db').rename(directory / 'real.db')
        (directory / 'cybexos.db').symlink_to('real.db')
        with self.assertRaisesRegex(Failure, 'cybexos.db has mode'):
            installer.arch_check_repo_access(bootstrap, manifest(), outcome='Stopped.')

    def test_a_test_certificate_authority_is_trusted_by_the_bootstrap_right_before_pacman_downloads(self):
        ca = self.root / 'qa-ca.pem'
        ca.write_text('-----BEGIN CERTIFICATE-----\nQA\n-----END CERTIFICATE-----\n')
        run = Runner(self.workspace)
        previous = os.umask(0o077)
        try:
            with patch.dict(os.environ, {'CYBEXOS_TEST_CA_FILE': str(ca)}):
                bootstrap = self.prepare(run)
        finally:
            os.umask(previous)
        anchor = bootstrap / 'etc/ca-certificates/trust-source/anchors/qa-ca.pem'
        self.assertEqual(anchor.read_bytes(), ca.read_bytes())
        self.assertEqual(stat.S_IMODE(anchor.stat().st_mode), 0o644)
        isolated = [inner(args) for args, _ in run.calls if args[0] == 'unshare']
        self.assertEqual(isolated, [['pacman-key', '--init'], ['pacman-key', '--populate'], ['update-ca-trust'],
                                    ['pacman', '-Sy', '--noconfirm', 'archlinux-keyring']])
        (self.root / 'not.pem').write_text('not a certificate')
        for value in (str(self.root / 'missing.pem'), str(self.root), str(self.root / 'not.pem')):
            with self.subTest(value=value), patch.dict(os.environ, {'CYBEXOS_TEST_CA_FILE': value}):
                run = Runner(self.workspace)
                with self.assertRaisesRegex(Failure, 'CYBEXOS_TEST_CA_FILE must name a PEM certificate file. Nothing has been erased'):
                    self.prepare(run)
                self.assertFalse(any(command[0] in ('update-ca-trust', 'pacman') for command in run.commands()))

    def test_a_mounted_workspace_is_never_deleted(self):
        with patch.object(installer, 'arch_mounted_below', return_value=True), \
                self.assertRaisesRegex(Failure, 'has a mounted filesystem'):
            installer.arch_clean_workspace(self.workspace)


class MirrorTests(unittest.TestCase):
    def test_mirror_and_repository_overrides_stay_https(self):
        with patch.dict(os.environ, {}, clear=False):
            os.environ.pop('CYBEXOS_ARCH_MIRROR', None)
            os.environ.pop('CYBEXOS_ARCH_REPO_URL', None)
            self.assertEqual(installer.arch_mirror(), 'https://geo.mirror.pkgbuild.com/$repo/os/$arch')
            self.assertEqual(installer.arch_repo_url(manifest()), 'https://download.cybex.net/arch/stable/gen/7/x86_64/')
        with patch.dict(os.environ, {'CYBEXOS_ARCH_MIRROR': 'https://proxy.ci.example:8443/arch/$repo/os/$arch',
                                     'CYBEXOS_ARCH_REPO_URL': 'https://proxy.ci.example:8443/cybexos/gen/7'}):
            self.assertEqual(installer.arch_mirror(), 'https://proxy.ci.example:8443/arch/$repo/os/$arch')
            self.assertEqual(installer.arch_mirror_root(installer.arch_mirror()), 'https://proxy.ci.example:8443/arch')
            self.assertEqual(installer.arch_repo_url(manifest()), 'https://proxy.ci.example:8443/cybexos/gen/7/')
        for mirror in ('http://mirror.example/$repo/os/$arch', 'https://mirror.example/archlinux',
                       'https://mirror.example/$repo/os/$arch; rm -rf /', 'file:///srv/$repo/os/$arch'):
            with self.subTest(mirror=mirror), patch.dict(os.environ, {'CYBEXOS_ARCH_MIRROR': mirror}), \
                    self.assertRaisesRegex(Failure, 'CYBEXOS_ARCH_MIRROR'):
                installer.arch_mirror()
        with patch.dict(os.environ, {'CYBEXOS_ARCH_REPO_URL': 'http://proxy.example/cybexos'}), \
                self.assertRaisesRegex(Failure, 'CYBEXOS_ARCH_REPO_URL'):
            installer.arch_repo_url(manifest())

    def test_the_isolated_namespace_keeps_proxies_and_drops_the_live_system_s_paths(self):
        script = installer.ARCH_ISOLATE
        for name in ('PYTHONPATH', 'LD_LIBRARY_PATH', 'LOCALE_ARCHIVE', 'SSL_CERT_FILE', 'NIX_PATH'):
            self.assertIn(name, script)
        for name in ('http_proxy', 'https_proxy', 'HTTPS_PROXY', 'no_proxy'):
            self.assertNotIn(name, script)
        self.assertIn('mount --make-rprivate /', script)
        self.assertIn('mount --rbind "$t" "$b/mnt"', script)
        self.assertIn('PATH=/usr/local/sbin:/usr/local/bin:/usr/bin', script)
        run = Runner()
        installer.arch_isolated(run, Path('/run/b'), None, 'pacman', '-Sy')
        args = run.calls[0][0]
        self.assertEqual(args[:6], ['unshare', '--mount', '--pid', '--fork', '--kill-child', '--'])
        self.assertEqual(args[-4:], ['/run/b', '', 'pacman', '-Sy'])

    def test_review_checks_arch_s_mirror_and_binds_the_signed_generation(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-arch-review-')
        self.addCleanup(directory.cleanup)
        network = Mock()
        with patch.object(installer, 'ensure_network', network), \
                patch.object(installer, 'arch_manifest', return_value=manifest(serial=9)), \
                patch.dict(os.environ, {'CYBEXOS_ARCH_MIRROR': 'https://mirror.example/$repo/os/$arch'}):
            reviewed = installer.arch_review(plan(), hardware(), Runner(), channel='beta', workspace=Path(directory.name))
        network.assert_called_once()
        self.assertEqual(network.call_args.kwargs, {'base': 'arch', 'mirror': 'https://mirror.example/$repo/os/$arch',
                                                    'channel': 'beta'})
        self.assertEqual(reviewed['arch'], {'channel': 'beta', 'serial': 9, 'mirror': 'https://mirror.example/$repo/os/$arch',
                                            'repoUrl': 'https://download.cybex.net/arch/stable/gen/9/x86_64/'})
        self.assertNotIn('arch', plan(), 'the requested plan is left as it was')

    def test_review_binds_the_canary_s_hold_serial_and_tested_snapshot(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-arch-review-')
        self.addCleanup(directory.cleanup)
        signed = manifest(serial=9, holdSerial=4, testedSnapshotUrl=SNAPSHOT, testedSnapshotDate='2026-12-17')
        with patch.object(installer, 'ensure_network'), patch.object(installer, 'arch_manifest', return_value=signed), \
                patch.dict(os.environ, {}, clear=False):
            os.environ.pop('CYBEXOS_ARCH_MIRROR', None)
            reviewed = installer.arch_review(plan(), hardware(), Runner(), channel='stable', workspace=Path(directory.name))
        self.assertEqual(reviewed['arch'], {'channel': 'stable', 'serial': 9, 'holdSerial': 4, 'testedSnapshotUrl': SNAPSHOT,
                                            'repoUrl': 'https://download.cybex.net/arch/stable/gen/9/x86_64/',
                                            'mirror': 'https://geo.mirror.pkgbuild.com/$repo/os/$arch'})
        with patch.object(installer, 'known_timezone', return_value=True):
            self.assertEqual(installer.validate(reviewed), reviewed)
        with patch.object(installer, 'ensure_network') as network, \
                self.assertRaisesRegex(Failure, 'not allowed'):
            installer.arch_review(plan(extraKernelParams=['init=/bin/sh']), hardware(), Runner(), channel='stable',
                                  workspace=Path(directory.name))
        network.assert_not_called()

    def channel_state(self, state=None, *, keys=None, error=None):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-arch-manifest-')
        self.addCleanup(directory.cleanup)
        fetch = Mock(side_effect=error) if error else Mock(return_value=state)
        with patch('cybexos.trust.fetch_arch_channel_state', fetch, create=True), \
                patch('cybexos.trust.active_arch_canary_keys', Mock(return_value=keys or {}), create=True):
            try:
                return installer.arch_manifest('stable', directory.name, minimum=7, minimum_hold=3,
                                               minimum_snapshot_date='2026-12-16')
            finally:
                self.fetch = fetch

    def test_the_channel_and_its_canary_hold_record_are_fetched_and_verified_together(self):
        signed = manifest(holdSerial=4, testedSnapshotUrl=SNAPSHOT, testedSnapshotDate='2026-12-17')
        self.assertEqual(self.channel_state(signed, keys={'arch-canary-1': 'key'}), signed)
        self.assertEqual(self.fetch.call_args.kwargs, {'channel': 'stable', 'min_serial': 7, 'min_hold_serial': 3,
                                                       'min_snapshot_date': '2026-12-16'})
        self.assertEqual(self.fetch.call_args.args[0].cache.name, 'cache')
        # The channel alone, as fetch_arch_channel_state returns it only when a test medium allows an
        # unprovisioned canary (CYBEXOS_ALLOW_UNPROVISIONED_CANARY=1): no hold record to require.
        self.assertEqual(self.channel_state(manifest()), manifest())

    def test_a_held_unverifiable_or_unheld_channel_is_refused(self):
        with self.assertRaisesRegex(Failure, 'on hold: Canary failed to boot. Install NixOS.*Nothing has been erased'):
            self.channel_state(manifest(hold=True, holdReason='Canary failed to boot'))
        # The canary's own hold, merged into the channel by fetch_arch_channel_state.
        with self.assertRaisesRegex(Failure, 'on hold: Snapshot 2026-12-18 broke Hyprland. Install NixOS'):
            self.channel_state(manifest(hold=True, holdReason='Snapshot 2026-12-18 broke Hyprland.', holdSerial=5,
                                        testedSnapshotUrl=None), keys={'arch-canary-1': 'key'})
        with self.assertRaisesRegex(Failure, "canary's signed hold record is missing.*Nothing has been erased"):
            self.channel_state(manifest(), keys={'arch-canary-1': 'key'})
        for reason in ('Signed Arch stable canary hold record is unavailable (HTTP 404).', 'Arch manifest has expired',
                       'Invalid Arch manifest signature'):
            with self.subTest(reason=reason), \
                    self.assertRaisesRegex(Failure, 'not available: .*Nothing has been erased'):
                self.channel_state(error=Failure(reason), keys={'arch-canary-1': 'key'})


class ChannelStateTests(unittest.TestCase):
    """arch_manifest through the updater's own verification (trust.fetch_arch_channel_state), with test keys."""

    def setUp(self):
        import subprocess
        directory = tempfile.TemporaryDirectory(prefix='cybexos-arch-channel-')
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        keys = {}
        for name, key_id in (('release', 'test-arch-1'), ('canary', 'arch-canary-1')):
            private = self.root / f'{name}.pem'
            subprocess.run(['openssl', 'genpkey', '-algorithm', 'ED25519', '-out', private], check=True, capture_output=True)
            keys[key_id] = subprocess.run(['openssl', 'pkey', '-in', private, '-pubout'], check=True, capture_output=True,
                                          text=True).stdout
        (self.root / 'keys.json').write_text(json.dumps(keys))
        environment = patch.dict(os.environ, {'CYBEXOS_TRUST_KEYS': str(self.root / 'keys.json')})
        environment.start(); self.addCleanup(environment.stop)
        self.files = {}
        files = self.files

        class Fetcher:
            def __init__(self, cache, max_age=0):
                self.cache = Path(cache)

            def get(self, url, limit=0, accept='application/json', max_age=None):
                from cybexos import trust
                if url not in files:
                    raise trust.EndpointNotFound(f'404: {url}')
                return files[url]
        fetcher = patch('cybexos.trust.Fetcher', Fetcher)
        fetcher.start(); self.addCleanup(fetcher.stop)

    def publish(self, *, serial=7, hold=None, hold_serial=4, snapshot=SNAPSHOT, expires=24 * 3600, issued=-3600):
        import datetime
        from cybexos import trust
        now = datetime.datetime.now(datetime.UTC)
        stamp = lambda seconds: (now + datetime.timedelta(seconds=seconds)).strftime('%Y-%m-%dT%H:%M:%SZ')  # noqa: E731
        signed = manifest(serial=serial, publishedAt=stamp(-3600), expiresAt=stamp(6 * 24 * 3600), dbSigSha256=sha(b'sig'),
                          repoUrl=f'{trust.ARCH_BASE}/stable/gen/{serial}/x86_64/')
        self.files[f'{trust.ARCH_BASE}/channels/stable.json'] = trust.sign_manifest(signed, 'test-arch-1', self.root / 'release.pem')
        record = {'schema': 1, 'kind': 'arch-hold', 'channel': 'stable', 'serial': hold_serial, 'issuedAt': stamp(issued),
                  'expiresAt': stamp(expires), 'hold': bool(hold), 'reason': hold or None, 'testedSnapshotUrl': snapshot}
        self.files[f'{trust.ARCH_BASE}/channels/stable-hold.json'] = trust.sign_manifest(
            record, trust.ARCH_CANARY_KEY_ID, self.root / 'canary.pem')

    def test_an_open_channel_names_its_hold_serial_and_tested_snapshot(self):
        self.publish()
        state = installer.arch_manifest('stable', self.root / 'workspace', minimum=7, minimum_hold=4,
                                        minimum_snapshot_date='2026-12-17')
        self.assertEqual((state['serial'], state['hold'], state['holdSerial'], state['testedSnapshotUrl'],
                          state['testedSnapshotDate']), (7, False, 4, SNAPSHOT, '2026-12-17'))
        bound = installer.arch_channel_binding('stable', state, 'https://geo.mirror.pkgbuild.com/$repo/os/$arch')
        self.assertEqual((bound['holdSerial'], bound['testedSnapshotUrl']), (4, SNAPSHOT))

    def test_a_canary_hold_or_a_missing_expired_or_older_record_refuses_before_erasing(self):
        from cybexos import trust
        cases = [({'hold': 'Snapshot broke Hyprland.', 'snapshot': None}, {}, 'on hold: Snapshot broke Hyprland. Install NixOS'),
                 ({'expires': -60, 'issued': -7200}, {}, 'not available: .*expired'),
                 ({'hold_serial': 3}, {'minimum_hold': 4}, 'not available: .*rollback'),
                 ({'snapshot': SNAPSHOT.replace('12/17', '12/15')}, {'minimum_snapshot_date': '2026-12-16'},
                  'not available: .*backwards')]
        for published, minimums, message in cases:
            with self.subTest(message=message):
                self.publish(**published)
                with self.assertRaisesRegex(Failure, message + '.*Nothing has been erased'):
                    installer.arch_manifest('stable', self.root / 'workspace', **minimums)
        self.publish()
        del self.files[f'{trust.ARCH_BASE}/channels/stable-hold.json']
        with self.assertRaisesRegex(Failure, r'not available: .*hold record is unavailable \(HTTP 404\).*Nothing has been erased'):
            installer.arch_manifest('stable', self.root / 'workspace')

    def test_availability_tells_a_pause_from_records_that_cannot_be_checked(self):
        from cybexos import trust
        hold = f'{trust.ARCH_BASE}/channels/stable-hold.json'
        def ask():
            return installer.arch_availability('stable', self.root / 'workspace')
        self.publish()
        self.assertEqual(ask(), {'state': 'ok', 'reason': ''})
        self.publish(hold='Snapshot broke Hyprland.', snapshot=None)
        self.assertEqual(ask(), {'state': 'hold', 'reason': 'Arch Linux updates are on hold: Snapshot broke Hyprland.'})
        self.publish(expires=-60, issued=-7200)
        self.assertEqual(ask(), {'state': 'hold', 'reason': 'Arch canary safety check record has expired.'})
        self.publish()
        del self.files[hold]
        self.assertEqual(ask()['state'], 'hold')
        self.publish()
        self.files[hold] = self.files[hold].replace(b'arch-canary-1', b'test-arch-1')
        self.assertEqual(ask()['state'], 'unreachable', 'a record that does not verify says nothing')
        self.files.clear()
        self.assertEqual(ask()['state'], 'unreachable')

    def test_without_an_active_canary_key_the_channel_alone_is_refused_unless_a_test_medium_allows_it(self):
        from cybexos import trust
        keys = json.loads((self.root / 'keys.json').read_text())
        del keys[trust.ARCH_CANARY_KEY_ID]
        (self.root / 'release-only.json').write_text(json.dumps(keys))
        self.publish()
        with patch.dict(os.environ, {'CYBEXOS_TRUST_KEYS': str(self.root / 'release-only.json')}), \
                patch.object(trust, 'ARCH_CANARY_KEYS', {}), \
                patch.object(trust, 'RUNTIME_KEYS_PATH', self.root / 'no-runtime-keys.json'):
            os.environ.pop('CYBEXOS_ALLOW_UNPROVISIONED_CANARY', None)
            with self.assertRaisesRegex(Failure, 'not available: .*Nothing has been erased'):
                installer.arch_manifest('stable', self.root / 'workspace')
            os.environ['CYBEXOS_ALLOW_UNPROVISIONED_CANARY'] = '1'
            state = installer.arch_manifest('stable', self.root / 'workspace')
        self.assertEqual((state['serial'], state['hold']), (7, False))
        self.assertNotIn('holdSerial', installer.arch_channel_binding('stable', state, installer.ARCH_MIRROR))


class GeneratedFileTests(unittest.TestCase):
    def test_fstab_leaves_the_root_snapshot_to_the_boot_entry(self):
        fstab = installer.arch_fstab('ROOT-UUID', 'ESP-UUID').splitlines()
        rows = [line.split() for line in fstab if not line.startswith('#')]
        self.assertEqual(rows, [
            ['UUID=ROOT-UUID', '/', 'btrfs', 'noatime,compress=zstd:1', '0', '0'],
            ['UUID=ROOT-UUID', '/var', 'btrfs', 'subvol=@var,noatime,compress=zstd:1', '0', '0'],
            ['UUID=ROOT-UUID', '/home', 'btrfs', 'subvol=@home,noatime,compress=zstd:1', '0', '0'],
            ['UUID=ROOT-UUID', '/var/log', 'btrfs', 'subvol=@var_log,noatime,compress=zstd:1', '0', '0'],
            ['UUID=ROOT-UUID', '/var/cache/pacman/pkg', 'btrfs', 'subvol=@var_cache_pacman,noatime,compress=zstd:1', '0', '0'],
            ['UUID=ESP-UUID', '/efi', 'vfat', 'umask=0077', '0', '2']])
        self.assertNotIn('@roots', '\n'.join(line for line in fstab if not line.startswith('#')))

    def test_crypttab_opens_cryptroot_as_the_boot_entry_names_it(self):
        self.assertEqual(
            installer.arch_crypttab('LUKS-UUID'),
            'cryptroot UUID=LUKS-UUID none luks,discard,no-read-workqueue,no-write-workqueue\n',
        )

    def test_machine_json_is_a_valid_schema_1_declaration(self):
        machine = installer.arch_machine(plan(fullName='Ada Lovelace'), hardware(), PROFILES, channel='beta', version='2.0.3')
        self.assertEqual(arch_machine.validate_machine_config(machine, profiles_doc=PROFILES)['schema'], 1)
        self.assertNotIn('desktopKeyboardVariant', machine)
        variant = installer.arch_machine(plan(keyboard='us-acentos', desktopKeyboard='us', desktopKeyboardVariant='intl'),
                                         hardware(), PROFILES, channel='beta', version='2.0.3')
        self.assertEqual((variant['keyboard'], variant['desktopKeyboard'], variant['desktopKeyboardVariant']),
                         ('us-acentos', 'us', 'intl'))
        self.assertEqual((machine['hostname'], machine['primaryUser'], machine['channel'], machine['version']),
                         ('cybexos-test', 'tester', 'beta', '2.0.3'))
        self.assertTrue(machine['encrypted'] and machine['autoLogin'])
        self.assertEqual(machine['hardware']['gpuVendors'], ['intel'])
        self.assertIsNone(machine['hardware']['profile'])
        self.assertTrue(machine['features']['docker'] and not machine['features']['steam'])
        supported = hardware(support={'profileId': 'framework-13-amd-7040', 'status': 'experimental'}, gpuVendors=['amd'])
        self.assertEqual(installer.arch_machine(plan(), supported, PROFILES, channel='stable', version='2.0.3')
                         ['hardware']['profile'], 'framework-13-amd-7040')
        with self.assertRaisesRegex(Failure, 'Invalid hostname.*Nothing has been erased'):
            installer.arch_machine(plan(hostname='trailing-'), hardware(), PROFILES, channel='stable', version='2.0.3')
        pinned = installer.arch_machine(plan(), hardware(), PROFILES, channel='stable', version='2.0.3',
                                        repo_url='https://download.cybex.net/arch/stable/gen/7/x86_64/')
        self.assertEqual(arch_machine.validate_machine_config(pinned, profiles_doc=PROFILES)['cybexosRepoUrl'],
                         'https://download.cybex.net/arch/stable/gen/7/x86_64/')
        self.assertIn('Server = https://download.cybex.net/arch/stable/gen/7/x86_64/',
                      arch_machine.render_pacman_conf(arch_machine.validate_machine_config(pinned, profiles_doc=PROFILES)))

    def test_pacstrap_s_configuration_pins_the_reviewed_generation_below_arch(self):
        machine = installer.arch_machine(plan(), hardware(), PROFILES, channel='stable', version='2.0.3')
        conf = installer.arch_target_conf(machine, binding(), PROFILES)
        self.assertIn('DBPath      = /usr/lib/sysimage/pacman', conf)
        self.assertLess(conf.index('[core]'), conf.index('[extra]'))
        self.assertLess(conf.index('[extra]'), conf.index('[cybexos]'))
        cybexos = conf.split('\n[cybexos]\n', 1)[1]
        # pacstrap refreshes [cybexos] only from the verified copy; packages come from the repository.
        self.assertEqual([line for line in cybexos.splitlines() if 'Server' in line],
                         ['Server = file:///var/lib/cybexos-install/repo',
                          'CacheServer = https://download.cybex.net/arch/stable/gen/7/x86_64/'])
        self.assertIn('SigLevel = Required DatabaseRequired', cybexos)
        self.assertNotRegex(conf.split('[cybexos]')[-1], r'(?m)^Server = https://')
        self.assertNotIn('[multilib]', conf)
        steam = plan(features={**plan()['features'], 'steam': True})
        self.assertIn('[multilib]', installer.arch_target_conf(
            installer.arch_machine(steam, hardware(), PROFILES, channel='stable', version='2.0.3'), binding(), PROFILES))

    def test_packages_follow_features_graphics_profile_and_apps(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-arch-cpu-')
        self.addCleanup(directory.cleanup)
        cpu = Path(directory.name) / 'cpuinfo'
        cpu.write_text('processor\t: 0\nvendor_id\t: AuthenticAMD\n')
        nvidia = hardware(nvidia=True, gpuVendors=['amd', 'nvidia'],
                          nvidiaPrime={'enable': True, 'nvidiaBusId': 'PCI:1:0:0', 'amdgpuBusId': 'PCI:6:0:0', 'intelBusId': ''},
                          support={'profileId': 'hp-zbook-ultra-g1a', 'status': 'experimental'})
        steam = plan(features={**plan()['features'], 'steam': True})
        packages = installer.arch_packages(declaration(steam, nvidia), PROFILES, ['zed'], cpuinfo=cpu)
        for name in ('base', 'linux', 'linux-firmware', 'btrfs-progs', 'cybexos-system', 'cybexos-desktop',
                     'cybexos-lifecycle', 'amd-ucode', 'cybexos-feature-developer', 'cybexos-feature-docker',
                     'cybexos-feature-steam', 'cybexos-assistant', 'cybexos-hardware-nvidia-open',
                     'linux-firmware-nvidia', 'switcheroo-control', 'vulkan-radeon', 'lib32-vulkan-radeon',
                     'lib32-nvidia-utils', 'cybexos-hardware-hp-zbook-ultra-g1a', 'zed'):
            self.assertIn(name, packages)
        for name in ('intel-ucode', 'cybexos-feature-podman', 'linux-lts'):
            self.assertNotIn(name, packages)
        self.assertEqual(len(packages), len(set(packages)))
        plain = installer.arch_packages(declaration(plan(), hardware(gpuVendors=None)), PROFILES, cpuinfo=cpu)
        self.assertIn('intel-media-driver', plain, 'unknown graphics get the Intel media driver, as on NixOS')
        self.assertNotIn('cybexos-feature-steam', plain)

    def test_installed_packages_are_the_ones_every_update_reconciles_to(self):
        """pacstrap installs exactly machine.desired_system_packages for features, graphics and hardware."""
        directory = tempfile.TemporaryDirectory(prefix='cybexos-arch-cpu-')
        self.addCleanup(directory.cleanup)
        cpu = Path(directory.name) / 'cpuinfo'
        cpu.write_text('processor\t: 0\nvendor_id\t: GenuineIntel\n')
        base = set(installer.ARCH_BASE_PACKAGES) | {'intel-ucode'}
        prime = {'enable': True, 'nvidiaBusId': 'PCI:1:0:0', 'amdgpuBusId': 'PCI:6:0:0', 'intelBusId': ''}
        machines = {
            'amd': hardware(gpuVendors=['amd']),
            'intel': hardware(gpuVendors=['intel']),
            'unknown graphics': hardware(gpuVendors=None),
            'nvidia with prime': hardware(nvidia=True, gpuVendors=['amd', 'nvidia'], nvidiaPrime=prime),
            'nvidia alone': hardware(nvidia=True, gpuVendors=['nvidia']),
            # The updater resolves a profile from the SKU or the ZBook flag whatever the support status says.
            'xps by sku, not qualified': hardware(xps=True, sku='0E54', support={'profileId': None, 'status': 'generic'}),
            'zbook, not qualified': hardware(zbookUltraG1a=True, gpuVendors=['amd'],
                                             support={'profileId': 'hp-zbook-ultra-g1a', 'status': 'detected'}),
        }
        for profile in PROFILES['profiles']:
            machines[profile] = hardware(support={'profileId': profile, 'status': 'experimental'})
        for steam in (False, True):
            features = plan(features={**plan()['features'], 'steam': steam, 'podman': True, 'tailscale': True})
            for name, facts in machines.items():
                with self.subTest(machine=name, steam=steam):
                    wanted = desired(features, facts)
                    packages = installer.arch_packages(declaration(features, facts), PROFILES, ['zed'], cpuinfo=cpu)
                    self.assertEqual(set(packages) - base - {'zed'}, set(wanted))
                    self.assertEqual(installer.arch_system_packages(declaration(features, facts), PROFILES), list(wanted))
                    self.assertEqual(len(packages), len(set(packages)))
        # The cases the installer used to get wrong: a profile option's packages and an unqualified XPS.
        self.assertIn('intel-lpmd', desired(plan(), machines['dell-xps-13-dx13260-ptl']))
        self.assertIn('cybexos-hardware-dell-xps-2026',
                      installer.arch_packages(declaration(plan(), machines['xps by sku, not qualified']), PROFILES, cpuinfo=cpu))
        steam = plan(features={**plan()['features'], 'steam': True})
        for name in ('lib32-vulkan-radeon', 'lib32-nvidia-utils', 'cybexos-hardware-nvidia-open', 'switcheroo-control'):
            self.assertIn(name, desired(steam, machines['nvidia with prime']), name)

    def test_proprietary_applications_and_vendor_only_apps_come_from_vendor_recipes(self):
        recipes = {'chrome': 'chrome', 'google-chrome': 'chrome', '1password': '1password',
                   'claude-code': 'claude-code', 'chatgpt': 'chatgpt'}
        self.assertEqual(installer.arch_vendor_apps(plan(), ['bruno', 'chrome'], recipes),
                         (['chrome', '1password', 'claude-code', 'chatgpt'], ['bruno']))
        free = plan(features={**plan()['features'], 'proprietary': False})
        self.assertEqual(installer.arch_vendor_apps(free, ['bruno', 'google-chrome'], recipes), (['chrome'], ['bruno']))
        self.assertEqual(installer.arch_vendor_apps(free, ['bruno'], recipes), ([], ['bruno']))
        # A recipe the new root does not ship is left for Software, never dropped.
        self.assertEqual(installer.arch_vendor_apps(plan(), [], {'chrome': 'chrome'}),
                         (['chrome'], ['1password', 'claude-code', 'chatgpt']))
        directory = tempfile.TemporaryDirectory(prefix='cybexos-arch-vendor-')
        self.addCleanup(directory.cleanup)
        target = Path(directory.name)
        shutil.copytree(ROOT / 'arch/vendor', target / 'usr/share/cybexos/vendor')
        found = installer.arch_vendor_recipes(target)
        self.assertEqual(found['google-chrome'], 'chrome')
        self.assertEqual(set(found.values()), {'chrome', '1password', 'claude-code', 'chatgpt', 'brave-origin', 'ardia', 'ardia-nightly'})
        self.assertNotIn('spotify', found, 'Spotify has no pinned download')

    def test_apps_map_to_pacman_packages_or_come_later(self):
        catalogue = installer.install_features.software_catalogue(ROOT / 'desktop/software', strict=True, base='arch')
        packages, later = installer.arch_software(['zed', 'dbeaver', 'bruno', 'meld'], catalogue, ROOT / 'desktop/software')
        self.assertEqual(packages, ['dbeaver', 'meld', 'zed'])
        self.assertEqual(later, ['bruno'])
        with self.assertRaisesRegex(Failure, 'from the release catalogue'):
            installer.arch_software(['not-in-the-catalogue'], catalogue, ROOT / 'desktop/software')


class RefusalTests(unittest.TestCase):
    def setUp(self):
        timezone = patch.object(installer, 'known_timezone', return_value=True)
        timezone.start(); self.addCleanup(timezone.stop)

    def test_secure_boot_and_unsupported_hardware_stop_before_any_command(self):
        run = Runner()
        with patch.object(installer, 'check_platform', side_effect=Failure('Secure Boot is on. Nothing has been erased.')), \
                patch.object(installer, 'detect') as detect, self.assertRaisesRegex(Failure, 'Secure Boot is on'):
            installer.install_arch(plan(), {'password': PASSWORD}, run, channel='stable')
        detect.assert_not_called()
        legacy = hardware(nvidia=True, gpuVendors=['nvidia'], nvidiaSelection={'present': True, 'open': False, 'closed': True})
        with patch.object(installer, 'check_platform'), patch.object(installer, 'detect', return_value=legacy), \
                self.assertRaisesRegex(Failure, 'proprietary legacy driver.*legacy branch.*Choose NixOS'):
            installer.install_arch(plan(nvidiaOpen=False), {'password': PASSWORD}, run, channel='stable')
        with patch.object(installer, 'check_platform'), patch.object(installer, 'detect', return_value=hardware(blockers=['Unsupported GPU.'])), \
                self.assertRaisesRegex(Failure, 'Unsupported GPU'):
            installer.install_arch(plan(), {'password': PASSWORD}, run, channel='stable')
        with self.assertRaisesRegex(Failure, 'does not install Arch Linux'):
            installer.install_arch({key: value for key, value in plan().items() if key not in ('base', 'software')},
                                   {'password': PASSWORD}, run, channel='stable')
        self.assertEqual(run.calls, [])

    def test_a_newer_generation_than_the_reviewed_one_needs_a_new_review(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-arch-generation-')
        self.addCleanup(directory.cleanup)
        run = Runner()
        with patch.object(installer, 'check_platform'), patch.object(installer, 'detect', return_value=hardware()), \
                patch.object(installer, 'support_lines', return_value=[]), patch.object(installer, 'ensure_network'), \
                patch.object(installer, 'arch_manifest', return_value=manifest(serial=8)), \
                patch.object(installer, 'arch_prepare') as prepare, \
                self.assertRaisesRegex(Failure, 'newer generation since your review'):
            installer.install_arch(plan(arch=binding()), {'password': PASSWORD}, run, channel='stable',
                                   workspace=Path(directory.name) / 'workspace')
        prepare.assert_not_called()
        self.assertEqual(run.calls, [])


    def test_a_newer_serial_is_a_new_generation_even_behind_one_mirrored_address(self):
        mirrored = binding(repoUrl='https://proxy.ci.example/cybexos/')
        self.assertEqual(installer.arch_same_state(mirrored, dict(mirrored)), mirrored)
        with self.assertRaisesRegex(Failure, 'newer generation since your review.*Nothing has been erased'):
            installer.arch_same_state(mirrored, {**mirrored, 'serial': 8})


class InstallTests(unittest.TestCase):
    """A whole Arch installation against the fake runner: its commands and the files it writes."""

    def setUp(self):
        timezone = patch.object(installer, 'known_timezone', return_value=True)
        timezone.start(); self.addCleanup(timezone.stop)
        directory = tempfile.TemporaryDirectory(prefix='cybexos-arch-install-')
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.workspace = self.root / 'workspace'
        self.keep = self.root / 'kept-target'
        self.temporary = self.root / 'install'
        # apply_machine_config runs after the presets: remember how many commands came first.
        self.apply = Mock(side_effect=lambda *args, **kwargs: setattr(self, 'applied_after', len(self.run.calls)) or {})

    def install(self, candidate, hardware_facts=None, *, verified_db=DB, environment=None, signed=None, private_repo=False,
                **runner):
        bootstrap = self.workspace / 'root.x86_64'
        self.signed = Mock(side_effect=list(signed)) if signed else Mock(return_value=manifest())

        def prepare(run, chosen, signed, workspace):
            (bootstrap / 'etc').mkdir(parents=True, exist_ok=True)
            verified_repo(bootstrap, verified_db)
            if private_repo:
                (bootstrap / VERIFIED).chmod(0o700)
            self.prepared = (chosen, signed['serial'])
            return bootstrap

        def temporary(prefix, dir):
            self.temporary.mkdir()
            return str(self.temporary)

        self.run = Runner(target=self.temporary / 'target', keep=self.keep, **runner)
        output = io.StringIO()
        with patch.object(installer, 'check_platform'), patch.object(installer, 'detect', return_value=hardware_facts or hardware()), \
                patch.object(installer, 'support_lines', return_value=[]), patch.object(installer, 'ensure_network'), \
                patch.object(installer, 'arch_manifest', self.signed), \
                patch.object(installer, 'arch_prepare', side_effect=prepare), patch.object(installer, 'disk_guard') as guard, \
                patch.object(installer, 'layout', return_value={'espGiB': 16, 'minimumDiskGiB': 64}), \
                patch.object(installer, 'mkdtemp', side_effect=temporary), \
                patch.object(arch_machine, 'apply_machine_config', self.apply), \
                patch.dict(os.environ, {'CYBEXOS_INSTALLER_SOFTWARE': str(ROOT / 'desktop/software'), **(environment or {})}), \
                contextlib.redirect_stdout(output):
            installer.install_arch(candidate, {'password': PASSWORD}, self.run, channel='stable', workspace=self.workspace)
        guard.assert_called_once()
        return output.getvalue()

    def test_layout_packages_configuration_account_and_boot(self):
        output = self.install(plan(arch=binding()))
        commands = self.run.commands()
        names = [command[0] for command in commands]
        # Disk: GPT with a 16 GiB ESP, LUKS2 from stdin, Btrfs and its subvolumes.
        self.assertEqual(names[:3], ['curl', 'tar', 'curl'])
        self.assertTrue(commands[2][-1].startswith('https://downloads.1password.com/'))
        self.assertEqual(commands[3], ['sgdisk', '--zap-all', '/dev/vda'])
        cached = self.keep / installer.ARCH_VENDOR_CACHE.lstrip('/') / Path(commands[2][-2]).name
        self.assertEqual(cached.read_bytes(), ONEPASSWORD)
        self.assertIn(['mkfs.vfat', '-F', '32', '-n', 'CYBEXOS_EFI', '/dev/vda1'], commands)
        self.assertIn(['mkfs.btrfs', '-f', '-L', 'cybexos-root', '/dev/mapper/cybexos-install-root'], commands)
        luks = next(options for args, options in self.run.calls if args[:2] == ['cryptsetup', 'luksFormat'])
        self.assertEqual((luks['input'], luks['sensitive']), (PASSWORD.encode(), True))
        top = str(self.temporary / 'top')
        self.assertEqual([command[-1] for command in commands if command[:3] == ['btrfs', 'subvolume', 'create']],
                         [f'{top}/{name}' for name in ('@roots', '@roots/1', '@var', '@home', '@var_log', '@var_cache_pacman')])
        target = str(self.temporary / 'target')
        mounts = [command for command in commands if command[0] == 'mount']
        self.assertEqual(mounts, [
            ['mount', '-t', 'btrfs', '-o', 'subvolid=5', '/dev/mapper/cybexos-install-root', top],
            ['mount', '-t', 'btrfs', '-o', 'subvol=@roots/1,noatime,compress=zstd:1', '/dev/mapper/cybexos-install-root', target],
            ['mount', '-t', 'btrfs', '-o', 'subvol=@var,noatime,compress=zstd:1', '/dev/mapper/cybexos-install-root', target + '/var'],
            ['mount', '-t', 'btrfs', '-o', 'subvol=@home,noatime,compress=zstd:1', '/dev/mapper/cybexos-install-root', target + '/home'],
            ['mount', '-t', 'btrfs', '-o', 'subvol=@var_log,noatime,compress=zstd:1', '/dev/mapper/cybexos-install-root', target + '/var/log'],
            ['mount', '-t', 'btrfs', '-o', 'subvol=@var_cache_pacman,noatime,compress=zstd:1', '/dev/mapper/cybexos-install-root',
             target + '/var/cache/pacman/pkg'],
            ['mount', '-t', 'vfat', '-o', 'umask=0077', '/dev/vda1', target + '/efi']])
        # Packages: pacstrap inside the bootstrap, into the database that moves with the root.
        pacstrap = next(command for command in commands if command[0] == 'pacstrap')
        self.assertEqual(pacstrap[:6], ['pacstrap', '-K', '-M', '-C', '/etc/pacman.cybexos-target.conf', '/mnt'])
        self.assertEqual(pacstrap[-2:], ['--dbpath', '/mnt/usr/lib/sysimage/pacman'])
        for name in ('linux', 'linux-firmware', 'btrfs-progs', 'cybexos-system', 'cybexos-desktop', 'cybexos-lifecycle',
                     'cybexos-feature-developer', 'cybexos-feature-docker', 'dbeaver', 'meld', 'zed', 'vulkan-intel'):
            self.assertIn(name, pacstrap)
        self.assertNotIn('bruno', pacstrap, 'apps without an Arch package come later')
        self.assertLess(names.index('pacstrap'), names.index('mkinitcpio'))
        theme = commands.index(['plymouth-set-default-theme', 'cybexos'])
        self.assertLess(names.index('pacstrap'), theme)
        self.assertLess(theme, names.index('mkinitcpio'))
        self.assertIn(['mkinitcpio', '-P'], commands)
        self.assertIn(['/usr/lib/cybexos/cybexos-dkms-check', '--kernel', '6.18.2-arch1-1'], commands)
        # sysimage directories exist before pacstrap, without pre-existing /var/lib symlinks
        # that would make pacman and dkms fail with conflicting files.
        self.assertEqual(self.run.at_pacstrap, {
            'pacman_symlink': False, 'dkms_symlink': False, 'pacman_dir': True, 'dkms_dir': True,
        })
        # Presets first, then machine.json's own service choices (apply_machine_config).
        presets = [commands.index(['systemctl', 'preset-all']), commands.index(['systemctl', '--global', 'preset-all'])]
        self.assertLess(names.index('pacstrap'), presets[0])
        self.assertLess(max(presets), self.applied_after)
        # Proprietary applications: each vendor download, installed into the new root by its recipe.
        vendor = [command[4] for command in commands if command[:3] == ['env', 'CYBEXOS_STAGING=1', installer.ARCH_VENDOR_INSTALL]]
        self.assertEqual(vendor, ['chrome', '1password', 'claude-code', 'chatgpt'])
        self.assertIn(['env', 'CYBEXOS_STAGING=1', '/usr/lib/cybexos/cybexos-vendor-install', 'install', 'chrome',
                       '--root', '/', '--cache', '/var/cache/cybexos/vendor'], commands)
        self.assertGreater(min(index for index, command in enumerate(self.run.calls) if inner(command[0])[0] == 'env'),
                           self.applied_after - 1, 'vendor apps install with the machine\'s own pacman.conf')
        # Account: wheel, networkmanager and video with fish; only the hash, over stdin.
        self.assertIn(['useradd', '-m', '-G', 'wheel,networkmanager,video', '-s', '/usr/bin/fish', 'tester'], commands)
        chpasswd = next(options for args, options in self.run.calls if inner(args) == ['chpasswd', '-e'])
        self.assertEqual(chpasswd['input'], b'tester:$6$salt$hashed\n')
        for args, _ in self.run.calls:
            self.assertFalse(any(PASSWORD in arg for arg in args), 'a password reached a command line')
        self.assertNotIn(PASSWORD, output)
        # Read-only base snapshot after everything else.
        self.assertEqual(commands[-5:], [['sync'], ['btrfs', 'subvolume', 'snapshot', '-r', f'{top}/@roots/1', f'{top}/@roots/1-base'],
                                         ['umount', '-R', target], ['umount', top], ['cryptsetup', 'close', 'cybexos-install-root']])
        self.apply.assert_called_once()
        self.assertEqual(self.apply.call_args.args[0], self.temporary / 'target')
        self.assertEqual(self.apply.call_args.kwargs['kernel_version'], '6.18.2-arch1-1')

        kept = self.keep
        machine = json.loads((kept / 'etc/cybexos/machine.json').read_text())
        self.assertEqual((machine['schema'], machine['primaryUser'], machine['version']), (1, 'tester', '2.0.3'))
        # cybexos-system-apply writes /etc/pacman.conf from this: the signed generation, never a placeholder.
        self.assertEqual(machine['cybexosRepoUrl'], 'https://download.cybex.net/arch/stable/gen/7/x86_64/')
        self.assertEqual(os.readlink(kept / 'var/lib/dkms'), '../../usr/lib/sysimage/dkms')
        self.assertTrue((kept / 'usr/lib/sysimage/dkms').is_dir())
        self.assertEqual((kept / 'usr/lib/sysimage/pacman/sync/cybexos.db').read_bytes(), DB)
        # The same inventories the updater writes for every root.
        components = json.loads((kept / 'etc/cybexos/components.json').read_text())
        self.assertEqual(components['components'], {'cybexos': '2.0.3', 'kernel': '6.18.2.arch1-1', 'firmware': '20261201-1',
                                                    'hyprland': '0.57.1-1', 'arch': 'gen-7'})
        software = json.loads((kept / 'etc/cybexos/software.json').read_text())
        self.assertEqual((software['schema'], software['selected'], software['desired']), (1, ['dbeaver', 'meld', 'zed'],
                                                                                          ['dbeaver', 'meld', 'zed']))
        self.assertIn('google-chrome', [row['name'] for row in software['packages']])
        self.assertEqual((kept / 'etc/fstab').read_text(), installer.arch_fstab('ROOT-UUID', 'ESP-UUID'))
        self.assertEqual(
            (kept / 'etc/crypttab.initramfs').read_text(),
            'cryptroot UUID=LUKS-UUID none luks,discard,no-read-workqueue,no-write-workqueue\n',
        )
        self.assertEqual(os.readlink(kept / 'var/lib/pacman'), '../../usr/lib/sysimage/pacman')
        self.assertEqual(os.readlink(kept / 'etc/localtime'), '/usr/share/zoneinfo/UTC')
        self.assertIn('en_US.UTF-8 UTF-8', (kept / 'etc/locale.gen').read_text())
        self.assertEqual((kept / 'etc/pacman.d/mirrorlist').read_text(), 'Server = https://geo.mirror.pkgbuild.com/$repo/os/$arch\n')
        self.assertFalse((kept / 'boot/initramfs-linux-fallback.img').exists())
        inputs = json.loads((kept / 'home/tester/.config/cybexos/input.json').read_text())
        self.assertEqual(inputs['keyboard']['layouts'], [{'layout': 'us'}])
        # Boot: content-addressed blobs, snapshot 1, standalone GRUB and its fallback, root 1 saved.
        efi = kept / 'efi'
        snapshot = json.loads((efi / 'cybexos/snapshots/1.json').read_text())
        self.assertEqual((snapshot['subvol'], snapshot['rootUuid'], snapshot['luksUuid'], snapshot['kernelVersion']),
                         ('@roots/1', 'ROOT-UUID', 'LUKS-UUID', '6.18.2-arch1-1'))
        self.assertEqual((efi / 'cybexos/blobs' / snapshot['kernelBlob']).read_bytes(), b'kernel')
        self.assertEqual((efi / 'cybexos/blobs' / snapshot['initrdBlob']).read_bytes(), b'initramfs')
        self.assertEqual((efi / 'EFI/CybexOS/grubx64.efi').read_bytes(), b'standalone grub')
        self.assertEqual((efi / 'EFI/BOOT/BOOTX64.EFI').read_bytes(), b'standalone grub')
        grub = (efi / 'EFI/CybexOS/grub.cfg').read_text()
        self.assertIn('rd.luks.name=LUKS-UUID=cryptroot root=UUID=ROOT-UUID rootflags=subvol=@roots/1 rw', grub)
        self.assertIn('saved_entry=cybexos-generations>cybexos-arch-1', (efi / 'EFI/CybexOS/grubenv').read_text())
        self.assertTrue(any(command[0] == 'grub-script-check' for command in commands))
        standalone = next(command for command in commands if command[0] == 'grub-mkstandalone')
        self.assertIn('--modules=' + ' '.join(boot.GRUB_STANDALONE_MODULES), standalone)
        self.assertFalse((kept / 'var/tmp/cybexos-grub').exists())
        state = kept / 'var/lib/cybexos'
        installation = json.loads((state / 'installation.json').read_text())
        self.assertEqual((installation['base'], installation['channel']), ('arch', 'stable'))
        self.assertEqual(installation['arch']['repoUrl'], 'https://download.cybex.net/arch/stable/gen/7/x86_64/')
        self.assertEqual(installation['arch']['appsLater'], ['bruno'])
        self.assertEqual(installation['arch']['vendorApps'], ['chrome', '1password', 'claude-code', 'chatgpt'])
        self.assertEqual(json.loads((state / 'software-selected.json').read_text()), {'schema': 1, 'packages': ['dbeaver', 'meld', 'zed']})
        # Cybex OS's own feature and hardware packages, recorded for the root (a rollback to root 1) and in /var.
        managed = sorted(desired(plan(arch=binding()), hardware()))
        self.assertIn('cybexos-feature-docker', managed)
        self.assertNotIn('zed', managed, 'apps are Software\'s, not managed features')
        for path in (kept / 'etc/cybexos/managed-features.json', state / 'managed-features.json'):
            self.assertEqual(json.loads(path.read_text()), {'schema': 1, 'packages': managed}, path)
            self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o644, path)
            self.assertEqual(arch_machine.read_managed_features(path), set(managed), path)
        self.assertTrue(set(managed) <= set(pacstrap), 'every managed package was installed')
        self.assertEqual(json.loads((state / 'arch-manifest-state.json').read_text())['channels'], {'stable': 7})
        self.assertFalse((state / 'arch-boot-journal.json').exists())
        self.assertFalse(self.temporary.exists(), 'the unmounted workspace is removed')
        self.assertFalse(self.workspace.exists(), 'the bootstrap is removed after installation')
        self.assertIn('on Arch Linux', output)

    def test_an_unencrypted_plan_has_no_crypttab_and_boots_the_plain_root(self):
        self.install(plan(encrypted=False, autoLogin=False, fullName='Ada Lovelace'))
        commands = self.run.commands()
        self.assertFalse(any(command[0] == 'cryptsetup' for command in commands))
        self.assertLess(commands.index(['plymouth-set-default-theme', 'cybexos']), commands.index(['mkinitcpio', '-P']))
        self.assertIn(['mkfs.btrfs', '-f', '-L', 'cybexos-root', '/dev/vda2'], commands)
        self.assertIn(['useradd', '-m', '-G', 'wheel,networkmanager,video', '-s', '/usr/bin/fish', '-c', 'Ada Lovelace', 'tester'],
                      commands)
        self.assertFalse((self.keep / 'etc/crypttab.initramfs').exists())
        snapshot = json.loads((self.keep / 'efi/cybexos/snapshots/1.json').read_text())
        self.assertEqual((snapshot['encrypted'], snapshot['luksUuid'], snapshot['rootUuid']), (False, None, 'PLAIN-UUID'))
        self.assertNotIn('rd.luks', (self.keep / 'efi/EFI/CybexOS/grub.cfg').read_text())
        # Without a reviewed binding, the installation resolves and records its own.
        self.assertEqual(self.prepared, (binding(), 7))

    def test_a_verified_database_that_changed_stops_before_any_package_installs(self):
        with self.assertRaisesRegex(Failure, 'does not match its signed manifest. Installation stopped before any package'):
            self.install(plan(), verified_db=b'swapped')
        commands = self.run.commands()
        self.assertFalse(any(command[0] in ('pacstrap', 'systemctl', 'useradd', 'grub-mkstandalone') for command in commands))
        self.assertEqual(commands[-3:], [['umount', '-R', str(self.temporary / 'target')], ['umount', str(self.temporary / 'top')],
                                         ['cryptsetup', 'close', 'cybexos-install-root']])

    def test_a_root_that_records_another_database_fails_closed(self):
        original = Runner.pacstrap

        def swapped(runner, bootstrap):
            original(runner, bootstrap)
            (runner.target / 'usr/lib/sysimage/pacman/sync/cybexos.db').write_bytes(b'swapped')
        with patch.object(Runner, 'pacstrap', swapped), self.assertRaisesRegex(Failure, 'does not match its signed manifest'):
            self.install(plan())
        self.assertFalse(any(command[0] in ('systemctl', 'useradd', 'grub-mkstandalone') for command in self.run.commands()))

    def test_a_mirrored_repository_still_records_the_signed_one(self):
        self.install(plan(), environment={'CYBEXOS_ARCH_REPO_URL': 'https://proxy.ci.example/cybexos/gen/7'})
        self.assertEqual(self.prepared[0]['repoUrl'], 'https://proxy.ci.example/cybexos/gen/7/')
        self.assertEqual(json.loads((self.keep / 'etc/cybexos/machine.json').read_text())['cybexosRepoUrl'],
                         'https://download.cybex.net/arch/stable/gen/7/x86_64/')

    def test_a_vendor_download_that_fails_is_left_for_software_and_the_installation_finishes(self):
        free = plan(features={**plan()['features'], 'proprietary': False}, software={'apps': ['chrome', 'bruno', 'zed']})
        output = self.install(free, vendor_fails={'chrome'})
        vendor = [command for command in self.run.commands() if command[:1] == ['env']]
        self.assertEqual([command[4] for command in vendor], ['chrome'])
        installation = json.loads((self.keep / 'var/lib/cybexos/installation.json').read_text())
        self.assertEqual((installation['arch']['vendorApps'], installation['arch']['appsLater']), ([], ['bruno', 'chrome']))
        self.assertIn('on Arch Linux', output)

    def test_without_proprietary_applications_no_vendor_download_runs(self):
        self.install(plan(features={**plan()['features'], 'proprietary': False}))
        self.assertFalse(any(command[:1] == ['env'] for command in self.run.commands()))
        self.assertFalse(any(command[0] == 'curl' for command in self.run.commands()))

    def test_old_onepassword_recipe_stops_before_downloading_or_erasing(self):
        recipe = json.loads((ROOT / 'arch/vendor/1password.json').read_text())
        recipe['install']['keep'] = ['opt/1Password', 'usr/share/applications/1password.desktop']
        with self.assertRaisesRegex(Failure, '1Password.*Nothing has been erased'):
            self.install(plan(), onepassword_recipe=recipe)
        self.assertEqual([cmd[0] for cmd in self.run.commands()], ['curl', 'tar'])

    def test_native_onepassword_is_required_and_checked_before_erasing(self):
        with patch.object(installer, 'sha256_file', side_effect=[sha(SYSTEM), sha(b'wrong')]), \
                self.assertRaisesRegex(Failure, '1Password.*Nothing has been erased'):
            self.install(plan())
        self.assertEqual([cmd[0] for cmd in self.run.commands()], ['curl', 'tar', 'curl'])
        with self.assertRaisesRegex(Failure, 'Could not install native 1Password'):
            self.install(plan(), vendor_fails={'1password'})
        self.assertFalse((self.keep / 'var/lib/cybexos/installation.json').exists())

    def test_onepassword_verification_rejects_a_hidden_launcher_or_broken_browser_helper(self):
        self.install(plan())
        with self.assertRaisesRegex(Failure, 'browser helper'):
            installer.arch_verify_onepassword(Mock(return_value='root:root:755'), self.root, self.keep)
        with (self.keep / installer.ARCH_ONEPASSWORD_ENTRY).open('a') as launcher:
            launcher.write('Hidden=true\n')
        with self.assertRaisesRegex(Failure, 'visible launcher'):
            installer.arch_verify_onepassword(self.run, self.root, self.keep)

    def test_a_kernel_that_is_not_arch_s_stock_linux_is_refused(self):
        def damage(change):
            original = Runner.pacstrap

            def pacstrap(runner, bootstrap):
                original(runner, bootstrap)
                change(runner.target)
            return pacstrap
        modules = f'usr/lib/modules/{KERNEL}'
        cases = (
            (lambda root: pacman_package(root, 'linux-zen', '6.18.2.zen1-1'), 'another kernel \\(linux-zen\\)'),
            (lambda root: shutil.rmtree(root / 'usr/lib/sysimage/pacman/local/linux-6.18.2.arch1-1'), 'no stock Arch linux'),
            (lambda root: pacman_package(root, 'linux', '6.18.3.arch1-1') or
             shutil.rmtree(root / 'usr/lib/sysimage/pacman/local/linux-6.18.2.arch1-1'), 'is not the one its linux package'),
            (lambda root: (root / modules / 'pkgbase').write_text('linux-custom\n'), 'is not the one its linux package'),
            (lambda root: (root / modules / 'modules.dep').unlink(), 'no module tree'),
            (lambda root: (root / 'boot/vmlinuz-linux').write_bytes(b'patched kernel'), 'is not the stock kernel'),
        )
        for change, message in cases:
            with self.subTest(message=message), patch.object(Runner, 'pacstrap', damage(change)), \
                    self.assertRaisesRegex(Failure, message):
                shutil.rmtree(self.temporary, ignore_errors=True)
                shutil.rmtree(self.keep, ignore_errors=True)
                self.install(plan())
            self.assertFalse(any(command[0] in ('systemctl', 'useradd') for command in self.run.commands()))

    def test_the_kernel_release_follows_arch_s_linux_package_version(self):
        for version, release in (('6.18.2.arch1-1', '6.18.2-arch1-1'), ('6.19.arch1-1', '6.19.0-arch1-1'),
                                 ('6.19.10.arch2-3', '6.19.10-arch2-3'), ('6.18.2.arch1-1.1', '6.18.2-arch1-1.1'),
                                 ('1:6.18.2.arch1-2', '6.18.2-arch1-2')):
            with self.subTest(version=version):
                self.assertEqual(installer.arch_kernel_release(version), release)
        from cybexos.backends.arch.staging import _expected_stock_kernel_releases
        self.assertIn(installer.arch_kernel_release('6.18.2.arch1-1.1'), _expected_stock_kernel_releases('6.18.2.arch1-1.1'),
                      "a point rebuild reads as the updater's staging reads it")
        for version in ('6.18.2.zen1-1', '6.18.2-1', '', None, '6.18.2.arch1', '6.18.2.arch1-1.', '6.18.2.arch1-1.a'):
            with self.subTest(version=version):
                self.assertIsNone(installer.arch_kernel_release(version))

    def test_a_titlebars_plugin_built_for_another_hyprland_is_refused(self):
        original = Runner.pacstrap

        def pacstrap(runner, bootstrap):
            original(runner, bootstrap)
            (runner.target / 'usr/bin/Hyprland').write_bytes(elf_with_build_id('f' * 40))
        with patch.object(Runner, 'pacstrap', pacstrap), self.assertRaisesRegex(Failure, "Arch's Hyprland is newer"):
            self.install(plan())
        self.assertFalse(any(command[0] == 'useradd' for command in self.run.commands()))


    def test_pacstrap_installs_the_tested_snapshot_and_the_root_records_both_signed_serials(self):
        newer = SNAPSHOT.replace('2026/12/17', '2026/12/18')
        reviewed = manifest(holdSerial=4, testedSnapshotUrl=SNAPSHOT, testedSnapshotDate='2026-12-17')
        current = manifest(holdSerial=5, testedSnapshotUrl=newer, testedSnapshotDate='2026-12-18')
        self.install(plan(arch=binding(holdSerial=4, testedSnapshotUrl=SNAPSHOT)), signed=[reviewed, current])
        first, second = self.signed.call_args_list
        self.assertEqual(first.kwargs, {'minimum': 7, 'minimum_hold': 4})
        self.assertEqual(second.kwargs, {'minimum': 7, 'minimum_hold': 4, 'minimum_snapshot_date': '2026-12-17'})
        # The bootstrap came from Arch's ordinary mirror; its packages from the snapshot the canary tested.
        self.assertEqual(self.prepared[0]['mirror'], 'https://geo.mirror.pkgbuild.com/$repo/os/$arch')
        self.assertEqual(self.run.mirrorlist_at_pacstrap, f'Server = {newer}\n')
        kept = self.keep
        self.assertEqual((kept / 'etc/pacman.d/mirrorlist').read_text(), 'Server = https://geo.mirror.pkgbuild.com/$repo/os/$arch\n')
        state = json.loads((kept / 'var/lib/cybexos/arch-manifest-state.json').read_text())
        self.assertEqual((state['channels'], state['holdChannels'], state['testedSnapshotDates']),
                         ({'stable': 7}, {'stable': 5}, {'stable': '2026-12-18'}))
        installation = json.loads((kept / 'var/lib/cybexos/installation.json').read_text())
        self.assertEqual((installation['arch']['holdSerial'], installation['arch']['testedSnapshotUrl']), (5, newer))
        # Root 1 keeps its own copy of Software's choices for a rollback; /var is shared by every root.
        selected = {'schema': 1, 'packages': ['dbeaver', 'meld', 'zed']}
        self.assertEqual(json.loads((kept / 'etc/cybexos/software-selected.json').read_text()), selected)
        self.assertEqual(json.loads((kept / 'var/lib/cybexos/software-selected.json').read_text()), selected)

    def test_a_chosen_arch_mirror_also_serves_pacstrap(self):
        mirror = 'https://proxy.ci.example/arch/$repo/os/$arch'
        signed = manifest(holdSerial=4, testedSnapshotUrl=SNAPSHOT, testedSnapshotDate='2026-12-17')
        self.install(plan(), environment={'CYBEXOS_ARCH_MIRROR': mirror}, signed=[signed, signed])
        self.assertEqual(self.run.mirrorlist_at_pacstrap, f'Server = {mirror}\n')
        self.assertEqual((self.keep / 'etc/pacman.d/mirrorlist').read_text(), f'Server = {mirror}\n')

    def test_without_a_canary_record_the_state_records_only_the_channel(self):
        self.install(plan())
        state = json.loads((self.keep / 'var/lib/cybexos/arch-manifest-state.json').read_text())
        self.assertEqual(set(state), {'schema', 'channels', 'updatedAt'})
        self.assertEqual(self.run.mirrorlist_at_pacstrap, 'Server = https://geo.mirror.pkgbuild.com/$repo/os/$arch\n')
        self.assertNotIn('extraKernelParams', json.loads((self.keep / 'etc/cybexos/machine.json').read_text()))

    def test_a_hold_or_a_changed_channel_after_the_downloads_stops_before_the_disk_is_erased(self):
        signed = manifest(holdSerial=4, testedSnapshotUrl=SNAPSHOT, testedSnapshotDate='2026-12-17')
        older = manifest(holdSerial=4, testedSnapshotUrl=SNAPSHOT.replace('12/17', '12/16'), testedSnapshotDate='2026-12-16')
        cases = [(Failure('Arch Linux updates are on hold: canary failed. Install NixOS or try again later. '
                          'Nothing has been erased.'), 'on hold'),
                 (manifest(serial=8, holdSerial=4, testedSnapshotUrl=SNAPSHOT), 'newer generation'),
                 (manifest(), 'hold record is missing or older'),
                 (older, 'snapshot the canary tested is missing or older')]
        for second, message in cases:
            with self.subTest(message=message):
                self.prepared = None
                with self.assertRaisesRegex(Failure, message):
                    self.install(plan(), signed=[signed, second])
                commands = self.run.commands()
                self.assertIsNotNone(self.prepared, 'the downloads ran before the second check')
                self.assertFalse(any(command[0] in ('sgdisk', 'cryptsetup', 'mkfs.btrfs', 'mkfs.vfat', 'mount')
                                     for command in commands), 'no disk was touched')
                self.assertEqual(self.signed.call_count, 2)
                self.assertFalse(self.workspace.exists())

    def test_the_chosen_locale_is_generated_and_checked_in_the_new_root(self):
        self.install(plan(locale='de_DE.UTF-8'))
        commands = self.run.commands()
        generate, listed = commands.index(['locale-gen']), commands.index(['locale', '-a'])
        # After apply_machine_config wrote locale.conf, inside the new root, before the boot image.
        self.assertGreaterEqual(generate, self.applied_after)
        self.assertEqual(listed, generate + 1)
        self.assertLess(listed, commands.index(['mkinitcpio', '-P']))
        locale_gen = next(args for args, _ in self.run.calls if inner(args) == ['locale-gen'])
        self.assertEqual(locale_gen[:2], ['unshare', '--mount'])
        self.assertEqual(locale_gen[locale_gen.index('cybexos-arch') + 2:],
                         [str(self.temporary / 'target'), 'arch-chroot', '/mnt', 'locale-gen'])
        self.assertIn('de_DE.UTF-8 UTF-8', (self.keep / 'etc/locale.gen').read_text())
        self.assertEqual(self.run.generated, ['de_DE.UTF-8'])

    def test_a_locale_the_new_root_did_not_generate_stops_the_installation(self):
        with self.assertRaisesRegex(Failure, 'The new root did not generate the locale en_US.UTF-8'):
            self.install(plan(), locales=False)
        self.assertFalse(any(command[0] in ('useradd', 'mkinitcpio', 'grub-mkstandalone') for command in self.run.commands()))
        self.assertEqual(installer.arch_locale_name('en_US.UTF-8'), 'en_US.utf8')
        self.assertEqual(installer.arch_locale_name('sr_RS.UTF-8@latin'), 'sr_RS.utf8@latin')
        self.assertEqual(installer.arch_locale_name('C'), 'C')

    def test_a_verified_repository_pacman_cannot_read_stops_before_the_disk_is_erased(self):
        with self.assertRaisesRegex(Failure, "download user cannot read.*cybexos-install/repo has mode 0700.*Nothing has been erased"):
            self.install(plan(), private_repo=True)
        self.assertFalse(any(command[0] in ('sgdisk', 'cryptsetup', 'mkfs.btrfs', 'mkfs.vfat', 'mount', 'pacstrap')
                             for command in self.run.commands()), 'no disk was touched')
        self.assertFalse(self.workspace.exists())

    def test_a_newer_generation_behind_a_mirrored_repository_stops_before_the_disk_is_erased(self):
        with self.assertRaisesRegex(Failure, 'newer generation since your review'):
            self.install(plan(), environment={'CYBEXOS_ARCH_REPO_URL': 'https://proxy.ci.example/cybexos'},
                         signed=[manifest(serial=7), manifest(serial=8)])
        self.assertEqual(self.signed.call_count, 2)
        self.assertFalse(any(command[0] in ('sgdisk', 'cryptsetup', 'mkfs.btrfs', 'mkfs.vfat', 'mount')
                             for command in self.run.commands()), 'no disk was touched')

    def test_extra_kernel_parameters_reach_machine_json_and_root_1_s_boot_entry(self):
        self.install(plan(serialConsole=True), environment={'CYBEXOS_EXTRA_KERNEL_PARAMS': 'console=ttyS0,115200n8 loglevel=7'})
        machine = json.loads((self.keep / 'etc/cybexos/machine.json').read_text())
        self.assertEqual(machine['extraKernelParams'], ['console=tty0', 'console=ttyS0,115200n8', 'loglevel=7'])
        snapshot = json.loads((self.keep / 'efi/cybexos/snapshots/1.json').read_text())
        params = snapshot['kernelParams']
        self.assertEqual(params[-3:], ['console=tty0', 'console=ttyS0,115200n8', 'loglevel=7'])
        self.assertEqual(len(params), len(set(params)))
        self.assertIn('lsm=landlock,lockdown,yama,integrity,apparmor,bpf', params)
        self.assertIn('console=ttyS0,115200n8', (self.keep / 'efi/EFI/CybexOS/grub.cfg').read_text())

    def test_a_reserved_extra_kernel_parameter_stops_before_any_command(self):
        with self.assertRaisesRegex(Failure, 'not allowed.*Nothing has been erased'):
            self.install(plan(), environment={'CYBEXOS_EXTRA_KERNEL_PARAMS': 'console=ttyS0 root=/dev/sdb2'})
        self.assertEqual(self.run.calls, [])
        self.signed.assert_not_called()

    def test_public_system_directories_are_0755_under_the_installer_s_private_umask(self):
        previous = os.umask(0o077)
        try:
            self.install(plan())
            self.assertEqual(os.umask(0o077), 0o077, "the installer's private umask returns afterwards")
        finally:
            os.umask(previous)
        for relative in ('', 'usr', 'usr/lib', 'usr/lib/sysimage', 'usr/lib/sysimage/pacman', 'usr/lib/sysimage/dkms',
                         'var', 'var/lib', 'var/log', 'var/cache/pacman/pkg', 'home', 'etc', 'etc/cybexos',
                         'var/lib/cybexos'):
            with self.subTest(path='/' + relative):
                self.assertEqual(stat.S_IMODE((self.keep / relative).stat().st_mode), 0o755)
        for relative in ('home/tester/.config', 'home/tester/.config/cybexos'):
            with self.subTest(path='/' + relative):
                self.assertEqual(stat.S_IMODE((self.keep / relative).stat().st_mode), 0o700)
        self.assertEqual(stat.S_IMODE((self.keep / 'home/tester/.config/cybexos/input.json').stat().st_mode), 0o600)
        self.assertEqual(stat.S_IMODE((self.keep / 'etc/crypttab.initramfs').stat().st_mode), 0o600)
        self.assertIn('umask 022', installer.ARCH_ISOLATE)

    def test_mkdir_public_creates_only_missing_directories_0755(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-arch-public-')
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        (root / 'var').mkdir(mode=0o700)
        (root / 'var').chmod(0o1777)
        previous = os.umask(0o077)
        try:
            installer.mkdir_public(root / 'var/lib/sysimage/pacman', root)
        finally:
            os.umask(previous)
        self.assertEqual(stat.S_IMODE((root / 'var').stat().st_mode), 0o1777, 'an existing directory keeps its mode')
        for relative in ('var/lib', 'var/lib/sysimage', 'var/lib/sysimage/pacman'):
            self.assertEqual(stat.S_IMODE((root / relative).stat().st_mode), 0o755)
        (root / 'file').write_text('')
        with self.assertRaisesRegex(Failure, 'not a directory'):
            installer.mkdir_public(root / 'file/below', root)

    def test_a_public_directory_pacstrap_left_private_stops_the_installation(self):
        original = Runner.pacstrap

        def private(runner, bootstrap):
            original(runner, bootstrap)
            (runner.target / 'usr/lib').chmod(0o700)
        with patch.object(Runner, 'pacstrap', private), \
                self.assertRaisesRegex(Failure, r"/usr/lib is not readable by everyone \(mode 0700\)"):
            self.install(plan())
        self.assertFalse(any(command[0] in ('systemctl', 'useradd', 'grub-mkstandalone') for command in self.run.commands()))


class GraphicalArchTests(unittest.TestCase):
    """The JSON protocol: an Arch review binds its generation, and only that review installs."""

    def run_protocol(self, requests):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-arch-protocol-')
        self.addCleanup(directory.cleanup)
        etc = Path(directory.name)
        (etc / 'installer-defaults.json').write_text(json.dumps({key: True for key in installer.FEATURES}))
        (etc / 'installer-layout.json').write_text(json.dumps({'minimumDiskGiB': 64, 'espGiB': 16}))
        disk = {'path': '/dev/vda', 'serial': 'QA-DISK', 'type': 'disk', 'model': 'QA', 'size': 80 * 1024**3}
        self.arch, self.nixos = [], []
        lines = ''.join(json.dumps(request) + '\n' for request in requests)
        output = io.StringIO()
        with contextlib.ExitStack() as stack:
            for fixture in (patch.object(installer, 'ETC', etc), patch.object(installer, 'JSON_UI', True),
                            patch.object(installer, 'known_timezone', return_value=True),
                            patch.object(installer, 'check_platform'), patch.object(installer, 'detect', return_value=hardware()),
                            patch.object(installer, 'disks', return_value=[disk]), patch.object(installer, 'disk_guard'),
                            patch.object(installer, 'ensure_network'),
                            patch.object(installer, 'resolve_source', return_value=('path:/source', 'revision', 'nar', 'stable', 'TEST')),
                            patch.object(installer.random_secrets, 'token_urlsafe', return_value='review-token'),
                            patch.object(installer, 'arch_review', side_effect=lambda candidate, *_, **__: {**candidate, 'arch': binding()}),
                            patch.object(installer, 'install_arch', side_effect=lambda *args, **kwargs: self.arch.append(copy.deepcopy(args[:2]))),
                            patch.object(installer, 'install', side_effect=lambda *args, **kwargs: self.nixos.append(args[0])),
                            patch.object(installer.sys, 'stdin', io.StringIO(lines)), contextlib.redirect_stdout(output)):
                stack.enter_context(fixture)
            self.output = output
            installer.graphical_session(installer.argparse.Namespace(serial_console=False, development_source=None), Mock(return_value=''))
        return [json.loads(line) for line in output.getvalue().splitlines()]

    def test_an_arch_review_binds_its_generation_and_its_token_installs_it(self):
        with self.assertRaises(installer.Cancelled):
            self.run_protocol([{'action': 'review', 'plan': plan()}, {'action': 'cancel'}])
        review = next(e for e in map(json.loads, self.output.getvalue().splitlines()) if e['event'] == 'review')
        self.assertEqual(review['plan']['arch'], binding())
        self.assertTrue(review['token'].startswith('review-token.'))
        token = review['token']
        events = self.run_protocol([{'action': 'review', 'plan': plan()},
                                    {'action': 'install', 'confirmed': True, 'token': token, 'secrets': {'password': PASSWORD}}])
        self.assertEqual(events[-1]['event'], 'complete')
        self.assertEqual(self.arch, [(plan(arch=binding()), {'password': PASSWORD})])
        self.assertEqual(self.nixos, [])
        self.assertNotIn(PASSWORD, self.output.getvalue())

    def test_the_plain_random_part_of_an_arch_token_does_not_install(self):
        with self.assertRaisesRegex(Failure, 'Review and explicitly confirm'):
            self.run_protocol([{'action': 'review', 'plan': plan()},
                               {'action': 'install', 'confirmed': True, 'token': 'review-token', 'secrets': {'password': PASSWORD}}])
        self.assertEqual(self.arch, [])

    def test_a_nixos_review_still_installs_nixos(self):
        nixos = {key: value for key, value in plan().items() if key not in ('software',)}
        nixos.update(base='nixos', software={'packages': ['gimp']})
        events = self.run_protocol([{'action': 'review', 'plan': nixos},
                                    {'action': 'install', 'confirmed': True, 'token': 'review-token', 'secrets': {'password': PASSWORD}}])
        self.assertEqual(events[-1]['event'], 'complete')
        self.assertEqual(self.nixos, [nixos])
        self.assertEqual(self.arch, [])


if __name__ == '__main__':
    unittest.main()
