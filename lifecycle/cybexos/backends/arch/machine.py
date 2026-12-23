"""Schema v1 `/etc/cybexos/machine.json` validator and idempotent Arch root reconciler."""
from __future__ import annotations

import contextlib
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
from typing import Any

from ... import paths, trust
from ...common import Failure, atomic, parse, read
from ...install_features import desktop_layouts, xkb_settings
from . import boot as arch_boot
from . import software as arch_software

MANAGED_HEADER = '# Managed by Cybex OS (cybexos-system-apply). Do not edit directly.\n'

DEFAULT_CYBEXOS_REPO_URL = f'{trust.ARCH_BASE}/stable/x86_64'
DEFAULT_MIRRORLIST = '/etc/pacman.d/mirrorlist'
PACMAN_DB_PATH = '/usr/lib/sysimage/pacman'
PACMAN_SYMLINK_TARGET = '../../usr/lib/sysimage/pacman'
DKMS_DB_PATH = '/usr/lib/sysimage/dkms'
DKMS_SYMLINK_TARGET = '../../usr/lib/sysimage/dkms'
RESOLV_SYMLINK_TARGET = '/run/systemd/resolve/stub-resolv.conf'
SYSTEM_PROFILES_PATH = Path('/usr/share/cybexos/hardware/profiles.json')
REPO_PROFILES_PATH = Path(__file__).resolve().parents[4] / 'arch/hardware/profiles.json'
SYSTEM_MODPROBE_TEMPLATES_DIR = Path('/usr/share/cybexos/hardware/modprobe.d')
REPO_MODPROBE_TEMPLATES_DIR = Path(__file__).resolve().parents[4] / 'arch/hardware/modprobe.d'
ZBOOK_MODPROBE_FILE = 'cybexos-hp-zbook-ultra-g1a.conf'
FRAMEWORK_UDEV_RULE = 'etc/udev/rules.d/90-cybexos-framework-ethernet.rules'
LEGACY_FRAMEWORK_UDEV_RULE = 'etc/udev/rules.d/80-cybexos-framework.rules'
HARDWARE_ENV_FILE = 'etc/environment.d/91-cybexos-hardware.conf'
LEGACY_PROFILE_ALIASES = frozenset({'dell-xps-13-dx13260'})
XPS_HAPTIC_INTENSITIES = {'low': 10, 'mid': 50, 'high': 100}

DEFAULT_NSSWITCH_CONF = (
    'passwd: files systemd\n'
    'group: files [SUCCESS=merge] systemd\n'
    'shadow: files systemd\n'
    'gshadow: files systemd\n'
    'publickey: files\n'
    'hosts: mymachines resolve [!UNAVAIL=return] files myhostname dns\n'
    'networks: files\n'
    'protocols: files\n'
    'services: files\n'
    'ethers: files\n'
    'rpc: files\n'
    'netgroup: files\n'
)

