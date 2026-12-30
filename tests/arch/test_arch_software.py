"""Hermetic unit tests for Arch software, region, pointers, maintenance, health & ArchBackend."""
from __future__ import annotations

import hashlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))

from cybexos.backends import OSBackend, get_backend
from cybexos.backends.arch import (
    ArchBackend,
    automatic as arch_automatic,
    boot as arch_boot,
    health as arch_health,
    maintenance as arch_maintenance,
    pointers as arch_pointers,
    region as arch_region,
    software as arch_software,
)
from cybexos.common import CommandFailure, Failure, atomic


def write_pkg(
    root: Path, name: str, version: str, *, depends=(), explicit=True, desktop=None,
) -> None:
    pkg_dir = root / 'usr/lib/sysimage/pacman/local' / f'{name}-{version}'
    pkg_dir.mkdir(parents=True, exist_ok=True)
    lines = ['%NAME%', name, '', '%VERSION%', version, '', '%DESC%', f'{name} description', '']
    if depends:
        lines.extend(['%DEPENDS%', *depends, ''])
    if not explicit:
        lines.extend(['%REASON%', '1', ''])
    (pkg_dir / 'desc').write_text('\n'.join(lines) + '\n', encoding='utf-8')
    if desktop:
        desk_rel = f'usr/share/applications/{desktop}'
        desk_file = root / desk_rel
        desk_file.parent.mkdir(parents=True, exist_ok=True)
        desk_file.write_text(
            f'[Desktop Entry]\nType=Application\nName={name.title()}\nIcon={name}\n'
        )
        (pkg_dir / 'files').write_text(f'%FILES%\n{desk_rel}\n', encoding='utf-8')


class ArchSoftwareRegionAndContractTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='cybexos-arch-sw-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.live = self.root / 'live'
        self.state = self.root / 'state'
        self.state.mkdir()
        self.live.mkdir()

    def test_pacman_inventory_classifies_cybexos_software_and_personal_origins(self):
        write_pkg(self.live, 'cybexos-system', '2.0.0-1', depends=('hyprland', 'mesa'))
        write_pkg(self.live, 'hyprland', '0.56.2-1', explicit=False)
        write_pkg(self.live, 'mesa', '24.3.4-1', explicit=False)
        write_pkg(self.live, 'gimp', '3.0.0-1', explicit=True, desktop='gimp.desktop')
        write_pkg(self.live, 'neovim', '0.10.4-1', explicit=True)

        selected_path = self.state / 'software-selected.json'
        arch_software.write_selected(['gimp'], selected_path)

        inv = arch_software.build_software_inventory(self.live, selected_path=selected_path)
        by_name = {pkg['name']: pkg for pkg in inv['packages']}
        self.assertEqual(by_name['cybexos-system']['origins'], ['cybexos'])
        self.assertEqual(by_name['hyprland']['origins'], ['cybexos'])
        self.assertEqual(by_name['gimp']['origins'], ['software'])
        self.assertEqual(by_name['gimp']['apps'][0]['id'], 'gimp.desktop')
        self.assertEqual(by_name['neovim']['origins'], ['personal'])

        # Refuses removing a cybexos-owned package.
        arch_software.write_selected(['gimp', 'hyprland'], selected_path)
        with self.assertRaisesRegex(Failure, 'system-managed'):
            arch_software.plan_software_change(
                {'packages': ['gimp'], 'previous': ['gimp', 'hyprland']},
                root=self.live,
                selected_path=selected_path,
            )

    def test_catalogue_merge_arch_flathub_and_vendor_recipes(self):
        write_pkg(self.live, 'gimp', '3.0.0-1', explicit=True, desktop='gimp.desktop')
        selected_path = self.state / 'software-selected.json'
        arch_software.write_selected(['gimp'], selected_path)

        vendor_dir = self.root / 'vendor'
        vendor_dir.mkdir()
        (vendor_dir / 'vscode.json').write_text(json.dumps({
            'id': 'vscode',
            'name': 'Visual Studio Code',
            'version': '1.98.0',
            'url': 'https://update.code.visualstudio.com/1.98.0/linux-x64/stable',
            'sha256': 'a' * 64,
        }))

        cat = arch_software.catalogue(
            root=self.live,
            selected_path=selected_path,
            source=ROOT / 'desktop/software',
            vendor_dirs=[vendor_dir],
            available_versions={'gimp': '3.0.2-1', 'okular': '24.12.0-1'},
        )
        apps_by_id = {app['id']: app for app in cat['apps']}
        self.assertEqual(apps_by_id['gimp']['delivery'], 'native')
        self.assertTrue(apps_by_id['gimp']['installed'])
        self.assertEqual(apps_by_id['gimp']['owner'], 'software')
        self.assertEqual(apps_by_id['okular']['archPackage'], 'okular')
        self.assertEqual(apps_by_id['vscode']['delivery'], 'vendor')
        self.assertEqual(apps_by_id['vscode']['vendorRecipe'], 'vscode')
        self.assertEqual(apps_by_id['slack']['delivery'], 'flathub')
        self.assertEqual(apps_by_id['slack']['flathub'], 'com.slack.Slack')

        # software_search and software_check parse pacman -Ss and pacman -Si cleanly.
        def fake_pacman(*args, **kwargs):
            if '-Ss' in args:
                return 'extra/ripgrep 14.1.1-1\n    A search tool like grep\n'
            if '-Si' in args:
                return (
                    'Repository      : extra\n'
                    'Name            : ripgrep\n'
                    'Version         : 14.1.1-1\n'
                    'Download Size   : 1.50 MiB\n'
                    'Description     : A search tool like grep\n'
                )
            return ''

        srch = arch_software.search(
            'ripgrep', root=self.live, selected_path=selected_path, run=fake_pacman,
        )
        self.assertEqual(srch['total'], 1)
        self.assertEqual(srch['results'][0]['attribute'], 'ripgrep')

        chk = arch_software.check(
            ['ripgrep'], source=ROOT / 'desktop/software', run=fake_pacman,
        )
        self.assertTrue(chk['prebuilt'])
        self.assertEqual(chk['packages']['ripgrep']['version'], '14.1.1-1')
        self.assertGreater(chk['downloadBytes'], 1024 * 1024)

    def test_onepassword_search_and_install_use_the_native_vendor_recipe(self):
        selected = self.state / 'software-selected.json'
        options = dict(root=self.live, selected_path=selected, vendor_dirs=[ROOT / 'arch/vendor'])
        def search():
            return arch_software.search('1Password', **options, run=lambda *a, **kw: '')['results']
        self.assertEqual(search(), [])
        marker = self.live / 'etc/cybexos/proprietary-enabled'
        marker.parent.mkdir(parents=True)
        marker.touch()
        row, = search()
        self.assertEqual((row['attribute'], row['repo'], row['installed']), ('1password', 'vendor', False))
        plan = arch_software.plan_software_change({'previous': [], 'packages': [row['attribute']]}, **options)
        self.assertEqual((plan['add'], plan['addVendor']), ([], ['1password']))
        write_pkg(self.live, '1password', '8.12.50-2', desktop='com.onepassword.OnePassword.desktop')
        self.assertTrue(search()[0]['installed'])

    def test_vendor_recipes_indexed_by_id_and_aliases(self):
        recipes = arch_software.load_vendor_recipes([ROOT / 'arch/vendor'])
        self.assertIn('chrome', recipes)
        self.assertIn('google-chrome', recipes)
        self.assertIs(recipes['chrome'], recipes['google-chrome'])
        self.assertEqual(recipes['google-chrome']['id'], 'chrome')

        selected_path = self.state / 'software-selected.json'
        cat = arch_software.catalogue(
            root=self.live,
            selected_path=selected_path,
            source=ROOT / 'desktop/software',
            vendor_dirs=[ROOT / 'arch/vendor'],
            available_versions={},
        )
        apps_by_id = {app['id']: app for app in cat['apps']}
        self.assertEqual(apps_by_id['chrome']['delivery'], 'vendor')
        self.assertEqual(apps_by_id['chrome']['vendorRecipe'], 'chrome')

        roles = {role['id']: {opt['id']: opt for opt in role['options']} for role in cat['roles']}
        self.assertFalse(cat['allowUnfree'])
        self.assertEqual(roles['browser']['vivaldi']['unavailable'], 'unfree')
        self.assertEqual(roles['browser']['ardia']['unavailable'], '')
        self.assertEqual(roles['browser']['ardia']['vendorRecipe'], 'ardia')
        self.assertEqual(roles['browser']['ardia']['desktop'], 'ardia.desktop')
        self.assertEqual(roles['browser']['chromium']['desktop'], 'chromium.desktop')
        self.assertEqual(roles['password']['bitwarden']['archPackage'], 'bitwarden')
        self.assertEqual(roles['password']['protonpass']['flathub'], 'me.proton.Pass')

        def fake_missing(*args, **kwargs):
            raise Failure('not in pacman')

        chk = arch_software.check(
            ['chrome', 'google-chrome'],
            source=ROOT / 'desktop/software',
            vendor_dirs=[ROOT / 'arch/vendor'],
            run=fake_missing,
        )
        self.assertTrue(chk['prebuilt'])
        self.assertTrue(chk['packages']['chrome']['vendor'])
        self.assertTrue(chk['packages']['google-chrome']['vendor'])
        self.assertEqual(
            chk['packages']['chrome']['version'],
            chk['packages']['google-chrome']['version'],
        )

    def test_attribute_translation_vendor_separation_and_graceful_pacman_si(self):
        selected_path = self.state / 'software-selected.json'
        arch_software.write_selected(['gimp'], selected_path)

        # plan_software_change translates Nix attributes consistently & separates vendor recipes!
        plan = arch_software.plan_software_change(
            {
                'previous': ['gimp'],
                'packages': [
                    'gimp', 'zed-editor', 'kdePackages.okular', 'libreoffice', 'google-chrome',
                ],
            },
            root=self.live,
            selected_path=selected_path,
            source=ROOT / 'desktop/software',
            vendor_dirs=[ROOT / 'arch/vendor'],
        )
        self.assertEqual(plan['add'], ['libreoffice-fresh', 'okular', 'zed'])
        self.assertEqual(plan['addVendor'], ['chrome'])
        self.assertEqual(plan['remove'], [])
        self.assertEqual(
            plan['packages'],
            ['gimp', 'google-chrome', 'libreoffice-fresh', 'okular', 'zed'],
        )

        # Graceful pacman -Si: one missing package (e.g. steam with multilib off) keeps others!
        def fake_partial_si(*args, **kwargs):
            if '-Si' in args:
                pkgs = args[args.index('-Si') + 1:]
                if len(pkgs) > 1:
                    raise CommandFailure(
                        'pacman',
                        1,
                        'Repository      : extra\n'
                        'Name            : zed\n'
                        'Version         : 0.175.0-1\n'
                        'Download Size   : 45.00 MiB\n'
                        '\n'
                        'Repository      : extra\n'
                        'Name            : okular\n'
                        'Version         : 24.12.2-1\n'
                        'Download Size   : 8.00 MiB\n'
                        '\n'
                        "error: package 'steam' was not found\n",
                    )
            return ''

        chk = arch_software.check(
            ['zed-editor', 'kdePackages.okular', 'steam', 'google-chrome'],
            source=ROOT / 'desktop/software',
            vendor_dirs=[ROOT / 'arch/vendor'],
            run=fake_partial_si,
        )
        self.assertEqual(chk['packages']['zed-editor']['state'], 'prebuilt')
        self.assertEqual(chk['packages']['zed-editor']['version'], '0.175.0-1')
        self.assertEqual(chk['packages']['kdePackages.okular']['version'], '24.12.2-1')
        self.assertEqual(chk['packages']['steam']['state'], 'unavailable')
        self.assertTrue(chk['packages']['google-chrome']['vendor'])
        self.assertEqual(chk['packages']['google-chrome']['vendorRecipe'], 'chrome')

        # catalogue() also preserves versions for all valid packages when one package is missing.
        cat = arch_software.catalogue(
            root=self.live,
            selected_path=selected_path,
            source=ROOT / 'desktop/software',
            vendor_dirs=[ROOT / 'arch/vendor'],
            run=fake_partial_si,
        )
        apps_by_id = {app['id']: app for app in cat['apps']}
        self.assertEqual(apps_by_id['zed']['version'], '0.175.0-1')
        self.assertEqual(apps_by_id['okular']['version'], '24.12.2-1')

    def test_immediate_region_validation_locale_gen_and_cli(self):
        zoneinfo = self.root / 'zoneinfo'
        (zoneinfo / 'Europe').mkdir(parents=True)
        (zoneinfo / 'Europe/Amsterdam').write_bytes(b'TZif')
        supported = self.root / 'SUPPORTED'
        supported.write_text('en_US.UTF-8 UTF-8\nnl_NL.UTF-8 UTF-8\n')
        locale_gen = self.root / 'locale.gen'
        locale_gen.write_text('#en_US.UTF-8 UTF-8\n#nl_NL.UTF-8 UTF-8\n')
        machine_json = self.root / 'machine.json'
        machine_json.write_text(json.dumps({
            'schema': 1, 'timezone': 'UTC', 'locale': 'en_US.UTF-8', 'keyboard': 'us',
        }))

        calls = []

        def fake_run(*args, **kwargs):
            calls.append(args)
            if args[:2] == ('localectl', 'list-keymaps'):
                return 'us\nnl\nde-latin1\n'
            return ''

        # Invalid timezone or locale rejected before any command runs.
        with self.assertRaises(Failure):
            arch_region.apply_region(
                timezone='../etc/passwd',
                run=fake_run,
                zoneinfo_dir=zoneinfo,
                supported_path=supported,
                locale_gen_path=locale_gen,
            )
        with self.assertRaises(Failure):
            arch_region.apply_region(
                locale='xx_FAKE.UTF-8',
                run=fake_run,
                zoneinfo_dir=zoneinfo,
                supported_path=supported,
                locale_gen_path=locale_gen,
            )
        self.assertEqual(calls, [])

        # Valid change applies immediately, uncomments locale.gen, and reports reloginRequired=True.
        res = arch_region.apply_region(
            timezone='Europe/Amsterdam',
            locale='nl_NL.UTF-8',
            keymap='nl',
            run=fake_run,
            zoneinfo_dir=zoneinfo,
            supported_path=supported,
            locale_gen_path=locale_gen,
            machine_path=machine_json,
        )
        self.assertTrue(res['applied'])
        self.assertTrue(res['reloginRequired'])
        self.assertIn('nl_NL.UTF-8 UTF-8\n', locale_gen.read_text())
        self.assertIn(('timedatectl', 'set-timezone', 'Europe/Amsterdam'), calls)
        self.assertIn(('locale-gen',), calls)
        self.assertIn(('localectl', 'set-locale', 'LANG=nl_NL.UTF-8'), calls)
        self.assertIn(('localectl', 'set-keymap', 'nl'), calls)
        updated_machine = json.loads(machine_json.read_text())
        self.assertEqual(updated_machine['timezone'], 'Europe/Amsterdam')
        self.assertEqual(updated_machine['locale'], 'nl_NL.UTF-8')
        self.assertEqual(updated_machine['keyboard'], 'nl')

        # Polkit security: cybexos-arch-region refuses arbitrary path override flags and non-root.
        cli_env = os.environ | {'PYTHONPATH': str(ROOT / 'lifecycle')}
        for bad_flag in (
            ['--locale-gen', str(locale_gen)],
            ['--zoneinfo', str(zoneinfo)],
            ['--supported', str(supported)],
            ['--machine', str(machine_json)],
            ['--root', str(self.root)],
        ):
            with self.subTest(bad_flag=bad_flag[0]):
                rejected = subprocess.run(
                    [
                        sys.executable, '-B', str(ROOT / 'lifecycle/bin/cybexos-arch-region'),
                        '--timezone', 'Europe/Amsterdam', *bad_flag,
                    ],
                    env=cli_env, capture_output=True, text=True,
                )
                self.assertNotEqual(rejected.returncode, 0)
                self.assertIn('unrecognized arguments', rejected.stderr)

        if os.geteuid() != 0:
            non_root = subprocess.run(
                [
                    sys.executable, '-B', str(ROOT / 'lifecycle/bin/cybexos-arch-region'),
                    '--timezone', 'Europe/Amsterdam', '--json',
                ],
                env=cli_env, capture_output=True, text=True,
            )
            self.assertNotEqual(non_root.returncode, 0)
            self.assertIn('Administrator authentication is required', non_root.stderr)

    def test_pointers_verified_archive_install_and_remove(self):
        buf = io.BytesIO()
        with tarfile.open(fileobj=buf, mode='w:gz') as tar:
            info = tarfile.TarInfo('CoolCursor/cursors/default')
            data = b'Xcur\x10\x00\x00\x00'
            info.size = len(data)
            tar.addfile(info, io.BytesIO(data))
        archive = buf.getvalue()
        sha = hashlib.sha256(archive).hexdigest()

        manifest = self.root / 'pointers.json'
        manifest.write_text(json.dumps({
            'schema': 1,
            'themes': {
                'CoolCursor': {
                    'url': 'https://example.org/cool-cursor.tar.gz',
                    'sha256': sha,
                },
            },
        }))
        icons = self.root / 'icons'

        # Checksum mismatch fails closed.
        with self.assertRaisesRegex(Failure, 'checksum mismatch'):
            arch_pointers.install_theme(
                'CoolCursor', icons_dir=icons, system_icons_dir=self.root / 'no-sys',
                manifest_path=manifest, fetcher=lambda _u: b'corrupted',
            )

        res = arch_pointers.install_theme(
            'CoolCursor', icons_dir=icons, system_icons_dir=self.root / 'no-sys',
            manifest_path=manifest, fetcher=lambda _u: archive,
        )
        self.assertTrue(res['success'])
        self.assertTrue((icons / 'CoolCursor/cursors/default').is_file())
        self.assertEqual(len(arch_pointers.list_installed(icons_dir=icons)), 1)

        rem = arch_pointers.remove_theme('CoolCursor', icons_dir=icons)
        self.assertTrue(rem['removed'])
        self.assertFalse((icons / 'CoolCursor').exists())

    def test_maintenance_policy_and_protected_snapshot_cleanup(self):
        roots = self.root / 'btrfs/@roots'
        efi = self.root / 'efi'
        efi.mkdir()
        now_ts = 100 * 86400

        # Create 7 confirmed snapshots; policy keeps 5 confirmed & 30 days.
        tx_ids = [f'{i:032x}' for i in range(1, 8)]
        for idx, tx_id in enumerate(tx_ids):
            snap_dir = roots / tx_id
            (snap_dir / 'boot').mkdir(parents=True)
            (snap_dir / 'boot/vmlinuz-linux').write_bytes(f'k-{idx}'.encode())
            (snap_dir / 'boot/initramfs-linux.img').write_bytes(f'i-{idx}'.encode())
            created = now_ts - (7 - idx) * 15 * 86400  # oldest are > 30 days old!
            arch_boot.install_snapshot_blobs(
                efi, snap_dir, tx_id, cybexos_version=f'2.0.{idx}',
                kernel_version='6.13.1', root_uuid='u1', created_at=created,
            )
            tx_dir = self.state / 'transactions' / tx_id
            tx_dir.mkdir(parents=True)
            atomic(tx_dir / 'deployment.json', {
                'id': tx_id, 'snapshotId': tx_id,
                'previousSnapshotId': tx_ids[idx - 1] if idx > 0 else tx_id,
                'createdAt': created, 'scope': 'both',
            })
            atomic(tx_dir / 'good.json', {'at': created})

        active_id = tx_ids[-1]
        deleted_snaps = []

        def fake_run(*args, **kwargs):
            if args[:3] == ('btrfs', 'subvolume', 'list'):
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'delete'):
                p = Path(args[-1])
                deleted_snaps.append(p.name)
                if p.exists():
                    for child in sorted(p.rglob('*'), reverse=True):
                        child.unlink() if child.is_file() else child.rmdir()
                    p.rmdir()
                return ''
            return ''

        maint = arch_maintenance.ArchMaintenance(
            state=self.state, roots_dir=roots, live_root=self.live, efi_dir=efi,
            run=fake_run, active_root_fn=lambda: active_id, now=lambda: now_ts,
            check_grub_script=False,
        )
        # Immediate policy update writes maintenance-policy.json directly.
        pol_res = maint.update_policy({
            'previous': {'automatic': True, 'keepConfirmed': 5, 'keepDays': 30},
            'policy': {'automatic': True, 'keepConfirmed': 5, 'keepDays': 30},
        })
        self.assertTrue(pol_res['applied'])

        preview = maint.preview()
        # tx_ids[0] is outside 5 newest AND older than 30 days AND not fallback of any kept!
        self.assertIn(tx_ids[0], preview['candidates'])
        self.assertNotIn(active_id, preview['candidates'])

        cleaned = maint.clean(preview['id'], preview['token'])
        self.assertEqual(cleaned['state'], 'done')
        self.assertIn(tx_ids[0], deleted_snaps)
        self.assertTrue((roots / active_id).is_dir())
        self.assertTrue((self.state / 'transactions' / tx_ids[0] / 'retired.json').is_file())

    def test_automatic_weekly_cadence_and_arch_backend_contract_parity(self):
        # Verify get_backend('arch') returns ArchBackend implementing OSBackend!
        backend = get_backend('arch', state=self.state, live_root=self.live)
        self.assertIsInstance(backend, OSBackend)
        self.assertIsInstance(backend, ArchBackend)
        self.assertEqual(backend.name, 'arch')
        caps = backend.capabilities()
        self.assertTrue(caps['immediateRegion'])
        self.assertTrue(caps['supportsRepoRebuildHold'])
        self.assertTrue(caps['immediateMaintenancePolicy'])
        self.assertTrue(caps['rebootRequiredForUpdates'])
        self.assertFalse(caps['separateUpdateSources'])

        # Weekly cadence and rebuildHold calm wait in automatic.tick().
        self.assertEqual(arch_automatic.WEEKLY_SECONDS, 7 * 24 * 3600)
        submitted = []

        def enqueue(st, action, values):
            submitted.append((action, values))
            return {'accepted': True, 'requestId': 'd' * 32}

        # rebuildHold pauses automatic preparation calmly.
        res_held = arch_automatic.tick(
            backend, 'prepare',
            enqueue=enqueue,
            status=lambda: {'state': 'idle', 'installedIdentity': 'id1'},
            discover=lambda: {
                'rebuildHold': {'active': True},
                'arch': {'state': 'available', 'available': 's1'},
            },
            is_metered=lambda: False,
            now=lambda: 1000.0,
        )
        self.assertEqual(res_held, {'skipped': 'held'})
        self.assertEqual(submitted, [])

        # Health check verifies health-services.json + active Btrfs root ID.
        mountinfo = self.root / 'mountinfo'
        mountinfo.write_text(
            '29 1 0:25 /@roots/snapA / rw - btrfs /dev/sda2 rw,subvol=/@roots/snapA\n'
        )
        decl = {'schema': 1, 'units': ['NetworkManager.service'], 'userUnits': []}
        ok_health = arch_health.check(
            'system',
            run=lambda *a, **kw: 'active\n',
            declaration=decl,
            mountinfo_path=mountinfo,
            expected_root_id='snapA',
        )
        self.assertTrue(ok_health['ok'])
        self.assertEqual(ok_health['activeRootId'], 'snapA')

        with self.assertRaisesRegex(Failure, 'does not match expected'):
            arch_health.check(
                'system',
                run=lambda *a, **kw: 'active\n',
                declaration=decl,
                mountinfo_path=mountinfo,
                expected_root_id='snapB',
            )

    def test_maintenance_cleans_initial_root_aborted_intents_and_orphans_while_protecting(self):
        roots = self.root / 'btrfs-orphans/@roots'
        efi = self.root / 'efi-orphans'
        efi.mkdir()
        now_ts = 120 * 86400

        # Initial root `1` (no deployment.json, only EFI manifest) older than 30 days.
        init_root = roots / '1'
        (init_root / 'boot').mkdir(parents=True)
        (init_root / 'boot/vmlinuz-linux').write_bytes(b'k-init')
        (init_root / 'boot/initramfs-linux.img').write_bytes(b'i-init')
        arch_boot.install_snapshot_blobs(
            efi, init_root, '1', cybexos_version='2.0.0',
            kernel_version='6.13.0', root_uuid='u1', created_at=now_ts - 90 * 86400,
        )
        (roots / '1-base').mkdir(parents=True)

        # 6 confirmed updates tx[0..5] so keepConfirmed=5 retains tx[1..5] + tx[0] (fallback of tx[1]),
        # while initial root `1` is unprotected and older than 30 days!
        tx_ids = [f'{i + 10:032x}' for i in range(6)]
        for idx, tx_id in enumerate(tx_ids):
            snap = roots / tx_id
            (snap / 'boot').mkdir(parents=True)
            (snap / 'boot/vmlinuz-linux').write_bytes(f'k-{idx}'.encode())
            (snap / 'boot/initramfs-linux.img').write_bytes(f'i-{idx}'.encode())
            created = now_ts - (6 - idx) * 10 * 86400
            arch_boot.install_snapshot_blobs(
                efi, snap, tx_id, cybexos_version=f'2.0.{idx + 1}',
                kernel_version='6.13.1', root_uuid='u1', created_at=created,
            )
            tx_dir = self.state / 'transactions' / tx_id
            tx_dir.mkdir(parents=True)
            atomic(tx_dir / 'deployment.json', {
                'id': tx_id, 'snapshotId': tx_id,
                'previousSnapshotId': tx_ids[idx - 1] if idx > 0 else '1',
                'createdAt': created, 'scope': 'both',
            })
            atomic(tx_dir / 'good.json', {'at': created})
            (roots / f'{tx_id}-base').mkdir(parents=True)

        # tx[0] is older than 30d, and tx[1] protects tx[0] as previousSnapshotId,
        # so mark tx[0] already retired OR add 7th confirmed so tx[0] is also retired/old:
        # Here make tx[0] older than 30d and give tx[1] previousSnapshotId=tx[1] so `1` is unprotected!
        atomic(self.state / 'transactions' / tx_ids[1] / 'deployment.json', {
            'id': tx_ids[1], 'snapshotId': tx_ids[1],
            'previousSnapshotId': tx_ids[1],
            'createdAt': now_ts - 50 * 86400, 'scope': 'both',
        })
        atomic(self.state / 'transactions' / tx_ids[0] / 'deployment.json', {
            'id': tx_ids[0], 'snapshotId': tx_ids[0],
            'previousSnapshotId': '1',
            'createdAt': now_ts - 80 * 86400, 'scope': 'both',
        })

        # Aborted staging candidate with intent.json (older than ABANDONED) -> eligible!
        aborted_old_id = 'a' * 32
        (roots / aborted_old_id).mkdir(parents=True)
        aborted_old_dir = self.state / 'transactions' / aborted_old_id
        aborted_old_dir.mkdir(parents=True)
        atomic(aborted_old_dir / 'intent.json', {
            'schema': 1, 'id': aborted_old_id, 'snapshotId': aborted_old_id,
            'createdAt': now_ts - 5 * 86400,
        })

        # Recent aborted staging candidate with intent.json (< ABANDONED) -> protected!
        aborted_fresh_id = 'b' * 32
        (roots / aborted_fresh_id).mkdir(parents=True)
        aborted_fresh_dir = self.state / 'transactions' / aborted_fresh_id
        aborted_fresh_dir.mkdir(parents=True)
        atomic(aborted_fresh_dir / 'intent.json', {
            'schema': 1, 'id': aborted_fresh_id, 'snapshotId': aborted_fresh_id,
            'createdAt': now_ts - 3600,
        })

        # Arbitrary user-created @roots/* subvolumes MUST NEVER be deleted!
        user_backup = roots / 'user-manual-backup'
        user_backup.mkdir(parents=True)
        old_mtime = now_ts - 10 * 86400
        os.utime(user_backup, (old_mtime, old_mtime))

        user_backup_base = roots / 'user-manual-backup-base'
        user_backup_base.mkdir(parents=True)
        os.utime(user_backup_base, (old_mtime, old_mtime))

        # Demonstrably Cybex-managed orphan with EFI manifest -> eligible once old!
        efi_orphan = roots / 'efi-orphan-snap'
        (efi_orphan / 'boot').mkdir(parents=True)
        (efi_orphan / 'boot/vmlinuz-linux').write_bytes(b'k-orphan')
        (efi_orphan / 'boot/initramfs-linux.img').write_bytes(b'i-orphan')
        arch_boot.install_snapshot_blobs(
            efi, efi_orphan, 'efi-orphan-snap', cybexos_version='2.0.0',
            kernel_version='6.13.0', root_uuid='u1', created_at=now_ts - 90 * 86400,
        )

        # Dangling old `-base` snapshot belonging to a known Cybex transaction -> eligible!
        retired_tx_id = 'c' * 32
        retired_tx_dir = self.state / 'transactions' / retired_tx_id
        retired_tx_dir.mkdir(parents=True)
        atomic(retired_tx_dir / 'intent.json', {
            'schema': 1, 'id': retired_tx_id, 'snapshotId': retired_tx_id,
            'baseSnapshotId': f'{retired_tx_id}-base', 'createdAt': now_ts - 15 * 86400,
        })
        atomic(retired_tx_dir / 'retired.json', {'at': now_ts - 10 * 86400})
        dangling_base = roots / f'{retired_tx_id}-base'
        dangling_base.mkdir(parents=True)
        os.utime(dangling_base, (old_mtime, old_mtime))

        active_id = tx_ids[-1]
        deleted = []

        def fake_run(*args, **kwargs):
            if args[:3] == ('btrfs', 'subvolume', 'list'):
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'delete'):
                p = Path(args[-1])
                deleted.append(p.name)
                if p.exists():
                    for child in sorted(p.rglob('*'), reverse=True):
                        child.unlink() if child.is_file() else child.rmdir()
                    p.rmdir()
                return ''
            return ''

        maint = arch_maintenance.ArchMaintenance(
            state=self.state, roots_dir=roots, live_root=self.live, efi_dir=efi,
            run=fake_run, active_root_fn=lambda: active_id, now=lambda: now_ts,
            check_grub_script=False,
        )
        preview = maint.preview()
        self.assertIn('1', preview['snapshots'])
        self.assertIn(tx_ids[0], preview['snapshots'])
        self.assertIn(aborted_old_id, preview['snapshots'])
        self.assertIn('efi-orphan-snap', preview['snapshots'])
        self.assertIn(f'{retired_tx_id}-base', preview['snapshots'])
        # User-created subvolumes, active, recent confirmed, and fresh intent MUST stay protected!
        self.assertNotIn('user-manual-backup', preview['snapshots'])
        self.assertNotIn('user-manual-backup-base', preview['snapshots'])
        self.assertNotIn(active_id, preview['snapshots'])
        self.assertNotIn(aborted_fresh_id, preview['snapshots'])
        for kept_id in tx_ids[1:]:
            self.assertNotIn(kept_id, preview['snapshots'])

        cleaned = maint.clean(preview['id'], preview['token'])
        self.assertEqual(cleaned['state'], 'done')
        for expected in ('1', '1-base', aborted_old_id, 'efi-orphan-snap', f'{retired_tx_id}-base'):
            self.assertIn(expected, deleted)
        self.assertNotIn('user-manual-backup', deleted)
        self.assertNotIn('user-manual-backup-base', deleted)
        self.assertTrue(user_backup.is_dir())
        self.assertTrue(user_backup_base.is_dir())
        self.assertTrue((roots / active_id).is_dir())
        self.assertTrue((roots / f'{active_id}-base').is_dir())
        self.assertTrue((roots / aborted_fresh_id).is_dir())
        self.assertTrue((aborted_old_dir / 'retired.json').is_file())
        self.assertFalse((efi / arch_boot.SNAPSHOTS_SUBDIR / '1.json').exists())

    def test_maintenance_grubenv_pending_recheck_and_grub_cfg_before_gc_blobs(self):
        from unittest.mock import patch

        roots = self.root / 'btrfs-grub-order/@roots'
        efi = self.root / 'efi-grub-order'
        efi.mkdir()
        now_ts = 120 * 86400

        # Create 6 confirmed snapshots so tx[0] is eligible for cleanup.
        tx_ids = [f'{i + 30:032x}' for i in range(6)]
        for idx, tx_id in enumerate(tx_ids):
            snap = roots / tx_id
            (snap / 'boot').mkdir(parents=True)
            (snap / 'boot/vmlinuz-linux').write_bytes(f'k-ord-{idx}'.encode())
            (snap / 'boot/initramfs-linux.img').write_bytes(f'i-ord-{idx}'.encode())
            created = now_ts - (6 - idx) * 15 * 86400
            arch_boot.install_snapshot_blobs(
                efi, snap, tx_id, cybexos_version=f'2.0.{idx}',
                kernel_version='6.13.1', root_uuid='u1', created_at=created,
            )
            tx_dir = self.state / 'transactions' / tx_id
            tx_dir.mkdir(parents=True)
            atomic(tx_dir / 'deployment.json', {
                'id': tx_id, 'snapshotId': tx_id,
                'previousSnapshotId': tx_ids[idx] if idx == 1 else (tx_ids[idx - 1] if idx > 0 else tx_id),
                'createdAt': created, 'scope': 'both',
            })
            atomic(tx_dir / 'good.json', {'at': created})

        active_id = tx_ids[-1]

        def fake_run(*args, **kwargs):
            if args[:3] == ('btrfs', 'subvolume', 'list'):
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'delete'):
                p = Path(args[-1])
                if p.exists():
                    for child in sorted(p.rglob('*'), reverse=True):
                        child.unlink() if child.is_file() else child.rmdir()
                    p.rmdir()
                return ''
            return ''

        maint = arch_maintenance.ArchMaintenance(
            state=self.state, roots_dir=roots, live_root=self.live, efi_dir=efi,
            run=fake_run, active_root_fn=lambda: active_id, now=lambda: now_ts,
            check_grub_script=False,
        )

        # 1. Snapshot referenced by live grubenv saved_entry/next_entry is protected in preview!
        scratch_journal = self.root / 'grubenv-setup-journal.json'
        arch_boot.arm_trial(efi, tx_ids[0], active_id, journal_path=scratch_journal, lock_path=self.state / 'boot.lock', boot_id='b1')
        preview_guarded = maint.preview()
        self.assertNotIn(tx_ids[0], preview_guarded['snapshots'])
        arch_boot.restore_default(efi, active_id, journal_path=scratch_journal, lock_path=self.state / 'boot.lock')

        # 2. Live pending.json recheck inside _resume_locked fails closed before deleting any root!
        preview = maint.preview()
        self.assertIn(tx_ids[0], preview['snapshots'])
        atomic(maint.pending_path, preview | {'phase': 'snapshots'})
        atomic(maint.pending_deploy_path, {'state': 'awaiting-boot', 'snapshotId': tx_ids[0]})
        with self.assertRaisesRegex(Failure, 'current deployment'):
            maint.resume()
        self.assertTrue((roots / tx_ids[0]).is_dir())
        maint.pending_deploy_path.unlink()

        # 3. Live grubenv change before resume skips the now-protected root without wedging!
        arch_boot.arm_trial(efi, tx_ids[0], active_id, journal_path=scratch_journal, lock_path=self.state / 'boot.lock', boot_id='b2')
        skipped_res = maint.resume()
        self.assertEqual(skipped_res['state'], 'done')
        self.assertIn(tx_ids[0], skipped_res.get('skippedSnapshots') or [])
        self.assertTrue((roots / tx_ids[0]).is_dir())
        self.assertTrue((efi / arch_boot.SNAPSHOTS_SUBDIR / f'{tx_ids[0]}.json').is_file())
        self.assertFalse((self.state / 'transactions' / tx_ids[0] / 'retired.json').exists())
        self.assertFalse(maint.pending_path.exists())
        arch_boot.restore_default(efi, active_id, journal_path=scratch_journal, lock_path=self.state / 'boot.lock')

        # Re-plan now that tx_ids[0] is unprotected again so step 4 exercises phase='efi' recovery.
        preview2 = maint.preview()
        self.assertIn(tx_ids[0], preview2['snapshots'])
        atomic(maint.pending_path, preview2 | {'phase': 'snapshots'})

        # 4. generate_grub_cfg runs BEFORE gc_blobs and surfaces Failure instead of suppressing it!
        events: list[str] = []
        orig_gen = arch_boot.generate_grub_cfg
        orig_gc = arch_boot.gc_blobs

        def failing_gen(*a, **kw):
            events.append('generate_grub_cfg-fail')
            raise Failure('grub-script-check failed')

        def tracking_gc(*a, **kw):
            events.append('gc_blobs')
            return orig_gc(*a, **kw)

        with patch.object(arch_boot, 'generate_grub_cfg', side_effect=failing_gen), \
                patch.object(arch_boot, 'gc_blobs', side_effect=tracking_gc):
            with self.assertRaisesRegex(Failure, 'grub-script-check failed'):
                maint.resume()
        self.assertEqual(events, ['generate_grub_cfg-fail'])
        # Pending job stays at phase='efi' so resume can finish once GRUB succeeds!
        self.assertTrue(maint.pending_path.is_file())
        self.assertEqual(json.loads(maint.pending_path.read_text())['phase'], 'efi')

        # Now let generate_grub_cfg succeed and verify ordering: generate_grub_cfg -> gc_blobs!
        events.clear()

        def ok_gen(*a, **kw):
            events.append('generate_grub_cfg')
            return orig_gen(*a, **kw)

        with patch.object(arch_boot, 'generate_grub_cfg', side_effect=ok_gen), \
                patch.object(arch_boot, 'gc_blobs', side_effect=tracking_gc):
            res = maint.resume()
        self.assertEqual(res['state'], 'done')
        self.assertEqual(events, ['generate_grub_cfg', 'gc_blobs'])
        self.assertFalse(maint.pending_path.exists())

    def test_resolve_catalogue_entry_maps_native_vendor_and_flathub(self):
        src = ROOT / 'desktop/software'
        vdirs = [ROOT / 'arch/vendor']
        cases = [
            ({'id': 'zed', 'attribute': 'zed-editor', 'appstream': 'dev.zed.Zed'}, 'native', 'zed', None),
            ({'id': 'libreoffice', 'attribute': 'libreoffice', 'appstream': 'org.libreoffice.LibreOffice'}, 'native', 'libreoffice-fresh', None),
            ({'id': 'bitwarden', 'attribute': 'bitwarden-desktop', 'appstream': 'com.bitwarden.desktop'}, 'native', 'bitwarden', None),
            ({'id': 'wireshark', 'attribute': 'wireshark', 'appstream': 'org.wireshark.Wireshark'}, 'native', 'wireshark-qt', None),
            ({'id': 'kate', 'attribute': 'kdePackages.kate', 'appstream': 'org.kde.kate'}, 'native', 'kate', None),
            ({'id': 'chrome', 'attribute': 'google-chrome', 'appstream': 'com.google.Chrome'}, 'vendor', 'google-chrome', None),
            ({'id': 'ardia', 'attribute': 'ardia'}, 'vendor', 'ardia', None),
            ({'id': 'ardia-nightly', 'attribute': 'ardia-nightly'}, 'vendor', 'ardia-nightly', None),
            ({'id': 'vscode', 'attribute': 'vscode', 'appstream': 'com.visualstudio.code'}, 'flathub', None, 'com.visualstudio.code'),
        ]
        for app, delivery, pkg, fh in cases:
            with self.subTest(app=app['id']):
                res = arch_software.resolve_catalogue_entry(app, source=src, vendor_dirs=vdirs)
                self.assertEqual(res['delivery'], delivery)
                self.assertEqual(res['package'], pkg)
                self.assertEqual(res['flathub'], fh)

    def test_changing_ardias_channel_installs_one_and_removes_the_other(self):
        selected = self.state / 'software-selected.json'
        arch_software.write_selected(['ardia', 'gimp'], selected)
        plan = arch_software.plan_software_change(
            {'packages': ['ardia-nightly', 'gimp'], 'previous': ['ardia', 'gimp']}, root=self.live, selected_path=selected,
            source=ROOT / 'desktop/software', vendor_dirs=[ROOT / 'arch/vendor'])
        self.assertEqual((plan['addVendor'], plan['add'], plan['remove']), (['ardia-nightly'], [], ['ardia']))
        # As pacman orders them, with or without its vercmp.
        from unittest.mock import patch
        with patch.object(arch_software.shutil, 'which', return_value=None):
            for older, newer in (('0.2.53nightly.9-1', '0.2.53-1'), ('0.2.53nightly.9-1', '0.2.53nightly.10-1'),
                                 ('0.2.53-1', '0.2.54nightly.1-1'), ('0.2.53-1', '0.2.53-2')):
                self.assertTrue(arch_software._pacman_version_older(older, newer), (older, newer))
                self.assertFalse(arch_software._pacman_version_older(newer, older), (newer, older))

    def test_sync_selected_from_root_restores_validated_selection(self):
        sel_path = self.state / 'software-selected.json'
        arch_software.write_selected(['gimp', 'ripgrep'], sel_path)
        snap = self.root / 'rolled-back-root'
        arch_software.write_selected(['gimp'], snap / arch_software.ROOT_SELECTED_REL)
        restored = arch_software.sync_selected_from_root(snap, sel_path)
        self.assertEqual(restored, ['gimp'])
        self.assertEqual(arch_software.read_selected(sel_path), ['gimp'])
        # Missing file is a no-op and preserves current selection.
        self.assertIsNone(arch_software.sync_selected_from_root(self.root / 'no-file', sel_path))
        self.assertEqual(arch_software.read_selected(sel_path), ['gimp'])

    def test_maintenance_two_pass_random_uuid_order_superseded_and_retired_orphans(self):
        roots = self.root / 'roots-two-pass'
        efi = self.root / 'efi-two-pass'
        roots.mkdir()
        (efi / 'EFI/CybexOS').mkdir(parents=True)
        now_ts = 1_750_000_000.0
        old_ts = now_ts - 60 * 86400

        # Deliberately choose random-UUID sort order where the OLDER confirmed snapshot
        # ('0000...') sorts BEFORE the 5 NEWER policy-retained snapshots ('1111...'..'ffff...')
        # whose oldest retained record ('1111...') points to '0000...' via previousSnapshotId!
        # Single-pass planning would falsely retire '0000...' before visiting '1111...'.
        older_prev_id = '0' * 32
        retained_ids = ['1' * 32, '2' * 32, '3' * 32, '4' * 32, 'f' * 32]
        retained_newest_id = retained_ids[-1]
        superseded_id = 'a' * 32
        retired_orphan_id = 'b' * 32
        releasable_grub_id = 'c' * 32

        for snap_id in (
            older_prev_id,
            *retained_ids,
            superseded_id,
            f'{superseded_id}-base',
            retired_orphan_id,
            f'{retired_orphan_id}-base',
            releasable_grub_id,
        ):
            snap = roots / snap_id
            (snap / 'boot').mkdir(parents=True)
            if not snap_id.endswith('-base'):
                (snap / 'boot/vmlinuz-linux').write_bytes(f'K-{snap_id}'.encode())
                (snap / 'boot/initramfs-linux.img').write_bytes(f'I-{snap_id}'.encode())
                arch_boot.install_snapshot_blobs(
                    efi, snap, snap_id,
                    cybexos_version='2.0.0',
                    kernel_version='6.13.5-arch1-1',
                    root_uuid='root-uuid-1',
                    luks_uuid='luks-uuid-1',
                    created_at=old_ts,
                )

        # Default policy keeps 5 confirmed snapshots and 30 days:
        # - older_prev_id ('0000...') is 60 days old (outside keepConfirmed=5 and keepDays=30),
        #   so ONLY retained_ids[0]'s previousSnapshotId protects it!
        tx_old = self.state / 'transactions' / older_prev_id
        tx_old.mkdir(parents=True)
        atomic(tx_old / 'deployment.json', {
            'id': older_prev_id, 'snapshotId': older_prev_id, 'previousSnapshotId': '1',
            'createdAt': old_ts,
        })
        atomic(tx_old / 'good.json', {'confirmedAt': old_ts})

        prev_id = older_prev_id
        for idx, rid in enumerate(retained_ids):
            tx_r = self.state / 'transactions' / rid
            tx_r.mkdir(parents=True)
            ts = now_ts - (len(retained_ids) - idx) * 3600
            atomic(tx_r / 'deployment.json', {
                'id': rid, 'snapshotId': rid,
                'previousSnapshotId': prev_id,
                'createdAt': ts,
            })
            atomic(tx_r / 'good.json', {'confirmedAt': ts})
            prev_id = rid

        # Superseded ready preview (ended with outcome='superseded' in deployment.json) + its -base.
        tx_sup = self.state / 'transactions' / superseded_id
        tx_sup.mkdir(parents=True)
        atomic(tx_sup / 'deployment.json', {
            'id': superseded_id, 'snapshotId': superseded_id,
            'baseSnapshotId': f'{superseded_id}-base',
            'previousSnapshotId': retained_newest_id,
            'createdAt': old_ts, 'outcome': 'superseded', 'endedAt': old_ts + 60,
        })

        # Retired transaction whose snapshot is still left on disk (unprotected) -> orphan pass must reclaim it!
        tx_ret = self.state / 'transactions' / retired_orphan_id
        tx_ret.mkdir(parents=True)
        atomic(tx_ret / 'deployment.json', {
            'id': retired_orphan_id, 'snapshotId': retired_orphan_id,
            'baseSnapshotId': f'{retired_orphan_id}-base',
            'createdAt': old_ts,
        })
        atomic(tx_ret / 'good.json', {'confirmedAt': old_ts})
        atomic(tx_ret / 'retired.json', {'retiredAt': old_ts + 120})

        # Releasable (discarded) transaction whose snapshot is currently referenced by grubenv -> NEVER eligible!
        tx_rel = self.state / 'transactions' / releasable_grub_id
        tx_rel.mkdir(parents=True)
        atomic(tx_rel / 'deployment.json', {
            'id': releasable_grub_id, 'snapshotId': releasable_grub_id,
            'createdAt': old_ts,
        })
        atomic(tx_rel / 'outcome.json', {'outcome': 'discarded', 'at': old_ts})
        arch_boot.arm_trial(
            efi, releasable_grub_id, retained_newest_id,
            journal_path=self.root / 'grubenv-setup-journal-2.json',
            lock_path=self.state / 'boot.lock',
            boot_id='boot-rel',
        )

        def fake_run(*args, **kwargs):
            if args[:3] == ('btrfs', 'subvolume', 'delete'):
                p = Path(args[-1])
                if p.exists():
                    for child in sorted(p.rglob('*'), reverse=True):
                        child.unlink() if child.is_file() else child.rmdir()
                    p.rmdir()
                return ''
            return ''

        maint = arch_maintenance.ArchMaintenance(
            state=self.state, roots_dir=roots, live_root=self.live, efi_dir=efi,
            run=fake_run, active_root_fn=lambda: retained_newest_id, now=lambda: now_ts,
            check_grub_script=False,
        )

        preview = maint.preview()
        # older_prev_id ('0000...') is protected even though it sorted before retained_ids!
        self.assertNotIn(older_prev_id, preview['snapshots'])
        self.assertNotIn(older_prev_id, preview['candidates'])
        # releasable_grub_id is referenced by grubenv -> NEVER eligible!
        self.assertNotIn(releasable_grub_id, preview['snapshots'])
        self.assertNotIn(releasable_grub_id, preview['candidates'])
        # Superseded preview and its -base ARE eligible!
        self.assertIn(superseded_id, preview['snapshots'])
        self.assertIn(f'{superseded_id}-base', preview['snapshots'])
        self.assertIn(superseded_id, preview['candidates'])
        # Retired transaction's lingering unprotected snapshot & -base ARE reclaimed via orphan pass!
        self.assertIn(retired_orphan_id, preview['snapshots'])
        self.assertIn(f'{retired_orphan_id}-base', preview['snapshots'])

        cleaned = maint.clean(preview['id'], preview['token'])
        self.assertEqual(cleaned['state'], 'done')
        self.assertTrue((roots / older_prev_id).is_dir())
        self.assertFalse((tx_old / 'retired.json').exists())
        self.assertTrue((roots / releasable_grub_id).is_dir())
        self.assertFalse((roots / superseded_id).exists())
        self.assertFalse((roots / f'{superseded_id}-base').exists())
        self.assertTrue((tx_sup / 'retired.json').is_file())
        self.assertFalse((roots / retired_orphan_id).exists())
        self.assertFalse((roots / f'{retired_orphan_id}-base').exists())

    def test_components_manifest_vendor_upgrades_highlights_and_efi_threshold(self):
        # 1. build_components_manifest preserves existing arch gen and clean cybexos version.
        root = Path(self.temp.name) / 'comp-root'
        (root / 'etc/cybexos').mkdir(parents=True)
        (root / 'etc/cybexos/release.json').write_text(json.dumps({'base': 'arch', 'version': '1.0.71'}))
        (root / 'etc/cybexos/components.json').write_text(
            json.dumps({'schema': 1, 'components': {'arch': 'gen-3', 'cybexos': '1.0.71'}}),
        )
        desc = root / 'usr/lib/sysimage/pacman/local/cybexos-system-1.0.71-4/desc'
        desc.parent.mkdir(parents=True)
        desc.write_text('%NAME%\ncybexos-system\n\n%VERSION%\n1.0.71-4\n\n')
        comp = arch_software.build_components_manifest(root)['components']
        self.assertEqual(comp['cybexos'], '1.0.71')
        self.assertEqual(comp['arch'], 'gen-3')

        # 2. vendor_upgrades detects newer recipe versions for installed vendor apps.
        vdesc = root / 'usr/lib/sysimage/pacman/local/google-chrome-159.0.1_1-1/desc'
        vdesc.parent.mkdir(parents=True)
        vdesc.write_text(
            '%NAME%\ngoogle-chrome\n\n%VERSION%\n159.0.1_1-1\n\n%PACKAGER%\nCybex OS vendor installer\n\n',
        )
        recipe_dir = root / 'usr/share/cybexos/vendor'
        recipe_dir.mkdir(parents=True)
        (recipe_dir / 'google-chrome.json').write_text(json.dumps({
            'schema': 1, 'id': 'chrome', 'name': 'Google Chrome', 'version': '160.0.0-1',
            'url': 'https://example.invalid/chrome.deb', 'sha256': 'a' * 64,
            'package': {'name': 'google-chrome', 'pkgrel': 1}, 'install': {'format': 'deb'},
        }))
        self.assertEqual(arch_software.vendor_upgrades(root), ['chrome'])

        # 3. build_staged_highlights splits apps, explicit tools and background deps.
        live_db = {
            'firefox': {'version': '1.0-1', 'explicit': True, 'size': 1000, 'apps': [{'name': 'Firefox', 'icon': 'firefox'}]},
            'ripgrep': {'version': '14.0-1', 'explicit': True, 'size': 500, 'apps': []},
            'zlib': {'version': '1.3-1', 'explicit': False, 'size': 200, 'apps': []},
        }
        cand_db = {
            'firefox': {'version': '2.0-1', 'explicit': True, 'size': 1200, 'apps': [{'name': 'Firefox', 'icon': 'firefox'}]},
            'ripgrep': {'version': '14.1-1', 'explicit': True, 'size': 550, 'apps': []},
            'zlib': {'version': '1.3.1-1', 'explicit': False, 'size': 250, 'apps': []},
        }
        changes = [
            {'name': 'firefox', 'kind': 'updated', 'before': '1.0-1', 'after': '2.0-1'},
            {'name': 'ripgrep', 'kind': 'updated', 'before': '14.0-1', 'after': '14.1-1'},
            {'name': 'zlib', 'kind': 'updated', 'before': '1.3-1', 'after': '1.3.1-1'},
        ]
        hl = arch_software.build_staged_highlights(changes, {'arch': 'gen-3'}, {'arch': 'gen-4'}, live_db, cand_db)
        self.assertEqual([a['name'] for a in hl['apps']], ['firefox'])
        self.assertEqual([t['name'] for t in hl['tools']], ['ripgrep'])
        self.assertEqual(hl['packages'], [{'name': 'zlib', 'kind': 'updated', 'before': '1.3-1', 'after': '1.3.1-1'}])
        self.assertEqual((hl['background'], hl['rebuilt']), (1, 0))
        self.assertEqual(hl['sizeChange'], 300)

        # 4. _disk_space for EFI uses a 128 MiB floor, not 10 GiB.
        from unittest.mock import patch
        fake_stat = type('S', (), {'f_blocks': 512 * 1024, 'f_bavail': 400 * 1024, 'f_frsize': 1024})()
        with patch.object(arch_maintenance.os, 'statvfs', return_value=fake_stat):
            self.assertFalse(arch_maintenance._disk_space('/efi', min_low_bytes=128 * 1024**2)['low'])
            self.assertTrue(arch_maintenance._disk_space('/')['low'])

    def test_arch_backend_lazy_imports_and_stateless_db_scan_parity(self):
        # 1. Constructing ArchBackend must NOT eagerly import staging or sibling heavy modules,
        #    while PEP 562 attribute access resolves submodules and ArchStagingEngine on demand.
        probe = (
            'import json, sys; '
            f'sys.path.insert(0, {str(ROOT / "lifecycle")!r}); '
            'from cybexos.backends import arch; '
            'backend = arch.ArchBackend(); '
            'heavy = ("staging", "machine", "maintenance", "boot", "etc_merge", '
            '         "automatic", "health", "pointers", "region", "software"); '
            'eager = [m for m in heavy if f"cybexos.backends.arch.{m}" in sys.modules]; '
            'assert arch.boot.__name__ == "cybexos.backends.arch.boot"; '
            'assert arch.ArchStagingEngine.__name__ == "ArchStagingEngine"; '
            'print(json.dumps(eager))'
        )
        res = subprocess.run([sys.executable, '-B', '-c', probe], capture_output=True, text=True, check=True)
        self.assertEqual(json.loads(res.stdout), [])

        # 2. Stateless read_local_db skips non-desktop `files` lines, ignores `.desktop`
        #    outside `%FILES%` (e.g. `%BACKUP%`), and matches `pacman_local_digest`.
        write_pkg(self.live, 'app-real', '1.0-1', desktop='app-real.desktop')
        backup_only = self.live / 'usr/lib/sysimage/pacman/local/backup-only-1.0-1'
        backup_only.mkdir(parents=True)
        (backup_only / 'desc').write_text('%NAME%\nbackup-only\n\n%VERSION%\n1.0-1\n\n', encoding='utf-8')
        (backup_only / 'files').write_text(
            '%FILES%\nusr/bin/backup-only\n\n%BACKUP%\nusr/share/applications/app-real.desktop\tdeadbeef\n',
            encoding='utf-8',
        )
        db = arch_software.read_local_db(self.live)
        self.assertEqual([a['id'] for a in db['app-real']['apps']], ['app-real.desktop'])
        self.assertEqual(db['backup-only']['apps'], [])
        cat = arch_software.catalogue(
            root=self.live,
            selected_path=self.state / 'software-selected.json',
            source=ROOT / 'desktop/software',
            vendor_dirs=[ROOT / 'arch/vendor'],
            available_versions={},
        )
        self.assertEqual(cat['identity'], arch_software.pacman_local_digest(self.live))


if __name__ == '__main__':
    unittest.main()
