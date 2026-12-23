"""Hermetic unit tests for Arch Linux schema v1 machine.json reconciliation."""
from __future__ import annotations

import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))

from cybexos.backends.arch import machine
from cybexos.common import Failure


def sample_machine_json(**overrides):
    base = {
        'schema': 1,
        'hostname': 'cybex-arch',
        'primaryUser': 'john',
        'encrypted': True,
        'autoLogin': True,
        'channel': 'stable',
        'updateCadence': 'weekly',
        'timezone': 'Europe/Amsterdam',
        'locale': 'en_US.UTF-8',
        'keyboard': 'us',
        'desktopKeyboard': 'us',
        'features': {
            'developer': True,
            'proprietary': True,
            'steam': True,
            'docker': True,
            'podman': False,
            'tailscale': True,
            'connectedWidgets': False,
            'assistant': True,
            'localNetworkServices': True,
            'fingerprint': True,
        },
        'hardware': {
            'profile': 'framework-13-amd-7040',
            'nvidia': False,
            'nvidiaOpen': True,
            'nvidiaPrime': {
                'enable': False, 'intelBusId': '', 'amdgpuBusId': '', 'nvidiaBusId': '',
            },
            'gpuVendors': ['amd'],
            'xps': {
                'enable': False, 'sku': '', 'panel': '', 'camera': False,
                'lowPower': True, 'hapticIntensity': 'high',
            },
            'zbookUltraG1a': {'enable': False, 'smartPc': False},
        },
        'version': '2.0.0',
    }
    base.update(overrides)
    return base


class ArchMachineTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='cybexos-arch-machine-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / 'staged-root'
        self.root.mkdir()

    def test_validation_rejects_unencrypted_autologin_and_bad_fields(self):
        with self.assertRaisesRegex(Failure, 'full-disk encryption'):
            machine.validate_machine_config(sample_machine_json(encrypted=False, autoLogin=True))

        with self.assertRaises(Failure):
            machine.validate_machine_config(sample_machine_json(hostname='BAD HOST!'))

        with self.assertRaises(Failure):
            machine.validate_machine_config(sample_machine_json(primaryUser='Root-Bad'))

        with self.assertRaises(Failure):
            machine.validate_machine_config(sample_machine_json(features={'bogus': True}))

    def test_apply_machine_config_reconciles_pacman_mkinitcpio_pam_nftables_sshd(self):
        # Create an unmanaged user file to verify apply never overwrites it.
        user_file = self.root / 'etc/my-custom.conf'
        user_file.parent.mkdir(parents=True)
        user_file.write_text('keep-me=1\n')

        cfg = sample_machine_json()
        res = machine.apply_machine_config(self.root, cfg)

        # 1. pacman.conf: DBPath, [multilib] (steam=True), [cybexos] strictly below Arch repos.
        pacman_conf = (self.root / 'etc/pacman.conf').read_text()
        self.assertIn('DBPath      = /usr/lib/sysimage/pacman', pacman_conf)
        idx_core = pacman_conf.index('[core]')
        idx_extra = pacman_conf.index('[extra]')
        idx_multilib = pacman_conf.index('[multilib]')
        idx_cybexos = pacman_conf.index('[cybexos]')
        self.assertLess(idx_core, idx_extra)
        self.assertLess(idx_extra, idx_multilib)
        self.assertLess(idx_multilib, idx_cybexos)
        self.assertEqual(os.readlink(self.root / 'var/lib/pacman'), '../../usr/lib/sysimage/pacman')

        # 2. mkinitcpio.conf: systemd, sd-vconsole, microcode, plymouth, sd-encrypt, amdgpu.
        mkinit = (self.root / 'etc/mkinitcpio.conf').read_text()
        self.assertIn('MODULES=(btrfs amdgpu)', mkinit)
        for hook in ('systemd', 'sd-vconsole', 'microcode', 'plymouth', 'sd-encrypt'):
            self.assertIn(hook, mkinit)
        preset = (self.root / 'etc/mkinitcpio.d/linux.preset').read_text()
        self.assertEqual(preset.count('fallback'), 0)
        self.assertIn("PRESETS=('default')", preset)

        # 3. PAM alignment with arch/system/pam/: sddm session-memory, optional -auth U2F/fprint,
        #    sddm-autologin encryption+keyring chain, and no nullok on login/sshd/cybexos-lock.
        pam_sddm = (self.root / 'etc/pam.d/sddm').read_text()
        self.assertIn(
            'session    optional    pam_exec.so quiet type=open_session '
            '/usr/lib/cybexos/cybexos-session-memory',
            pam_sddm,
        )
        pam_auto = (self.root / 'etc/pam.d/sddm-autologin').read_text()
        self.assertIn('/usr/bin/cybexos-verify-encryption', pam_auto)
        self.assertIn('pam_systemd_loadkey.so', pam_auto)
        self.assertIn('pam_gnome_keyring.so', pam_auto)
        self.assertIn('/run/cybexos-autologin-used', pam_auto)
        self.assertIn('/usr/lib/cybexos/cybexos-session-memory', pam_auto)
        pam_sudo = (self.root / 'etc/pam.d/sudo').read_text()
        self.assertIn('-auth      sufficient  pam_u2f.so', pam_sudo)
        self.assertIn('-auth      sufficient  pam_fprintd.so', pam_sudo)
        pam_lock = (self.root / 'etc/pam.d/cybexos-lock').read_text()
        self.assertIn('-auth      sufficient  pam_u2f.so', pam_lock)
        self.assertNotIn('nullok', pam_lock)
        pam_login = (self.root / 'etc/pam.d/login').read_text()
        self.assertIn('pam_shells.so', pam_login)
        self.assertIn('system-local-login', pam_login)
        self.assertIn('pam_unix.so', pam_login)
        self.assertNotIn('nullok', pam_login)
        pam_sshd = (self.root / 'etc/pam.d/sshd').read_text()
        self.assertIn('system-remote-login', pam_sshd)
        self.assertIn('pam_unix.so', pam_sshd)
        self.assertNotIn('nullok', pam_sshd)

        # 4. sshd_config uses Include and drop-in restricts to primaryUser.
        sshd_cfg = (self.root / 'etc/ssh/sshd_config').read_text()
        self.assertIn('Include /etc/ssh/sshd_config.d/*.conf', sshd_cfg)
        sshd_dropin = (self.root / 'etc/ssh/sshd_config.d/50-cybexos.conf').read_text()
        self.assertIn('AllowUsers john', sshd_dropin)
        self.assertIn('PermitRootLogin no', sshd_dropin)

        # 5. nftables.conf: scoped table inet cybexos (no flush ruleset, no forward drop)
        #    + LocalSend (53317) + mDNS (5353) + Steam ports.
        nft = (self.root / 'etc/nftables.conf').read_text()
        self.assertIn('table inet cybexos', nft)
        self.assertIn('delete table inet cybexos', nft)
        self.assertIn('policy drop;', nft)
        self.assertNotIn('flush ruleset', nft)
        self.assertNotIn('hook forward', nft)
        self.assertIn('include "/etc/cybexos/firewall.d/*.nft"', nft)
        self.assertIn('53317', nft)
        self.assertIn('5353', nft)
        self.assertIn('27015', nft)
        self.assertIn('27031-27036', nft)
        self.assertEqual(stat.S_IMODE(os.lstat(self.root / 'etc/nftables.conf').st_mode), 0o600)

        # 6. AppArmor kernel params + Framework 13 PSR quirk & mDNS nsswitch.conf.
        self.assertIn('lsm=landlock,lockdown,yama,integrity,apparmor,bpf', res['kernelParams'])
        self.assertIn('amdgpu.dcdebugmask=0x10', res['kernelParams'])
        fw_rule = self.root / 'etc/udev/rules.d/90-cybexos-framework-ethernet.rules'
        self.assertFalse(fw_rule.exists())
        nss = (self.root / 'etc/nsswitch.conf').read_text()
        self.assertIn('mdns_minimal [NOTFOUND=return]', nss)

        # 7. Declarative /etc/cybexos/*.json files and service symlinks.
        release_doc = json.loads((self.root / 'etc/cybexos/release.json').read_text())
        self.assertEqual(release_doc['base'], 'arch')
        self.assertTrue(release_doc['capabilities']['immediateRegion'])
        self.assertIn('docker.socket', res['enabledServices'])
        self.assertIn('tailscaled.service', res['enabledServices'])
        self.assertIn('avahi-daemon.service', res['enabledServices'])

        # 8. Unmanaged user file untouched.
        self.assertEqual(user_file.read_text(), 'keep-me=1\n')

        # 9. Re-applying with steam/encrypted/autoLogin off disables multilib, sd-encrypt, docker,
        #    mDNS nsswitch entry and fingerprint PAM rule.
        cfg2 = sample_machine_json(
            encrypted=False,
            autoLogin=False,
            features={
                'developer': False, 'proprietary': False, 'steam': False,
                'docker': False, 'podman': False, 'tailscale': False,
                'connectedWidgets': False, 'assistant': True,
                'localNetworkServices': False, 'fingerprint': False,
            },
        )
        res2 = machine.apply_machine_config(self.root, cfg2)
        self.assertNotIn('[multilib]', (self.root / 'etc/pacman.conf').read_text())
        self.assertNotIn('sd-encrypt', (self.root / 'etc/mkinitcpio.conf').read_text())
        self.assertIn('pam_deny.so', (self.root / 'etc/pam.d/sddm-autologin').read_text())
        self.assertNotIn('pam_fprintd.so', (self.root / 'etc/pam.d/sudo').read_text())
        self.assertNotIn('53317', (self.root / 'etc/nftables.conf').read_text())
        self.assertNotIn('mdns_minimal', (self.root / 'etc/nsswitch.conf').read_text())
        self.assertIn('docker.socket', res2['disabledServices'])
        self.assertIn('avahi-daemon.service', res2['disabledServices'])

    def test_hardware_profiles_xps_zbook_framework_optouts_and_nvidia_env(self):
        # 1. Dell XPS 13 Wildcat Lake (0E53).
        wcl_cfg = sample_machine_json(hardware={
            'profile': 'dell-xps-13-dx13260-wcl',
            'nvidia': False,
            'nvidiaOpen': True,
            'gpuVendors': ['intel'],
            'xps': {
                'enable': True, 'sku': '0E53', 'panel': '', 'camera': False,
                'lowPower': True, 'hapticIntensity': 'mid',
            },
        })
        wcl_res = machine.apply_machine_config(self.root, wcl_cfg)
        self.assertIn('xe.enable_panel_replay=0', wcl_res['kernelParams'])
        self.assertIn('intel_iommu=on', wcl_res['kernelParams'])
        self.assertNotIn('xe.enable_psr=1', wcl_res['kernelParams'])
        self.assertIn('MODULES=(btrfs i915 xe)', (self.root / 'etc/mkinitcpio.conf').read_text())
        self.assertEqual((self.root / 'etc/cybexos/xps-haptic.conf').read_text(), 'INTENSITY=50\n')
        self.assertIn('thermald.service', wcl_res['enabledServices'])
        self.assertIn('xps-haptic-touchpad.service', wcl_res['enabledServices'])
        self.assertNotIn('intel_lpmd.service', wcl_res['enabledServices'])

        # 2. Dell XPS 13 Panther Lake (0E54), including legacy profile alias & kernelBelow gate.
        ptl_cfg = sample_machine_json(hardware={
            'profile': 'dell-xps-13-dx13260',
            'nvidia': False,
            'nvidiaOpen': True,
            'gpuVendors': ['intel'],
            'xps': {
                'enable': True, 'sku': '0E54', 'panel': '', 'camera': False,
                'lowPower': True, 'hapticIntensity': 'high',
            },
        })
        ptl_res = machine.apply_machine_config(self.root, ptl_cfg, kernel_version='7.3.9-arch1-1')
        self.assertIn('xe.enable_psr=1', ptl_res['kernelParams'])
        self.assertIn('xe.enable_panel_replay=0', ptl_res['kernelParams'])
        self.assertIn('intel_iommu=on', ptl_res['kernelParams'])
        self.assertIn('intel_lpmd.service', ptl_res['enabledServices'])
        ptl_modprobe = self.root / 'etc/modprobe.d/cybexos-xps-13-ptl.conf'
        self.assertTrue(ptl_modprobe.is_file())
        self.assertIn('options snd_soc_sof_sdw quirk=1', ptl_modprobe.read_text())
        # Kernel 7.4+ removes the kernelBelow 7.4 quirk.
        machine.apply_machine_config(self.root, ptl_cfg, kernel_version='7.4.0-arch1-1')
        self.assertFalse(ptl_modprobe.exists())

        # 3. Dell XPS 14 (0DB9) with LG panel 30e4c607 -> panel rules, speaker tuning, modprobe.
        xps14_cfg = sample_machine_json(hardware={
            'profile': 'dell-xps-14-da14260',
            'nvidia': False,
            'nvidiaOpen': True,
            'gpuVendors': ['intel'],
            'xps': {
                'enable': True, 'sku': '0DB9', 'panel': '30e4c607', 'camera': False,
                'lowPower': True, 'hapticIntensity': 'low',
            },
        })
        xps14_res = machine.apply_machine_config(self.root, xps14_cfg)
        self.assertIn('intel_iommu=on', xps14_res['kernelParams'])
        self.assertIn('xe.enable_dpcd_backlight=1', xps14_res['kernelParams'])
        self.assertIn('xe.enable_psr=0', xps14_res['kernelParams'])
        self.assertEqual((self.root / 'etc/cybexos/xps-haptic.conf').read_text(), 'INTENSITY=10\n')
        self.assertIn(
            'blacklist intel_cvs',
            (self.root / 'etc/modprobe.d/cybexos-xps-14-16.conf').read_text(),
        )
        self.assertIn('xps-panel-link.service', xps14_res['enabledServices'])
        self.assertIn('xps-speaker-tuning.service', xps14_res['enabledServices'])
        self.assertTrue((
            self.root / 'etc/systemd/user/hyprland-session.target.wants/xps-speaker-tuning.service'
        ).is_symlink())
        self.assertIn(
            'CYBEXOS_XPS_2026=1',
            (self.root / 'etc/environment.d/91-cybexos-hardware.conf').read_text(),
        )

        # 4. HP ZBook Ultra G1a smartPc opt-out writes empty mask in /etc/modprobe.d.
        zbook_cfg = sample_machine_json(hardware={
            'profile': 'hp-zbook-ultra-g1a',
            'nvidia': False,
            'gpuVendors': ['amd'],
            'zbookUltraG1a': {'enable': True, 'smartPc': True},
        })
        machine.apply_machine_config(self.root, zbook_cfg)
        zbook_mask = self.root / 'etc/modprobe.d/cybexos-hp-zbook-ultra-g1a.conf'
        self.assertTrue(zbook_mask.is_file())
        self.assertEqual(zbook_mask.read_text(), '')
        self.assertFalse((self.root / 'etc/cybexos/xps-haptic.conf').exists())
        self.assertFalse((self.root / 'etc/modprobe.d/cybexos-xps-14-16.conf').exists())

        # Turning smartPc back off removes the mask so package default applies.
        zbook_cfg['hardware']['zbookUltraG1a']['smartPc'] = False
        machine.apply_machine_config(self.root, zbook_cfg)
        self.assertFalse(zbook_mask.exists())

        # 5. Framework 13 Ethernet autosuspend & PSR opt-outs.
        fw_optout = sample_machine_json(hardware={
            'profile': 'framework-13-amd-7040',
            'nvidia': False,
            'gpuVendors': ['amd'],
            'framework13Amd7040': {'disablePsr': False, 'ethernetAutosuspend': False},
        })
        fw_res = machine.apply_machine_config(self.root, fw_optout)
        self.assertNotIn('amdgpu.dcdebugmask=0x10', fw_res['kernelParams'])
        fw_mask = self.root / 'etc/udev/rules.d/90-cybexos-framework-ethernet.rules'
        self.assertTrue(fw_mask.is_symlink())
        self.assertEqual(os.readlink(fw_mask), '/dev/null')

        # 6. Non-PRIME vs PRIME NVIDIA environment variables and units.
        nv_nonprime = sample_machine_json(hardware={
            'profile': None,
            'nvidia': True,
            'nvidiaOpen': True,
            'nvidiaPrime': {'enable': False},
            'gpuVendors': ['nvidia'],
        })
        nv_res = machine.apply_machine_config(self.root, nv_nonprime)
        nv_env = (self.root / 'etc/environment.d/91-cybexos-hardware.conf').read_text()
        self.assertIn('LIBVA_DRIVER_NAME=nvidia', nv_env)
        self.assertIn('__GLX_VENDOR_LIBRARY_NAME=nvidia', nv_env)
        self.assertIn('NVD_BACKEND=direct', nv_env)
        self.assertIn('nvidia-suspend.service', nv_res['enabledServices'])
        self.assertNotIn('switcheroo-control.service', nv_res['enabledServices'])
        self.assertFalse(fw_mask.is_symlink())

        nv_prime = sample_machine_json(hardware={
            'profile': None,
            'nvidia': True,
            'nvidiaOpen': True,
            'nvidiaPrime': {'enable': True},
            'gpuVendors': ['intel', 'nvidia'],
        })
        prime_res = machine.apply_machine_config(self.root, nv_prime)
        prime_env = (self.root / 'etc/environment.d/91-cybexos-hardware.conf').read_text()
        self.assertIn('NVD_BACKEND=direct', prime_env)
        self.assertNotIn('LIBVA_DRIVER_NAME=nvidia', prime_env)
        self.assertNotIn('__GLX_VENDOR_LIBRARY_NAME=nvidia', prime_env)
        self.assertIn('switcheroo-control.service', prime_res['enabledServices'])

    def test_cybexos_system_apply_cli_refuses_live_root_and_works_on_staged_root(self):
        script = ROOT / 'lifecycle/bin/cybexos-system-apply'
        env = os.environ | {'PYTHONPATH': str(ROOT / 'lifecycle')}

        # Refuses --root / without --in-staged-root.
        refused = subprocess.run(
            [sys.executable, '-B', str(script), '--root', '/'],
            env=env, capture_output=True, text=True,
        )
        self.assertNotEqual(refused.returncode, 0)
        self.assertIn('Refusing to mutate the running root', refused.stderr)

        # Succeeds on a staged root with --json.
        (self.root / 'etc/cybexos').mkdir(parents=True)
        (self.root / 'etc/cybexos/machine.json').write_text(json.dumps(sample_machine_json()))
        ok = subprocess.run(
            [sys.executable, '-B', str(script), '--root', str(self.root), '--json'],
            env=env, capture_output=True, text=True,
        )
        self.assertEqual(ok.returncode, 0, ok.stderr)
        payload = json.loads(ok.stdout)
        self.assertIn('/etc/pacman.conf', payload['written'])

    def test_the_login_screen_types_with_the_desktop_keyboard(self):
        # The login screen types with the desktop's keyboard, but only one XKB has:
        # Weston does not start with another.
        # As Arch's xkeyboard-config installs it, its link pointing out of this root.
        symbols = self.root / 'usr/share/xkeyboard-config-2/symbols'
        symbols.mkdir(parents=True), (self.root / 'usr/share/X11').mkdir(parents=True)
        (self.root / 'usr/share/X11/xkb').symlink_to('/usr/share/xkeyboard-config-2')
        (symbols / 'us').write_text('xkb_symbols "basic" {};\nxkb_symbols "intl" {};\n')
        (symbols / 'gr').write_text('xkb_symbols "basic" {};\n')
        weston = self.root / 'etc/cybexos/weston.ini'
        for keyboard, settings in (({'desktopKeyboard': 'us', 'desktopKeyboardVariant': 'intl'},
                                    'keymap_layout=us\nkeymap_variant=intl\n'),
                                   ({'desktopKeyboard': 'us', 'desktopKeyboardVariant': 'missing'}, None),
                                   ({'desktopKeyboard': 'gr'}, 'keymap_layout=us,gr\nkeymap_options=grp:alt_shift_toggle\n'),
                                   ({'desktopKeyboard': 'de-latin1'}, None), ({'desktopKeyboard': 'us'}, 'keymap_layout=us\n')):
            with self.subTest(keyboard=keyboard):
                machine.apply_machine_config(self.root, sample_machine_json(**keyboard))
                sddm_conf = (self.root / 'etc/sddm.conf.d/cybexos.conf').read_text()
                command = 'weston --shell=kiosk' + (' -c /etc/cybexos/weston.ini' if settings else '')
                self.assertIn(f'CompositorCommand={command}\n', sddm_conf)
                self.assertEqual(weston.read_text() if weston.exists() else None,
                                 settings and machine.MANAGED_HEADER + '[keyboard]\n' + settings)
        for bad in ('intl;x', 5, None):
            with self.assertRaises(Failure):
                machine.validate_machine_config(sample_machine_json(desktopKeyboardVariant=bad))

    def test_hardened_pam_sddm_services_dkms_cadence_repo_url_and_release_version(self):
        # Install a cybexos-system package in the root so release.json derives its version.
        pkg_dir = self.root / 'usr/lib/sysimage/pacman/local/cybexos-system-2.1.4-1'
        pkg_dir.mkdir(parents=True)
        (pkg_dir / 'desc').write_text('%NAME%\ncybexos-system\n\n%VERSION%\n2.1.4-1\n')

        cfg = sample_machine_json(version='2.0.0', updateCadence='daily')
        res = machine.apply_machine_config(
            self.root, cfg, repo_url='https://download.cybex.net/arch/stable/gen/7/x86_64/',
        )

        # Default repo URL matches ARCH_BASE and explicit repo_url overrides it.
        self.assertEqual(
            machine.DEFAULT_CYBEXOS_REPO_URL,
            'https://download.cybex.net/arch/stable/x86_64',
        )
        pacman_conf = (self.root / 'etc/pacman.conf').read_text()
        self.assertIn('DownloadUser = alpm', pacman_conf)
        self.assertIn('Server = https://download.cybex.net/arch/stable/gen/7/x86_64/', pacman_conf)

        # release.json derives version from installed cybexos-system, not stale machine.json.
        release_doc = json.loads((self.root / 'etc/cybexos/release.json').read_text())
        self.assertEqual(release_doc['version'], '2.1.4')

        # DKMS symlink and systemd-resolved stub symlink.
        self.assertEqual(os.readlink(self.root / 'var/lib/dkms'), '../../usr/lib/sysimage/dkms')
        self.assertTrue((self.root / 'usr/lib/sysimage/dkms').is_dir())
        self.assertEqual(
            os.readlink(self.root / 'etc/resolv.conf'),
            '/run/systemd/resolve/stub-resolv.conf',
        )

        # PAM hardening: yescrypt in passwd, no system-auth/login auth nullok in sddm/sudo/polkit.
        pam_passwd = (self.root / 'etc/pam.d/passwd').read_text()
        self.assertIn('pam_unix.so try_first_pass shadow yescrypt', pam_passwd)
        for name in ('sddm', 'sudo', 'polkit-1'):
            pam_text = (self.root / 'etc/pam.d' / name).read_text()
            self.assertNotIn('nullok', pam_text)
            self.assertNotIn('auth       include     system-', pam_text)
            self.assertIn('pam_unix.so try_first_pass', pam_text)

        # SDDM kiosk Wayland compositor command.
        sddm_conf = (self.root / 'etc/sddm.conf.d/cybexos.conf').read_text()
        self.assertIn('[Theme]\nCurrent=cybexos\nCursorTheme=Adwaita\nCursorSize=24\n', sddm_conf)
        self.assertIn('[Wayland]\nCompositorCommand=weston --shell=kiosk\n', sddm_conf)

        # Feature markers for cybexos-personal-init.
        self.assertTrue((self.root / 'etc/cybexos/proprietary-enabled').is_file())
        self.assertTrue((self.root / 'etc/cybexos/developer-enabled').is_file())

        # New BASE_SERVICES + autologin splash-quit units and SocketUser drop-in.
        for unit in (
            'systemd-resolved.service',
            'cybexos-lid-guard.service',
            'cybexos-network-defaults.service',
            'cybexos-maintenance-auto.timer',
            'cups.socket',
            'fwupd-refresh.timer',
            'cybexos-splash-quit.socket',
            'cybexos-splash-quit.timer',
            'cybexos-update-auto.timer',
        ):
            self.assertIn(unit, res['enabledServices'])
        splash_dropin = (
            self.root / 'etc/systemd/system/cybexos-splash-quit.socket.d/cybexos-user.conf'
        ).read_text()
        self.assertIn('SocketUser=john', splash_dropin)
        cadence_dropin = (
            self.root / 'etc/systemd/system/cybexos-update-auto.timer.d/cybexos-cadence.conf'
        ).read_text()
        self.assertIn('OnCalendar=daily', cadence_dropin)

        # Switching to manual cadence + autologin off + features off cleans up symlinks/drop-ins.
        cfg_manual = sample_machine_json(
            autoLogin=False,
            updateCadence='manual',
            features={'developer': False, 'proprietary': False},
        )
        res_manual = machine.apply_machine_config(self.root, cfg_manual)
        self.assertIn('cybexos-update-auto.timer', res_manual['disabledServices'])
        self.assertIn('cybexos-splash-quit.socket', res_manual['disabledServices'])
        self.assertIn('cybexos-splash-quit.timer', res_manual['disabledServices'])
        self.assertFalse(
            (self.root / 'etc/systemd/system/cybexos-splash-quit.socket.d/cybexos-user.conf')
            .exists()
        )
        self.assertFalse(
            (self.root / 'etc/systemd/system/cybexos-update-auto.timer.d/cybexos-cadence.conf')
            .exists()
        )
        self.assertFalse((self.root / 'etc/cybexos/proprietary-enabled').exists())
        self.assertFalse((self.root / 'etc/cybexos/developer-enabled').exists())

    def test_boot_lock_flathub_splash_handoff_extra_kernel_params_and_umask(self):
        cfg = sample_machine_json(
            autoLogin=True,
            encrypted=True,
            extraKernelParams=['console=ttyS0,115200n8', 'loglevel=4'],
        )
        old_umask = os.umask(0o077)
        try:
            res = machine.apply_machine_config(self.root, cfg)
            restored = os.umask(0o077)
            os.umask(restored)
            self.assertEqual(restored, 0o077)
        finally:
            os.umask(old_umask)

        # Boot lock unification in /etc/cybexos/boot.json.
        boot_doc = json.loads((self.root / 'etc/cybexos/boot.json').read_text())
        self.assertEqual(boot_doc['lock'], '/var/lib/cybexos/boot.lock')

        # Flathub enabled by default & splash-handoff created when autoLogin && encrypted.
        self.assertTrue((self.root / 'etc/cybexos/flathub-enabled').is_file())
        self.assertTrue((self.root / 'etc/cybexos/splash-handoff').is_file())

        # extraKernelParams included in kernelParams.
        self.assertIn('console=ttyS0,115200n8', res['kernelParams'])
        self.assertIn('loglevel=4', res['kernelParams'])

        # Worker UMask=0077 did NOT leak into newly created candidate dirs/files, while
        # sensitive files kept explicit strict modes!
        self.assertEqual(stat.S_IMODE(os.lstat(self.root / 'etc/sddm.conf.d').st_mode), 0o755)
        self.assertEqual(
            stat.S_IMODE(os.lstat(self.root / 'etc/sddm.conf.d/cybexos.conf').st_mode), 0o644,
        )
        self.assertEqual(stat.S_IMODE(os.lstat(self.root / 'etc/nftables.conf').st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(os.lstat(self.root / 'etc/sudoers.d/50-cybexos').st_mode), 0o440)

        # Disabling flathub and autoLogin unlinks both marker files.
        cfg_off = sample_machine_json(
            autoLogin=False,
            encrypted=True,
            features={'flathub': False, 'assistant': True},
        )
        machine.apply_machine_config(self.root, cfg_off)
        self.assertFalse((self.root / 'etc/cybexos/flathub-enabled').exists())
        self.assertFalse((self.root / 'etc/cybexos/splash-handoff').exists())

        # extraKernelParams strictly rejects security and root overrides + invalid syntax.
        for bad_param in (
            'root=/dev/sda1',
            'rootflags=subvol=@evil',
            'init=/bin/sh',
            'rdinit=/bin/sh',
            'lsm=none',
            'apparmor=0',
            'lockdown=none',
            'mitigations=off',
            'enforcing=0',
            'rd.luks=0',
            'rd.luks.name=bad=cryptroot',
            'cryptdevice=/dev/sda2:root',
            'module.sig_enforce=0',
            'LSM=none',
            'console=ttyS0 badarg',
            'foo;bar',
        ):
            with self.subTest(bad_param=bad_param), self.assertRaises(Failure):
                machine.validate_machine_config(sample_machine_json(extraKernelParams=[bad_param]))

        # machine_package_delta computes feature & hardware package additions/removals cleanly.
        base_cfg = machine.validate_machine_config(sample_machine_json(
            features={'docker': False, 'tailscale': False, 'assistant': True, 'developer': False},
            hardware={'profile': None, 'nvidia': False, 'gpuVendors': ['amd']},
        ))
        next_cfg = machine.validate_machine_config(sample_machine_json(
            features={'docker': True, 'tailscale': True, 'assistant': False, 'developer': True},
            hardware={'profile': 'framework-13-amd-7040', 'nvidia': True, 'nvidiaOpen': True, 'gpuVendors': ['amd', 'nvidia']},
        ))
        add_pkgs, rem_pkgs = machine.machine_package_delta(
            base_cfg, next_cfg, installed={'cybexos-assistant', 'cybexos-system'},
        )
        self.assertEqual(
            add_pkgs,
            [
                'cybexos-feature-developer',
                'cybexos-feature-docker',
                'cybexos-feature-tailscale',
                'cybexos-hardware-framework-13-amd-7040',
                'cybexos-hardware-nvidia-open',
                'linux-firmware-nvidia',
            ],
        )
        self.assertEqual(rem_pkgs, ['cybexos-assistant'])

    def test_validate_extra_kernel_params_shared_contract_and_managed_features_ownership(self):
        # Accepts list or tuple, deduplicates preserving order, returns list[str].
        self.assertEqual(
            machine.validate_extra_kernel_params(('console=tty0', 'loglevel=4', 'console=tty0')),
            ['console=tty0', 'loglevel=4'],
        )
        # Rejects non-list/tuple, >16 params, >256 chars, leading '=', whitespace/metachars.
        with self.assertRaises(Failure):
            machine.validate_extra_kernel_params('console=tty0')
        with self.assertRaisesRegex(Failure, 'Too many'):
            machine.validate_extra_kernel_params([f'opt{i}=1' for i in range(17)])
        for bad in (
            '',
            '=x',
            'a' * 257,
            'quiet splash',
            'console="tty0"',
            "console='tty0'",
            'foo;bar',
            '$(reboot)',
            123,
        ):
            with self.subTest(bad=bad), self.assertRaises(Failure):
                machine.validate_extra_kernel_params([bad])

        # Rejects all forbidden security/root/debug prefixes and exact tokens (case-insensitive).
        forbidden_cases = [
            'root=/dev/sda1', 'ROOT=/dev/sda1', 'rootflags=subvol=@', 'init=/bin/sh',
            'rdinit=/bin/sh', 'lsm=none', 'apparmor=0', 'security=none', 'selinux=0',
            'lockdown=none', 'mitigations=off', 'enforcing=0', 'rd.luks=0',
            'rd.luks.name=a=b', 'cryptdevice=/dev/sda1:root', 'module.sig_enforce=0',
            'rd.break', 'rd.break=pre-mount', 'rd.shell', 'systemd.debug_shell=1',
            'systemd.debug-shell=1', 'systemd.unit=emergency.target',
            'systemd.mask=apparmor.service', 'systemd.wants=debug-shell.service',
            'spectre_v2=off', 'pti=off', 'nokaslr', 'NOKASLR',
            'single', 'SINGLE', 'rescue', 'emergency', '1', 's', 'S', 'nosmt', 'rw',
        ]
        for bad_param in forbidden_cases:
            with self.subTest(bad_param=bad_param), self.assertRaisesRegex(Failure, 'not allowed'):
                machine.validate_extra_kernel_params([bad_param])

        # Managed feature ownership: toggling a feature OFF removes Cybex-managed packages
        # without ever removing unrelated user-installed packages!
        managed_path = self.root / 'state/managed-features.json'
        self.assertIsNone(machine.read_managed_features(managed_path))
        machine.write_managed_features({'cybexos-assistant', 'cybexos-feature-docker'}, managed_path)
        self.assertEqual(
            machine.read_managed_features(managed_path),
            {'cybexos-assistant', 'cybexos-feature-docker'},
        )

        # User manually installed switcheroo-control (NOT in managed-features.json).
        prime_on = machine.validate_machine_config(sample_machine_json(
            features={'assistant': True, 'docker': False},
            hardware={
                'profile': None, 'nvidia': True, 'nvidiaOpen': True,
                'nvidiaPrime': {'enable': True}, 'gpuVendors': ['intel', 'nvidia'],
            },
        ))
        intel_gpu_pkgs = {'intel-media-driver', 'linux-firmware-intel', 'vulkan-intel'}
        add1, rem1, next_managed1 = machine.reconcile_feature_packages(
            prime_on,
            installed={'cybexos-assistant', 'cybexos-feature-docker', 'switcheroo-control'} | intel_gpu_pkgs,
            managed=machine.read_managed_features(managed_path),
        )
        self.assertEqual(add1, ['cybexos-hardware-nvidia-open', 'linux-firmware-nvidia'])
        self.assertEqual(rem1, ['cybexos-feature-docker'])
        self.assertNotIn('switcheroo-control', next_managed1)
        self.assertEqual(
            next_managed1,
            ['cybexos-assistant', 'cybexos-hardware-nvidia-open', 'linux-firmware-nvidia'],
        )

        # Later turning nvidiaPrime OFF removes Cybex-managed NVIDIA pkgs, NOT switcheroo-control!
        prime_off = machine.validate_machine_config(sample_machine_json(
            features={'assistant': True, 'docker': False},
            hardware={'profile': None, 'nvidia': False, 'gpuVendors': ['intel']},
        ))
        add2, rem2, next_managed2 = machine.reconcile_feature_packages(
            prime_off,
            installed={
                'cybexos-assistant', 'cybexos-hardware-nvidia-open',
                'linux-firmware-nvidia', 'switcheroo-control',
            } | intel_gpu_pkgs,
            managed=set(next_managed1),
        )
        self.assertEqual(add2, [])
        self.assertEqual(rem2, ['cybexos-hardware-nvidia-open', 'linux-firmware-nvidia'])
        self.assertNotIn('switcheroo-control', rem2)
        self.assertEqual(next_managed2, ['cybexos-assistant'])

        # Sync helper restores managed-features.json from root.
        machine.write_managed_features(['cybexos-assistant'], self.root / machine.MANAGED_FEATURES_REL)
        restored = machine.sync_managed_features_from_root(self.root, managed_path)
        self.assertEqual(restored, ['cybexos-assistant'])
        self.assertEqual(machine.read_managed_features(managed_path), {'cybexos-assistant'})

    def test_desired_system_packages_unifies_gpu_steam_profiles_and_write_managed_features(self):
        # AMD GPU without vs with steam.
        amd_plain = sample_machine_json(
            features={'assistant': True, 'steam': False},
            hardware={'profile': None, 'nvidia': False, 'gpuVendors': ['amd']},
        )
        self.assertEqual(
            machine.desired_system_packages(amd_plain),
            ['cybexos-assistant', 'linux-firmware-amdgpu', 'vulkan-radeon'],
        )
        amd_steam = sample_machine_json(
            features={'assistant': True, 'steam': True},
            hardware={'profile': None, 'nvidia': False, 'gpuVendors': ['amd']},
        )
        self.assertEqual(
            machine.desired_system_packages(amd_steam),
            [
                'cybexos-assistant',
                'cybexos-feature-steam',
                'lib32-mesa',
                'lib32-vulkan-radeon',
                'linux-firmware-amdgpu',
                'vulkan-radeon',
            ],
        )

        # Intel GPU with steam.
        intel_steam = sample_machine_json(
            features={'assistant': False, 'steam': True},
            hardware={'profile': None, 'nvidia': False, 'gpuVendors': ['intel']},
        )
        self.assertEqual(
            machine.desired_system_packages(intel_steam),
            [
                'cybexos-feature-steam',
                'intel-media-driver',
                'lib32-mesa',
                'lib32-vulkan-intel',
                'linux-firmware-intel',
                'vulkan-intel',
            ],
        )

        # NVIDIA without proprietary driver uses withoutDriver packages from profiles.json.
        nv_nouveau = sample_machine_json(
            features={'assistant': False, 'steam': False},
            hardware={'profile': None, 'nvidia': False, 'gpuVendors': ['nvidia']},
        )
        self.assertEqual(
            machine.desired_system_packages(nv_nouveau),
            ['linux-firmware-nvidia'],
        )

        # NVIDIA open + PRIME + steam includes driver, switcheroo-control, and lib32-nvidia-utils.
        nv_prime_steam = sample_machine_json(
            features={'assistant': False, 'steam': True},
            hardware={
                'profile': None,
                'nvidia': True,
                'nvidiaOpen': True,
                'nvidiaPrime': {'enable': True},
                'gpuVendors': ['intel', 'nvidia'],
            },
        )
        pkgs = machine.desired_system_packages(nv_prime_steam)
        for expected in (
            'cybexos-feature-steam',
            'cybexos-hardware-nvidia-open',
            'intel-media-driver',
            'lib32-mesa',
            'lib32-nvidia-utils',
            'lib32-vulkan-intel',
            'linux-firmware-intel',
            'linux-firmware-nvidia',
            'switcheroo-control',
            'vulkan-intel',
        ):
            self.assertIn(expected, pkgs)

        # Legacy nvidia-580 (nvidia=True, nvidiaOpen=False) fails closed.
        nv_legacy = sample_machine_json(
            features={'assistant': False},
            hardware={'profile': None, 'nvidia': True, 'nvidiaOpen': False, 'gpuVendors': ['nvidia']},
        )
        with self.assertRaisesRegex(Failure, '580|available'):
            machine.desired_system_packages(nv_legacy)

        # Unknown gpuVendors (None) uses profiles.json 'unknown' fallback.
        unknown_gpu = sample_machine_json(
            features={'assistant': False},
            hardware={'profile': None, 'nvidia': False, 'gpuVendors': None},
        )
        self.assertEqual(machine.desired_system_packages(unknown_gpu), ['intel-media-driver'])

        # Hardware profile + options (XPS lowPower toggles intel-lpmd).
        xps_low = sample_machine_json(
            features={'assistant': False},
            hardware={
                'profile': 'dell-xps-14-da14260',
                'nvidia': False,
                'gpuVendors': ['intel'],
                'xps': {'enable': True, 'sku': '0DB9', 'lowPower': True},
            },
        )
        self.assertIn('cybexos-hardware-dell-xps-2026', machine.desired_system_packages(xps_low))
        self.assertIn('intel-lpmd', machine.desired_system_packages(xps_low))
        xps_no_low = sample_machine_json(
            features={'assistant': False},
            hardware={
                'profile': 'dell-xps-14-da14260',
                'nvidia': False,
                'gpuVendors': ['intel'],
                'xps': {'enable': True, 'sku': '0DB9', 'lowPower': False},
            },
        )
        self.assertIn('cybexos-hardware-dell-xps-2026', machine.desired_system_packages(xps_no_low))
        self.assertNotIn('intel-lpmd', machine.desired_system_packages(xps_no_low))

        # write_managed_features accepts (packages, path), (path, packages), and kwargs.
        p1 = self.root / 'managed-order1.json'
        p2 = self.root / 'managed-order2.json'
        p3 = self.root / 'managed-kwargs.json'
        self.assertEqual(machine.write_managed_features(['vulkan-radeon', 'cybexos-assistant'], p1),
                         ['cybexos-assistant', 'vulkan-radeon'])
        self.assertEqual(machine.write_managed_features(p2, ['vulkan-radeon', 'cybexos-assistant']),
                         ['cybexos-assistant', 'vulkan-radeon'])
        self.assertEqual(machine.write_managed_features(path=p3, packages=['cybexos-assistant']),
                         ['cybexos-assistant'])
        self.assertEqual(machine.read_managed_features(p1), {'cybexos-assistant', 'vulkan-radeon'})
        self.assertEqual(machine.read_managed_features(p2), {'cybexos-assistant', 'vulkan-radeon'})
        self.assertEqual(machine.read_managed_features(p3), {'cybexos-assistant'})

    def test_apply_machine_config_enables_locale_and_fallback_in_locale_gen(self):
        locale_gen = self.root / 'etc/locale.gen'
        locale_gen.parent.mkdir(parents=True, exist_ok=True)
        locale_gen.write_text(
            '# Configuration file for locale-gen\n'
            '#en_US.UTF-8 UTF-8\n'
            '#de_DE.UTF-8 UTF-8\n'
            '#sr_RS.UTF-8@latin UTF-8\n'
        )
        cfg = sample_machine_json(locale='de_DE.utf8')
        machine.apply_machine_config(self.root, cfg)
        lines = locale_gen.read_text().splitlines()
        self.assertIn('de_DE.UTF-8 UTF-8', lines)
        self.assertIn('en_US.UTF-8 UTF-8', lines)
        self.assertEqual(lines.count('de_DE.UTF-8 UTF-8'), 1)
        self.assertEqual(lines.count('en_US.UTF-8 UTF-8'), 1)
        self.assertEqual((self.root / 'etc/locale.conf').read_text().splitlines()[-1], 'LANG=de_DE.utf8')

        # Re-applying is idempotent and preserves @modifier locales cleanly.
        cfg_mod = sample_machine_json(locale='sr_RS.UTF-8@latin')
        machine.apply_machine_config(self.root, cfg_mod)
        lines2 = locale_gen.read_text().splitlines()
        self.assertIn('sr_RS.UTF-8@latin UTF-8', lines2)
        self.assertIn('en_US.UTF-8 UTF-8', lines2)
        self.assertEqual(lines2.count('sr_RS.UTF-8@latin UTF-8'), 1)
        self.assertEqual(lines2.count('en_US.UTF-8 UTF-8'), 1)

        # Built-in POSIX/C locale does not get written as 'C UTF-8', only en_US.UTF-8 fallback.
        locale_gen.write_text('#en_US.UTF-8 UTF-8\n')
        machine.apply_machine_config(self.root, sample_machine_json(locale='C.UTF-8'))
        lines3 = locale_gen.read_text().splitlines()
        self.assertIn('en_US.UTF-8 UTF-8', lines3)
        self.assertNotIn('C.UTF-8 UTF-8', lines3)

    def test_nvidia_without_driver_and_open_transitions_retain_firmware_consistently(self):
        # NVIDIA withoutDriver vs nvidia-open both retain linux-firmware-nvidia.
        without_drv = machine.validate_machine_config(sample_machine_json(
            features={'assistant': False, 'steam': False},
            hardware={'profile': None, 'nvidia': False, 'nvidiaOpen': True, 'gpuVendors': ['nvidia']},
        ))
        with_open = machine.validate_machine_config(sample_machine_json(
            features={'assistant': False, 'steam': False},
            hardware={'profile': None, 'nvidia': True, 'nvidiaOpen': True, 'gpuVendors': ['nvidia']},
        ))
        self.assertEqual(
            machine.desired_system_packages(without_drv),
            ['linux-firmware-nvidia'],
        )
        self.assertEqual(
            machine.desired_system_packages(with_open),
            ['cybexos-hardware-nvidia-open', 'linux-firmware-nvidia'],
        )

        # Hybrid AMD + NVIDIA also retains both linux-firmware-amdgpu and linux-firmware-nvidia.
        amd_nvidia = machine.validate_machine_config(sample_machine_json(
            features={'assistant': False, 'steam': False},
            hardware={
                'profile': None, 'nvidia': True, 'nvidiaOpen': True,
                'gpuVendors': ['amd', 'nvidia'],
            },
        ))
        self.assertEqual(
            machine.desired_system_packages(amd_nvidia),
            [
                'cybexos-hardware-nvidia-open',
                'linux-firmware-amdgpu',
                'linux-firmware-nvidia',
                'vulkan-radeon',
            ],
        )

        # Transition withoutDriver -> nvidia-open adds ONLY cybexos-hardware-nvidia-open,
        # NEVER scheduling linux-firmware-nvidia for removal!
        add_up, rem_up, managed_up = machine.reconcile_feature_packages(
            with_open,
            current_cfg=without_drv,
            installed={'linux-firmware', 'linux-firmware-nvidia'},
            managed={'linux-firmware-nvidia'},
        )
        self.assertEqual(add_up, ['cybexos-hardware-nvidia-open'])
        self.assertEqual(rem_up, [])
        self.assertEqual(managed_up, ['cybexos-hardware-nvidia-open', 'linux-firmware-nvidia'])

        # Transition nvidia-open -> withoutDriver removes ONLY cybexos-hardware-nvidia-open,
        # retaining linux-firmware-nvidia cleanly!
        add_down, rem_down, managed_down = machine.reconcile_feature_packages(
            without_drv,
            current_cfg=with_open,
            installed={'linux-firmware', 'linux-firmware-nvidia', 'cybexos-hardware-nvidia-open'},
            managed=set(managed_up),
        )
        self.assertEqual(add_down, [])
        self.assertEqual(rem_down, ['cybexos-hardware-nvidia-open'])
        self.assertEqual(managed_down, ['linux-firmware-nvidia'])

    def test_ensure_pacman_db_symlink_ignores_alpm_version_marker_and_refuses_real_db(self):
        legacy = self.root / 'var/lib/pacman'
        (legacy / 'local').mkdir(parents=True)
        (legacy / 'local/ALPM_DB_VERSION').write_text('9\n')
        (legacy / 'sync').mkdir(parents=True)
        machine._ensure_pacman_db_symlink(self.root)
        self.assertTrue(legacy.is_symlink())
        self.assertEqual(os.readlink(legacy), '../../usr/lib/sysimage/pacman')

        # A real package database entry under /var/lib/pacman must still fail closed.
        legacy.unlink()
        (legacy / 'local/linux-6.12-1').mkdir(parents=True)
        (legacy / 'local/linux-6.12-1/desc').write_text('%NAME%\nlinux\n')
        with self.assertRaisesRegex(Failure, 'non-empty directory.*linux-6\\.12-1'):
            machine._ensure_pacman_db_symlink(self.root)

    def test_security_boot_services_browser_and_conflicting_user_unit_parity(self):
        # Pre-seed stale upstream symlinks from an earlier Arch install.
        stale_user = self.root / 'etc/systemd/user/graphical-session.target.wants'
        stale_user.mkdir(parents=True)
        for unit in ('cliphist.service', 'hyprsunset.service', 'evolution-alarm-notify.service'):
            (stale_user / unit).symlink_to(f'/usr/lib/systemd/user/{unit}')
        stale_lpmd = self.root / 'etc/systemd/system/multi-user.target.wants'
        stale_lpmd.mkdir(parents=True)
        (stale_lpmd / 'intel_lpmd.service').symlink_to('/usr/lib/systemd/system/intel_lpmd.service')

        cfg = sample_machine_json()
        cfg['locale'] = 'nl_NL.UTF-8'
        cfg['features']['fingerprint'] = True
        cfg['features']['localNetworkServices'] = True
        cfg['hardware']['profile'] = 'dell-xps-14-da14260'
        cfg['hardware']['xps'].update({'enable': True, 'sku': '0DB9'})
        machine.apply_machine_config(self.root, machine_json=cfg)

        # Fingerprint marker, kexec hardening, performance sysctls, quiet boot cmdline, hotspot nftables.
        self.assertTrue((self.root / 'etc/cybexos/fingerprint-enabled').is_file())
        sysctl_text = (self.root / 'etc/sysctl.d/90-cybexos.conf').read_text()
        for expected in (
            'kernel.kexec_load_disabled = 1',
            'vm.swappiness = 180',
            'vm.page-cluster = 0',
            'vm.watermark_boost_factor = 0',
            'vm.watermark_scale_factor = 125',
            'vm.dirty_background_bytes = 67108864',
            'vm.dirty_bytes = 268435456',
            'net.core.default_qdisc = fq',
            'net.ipv4.tcp_congestion_control = bbr',
        ):
            self.assertIn(expected, sysctl_text)
        self.assertIn('10.42.0.0/16', (self.root / 'etc/nftables.conf').read_text())
        params = machine.kernel_params(cfg)
        for expected in ('udev.log_level=3', 'systemd.show_status=false', 'vt.global_cursor_default=0', 'loglevel=0'):
            self.assertIn(expected, params)

        # intel_lpmd uses graphical.target + D-Bus alias; stale multi-user link removed.
        self.assertFalse((stale_lpmd / 'intel_lpmd.service').exists())
        self.assertTrue((self.root / 'etc/systemd/system/graphical.target.wants/intel_lpmd.service').is_symlink())
        self.assertTrue((self.root / 'etc/systemd/system/org.freedesktop.intel_lpmd.service').is_symlink())

        # cybexos-lid-guard follows systemd-logind and is listed in health-services.json.
        self.assertTrue((self.root / 'etc/systemd/system/systemd-logind.service.wants/cybexos-lid-guard.service').is_symlink())
        health = json.loads((self.root / 'etc/cybexos/health-services.json').read_text())
        self.assertIn('cybexos-lid-guard.service', health['units'])

        # Conflicting upstream user units cleaned up.
        for unit in ('cliphist.service', 'hyprsunset.service', 'evolution-alarm-notify.service'):
            self.assertFalse((stale_user / unit).exists())

        # Address-only Avahi config and SpellcheckLanguage browser policies.
        avahi = (self.root / 'etc/avahi/avahi-daemon.conf').read_text()
        self.assertIn('publish-addresses=yes', avahi)
        self.assertIn('publish-hinfo=no', avahi)
        self.assertIn('publish-workstation=no', avahi)
        for rel in (
            'etc/opt/chrome/policies/managed/cybexos-locale.json',
            'etc/brave/policies/managed/cybexos-locale.json',
            'etc/chromium/policies/managed/cybexos.json',
        ):
            pol = json.loads((self.root / rel).read_text())
            self.assertEqual(pol['SpellcheckLanguage'], ['nl'])

    def test_onepassword_list_gains_ardia_and_keeps_the_owners_browsers(self):
        listed = self.root / 'etc/1password/custom_allowed_browsers'
        machine._reconcile_onepassword_browsers(self.root)
        self.assertEqual((listed.read_text(), listed.stat().st_mode & 0o777), ('ardia\n', 0o644))
        listed.write_text('vivaldi-bin\nwavebox')
        for _ in range(2):
            machine._reconcile_onepassword_browsers(self.root)
            self.assertEqual(listed.read_text(), 'vivaldi-bin\nwavebox\nardia\n')
        listed.unlink()
        listed.symlink_to('/etc/passwd')
        self.assertEqual(machine._reconcile_onepassword_browsers(self.root), [])
        self.assertTrue(listed.is_symlink())


if __name__ == '__main__':
    unittest.main()