HOSTNAME_RE = re.compile(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$')
USER_RE = re.compile(r'^[a-z_][a-z0-9_-]{0,31}$')
TOKEN_RE = re.compile(r'^[A-Za-z0-9_+./@-]{1,80}$')
KEYMAP_RE = re.compile(r'^[A-Za-z0-9_+-]{1,64}$')
BUS_ID_RE = re.compile(r'^PCI:[0-9a-fA-F]{1,4}:[0-9a-fA-F]{1,2}:[0-7]$')

VALID_CHANNELS = ('stable', 'beta')
VALID_CADENCES = ('weekly', 'daily', 'manual')
VALID_GPU_VENDORS = frozenset({'amd', 'intel', 'nvidia'})
VALID_FEATURES = frozenset({
    'developer',
    'proprietary',
    'steam',
    'docker',
    'podman',
    'tailscale',
    'connectedWidgets',
    'assistant',
    'localNetworkServices',
    'fingerprint',
    'flathub',
})
FEATURE_PACKAGES: dict[str, str] = {
    'developer': 'cybexos-feature-developer',
    'docker': 'cybexos-feature-docker',
    'podman': 'cybexos-feature-podman',
    'steam': 'cybexos-feature-steam',
    'tailscale': 'cybexos-feature-tailscale',
    'connectedWidgets': 'cybexos-feature-connected-widgets',
    'localNetworkServices': 'cybexos-feature-lan-discovery',
    'assistant': 'cybexos-assistant',
}
EXTRA_KERNEL_PARAMS_LIMIT = 16
FORBIDDEN_EXTRA_KERNEL_PARAM_PREFIXES = (
    'root=',
    'rootflags=',
    'rootfstype=',
    'init=',
    'rdinit=',
    'initrd=',
    'boot_image=',
    'resume=',
    'resume_offset=',
    'lsm=',
    'apparmor=',
    'security=',
    'selinux=',
    'lockdown=',
    'mitigations=',
    'enforcing=',
    'rd.luks',
    'luks.',
    'cryptdevice=',
    'cryptkey=',
    'module.sig_enforce=',
    'rd.break',
    'rd.shell',
    'rd.emergency',
    'systemd.debug_shell',
    'systemd.debug-shell',
    'rd.systemd.debug_shell',
    'rd.systemd.debug-shell',
    'systemd.unit=',
    'rd.systemd.unit=',
    'systemd.mask=',
    'rd.systemd.mask=',
    'systemd.wants=',
    'rd.systemd.wants=',
    'systemd.mount-extra',
    'systemd.swap-extra',
    'spectre_v2=',
    'pti=',
    'nokaslr',
)
FORBIDDEN_EXTRA_KERNEL_PARAM_EXACT = frozenset({
    'single',
    'rescue',
    'emergency',
    '1',
    '2',
    '3',
    '4',
    '5',
    's',
    'ro',
    'rw',
    'root',
    'rootflags',
    'rootfstype',
    'init',
    'rdinit',
    'initrd',
    'boot_image',
    'resume',
    'resume_offset',
    'cryptdevice',
    'cryptkey',
    'lsm',
    'security',
    'apparmor',
    'selinux',
    'enforcing',
    'lockdown',
    'module.sig_enforce',
    'mitigations',
    'rd.break',
    'rd.shell',
    'rd.emergency',
    'systemd.debug_shell',
    'systemd.debug-shell',
    'rd.systemd.debug_shell',
    'rd.systemd.debug-shell',
    'init=/bin/sh',
    'nosmt',
    'nokaslr',
    'selinux=0',
    'apparmor=0',
})
MANAGED_FEATURES_REL = Path('etc/cybexos/managed-features.json')
DEFAULT_MANAGED_FEATURES_PATH = Path('/var/lib/cybexos/managed-features.json')
XPS_HAPTIC_SKUS = frozenset({'0DB9', '0DBA'})


def validate_extra_kernel_params(params: Any) -> list[str]:
    """Validate and deduplicate extra kernel parameters (shared with `cybexos-install`)."""
    if not isinstance(params, (list, tuple)):
        raise Failure('extraKernelParams must be a list of kernel parameters.')
    if len(params) > EXTRA_KERNEL_PARAMS_LIMIT:
        raise Failure(
            f'Too many extra kernel parameters (maximum {EXTRA_KERNEL_PARAMS_LIMIT}).'
        )
    cleaned: list[str] = []
    for param in params:
        if (not isinstance(param, str) or len(param) > 256
                or not arch_boot.KERNEL_PARAM_RE.fullmatch(param)
                or param.startswith('=')):
            raise Failure(f'Invalid kernel parameter in extraKernelParams: {param!r}')
        low = param.lower()
        if (low in FORBIDDEN_EXTRA_KERNEL_PARAM_EXACT
                or any(low.startswith(prefix) for prefix in FORBIDDEN_EXTRA_KERNEL_PARAM_PREFIXES)):
            raise Failure(
                f'Kernel parameter is not allowed in extraKernelParams: {param!r}'
            )
        if param not in cleaned:
            cleaned.append(param)
    return cleaned


@contextlib.contextmanager
def _public_umask(mask: int = 0o022):
    """Temporarily apply a public umask (0022) while writing candidate root files/dirs."""
    previous = os.umask(mask)
    try:
        yield
    finally:
        os.umask(previous)

# Hardware system unit -> list of (wants_dir, unit_name, unit_path_in_usr) entries.
HARDWARE_SYSTEM_UNIT_TARGETS: dict[str, tuple[tuple[str, str, str], ...]] = {
    'thermald.service': (
        ('multi-user.target.wants', 'thermald.service', '/usr/lib/systemd/system/thermald.service'),
    ),
    'xps-haptic-touchpad.service': (
        ('multi-user.target.wants', 'xps-haptic-touchpad.service',
         '/usr/lib/systemd/system/xps-haptic-touchpad.service'),
    ),
    'xps-panel-link.service': (
        ('multi-user.target.wants', 'xps-panel-link.service',
         '/usr/lib/systemd/system/xps-panel-link.service'),
    ),
    'intel_lpmd.service': (
        ('graphical.target.wants', 'intel_lpmd.service',
         '/usr/lib/systemd/system/intel_lpmd.service'),
        ('', 'org.freedesktop.intel_lpmd.service',
         '/usr/lib/systemd/system/intel_lpmd.service'),
    ),
    'switcheroo-control.service': (
        ('multi-user.target.wants', 'switcheroo-control.service',
         '/usr/lib/systemd/system/switcheroo-control.service'),
    ),
    'nvidia-suspend.service': (
        ('systemd-suspend.service.wants', 'nvidia-suspend.service',
         '/usr/lib/systemd/system/nvidia-suspend.service'),
    ),
    'nvidia-hibernate.service': (
        ('systemd-hibernate.service.wants', 'nvidia-hibernate.service',
         '/usr/lib/systemd/system/nvidia-hibernate.service'),
    ),
    'nvidia-resume.service': (
        ('systemd-suspend.service.wants', 'nvidia-resume.service',
         '/usr/lib/systemd/system/nvidia-resume.service'),
        ('systemd-hibernate.service.wants', 'nvidia-resume.service',
         '/usr/lib/systemd/system/nvidia-resume.service'),
    ),
}

# Hardware user unit -> (wants_dir, unit_name, unit_path_in_usr).
HARDWARE_USER_UNIT_TARGETS: dict[str, tuple[str, str, str]] = {
    'xps-speaker-tuning.service': (
        'hyprland-session.target.wants',
        'xps-speaker-tuning.service',
        '/usr/lib/systemd/user/xps-speaker-tuning.service',
    ),
}


def load_hardware_profiles(
    root: str | Path | None = None,
    profiles_path: str | Path | None = None,
) -> dict[str, Any]:
    """Load Arch hardware profiles from `/usr/share/cybexos/hardware/profiles.json` or repo."""
    candidates: list[Path] = []
    if profiles_path is not None:
        candidates.append(Path(profiles_path))
    if root is not None:
        candidates.append(Path(root) / 'usr/share/cybexos/hardware/profiles.json')
    candidates.extend([SYSTEM_PROFILES_PATH, REPO_PROFILES_PATH])
    for candidate in candidates:
        if candidate.is_file():
            data = parse(candidate.read_bytes())
            if isinstance(data, dict) and isinstance(data.get('profiles'), dict):
                return data
            raise Failure(f'Invalid Arch hardware profiles catalog: {candidate}')
    raise Failure('Could not locate Arch hardware profiles catalog (profiles.json).')


def valid_profiles(profiles_doc: dict[str, Any] | None = None) -> frozenset[str]:
    doc = profiles_doc if profiles_doc is not None else load_hardware_profiles()
    return frozenset((doc.get('profiles') or {}).keys()) | LEGACY_PROFILE_ALIASES


VALID_PROFILES = valid_profiles()


def resolve_hardware_profile(
    cfg: dict[str, Any],
    profiles_doc: dict[str, Any] | None = None,
) -> tuple[str | None, dict[str, Any] | None]:
    """Resolve the active profile ID and spec from `profiles.json` and `machine.json`."""
    doc = profiles_doc if profiles_doc is not None else load_hardware_profiles()
    profiles = doc.get('profiles') or {}
    hw = cfg['hardware']
    profile_id = hw.get('profile')
    xps = hw['xps']
    zbook = hw['zbookUltraG1a']

    if isinstance(profile_id, str) and profile_id in profiles:
        return profile_id, profiles[profile_id]
    if profile_id == 'dell-xps-13-dx13260':
        mapped = (
            'dell-xps-13-dx13260-ptl'
            if xps.get('sku', '').upper() == '0E54'
            else 'dell-xps-13-dx13260-wcl'
        )
        return mapped, profiles.get(mapped)
    if profile_id is None:
        if xps['enable'] and xps['sku']:
            sku_upper = xps['sku'].upper()
            for pid, spec in profiles.items():
                match = spec.get('match') or {}
                if isinstance(match.get('xpsSku'), str) and match['xpsSku'].upper() == sku_upper:
                    return pid, spec
        if zbook['enable']:
            for pid, spec in profiles.items():
                match = spec.get('match') or {}
                if match.get('zbookUltraG1a') is True:
                    return pid, spec
    return None, None

# Always-enabled system services mapped to (target_wants_dir, unit_name, unit_path_in_usr).
BASE_SERVICES: tuple[tuple[str, str, str], ...] = (
    ('multi-user.target.wants', 'NetworkManager.service',
     '/usr/lib/systemd/system/NetworkManager.service'),
    ('multi-user.target.wants', 'systemd-resolved.service',
     '/usr/lib/systemd/system/systemd-resolved.service'),
    ('multi-user.target.wants', 'nftables.service',
     '/usr/lib/systemd/system/nftables.service'),
    ('multi-user.target.wants', 'apparmor.service',
     '/usr/lib/systemd/system/apparmor.service'),
    ('multi-user.target.wants', 'cybexos-recover.service',
     '/usr/lib/systemd/system/cybexos-recover.service'),
    ('multi-user.target.wants', 'cybexos-boot-started.service',
     '/usr/lib/systemd/system/cybexos-boot-started.service'),
    ('multi-user.target.wants', 'cybexos-lid-guard.service',
     '/usr/lib/systemd/system/cybexos-lid-guard.service'),
    ('systemd-logind.service.wants', 'cybexos-lid-guard.service',
     '/usr/lib/systemd/system/cybexos-lid-guard.service'),
    ('NetworkManager.service.wants', 'cybexos-network-defaults.service',
     '/usr/lib/systemd/system/cybexos-network-defaults.service'),
    ('multi-user.target.wants', 'sshd.service',
     '/usr/lib/systemd/system/sshd.service'),
    ('multi-user.target.wants', 'systemd-timesyncd.service',
     '/usr/lib/systemd/system/systemd-timesyncd.service'),
    ('bluetooth.target.wants', 'bluetooth.service',
     '/usr/lib/systemd/system/bluetooth.service'),
    ('graphical.target.wants', 'power-profiles-daemon.service',
     '/usr/lib/systemd/system/power-profiles-daemon.service'),
    ('sockets.target.wants', 'cups.socket',
     '/usr/lib/systemd/system/cups.socket'),
    ('timers.target.wants', 'cybexos-maintenance-auto.timer',
     '/usr/lib/systemd/system/cybexos-maintenance-auto.timer'),
    ('timers.target.wants', 'fwupd-refresh.timer',
     '/usr/lib/systemd/system/fwupd-refresh.timer'),
    ('timers.target.wants', 'fstrim.timer',
     '/usr/lib/systemd/system/fstrim.timer'),
)

UPDATE_AUTO_TIMER: tuple[str, str, str] = (
    'timers.target.wants',
    'cybexos-update-auto.timer',
    '/usr/lib/systemd/system/cybexos-update-auto.timer',
)

AUTOLOGIN_SPLASH_UNITS: tuple[tuple[str, str, str], ...] = (
    ('sockets.target.wants', 'cybexos-splash-quit.socket',
     '/usr/lib/systemd/system/cybexos-splash-quit.socket'),
    ('plymouth-quit.service.wants', 'cybexos-splash-quit.timer',
     '/usr/lib/systemd/system/cybexos-splash-quit.timer'),
)

FEATURE_SERVICES: dict[str, tuple[str, str, str]] = {
    'docker': ('sockets.target.wants', 'docker.socket',
               '/usr/lib/systemd/system/docker.socket'),
    'tailscale': ('multi-user.target.wants', 'tailscaled.service',
                  '/usr/lib/systemd/system/tailscaled.service'),
    'localNetworkServices': ('multi-user.target.wants', 'avahi-daemon.service',
                             '/usr/lib/systemd/system/avahi-daemon.service'),
    'fingerprint': ('multi-user.target.wants', 'fprintd.service',
                    '/usr/lib/systemd/system/fprintd.service'),
}


def _bool(data: dict[str, Any], key: str, default: bool) -> bool:
    val = data.get(key, default)
    if type(val) is not bool:
        raise Failure(f'machine.json field "{key}" must be a boolean.')
    return val


def validate_machine_config(
    raw: Any,
    *,
    profiles_doc: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Validate and normalize schema v1 `/etc/cybexos/machine.json`."""
    if not isinstance(raw, dict):
        raise Failure('machine.json must be a JSON object.')
    if raw.get('schema', 1) != 1 or type(raw.get('schema', 1)) is not int:
        raise Failure('Unsupported machine.json schema version.')

    hostname = raw.get('hostname', 'cybexos')
    if not isinstance(hostname, str) or not HOSTNAME_RE.fullmatch(hostname):
        raise Failure(f'Invalid hostname in machine.json: {hostname!r}')

    primary_user = raw.get('primaryUser')
    if not isinstance(primary_user, str) or not USER_RE.fullmatch(primary_user):
        raise Failure(f'Invalid primaryUser in machine.json: {primary_user!r}')

    encrypted = _bool(raw, 'encrypted', False)
    auto_login = _bool(raw, 'autoLogin', False)
    if auto_login and not encrypted:
        raise Failure(
            'Automatic login requires full-disk encryption (encrypted=true) in machine.json.'
        )

    channel = raw.get('channel', 'stable')
    if channel not in VALID_CHANNELS:
        raise Failure(f'Invalid update channel in machine.json: {channel!r}')

    cadence = raw.get('updateCadence', 'weekly')
    if cadence not in VALID_CADENCES:
        raise Failure(f'Invalid updateCadence in machine.json: {cadence!r}')

    timezone = raw.get('timezone', 'UTC')
    if not isinstance(timezone, str) or not TOKEN_RE.fullmatch(timezone) or '..' in timezone:
        raise Failure(f'Invalid timezone in machine.json: {timezone!r}')

    locale = raw.get('locale', 'en_US.UTF-8')
    if not isinstance(locale, str) or not TOKEN_RE.fullmatch(locale) or '..' in locale:
        raise Failure(f'Invalid locale in machine.json: {locale!r}')

    keyboard = raw.get('keyboard', 'us')
    if not isinstance(keyboard, str) or not KEYMAP_RE.fullmatch(keyboard):
        raise Failure(f'Invalid keyboard keymap in machine.json: {keyboard!r}')

    desktop_keyboard = raw.get('desktopKeyboard', keyboard)
    if not isinstance(desktop_keyboard, str) or not KEYMAP_RE.fullmatch(desktop_keyboard):
        raise Failure(f'Invalid desktopKeyboard layout in machine.json: {desktop_keyboard!r}')
    desktop_variant = raw.get('desktopKeyboardVariant', '')
    if not isinstance(desktop_variant, str) or (desktop_variant and not KEYMAP_RE.fullmatch(desktop_variant)):
        raise Failure(f'Invalid desktopKeyboardVariant in machine.json: {desktop_variant!r}')

    raw_features = raw.get('features', {})
    if not isinstance(raw_features, dict):
        raise Failure('machine.json "features" must be an object.')
    unknown_features = set(raw_features) - VALID_FEATURES
    if unknown_features:
        raise Failure(f'Unknown feature(s) in machine.json: {", ".join(sorted(unknown_features))}')
    features = {
        'developer': False,
        'proprietary': False,
        'steam': False,
        'docker': False,
        'podman': False,
        'tailscale': False,
        'connectedWidgets': False,
        'assistant': True,
        'localNetworkServices': False,
        'fingerprint': True,
        'flathub': True,
    }
    for key, val in raw_features.items():
        if type(val) is not bool:
            raise Failure(f'Feature "{key}" in machine.json must be a boolean.')
        features[key] = val

    raw_hw = raw.get('hardware', {})
    if not isinstance(raw_hw, dict):
        raise Failure('machine.json "hardware" must be an object.')
    allowed_profiles = valid_profiles(profiles_doc)
    profile = raw_hw.get('profile')
    if profile is not None and (not isinstance(profile, str) or profile not in allowed_profiles):
        raise Failure(f'Unknown hardware profile in machine.json: {profile!r}')
    nvidia = _bool(raw_hw, 'nvidia', False)
    nvidia_open = _bool(raw_hw, 'nvidiaOpen', True)

    raw_prime = raw_hw.get('nvidiaPrime', {})
    if not isinstance(raw_prime, dict):
        raise Failure('hardware.nvidiaPrime must be an object.')
    prime_enable = _bool(raw_prime, 'enable', False)
    nvidia_prime = {'enable': prime_enable}
    for bus_key in ('intelBusId', 'amdgpuBusId', 'nvidiaBusId'):
        bus_val = raw_prime.get(bus_key, '')
        if not isinstance(bus_val, str) or (bus_val and not BUS_ID_RE.fullmatch(bus_val)):
            raise Failure(f'Invalid hardware.nvidiaPrime.{bus_key}: {bus_val!r}')
        nvidia_prime[bus_key] = bus_val

    gpu_vendors = raw_hw.get('gpuVendors')
    if gpu_vendors is not None:
        if (not isinstance(gpu_vendors, list)
                or any(not isinstance(v, str) or v not in VALID_GPU_VENDORS for v in gpu_vendors)):
            raise Failure('hardware.gpuVendors must be null or a list of amd/intel/nvidia.')
        gpu_vendors = sorted(set(gpu_vendors))

    raw_xps = raw_hw.get('xps', {})
    if not isinstance(raw_xps, dict):
        raise Failure('hardware.xps must be an object.')
    xps_enable = _bool(raw_xps, 'enable', False)
    xps_sku = str(raw_xps.get('sku', ''))
    if xps_sku and not re.fullmatch(r'[0-9A-Za-z]{4}', xps_sku):
        raise Failure(f'Invalid hardware.xps.sku: {xps_sku!r}')
    xps = {
        'enable': xps_enable,
        'sku': xps_sku,
        'panel': str(raw_xps.get('panel', ''))[:32],
        'camera': _bool(raw_xps, 'camera', False),
        'lowPower': _bool(raw_xps, 'lowPower', True),
        'hapticIntensity': str(raw_xps.get('hapticIntensity', 'high')),
    }
    if xps['hapticIntensity'] not in ('low', 'mid', 'high'):
        raise Failure('hardware.xps.hapticIntensity must be low, mid, or high.')

    raw_zbook = raw_hw.get('zbookUltraG1a', {})
    if not isinstance(raw_zbook, dict):
        raise Failure('hardware.zbookUltraG1a must be an object.')
    zbook = {
        'enable': _bool(raw_zbook, 'enable', False),
        'smartPc': _bool(raw_zbook, 'smartPc', False),
    }

    raw_fw13 = raw_hw.get('framework13Amd7040', {})
    if not isinstance(raw_fw13, dict):
        raise Failure('hardware.framework13Amd7040 must be an object.')
    framework13 = {
        'disablePsr': _bool(raw_fw13, 'disablePsr', True),
        'ethernetAutosuspend': _bool(raw_fw13, 'ethernetAutosuspend', True),
    }

    raw_t14 = raw_hw.get('thinkpadT14Gen5Amd', {})
    if not isinstance(raw_t14, dict):
        raise Failure('hardware.thinkpadT14Gen5Amd must be an object.')
    thinkpad_t14 = {
        'preventEcWakeup': _bool(raw_t14, 'preventEcWakeup', True),
    }

    ssh_ports = raw.get('sshPorts', [22])
    if (not isinstance(ssh_ports, list) or not ssh_ports
            or any(type(p) is not int or not 1 <= p <= 65535 for p in ssh_ports)):
        raise Failure('machine.json sshPorts must be a non-empty list of TCP ports.')

    default_repo_url = (
        DEFAULT_CYBEXOS_REPO_URL
        if channel == 'stable'
        else f'{trust.ARCH_BASE}/{channel}/x86_64'
    )
    repo_url = raw.get('cybexosRepoUrl', default_repo_url)
    if (not isinstance(repo_url, str) or not repo_url.startswith('https://')
            or any(c in repo_url for c in ('\n', '\r', ' ', '\t'))):
        raise Failure('machine.json cybexosRepoUrl must be a valid HTTPS URL.')

    version = raw.get('version', '2.0.0')
    if not isinstance(version, str) or not re.fullmatch(r'[0-9A-Za-z.+-]{1,64}', version):
        raise Failure(f'Invalid version in machine.json: {version!r}')

    raw_extra_params = raw.get('extraKernelParams', [])
    extra_kernel_params = validate_extra_kernel_params(raw_extra_params)

    return {
        'schema': 1,
        'hostname': hostname,
        'primaryUser': primary_user,
        'encrypted': encrypted,
        'autoLogin': auto_login,
        'channel': channel,
        'updateCadence': cadence,
        'timezone': timezone,
        'locale': locale,
        'keyboard': keyboard,
        'desktopKeyboard': desktop_keyboard,
        'desktopKeyboardVariant': desktop_variant,
        'features': features,
        'hardware': {
            'profile': profile,
            'nvidia': nvidia,
            'nvidiaOpen': nvidia_open,
            'nvidiaPrime': nvidia_prime,
            'gpuVendors': gpu_vendors,
            'xps': xps,
            'zbookUltraG1a': zbook,
            'framework13Amd7040': framework13,
            'thinkpadT14Gen5Amd': thinkpad_t14,
        },
        'sshPorts': ssh_ports,
        'cybexosRepoUrl': repo_url,
        'extraKernelParams': extra_kernel_params,
        'version': version,
    }


def _safe_path(root: Path, rel: str) -> Path:
    """Resolve `root / rel` while preventing symlinks from escaping `root`."""
    base = root.resolve()
    parts = Path(rel).parts
    if any(p in ('', '.', '..') or p.startswith('/') for p in parts):
        raise Failure(f'Unsafe relative path: {rel!r}')
    current = base
    for part in parts[:-1]:
        current = current / part
        if current.is_symlink():
            resolved = current.resolve()
            if not resolved.is_relative_to(base):
                raise Failure(f'Symlink escapes root while reconciling {rel}.')
    target = current / parts[-1]
    if target.is_symlink():
        raise Failure(f'Refusing to overwrite unexpected symlink at {rel}.')
    return target


def _write_managed(root: Path, rel: str, content: str, mode: int = 0o644) -> str:
    target = _safe_path(root, rel)
    if target.is_file():
        existing = target.read_text(encoding='utf-8', errors='replace')
        if existing == content:
            return '/' + rel
    atomic(target, content.encode('utf-8'), mode)
    return '/' + rel


def _write_json(root: Path, rel: str, value: Any, mode: int = 0o644) -> str:
    target = _safe_path(root, rel)
    atomic(target, value, mode)
    return '/' + rel


XKB_FOLDERS = ('usr/share/xkeyboard-config-2', 'usr/share/X11/xkb')


def render_weston_ini(root: Path, cfg: dict[str, Any]) -> str | None:
    """The login screen's keyboard (SDDM's Weston), as NixOS gives it; None keeps Weston's US layout.

    Weston does not start with a layout XKB cannot compile, so only one this
    root has is named: without it there would be no login screen at all.
    """
    settings = xkb_settings(cfg['desktopKeyboard'], cfg['desktopKeyboardVariant'])
    for layout, variant in desktop_layouts(cfg['desktopKeyboard'], cfg['desktopKeyboardVariant']):
        # Arch's usr/share/X11/xkb is an absolute link to the first folder: it
        # leads out of a root that is not the running one.
        symbols = next((path for path in (root / folder / 'symbols' / layout for folder in XKB_FOLDERS) if path.is_file()), None)
        if symbols is None:
            return None
        if variant and f'xkb_symbols "{variant}"' not in symbols.read_text(encoding='utf-8', errors='replace'):
            return None
    return MANAGED_HEADER + '[keyboard]\n' + ''.join(f'keymap_{key}={value}\n' for key, value in settings.items())


def render_pacman_conf(cfg: dict[str, Any]) -> str:
    """Render `/etc/pacman.conf` with `[cybexos]` strictly below `[core]` and `[extra]`."""
    lines = [
        MANAGED_HEADER.rstrip('\n'),
        '[options]',
        'HoldPkg     = pacman glibc',
        'Architecture = x86_64',
        f'DBPath      = {PACMAN_DB_PATH}',
        'CheckSpace',
        'ParallelDownloads = 5',
        'DownloadUser = alpm',
        'SigLevel    = Required DatabaseOptional',
        'LocalFileSigLevel = Optional',
        '',
        '[core]',
        f'Include = {DEFAULT_MIRRORLIST}',
        '',
        '[extra]',
        f'Include = {DEFAULT_MIRRORLIST}',
    ]
    if cfg['features'].get('steam'):
        lines.extend([
            '',
            '[multilib]',
            f'Include = {DEFAULT_MIRRORLIST}',
        ])
    lines.extend([
        '',
        '# [cybexos] sits strictly below Arch repositories so Arch packages always win.',
        '[cybexos]',
        'SigLevel = Required DatabaseRequired',
        f'Server = {cfg["cybexosRepoUrl"]}',
        '',
    ])
    return '\n'.join(lines)


def mkinitcpio_modules(
    cfg: dict[str, Any],
    *,
    profiles_doc: dict[str, Any] | None = None,
) -> list[str]:
    """Compute native KMS & filesystem initramfs modules from hardware configuration."""
    doc = profiles_doc if profiles_doc is not None else load_hardware_profiles()
    gpu_catalog = doc.get('gpuVendors') or {}
    nvidia_driver = (doc.get('drivers') or {}).get('nvidia-open') or {}
    nvidia_mods = list(
        nvidia_driver.get('initramfsModules')
        or ['nvidia', 'nvidia_modeset', 'nvidia_uvm', 'nvidia_drm'],
    )
    amd_mods = list((gpu_catalog.get('amd') or {}).get('initramfsModules') or ['amdgpu'])
    intel_mods = list((gpu_catalog.get('intel') or {}).get('initramfsModules') or ['i915', 'xe'])
    nouveau_mods = list(
        ((gpu_catalog.get('nvidia') or {}).get('withoutDriver') or {}).get('initramfsModules')
        or ['nouveau'],
    )

    hw = cfg['hardware']
    vendors = hw['gpuVendors']
    modules: list[str] = ['btrfs']
    if vendors is None:
        modules.extend(amd_mods)
        modules.extend(intel_mods)
        if hw['nvidia']:
            modules.extend(nvidia_mods)
    else:
        if 'amd' in vendors:
            modules.extend(amd_mods)
        if 'intel' in vendors:
            modules.extend(intel_mods)
        if 'nvidia' in vendors or hw['nvidia']:
            if hw['nvidia']:
                modules.extend(nvidia_mods)
            else:
                modules.extend(nouveau_mods)
    return list(dict.fromkeys(modules))


def render_mkinitcpio_conf(
    cfg: dict[str, Any],
    *,
    profiles_doc: dict[str, Any] | None = None,
) -> str:
    """Render `/etc/mkinitcpio.conf` with systemd, sd-vconsole, microcode, plymouth, sd-encrypt."""
    modules = mkinitcpio_modules(cfg, profiles_doc=profiles_doc)
    hooks = [
        'base', 'systemd', 'autodetect', 'microcode', 'modconf',
        'kms', 'keyboard', 'sd-vconsole', 'plymouth', 'block',
    ]
    if cfg['encrypted']:
        hooks.append('sd-encrypt')
    hooks.append('filesystems')
    return (
        MANAGED_HEADER
        + f'MODULES=({" ".join(modules)})\n'
        + 'BINARIES=()\n'
        + 'FILES=()\n'
        + f'HOOKS=({" ".join(hooks)})\n'
        + 'COMPRESSION="zstd"\n'
    )


def render_mkinitcpio_preset() -> str:
    """Render `/etc/mkinitcpio.d/linux.preset` with `fallback` disabled."""
    return (
        MANAGED_HEADER
        + 'ALL_kver="/boot/vmlinuz-linux"\n'
        + 'PRESETS=(\'default\')\n'
        + 'default_image="/boot/initramfs-linux.img"\n'
    )


def _matching_panel_rules(
    profile_spec: dict[str, Any] | None,
    panel: str,
) -> list[dict[str, Any]]:
    if not isinstance(profile_spec, dict) or not panel:
        return []
    panel_low = panel.lower()
    matched: list[dict[str, Any]] = []
    for rule in profile_spec.get('panelRules') or []:
        if not isinstance(rule, dict):
            continue
        exact = rule.get('panel')
        prefix = rule.get('panelPrefix')
        if isinstance(exact, str) and panel_low == exact.lower():
            matched.append(rule)
        elif isinstance(prefix, str) and panel_low.startswith(prefix.lower()):
            matched.append(rule)
    return matched


def _profile_option_enabled(cfg: dict[str, Any], option_key: str, default: bool) -> bool:
    hw = cfg['hardware']
    if option_key == 'lowPower':
        return bool(hw['xps'].get('lowPower', default))
    if option_key == 'disablePsr':
        return bool(hw['framework13Amd7040'].get('disablePsr', default))
    if option_key == 'ethernetAutosuspend':
        return bool(hw['framework13Amd7040'].get('ethernetAutosuspend', default))
    if option_key == 'preventEcWakeup':
        return bool(hw['thinkpadT14Gen5Amd'].get('preventEcWakeup', default))
    if option_key == 'smartPc':
        return bool(hw['zbookUltraG1a'].get('smartPc', default))
    return default


def kernel_params(
    cfg: dict[str, Any],
    *,
    profiles_doc: dict[str, Any] | None = None,
) -> list[str]:
    """Compute stock-kernel boot parameters (AppArmor LSM + `profiles.json` quirks)."""
    doc = profiles_doc if profiles_doc is not None else load_hardware_profiles()
    params = [
        'quiet',
        'splash',
        'udev.log_level=3',
        'rd.udev.log_level=3',
        'systemd.show_status=false',
        'rd.systemd.show_status=false',
        'vt.global_cursor_default=0',
        'loglevel=0',
        'lsm=landlock,lockdown,yama,integrity,apparmor,bpf',
    ]
    hw = cfg['hardware']
    if hw['nvidia']:
        nvidia_spec = (doc.get('drivers') or {}).get('nvidia-open') or {}
        params.extend(nvidia_spec.get('kernelParams') or ['nvidia-drm.modeset=1'])

    _, profile_spec = resolve_hardware_profile(cfg, doc)
    if isinstance(profile_spec, dict):
        params.extend(profile_spec.get('kernelParams') or [])
        for rule in _matching_panel_rules(profile_spec, hw['xps'].get('panel', '')):
            params.extend(rule.get('kernelParams') or [])
        for opt_name, opt_spec in (profile_spec.get('options') or {}).items():
            if not isinstance(opt_spec, dict) or not opt_spec.get('kernelParams'):
                continue
            if _profile_option_enabled(cfg, opt_name, bool(opt_spec.get('default', True))):
                params.extend(opt_spec['kernelParams'])
    for extra in cfg.get('extraKernelParams') or []:
        params.append(extra)
    return list(dict.fromkeys(params))


def desired_system_packages(
    cfg: dict[str, Any],
    *,
    profiles_doc: dict[str, Any] | None = None,
) -> list[str]:
    """Compute the canonical sorted list of feature, GPU, and hardware profile packages for `cfg`."""
    doc = profiles_doc if profiles_doc is not None else load_hardware_profiles()
    validated = validate_machine_config(cfg, profiles_doc=doc)
    features = validated['features']
    hw = validated['hardware']
    steam = bool(features.get('steam', False))

    wanted: set[str] = {
        pkg for feature, pkg in FEATURE_PACKAGES.items()
        if features.get(feature, False)
    }

    gpu_catalog = doc.get('gpuVendors') or {}
    drivers = doc.get('drivers') or {}
    vendors = hw.get('gpuVendors')
    vendor_keys = vendors if isinstance(vendors, list) else ['unknown']

    for vendor in vendor_keys:
        spec = gpu_catalog.get(vendor) or {}
        if not isinstance(spec, dict):
            continue
        if vendor == 'nvidia':
            wanted.update(p for p in (spec.get('packages') or []) if isinstance(p, str) and p)
            without_driver = spec.get('withoutDriver') or {}
            if isinstance(without_driver, dict):
                if hw['nvidia']:
                    # Retain NVIDIA firmware packages even when the NVIDIA driver is enabled
                    # (cybexos-hardware-nvidia-open depends on linux-firmware-nvidia).
                    wanted.update(
                        p for p in (without_driver.get('packages') or [])
                        if isinstance(p, str) and p.startswith('linux-firmware-')
                    )
                else:
                    wanted.update(
                        p for p in (without_driver.get('packages') or [])
                        if isinstance(p, str) and p
                    )
                    if steam:
                        wanted.update(
                            p for p in (without_driver.get('steamPackages') or [])
                            if isinstance(p, str) and p
                        )
            continue
        wanted.update(p for p in (spec.get('packages') or []) if isinstance(p, str) and p)
        if steam:
            wanted.update(
                p for p in (spec.get('steamPackages') or []) if isinstance(p, str) and p
            )

    if hw['nvidia']:
        if hw['nvidiaOpen']:
            nv_open = drivers.get('nvidia-open') or {}
            nv_pkg = nv_open.get('package') or 'cybexos-hardware-nvidia-open'
            if isinstance(nv_pkg, str) and nv_pkg:
                wanted.add(nv_pkg)
            wanted.add('linux-firmware-nvidia')
            wanted.update(
                p for p in (nv_open.get('packages') or []) if isinstance(p, str) and p
            )
            if hw['nvidiaPrime']['enable']:
                prime = nv_open.get('prime') or {}
                wanted.update(
                    p for p in (prime.get('packages') or []) if isinstance(p, str) and p
                )
            if steam:
                wanted.update(
                    p for p in (nv_open.get('steamPackages') or []) if isinstance(p, str) and p
                )
        else:
            nv580 = drivers.get('nvidia-580') or {}
            if nv580.get('available') is False:
                raise Failure(
                    nv580.get('reason')
                    or 'Legacy NVIDIA 580 driver is not available on Arch Linux.'
                )
            nv_pkg = nv580.get('package')
            if isinstance(nv_pkg, str) and nv_pkg:
                wanted.add(nv_pkg)
            wanted.add('linux-firmware-nvidia')
            wanted.update(
                p for p in (nv580.get('packages') or []) if isinstance(p, str) and p
            )
            if steam:
                wanted.update(
                    p for p in (nv580.get('steamPackages') or []) if isinstance(p, str) and p
                )

    _, profile_spec = resolve_hardware_profile(validated, doc)
    if isinstance(profile_spec, dict):
        pkg = profile_spec.get('package')
        if isinstance(pkg, str) and pkg:
            wanted.add(pkg)
        wanted.update(
            p for p in (profile_spec.get('packages') or []) if isinstance(p, str) and p
        )
        for opt_name, opt_spec in (profile_spec.get('options') or {}).items():
            if not isinstance(opt_spec, dict) or not opt_spec.get('packages'):
                continue
            if _profile_option_enabled(validated, opt_name, bool(opt_spec.get('default', True))):
                wanted.update(p for p in opt_spec['packages'] if isinstance(p, str) and p)

    return sorted(wanted)


def desired_machine_packages(
    cfg: dict[str, Any],
    *,
    profiles_doc: dict[str, Any] | None = None,
) -> set[str]:
    """Compute feature, GPU, and hardware packages declared by a validated `machine.json`."""
    return set(desired_system_packages(cfg, profiles_doc=profiles_doc))


def machine_package_delta(
    current_cfg: dict[str, Any] | None,
    target_cfg: dict[str, Any],
    *,
    installed: set[str] | None = None,
    profiles_doc: dict[str, Any] | None = None,
) -> tuple[list[str], list[str]]:
    """Return `(to_add, to_remove)` feature/hardware packages between two machine configs."""
    doc = profiles_doc if profiles_doc is not None else load_hardware_profiles()
    cur_desired = (
        desired_machine_packages(current_cfg, profiles_doc=doc)
        if current_cfg is not None else set()
    )
    tgt_desired = desired_machine_packages(target_cfg, profiles_doc=doc)
    added = tgt_desired - cur_desired
    removed = cur_desired - tgt_desired
    if installed is not None:
        to_add = sorted(pkg for pkg in added if pkg not in installed)
        to_remove = sorted(pkg for pkg in removed if pkg in installed)
    else:
        to_add = sorted(added)
        to_remove = sorted(removed)
    return to_add, to_remove


def read_managed_features(
    path: str | Path = DEFAULT_MANAGED_FEATURES_PATH,
) -> set[str] | None:
    """Read Cybex-managed feature/hardware package ownership, or None if uninitialized."""
    target = Path(path)
    if not target.is_file() or target.is_symlink():
        return None
    try:
        data = read(target)
    except (Failure, OSError):
        return None
    if (not isinstance(data, dict) or data.get('schema') != 1
            or not isinstance(data.get('packages'), list)):
        return None
    return {
        pkg for pkg in data['packages']
        if isinstance(pkg, str) and arch_software.PKG_NAME_RE.fullmatch(pkg)
    }


def write_managed_features(
    packages: set[str] | list[str] | tuple[str, ...] | str | Path,
    path: str | Path | set[str] | list[str] | tuple[str, ...] = DEFAULT_MANAGED_FEATURES_PATH,
) -> list[str]:
    """Atomically write validated Cybex-managed feature/hardware package ownership.

    Accepts both `(packages, path)` and `(path, packages)` (as well as keyword
    arguments `path=..., packages=...`) so both the installer and updater can
    seed `<root>/etc/cybexos/managed-features.json` and
    `/var/lib/cybexos/managed-features.json` cleanly.
    """
    if isinstance(packages, (str, Path)):
        if isinstance(path, (str, Path)):
            raise Failure('write_managed_features requires a package list.')
        target_path = Path(packages)
        pkg_items = path
    else:
        if not isinstance(path, (str, Path)):
            raise Failure('write_managed_features requires a valid destination path.')
        target_path = Path(path)
        pkg_items = packages
    clean = arch_software.validate_package_names(sorted(set(pkg_items)))
    atomic(target_path, {'schema': 1, 'packages': clean}, 0o644)
    return clean


def sync_managed_features_from_root(
    root: str | Path,
    state_path: str | Path = DEFAULT_MANAGED_FEATURES_PATH,
) -> list[str] | None:
    """Restore `/var/lib/cybexos/managed-features.json` from `<root>/etc/cybexos/managed-features.json`."""
    loaded = read_managed_features(Path(root) / MANAGED_FEATURES_REL)
    if loaded is None:
        return None
    return write_managed_features(loaded, state_path)


def cybexos_feature_meta_packages(
    profiles_doc: dict[str, Any] | None = None,
) -> set[str]:
    """Return Cybex-owned meta-packages declared across features and hardware profiles."""
    doc = profiles_doc if profiles_doc is not None else load_hardware_profiles()
    meta: set[str] = set(FEATURE_PACKAGES.values())
    for spec in (doc.get('profiles') or {}).values():
        if isinstance(spec, dict) and isinstance(spec.get('package'), str) and spec['package']:
            meta.add(spec['package'])
    for drv in (doc.get('drivers') or {}).values():
        if isinstance(drv, dict) and isinstance(drv.get('package'), str) and drv['package']:
            meta.add(drv['package'])
    return {
        pkg for pkg in meta
        if pkg.startswith(('cybexos-feature-', 'cybexos-hardware-')) or pkg == 'cybexos-assistant'
    }


def reconcile_feature_packages(
    target_cfg: dict[str, Any],
    *,
    current_cfg: dict[str, Any] | None = None,
    installed: set[str],
    managed: set[str] | None = None,
    selected_software: set[str] | None = None,
    profiles_doc: dict[str, Any] | None = None,
) -> tuple[list[str], list[str], list[str]]:
    """Compute `(to_add, to_remove, next_managed)` without removing unrelated user packages."""
    doc = profiles_doc if profiles_doc is not None else load_hardware_profiles()
    desired = desired_machine_packages(target_cfg, profiles_doc=doc)
    installed_set = set(installed)
    user_selected = set(selected_software or ())
    meta_pkgs = cybexos_feature_meta_packages(doc)

    to_add = sorted(pkg for pkg in desired if pkg not in installed_set)
    if managed is not None:
        prev_managed = set(managed)
    elif current_cfg is not None:
        prev_managed = (
            (desired_machine_packages(current_cfg, profiles_doc=doc) & installed_set)
            | (meta_pkgs & installed_set)
        )
    else:
        prev_managed = meta_pkgs & installed_set

    to_remove = sorted(
        pkg for pkg in (prev_managed - desired)
        if pkg in installed_set and pkg not in user_selected
    )
    next_managed = sorted((prev_managed & desired) | set(to_add) | (desired & meta_pkgs))
    return to_add, to_remove, next_managed


def render_nftables_conf(cfg: dict[str, Any]) -> str:
    """Render scoped `/etc/nftables.conf` matching `arch/system/nftables/cybexos.nft`.

    Replaces only `table inet cybexos` (never `flush ruleset` and never a global
    `forward` drop chain) so Docker, Podman and Tailscale keep their own tables
    and forwarding rules.
    """
    features = cfg['features']
    tcp_items: list[str] = [str(p) for p in sorted(set(cfg['sshPorts']))]
    udp_ports: list[int] = []
    udp_ranges: list[tuple[int, int]] = []

    if features.get('localNetworkServices'):
        tcp_items.append('53317')
        udp_ports.extend([53317, 5353])
        if features.get('steam'):
            tcp_items.extend(['27015', '27036-27037'])
            udp_ports.extend([27015])
            udp_ranges.extend([(10400, 10401), (27031, 27036)])

    tcp_list = ', '.join(dict.fromkeys(tcp_items))
    udp_items = [str(p) for p in sorted(set(udp_ports))] + [
        f'{a}-{b}' for a, b in sorted(set(udp_ranges))
    ]
    udp_list = ', '.join(udp_items)

    rules = [
        '#!/usr/bin/nft -f',
        MANAGED_HEADER.rstrip('\n'),
        'table inet cybexos',
        'delete table inet cybexos',
        '',
        'table inet cybexos {',
        '  set tcp_accepted {',
        '    type inet_service',
        '    flags interval',
    ]
    if tcp_list:
        rules.append(f'    elements = {{ {tcp_list} }}')
    rules.extend([
        '  }',
        '',
        '  set udp_accepted {',
        '    type inet_service',
        '    flags interval',
    ])
    if udp_list:
        rules.append(f'    elements = {{ {udp_list} }}')
    rules.extend([
        '  }',
        '',
        '  chain input {',
        '    type filter hook input priority filter; policy drop;',
        '',
        '    iif lo accept',
        '    ct state vmap { invalid : drop, established : accept, related : accept }',
        '',
        '    icmp type echo-request accept',
        '    icmpv6 type { echo-request, destination-unreachable, packet-too-big, time-exceeded,',
        '                  parameter-problem, nd-router-advert, nd-neighbor-solicit,',
        '                  nd-neighbor-advert, mld-listener-query } accept',
        '    ip6 daddr fe80::/64 udp dport 546 accept',
        '',
        '    ip saddr 0.0.0.0 ip daddr 255.255.255.255 udp sport 68 udp dport 67 accept',
        '    ip saddr 10.42.0.0/16 udp dport { 53, 67 } accept',
        '    ip saddr 10.42.0.0/16 tcp dport 53 accept',
        '',
        '    tcp dport @tcp_accepted accept',
        '    udp dport @udp_accepted accept',
        '',
        '    include "/etc/cybexos/firewall.d/*.nft"',
        '  }',
        '}',
        '',
    ])
    return '\n'.join(rules)


def render_pam_files(cfg: dict[str, Any]) -> dict[str, str]:
    """Render all Cybex OS managed `/etc/pam.d/*` service files aligned with `arch/system/pam/`."""
    pam_header = '#%PAM-1.0\n' + MANAGED_HEADER.rstrip('\n')
    u2f_rule = (
        '-auth      sufficient  pam_u2f.so cue userpresence=1 '
        'origin=pam://cybexos appid=pam://cybexos'
    )
    fprint_lines = (
        ['-auth      sufficient  pam_fprintd.so']
        if cfg['features'].get('fingerprint', True)
        else []
    )
    session_memory_rule = (
        'session    optional    pam_exec.so quiet type=open_session '
        '/usr/lib/cybexos/cybexos-session-memory'
    )
    # Arch's system-auth sets nullok; spell out its auth rules without nullok.
    no_nullok_auth = [
        'auth       required                    pam_faillock.so preauth',
        '-auth      [success=2 default=ignore]  pam_systemd_home.so',
        'auth       [success=1 default=bad]     pam_unix.so try_first_pass',
        'auth       [default=die]               pam_faillock.so authfail',
        'auth       optional                    pam_permit.so',
        'auth       required                    pam_env.so',
        'auth       required                    pam_faillock.so authsucc',
    ]

    if cfg['autoLogin'] and cfg['encrypted']:
        sddm_autologin_auth = [
            'auth       requisite   pam_exec.so quiet /usr/bin/cybexos-verify-encryption',
            'auth       required    pam_env.so',
            'auth       required    pam_faillock.so preauth',
            'auth       required    pam_shells.so',
            'auth       requisite   pam_nologin.so',
            'auth       optional    pam_systemd_loadkey.so',
            '-auth      optional    pam_gnome_keyring.so',
            'auth       requisite   pam_exec.so quiet /usr/bin/mkdir /run/cybexos-autologin-used',
            'auth       required    pam_permit.so',
        ]
    else:
        sddm_autologin_auth = [
            'auth       required    pam_env.so',
            'auth       required    pam_faillock.so preauth',
            'auth       required    pam_shells.so',
            'auth       requisite   pam_nologin.so',
            'auth       required    pam_deny.so',
        ]

    sddm_autologin = '\n'.join([
        pam_header,
        *sddm_autologin_auth,
        'account    include     system-local-login',
        'password   include     system-local-login',
        'session    optional    pam_keyinit.so force revoke',
        'session    include     system-local-login',
        '-session   optional    pam_gnome_keyring.so auto_start',
        session_memory_rule,
        '',
    ])

    auth_elevated = '\n'.join([
        pam_header,
        u2f_rule,
        *fprint_lines,
        *no_nullok_auth,
        'account    include     system-auth',
        'password   include     system-auth',
        'session    include     system-auth',
        '',
    ])

    return {
        'etc/pam.d/sddm': '\n'.join([
            pam_header,
            'auth       required    pam_shells.so',
            'auth       requisite   pam_nologin.so',
            *no_nullok_auth,
            '-auth      optional    pam_gnome_keyring.so',
            'account    include     system-login',
            'password   include     system-login',
            '-password  optional    pam_gnome_keyring.so use_authtok',
            'session    optional    pam_keyinit.so force revoke',
            'session    include     system-login',
            '-session   optional    pam_gnome_keyring.so auto_start',
            session_memory_rule,
            '',
        ]),
        'etc/pam.d/sddm-autologin': sddm_autologin,
        'etc/pam.d/passwd': '\n'.join([
            pam_header,
            'password   required    pam_unix.so try_first_pass shadow yescrypt',
            'password   required    pam_gnome_keyring.so use_authtok',
            '',
        ]),
        'etc/pam.d/sudo': auth_elevated,
        'etc/pam.d/polkit-1': auth_elevated,
        'etc/pam.d/login': '\n'.join([
            pam_header,
            'auth       required    pam_shells.so',
            'auth       requisite   pam_nologin.so',
            *no_nullok_auth,
            'account    include     system-local-login',
            'password   include     system-local-login',
            'session    include     system-local-login',
            '',
        ]),
        'etc/pam.d/cybexos-lock': '\n'.join([
            pam_header,
            u2f_rule,
            *no_nullok_auth,
            'account    include     system-auth',
            '',
        ]),
        'etc/pam.d/sshd': '\n'.join([
            pam_header,
            'auth       requisite   pam_nologin.so',
            *no_nullok_auth,
            'account    include     system-remote-login',
            'password   include     system-remote-login',
            'session    include     system-remote-login',
            '',
        ]),
    }


def render_sshd_configs(cfg: dict[str, Any]) -> dict[str, str]:
    """Render `/etc/ssh/sshd_config` (with Include) and Cybex OS drop-in."""
    ports_lines = [f'Port {port}' for port in cfg['sshPorts']]
    return {
        'etc/ssh/sshd_config': (
            MANAGED_HEADER
            + 'Include /etc/ssh/sshd_config.d/*.conf\n'
        ),
        'etc/ssh/sshd_config.d/50-cybexos.conf': '\n'.join([
            MANAGED_HEADER.rstrip('\n'),
            *ports_lines,
            'PermitRootLogin no',
            'PasswordAuthentication yes',
            'KbdInteractiveAuthentication no',
            'UsePAM yes',
            f'AllowUsers {cfg["primaryUser"]}',
            '',
        ]),
    }


def render_sysctl_conf() -> str:
    return '\n'.join([
        MANAGED_HEADER.rstrip('\n'),
        'kernel.kexec_load_disabled = 1',
        'kernel.kptr_restrict = 2',
        'kernel.dmesg_restrict = 1',
        'kernel.perf_event_paranoid = 3',
        'kernel.yama.ptrace_scope = 1',
        'vm.mmap_min_addr = 65536',
        'net.ipv4.icmp_echo_ignore_broadcasts = 1',
        'net.ipv4.conf.all.accept_redirects = 0',
        'net.ipv4.conf.default.accept_redirects = 0',
        'net.ipv6.conf.all.accept_redirects = 0',
        'net.ipv6.conf.default.accept_redirects = 0',
        'vm.swappiness = 180',
        'vm.page-cluster = 0',
        'vm.watermark_boost_factor = 0',
        'vm.watermark_scale_factor = 125',
        'vm.dirty_background_bytes = 67108864',
        'vm.dirty_bytes = 268435456',
        'net.core.default_qdisc = fq',
        'net.ipv4.tcp_congestion_control = bbr',
        '',
    ])


def render_avahi_conf(*, enable_publishing: bool) -> str:
    """Render `/etc/avahi/avahi-daemon.conf` (address records only, matching NixOS)."""
    return '\n'.join([
        MANAGED_HEADER.rstrip('\n'),
        '[server]',
        'use-ipv4=yes',
        'use-ipv6=yes',
        '',
        '[wide-area]',
        'enable-wide-area=no',
        '',
        '[publish]',
        f'disable-publishing={"no" if enable_publishing else "yes"}',
        'disable-user-service-publishing=yes',
        f'publish-addresses={"yes" if enable_publishing else "no"}',
        'publish-hinfo=no',
        'publish-workstation=no',
        'publish-domain=no',
        '',
    ])


def _spellcheck_language(locale: str) -> str:
    code = re.split(r'[_.@]', (locale or '').strip(), maxsplit=1)[0].lower()
    if code and code not in ('c', 'posix') and re.fullmatch(r'[a-z]{2,3}', code):
        return code
    return 'en'


def _reconcile_browser_policies(root_path: Path, cfg: dict[str, Any]) -> list[str]:
    """Write Chromium-family SpellcheckLanguage and Chromium managed policies."""
    written: list[str] = []
    lang = _spellcheck_language(cfg.get('locale', 'en_US.UTF-8'))
    locale_policy = json.dumps({'SpellcheckLanguage': [lang]}, indent=2) + '\n'
    # Separate file from cybexos.json so google-chrome/brave-origin vendor
    # packages and cybexos-system-apply never conflict on pacman ownership.
    for rel in (
        'etc/opt/chrome/policies/managed/cybexos-locale.json',
        'etc/brave/policies/managed/cybexos-locale.json',
    ):
        written.append(_write_managed(root_path, rel, locale_policy, 0o644))

    base_policy_path = root_path / 'usr/share/cybexos/browser/policies.json'
    chromium_policy: dict[str, Any] = {}
    if base_policy_path.is_file():
        loaded = parse(base_policy_path.read_bytes())
        if isinstance(loaded, dict):
            chromium_policy.update(loaded)
    chromium_policy['SpellcheckLanguage'] = [lang]
    written.append(_write_managed(
        root_path,
        'etc/chromium/policies/managed/cybexos.json',
        json.dumps(chromium_policy, indent=2, sort_keys=True) + '\n',
        0o644,
    ))
    return written


def _reconcile_onepassword_browsers(root_path: Path) -> list[str]:
    """Let 1Password link to Ardia, a browser it does not know by itself.

    1Password reads the browsers' names from this list as it starts, so Ardia
    is on it before anyone installs either. The list is also the owner's:
    other names in it stay. 1Password and Ardia want a real file only root
    can write, so a link in its place is left alone.
    """
    rel = 'etc/1password/custom_allowed_browsers'
    target = root_path / rel
    if target.is_symlink() or target.parent.is_symlink():
        return []
    listed = target.read_text(encoding='utf-8', errors='replace') if target.is_file() else ''
    if 'ardia' not in (line.strip() for line in listed.splitlines()):
        listed += ('\n' if listed and not listed.endswith('\n') else '') + 'ardia\n'
    return [_write_managed(root_path, rel, listed, 0o644)]


def _ensure_pacman_db_symlink(root: Path) -> None:
    """Ensure `/usr/lib/sysimage/pacman` exists and `/var/lib/pacman` symlinks to it."""
    sysimage_db = root / 'usr/lib/sysimage/pacman'
    sysimage_db.mkdir(parents=True, exist_ok=True)
    var_lib = root / 'var/lib'
    var_lib.mkdir(parents=True, exist_ok=True)
    link_path = var_lib / 'pacman'
    if link_path.is_symlink():
        if os.readlink(link_path) == PACMAN_SYMLINK_TARGET:
            return
        link_path.unlink()
    elif link_path.is_dir():
        # pacman's package tar, pacstrap, and chroot hooks that query pacman before
        # /etc/pacman.conf sets DBPath can leave empty dirs or an empty-DB marker
        # (local/ALPM_DB_VERSION) under /var/lib/pacman while the real DB lives in
        # /usr/lib/sysimage/pacman. Only fail closed when real DB data exists there.
        real_entries = [
            entry for entry in link_path.rglob('*')
            if (entry.is_file() or entry.is_symlink())
            and entry.relative_to(link_path).as_posix() != 'local/ALPM_DB_VERSION'
        ]
        if real_entries:
            sample = ', '.join(str(p.relative_to(link_path)) for p in sorted(real_entries)[:5])
            raise Failure(
                f'{link_path} is a non-empty directory ({sample}) instead of a symlink to '
                f'{PACMAN_DB_PATH}. Migrate or clear it before applying machine configuration.'
            )
        shutil.rmtree(link_path)
    elif link_path.exists():
        raise Failure(f'{link_path} exists as a non-directory file; cannot create pacman DB link.')
    link_path.symlink_to(PACMAN_SYMLINK_TARGET)


def ensure_dkms_symlink(root: Path) -> None:
    """Ensure `/usr/lib/sysimage/dkms` exists and `/var/lib/dkms` symlinks to it."""
    sysimage_dkms = root / 'usr/lib/sysimage/dkms'
    sysimage_dkms.mkdir(parents=True, exist_ok=True)
    var_lib = root / 'var/lib'
    var_lib.mkdir(parents=True, exist_ok=True)
    link_path = var_lib / 'dkms'
    if link_path.is_symlink():
        if os.readlink(link_path) == DKMS_SYMLINK_TARGET:
            return
        link_path.unlink()
    elif link_path.is_dir():
        for entry in list(link_path.iterdir()):
            dest = sysimage_dkms / entry.name
            if dest.exists() or dest.is_symlink():
                raise Failure(
                    f'{link_path} contains {entry.name} which conflicts with {DKMS_DB_PATH}. '
                    'Resolve the duplicate DKMS directory before applying machine configuration.'
                )
            shutil.move(str(entry), str(dest))
        link_path.rmdir()
    elif link_path.exists():
        raise Failure(f'{link_path} exists as a non-directory file; cannot create DKMS link.')
    link_path.symlink_to(DKMS_SYMLINK_TARGET)


def _ensure_resolv_conf_symlink(root: Path) -> str:
    """Point `/etc/resolv.conf` at systemd-resolved's stub resolver."""
    etc_dir = root / 'etc'
    etc_dir.mkdir(parents=True, exist_ok=True)
    link_path = etc_dir / 'resolv.conf'
    if link_path.is_symlink():
        if os.readlink(link_path) == RESOLV_SYMLINK_TARGET:
            return '/etc/resolv.conf'
        link_path.unlink()
    elif link_path.is_dir():
        raise Failure(f'{link_path} is a directory; cannot link /etc/resolv.conf.')
    elif link_path.exists():
        link_path.unlink()
    link_path.symlink_to(RESOLV_SYMLINK_TARGET)
    return '/etc/resolv.conf'


def _installed_cybexos_version(root: Path) -> str | None:
    """Derive Cybex OS version from installed `cybexos-system` package in `root`, if present."""
    installed = arch_software.read_local_db(root)
    pkg = installed.get('cybexos-system')
    if not isinstance(pkg, dict):
        return None
    raw_ver = str(pkg.get('version') or '').strip()
    if not raw_ver:
        return None
    if ':' in raw_ver:
        raw_ver = raw_ver.split(':', 1)[1]
    base_ver = raw_ver.rsplit('-', 1)[0] if '-' in raw_ver else raw_ver
    return base_ver or None


def _natural_version_key(name: str) -> list[tuple[int, int | str]]:
    return [
        (0, int(tok)) if tok.isdigit() else (1, tok)
        for tok in re.findall(r'\d+|[^\d]+', name)
    ]


def _detect_kernel_version(root: Path) -> str | None:
    modules_dir = root / 'usr/lib/modules'
    if not modules_dir.is_dir():
        return None
    kdirs = sorted(
        (
            d.name for d in modules_dir.iterdir()
            if d.is_dir() and not d.is_symlink() and re.match(r'^\d+\.\d+', d.name)
        ),
        key=_natural_version_key,
    )
    return kdirs[-1] if kdirs else None


def _parse_version_tuple(version_str: str) -> tuple[int, ...]:
    match = re.match(r'^(\d+(?:\.\d+)*)', version_str.strip())
    if not match:
        return ()
    return tuple(int(part) for part in match.group(1).split('.'))


def _kernel_is_below(kernel_version: str | None, upper_bound: str) -> bool:
    if not kernel_version:
        return True
    cur = _parse_version_tuple(kernel_version)
    bound = _parse_version_tuple(upper_bound)
    if not cur or not bound:
        return True
    length = max(len(cur), len(bound))
    cur_pad = cur + (0,) * (length - len(cur))
    bound_pad = bound + (0,) * (length - len(bound))
    return cur_pad < bound_pad


def _load_modprobe_template(root: Path, template_name: str) -> str:
    for directory in (
        root / 'usr/share/cybexos/hardware/modprobe.d',
        SYSTEM_MODPROBE_TEMPLATES_DIR,
        REPO_MODPROBE_TEMPLATES_DIR,
    ):
        candidate = directory / template_name
        if candidate.is_file():
            return candidate.read_text(encoding='utf-8')
    raise Failure(f'Missing hardware modprobe template: {template_name}')


def _reconcile_modprobe_dropins(
    root: Path,
    cfg: dict[str, Any],
    profiles_doc: dict[str, Any],
    profile_id: str | None,
    profile_spec: dict[str, Any] | None,
    kernel_version: str | None,
) -> list[str]:
    written: list[str] = []
    all_templates: set[str] = set()
    for spec in (profiles_doc.get('profiles') or {}).values():
        if isinstance(spec, dict):
            for entry in spec.get('modprobe') or []:
                if isinstance(entry, dict) and isinstance(entry.get('template'), str):
                    all_templates.add(entry['template'])

    active_templates: set[str] = set()
    if isinstance(profile_spec, dict):
        for entry in profile_spec.get('modprobe') or []:
            if not isinstance(entry, dict) or not isinstance(entry.get('template'), str):
                continue
            bound = entry.get('kernelBelow')
            if isinstance(bound, str) and not _kernel_is_below(kernel_version, bound):
                continue
            active_templates.add(entry['template'])

    for template in sorted(all_templates):
        rel = f'etc/modprobe.d/{template}'
        target = root / rel
        if template in active_templates:
            if target.is_symlink():
                target.unlink()
            content = _load_modprobe_template(root, template)
            written.append(_write_managed(root, rel, content, 0o644))
        elif target.is_symlink() or target.is_file():
            target.unlink()

    # HP ZBook Ultra G1a smartPc opt-out: empty /etc/modprobe.d mask overrides package drop-in.
    is_zbook = profile_id == 'hp-zbook-ultra-g1a' or cfg['hardware']['zbookUltraG1a']['enable']
    zbook_rel = f'etc/modprobe.d/{ZBOOK_MODPROBE_FILE}'
    zbook_path = _safe_path(root, zbook_rel)
    if is_zbook and cfg['hardware']['zbookUltraG1a']['smartPc']:
        written.append(_write_managed(root, zbook_rel, '', 0o644))
    elif zbook_path.is_file():
        zbook_path.unlink()

    return written


def _reconcile_framework_udev(root: Path, cfg: dict[str, Any], profile_id: str | None) -> list[str]:
    written: list[str] = []
    legacy = root / LEGACY_FRAMEWORK_UDEV_RULE
    if legacy.is_file() or legacy.is_symlink():
        legacy.unlink()

    base = root.resolve()
    udev_dir = base / 'etc/udev/rules.d'
    mask_link = udev_dir / Path(FRAMEWORK_UDEV_RULE).name
    opt_out = (
        profile_id == 'framework-13-amd-7040'
        and not cfg['hardware']['framework13Amd7040']['ethernetAutosuspend']
    )
    if opt_out:
        udev_dir.mkdir(parents=True, exist_ok=True)
        if mask_link.is_symlink():
            if os.readlink(mask_link) != '/dev/null':
                mask_link.unlink()
                mask_link.symlink_to('/dev/null')
        elif mask_link.exists():
            mask_link.unlink()
            mask_link.symlink_to('/dev/null')
        else:
            mask_link.symlink_to('/dev/null')
        written.append('/' + FRAMEWORK_UDEV_RULE)
    elif mask_link.is_symlink() and os.readlink(mask_link) == '/dev/null':
        mask_link.unlink()
    return written


def render_hardware_environment(
    cfg: dict[str, Any],
    profiles_doc: dict[str, Any],
    profile_spec: dict[str, Any] | None,
) -> str:
    """Render `/etc/environment.d/91-cybexos-hardware.conf` for XPS & NVIDIA settings."""
    env: dict[str, str] = {}
    if isinstance(profile_spec, dict):
        for key, val in (profile_spec.get('environment') or {}).items():
            if isinstance(key, str) and isinstance(val, str):
                env[key] = val

    hw = cfg['hardware']
    if hw['nvidia']:
        nvidia_spec = (profiles_doc.get('drivers') or {}).get('nvidia-open') or {}
        for key, val in (nvidia_spec.get('environment') or {'NVD_BACKEND': 'direct'}).items():
            env[str(key)] = str(val)
        if not hw['nvidiaPrime']['enable']:
            non_prime = nvidia_spec.get('environmentWithoutPrime') or {
                'LIBVA_DRIVER_NAME': 'nvidia',
                '__GLX_VENDOR_LIBRARY_NAME': 'nvidia',
            }
            for key, val in non_prime.items():
                env[str(key)] = str(val)

    if not env:
        return ''
    lines = [MANAGED_HEADER.rstrip('\n')]
    for key in sorted(env):
        lines.append(f'{key}={env[key]}')
    return '\n'.join(lines) + '\n'


def render_nsswitch_conf(existing: str | None, *, enable_mdns: bool) -> str:
    """Add or remove `mdns_minimal [NOTFOUND=return]` on the `hosts:` line of `nsswitch.conf`."""
    base_text = existing if existing is not None else DEFAULT_NSSWITCH_CONF
    out_lines: list[str] = []
    saw_hosts = False
    for line in base_text.splitlines():
        if re.match(r'^\s*hosts\s*:', line):
            saw_hosts = True
            prefix, _, rest = line.partition(':')
            tokens = rest.split()
            cleaned: list[str] = []
            idx = 0
            while idx < len(tokens):
                tok = tokens[idx]
                if tok in ('mdns_minimal', 'mdns4_minimal'):
                    idx += 1
                    if (idx < len(tokens)
                            and tokens[idx].startswith('[')
                            and tokens[idx].endswith(']')):
                        idx += 1
                    continue
                cleaned.append(tok)
                idx += 1
            if enable_mdns:
                insert_at = len(cleaned)
                for anchor in ('resolve', 'dns'):
                    if anchor in cleaned:
                        insert_at = cleaned.index(anchor)
                        break
                cleaned[insert_at:insert_at] = ['mdns_minimal', '[NOTFOUND=return]']
            out_lines.append(f'{prefix}: {" ".join(cleaned)}')
        else:
            out_lines.append(line)
    if not saw_hosts:
        hosts_line = (
            'hosts: mymachines mdns_minimal [NOTFOUND=return] resolve '
            '[!UNAVAIL=return] files myhostname dns'
            if enable_mdns
            else 'hosts: mymachines resolve [!UNAVAIL=return] files myhostname dns'
        )
        out_lines.append(hosts_line)
    return '\n'.join(out_lines) + '\n'


def _hardware_units(
    cfg: dict[str, Any],
    profiles_doc: dict[str, Any],
    profile_spec: dict[str, Any] | None,
) -> tuple[set[str], set[str]]:
    sys_units: set[str] = set()
    user_units: set[str] = set()
    hw = cfg['hardware']

    if isinstance(profile_spec, dict):
        sys_units.update(profile_spec.get('systemUnits') or [])
        user_units.update(profile_spec.get('userUnits') or [])
        for rule in _matching_panel_rules(profile_spec, hw['xps'].get('panel', '')):
            sys_units.update(rule.get('systemUnits') or [])
            user_units.update(rule.get('userUnits') or [])
        for opt_name, opt_spec in (profile_spec.get('options') or {}).items():
            if not isinstance(opt_spec, dict):
                continue
            if _profile_option_enabled(cfg, opt_name, bool(opt_spec.get('default', True))):
                sys_units.update(opt_spec.get('systemUnits') or [])
                user_units.update(opt_spec.get('userUnits') or [])

    if hw['nvidia']:
        nvidia_spec = (profiles_doc.get('drivers') or {}).get('nvidia-open') or {}
        sys_units.update(nvidia_spec.get('systemUnits') or [])
        if hw['nvidiaPrime']['enable']:
            prime = nvidia_spec.get('prime') or {}
            sys_units.update(prime.get('systemUnits') or [])

    return sys_units, user_units


def _reconcile_service_symlinks(
    root: Path,
    cfg: dict[str, Any],
    profiles_doc: dict[str, Any],
    profile_spec: dict[str, Any] | None,
) -> tuple[list[str], list[str]]:
    systemd_etc = root / 'etc/systemd/system'
    systemd_user_etc = root / 'etc/systemd/user'
    enabled: list[str] = []
    disabled: list[str] = []

    def _enable(base_dir: Path, subdir: str, link_name: str, target: str) -> None:
        parent = base_dir / subdir if subdir else base_dir
        parent.mkdir(parents=True, exist_ok=True)
        link = parent / link_name
        if link.is_symlink():
            if os.readlink(link) == target:
                enabled.append(link_name)
                return
            link.unlink()
        elif link.exists():
            raise Failure(f'Refusing to replace non-symlink systemd unit {link}.')
        link.symlink_to(target)
        enabled.append(link_name)

    def _disable(base_dir: Path, subdir: str, link_name: str, expected_target: str) -> None:
        parent = base_dir / subdir if subdir else base_dir
        link = parent / link_name
        if link.is_symlink() and os.readlink(link) == expected_target:
            link.unlink()
            disabled.append(link_name)

    # Display manager alias.
    _enable(systemd_etc, '', 'display-manager.service', '/usr/lib/systemd/system/sddm.service')
    for subdir, name, target in BASE_SERVICES:
        _enable(systemd_etc, subdir, name, target)

    # Background update timer follows updateCadence (manual disables it).
    u_subdir, u_name, u_target = UPDATE_AUTO_TIMER
    if cfg['updateCadence'] == 'manual':
        _disable(systemd_etc, u_subdir, u_name, u_target)
    else:
        _enable(systemd_etc, u_subdir, u_name, u_target)

    # Plymouth splash hand-off units are active only with encrypted autologin.
    autologin_active = bool(cfg['autoLogin'] and cfg['encrypted'])
    for subdir, name, target in AUTOLOGIN_SPLASH_UNITS:
        if autologin_active:
            _enable(systemd_etc, subdir, name, target)
        else:
            _disable(systemd_etc, subdir, name, target)

    features = cfg['features']
    for feature, (subdir, name, target) in FEATURE_SERVICES.items():
        if features.get(feature, False):
            _enable(systemd_etc, subdir, name, target)
        else:
            _disable(systemd_etc, subdir, name, target)

    active_sys_hw, active_user_hw = _hardware_units(cfg, profiles_doc, profile_spec)
    for unit_name, links in HARDWARE_SYSTEM_UNIT_TARGETS.items():
        for subdir, name, target in links:
            if unit_name in active_sys_hw:
                _enable(systemd_etc, subdir, name, target)
            else:
                _disable(systemd_etc, subdir, name, target)
    for unit_name, (subdir, name, target) in HARDWARE_USER_UNIT_TARGETS.items():
        if unit_name in active_user_hw:
            _enable(systemd_user_etc, subdir, name, target)
        else:
            _disable(systemd_user_etc, subdir, name, target)

    # Remove stale multi-user.target link for intel_lpmd.service from earlier releases.
    _disable(
        systemd_etc, 'multi-user.target.wants', 'intel_lpmd.service',
        '/usr/lib/systemd/system/intel_lpmd.service',
    )
    # Remove conflicting upstream user unit symlinks enabled by Arch's default
    # preset on earlier installations (cliphist, hyprsunset, evolution-alarm-notify).
    for unit_name in ('cliphist.service', 'hyprsunset.service', 'evolution-alarm-notify.service'):
        _disable(
            systemd_user_etc, 'graphical-session.target.wants', unit_name,
            f'/usr/lib/systemd/user/{unit_name}',
        )

    return sorted(set(enabled)), sorted(set(disabled))


def _cybexos_metadata_files(
    cfg: dict[str, Any],
    profiles_doc: dict[str, Any],
    profile_id: str | None,
    profile_spec: dict[str, Any] | None,
    *,
    release_version: str | None = None,
) -> dict[str, dict[str, Any]]:
    hw = cfg['hardware']
    xps = hw['xps']
    effective_xps_sku = (
        xps['sku']
        or (
            str((profile_spec.get('match') or {}).get('xpsSku') or '')
            if isinstance(profile_spec, dict) else ''
        )
    )
    xps_active = xps['enable'] or (profile_id or '').startswith('dell-xps-')
    xps14or16 = (
        (xps_active and effective_xps_sku.upper() in XPS_HAPTIC_SKUS)
        or profile_id in ('dell-xps-14-da14260', 'dell-xps-16-da16260')
    )
    health_units = [
        'multi-user.target',
        'NetworkManager.service',
        'display-manager.service',
        'cybexos-lid-guard.service',
    ]
    reported_units: list[str] = []
    if isinstance(profile_spec, dict):
        for unit in profile_spec.get('healthServices') or []:
            if unit not in health_units:
                health_units.append(unit)
        for opt_name, opt_spec in (profile_spec.get('options') or {}).items():
            if not isinstance(opt_spec, dict):
                continue
            if _profile_option_enabled(cfg, opt_name, bool(opt_spec.get('default', True))):
                for unit in opt_spec.get('reportedHealthServices') or []:
                    if unit not in reported_units:
                        reported_units.append(unit)
    if xps14or16 and 'xps-haptic-touchpad.service' not in reported_units:
        reported_units.append('xps-haptic-touchpad.service')
    if xps['enable'] and xps['camera']:
        for unit in ('xps-ipu7-abi.service', 'v4l2-relayd-ipu7.service'):
            if unit not in reported_units:
                reported_units.append(unit)
    reported_user_units = ['xps-speaker-tuning.service'] if xps14or16 else []

    return {
        'etc/cybexos/hardware-profile.json': {
            'schema': 1,
            'xps': effective_xps_sku if xps_active and effective_xps_sku else None,
            'zbookUltraG1a': (
                hw['zbookUltraG1a']['enable'] or profile_id == 'hp-zbook-ultra-g1a'
            ),
            'profile': profile_id,
        },
        'etc/cybexos/ssh-server.json': {
            'user': cfg['primaryUser'],
            'ports': cfg['sshPorts'],
            'available': True,
        },
        'etc/cybexos/passwordless-sudo.json': {
            'user': cfg['primaryUser'],
            'available': True,
            'passwordRequired': True,
            'visudo': '/usr/bin/visudo',
        },
        'etc/cybexos/health-services.json': {
            'schema': 1,
            'units': health_units,
            'userUnits': ['hypridle.service'],
            'reportedUnits': reported_units,
            'reportedUserUnits': reported_user_units,
        },
        'etc/cybexos/update.json': {
            'schema': 1,
            'channel': cfg['channel'],
            'cadence': cfg['updateCadence'],
        },
        'etc/cybexos/boot.json': {
            'schema': 1,
            'loader': 'grub',
            'efiDir': '/efi',
            'menu': '/efi/EFI/CybexOS/grub.cfg',
            'environment': '/efi/EFI/CybexOS/grubenv',
            'lock': '/var/lib/cybexos/boot.lock',
        },
        'etc/cybexos/release.json': {
            'schema': 1,
            'base': 'arch',
            'version': release_version or cfg['version'],
            'updaterApi': 1,
            'capabilities': paths.default_capabilities('arch'),
        },
    }


def apply_machine_config(
    root: str | Path,
    machine_json: dict[str, Any] | str | Path | None = None,
    *,
    profiles_path: str | Path | None = None,
    kernel_version: str | None = None,
    repo_url: str | None = None,
) -> dict[str, Any]:
    """Idempotently reconcile an Arch Linux target root from `/etc/cybexos/machine.json`."""
    root_path = Path(root)
    if not root_path.is_dir():
        raise Failure(f'Target root does not exist: {root_path}')

    profiles_doc = load_hardware_profiles(root=root_path, profiles_path=profiles_path)

    if machine_json is None:
        raw = read(root_path / 'etc/cybexos/machine.json')
        if raw is None:
            raise Failure(
                f'Missing machine declaration at {root_path / "etc/cybexos/machine.json"}'
            )
    elif isinstance(machine_json, (str, Path)):
        raw = parse(Path(machine_json).read_bytes())
    else:
        raw = machine_json

    cfg = validate_machine_config(raw, profiles_doc=profiles_doc)
    if repo_url is not None:
        if (not isinstance(repo_url, str) or not repo_url.startswith('https://')
                or any(c in repo_url for c in ('\n', '\r', ' ', '\t'))):
            raise Failure('Explicit cybexos repo_url must be a valid HTTPS URL.')
        cfg['cybexosRepoUrl'] = repo_url
    profile_id, profile_spec = resolve_hardware_profile(cfg, profiles_doc)
    effective_kernel = kernel_version or _detect_kernel_version(root_path)
    release_version = _installed_cybexos_version(root_path) or cfg['version']
    written: list[str] = []

    with _public_umask(0o022):
        return _apply_machine_config_inner(
            root_path, cfg, profiles_doc, profile_id, profile_spec,
            effective_kernel, release_version, written,
        )


def _ensure_localtime_symlink(root_path: Path, timezone: str) -> str:
    """Point `<root>/etc/localtime` at the validated zoneinfo file for `timezone`."""
    tz = timezone.strip()
    if (not tz or tz.startswith('/') or '..' in tz.split('/')
            or not re.fullmatch(r'[A-Za-z0-9._+/:-]+', tz)):
        raise Failure(f'Invalid timezone "{timezone}".')
    zoneinfo_root = root_path / 'usr/share/zoneinfo'
    if zoneinfo_root.is_dir() and not (zoneinfo_root / tz).is_file():
        raise Failure(f'Unknown timezone "{tz}" in target root.')
    etc_dir = _safe_path(root_path, 'etc')
    etc_dir.mkdir(parents=True, exist_ok=True)
    dest = etc_dir / 'localtime'
    target = f'../usr/share/zoneinfo/{tz}'
    if dest.is_symlink():
        if os.readlink(dest) != target:
            dest.unlink()
            os.symlink(target, dest)
    elif dest.is_dir():
        raise Failure(f'{dest} is a directory; cannot link /etc/localtime.')
    else:
        if dest.exists():
            dest.unlink()
        os.symlink(target, dest)
    return '/etc/localtime'


def _ensure_locale_gen(root_path: Path, locale: str) -> str:
    """Uncomment/enable `locale` (and `en_US.UTF-8` fallback) in `<root>/etc/locale.gen`."""
    target = _safe_path(root_path, 'etc/locale.gen')
    cleaned = locale.strip()
    normalized = re.sub(r'\.utf-?8(?=@|$)', '.UTF-8', cleaned, flags=re.IGNORECASE)
    locales_to_enable: list[str] = []
    if normalized and normalized.upper() not in ('C', 'POSIX', 'C.UTF-8', 'C.UTF8'):
        locales_to_enable.append(normalized)
    if 'en_US.UTF-8' not in locales_to_enable:
        locales_to_enable.append('en_US.UTF-8')

    lines = (
        target.read_text(encoding='utf-8', errors='replace').splitlines()
        if target.is_file() else []
    )
    changed = False
    for loc in locales_to_enable:
        entry = f'{loc} UTF-8'
        found = False
        out: list[str] = []
        for line in lines:
            stripped = line.strip()
            if stripped == entry:
                found = True
                out.append(line)
                continue
            uncommented = stripped.lstrip('#').strip()
            if uncommented == entry and not found:
                found = True
                changed = True
                out.append(entry)
                continue
            out.append(line)
        if not found:
            out.append(entry)
            changed = True
        lines = out

    if changed or not target.is_file():
        atomic(target, ('\n'.join(lines) + '\n').encode('utf-8'), 0o644)
    return '/etc/locale.gen'


def _apply_machine_config_inner(
    root_path: Path,
    cfg: dict[str, Any],
    profiles_doc: dict[str, Any],
    profile_id: str | None,
    profile_spec: dict[str, Any] | None,
    effective_kernel: str | None,
    release_version: str,
    written: list[str],
) -> dict[str, Any]:
    # Pacman config + DBPath & DKMS root-subvolume symlinks.
    written.append(_write_managed(root_path, 'etc/pacman.conf', render_pacman_conf(cfg), 0o644))
    _ensure_pacman_db_symlink(root_path)
    ensure_dkms_symlink(root_path)

    # DNS stub resolver symlink for systemd-resolved.
    written.append(_ensure_resolv_conf_symlink(root_path))

    # mkinitcpio config & preset (no fallback image).
    written.append(_write_managed(
        root_path,
        'etc/mkinitcpio.conf',
        render_mkinitcpio_conf(cfg, profiles_doc=profiles_doc),
        0o644,
    ))
    written.append(_write_managed(
        root_path, 'etc/mkinitcpio.d/linux.preset', render_mkinitcpio_preset(), 0o644,
    ))

    # Hostname / timezone / locale / vconsole baseline.
    written.append(_write_managed(root_path, 'etc/hostname', cfg['hostname'] + '\n', 0o644))
    written.append(_ensure_localtime_symlink(root_path, cfg['timezone']))
    written.append(_write_managed(root_path, 'etc/locale.conf', f'LANG={cfg["locale"]}\n', 0o644))
    written.append(_ensure_locale_gen(root_path, cfg['locale']))
    written.append(
        _write_managed(root_path, 'etc/vconsole.conf', f'KEYMAP={cfg["keyboard"]}\n', 0o644),
    )

    # PAM services.
    for rel, content in render_pam_files(cfg).items():
        written.append(_write_managed(root_path, rel, content, 0o644))

    # SDDM config, KeyringMode=shared drop-in, and autologin splash-quit SocketUser drop-in.
    weston_path = _safe_path(root_path, 'etc/cybexos/weston.ini')
    weston_ini = render_weston_ini(root_path, cfg)
    if weston_ini is not None:
        written.append(_write_managed(root_path, 'etc/cybexos/weston.ini', weston_ini, 0o644))
    elif weston_path.is_file():
        weston_path.unlink()
    sddm_lines = [
        MANAGED_HEADER.rstrip('\n'),
        '[General]',
        'DisplayServer=wayland',
        '',
        '[Wayland]',
        'CompositorCommand=weston --shell=kiosk' + (' -c /etc/cybexos/weston.ini' if weston_ini is not None else ''),
        '',
        '[Theme]',
        'Current=cybexos',
        'CursorTheme=Adwaita',
        'CursorSize=24',
        '',
    ]
    if cfg['autoLogin'] and cfg['encrypted']:
        sddm_lines.extend([
            '[Autologin]',
            f'User={cfg["primaryUser"]}',
            'Session=cybexos',
            'Relogin=false',
            '',
        ])
    written.append(
        _write_managed(root_path, 'etc/sddm.conf.d/cybexos.conf', '\n'.join(sddm_lines), 0o644),
    )
    keyring_dropin = _safe_path(
        root_path, 'etc/systemd/system/display-manager.service.d/cybexos-keyring.conf',
    )
    splash_dropin = _safe_path(
        root_path, 'etc/systemd/system/cybexos-splash-quit.socket.d/cybexos-user.conf',
    )
    splash_handoff = _safe_path(root_path, 'etc/cybexos/splash-handoff')
    if cfg['autoLogin'] and cfg['encrypted']:
        written.append(_write_managed(
            root_path,
            'etc/systemd/system/display-manager.service.d/cybexos-keyring.conf',
            MANAGED_HEADER + '[Service]\nKeyringMode=shared\n',
            0o644,
        ))
        written.append(_write_managed(
            root_path,
            'etc/systemd/system/cybexos-splash-quit.socket.d/cybexos-user.conf',
            MANAGED_HEADER + f'[Socket]\nSocketUser={cfg["primaryUser"]}\n',
            0o644,
        ))
        written.append(_write_managed(
            root_path,
            'etc/cybexos/splash-handoff',
            'enabled\n',
            0o644,
        ))
    else:
        if keyring_dropin.is_file():
            keyring_dropin.unlink()
        if splash_dropin.is_file():
            splash_dropin.unlink()
        if splash_handoff.is_file():
            splash_handoff.unlink()

    # Background update cadence timer drop-in.
    cadence_dropin = _safe_path(
        root_path, 'etc/systemd/system/cybexos-update-auto.timer.d/cybexos-cadence.conf',
    )
    if cfg['updateCadence'] == 'manual':
        if cadence_dropin.is_file():
            cadence_dropin.unlink()
    else:
        written.append(_write_managed(
            root_path,
            'etc/systemd/system/cybexos-update-auto.timer.d/cybexos-cadence.conf',
            MANAGED_HEADER + f'[Timer]\nOnCalendar=\nOnCalendar={cfg["updateCadence"]}\n',
            0o644,
        ))

    # Feature marker files consumed by cybexos-personal-init, flathub.py and cybexos-runtime.
    for feature_key, marker_rel, default_enabled in (
        ('proprietary', 'etc/cybexos/proprietary-enabled', False),
        ('developer', 'etc/cybexos/developer-enabled', False),
        ('flathub', 'etc/cybexos/flathub-enabled', True),
        ('fingerprint', 'etc/cybexos/fingerprint-enabled', True),
    ):
        marker_path = _safe_path(root_path, marker_rel)
        if cfg['features'].get(feature_key, default_enabled):
            written.append(_write_managed(root_path, marker_rel, 'enabled\n', 0o644))
        elif marker_path.is_file():
            marker_path.unlink()

    # SSH config + ConditionPathExists drop-in.
    for rel, content in render_sshd_configs(cfg).items():
        written.append(_write_managed(root_path, rel, content, 0o644))
    written.append(_write_managed(
        root_path,
        'etc/systemd/system/sshd.service.d/cybexos.conf',
        MANAGED_HEADER + '[Unit]\nConditionPathExists=/var/lib/cybexos/ssh-server/enabled\n',
        0o644,
    ))

    # Sudoers drop-in including passwordless-sudo runtime directory.
    written.append(_write_managed(
        root_path,
        'etc/sudoers.d/50-cybexos',
        (
            MANAGED_HEADER
            + '%wheel ALL=(ALL:ALL) ALL\n'
            + '@includedir /var/lib/cybexos/passwordless-sudo\n'
        ),
        0o440,
    ))

    # Firewall (nftables, scoped table preserving container/VPN forwarding) and sysctl hardening.
    (root_path / 'etc/cybexos/firewall.d').mkdir(parents=True, exist_ok=True)
    written.append(_write_managed(root_path, 'etc/nftables.conf', render_nftables_conf(cfg), 0o600))
    written.append(_write_managed(root_path, 'etc/sysctl.d/90-cybexos.conf', render_sysctl_conf()))

    # mDNS resolution in /etc/nsswitch.conf and address-only Avahi publishing.
    nsswitch_path = _safe_path(root_path, 'etc/nsswitch.conf')
    enable_mdns = bool(cfg['features'].get('localNetworkServices', False))
    if enable_mdns or nsswitch_path.is_file():
        existing_nss = (
            nsswitch_path.read_text(encoding='utf-8', errors='replace')
            if nsswitch_path.is_file() else None
        )
        written.append(_write_managed(
            root_path,
            'etc/nsswitch.conf',
            render_nsswitch_conf(existing_nss, enable_mdns=enable_mdns),
            0o644,
        ))
    written.append(_write_managed(
        root_path,
        'etc/avahi/avahi-daemon.conf',
        render_avahi_conf(enable_publishing=enable_mdns),
        0o644,
    ))
    written.extend(_reconcile_browser_policies(root_path, cfg))
    written.extend(_reconcile_onepassword_browsers(root_path))

    # Hardware profile modprobe drop-ins & ZBook smartPc opt-out.
    written.extend(_reconcile_modprobe_dropins(
        root_path, cfg, profiles_doc, profile_id, profile_spec, effective_kernel,
    ))

    # XPS haptic touchpad intensity config.
    is_xps = cfg['hardware']['xps']['enable'] or (profile_id or '').startswith('dell-xps-')
    haptic_path = _safe_path(root_path, 'etc/cybexos/xps-haptic.conf')
    if is_xps:
        intensity = XPS_HAPTIC_INTENSITIES[cfg['hardware']['xps']['hapticIntensity']]
        written.append(_write_managed(
            root_path, 'etc/cybexos/xps-haptic.conf', f'INTENSITY={intensity}\n', 0o644,
        ))
    elif haptic_path.is_file():
        haptic_path.unlink()

    # Framework 13 AMD 7040 Ethernet autosuspend udev opt-out mask.
    written.extend(_reconcile_framework_udev(root_path, cfg, profile_id))

    # Hardware environment drop-in (XPS session marker + NVIDIA / non-PRIME video env vars).
    hw_env = render_hardware_environment(cfg, profiles_doc, profile_spec)
    hw_env_path = _safe_path(root_path, HARDWARE_ENV_FILE)
    if hw_env:
        written.append(_write_managed(root_path, HARDWARE_ENV_FILE, hw_env, 0o644))
    elif hw_env_path.is_file():
        hw_env_path.unlink()

    # Cybex OS declarative metadata JSON files.
    metadata_files = _cybexos_metadata_files(
        cfg, profiles_doc, profile_id, profile_spec, release_version=release_version,
    )
    for rel, data in metadata_files.items():
        written.append(_write_json(root_path, rel, data, 0o644))

    # Systemd service enablement symlinks (base + features + hardware system & user units).
    enabled, disabled = _reconcile_service_symlinks(root_path, cfg, profiles_doc, profile_spec)

    config_digest = hashlib.sha256(
        json.dumps(cfg, sort_keys=True, separators=(',', ':')).encode('utf-8'),
    ).hexdigest()
    return {
        'written': sorted(set(written)),
        'enabledServices': enabled,
        'disabledServices': disabled,
        'kernelParams': kernel_params(cfg, profiles_doc=profiles_doc),
        'configDigest': config_digest,
    }


reconcile_root = apply_machine_config
