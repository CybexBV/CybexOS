"""Transactional Arch Linux staging, verification, apply, confirm, rollback and recovery."""
from __future__ import annotations

import contextlib
import copy
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import struct
import subprocess
import tempfile
import time
from typing import Any
import uuid

from ... import channel as channels
from ... import desktop_check as shared_desktop_check
from ... import firmware, review, trust
from ...common import CommandFailure, Failure, Runner, atomic, locked, parse, read, syncdir
from ...progress import log_line
from . import boot as arch_boot
from . import btrfs, etc_merge, machine
from . import software as arch_software

DEFAULT_STATE = Path('/var/lib/cybexos')
DEFAULT_ROOTS_DIR = btrfs.DEFAULT_ROOTS_DIR
DEFAULT_LIVE_ROOT = Path('/')
DEFAULT_EFI_DIR = Path('/efi')
DEFAULT_ARCH_CHANNELS_BASE = f'{trust.ARCH_BASE}/channels'
DEFAULT_MANIFEST_URL = f'{DEFAULT_ARCH_CHANNELS_BASE}/stable.json'
DEFAULT_MIRRORLIST = Path('/etc/pacman.d/mirrorlist')
DEFAULT_PACMAN_CACHE = Path('/var/cache/pacman/pkg')
DEFAULT_RELEASE = Path('/etc/cybexos/release.json')
DEFAULT_POLICY = Path('/etc/cybexos/update.json')
DKMS_CHECK_PATHS = (
    '/usr/lib/cybexos/cybexos-dkms-check',
    '/usr/bin/cybexos-dkms-check',
)
VENDOR_INSTALL_PATHS = (
    '/usr/lib/cybexos/cybexos-vendor-install',
    '/usr/bin/cybexos-vendor-install',
)
QMLC_COMPILE_PATHS = (
    '/usr/lib/cybexos/cybexos-compile-qmlc',
    '/usr/lib/cybexos/compile-qml-cache',
)
TITLEBAR_PLUGIN_PATHS = (
    'usr/lib/cybexos/titlebars.so',
    'usr/lib/cybexos/hyprland-titlebars.so',
    'etc/cybexos/titlebars.so',
)
STAGING_PACMAN_CONF = '/tmp/cybexos-pacman.conf'
STAGING_MIRRORLIST = '/tmp/cybexos-mirrorlist'

SCOPES = ('upstream', 'cybexos', 'both', 'apps', 'local', 'firmware')
BUSY = ('discovering', 'building', 'validating', 'activating', 'recovering', 'firmware')
KEYRING_PACKAGES = ('archlinux-keyring', 'cybexos-keyring')
STOCK_KERNEL_PKG = 'linux'
STOCK_KERNEL_VER_RE = re.compile(
    r'^(?:[0-9]+:)?([0-9]+\.[0-9]+(?:\.[0-9]+)?)\.arch([0-9]+)-([0-9]+(?:\.[0-9]+)*)$'
)
FORBIDDEN_CUSTOM_KERNELS = frozenset({
    'linux-zen', 'linux-hardened', 'linux-lts', 'linux-cachyos', 'linux-xanmod', 'linux-tkg',
})
CONFLICT_RESOLUTIONS = frozenset({'keep-mine', 'take-new'})
TITLEBAR_BUILD_ID_RE = re.compile(rb'CYBEXOS_HYPRLAND_BUILD_ID=([0-9a-fA-F]{16,128})')
TX_ID_RE = re.compile(r'^[0-9a-f]{32}$')
TOKEN_RE = re.compile(r'^[0-9a-f]{64}$')
MANIFEST_LIMIT = 4 * 1024 * 1024

# Explicit provider defaults so pacman -Su --noconfirm never picks an unintended provider.
DEFAULT_PROVIDER_PINS: tuple[str, ...] = (
    'pipewire-jack',
    'wireplumber',
    'noto-fonts',
)
PROVIDER_PIN_CAPABILITIES: dict[str, tuple[str, ...]] = {
    'pipewire-jack': ('jack',),
    'wireplumber': ('pipewire-session-manager',),
    'noto-fonts': ('ttf-font',),
}

BOOT_ETC_PATHS = frozenset({
    '/etc/mkinitcpio.conf',
    '/etc/vconsole.conf',
    '/etc/locale.conf',
    '/etc/crypttab',
    '/etc/crypttab.initramfs',
    '/etc/fstab',
    '/etc/cybexos/machine.json',
})
BOOT_ETC_PREFIXES = (
    '/etc/mkinitcpio.conf.d/',
    '/etc/mkinitcpio.d/',
    '/etc/modprobe.d/',
    '/etc/udev/rules.d/',
    '/etc/plymouth/',
)
DESKTOP_ETC_PATHS = frozenset({
    '/etc/cybexos/machine.json',
    '/etc/locale.conf',
    '/etc/environment',
})
DESKTOP_ETC_PREFIXES = (
    '/etc/cybexos/hypr',
    '/etc/cybexos/quickshell',
    '/etc/cybexos/desktop',
    '/etc/cybexos/shell',
    '/etc/xdg/hypr/',
    '/etc/sddm.conf',
    '/etc/environment.d/',
    '/etc/pam.d/',
)


class ManifestHold(Failure):
    """Signed Arch manifest declared an active canary hold."""

    def __init__(self, reason: str, snapshot: str = '') -> None:
        self.reason = reason
        self.snapshot = snapshot
        super().__init__(
            f'Arch updates are paused by the signed canary manifest ({reason}). '
            'Your running system was not changed; updates resume once the hold clears.'
        )


class RebuildHold(Failure):
    """Upstream Hyprland moved ahead of the `[cybexos]` titlebars plugin rebuild."""

    def __init__(self, hyprland_build_id: str, plugin_build_id: str) -> None:
        self.hyprland_build_id = hyprland_build_id
        self.plugin_build_id = plugin_build_id
        super().__init__(
            'Upstream Hyprland updated ahead of the Cybex OS titlebars plugin rebuild. '
            'No update was applied; Cybex OS will stage again once the matching plugin ships.'
        )


# ---- Pure verification helpers ----------------------------------------------

@contextlib.contextmanager
def _public_umask(mask: int = 0o022):
    """Temporarily apply a public umask (0022) when mutating candidate root trees."""
    previous = os.umask(mask)
    try:
        yield
    finally:
        os.umask(previous)


def _resolve_inside_root(root: Path, rel: str, *, max_depth: int = 8) -> Path | None:
    """Resolve `rel` strictly inside `root` without following symlinks onto the live host."""
    base = root.resolve()
    current = base
    pending = list(Path(rel.lstrip('/')).parts)
    depth = 0
    while pending:
        part = pending.pop(0)
        if part in ('', '.'):
            continue
        if part == '..':
            if current != base:
                current = current.parent
            continue
        nxt = current / part
        if nxt.is_symlink():
            depth += 1
            if depth > max_depth:
                return None
            target = os.readlink(nxt)
            if target.startswith('/'):
                current = base
                pending = list(Path(target.lstrip('/')).parts) + pending
            else:
                pending = list(Path(target).parts) + pending
            continue
        current = nxt
    try:
        resolved = current.resolve()
    except OSError:
        return None
    if not resolved.is_relative_to(base):
        return None
    return resolved


def read_elf_build_id(path: str | Path) -> str | None:
    """Extract lowercase hex GNU Build-ID (`NT_GNU_BUILD_ID`) from a 64-bit ELF binary."""
    binary = Path(path)
    if not binary.is_file():
        return None
    data = binary.read_bytes()
    if len(data) < 64 or data[:4] != b'\x7fELF':
        return None
    elf_class, endian = data[4], data[5]
    if elf_class != 2 or endian not in (1, 2):
        return None
    bo = '<' if endian == 1 else '>'

    def _scan_note_blob(blob: bytes) -> str | None:
        offset = 0
        limit = len(blob)
        while offset + 12 <= limit:
            namesz, descsz, ntype = struct.unpack_from(bo + 'III', blob, offset)
            offset += 12
            name_end = offset + namesz
            desc_start = (name_end + 3) & ~3
            desc_end = desc_start + descsz
            if desc_end > limit:
                break
            name = blob[offset:name_end].rstrip(b'\x00')
            if name == b'GNU' and ntype == 3 and descsz > 0:
                return blob[desc_start:desc_end].hex()
            offset = (desc_end + 3) & ~3
        return None

    # Check PT_NOTE program headers first.
    e_phoff = struct.unpack_from(bo + 'Q', data, 32)[0]
    e_phentsize, e_phnum = struct.unpack_from(bo + 'HH', data, 54)
    if e_phoff and e_phentsize >= 56:
        for i in range(e_phnum):
            ph = e_phoff + i * e_phentsize
            if ph + 56 > len(data):
                break
            p_type = struct.unpack_from(bo + 'I', data, ph)[0]
            if p_type == 4:  # PT_NOTE
                p_offset, _, _, p_filesz = struct.unpack_from(bo + 'QQQQ', data, ph + 8)
                found = _scan_note_blob(data[p_offset:p_offset + p_filesz])
                if found:
                    return found

    # Fallback: check SHT_NOTE section headers.
    e_shoff = struct.unpack_from(bo + 'Q', data, 40)[0]
    e_shentsize, e_shnum = struct.unpack_from(bo + 'HH', data, 58)
    if e_shoff and e_shentsize >= 64:
        for i in range(e_shnum):
            sh = e_shoff + i * e_shentsize
            if sh + 64 > len(data):
                break
            sh_type = struct.unpack_from(bo + 'I', data, sh + 4)[0]
            if sh_type == 7:  # SHT_NOTE
                sh_offset, sh_size = struct.unpack_from(bo + 'QQ', data, sh + 24)
                found = _scan_note_blob(data[sh_offset:sh_offset + sh_size])
                if found:
                    return found
    return None


def read_titlebars_hyprland_build_id(root: str | Path) -> str | None:
    """Read the expected Hyprland ELF Build-ID recorded by the Cybex OS titlebars plugin.

    Requires an actual titlebars `.so` binary to exist inside `root`; symlinks
    are resolved strictly inside `root` (never escaping to the live host), and
    a bare sidecar without the compiled plugin is never trusted.
    """
    root_path = Path(root)
    plugins: list[Path] = []
    seen: set[Path] = set()
    for rel in TITLEBAR_PLUGIN_PATHS:
        resolved = _resolve_inside_root(root_path, rel)
        if resolved is not None and resolved.is_file() and resolved not in seen:
            seen.add(resolved)
            plugins.append(resolved)
    if not plugins:
        return None

    for plugin in plugins:
        match = TITLEBAR_BUILD_ID_RE.search(plugin.read_bytes())
        if match:
            return match.group(1).decode('ascii').lower()

    sidecar_rels = (
        'usr/lib/cybexos/titlebars.build-id',
        'usr/share/cybexos/titlebars-build-id',
        'etc/cybexos/titlebars-build-id',
    )
    for rel in sidecar_rels:
        sidecar = _resolve_inside_root(root_path, rel)
        if sidecar is not None and sidecar.is_file():
            text = sidecar.read_text(encoding='utf-8', errors='replace').strip()
            text = text.removeprefix('CYBEXOS_HYPRLAND_BUILD_ID=').strip().lower()
            if re.fullmatch(r'[0-9a-f]{16,128}', text):
                return text
    return None


def _sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def _normalize_locale(value: str) -> str:
    base, at, modifier = value.strip().partition('@')
    language, dot, codeset = base.partition('.')
    if dot:
        normalized_codeset = re.sub(r'[^0-9a-z]', '', codeset.lower())
        base = f'{language}.{normalized_codeset}'
    return f'{base}{at}{modifier}'.lower()


def _package_affecting_hardware(
    cfg: dict[str, Any],
    *,
    profiles_doc: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Extract DKMS- and package-affecting hardware/feature fields from validated `machine.json`."""
    doc = profiles_doc if profiles_doc is not None else machine.load_hardware_profiles()
    validated = machine.validate_machine_config(cfg, profiles_doc=doc)
    hw = validated['hardware']
    profile_id, _ = machine.resolve_hardware_profile(validated, doc)
    return {
        'nvidia': bool(hw['nvidia']),
        'nvidiaOpen': bool(hw['nvidiaOpen']),
        'nvidiaPrime': bool(hw['nvidiaPrime']['enable']),
        'profile': profile_id,
        'gpuVendors': hw['gpuVendors'],
        'xpsCamera': bool(hw['xps']['camera']),
        'proprietary': bool(validated['features']['proprietary']),
    }


def _validate_pending_record(
    record: Any,
    *,
    expected_phases: tuple[str, ...] = ('boot', 'rollback'),
) -> dict[str, Any]:
    """Strictly validate `pending.json` IDs and phase before mutating GRUB or unlinking state."""
    if not isinstance(record, dict):
        raise Failure('Malformed pending.json: expected a JSON object.')
    tx_id = record.get('id')
    if not isinstance(tx_id, str) or not TX_ID_RE.fullmatch(tx_id):
        raise Failure(f'Malformed pending.json: invalid id (Invalid deployment identifier: {tx_id!r}).')
    phase = record.get('phase')
    if phase not in expected_phases:
        raise Failure(f'Malformed pending.json: invalid phase ({phase!r}).')
    snap_id = record.get('snapshotId')
    if not isinstance(snap_id, str) or not btrfs.ROOT_ID_RE.fullmatch(snap_id):
        raise Failure(
            f'Malformed pending.json: invalid snapshotId (Invalid root snapshot identifier: {snap_id!r}).'
        )
    prev_id = record.get('previousSnapshotId')
    if phase == 'boot':
        if not isinstance(prev_id, str) or not btrfs.ROOT_ID_RE.fullmatch(prev_id):
            raise Failure(
                f'Malformed pending.json: invalid previousSnapshotId '
                f'(Invalid root snapshot identifier: {prev_id!r}).'
            )
    elif phase == 'rollback':
        target_id = record.get('targetSnapshotId') or prev_id
        if not isinstance(target_id, str) or not btrfs.ROOT_ID_RE.fullmatch(target_id):
            raise Failure(
                f'Malformed pending.json: invalid targetSnapshotId '
                f'(Invalid root snapshot identifier: {target_id!r}).'
            )
        if prev_id is not None and (
            not isinstance(prev_id, str) or not btrfs.ROOT_ID_RE.fullmatch(prev_id)
        ):
            raise Failure(
                f'Malformed pending.json: invalid previousSnapshotId '
                f'(Invalid root snapshot identifier: {prev_id!r}).'
            )
    return record


def _journal_matches_pending(journal_doc: Any, pending: dict[str, Any]) -> bool:
    """Return True only when `arch-boot-journal.json` belongs to the validated `pending.json`."""
    if not isinstance(journal_doc, dict):
        return False
    j_phase = journal_doc.get('phase')
    p_phase = pending.get('phase')
    snap_id = pending.get('snapshotId')
    prev_id = pending.get('previousSnapshotId')
    target_id = pending.get('targetSnapshotId') or prev_id
    if p_phase == 'boot':
        if j_phase in ('arming', 'armed'):
            if journal_doc.get('candidate') != snap_id or journal_doc.get('previous') != prev_id:
                return False
            pending_boot = pending.get('bootId')
            if isinstance(pending_boot, str) and pending_boot:
                return journal_doc.get('bootId') == pending_boot
            return True
        if j_phase == 'committing':
            return journal_doc.get('candidate') == snap_id
        if j_phase == 'restoring':
            return journal_doc.get('previous') == prev_id
        return False
    if p_phase == 'rollback':
        if j_phase == 'restoring':
            return journal_doc.get('previous') == target_id
        if j_phase in ('arming', 'armed'):
            return (
                journal_doc.get('candidate') == snap_id
                and journal_doc.get('previous') == target_id
            )
        return False
    return False


def _expected_stock_kernel_releases(pkg_version: str) -> set[str]:
    """Map an Arch stock `linux` pacman version to its valid `/usr/lib/modules/<kver>` name(s)."""
    match = STOCK_KERNEL_VER_RE.fullmatch(pkg_version.strip())
    if not match:
        return set()
    base_ver, arch_num, pkgrel = match.groups()
    expected = {f'{base_ver}-arch{arch_num}-{pkgrel}'}
    if base_ver.count('.') == 1:
        expected.add(f'{base_ver}.0-arch{arch_num}-{pkgrel}')
    return expected


def _linux_owned_module_releases(root_path: Path, linux_version: str) -> set[str]:
    """Return `<kver>` names listed in pacman's `linux-<ver>/files` metadata, if present."""
    files_path = root_path / arch_software.PACMAN_LOCAL_REL / f'{STOCK_KERNEL_PKG}-{linux_version}' / 'files'
    if not files_path.is_file() or files_path.is_symlink():
        return set()
    sections = arch_software.parse_pacman_desc(files_path.read_text(encoding='utf-8', errors='replace'))
    found: set[str] = set()
    for entry in sections.get('FILES') or []:
        parts = Path(entry).parts
        if len(parts) == 5 and parts[:3] == ('usr', 'lib', 'modules') and parts[4] == 'pkgbase':
            found.add(parts[3])
    return found


def verify_arch_kernel_tree(root: str | Path, *, run: Any = None) -> str:
    """Strictly verify the candidate contains only the unmodified stock Arch `linux` kernel tree.

    Checks:
    1. Pacman's installed `linux` package is present with a stock Arch version, and no
       forbidden custom/alternate kernel packages are installed.
    2. Every directory under `/usr/lib/modules/` belongs to `pkgbase == 'linux'` and
       contains `/usr/lib/modules/<kver>/vmlinuz`.
    3. Exactly one stock kernel module tree matches pacman's installed `linux` package.
    """
    root_path = Path(root)
    installed = arch_software.read_local_db(root_path)
    linux_version = ''
    if STOCK_KERNEL_PKG in installed:
        linux_version = str(installed[STOCK_KERNEL_PKG].get('version') or '').strip()
    elif not installed and run is not None:
        try:
            out = run(
                'pacman', '--dbpath', str(root_path / 'usr/lib/sysimage/pacman'),
                '-Q', STOCK_KERNEL_PKG, timeout=30,
            )
            parts = out.strip().split()
            if len(parts) >= 2 and parts[0] == STOCK_KERNEL_PKG:
                linux_version = parts[1]
        except (CommandFailure, Failure, OSError):
            linux_version = ''

    if not linux_version:
        raise Failure(
            'Candidate root is missing the stock Arch "linux" kernel package. '
            'Cybex OS requires an unmodified stock kernel.'
        )

    forbidden = sorted(set(installed) & FORBIDDEN_CUSTOM_KERNELS)
    if forbidden:
        raise Failure(
            f'Candidate root contains unsupported custom/alternate kernel(s): '
            f'{", ".join(forbidden)}. Cybex OS requires the stock Arch "linux" kernel.'
        )

    expected_releases = _expected_stock_kernel_releases(linux_version)
    if not expected_releases:
        raise Failure(
            f'Candidate "linux" package version "{linux_version}" is not a stock Arch kernel version. '
            'Cybex OS requires an unmodified stock kernel.'
        )

    modules_dir = _resolve_inside_root(root_path, 'usr/lib/modules')
    if modules_dir is None or not modules_dir.is_dir():
        raise Failure('Candidate root is missing /usr/lib/modules for the stock Arch kernel.')

    kdirs = sorted(
        entry for entry in modules_dir.iterdir()
        if entry.is_dir() and not entry.is_symlink()
    )
    if not kdirs:
        raise Failure('Candidate root has no kernel module tree under /usr/lib/modules.')

    valid_releases: list[str] = []
    root_resolved = root_path.resolve()
    for kdir in kdirs:
        pkgbase_path = kdir / 'pkgbase'
        if not pkgbase_path.is_file() or pkgbase_path.is_symlink():
            raise Failure(
                f'Candidate kernel tree /usr/lib/modules/{kdir.name} is missing pkgbase; '
                'non-stock or incomplete kernel trees are refused.'
            )
        pkgbase = pkgbase_path.read_text(encoding='utf-8', errors='replace').strip()
        if pkgbase != STOCK_KERNEL_PKG:
            raise Failure(
                f'Candidate kernel tree /usr/lib/modules/{kdir.name} has pkgbase "{pkgbase}" '
                f'(expected "{STOCK_KERNEL_PKG}"). Non-stock kernels are refused.'
            )
        vmlinuz_path = kdir / 'vmlinuz'
        if (not vmlinuz_path.is_file() or vmlinuz_path.is_symlink()
                or not vmlinuz_path.resolve().is_relative_to(root_resolved)):
            raise Failure(
                f'Candidate stock kernel image /usr/lib/modules/{kdir.name}/vmlinuz is missing.'
            )
        valid_releases.append(kdir.name)

    if len(valid_releases) != 1:
        raise Failure(
            f'Candidate root contains multiple kernel module trees ({", ".join(valid_releases)}); '
            'expected a single stock Arch "linux" kernel.'
        )

    kver = valid_releases[0]
    owned_by_pkg = _linux_owned_module_releases(root_path, linux_version)
    if owned_by_pkg and kver not in owned_by_pkg:
        raise Failure(
            f'Candidate kernel tree "{kver}" does not match pacman\'s installed '
            f'linux {linux_version} ({", ".join(sorted(owned_by_pkg))}).'
        )
    if kver not in expected_releases:
        raise Failure(
            f'Candidate kernel tree "{kver}" does not match stock Arch linux package '
            f'version "{linux_version}".'
        )

    mod_vmlinuz = modules_dir / kver / 'vmlinuz'
    expected_digest = _sha256_file(mod_vmlinuz)
    boot_vmlinuz_raw = root_path / 'boot/vmlinuz-linux'
    if boot_vmlinuz_raw.exists() or boot_vmlinuz_raw.is_symlink():
        boot_vmlinuz = _resolve_inside_root(root_path, 'boot/vmlinuz-linux')
        if boot_vmlinuz is None or not boot_vmlinuz.is_file():
            raise Failure(
                'Candidate kernel image /boot/vmlinuz-linux is invalid or escapes the root.'
            )
        if _sha256_file(boot_vmlinuz) != expected_digest:
            raise Failure(
                f'Candidate /boot/vmlinuz-linux does not match /usr/lib/modules/{kver}/vmlinuz '
                '(is not the stock kernel).'
            )
    return kver


def verify_titlebars_build_id(root: str | Path) -> dict[str, str]:
    """Verify the candidate's titlebars plugin matches its installed Hyprland ELF Build-ID."""
    root_path = Path(root)
    hypr_bin = _resolve_inside_root(root_path, 'usr/bin/Hyprland')
    hypr_build_id = read_elf_build_id(hypr_bin) if hypr_bin is not None else None
    if not hypr_build_id:
        raise Failure('Could not read the GNU Build-ID of candidate /usr/bin/Hyprland.')
    plugin_build_id = read_titlebars_hyprland_build_id(root_path)
    if not plugin_build_id:
        raise Failure(
            'Candidate titlebars plugin does not declare CYBEXOS_HYPRLAND_BUILD_ID; '
            'staging refused.'
        )
    if hypr_build_id.lower() != plugin_build_id.lower():
        raise RebuildHold(hypr_build_id.lower(), plugin_build_id.lower())
    return {'hyprlandBuildId': hypr_build_id.lower(), 'pluginBuildId': plugin_build_id.lower()}


def verify_stock_kernel(root: str | Path, *, run: Any = None) -> str:
    """Verify candidate installs unmodified stock Arch `linux` kernel + boot images."""
    root_path = Path(root)
    kernel_release = verify_arch_kernel_tree(root_path, run=run)
    initrd = _resolve_inside_root(root_path, 'boot/initramfs-linux.img')
    if initrd is None or not initrd.is_file():
        raise Failure('Candidate initramfs /boot/initramfs-linux.img is missing.')
    return kernel_release


def _candidate_has_dkms_sources(root: str | Path) -> bool:
    src_dir = Path(root) / 'usr/src'
    if not src_dir.is_dir():
        return False
    return any(
        (entry / 'dkms.conf').is_file()
        for entry in src_dir.iterdir()
        if entry.is_dir() and not entry.is_symlink()
    )


def verify_dkms_modules(
    root: str | Path,
    kernel_release: str,
    *,
    dkms_output: str | None = None,
) -> list[str]:
    """Ensure every installed DKMS module built cleanly for `kernel_release`; fail closed."""
    root_path = Path(root)
    installed = arch_software.read_local_db(root_path)
    dkms_pkgs = sorted(name for name in installed if name.endswith('-dkms'))
    tree_modules: set[str] = set()
    for rel_dir in ('usr/lib/sysimage/dkms', 'var/lib/dkms'):
        dkms_dir = root_path / rel_dir
        if dkms_dir.is_dir():
            for entry in dkms_dir.iterdir():
                if entry.is_dir() and not entry.is_symlink():
                    tree_modules.add(entry.name)

    if not dkms_pkgs and not tree_modules and not (dkms_output or '').strip():
        return []

    installed_for_kernel: set[str] = set()
    failed_modules: list[str] = []
    if dkms_output is not None:
        for raw in dkms_output.splitlines():
            line = raw.strip()
            if not line or ':' not in line:
                continue
            head, state = line.rsplit(':', 1)
            mod_name = head.split(',', 1)[0].split('/', 1)[0].strip()
            state_low = state.strip().lower()
            if kernel_release in line and state_low.startswith('installed'):
                installed_for_kernel.add(mod_name)
            elif any(bad in state_low for bad in ('broken', 'failed', 'error', 'added', 'built')):
                if kernel_release in line or state_low in ('broken', 'failed'):
                    failed_modules.append(f'{mod_name} ({state.strip()})')

    # Also verify expected DKMS packages/modules have a built status for target kernel.
    expected_names = {pkg[:-len('-dkms')] for pkg in dkms_pkgs} | tree_modules
    missing: list[str] = []
    for mod in sorted(expected_names):
        matched = any(
            inst == mod or inst.startswith(mod) or mod.startswith(inst)
            for inst in installed_for_kernel
        )
        if not matched:
            missing.append(mod)

    if failed_modules or missing:
        problems = failed_modules + [f'{m} (not built for {kernel_release})' for m in missing]
        raise Failure(
            f'Out-of-tree DKMS kernel module(s) failed for kernel {kernel_release}: '
            f'{", ".join(problems)}. Staging stopped; your running system was not changed.'
        )
    return sorted(installed_for_kernel)


def select_pinned_mirror(mirrorlist_path: str | Path = DEFAULT_MIRRORLIST) -> str:
    """Select one single HTTPS Arch mirror from `mirrorlist` to pin for the transaction."""
    path = Path(mirrorlist_path)
    if not path.is_file():
        raise Failure(f'Pacman mirrorlist is missing: {path}')
    for raw in path.read_text(encoding='utf-8', errors='replace').splitlines():
        line = raw.strip()
        if not line or line.startswith('#'):
            continue
        if line.startswith('Server') and '=' in line:
            url = line.split('=', 1)[1].strip()
            if url.startswith('https://'):
                return url
    raise Failure(f'No active HTTPS mirror found in {path}.')


def _needed_provider_pins(
    candidate_root: str | Path,
    provider_pins: tuple[str, ...],
) -> list[str]:
    """Return provider pins that do not conflict with an already-installed provider."""
    installed = arch_software.read_local_db(candidate_root)
    all_conflicts: set[str] = set()
    providers_by_cap: dict[str, set[str]] = {}
    for pkg_name, meta in installed.items():
        all_conflicts.update(meta.get('conflicts') or ())
        providers_by_cap.setdefault(pkg_name, set()).add(pkg_name)
        for prov in meta.get('provides') or ():
            providers_by_cap.setdefault(prov, set()).add(pkg_name)

    selected: list[str] = []
    for pin in provider_pins:
        if pin in installed:
            continue
        if pin in all_conflicts:
            continue
        caps = PROVIDER_PIN_CAPABILITIES.get(pin, ())
        if any(providers_by_cap.get(cap, set()) - {pin} for cap in caps):
            continue
        selected.append(pin)
    return selected


_DEP_CONSTRAINT_RE = re.compile(r'^([^<>=]+?)(>=|<=|=|>|<)(.+)$')


class _EtcConflictPause(Failure):
    """Internal sentinel keeping deployment `ready` when apply pauses on `/etc` conflicts."""


def _parse_version_constraint(raw: str) -> tuple[str, str, str]:
    """Parse an Arch dependency or provides token into `(name, op, version)`."""
    text = raw.strip()
    if not text:
        return '', '', ''
    match = _DEP_CONSTRAINT_RE.fullmatch(text)
    if match:
        return match.group(1).strip(), match.group(2), match.group(3).strip()
    return arch_software._strip_dep_name(text), '', ''


def _split_evr(version: str) -> tuple[int, str, str | None]:
    """Split an Arch `[epoch:]pkgver[-pkgrel]` string into `(epoch, pkgver, pkgrel)`."""
    epoch = 0
    rest = version.strip()
    if ':' in rest:
        epoch_str, after = rest.split(':', 1)
        if epoch_str.isdigit():
            epoch = int(epoch_str)
            rest = after
    if '-' in rest:
        pkgver, pkgrel = rest.rsplit('-', 1)
        return epoch, pkgver, pkgrel
    return epoch, rest, None


def _rpmvercmp(a: str, b: str) -> int:
    """Faithful port of pacman/libalpm `rpmvercmp` segment comparison."""
    if a == b:
        return 0
    ia, ib = 0, 0
    la, lb = len(a), len(b)
    while ia < la and ib < lb:
        pa, pb = ia, ib
        while ia < la and not a[ia].isalnum():
            ia += 1
        while ib < lb and not b[ib].isalnum():
            ib += 1
        if ia == la or ib == lb:
            break
        if (ia - pa) != (ib - pb):
            return -1 if (ia - pa) < (ib - pb) else 1
        sa, sb = ia, ib
        if a[ia].isdigit():
            while ia < la and a[ia].isdigit():
                ia += 1
            while ib < lb and b[ib].isdigit():
                ib += 1
            isnum = True
        else:
            while ia < la and a[ia].isalpha():
                ia += 1
            while ib < lb and b[ib].isalpha():
                ib += 1
            isnum = False
        seg_a, seg_b = a[sa:ia], b[sb:ib]
        if not seg_b:
            return 1 if isnum else -1
        if isnum:
            num_a = seg_a.lstrip('0') or '0'
            num_b = seg_b.lstrip('0') or '0'
            if len(num_a) != len(num_b):
                return 1 if len(num_a) > len(num_b) else -1
            if num_a != num_b:
                return 1 if num_a > num_b else -1
        elif seg_a != seg_b:
            return 1 if seg_a > seg_b else -1
    if ia == la and ib == lb:
        return 0
    # Trailing characters: non-alnum/digit beats end, alpha loses to end per alpm.
    if (ia == la and ib < lb and not b[ib].isalpha()) or (ia < la and a[ia].isalpha()):
        return -1
    return 1


def _arch_vercmp(a: str, b: str) -> int:
    """Compare two Arch package versions following libalpm `alpm_pkg_vercmp`."""
    if a == b:
        return 0
    ea, va, ra = _split_evr(a)
    eb, vb, rb = _split_evr(b)
    if ea != eb:
        return 1 if ea > eb else -1
    cmp_ver = _rpmvercmp(va, vb)
    if cmp_ver != 0:
        return cmp_ver
    if ra is None or rb is None:
        return 0
    return _rpmvercmp(ra, rb)


def _satisfies_version(prov_ver: str | None, op: str, req_ver: str) -> bool:
    """Return True if a provider version satisfies an Arch dependency constraint."""
    if not op:
        return True
    if not prov_ver or not req_ver:
        return False
    cmp_res = _arch_vercmp(prov_ver, req_ver)
    if op == '=':
        return cmp_res == 0
    if op == '>=':
        return cmp_res >= 0
    if op == '<=':
        return cmp_res <= 0
    if op == '>':
        return cmp_res > 0
    if op == '<':
        return cmp_res < 0
    return False


def _read_versioned_db_meta(
    candidate_root: str | Path,
) -> tuple[dict[str, list[tuple[str, str, str]]], dict[str, list[tuple[str, str | None]]]]:
    """Read raw versioned `%DEPENDS%` and `%PROVIDES%` entries from a pacman local DB."""
    local_dir = Path(candidate_root) / arch_software.PACMAN_LOCAL_REL
    deps_by_pkg: dict[str, list[tuple[str, str, str]]] = {}
    provs_by_pkg: dict[str, list[tuple[str, str | None]]] = {}
    if not local_dir.is_dir():
        return deps_by_pkg, provs_by_pkg
    for entry in sorted(local_dir.iterdir()):
        desc_path = entry / 'desc'
        if not entry.is_dir() or not desc_path.is_file():
            continue
        sections = arch_software.parse_pacman_desc(
            desc_path.read_text(encoding='utf-8', errors='replace'),
        )
        names = sections.get('NAME') or []
        if not names:
            continue
        pkg = names[0]
        pkg_ver = (sections.get('VERSION') or [''])[0].strip() or None
        parsed_deps = [
            parsed
            for raw in (sections.get('DEPENDS') or [])
            if (parsed := _parse_version_constraint(raw))[0]
        ]
        if parsed_deps:
            deps_by_pkg[pkg] = parsed_deps
        parsed_provs: list[tuple[str, str | None]] = [(pkg, pkg_ver)]
        for raw in (sections.get('PROVIDES') or []):
            p_name, p_op, p_ver = _parse_version_constraint(raw)
            if p_name:
                parsed_provs.append((p_name, p_ver if p_op == '=' and p_ver else None))
        provs_by_pkg[pkg] = parsed_provs
    return deps_by_pkg, provs_by_pkg


def _filter_removable_packages(
    candidate_root: str | Path,
    remove_candidates: list[str],
    *,
    also_removing: list[str] | set[str] | tuple[str, ...] = (),
    installed_db: dict[str, dict[str, Any]] | None = None,
) -> tuple[list[str], list[str]]:
    """Split `remove_candidates` into `(safe_to_remove, kept_for_deps)`.

    Inspects the candidate root's pacman local DB and keeps any candidate still
    required by a remaining installed package (honoring exact Arch version
    constraints on `%DEPENDS%` and `%PROVIDES%`), iterating to a fixed point so
    transitive dependencies of kept packages are preserved as well.
    """
    if not remove_candidates:
        return [], []
    installed = (
        installed_db if installed_db is not None else arch_software.read_local_db(candidate_root)
    )
    if installed_db is None:
        deps_by_pkg, provs_by_pkg = _read_versioned_db_meta(candidate_root)
    else:
        deps_by_pkg, provs_by_pkg = {}, {}

    def _pkg_deps(pkg: str) -> list[tuple[str, str, str]]:
        if pkg in deps_by_pkg:
            return deps_by_pkg[pkg]
        return [
            _parse_version_constraint(dep)
            for dep in (installed[pkg].get('depends') or ())
            if dep
        ]

    def _pkg_provs(pkg: str) -> list[tuple[str, str | None]]:
        if pkg in provs_by_pkg:
            return provs_by_pkg[pkg]
        meta = installed[pkg]
        ver = str(meta.get('version') or '').strip() or None
        provs: list[tuple[str, str | None]] = [(pkg, ver)]
        for raw in (meta.get('provides') or ()):
            p_name, p_op, p_ver = _parse_version_constraint(raw)
            if p_name:
                provs.append((p_name, p_ver if p_op == '=' and p_ver else None))
        return provs

    extra_remove = set(also_removing)
    removable: list[str] = [
        pkg for pkg in dict.fromkeys(remove_candidates)
        if pkg in installed and pkg not in extra_remove
    ]
    kept_for_deps: list[str] = []

    while removable:
        removal_set = extra_remove | set(removable)
        remaining = set(installed) - removal_set
        remaining_provs: dict[str, list[str | None]] = {}
        requirements: list[tuple[str, str, str]] = []

        for pkg in remaining:
            for cap_name, cap_ver in _pkg_provs(pkg):
                remaining_provs.setdefault(cap_name, []).append(cap_ver)
            requirements.extend(_pkg_deps(pkg))

        unsatisfied_reqs = [
            (dep_name, op, req_ver)
            for dep_name, op, req_ver in requirements
            if dep_name and not any(
                _satisfies_version(prov_ver, op, req_ver)
                for prov_ver in remaining_provs.get(dep_name, ())
            )
        ]

        newly_kept: list[str] = []
        next_removable: list[str] = []
        for cand in removable:
            cand_provs = _pkg_provs(cand)
            needed = False
            for dep_name, op, req_ver in unsatisfied_reqs:
                for cap_name, cap_ver in cand_provs:
                    if cap_name != dep_name:
                        continue
                    # Keep if candidate satisfies the constraint, OR conservatively
                    # if the DB lacks exact provider versions for a versioned dep.
                    if _satisfies_version(cap_ver, op, req_ver) or (op and cap_ver is None):
                        needed = True
                        break
                if needed:
                    break
            if needed:
                newly_kept.append(cand)
            else:
                next_removable.append(cand)
        if not newly_kept:
            break
        kept_for_deps.extend(newly_kept)
        removable = next_removable

    return removable, kept_for_deps


def build_isolated_command(
    candidate_root: str | Path,
    inner_cmd: list[str],
    *,
    pacman_cache: str | Path = DEFAULT_PACMAN_CACHE,
    mode: str = 'unshare',
    tmp_files: dict[str, str] | None = None,
    bind_tmp_files: dict[str, str] | None = None,
) -> list[str]:
    """Construct an isolated private-namespace command for running inside `candidate_root`.

    Guarantees:
    - Private `tmpfs` on `/run` and `/tmp` inside the candidate (NEVER binds host `/run`).
    - Preserves DNS cleanly without mutating the candidate's persistent `/etc/resolv.conf`.
    - Bind-mounts only the pacman package cache (`@var_cache_pacman`).
    - NEVER mounts live `/efi` inside the candidate namespace.
    """
    cand = str(Path(candidate_root).resolve())
    cache = str(Path(pacman_cache))
    if mode == 'systemd-nspawn':
        return [
            'systemd-nspawn',
            '--quiet',
            '--directory', cand,
            '--as-pid2',
            '--register=no',
            '--keep-unit',
            '--resolv-conf=bind-host',
            '--setenv=CYBEXOS_STAGING=1',
            '--tmpfs=/run',
            '--tmpfs=/tmp',
            f'--bind={cache}:/var/cache/pacman/pkg',
            '--',
            *inner_cmd,
        ]

    # Default: unshare private mount + PID namespace with private tmpfs on /run and no /efi.
    quoted_cmd = ' '.join(shlex.quote(arg) for arg in inner_cmd)
    extra_lines: list[str] = []
    for rel_name, content in sorted((tmp_files or {}).items()):
        if '/' in rel_name or rel_name in ('', '.', '..'):
            raise Failure(f'Invalid staging temp filename: {rel_name!r}')
        extra_lines.append(
            f'printf %s {shlex.quote(content)} > "$CAND/tmp/"{shlex.quote(rel_name)}'
        )
    for tmp_rel, target_rel in sorted((bind_tmp_files or {}).items()):
        clean_target = target_rel.lstrip('/')
        if '..' in Path(clean_target).parts or '/' in tmp_rel or tmp_rel in ('', '.', '..'):
            raise Failure(f'Invalid staging bind target: {target_rel!r}')
        extra_lines.append(
            f'if [ -f "$CAND/"{shlex.quote(clean_target)} ]; then '
            f'mount --bind "$CAND/tmp/"{shlex.quote(tmp_rel)} '
            f'"$CAND/"{shlex.quote(clean_target)}; fi'
        )
    extra_block = ('\n'.join(extra_lines) + '\n') if extra_lines else ''

    script = (
        'set -eu\n'
        'umask 022\n'
        f'CAND={shlex.quote(cand)}\n'
        f'CACHE={shlex.quote(cache)}\n'
        'mount --make-rprivate /\n'
        'mount --bind "$CAND" "$CAND"\n'
        'mkdir -p "$CAND/run" "$CAND/tmp" "$CAND/dev" "$CAND/sys" '
        '"$CAND/proc" "$CAND/var/cache/pacman/pkg"\n'
        'mount -t tmpfs -o mode=0755,nosuid,nodev tmpfs "$CAND/run"\n'
        'mount -t tmpfs -o mode=1777,nosuid,nodev tmpfs "$CAND/tmp"\n'
        'if [ -r /etc/resolv.conf ]; then\n'
        '  mkdir -p "$CAND/run/systemd/resolve"\n'
        '  cp -L /etc/resolv.conf "$CAND/run/systemd/resolve/stub-resolv.conf"\n'
        '  cp -L /etc/resolv.conf "$CAND/run/cybexos-resolv.conf"\n'
        '  if [ -L "$CAND/etc/resolv.conf" ]; then\n'
        '    RESOLV_TARGET=$(readlink "$CAND/etc/resolv.conf")\n'
        '    case "$RESOLV_TARGET" in\n'
        '      /run/systemd/resolve/stub-resolv.conf|../run/systemd/resolve/stub-resolv.conf)\n'
        '        ;;\n'
        '      /run/*)\n'
        '        mkdir -p "$(dirname "$CAND$RESOLV_TARGET")"\n'
        '        cp -L /etc/resolv.conf "$CAND$RESOLV_TARGET"\n'
        '        ;;\n'
        '      ../run/*)\n'
        '        REL_TARGET="${RESOLV_TARGET#..}"\n'
        '        mkdir -p "$(dirname "$CAND$REL_TARGET")"\n'
        '        cp -L /etc/resolv.conf "$CAND$REL_TARGET"\n'
        '        ;;\n'
        '      /*)\n'
        '        if [ -f "$CAND$RESOLV_TARGET" ]; then '
        'mount --bind "$CAND/run/cybexos-resolv.conf" "$CAND$RESOLV_TARGET"; fi\n'
        '        ;;\n'
        '      *)\n'
        '        if [ -f "$CAND/etc/$RESOLV_TARGET" ]; then '
        'mount --bind "$CAND/run/cybexos-resolv.conf" "$CAND/etc/$RESOLV_TARGET"; fi\n'
        '        ;;\n'
        '    esac\n'
        '  elif [ -f "$CAND/etc/resolv.conf" ]; then\n'
        '    mount --bind "$CAND/run/cybexos-resolv.conf" "$CAND/etc/resolv.conf"\n'
        '  fi\n'
        'fi\n'
        f'{extra_block}'
        'mount --rbind /dev "$CAND/dev"\n'
        'mount --make-rslave "$CAND/dev"\n'
        'mount -t sysfs sysfs "$CAND/sys"\n'
        'mount -t proc proc "$CAND/proc"\n'
        'if [ -d "$CACHE" ]; then mount --bind "$CACHE" "$CAND/var/cache/pacman/pkg"; fi\n'
        'exec chroot "$CAND" /usr/bin/env -i PATH=/usr/bin:/usr/sbin '
        f'HOME=/root TERM=dumb CYBEXOS_STAGING=1 {quoted_cmd}\n'
    )
    return ['unshare', '--mount', '--pid', '--fork', '--mount-proc', '/bin/sh', '-c', script]


# ---- Signed Arch manifest verification --------------------------------------

def arch_manifest_url(channel: str) -> str:
    """Return the signed Arch channel manifest URL on download.cybex.net."""
    if channel not in ('stable', 'beta'):
        raise Failure(f'Unknown Arch release channel: {channel!r}')
    return f'{DEFAULT_ARCH_CHANNELS_BASE}/{channel}.json'


def arch_hold_url(channel: str) -> str:
    """Return the signed Arch canary hold record URL on download.cybex.net."""
    if channel not in ('stable', 'beta'):
        raise Failure(f'Unknown Arch release channel: {channel!r}')
    return f'{DEFAULT_ARCH_CHANNELS_BASE}/{channel}-hold.json'


def verify_arch_manifest(
    data: bytes | str,
    *,
    channel: str = 'stable',
    now: float | None = None,
    min_serial: int = 0,
    keys: dict[str, str] | None = None,
    require_db_sig: bool = True,
) -> dict[str, Any]:
    """Verify an Ed25519-signed Arch channel manifest via `trust.verify_arch_manifest`."""
    return trust.verify_arch_manifest(
        data,
        channel=channel,
        now=now,
        min_serial=min_serial,
        keys=keys,
        require_db_sig=require_db_sig,
    )


def parse_hold(manifest: dict[str, Any] | None) -> dict[str, Any] | None:
    """Normalize a verified Arch manifest's `hold` and `holdReason` fields."""
    if not isinstance(manifest, dict):
        return None
    if manifest.get('hold') is True:
        raw_reason = manifest.get('holdReason')
        reason = (
            raw_reason.strip()
            if isinstance(raw_reason, str) and raw_reason.strip()
            else 'Arch canary hold is active.'
        )
        return {'active': True, 'reason': reason}
    return None


def _manifest_snapshot_label(manifest: dict[str, Any] | None) -> str:
    if not isinstance(manifest, dict):
        return ''
    serial = manifest.get('serial')
    if type(serial) is int and serial > 0:
        return f'gen-{serial}'
    return ''


def _manifest_cybexos_version(manifest: dict[str, Any] | None) -> str:
    if not isinstance(manifest, dict):
        return ''
    packages = manifest.get('packages')
    if not isinstance(packages, dict):
        return ''
    by_name = {
        item['pkgname']: item['pkgver']
        for item in packages.values()
        if isinstance(item, dict)
        and isinstance(item.get('pkgname'), str)
        and isinstance(item.get('pkgver'), str)
    }
    for pkg in ('cybexos-system', 'cybexos-desktop'):
        if pkg in by_name:
            return by_name[pkg].split('-', 1)[0]
    return ''


def _pin_cybexos_repo_url(pacman_conf_text: str, repo_url: str) -> str:
    """Rewrite the `[cybexos]` `Server =` entry in `pacman.conf` to the verified `repoUrl`."""
    lines = pacman_conf_text.splitlines()
    out: list[str] = []
    in_cybexos = False
    replaced = False
    for line in lines:
        stripped = line.strip()
        if stripped.startswith('[') and stripped.endswith(']'):
            if in_cybexos and not replaced:
                out.append(f'Server = {repo_url}')
                replaced = True
            in_cybexos = stripped == '[cybexos]'
            out.append(line)
            continue
        if in_cybexos and re.match(r'^Server\s*=', stripped):
            if not replaced:
                out.append(f'Server = {repo_url}')
                replaced = True
            continue
        out.append(line)
    if in_cybexos and not replaced:
        out.append(f'Server = {repo_url}')
        replaced = True
    if not replaced:
        if out and out[-1] != '':
            out.append('')
        out.extend([
            '[cybexos]',
            'SigLevel = Required DatabaseRequired',
            f'Server = {repo_url}',
        ])
    return '\n'.join(out) + '\n'


def _render_staging_pacman_conf(
    pacman_conf_text: str,
    repo_url: str,
    mirrorlist_path: str = STAGING_MIRRORLIST,
) -> str:
    """Build a temporary staging pacman.conf using `mirrorlist_path` and verified `repo_url`."""
    pinned = _pin_cybexos_repo_url(pacman_conf_text, repo_url)
    return re.sub(
        r'(?m)^(\s*Include\s*=\s*)/etc/pacman\.d/mirrorlist\s*$',
        rf'\1{mirrorlist_path}',
        pinned,
    )


def _render_check_pacman_conf(
    conf_text: str,
    repo_url: str | None = None,
    mirror_path: str | None = None,
    strip_download_user: bool = False,
) -> str:
    """Render a temporary pacman.conf for read-only `check_updates()` syncs."""
    rendered = conf_text
    if repo_url and mirror_path:
        rendered = _render_staging_pacman_conf(rendered, repo_url, mirror_path)
    elif repo_url:
        rendered = _pin_cybexos_repo_url(rendered, repo_url)
    elif mirror_path:
        rendered = re.sub(
            r'(?m)^(\s*Include\s*=\s*)/etc/pacman\.d/mirrorlist\s*$',
            rf'\1{mirror_path}',
            rendered,
        )
    if strip_download_user:
        rendered = '\n'.join(
            line for line in rendered.splitlines()
            if not re.match(r'^\s*DownloadUser\s*=', line)
        ) + '\n'
    return rendered


def _sync_cache_provenance(manifest: dict[str, Any]) -> dict[str, Any]:
    """Build exact provenance metadata binding cached sync DBs to a verified manifest."""
    return {
        'schema': 1,
        'channel': manifest.get('channel'),
        'serial': manifest.get('serial'),
        'repoUrl': manifest.get('repoUrl'),
        'dbSha256': str(manifest.get('dbSha256') or '').lower(),
        'dbSigSha256': (
            str(manifest['dbSigSha256']).lower()
            if manifest.get('dbSigSha256') else None
        ),
        'testedSnapshotUrl': manifest.get('testedSnapshotUrl'),
    }


def _verify_sync_dir_against_manifest(
    sync_dir: Path,
    manifest: dict[str, Any] | None,
) -> bool:
    """True only when `sync_dir/cybexos.db` (and `.sig` when required) matches `manifest`."""
    if not isinstance(manifest, dict) or not manifest.get('dbSha256'):
        return False
    db_path = sync_dir / 'cybexos.db'
    if not db_path.is_file() or db_path.is_symlink():
        return False
    expected_db = str(manifest['dbSha256']).lower()
    if hashlib.sha256(db_path.read_bytes()).hexdigest() != expected_db:
        return False
    expected_sig = str(manifest['dbSigSha256']).lower() if manifest.get('dbSigSha256') else ''
    if expected_sig:
        sig_path = sync_dir / 'cybexos.db.sig'
        if not sig_path.is_file() or sig_path.is_symlink():
            return False
        if hashlib.sha256(sig_path.read_bytes()).hexdigest() != expected_sig:
            return False
    return True


def verify_cybexos_repo_db(candidate_root: str | Path, manifest: dict[str, Any] | None) -> str:
    """Verify `[cybexos]` sync DB (and signature) SHA-256 against the signed Arch manifest."""
    if not isinstance(manifest, dict) or not manifest.get('dbSha256'):
        raise Failure(
            'Signed Arch manifest is missing repository database digest. Update rejected.'
        )
    sync_dir = Path(candidate_root) / 'usr/lib/sysimage/pacman/sync'
    db_path = sync_dir / 'cybexos.db'
    expected_db = str(manifest['dbSha256']).lower()
    expected_sig = str(manifest['dbSigSha256']).lower() if manifest.get('dbSigSha256') else ''
    if not db_path.is_file():
        raise Failure('[cybexos] repository database is missing after sync.')
    actual = hashlib.sha256(db_path.read_bytes()).hexdigest()
    if actual != expected_db:
        raise Failure(
            '[cybexos] repository database does not match its signed manifest hash. '
            'Update rejected.'
        )
    if expected_sig:
        sig_path = sync_dir / 'cybexos.db.sig'
        if not sig_path.is_file():
            raise Failure('[cybexos] repository database signature is missing after sync.')
        actual_sig = hashlib.sha256(sig_path.read_bytes()).hexdigest()
        if actual_sig != expected_sig:
            raise Failure(
                '[cybexos] repository database signature does not match its signed manifest hash. '
                'Update rejected.'
            )
    return actual


# ---- Arch staging engine ----------------------------------------------------

_MISSING = object()


def _clone_override_value(val: Any) -> Any:
    return _MISSING if val is _MISSING else copy.deepcopy(val)


def _merge_machine_override(base_val: Any, live_val: Any, cand_val: Any) -> Any:
    """3-way merge live edits into a `machineOverride` candidate mapping."""
    if cand_val == base_val:
        return _clone_override_value(live_val)
    if live_val == base_val:
        return _clone_override_value(cand_val)
    if (isinstance(live_val, dict) and isinstance(cand_val, dict)
            and (base_val is _MISSING or isinstance(base_val, dict))):
        base_dict = {} if base_val is _MISSING else base_val
        merged: dict[str, Any] = {}
        for key in sorted(set(base_dict) | set(live_val) | set(cand_val)):
            val = _merge_machine_override(
                base_dict.get(key, _MISSING),
                live_val.get(key, _MISSING),
                cand_val.get(key, _MISSING),
            )
            if val is not _MISSING:
                merged[key] = val
        return merged
    return _clone_override_value(cand_val)


class ArchStagingEngine:
    """End-to-end transactional Arch Linux update engine."""

    def __init__(
        self,
        *,
        state: str | Path = DEFAULT_STATE,
        roots_dir: str | Path | None = None,
        live_root: str | Path = DEFAULT_LIVE_ROOT,
        efi_dir: str | Path = DEFAULT_EFI_DIR,
        release: str | Path | None = None,
        policy: str | Path | None = None,
        mirrorlist: str | Path | None = None,
        pacman_cache: str | Path = DEFAULT_PACMAN_CACHE,
        manifest_url: str | None = None,
        manifest_keys: dict[str, str] | None = None,
        hold_url: str | None = None,
        hold_keys: dict[str, str] | None = None,
        run: Any = None,
        fetcher: Any = None,
        active_root_fn: Any = None,
        boot_id_fn: Any = None,
        space_check_fn: Any = None,
        desktop_check_fn: Any = None,
        health_check_fn: Any = None,
        root_uuid: str | None = None,
        luks_uuid: str | None = None,
        namespace_mode: str = 'unshare',
        provider_pins: tuple[str, ...] = DEFAULT_PROVIDER_PINS,
        check_grub_script: bool = True,
        grub_script_check: str | None = None,
        now: Any = time.time,
    ) -> None:
        self.state = Path(state)
        self._roots_dir_arg = Path(roots_dir) if roots_dir is not None else None
        self.roots_dir = self._roots_dir_arg or btrfs.DEFAULT_ROOTS_DIR
        self.live_root = Path(live_root)
        self.efi_dir = Path(efi_dir)
        self.release = (
            Path(release) if release is not None else self.live_root / 'etc/cybexos/release.json'
        )
        self.policy = (
            Path(policy) if policy is not None else self.live_root / 'etc/cybexos/update.json'
        )
        self.mirrorlist = (
            Path(mirrorlist)
            if mirrorlist is not None
            else self.live_root / 'etc/pacman.d/mirrorlist'
        )
        self.pacman_cache = Path(pacman_cache)
        self.manifest_url = manifest_url
        self.manifest_keys = manifest_keys
        self.hold_url = hold_url
        self.hold_keys = hold_keys
        self.run = run or Runner()
        self._fetcher = fetcher
        self._active_root_fn = active_root_fn
        self._boot_id_fn = boot_id_fn
        self._space_check_fn = space_check_fn
        self._desktop_check_fn = desktop_check_fn
        self._health_check_fn = health_check_fn
        self._root_uuid = root_uuid
        self._luks_uuid = luks_uuid
        self.namespace_mode = namespace_mode
        self.provider_pins = tuple(provider_pins)
        self.check_grub_script = check_grub_script
        self.grub_script_check = grub_script_check
        self.now = now
        self.request_context: dict[str, Any] = {}

        self.status_path = self.state / 'status.json'
        self.pending_path = self.state / 'pending.json'
        self.boot_journal_path = self.state / 'arch-boot-journal.json'
        self.conflicts_path = self.state / 'etc-conflicts.json'
        self.selected_software_path = self.state / 'software-selected.json'
        self.managed_features_path = self.state / 'managed-features.json'
        self.manifest_state_path = self.state / 'arch-manifest-state.json'
        self.stale_path = self.state / 'staged-stale.json'

    def _roots_context(self):
        return btrfs.toplevel_roots(
            self._roots_dir_arg, live_root=self.live_root, run=self.run,
        )

    def _resolve_worker_unit(self, request_id: str, *, default_prefix: str = 'cybexos-update') -> str:
        try:
            req = read(self.state / 'request-status' / f'{request_id}.json', {}) or {}
            if isinstance(req, dict) and isinstance(req.get('unit'), str) and req['unit']:
                return req['unit']
        except (Failure, OSError):
            pass
        return f'{default_prefix}@{request_id}.service'

    @contextlib.contextmanager
    def _with_request_context(
        self,
        request_id: str | None,
        *,
        worker_unit: str | None = None,
        default_prefix: str = 'cybexos-update',
    ):
        previous = self.request_context
        if request_id is not None:
            resolved_unit = worker_unit or self._resolve_worker_unit(
                request_id, default_prefix=default_prefix,
            )
            self.request_context = {
                'requestId': request_id,
                'workerUnit': resolved_unit,
            }
        try:
            yield
        finally:
            self.request_context = previous

    def _ensure_state_dirs(self) -> None:
        self.state.mkdir(parents=True, exist_ok=True)
        (self.state / 'transactions').mkdir(exist_ok=True, mode=0o700)

    def boot_id(self) -> str:
        if self._boot_id_fn is not None:
            return str(self._boot_id_fn())
        return Path('/proc/sys/kernel/random/boot_id').read_text(encoding='utf-8').strip()

    def active_root_id(self) -> str:
        if self._active_root_fn is not None:
            return btrfs.valid_root_id(str(self._active_root_fn()))
        return btrfs.active_root_id(run=self.run)

    def tx(self, identifier: str) -> Path:
        if not isinstance(identifier, str) or not TX_ID_RE.fullmatch(identifier):
            raise Failure('Invalid deployment identifier.')
        return self.state / 'transactions' / identifier

    def _inspect_status_file(self) -> tuple[dict[str, Any] | None, bool]:
        """Return `(doc, corrupt)` for `status.json` without crashing on damage or symlinks."""
        if not self.status_path.exists() and not self.status_path.is_symlink():
            return {}, False
        try:
            doc = read(self.status_path)
        except (Failure, OSError):
            return None, True
        if not isinstance(doc, dict):
            return None, True
        return doc, False

    def _preserve_corrupt_status(self) -> Path | None:
        """Archive a corrupt, non-dict, unreadable, or dangling `status.json`."""
        ts = int(self.now())
        corrupt_path = self.state / f'status.json.corrupt.{ts}'
        seq = 1
        while corrupt_path.exists() or corrupt_path.is_symlink():
            corrupt_path = self.state / f'status.json.corrupt.{ts}.{seq}'
            seq += 1
        try:
            if self.status_path.is_symlink():
                target = os.readlink(self.status_path)
                atomic(corrupt_path, f'symlink -> {target}\n'.encode(), 0o600)
                return corrupt_path
            raw = self.status_path.read_bytes()
            atomic(corrupt_path, raw, 0o600)
            return corrupt_path
        except OSError:
            try:
                os.link(self.status_path, corrupt_path)
                syncdir(self.state)
                return corrupt_path
            except OSError:
                return None

    def status(self, **values: Any) -> dict[str, Any]:
        self._ensure_state_dirs()
        loaded_prev, _ = self._inspect_status_file()
        previous = dict(loaded_prev) if isinstance(loaded_prev, dict) else {}
        now = float(self.now())
        if 'transaction' in values and values['transaction'] != previous.get('transaction'):
            previous = {
                'schema': 1,
                'base': 'arch',
                'startedAt': now,
                'phase': '',
                'error': '',
                'notes': '',
                'releases': [],
                'changes': '',
                'packageChanges': [],
                'highlights': None,
                'reviewToken': None,
                'inputs': {},
                'recovery': '',
                'retry': '',
                'restart': '',
                'restartRecommended': None,
                'restartRequired': True,
                'requestId': None,
                'workerUnit': None,
                'software': None,
                'firmware': None,
                'hold': None,
                'rebuildHold': None,
                'etcConflicts': [],
            }
        if (values.get('state', previous.get('state')) != previous.get('state')
                or values.get('phase', previous.get('phase')) != previous.get('phase')):
            previous['phaseStartedAt'] = now
        state = values.get('state', previous.get('state'))
        if state in BUSY and previous.get('state') not in BUSY:
            previous.update(operationStartedAt=now, finishedAt=None, progress=None)
        elif state not in BUSY:
            if previous.get('state') in BUSY:
                previous['finishedAt'] = now
            values['progress'] = None
        context = getattr(self, 'request_context', {})
        record = previous | values | context | {'updatedAt': now}
        atomic(self.status_path, record, 0o644)
        return record

    def _conclude(self, identifier: str | None, outcome: str) -> None:
        if not isinstance(identifier, str) or not TX_ID_RE.fullmatch(identifier):
            return
        tx_dir = self.tx(identifier)
        if (not tx_dir.is_dir() or (tx_dir / 'good.json').exists()
                or (tx_dir / 'outcome.json').exists()):
            return
        atomic(tx_dir / 'outcome.json', {'outcome': outcome, 'at': int(self.now())})

    def _selected_channel(self) -> str:
        try:
            selected = channels.selected(self.state, self.policy)['selected']
            if selected in ('stable', 'beta'):
                return selected
        except Failure:
            pass
        return 'stable'

    def left_channel(self, record: dict[str, Any]) -> bool:
        """True when a beta preview is no longer eligible after switching to stable."""
        if record.get('channel') != 'beta':
            return False
        try:
            return channels.selected(self.state, self.policy)['selected'] == 'stable'
        except Failure:
            return True

    def channel_changed(self) -> bool:
        """Mark a beta preview stale once the machine follows stable (operation lock held)."""
        status, corrupt = self._inspect_status_file()
        if corrupt or not isinstance(status, dict):
            return False
        if status.get('state') != 'ready' or not status.get('transaction'):
            return False
        tx_id = status['transaction']
        if not isinstance(tx_id, str) or not TX_ID_RE.fullmatch(tx_id):
            return False
        record = read(self.tx(tx_id) / 'deployment.json', {}) or {}
        if not isinstance(record, dict) or not self.left_channel(record):
            return False
        message = (
            'The update channel changed to stable after this beta update was prepared. '
            'Prepare again.'
        )
        self.status(state='stale', phase=message, error=message, reviewToken=None)
        return True

    def _stored_serial(self, section: str, channel: str, *, strict: bool = True) -> int:
        try:
            doc = read(self.manifest_state_path, {}) or {}
        except (Failure, OSError):
            if strict:
                raise
            return 0
        if not isinstance(doc, dict):
            return 0
        per_channel = doc.get(section)
        if not isinstance(per_channel, dict):
            return 0
        val = per_channel.get(channel, 0)
        return val if type(val) is int and val >= 0 else 0

    def _record_serial(
        self, section: str, channel: str, serial: int, *, strict: bool = True,
    ) -> None:
        if type(serial) is not int or serial <= 0:
            return
        try:
            doc = read(self.manifest_state_path, {}) or {}
            base = dict(doc) if isinstance(doc, dict) else {}
            per_channel = (
                dict(base.get(section))
                if isinstance(base.get(section), dict)
                else {}
            )
            current = per_channel.get(channel, 0)
            if type(current) is int and serial <= current:
                return
            per_channel[channel] = serial
            base['schema'] = 1
            base[section] = per_channel
            base['updatedAt'] = int(self.now())
            atomic(self.manifest_state_path, base, 0o644)
        except (Failure, OSError):
            if strict:
                raise

    def _stored_snapshot_date(self, channel: str, *, strict: bool = True) -> str | None:
        try:
            doc = read(self.manifest_state_path, {}) or {}
        except (Failure, OSError):
            if strict:
                raise
            return None
        if not isinstance(doc, dict):
            return None
        per_channel = doc.get('testedSnapshotDates')
        if not isinstance(per_channel, dict):
            per_channel = doc.get('snapshotDates')
        if not isinstance(per_channel, dict):
            return None
        val = per_channel.get(channel)
        return val if isinstance(val, str) and re.fullmatch(r'\d{4}-\d{2}-\d{2}', val) else None

    def _record_snapshot_date(
        self, channel: str, date_str: str | None, *, strict: bool = True,
    ) -> None:
        if not isinstance(date_str, str) or not re.fullmatch(r'\d{4}-\d{2}-\d{2}', date_str):
            return
        try:
            doc = read(self.manifest_state_path, {}) or {}
            base = dict(doc) if isinstance(doc, dict) else {}
            existing = base.get('testedSnapshotDates')
            if not isinstance(existing, dict):
                existing = base.get('snapshotDates')
            per_channel = dict(existing) if isinstance(existing, dict) else {}
            current = per_channel.get(channel)
            if isinstance(current, str) and date_str <= current:
                return
            per_channel[channel] = date_str
            base['schema'] = 1
            base['testedSnapshotDates'] = per_channel
            base.pop('snapshotDates', None)
            base['updatedAt'] = int(self.now())
            atomic(self.manifest_state_path, base, 0o644)
        except (Failure, OSError):
            if strict:
                raise

    @contextlib.contextmanager
    def _manifest_cache_dir(self, *, unprivileged: bool):
        if not unprivileged:
            yield self.state / 'cache'
            return
        xdg = os.environ.get('XDG_CACHE_HOME')
        candidate = (Path(xdg) if xdg else (Path.home() / '.cache')) / 'cybexos/arch-check'
        try:
            candidate.mkdir(parents=True, exist_ok=True)
            yield candidate
            return
        except OSError:
            pass
        with tempfile.TemporaryDirectory(prefix='cybexos-arch-check-') as tmpdir:
            yield Path(tmpdir)

    def _fetch_manifest(
        self,
        *,
        max_age: int = 0,
        strict_persist: bool = True,
        cache_dir: Path | None = None,
    ) -> dict[str, Any]:
        channel = self._selected_channel()
        effective_cache = cache_dir or (self.state / 'cache')
        fetcher = self._fetcher or trust.Fetcher(effective_cache, max_age=max_age)
        min_serial = self._stored_serial('channels', channel, strict=strict_persist)
        min_hold_serial = self._stored_serial('holdChannels', channel, strict=strict_persist)
        min_snapshot_date = self._stored_snapshot_date(channel, strict=strict_persist)
        manifest = trust.fetch_arch_channel_state(
            fetcher,
            channel=channel,
            now=float(self.now()),
            min_serial=min_serial,
            min_hold_serial=min_hold_serial,
            min_snapshot_date=min_snapshot_date,
            manifest_url=self.manifest_url or arch_manifest_url(channel),
            hold_url=self.hold_url,
            keys=self.manifest_keys,
            hold_keys=self.hold_keys,
            max_age=max_age,
            require_db_sig=True,
        )
        self._record_serial('channels', channel, manifest['serial'], strict=strict_persist)
        hold_serial = manifest.get('holdSerial')
        if type(hold_serial) is int and hold_serial > 0:
            self._record_serial('holdChannels', channel, hold_serial, strict=strict_persist)
        snap_date = manifest.get('testedSnapshotDate')
        if isinstance(snap_date, str) and snap_date:
            self._record_snapshot_date(channel, snap_date, strict=strict_persist)
        return manifest

    def _stale_marker_for(self, record: dict[str, Any]) -> dict[str, Any] | None:
        """Return parsed `staged-stale.json` when it invalidates `record`, else None."""
        if not self.stale_path.exists():
            return None
        try:
            marker = read(self.stale_path)
        except Failure:
            return {'schema': 1, 'reason': 'pacman'}
        if not isinstance(marker, dict):
            return {'schema': 1, 'reason': 'pacman'}
        marker_tx = marker.get('transaction')
        if isinstance(marker_tx, str) and marker_tx and marker_tx == record.get('id'):
            return marker
        marker_at = marker.get('at')
        created_at = record.get('createdAt')
        if (isinstance(marker_at, (int, float)) and not isinstance(marker_at, bool)
                and isinstance(created_at, (int, float)) and not isinstance(created_at, bool)):
            return marker if marker_at >= created_at else None
        return marker

    def _check_space(self) -> dict[str, int]:
        if self._space_check_fn is not None:
            return self._space_check_fn(self.live_root, self.efi_dir)
        return btrfs.check_space(self.live_root, self.efi_dir, run=self.run)

    def _resolve_root_uuids(self, cfg: dict[str, Any]) -> tuple[str, str | None]:
        root_uuid = self._root_uuid
        luks_uuid = self._luks_uuid
        if root_uuid is None:
            try:
                root_uuid = self.run(
                    'findmnt', '-n', '-o', 'UUID', '--target', str(self.live_root), timeout=30,
                ).strip()
            except (Failure, OSError) as error:
                raise Failure('Could not determine root filesystem UUID for GRUB entry.') from error
        if cfg['encrypted'] and luks_uuid is None:
            try:
                source = self.run(
                    'findmnt', '-n', '-o', 'SOURCE', '--target', str(self.live_root), timeout=30,
                ).strip().split('[')[0]
                lsblk = parse(self.run(
                    'lsblk', '--json', '--inverse', '--paths', '--output', 'NAME,FSTYPE,UUID',
                    source, timeout=30,
                ))

                def _find_luks(nodes: list[dict[str, Any]]) -> str | None:
                    for node in nodes:
                        if node.get('fstype') == 'crypto_LUKS' and node.get('uuid'):
                            return str(node['uuid'])
                        found = _find_luks(node.get('children') or [])
                        if found:
                            return found
                    return None

                luks_uuid = _find_luks(lsblk.get('blockdevices') or [])
            except (Failure, OSError):
                luks_uuid = None
        if not root_uuid:
            raise Failure('Root filesystem UUID is missing; cannot write boot entry.')
        return root_uuid, luks_uuid

    # ---- Read-only check ----------------------------------------------------

    def check_updates(self, *, cached: bool = False) -> dict[str, Any]:
        """Read-only update discovery using a private temporary pacman DB copy."""
        installed_db = arch_software.read_local_db(self.live_root)
        installed_digest = arch_software.pacman_local_digest(self.live_root)
        release_info = read(self.release, {}) or {}
        installed_cybexos = str(release_info.get('version') or '')

        manifest: dict[str, Any] | None = None
        manifest_error = ''
        stale_hold: dict[str, Any] | None = None
        is_root = os.geteuid() == 0
        use_user_cache = (
            not is_root
            and (self.state == DEFAULT_STATE or not os.access(self.state, os.W_OK))
        )
        pending_upgrades: list[dict[str, str]] = []
        pacman_error = ''
        with self._manifest_cache_dir(unprivileged=use_user_cache) as cache_dir:
            try:
                manifest = self._fetch_manifest(
                    max_age=trust.CHECK_MAX_AGE if cached else 0,
                    strict_persist=not use_user_cache and is_root,
                    cache_dir=cache_dir,
                )
            except trust.ArchHoldStaleFailure as error:
                stale_hold = {'active': True, 'reason': str(error), 'stale': True}
            except Failure as error:
                manifest_error = str(error)

            hold = parse_hold(manifest) or stale_hold
            device_fw = firmware.discover(self.run, refresh=not cached)

            # Copy /usr/lib/sysimage/pacman/local into a private temp dbpath; NEVER touch live DB!
            # Skip pacman -Sy completely whenever ANY hold (offline, canary, or stale) is active,
            # or when no signed manifest could be verified.
            if hold is None and not isinstance(manifest, dict):
                pacman_error = (
                    manifest_error
                    or 'Cannot verify package databases without a signed manifest.'
                )
            elif hold is None:
                with tempfile.TemporaryDirectory(prefix='cybexos-pacman-check-') as tmpdir:
                    tmp_path = Path(tmpdir)
                    tmp_db = tmp_path / 'db'
                    dir_mode = 0o755 if is_root else 0o700
                    os.chmod(tmp_path, dir_mode)
                    tmp_db.mkdir(mode=dir_mode)
                    os.chmod(tmp_db, dir_mode)
                    live_local = self.live_root / arch_software.PACMAN_LOCAL_REL
                    if live_local.is_dir():
                        shutil.copytree(live_local, tmp_db / 'local', symlinks=True)
                    else:
                        (tmp_db / 'local').mkdir(mode=dir_mode)

                    need_sync = True
                    if cached:
                        expected_meta = _sync_cache_provenance(manifest)
                        cached_sync = cache_dir / 'sync-cache'
                        cached_meta_path = cache_dir / 'sync-meta.json'
                        stored_meta = None
                        try:
                            stored_meta = read(cached_meta_path)
                        except (Failure, OSError):
                            stored_meta = None
                        if (cached_sync.is_dir() and not cached_sync.is_symlink()
                                and stored_meta == expected_meta
                                and _verify_sync_dir_against_manifest(
                                    cached_sync, manifest,
                                )):
                            shutil.copytree(cached_sync, tmp_db / 'sync', symlinks=True)
                            if _verify_sync_dir_against_manifest(tmp_db / 'sync', manifest):
                                need_sync = False
                            else:
                                shutil.rmtree(tmp_db / 'sync', ignore_errors=True)

                    if need_sync:
                        sync_dir = tmp_db / 'sync'
                        sync_dir.mkdir(mode=dir_mode, exist_ok=True)
                        os.chmod(sync_dir, dir_mode)
                        pacman_conf = self.live_root / 'etc/pacman.conf'
                        if is_root:
                            sync_args = ['pacman', '--logfile', '/dev/null']
                        elif isinstance(self.run, Runner) and shutil.which('fakeroot') is None:
                            pacman_error = (
                                'fakeroot is required to check Arch updates without '
                                'administrator privileges.'
                            )
                            sync_args = []
                        else:
                            sync_args = [
                                'fakeroot', '--', 'pacman',
                                '--disable-sandbox', '--logfile', '/dev/null',
                            ]

                        if sync_args and pacman_conf.is_file():
                            conf_text = pacman_conf.read_text(encoding='utf-8', errors='replace')
                            repo_url = (
                                manifest.get('repoUrl')
                                if isinstance(manifest, dict) and manifest.get('repoUrl')
                                else None
                            )
                            mirror_path: str | None = None
                            if isinstance(manifest, dict):
                                tested_snapshot = manifest.get('testedSnapshotUrl')
                                if (isinstance(tested_snapshot, str)
                                        and tested_snapshot.startswith('https://')):
                                    tmp_mirror = tmp_path / 'mirrorlist'
                                    tmp_mirror.write_text(
                                        f'Server = {tested_snapshot}\n', encoding='utf-8',
                                    )
                                    os.chmod(tmp_mirror, 0o644)
                                    mirror_path = str(tmp_mirror)
                            rendered = _render_check_pacman_conf(
                                conf_text,
                                repo_url=repo_url,
                                mirror_path=mirror_path,
                                strip_download_user=not is_root,
                            )
                            tmp_conf = tmp_path / 'pacman.conf'
                            tmp_conf.write_text(rendered, encoding='utf-8')
                            os.chmod(tmp_conf, 0o644)
                            sync_args.extend(['--config', str(tmp_conf)])

                        if sync_args:
                            sync_args.extend(['--dbpath', str(tmp_db), '-Sy', '--noconfirm'])
                            try:
                                self.run(*sync_args, timeout=180)
                            except (CommandFailure, Failure, OSError) as error:
                                pacman_error = str(error)

                        if not pacman_error and isinstance(manifest, dict):
                            has_db = (sync_dir / 'cybexos.db').is_file()
                            if has_db or isinstance(self.run, Runner):
                                if not _verify_sync_dir_against_manifest(sync_dir, manifest):
                                    pacman_error = (
                                        '[cybexos] repository database does not match its signed '
                                        'manifest hash.'
                                    )
                                else:
                                    with contextlib.suppress(OSError, Failure):
                                        dest_cache = cache_dir / 'sync-cache'
                                        tmp_cache = cache_dir / f'.sync-cache-{os.getpid()}'
                                        meta_path = cache_dir / 'sync-meta.json'
                                        shutil.rmtree(tmp_cache, ignore_errors=True)
                                        shutil.copytree(sync_dir, tmp_cache, symlinks=True)
                                        meta_path.unlink(missing_ok=True)
                                        shutil.rmtree(dest_cache, ignore_errors=True)
                                        tmp_cache.rename(dest_cache)
                                        atomic(
                                            meta_path, _sync_cache_provenance(manifest), 0o644,
                                        )

                    if not pacman_error:
                        try:
                            qu_out = self.run('pacman', '--dbpath', str(tmp_db), '-Qu', timeout=60)
                        except CommandFailure as error:
                            # pacman -Qu exits 1 when there are no upgrades available.
                            if error.returncode == 1:
                                qu_out = ''
                            else:
                                pacman_error = str(error)
                                qu_out = ''
                        except (Failure, OSError) as error:
                            pacman_error = str(error)
                            qu_out = ''
                        for line in qu_out.splitlines():
                            match = re.fullmatch(r'(\S+)\s+(\S+)\s+->\s+(\S+)', line.strip())
                            if match:
                                pending_upgrades.append({
                                    'name': match.group(1),
                                    'before': match.group(2),
                                    'after': match.group(3),
                                    'kind': 'updated',
                                })

        snapshot_id = _manifest_snapshot_label(manifest)
        manifest_ver = _manifest_cybexos_version(manifest) or installed_cybexos
        cybex_pkg_upgrade = next(
            (u for u in pending_upgrades if u['name'] in ('cybexos-system', 'cybexos-desktop')),
            None,
        )
        cybex_available = (
            cybex_pkg_upgrade is not None
            or (
                bool(manifest_ver)
                and bool(installed_cybexos)
                and manifest_ver != installed_cybexos
            )
        )

        # Build highlights matching NixOS SoftwareUpdate JSON shape.
        before_comp = arch_software.build_components_manifest(
            self.live_root, cybexos_version=installed_cybexos,
        )['components']
        after_comp = dict(before_comp)
        upgrade_map = {u['name']: u['after'] for u in pending_upgrades}
        for comp_id, pkg_names in arch_software.COMPONENT_PACMAN_PACKAGES.items():
            for pkg in pkg_names:
                if pkg in upgrade_map:
                    after_comp[comp_id] = upgrade_map[pkg]
                    break
        if cybex_available and manifest_ver:
            after_comp['cybexos'] = manifest_ver
        if snapshot_id and pending_upgrades:
            after_comp['arch'] = snapshot_id

        comp_rows = [
            {'id': comp, 'before': before_comp.get(comp), 'after': after_comp.get(comp)}
            for comp in review.COMPONENTS
            if before_comp.get(comp) != after_comp.get(comp) and after_comp.get(comp) is not None
        ]
        comp_pkg_names = {
            p
            for row in comp_rows
            for p in arch_software.COMPONENT_PACMAN_PACKAGES.get(row['id'], ())
        }
        apps_rows = []
        tools_rows = []
        for u in pending_upgrades:
            if u['name'] in comp_pkg_names:
                continue
            meta = installed_db.get(u['name']) or {}
            pkg_apps = meta.get('apps') or []
            if pkg_apps:
                apps_rows.append(u | {'title': pkg_apps[0]['name'], 'icon': pkg_apps[0]['icon']})
            elif meta.get('explicit'):
                tools_rows.append(u)
        shown = (
            comp_pkg_names
            | {r['name'] for r in apps_rows}
            | {r['name'] for r in tools_rows}
        )
        packages = [u for u in pending_upgrades if u['name'] not in shown]
        highlights = {
            'schema': 1,
            'components': comp_rows,
            'apps': apps_rows,
            'tools': tools_rows,
            'packages': packages,
            'background': len(packages),
            'rebuilt': 0,
            'sizeChange': 0,
        }

        selected_channel = self._selected_channel()

        if pacman_error:
            arch_state: dict[str, Any] = {'state': 'unavailable', 'error': pacman_error, 'count': 0}
        elif hold:
            arch_state = {
                'state': 'held',
                'reason': hold['reason'],
                'snapshot': snapshot_id,
                'count': len(pending_upgrades),
                'packages': pending_upgrades,
            }
        elif pending_upgrades:
            arch_state = {
                'state': 'available',
                'available': snapshot_id or f'{len(pending_upgrades)}-packages',
                'count': len(pending_upgrades),
                'packages': pending_upgrades,
            }
        else:
            arch_state = {'state': 'current', 'count': 0, 'packages': []}

        if manifest_error:
            cybex_state: dict[str, Any] = {
                'state': 'unavailable',
                'installed': installed_cybexos,
                'channel': selected_channel,
                'error': manifest_error,
            }
        else:
            cybex_state = {
                'state': 'available' if cybex_available else 'current',
                'installed': installed_cybexos,
                'available': manifest_ver,
                'channel': selected_channel,
                'notes': str((manifest or {}).get('notes') or ''),
                'releases': [],
            }

        target_payload = {
            'installed': installed_digest,
            'snapshot': snapshot_id,
            'upgrades': [
                (u['name'], u['after'])
                for u in sorted(pending_upgrades, key=lambda x: x['name'])
            ],
            'firmware': device_fw.get('devices') or [],
        }
        target_id = hashlib.sha256(
            json.dumps(target_payload, sort_keys=True).encode('utf-8'),
        ).hexdigest()

        return {
            'base': 'arch',
            'arch': arch_state,
            'upstream': arch_state,
            'cybexos': cybex_state,
            'apps': {'state': 'current', 'updates': []},
            'firmware': device_fw,
            'highlights': highlights,
            'hold': hold,
            'scope': 'both' if (pending_upgrades or cybex_available) else (
                'firmware' if device_fw.get('state') == 'available' else ''
            ),
            'targetIdentity': target_id,
            'installedIdentity': installed_digest,
            'checkedAt': float(self.now()),
        }

    # ---- Transactional staging ----------------------------------------------

    def stage_update(
        self,
        scope: str = 'both',
        *,
        request_id: str | None = None,
        worker_unit: str | None = None,
        software: dict[str, Any] | None = None,
        add_packages: list[str] | None = None,
        add_vendor: list[str] | None = None,
        remove_packages: list[str] | None = None,
        machine_override: dict[str, Any] | None = None,
        conflict_resolution: str | None = None,
        **kwargs: Any,
    ) -> dict[str, Any]:
        """Stage a full transactional Arch update into a fresh Btrfs `@roots/<txn>` snapshot."""
        if scope not in SCOPES:
            raise Failure('Select upstream, cybexos, both, apps, firmware, or local.')
        if conflict_resolution is not None and conflict_resolution not in CONFLICT_RESOLUTIONS:
            raise Failure("Invalid /etc conflict resolution; choose 'keep-mine' or 'take-new'.")

        self._ensure_state_dirs()
        default_prefix = 'cybexos-software' if software is not None else 'cybexos-update'
        with (
            self._with_request_context(
                request_id, worker_unit=worker_unit, default_prefix=default_prefix,
            ),
            locked(self.state / 'operation.lock'),
        ):
            if self.pending_path.exists() or self.pending_path.is_symlink():
                raise Failure(
                    'A deployment awaits boot confirmation or recovery. '
                    'Confirm it or roll it back before staging another.'
                )
            if self.boot_journal_path.exists() or self.boot_journal_path.is_symlink():
                raise Failure(
                    'An unrecovered boot journal is present. '
                    'Run recovery before staging a new deployment.'
                )
            if self.status_path.exists() or self.status_path.is_symlink():
                try:
                    current_status_doc = read(self.status_path)
                except (Failure, OSError) as error:
                    raise Failure(
                        'Update status record is unreadable; complete recovery '
                        '(`sudo cybexos-admin recover`) before staging a new deployment.'
                    ) from error
                if not isinstance(current_status_doc, dict):
                    raise Failure(
                        'Update status record is unreadable; complete recovery '
                        '(`sudo cybexos-admin recover`) before staging a new deployment.'
                    )
                if current_status_doc.get('state') == 'recovery-failed':
                    raise Failure(
                        'System update recovery has not been verified yet. '
                        'Complete recovery (`sudo cybexos-admin recover`) before staging a new deployment.'
                    )
            self._supersede_previous_preview()
            self._clear_etc_conflicts()
            identifier = uuid.uuid4().hex
            tx_dir = self.tx(identifier)
            tx_dir.mkdir(mode=0o700)
            kind = (
                'software' if software is not None
                else ('update' if scope != 'local' else 'configuration')
            )
            self.status(
                transaction=identifier,
                state='discovering',
                scope=scope,
                changeKind=kind,
                requestId=request_id,
                phase='Checking signed manifest, disk space and package state',
                error='',
                hold=None,
                rebuildHold=None,
            )
            # Clear any stale marker belonging to an older ready preview now that we are re-staging.
            self.stale_path.unlink(missing_ok=True)

            old_log = getattr(self.run, 'log', None)
            if hasattr(self.run, 'log'):
                self.run.log = tx_dir / 'build.log'

            selected_channel = self._selected_channel()
            effective_add = list(add_packages or [])
            explicit_remove = list(remove_packages or [])
            remove_features: list[str] = []
            effective_remove = list(explicit_remove)
            validated_override: dict[str, Any] | None = None
            target_cfg: dict[str, Any] | None = None
            next_managed_features: list[str] | None = None

            try:
                if scope != 'firmware':
                    live_machine_raw = read(self.live_root / 'etc/cybexos/machine.json')
                    if machine_override is not None or isinstance(live_machine_raw, dict):
                        profiles_doc = machine.load_hardware_profiles(root=self.live_root)
                        current_cfg = (
                            machine.validate_machine_config(
                                live_machine_raw, profiles_doc=profiles_doc,
                            )
                            if isinstance(live_machine_raw, dict)
                            else None
                        )
                        if machine_override is not None:
                            validated_override = machine.validate_machine_config(
                                machine_override, profiles_doc=profiles_doc,
                            )
                            target_cfg = validated_override
                        else:
                            target_cfg = current_cfg
                        if target_cfg is not None:
                            installed_live = set(arch_software.read_local_db(self.live_root))
                            managed_now = self._read_managed_features()
                            selected_sw = set(
                                arch_software.read_selected(self.selected_software_path)
                            )
                            feat_add, feat_remove, next_managed_features = (
                                machine.reconcile_feature_packages(
                                    target_cfg,
                                    current_cfg=(
                                        current_cfg if machine_override is not None else None
                                    ),
                                    installed=installed_live,
                                    managed=managed_now,
                                    selected_software=selected_sw,
                                    profiles_doc=profiles_doc,
                                )
                            )
                            for pkg in feat_add:
                                if pkg not in effective_add and pkg not in effective_remove:
                                    effective_add.append(pkg)
                            for pkg in feat_remove:
                                if pkg not in effective_remove and pkg not in effective_add:
                                    remove_features.append(pkg)
                                    effective_remove.append(pkg)

                vendors = list(add_vendor or [])
                needs_repo_sync = (
                    scope != 'local'
                    or bool(effective_add)
                    or bool(effective_remove)
                    or bool(add_vendor)
                )

                device_fw = (
                    firmware.discover(self.run)
                    if kind == 'update' and scope != 'apps' else None
                )
                if scope == 'firmware':
                    return self._stage_firmware(identifier, tx_dir, kind, device_fw)

                # 1. Whenever syncing repos (including local software/feature changes), ALWAYS
                #    verify the signed Arch manifest + canary hold record; fail closed if held.
                manifest: dict[str, Any] | None = None
                if needs_repo_sync:
                    try:
                        manifest = self._fetch_manifest(max_age=0, strict_persist=True)
                    except trust.ArchHoldStaleFailure as error:
                        hold = {'active': True, 'reason': str(error), 'stale': True}
                        self._conclude(identifier, 'held')
                        self.status(
                            state='held',
                            phase=(
                                'Updates are temporarily paused while the canary safety check '
                                'refreshes.'
                            ),
                            error=str(error),
                            hold=hold,
                            reviewToken=None,
                        )
                        raise ManifestHold(str(error)) from error
                    if not isinstance(manifest, dict):
                        raise Failure('Signed Arch manifest is missing; staging refused.')
                    hold = parse_hold(manifest)
                    if hold is not None:
                        self._conclude(identifier, 'held')
                        self.status(
                            state='held',
                            phase='Updates are temporarily paused while an issue is investigated.',
                            error=hold['reason'],
                            hold=hold,
                            reviewToken=None,
                        )
                        raise ManifestHold(hold['reason'], _manifest_snapshot_label(manifest))

                # 2. Check Btrfs data + metadata + ESP free space BEFORE cloning.
                self._check_space()

                # 3. Record live baseline state & resolve single pinned mirror when syncing.
                active_id = self.active_root_id()
                baseline_pacman = arch_software.pacman_local_digest(self.live_root)
                pinned_mirror = ''
                if needs_repo_sync:
                    tested_snapshot = (
                        manifest.get('testedSnapshotUrl') if isinstance(manifest, dict) else None
                    )
                    if isinstance(tested_snapshot, str) and tested_snapshot.startswith('https://'):
                        pinned_mirror = tested_snapshot
                    else:
                        pinned_mirror = select_pinned_mirror(self.mirrorlist)

                with self._roots_context() as roots_dir:
                    active_snap_path = roots_dir / active_id
                    if not active_snap_path.is_dir():
                        raise Failure(
                            f'Active root snapshot "{active_id}" was not found under {roots_dir}. '
                            'Refusing to create a nested snapshot inside /.'
                        )
                    base_snap_id = f'{identifier}-base'
                    base_snap_path = roots_dir / base_snap_id
                    candidate_path = roots_dir / identifier

                    try:
                        # Record durable intent BEFORE creating any Btrfs snapshot so crashes
                        # leave an auditable record for maintenance cleanup.
                        atomic(tx_dir / 'intent.json', {
                            'schema': 1,
                            'id': identifier,
                            'snapshotId': identifier,
                            'previousSnapshotId': active_id,
                            'baseSnapshotId': base_snap_id,
                            'createdAt': int(self.now()),
                        })

                        # Create a fresh per-transaction read-only base snapshot from active root
                        # so live /etc edits made BEFORE staging never falsely conflict.
                        btrfs.snapshot(
                            active_snap_path, base_snap_path, readonly=True, run=self.run,
                        )

                        # Create writable candidate snapshot from active root.
                        self.status(
                            state='building',
                            phase=(
                                'Creating candidate root snapshot and synchronizing packages'
                                if needs_repo_sync
                                else 'Creating candidate root snapshot and reconciling settings'
                            ),
                        )
                        btrfs.snapshot(
                            active_snap_path, candidate_path, readonly=False, run=self.run,
                        )

                        # Keep DKMS state inside the root subvolume before pacman hooks can run,
                        # unless dkms is not yet installed (a pre-existing symlink would conflict
                        # with a first-time dkms installation; apply_machine_config links it after).
                        if 'dkms' in arch_software.read_local_db(candidate_path):
                            with _public_umask(0o022):
                                machine.ensure_dkms_symlink(candidate_path)

                        repo_db_sha = ''
                        if needs_repo_sync:
                            assert isinstance(manifest, dict)
                            repo_url = str(manifest.get('repoUrl') or '')
                            if not repo_url:
                                raise Failure('Signed Arch manifest is missing repoUrl.')
                            cand_pacman = candidate_path / 'etc/pacman.conf'
                            if target_cfg is not None:
                                cfg_for_pin = dict(target_cfg)
                                cfg_for_pin['cybexosRepoUrl'] = repo_url
                                base_pacman_conf = machine.render_pacman_conf(cfg_for_pin)
                            elif cand_pacman.is_file():
                                base_pacman_conf = cand_pacman.read_text(
                                    encoding='utf-8', errors='replace',
                                )
                            else:
                                raw_machine = read(candidate_path / 'etc/cybexos/machine.json')
                                if isinstance(raw_machine, dict):
                                    cfg_for_pin = machine.validate_machine_config(raw_machine)
                                    cfg_for_pin['cybexosRepoUrl'] = repo_url
                                    base_pacman_conf = machine.render_pacman_conf(cfg_for_pin)
                                else:
                                    base_pacman_conf = _pin_cybexos_repo_url('', repo_url)
                            staging_mirrorlist = (
                                '# Pinned single mirror for Cybex OS transactional stage.\n'
                                f'Server = {pinned_mirror}\n'
                            )
                            staging_pacman_conf = _render_staging_pacman_conf(
                                base_pacman_conf, repo_url, STAGING_MIRRORLIST,
                            )
                            staging_tmp_files = {
                                'cybexos-pacman.conf': staging_pacman_conf,
                                'cybexos-mirrorlist': staging_mirrorlist,
                            }

                            # 4. Run transactional pacman inside isolated namespace using temp conf
                            #    (candidate/etc/pacman.d/mirrorlist is NEVER collapsed to 1 mirror).
                            self._run_in_candidate(
                                candidate_path,
                                ['pacman', '--config', STAGING_PACMAN_CONF, '-Syy', '--noconfirm'],
                                tmp_files=staging_tmp_files,
                            )
                            repo_db_sha = verify_cybexos_repo_db(candidate_path, manifest)

                            # Keyring FIRST so packages signed by new keys verify cleanly.
                            self._run_in_candidate(
                                candidate_path,
                                [
                                    'pacman', '--config', STAGING_PACMAN_CONF,
                                    '-S', '--needed', '--noconfirm', *KEYRING_PACKAGES,
                                ],
                                tmp_files=staging_tmp_files,
                            )

                            # Full transactional upgrade (+ non-conflicting provider pins + adds).
                            upgrade_cmd = [
                                'pacman', '--config', STAGING_PACMAN_CONF, '-Su', '--noconfirm',
                            ]
                            needed_pins = _needed_provider_pins(candidate_path, self.provider_pins)
                            targets = needed_pins + [
                                pkg for pkg in effective_add if pkg not in needed_pins
                            ]
                            if targets:
                                upgrade_cmd.extend(['--needed', *targets])
                            self._run_in_candidate(
                                candidate_path, upgrade_cmd, tmp_files=staging_tmp_files,
                            )

                            if effective_remove:
                                safe_remove_features, kept_for_deps = _filter_removable_packages(
                                    candidate_path,
                                    remove_features,
                                    also_removing=explicit_remove,
                                )
                                if kept_for_deps and next_managed_features is not None:
                                    kept_set = set(kept_for_deps)
                                    next_managed_features = [
                                        pkg for pkg in next_managed_features
                                        if pkg not in kept_set
                                    ]
                                final_remove = list(explicit_remove) + [
                                    pkg for pkg in safe_remove_features
                                    if pkg not in explicit_remove
                                ]
                                if final_remove:
                                    self._run_in_candidate(
                                        candidate_path,
                                        [
                                            'pacman', '--config', STAGING_PACMAN_CONF,
                                            '-Rs', '--noconfirm', *final_remove,
                                        ],
                                        tmp_files=staging_tmp_files,
                                    )

                            for app in arch_software.vendor_upgrades(candidate_path):
                                if app not in vendors:
                                    vendors.append(app)
                            if vendors:
                                self._run_vendor_install(
                                    candidate_path,
                                    vendors,
                                    tmp_files=staging_tmp_files,
                                )

                        # 5. Persist verified repoUrl into machine.json and reconcile config.
                        with _public_umask(0o022):
                            if machine_override is not None:
                                machine_doc: dict[str, Any] = dict(machine_override)
                                if isinstance(manifest, dict) and manifest.get('repoUrl'):
                                    machine_doc['cybexosRepoUrl'] = manifest['repoUrl']
                                atomic(
                                    candidate_path / 'etc/cybexos/machine.json',
                                    machine_doc,
                                    0o644,
                                )
                            elif isinstance(manifest, dict) and manifest.get('repoUrl'):
                                existing_machine = read(
                                    candidate_path / 'etc/cybexos/machine.json'
                                )
                                if isinstance(existing_machine, dict):
                                    updated_machine = dict(existing_machine)
                                    updated_machine['cybexosRepoUrl'] = manifest['repoUrl']
                                    atomic(
                                        candidate_path / 'etc/cybexos/machine.json',
                                        updated_machine,
                                        0o644,
                                    )
                            locale_gen_path = candidate_path / 'etc/locale.gen'
                            before_locale_gen = (
                                locale_gen_path.read_bytes()
                                if locale_gen_path.is_file() and not locale_gen_path.is_symlink()
                                else None
                            )
                            machine_result = machine.apply_machine_config(
                                candidate_path,
                                repo_url=(
                                    str(manifest['repoUrl'])
                                    if isinstance(manifest, dict) and manifest.get('repoUrl')
                                    else None
                                ),
                            )
                            after_locale_gen = (
                                locale_gen_path.read_bytes()
                                if locale_gen_path.is_file() and not locale_gen_path.is_symlink()
                                else None
                            )
                            cand_profiles_doc = machine.load_hardware_profiles(root=candidate_path)
                            staged_machine_cfg = machine.validate_machine_config(
                                read(candidate_path / 'etc/cybexos/machine.json'),
                                profiles_doc=cand_profiles_doc,
                            )
                            staged_desired_packages = machine.desired_system_packages(
                                staged_machine_cfg, profiles_doc=cand_profiles_doc,
                            )
                            staged_pkg_hardware = _package_affecting_hardware(
                                staged_machine_cfg, profiles_doc=cand_profiles_doc,
                            )

                        if after_locale_gen != before_locale_gen:
                            self._regenerate_candidate_locales(
                                candidate_path,
                                state='building',
                                phase='Generating candidate locales',
                            )

                        # 5a. Strictly verify stock Arch kernel tree BEFORE DKMS or initramfs!
                        kver = verify_arch_kernel_tree(candidate_path, run=self.run)

                        # 5b. Build out-of-tree DKMS modules inside candidate before mkinitcpio
                        #     and cybexos-dkms-check whenever /usr/src/*/dkms.conf exists.
                        if _candidate_has_dkms_sources(candidate_path):
                            self.status(
                                state='building',
                                phase=f'Building DKMS kernel modules for {kver}',
                            )
                            self._run_in_candidate(
                                candidate_path, ['dkms', 'autoinstall', '-k', kver],
                            )

                        # 6. Rebuild initramfs inside candidate (never mounts host /efi).
                        self.status(
                            state='building',
                            phase='Rebuilding initramfs and desktop caches',
                        )
                        self._run_in_candidate(candidate_path, ['mkinitcpio', '-p', 'linux'])

                        # 7. Run .qmlc/.jsc QML compilation hook inside candidate when present.
                        for qml_rel in QMLC_COMPILE_PATHS:
                            if (candidate_path / qml_rel.lstrip('/')).is_file():
                                self._run_in_candidate(candidate_path, [qml_rel])
                                break

                        # 8. Candidate verifications (all fail-closed!).
                        self.status(
                            state='validating',
                            phase='Verifying stock kernel, DKMS modules and desktop compatibility',
                        )
                        kernel_release = verify_stock_kernel(candidate_path, run=self.run)
                        self._run_dkms_check(candidate_path, kernel_release)
                        dkms_out = self._query_candidate_dkms(candidate_path)
                        dkms_built = verify_dkms_modules(
                            candidate_path, kernel_release, dkms_output=dkms_out,
                        )
                        titlebar_info = verify_titlebars_build_id(candidate_path)

                        # Desktop compositor check inside isolated candidate sandbox.
                        self._run_desktop_check(candidate_path, tx_dir)

                        # 9. Generate candidate components.json, software-selected.json & software.json.
                        snapshot_label = _manifest_snapshot_label(manifest)
                        cybex_ver = (
                            str(
                                (read(candidate_path / 'etc/cybexos/release.json', {}) or {})
                                .get('version') or ''
                            )
                            or _manifest_cybexos_version(manifest)
                        )
                        cand_components = arch_software.build_components_manifest(
                            candidate_path, snapshot_label=snapshot_label,
                            cybexos_version=cybex_ver,
                        )
                        desired_pkgs = (
                            software['packages']
                            if isinstance(software, dict) and 'packages' in software else None
                        )
                        cand_selected = (
                            arch_software.validate_package_names(desired_pkgs)
                            if desired_pkgs is not None
                            else arch_software.read_selected(self.selected_software_path)
                        )
                        with _public_umask(0o022):
                            atomic(
                                candidate_path / 'etc/cybexos/components.json',
                                cand_components,
                                0o644,
                            )
                            if next_managed_features is not None:
                                machine.write_managed_features(
                                    next_managed_features,
                                    candidate_path / machine.MANAGED_FEATURES_REL,
                                )
                            arch_software.write_selected(
                                cand_selected,
                                candidate_path / arch_software.ROOT_SELECTED_REL,
                            )
                            cand_software = arch_software.build_software_inventory(
                                candidate_path,
                                selected_path=candidate_path / arch_software.ROOT_SELECTED_REL,
                                desired=cand_selected,
                            )
                            atomic(
                                candidate_path / 'etc/cybexos/software.json',
                                cand_software,
                                0o644,
                            )

                        # 10. Compute package diff, highlights, and freeze review token.
                        live_db = arch_software.read_local_db(self.live_root)
                        cand_db = arch_software.read_local_db(candidate_path)
                        live_software = arch_software.build_software_inventory(
                            self.live_root, selected_path=self.selected_software_path,
                        )
                        live_components = arch_software.build_components_manifest(
                            self.live_root,
                        )['components']
                        package_changes = review.compare(
                            json.dumps(live_software),
                            json.dumps(cand_software),
                            base='arch',
                        )
                        highlights = arch_software.build_staged_highlights(
                            package_changes,
                            live_components,
                            cand_components['components'],
                            live_db,
                            cand_db,
                        )
                        sync_digest = self._sync_db_digest(candidate_path)
                        token_material = (
                            identifier
                            + '|' + sync_digest
                            + '|' + baseline_pacman
                            + '|' + review.identity(package_changes)
                            + '|' + review.identity(highlights)
                            + '|' + review.identity(device_fw)
                        )
                        review_token = hashlib.sha256(token_material.encode('utf-8')).hexdigest()

                        created_at = int(self.now())
                        record = {
                            'schema': 1,
                            'id': identifier,
                            'base': 'arch',
                            'scope': scope,
                            'channel': selected_channel,
                            'changeKind': kind,
                            'requestId': request_id,
                            'snapshotId': identifier,
                            'previousSnapshotId': active_id,
                            'baseSnapshotId': base_snap_id,
                            'createdAt': created_at,
                            'mirror': pinned_mirror,
                            'manifestSnapshot': snapshot_label,
                            'manifestSerial': (
                                manifest['serial'] if isinstance(manifest, dict) else None
                            ),
                            'manifestRepoUrl': (
                                manifest['repoUrl'] if isinstance(manifest, dict) else ''
                            ),
                            'manifestExpiresAt': (
                                manifest['expiresAt'] if isinstance(manifest, dict) else ''
                            ),
                            'testedSnapshotUrl': (
                                manifest.get('testedSnapshotUrl')
                                if isinstance(manifest, dict) else None
                            ),
                            'repoDbSha256': repo_db_sha,
                            'syncDigest': sync_digest,
                            'baselinePacmanDigest': baseline_pacman,
                            'kernelVersion': kernel_release,
                            'cybexosVersion': cybex_ver,
                            'dkmsModules': dkms_built,
                            'titlebars': titlebar_info,
                            'kernelParams': machine_result['kernelParams'],
                            'machineDigest': machine_result['configDigest'],
                            'machineOverride': machine_override is not None,
                            'desiredFeaturePackages': staged_desired_packages,
                            'packageAffectingHardware': staged_pkg_hardware,
                            'managedFeatures': next_managed_features,
                            'conflictResolution': conflict_resolution,
                            'software': software,
                            'vendorInstalled': vendors,
                            'packageChanges': package_changes,
                            'highlights': highlights,
                            'firmware': device_fw,
                            'reviewToken': review_token,
                            'restartRequired': True,
                        }
                        atomic(tx_dir / 'deployment.json', record)
                        self.status(
                            state='ready',
                            phase='Staged and verified; review changes before applying',
                            stagedAt=created_at,
                            packageChanges=package_changes,
                            highlights=highlights,
                            firmware=device_fw,
                            reviewToken=review_token,
                            installedVersion=str(
                                (read(self.release, {}) or {}).get('version') or ''
                            ),
                            availableVersion=cybex_ver,
                            notes=str((manifest or {}).get('notes') or ''),
                            inputs=(
                                {'arch': {'snapshot': snapshot_label}}
                                if snapshot_label else {}
                            ),
                            software=software,
                            restartRequired=True,
                            restart='Restart required to boot into the updated system snapshot.',
                        )
                        return record
                    except BaseException:
                        self._cleanup_failed_candidate(candidate_path, active_id)
                        self._cleanup_failed_candidate(base_snap_path, active_id)
                        raise

            except RebuildHold as hold_err:
                self._conclude(identifier, 'rebuild-hold')
                self.status(
                    state='held',
                    phase='Waiting for Cybex OS titlebars plugin rebuild to match Hyprland.',
                    error=str(hold_err),
                    rebuildHold={
                        'active': True,
                        'reason': str(hold_err),
                        'hyprlandBuildId': hold_err.hyprland_build_id,
                        'pluginBuildId': hold_err.plugin_build_id,
                    },
                    reviewToken=None,
                )
                raise
            except ManifestHold:
                raise
            except BaseException as error:
                self._conclude(identifier, 'failed')
                self.status(
                    state='failed',
                    phase='Staging failed; running system was not changed',
                    error=str(error),
                    reviewToken=None,
                )
                raise
            finally:
                if hasattr(self.run, 'log'):
                    self.run.log = old_log

    def _stage_firmware(
        self,
        identifier: str,
        tx_dir: Path,
        kind: str,
        device_fw: dict[str, Any] | None,
    ) -> dict[str, Any]:
        if not device_fw or device_fw.get('state') != 'available':
            raise Failure(
                (device_fw or {}).get('error')
                or 'No device firmware updates are available. Check again.'
            )
        token = hashlib.sha256(review.identity(device_fw).encode('utf-8')).hexdigest()
        record = {
            'schema': 1,
            'id': identifier,
            'base': 'arch',
            'scope': 'firmware',
            'changeKind': kind,
            'createdAt': int(self.now()),
            'firmware': device_fw,
            'packageChanges': [],
            'highlights': None,
            'reviewToken': token,
        }
        atomic(tx_dir / 'deployment.json', record)
        self.status(
            state='ready',
            phase='Device firmware ready for review',
            firmware=device_fw,
            packageChanges=[],
            reviewToken=token,
        )
        return record

    def _cleanup_failed_candidate(self, candidate_path: Path | None, active_id: str | None) -> None:
        if candidate_path is not None and candidate_path.exists():
            with contextlib.suppress(Failure, OSError):
                btrfs.delete_snapshot(candidate_path, active_id=active_id, run=self.run)

    def _run_in_candidate(
        self,
        candidate_path: Path,
        inner_cmd: list[str],
        *,
        tmp_files: dict[str, str] | None = None,
        bind_tmp_files: dict[str, str] | None = None,
    ) -> str:
        cmd = build_isolated_command(
            candidate_path,
            inner_cmd,
            pacman_cache=self.pacman_cache,
            mode=self.namespace_mode,
            tmp_files=tmp_files,
            bind_tmp_files=bind_tmp_files,
        )
        with _public_umask(0o022):
            return self.run(*cmd, timeout=3600)

    def _run_vendor_install(
        self,
        candidate_path: Path,
        vendor_ids: list[str],
        *,
        tmp_files: dict[str, str] | None = None,
    ) -> None:
        helper = next(
            (rel for rel in VENDOR_INSTALL_PATHS if (candidate_path / rel.lstrip('/')).is_file()),
            None,
        )
        if helper is None:
            raise Failure(
                'cybexos-vendor-install is missing from the candidate root; '
                f'cannot install vendor app(s): {", ".join(vendor_ids)}.'
            )
        bind_map = (
            {
                'cybexos-pacman.conf': 'etc/pacman.conf',
                'cybexos-mirrorlist': 'etc/pacman.d/mirrorlist',
            }
            if tmp_files
            else None
        )
        self._run_in_candidate(
            candidate_path,
            [helper, 'install', *vendor_ids, '--root', '/', '--cache', '/tmp/cybexos-vendor'],
            tmp_files=tmp_files,
            bind_tmp_files=bind_map,
        )

    def _run_dkms_check(self, candidate_path: Path, kernel_release: str) -> None:
        for helper in DKMS_CHECK_PATHS:
            if (candidate_path / helper.lstrip('/')).is_file():
                try:
                    self._run_in_candidate(
                        candidate_path, [helper, '--kernel', kernel_release],
                    )
                except CommandFailure as error:
                    raise Failure(
                        f'Out-of-tree DKMS verification failed for kernel {kernel_release} '
                        f'({helper}). Staging stopped; your running system was not changed.'
                    ) from error
                return

    def _query_candidate_dkms(self, candidate_path: Path) -> str:
        installed = arch_software.read_local_db(candidate_path)
        has_dkms = (
            any(name.endswith('-dkms') for name in installed)
            or _candidate_has_dkms_sources(candidate_path)
            or any(
                (candidate_path / rel).is_dir() and any((candidate_path / rel).iterdir())
                for rel in ('usr/lib/sysimage/dkms', 'var/lib/dkms')
            )
        )
        if not has_dkms:
            return ''
        return self._run_in_candidate(candidate_path, ['dkms', 'status'])

    def _run_desktop_check(self, candidate_path: Path, tx_dir: Path) -> None:
        if self._desktop_check_fn is not None:
            self._desktop_check_fn(candidate_path, tx_dir)
            return
        shared_desktop_check.verify_compositor(
            candidate_path, tx_dir, run=subprocess.run, base='arch',
        )

    @staticmethod
    def _sync_db_digest(candidate_path: Path) -> str:
        sync_dir = candidate_path / 'usr/lib/sysimage/pacman/sync'
        digest = hashlib.sha256()
        if sync_dir.is_dir():
            for db_file in sorted(sync_dir.glob('*.db')):
                if db_file.is_file():
                    digest.update(db_file.name.encode('utf-8'))
                    digest.update(b'\0')
                    digest.update(db_file.read_bytes())
                    digest.update(b'\0')
        return digest.hexdigest()

    # ---- Apply, confirm, rollback, discard, recover -------------------------

    @staticmethod
    def _affects_paths(
        paths_set: set[str],
        exact: frozenset[str],
        prefixes: tuple[str, ...],
    ) -> bool:
        return any(p in exact or any(p.startswith(pref) for pref in prefixes) for p in paths_set)

    @staticmethod
    def _machine_changed_on_live(base_path: Path, live_root: Path) -> bool:
        base_doc = read(base_path / 'etc/cybexos/machine.json')
        live_doc = read(live_root / 'etc/cybexos/machine.json')
        if not isinstance(base_doc, dict) or not isinstance(live_doc, dict):
            return base_doc != live_doc
        left = {k: v for k, v in base_doc.items() if k != 'cybexosRepoUrl'}
        right = {k: v for k, v in live_doc.items() if k != 'cybexosRepoUrl'}
        return left != right

    def _grub_runner(self) -> Any:
        return (
            self.run
            if (self.check_grub_script and self.grub_script_check is None
                and shutil.which('grub-script-check') is None)
            else None
        )

    def _sync_selected_from_active(self, active_id: str | None) -> None:
        if (active_id is not None and self._roots_dir_arg is not None
                and self._roots_dir_arg not in (btrfs.DEFAULT_ROOTS_DIR, btrfs.LEGACY_ROOTS_DIR)):
            active_root = self._roots_dir_arg / active_id
            if (active_root / arch_software.ROOT_SELECTED_REL).is_file():
                arch_software.sync_selected_from_root(active_root, self.selected_software_path)
                return
        arch_software.sync_selected_from_root(self.live_root, self.selected_software_path)

    def _read_managed_features(self) -> set[str] | None:
        state_managed = machine.read_managed_features(self.managed_features_path)
        if state_managed is not None:
            return state_managed
        return machine.read_managed_features(self.live_root / machine.MANAGED_FEATURES_REL)

    def _clear_etc_conflicts(self) -> None:
        self.conflicts_path.unlink(missing_ok=True)
        conflicts_dir = self.state / 'etc-conflicts'
        if conflicts_dir.is_symlink():
            conflicts_dir.unlink(missing_ok=True)
        elif conflicts_dir.is_dir():
            shutil.rmtree(conflicts_dir, ignore_errors=True)

    def _supersede_previous_preview(self) -> None:
        prev_status = read(self.status_path, {}) or {}
        if prev_status.get('state') not in ('ready', 'stale'):
            return
        prev_tx = prev_status.get('transaction')
        if not isinstance(prev_tx, str) or not TX_ID_RE.fullmatch(prev_tx):
            return
        prev_dir = self.tx(prev_tx)
        if not prev_dir.is_dir() or (prev_dir / 'good.json').exists():
            return
        ended_at = int(self.now())
        self._conclude(prev_tx, 'superseded')
        dep_path = prev_dir / 'deployment.json'
        prev_rec = read(dep_path)
        if isinstance(prev_rec, dict) and prev_rec.get('outcome') != 'superseded':
            atomic(dep_path, prev_rec | {'outcome': 'superseded', 'endedAt': ended_at})

    def _delete_tx_base_snapshot(
        self,
        record: dict[str, Any] | None,
        active_id: str | None,
    ) -> None:
        if not isinstance(record, dict):
            return
        snap_id = record.get('snapshotId')
        base_snap_id = record.get('baseSnapshotId')
        if (not isinstance(snap_id, str) or not isinstance(base_snap_id, str)
                or base_snap_id != f'{snap_id}-base'
                or not btrfs.ROOT_ID_RE.fullmatch(base_snap_id)):
            return
        with contextlib.suppress(Failure, OSError):
            with self._roots_context() as roots_dir:
                base_path = roots_dir / base_snap_id
                if base_path.exists() and not base_path.is_symlink():
                    # `<tx>-base` is only used during apply's 3-way /etc diff; after confirm
                    # or confirmed rollback it is safe to reclaim even when `snap_id == active_id`.
                    btrfs.delete_snapshot(
                        base_path,
                        active_id=None if snap_id == active_id else active_id,
                        run=self.run,
                    )

    def _preserve_corrupt_pending(self, raw_bytes: bytes) -> Path:
        ts = int(self.now())
        base_name = f'pending.json.corrupt.{ts}'
        corrupt_path = self.state / base_name
        seq = 1
        while corrupt_path.exists() or corrupt_path.is_symlink():
            corrupt_path = self.state / f'{base_name}.{seq}'
            seq += 1
        atomic(corrupt_path, raw_bytes, 0o600)
        legacy_path = self.state / 'pending.json.corrupt'
        if not legacy_path.exists() and not legacy_path.is_symlink():
            atomic(legacy_path, raw_bytes, 0o600)
        syncdir(self.state)
        return corrupt_path

    def _cleanup_efi_snapshot(self, snap_id: str, active_id: str | None) -> None:
        if not isinstance(snap_id, str) or not btrfs.ROOT_ID_RE.fullmatch(snap_id):
            return
        if active_id is not None and snap_id == active_id:
            return
        manifest_path = self.efi_dir / arch_boot.SNAPSHOTS_SUBDIR / f'{snap_id}.json'
        has_manifest = manifest_path.exists() or manifest_path.is_symlink()
        grub_cfg_path = self.efi_dir / arch_boot.GRUB_CFG_REL
        grub_refs_snap = False
        if grub_cfg_path.exists() or grub_cfg_path.is_symlink():
            # Propagate read errors rather than assuming no GRUB reference exists.
            grub_text = grub_cfg_path.read_text(encoding='utf-8', errors='replace')
            grub_refs_snap = bool(re.search(
                rf'--id\s+{re.escape(arch_boot.ENTRY_PREFIX + snap_id)}(?:\s|\{{|$)',
                grub_text,
            ))
        if not has_manifest and not grub_refs_snap:
            return
        # When grub.cfg already references `snap_id`, regenerate grub.cfg excluding `snap_id`
        # BEFORE unlinking its manifest so a transient GRUB error leaves the manifest intact
        # for retry. If grub.cfg never referenced `snap_id` (e.g., apply failed before writing
        # grub.cfg), remove the orphaned manifest directly.
        remaining = [
            snap for snap in arch_boot.load_snapshots(self.efi_dir)
            if snap.get('id') != snap_id
        ]
        if grub_refs_snap and remaining:
            arch_boot.generate_grub_cfg(
                self.efi_dir,
                remaining,
                default_id=active_id,
                check_script=self.check_grub_script,
                grub_script_check=self.grub_script_check,
                run=self._grub_runner(),
            )
        if has_manifest:
            arch_boot.remove_snapshot_manifest(self.efi_dir, snap_id)

    def _regenerate_candidate_locales(
        self,
        candidate_path: Path,
        *,
        state: str,
        phase: str,
    ) -> None:
        self.status(state=state, phase=phase)
        self._run_in_candidate(candidate_path, ['locale-gen'])
        configured_locale = self._configured_locale(candidate_path)
        if configured_locale:
            locale_out = self._run_in_candidate(candidate_path, ['locale', '-a'])
            available_locales = {
                _normalize_locale(line)
                for line in locale_out.splitlines()
                if line.strip()
            }
            if _normalize_locale(configured_locale) not in available_locales:
                raise Failure(
                    f'Configured locale "{configured_locale}" is missing after '
                    'locale-gen in the candidate root.'
                )

    def _sync_managed_features_from_active(self, active_id: str | None) -> None:
        target_root = self.live_root
        if (active_id is not None and self._roots_dir_arg is not None
                and self._roots_dir_arg not in (btrfs.DEFAULT_ROOTS_DIR, btrfs.LEGACY_ROOTS_DIR)):
            candidate_active = self._roots_dir_arg / active_id
            if candidate_active.is_dir():
                target_root = candidate_active
        restored = machine.sync_managed_features_from_root(target_root, self.managed_features_path)
        if restored is not None:
            return
        if target_root != self.live_root:
            restored = machine.sync_managed_features_from_root(
                self.live_root, self.managed_features_path,
            )
            if restored is not None:
                return
        # Fallback for an older root (e.g. pre-seeded root 1) without managed-features.json:
        # derive owned feature/hardware packages from that root's machine.json and installed DB.
        with contextlib.suppress(Failure, OSError):
            raw_machine = read(target_root / 'etc/cybexos/machine.json')
            if isinstance(raw_machine, dict):
                profiles_doc = machine.load_hardware_profiles(root=target_root)
                desired = set(machine.desired_system_packages(raw_machine, profiles_doc=profiles_doc))
                installed = set(arch_software.read_local_db(target_root))
                if installed:
                    machine.write_managed_features(
                        sorted(desired & installed), self.managed_features_path,
                    )

    @staticmethod
    def _configured_locale(root: Path) -> str:
        locale_conf = root / 'etc/locale.conf'
        if locale_conf.is_file() and not locale_conf.is_symlink():
            for raw in locale_conf.read_text(encoding='utf-8', errors='replace').splitlines():
                line = raw.strip()
                if line.startswith('LANG='):
                    val = line.split('=', 1)[1].strip().strip('"').strip("'")
                    if val:
                        return val
        doc = read(root / 'etc/cybexos/machine.json')
        if isinstance(doc, dict) and isinstance(doc.get('locale'), str) and doc['locale'].strip():
            return doc['locale'].strip()
        return ''

    def _default_manual_recovery_guidance(self) -> str:
        return (
            'Password changes remain locked until GRUB and active root are verified. '
            'Inspect `findmnt -n -o SOURCE /` and '
            '`grub-editenv /efi/EFI/CybexOS/grubenv list`, verify `saved_entry` matches '
            'the running root and `next_entry` is empty, keep any '
            '`/var/lib/cybexos/pending.json.corrupt*` copy, then move '
            f'{self.pending_path} (and {self.boot_journal_path} if present) aside under '
            'unique timestamped backup names, then run `sudo cybexos-admin recover` to verify '
            'GRUB and clear recovery-failed.'
        )

    def _lock_pending_recovery_failed(
        self,
        pending: Any,
        *,
        phase: str,
        error: str,
        recovery: str | None = None,
        extra: dict[str, Any] | None = None,
        boot_armed: bool = False,
    ) -> dict[str, Any]:
        base = dict(pending) if isinstance(pending, dict) else {'schema': 1}
        existing_guidance = ''
        if (isinstance(pending, dict)
                and (pending.get('guard') == 'locked' or pending.get('state') == 'recovery-failed')
                and isinstance(pending.get('recovery'), str)):
            existing_guidance = pending['recovery'].strip()
        if not existing_guidance:
            prev_status, _ = self._inspect_status_file()
            if (isinstance(prev_status, dict)
                    and prev_status.get('state') == 'recovery-failed'
                    and isinstance(prev_status.get('recovery'), str)):
                existing_guidance = prev_status['recovery'].strip()
        guidance = recovery or existing_guidance or self._default_manual_recovery_guidance()
        locked_pending = base | (extra or {}) | {
            'state': 'recovery-failed',
            'guard': 'locked',
            'error': error,
            'recovery': guidance,
        }
        atomic(self.pending_path, locked_pending)
        syncdir(self.state)
        return self.status(
            state='recovery-failed',
            bootArmed=boot_armed,
            phase=phase,
            error=error,
            recovery=guidance,
            reviewToken=None,
        )

    def _check_live_machine_package_drift(
        self,
        record: dict[str, Any],
        base_path: Path,
        candidate_path: Path,
    ) -> None:
        """Fail closed if live `machine.json` changed package- or DKMS-affecting settings after staging."""
        def _mark_stale(message: str) -> None:
            self.status(state='stale', phase=message, error=message, reviewToken=None)
            raise Failure(message)

        live_raw = read(self.live_root / 'etc/cybexos/machine.json')
        expected_pkgs = record.get('desiredFeaturePackages')
        expected_hw = record.get('packageAffectingHardware')
        profiles_root = candidate_path

        # When staging used an explicit machine_override, live machine.json still holds
        # the pre-override baseline from base_path; detect any post-staging package drift
        # on live machine.json relative to that baseline.
        if record.get('machineOverride') or expected_pkgs is None:
            profiles_root = base_path
            base_raw = read(base_path / 'etc/cybexos/machine.json')
            if isinstance(base_raw, dict):
                base_profiles = machine.load_hardware_profiles(root=base_path)
                base_cfg = machine.validate_machine_config(base_raw, profiles_doc=base_profiles)
                expected_pkgs = machine.desired_system_packages(
                    base_cfg, profiles_doc=base_profiles,
                )
                expected_hw = _package_affecting_hardware(
                    base_cfg, profiles_doc=base_profiles,
                )
            elif expected_pkgs is None:
                return

        if not isinstance(live_raw, dict):
            _mark_stale(
                'Live /etc/cybexos/machine.json is missing or invalid after staging. '
                'Fix machine.json and stage again.'
            )

        try:
            profiles_doc = machine.load_hardware_profiles(root=profiles_root)
            live_cfg = machine.validate_machine_config(live_raw, profiles_doc=profiles_doc)
            live_pkgs = machine.desired_system_packages(live_cfg, profiles_doc=profiles_doc)
            live_hw = _package_affecting_hardware(live_cfg, profiles_doc=profiles_doc)
        except Failure as error:
            _mark_stale(
                'Live /etc/cybexos/machine.json changed after staging and cannot be reconciled '
                f'without restaging: {error}'
            )

        expected_pkg_list = sorted(str(p) for p in expected_pkgs)
        pkgs_changed = live_pkgs != expected_pkg_list
        hw_changed = isinstance(expected_hw, dict) and live_hw != expected_hw
        if not pkgs_changed and not hw_changed:
            return

        details: list[str] = []
        added = sorted(set(live_pkgs) - set(expected_pkg_list))
        removed = sorted(set(expected_pkg_list) - set(live_pkgs))
        if added:
            details.append(f'added packages: {", ".join(added)}')
        if removed:
            details.append(f'removed packages: {", ".join(removed)}')
        if hw_changed and isinstance(expected_hw, dict):
            changed_keys = sorted(
                k for k in set(expected_hw) | set(live_hw)
                if expected_hw.get(k) != live_hw.get(k)
            )
            if changed_keys:
                details.append(f'hardware/DKMS settings: {", ".join(changed_keys)}')
        detail_suffix = f' ({"; ".join(details)})' if details else ''
        _mark_stale(
            'Package- or hardware-affecting settings in /etc/cybexos/machine.json changed after '
            f'staging{detail_suffix}. Stage again so packages and kernel modules match.'
        )

    def _snapshot_grub_files(self) -> tuple[bytes | None, bytes | None, bool]:
        env_path = self.efi_dir / arch_boot.GRUBENV_REL
        cfg_path = self.efi_dir / arch_boot.GRUB_CFG_REL
        env_bytes = env_path.read_bytes() if env_path.is_file() else None
        cfg_bytes = cfg_path.read_bytes() if cfg_path.is_file() else None
        return env_bytes, cfg_bytes, self.boot_journal_path.exists()

    def apply_update(
        self,
        transaction: str,
        review_token: str,
        *,
        request_id: str | None = None,
        conflict_resolution: str | None = None,
    ) -> dict[str, Any]:
        """Reconcile `/etc`, install ESP blobs, write `grub.cfg`, and arm one-shot trial boot."""
        if not TX_ID_RE.fullmatch(transaction) or not TOKEN_RE.fullmatch(review_token):
            raise Failure('Invalid deployment identifier or review token.')
        if conflict_resolution is not None and conflict_resolution not in CONFLICT_RESOLUTIONS:
            raise Failure("Invalid /etc conflict resolution; choose 'keep-mine' or 'take-new'.")
        self._ensure_state_dirs()
        with self._with_request_context(request_id), locked(self.state / 'operation.lock'):
            if self.pending_path.exists() or self.pending_path.is_symlink():
                raise Failure(
                    'Another deployment is already awaiting boot confirmation or recovery.'
                )
            if self.boot_journal_path.exists() or self.boot_journal_path.is_symlink():
                raise Failure(
                    'An unrecovered boot journal is present. '
                    'Run recovery before applying a deployment.'
                )
            tx_dir = self.tx(transaction)
            record = read(tx_dir / 'deployment.json')
            current_status, status_corrupt = self._inspect_status_file()
            if status_corrupt or not isinstance(current_status, dict):
                raise Failure(
                    'Update status record is unreadable; complete recovery '
                    '(`sudo cybexos-admin recover`) before applying a deployment.'
                )
            if (not isinstance(record, dict)
                    or current_status.get('state') != 'ready'
                    or current_status.get('transaction') != transaction):
                raise Failure('This deployment is not ready for application.')
            if review_token != record.get('reviewToken'):
                raise Failure('Staged deployment changed after review; stage and review again.')

            if record.get('scope') == 'firmware':
                result = firmware.install(self, tx_dir, record['firmware'])
                self.status(
                    state='failed' if result['error'] else 'done',
                    phase='Firmware update finished',
                    error=result['error'],
                )
                if result['error']:
                    raise Failure(result['error'])
                return result

            # Refuse applying a beta preview after switching to stable.
            if self.left_channel(record):
                message = (
                    'The update channel changed to stable after this beta update was prepared. '
                    'Prepare again.'
                )
                self.status(state='stale', phase=message, error=message, reviewToken=None)
                raise Failure(message)

            # Reject if unmanaged manual pacman altered live system since staging.
            if self._stale_marker_for(record) is not None:
                message = (
                    'Installed packages changed outside Cybex OS after staging '
                    '(manual pacman run recorded in staged-stale.json). '
                    'Stage again to avoid losing changes.'
                )
                self.status(state='stale', phase=message, error=message, reviewToken=None)
                raise Failure(message)

            live_digest = arch_software.pacman_local_digest(self.live_root)
            if live_digest != record.get('baselinePacmanDigest'):
                message = (
                    'Installed packages changed outside Cybex OS after staging '
                    '(manual pacman modification detected). Stage again to avoid losing changes.'
                )
                self.status(state='stale', phase=message, error=message, reviewToken=None)
                raise Failure(message)

            active_id = self.active_root_id()
            if active_id != record.get('previousSnapshotId'):
                message = 'Active root snapshot changed after staging. Stage again.'
                self.status(state='stale', phase=message, error=message, reviewToken=None)
                raise Failure(message)

            effective_resolution = (
                conflict_resolution
                if conflict_resolution is not None
                else record.get('conflictResolution')
            )
            if (effective_resolution is not None
                    and effective_resolution not in CONFLICT_RESOLUTIONS):
                raise Failure(
                    "Invalid /etc conflict resolution; choose 'keep-mine' or 'take-new'."
                )
            merge_policy = (
                'keep-candidate' if effective_resolution == 'take-new' else 'keep-live'
            )

            with self._roots_context() as roots_dir:
                candidate_path = roots_dir / record['snapshotId']
                base_path = roots_dir / record['baseSnapshotId']
                if not candidate_path.is_dir():
                    raise Failure(f'Staged root snapshot {record["snapshotId"]} is missing.')
                if not base_path.is_dir():
                    raise Failure(f'Base root snapshot {record["baseSnapshotId"]} is missing.')

                # Reject package- or DKMS-affecting live machine.json edits made AFTER staging
                # BEFORE copying live machine.json or mutating the candidate snapshot!
                self._check_live_machine_package_drift(record, base_path, candidate_path)

                self.status(state='activating', phase='Reconciling /etc and preparing boot entry')

                conflicts_dir = self.state / 'etc-conflicts'

                try:
                    # 3-way /etc reconciliation (base = <cur>-base, live = /, cand = <txn>).
                    # Compare machineOverride fields against `base_machine` (not live) so
                    # explicit override changes win without overwriting unrelated live Settings
                    # edits made after staging!
                    cand_wins = set(etc_merge.DEFAULT_CANDIDATE_WINS)
                    merged_override: dict[str, Any] | None = None
                    merged_override_changed = False
                    if record.get('machineOverride'):
                        cand_wins.add('cybexos/machine.json')
                        cand_machine = read(candidate_path / 'etc/cybexos/machine.json', {}) or {}
                        base_machine = read(base_path / 'etc/cybexos/machine.json', {}) or {}
                        live_machine = read(self.live_root / 'etc/cybexos/machine.json', {}) or {}
                        if isinstance(cand_machine, dict) and isinstance(base_machine, dict):
                            if cand_machine.get('locale') != base_machine.get('locale'):
                                cand_wins.update({'locale.conf', 'locale.gen'})
                            if cand_machine.get('timezone') != base_machine.get('timezone'):
                                cand_wins.add('localtime')
                            if cand_machine.get('keyboard') != base_machine.get('keyboard'):
                                cand_wins.add('vconsole.conf')
                            if cand_machine.get('hostname') != base_machine.get('hostname'):
                                cand_wins.add('hostname')
                            # Compute the 3-way merge in memory only; defer writing candidate
                            # machine.json until AFTER /etc conflict pause checks so retries
                            # after --etc-conflict see the original candidate baseline cleanly.
                            if isinstance(live_machine, dict):
                                candidate_merged = _merge_machine_override(
                                    base_machine, live_machine, cand_machine,
                                )
                                if (isinstance(candidate_merged, dict)
                                        and candidate_merged != cand_machine):
                                    merged_override = candidate_merged
                                    merged_override_changed = True
                    with _public_umask(0o022):
                        merge_report = etc_merge.reconcile(
                            base_path / 'etc',
                            self.live_root / 'etc',
                            candidate_path / 'etc',
                            policy=merge_policy,
                            conflict_report_path=self.conflicts_path,
                            conflict_staging_dir=conflicts_dir,
                            candidate_wins=cand_wins,
                            fail_on_conflict=effective_resolution is None,
                        )

                    # Fail closed on real /etc conflicts unless user chose an explicit resolution.
                    # Keep the deployment ready with its valid reviewToken so the user can apply
                    # immediately with --etc-conflict keep-mine|take-new.
                    if merge_report['conflicts'] and effective_resolution is None:
                        conflict_paths = [c['livePath'] for c in merge_report['conflicts']]
                        tx_id = record['id']
                        tok = record['reviewToken']
                        scope_name = record.get('scope') or 'both'
                        message = (
                            'Configuration conflict(s) in /etc require resolution before applying: '
                            + ', '.join(conflict_paths[:5])
                            + f'. Inspect {self.conflicts_path} (proposed files saved under '
                            + f'{conflicts_dir}), then run '
                            + f"'cybex update apply {tx_id} {tok} --etc-conflict keep-mine' or "
                            + f"'cybex update apply {tx_id} {tok} --etc-conflict take-new' "
                            + f"(or re-stage with 'cybex update stage {scope_name} "
                            + "--etc-conflict keep-mine|take-new')."
                        )
                        self.status(
                            state='ready',
                            phase='Apply paused due to /etc configuration conflicts.',
                            error=message,
                            etcConflicts=merge_report['conflicts'],
                            reviewToken=tok,
                        )
                        raise _EtcConflictPause(message)

                    resolved_conflicts: list[dict[str, Any]] = []
                    if merge_report['conflicts'] and effective_resolution is not None:
                        resolved_conflicts = [
                            c | {'resolution': effective_resolution}
                            for c in merge_report['conflicts']
                        ]
                        atomic(
                            self.conflicts_path,
                            {
                                'schema': 1,
                                'conflicts': [],
                                'pacnew': merge_report.get('pacnew', []),
                                'resolved': resolved_conflicts,
                                'resolution': effective_resolution,
                                'updatedAt': int(self.now()),
                            },
                            0o644,
                        )

                    # Write deferred machineOverride + live 3-way merge now that /etc conflicts
                    # have been resolved (before manifest_repo_url pinning and apply_machine_config).
                    if merged_override_changed and isinstance(merged_override, dict):
                        with _public_umask(0o022):
                            atomic(
                                candidate_path / 'etc/cybexos/machine.json',
                                merged_override,
                                0o644,
                            )

                    # Persist verified manifest repoUrl into candidate machine.json after /etc merge.
                    manifest_repo_url = str(record.get('manifestRepoUrl') or '')
                    if manifest_repo_url:
                        with _public_umask(0o022):
                            merged_machine = read(candidate_path / 'etc/cybexos/machine.json')
                            if isinstance(merged_machine, dict):
                                if merged_machine.get('cybexosRepoUrl') != manifest_repo_url:
                                    updated_machine = dict(merged_machine)
                                    updated_machine['cybexosRepoUrl'] = manifest_repo_url
                                    atomic(
                                        candidate_path / 'etc/cybexos/machine.json',
                                        updated_machine,
                                        0o644,
                                    )
                            cand_pacman = candidate_path / 'etc/pacman.conf'
                            if cand_pacman.is_file():
                                atomic(
                                    cand_pacman,
                                    _pin_cybexos_repo_url(
                                        cand_pacman.read_text(encoding='utf-8', errors='replace'),
                                        manifest_repo_url,
                                    ).encode('utf-8'),
                                    0o644,
                                )

                    # Re-run locale-gen, mkinitcpio and/or desktop_check when merged live /etc edits
                    # or keep-mine retained conflict paths affect them.
                    merged_paths = (
                        set(merge_report['preservedLiveState'])
                        | set(merge_report['keptLive'])
                        | set(merge_report.get('changed') or ())
                    )
                    if ('/etc/cybexos/machine.json' in merged_paths
                            and not self._machine_changed_on_live(base_path, self.live_root)):
                        merged_paths.discard('/etc/cybexos/machine.json')
                    if merged_override_changed:
                        merged_paths.add('/etc/cybexos/machine.json')

                    kernel_params = list(record.get('kernelParams') or [])
                    kernel_version = str(record.get('kernelVersion') or '')
                    if '/etc/cybexos/machine.json' in merged_paths:
                        locale_gen_path = candidate_path / 'etc/locale.gen'
                        vconsole_path = candidate_path / 'etc/vconsole.conf'
                        before_locale_gen = (
                            locale_gen_path.read_bytes() if locale_gen_path.is_file() else None
                        )
                        before_vconsole = (
                            vconsole_path.read_bytes() if vconsole_path.is_file() else None
                        )
                        with _public_umask(0o022):
                            reapplied = machine.apply_machine_config(
                                candidate_path, repo_url=manifest_repo_url or None,
                            )
                        kernel_params = reapplied['kernelParams']
                        after_locale_gen = (
                            locale_gen_path.read_bytes() if locale_gen_path.is_file() else None
                        )
                        after_vconsole = (
                            vconsole_path.read_bytes() if vconsole_path.is_file() else None
                        )
                        if after_locale_gen != before_locale_gen:
                            merged_paths.add('/etc/locale.gen')
                        if after_vconsole != before_vconsole:
                            merged_paths.add('/etc/vconsole.conf')

                    if any(c.get('livePath') == '/etc/locale.gen' for c in resolved_conflicts):
                        configured_loc = self._configured_locale(candidate_path)
                        if configured_loc:
                            with _public_umask(0o022):
                                machine._ensure_locale_gen(candidate_path, configured_loc)
                        merged_paths.add('/etc/locale.gen')

                    if '/etc/locale.gen' in merged_paths:
                        self._regenerate_candidate_locales(
                            candidate_path,
                            state='activating',
                            phase='Regenerating candidate locales after /etc merge',
                        )

                    if self._affects_paths(merged_paths, BOOT_ETC_PATHS, BOOT_ETC_PREFIXES):
                        self.status(
                            state='activating',
                            phase='Rebuilding candidate initramfs after /etc merge',
                        )
                        self._run_in_candidate(candidate_path, ['mkinitcpio', '-p', 'linux'])

                    # Strictly re-verify stock kernel tree and images right before copying blobs to /efi.
                    kernel_version = verify_stock_kernel(candidate_path, run=self.run)

                    if self._affects_paths(merged_paths, DESKTOP_ETC_PATHS, DESKTOP_ETC_PREFIXES):
                        self.status(
                            state='activating',
                            phase='Re-verifying candidate desktop after /etc merge',
                        )
                        self._run_desktop_check(candidate_path, tx_dir)

                    # Ensure previous snapshot has a manifest on /efi before arming trial boot.
                    machine_cfg = machine.validate_machine_config(
                        read(candidate_path / 'etc/cybexos/machine.json'),
                    )
                    root_uuid, luks_uuid = self._resolve_root_uuids(machine_cfg)
                    prev_manifest_path = (
                        self.efi_dir / arch_boot.SNAPSHOTS_SUBDIR / f'{active_id}.json'
                    )
                    if not prev_manifest_path.is_file():
                        prev_root = roots_dir / active_id
                        if not prev_root.is_dir():
                            raise Failure(
                                f'Active root snapshot "{active_id}" is missing from {roots_dir}.'
                            )
                        prev_rel = read(prev_root / 'etc/cybexos/release.json', {}) or {}
                        prev_kver = verify_stock_kernel(prev_root, run=self.run)
                        arch_boot.install_snapshot_blobs(
                            self.efi_dir,
                            prev_root,
                            active_id,
                            cybexos_version=str(prev_rel.get('version') or ''),
                            kernel_version=prev_kver,
                            kernel_params=kernel_params,
                            encrypted=machine_cfg['encrypted'],
                            luks_uuid=luks_uuid,
                            root_uuid=root_uuid,
                            created_at=int(self.now()) - 1,
                            kernel_rel=f'usr/lib/modules/{prev_kver}/vmlinuz',
                        )

                    # Install verified /usr/lib/modules/<kver>/vmlinuz + initramfs blobs to /efi.
                    arch_boot.install_snapshot_blobs(
                        self.efi_dir,
                        candidate_path,
                        record['snapshotId'],
                        cybexos_version=record.get('cybexosVersion', ''),
                        kernel_version=kernel_version,
                        kernel_params=kernel_params,
                        encrypted=machine_cfg['encrypted'],
                        luks_uuid=luks_uuid,
                        root_uuid=root_uuid,
                        created_at=int(self.now()),
                        kernel_rel=f'usr/lib/modules/{kernel_version}/vmlinuz',
                    )

                    # Regenerate grub.cfg directly (validated with grub-script-check).
                    snapshots = arch_boot.load_snapshots(self.efi_dir)
                    arch_boot.generate_grub_cfg(
                        self.efi_dir,
                        snapshots,
                        default_id=active_id,
                        root_path=candidate_path,
                        check_script=self.check_grub_script,
                        grub_script_check=self.grub_script_check,
                        run=self._grub_runner(),
                    )
                except _EtcConflictPause as pause:
                    raise Failure(str(pause)) from None
                except BaseException as act_error:
                    with contextlib.suppress(Failure, OSError):
                        self._cleanup_efi_snapshot(record['snapshotId'], active_id)
                    self._conclude(transaction, 'failed')
                    self.status(
                        state='failed',
                        bootArmed=False,
                        phase='Apply failed before arming trial boot; running system unchanged.',
                        error=(
                            str(act_error)
                            if isinstance(act_error, Failure)
                            else 'Apply failed before arming trial boot.'
                        ),
                        reviewToken=None,
                    )
                    raise

                # Write durable pending.json (password guard) BEFORE arming GRUB next_entry!
                current_boot_id = self.boot_id()
                pending_record = record | {
                    'phase': 'boot',
                    'state': 'awaiting-boot',
                    'bootId': current_boot_id,
                    'kernelVersion': kernel_version,
                    'kernelParams': kernel_params,
                    'etcConflicts': [] if effective_resolution else merge_report['conflicts'],
                    'resolvedConflicts': resolved_conflicts,
                    'appliedAt': int(self.now()),
                }
                atomic(self.pending_path, pending_record)
                syncdir(self.state)

                try:
                    # Arm one-shot trial boot in grubenv (previous remains saved_entry).
                    arch_boot.arm_trial(
                        self.efi_dir,
                        record['snapshotId'],
                        active_id,
                        journal_path=self.boot_journal_path,
                        lock_path=self.state / 'boot.lock',
                        boot_id=current_boot_id,
                    )
                except BaseException as arm_error:
                    restored_clean = False
                    try:
                        arch_boot.restore_default(
                            self.efi_dir,
                            active_id,
                            journal_path=self.boot_journal_path,
                            lock_path=self.state / 'boot.lock',
                        )
                        boot_state = arch_boot.read_boot_state(self.efi_dir)
                        restored_clean = (
                            boot_state.get('nextEntry') == ''
                            and boot_state.get('savedEntry') == arch_boot.entry_id(active_id)
                            and not self.boot_journal_path.exists()
                        )
                    except BaseException:
                        restored_clean = False
                    if restored_clean:
                        self.pending_path.unlink(missing_ok=True)
                        syncdir(self.state)
                        with contextlib.suppress(Failure, OSError):
                            self._cleanup_efi_snapshot(record['snapshotId'], active_id)
                        self._conclude(transaction, 'failed')
                        self.status(
                            state='failed',
                            bootArmed=False,
                            phase='Failed to arm trial boot; previous boot entry restored.',
                            error=(
                                str(arm_error)
                                if isinstance(arm_error, Failure)
                                else 'Failed to arm trial boot.'
                            ),
                            reviewToken=None,
                        )
                    else:
                        self._lock_pending_recovery_failed(
                            pending_record,
                            phase=(
                                'Failed to arm trial boot and could not verify GRUB restored '
                                'cleanly. Password changes stay locked until recovered.'
                            ),
                            error=(
                                str(arm_error)
                                if isinstance(arm_error, Failure)
                                else 'Failed to arm or verify GRUB boot state.'
                            ),
                            recovery=self._default_manual_recovery_guidance(),
                            extra={'phase': 'awaiting-boot'},
                            boot_armed=True,
                        )
                    raise

            self.status(
                state='awaiting-boot',
                bootArmed=True,
                phase='Update prepared for next boot. Restart when ready, then sign in to confirm.',
                error='',
                recovery=(
                    'Previous root snapshot remains the default until the trial boot passes '
                    'health checks.'
                ),
                restart='Reboot required',
                etcConflicts=[] if effective_resolution else merge_report['conflicts'],
            )

            # Flash device firmware after OS trial boot is armed (outside snapshot rollback).
            if record.get('scope') == 'both' and (record.get('firmware') or {}).get('devices'):
                fw_result = firmware.install(self, tx_dir, record['firmware'])
                pending_record = pending_record | {'firmwareResult': fw_result}
                self.status(
                    state='awaiting-boot',
                    bootArmed=True,
                    phase=(
                        'Update prepared for next boot. '
                        'Restart when ready, then sign in to confirm.'
                    ),
                    firmware=fw_result,
                    error=fw_result.get('error', ''),
                )
            return pending_record

    def confirm_update(self, *, request_id: str | None = None) -> dict[str, Any]:
        """Confirm a healthy Arch trial boot and commit the active root snapshot as default."""
        self._ensure_state_dirs()
        with self._with_request_context(request_id), locked(self.state / 'operation.lock'):
            return self._confirm_locked()

    def _has_valid_good_marker(self, tx_id: str, snapshot_id: str) -> bool:
        """Return True only when `transactions/<tx_id>/good.json` is a valid regular JSON object
        whose `snapshotId` matches `snapshot_id`."""
        good_path = self.tx(tx_id) / 'good.json'
        if good_path.is_symlink() or not good_path.is_file():
            return False
        try:
            doc = read(good_path)
        except (Failure, OSError):
            return False
        return isinstance(doc, dict) and doc.get('snapshotId') == snapshot_id

    def _sync_boot_theme_to_efi(self) -> None:
        """Copy updated `/usr/share/cybexos/boot/theme` files onto `/efi/cybexos/theme`."""
        src = self.live_root / 'usr/share/cybexos/boot/theme'
        if not src.is_dir():
            return
        dest = self.efi_dir / arch_boot.THEME_SUBDIR
        try:
            dest.mkdir(parents=True, exist_ok=True)
            for item in sorted(src.rglob('*')):
                rel = item.relative_to(src)
                target = dest / rel
                if item.is_dir():
                    target.mkdir(parents=True, exist_ok=True)
                elif item.is_file():
                    data = item.read_bytes()
                    if not target.is_file() or target.read_bytes() != data:
                        atomic(target, data, 0o644)
        except OSError:
            pass

    def _confirm_locked(self, *, already_confirmed: bool = False) -> dict[str, Any]:
        if not self.pending_path.exists() and not self.pending_path.is_symlink():
            raise Failure('No running trial deployment to confirm.')
        pending = read(self.pending_path)
        if not isinstance(pending, dict):
            raise Failure('Malformed pending.json: expected a JSON object.')
        phase = pending.get('phase')
        if phase == 'rollback':
            _validate_pending_record(pending, expected_phases=('rollback',))
            raise Failure('No running trial deployment to confirm.')
        if phase == 'awaiting-boot' and (
            pending.get('state') == 'recovery-failed' or pending.get('guard') == 'locked'
        ):
            raise Failure('No running trial deployment to confirm.')
        if pending.get('state') == 'recovery-failed' or pending.get('guard') == 'locked':
            raise Failure(
                'This pending deployment is locked in recovery-failed; recover it before confirming.'
            )
        _validate_pending_record(pending, expected_phases=('boot',))
        if not already_confirmed and self.boot_id() == pending.get('bootId'):
            raise Failure('Confirmation requires a fresh boot into the updated snapshot.')
        active_id = self.active_root_id()
        if active_id != pending.get('snapshotId'):
            raise Failure(
                f'Running snapshot "{active_id}" does not match trial snapshot '
                f'"{pending.get("snapshotId")}".'
            )
        if already_confirmed and not self._has_valid_good_marker(pending['id'], active_id):
            raise Failure('Confirmation marker good.json is invalid or does not match active root.')

        # Run Arch system & desktop health checks unless a valid good.json already proved confirmation.
        if not already_confirmed and self._health_check_fn is not None:
            self._health_check_fn('system')
            self._health_check_fn('desktop-required')

        arch_boot.confirm_entry(
            self.efi_dir,
            active_id,
            journal_path=self.boot_journal_path,
            lock_path=self.state / 'boot.lock',
        )
        # Sync updated GRUB boot theme (and standalone GRUB when grub updated)
        # onto the ESP only after the new root has been confirmed healthy.
        self._sync_boot_theme_to_efi()
        tx_dir = self.tx(pending['id'])
        deployment = read(tx_dir / 'deployment.json', {}) or {}
        if isinstance(deployment, dict) and any(
            (chg.get('name') == 'grub' and chg.get('kind') in ('added', 'updated'))
            for chg in (deployment.get('packageChanges') or [])
            if isinstance(chg, dict)
        ):
            if shutil.which('grub-mkstandalone'):
                with contextlib.suppress(Failure, OSError):
                    arch_boot.install_standalone_grub(
                        self.efi_dir, phase='post-confirm', run=self._grub_runner(),
                    )
        # Refresh grub.cfg so the newly confirmed root is the top-level current entry.
        snapshots = arch_boot.load_snapshots(self.efi_dir)
        if snapshots:
            arch_boot.generate_grub_cfg(
                self.efi_dir,
                snapshots,
                default_id=active_id,
                root_path=self.live_root,
                check_script=self.check_grub_script,
                grub_script_check=self.grub_script_check,
                run=self._grub_runner(),
            )

        # Keep /var/lib/cybexos/software-selected.json & managed-features.json in sync.
        sw = pending.get('software')
        if isinstance(sw, dict) and isinstance(sw.get('packages'), list):
            arch_software.write_selected(sw['packages'], self.selected_software_path)
        else:
            self._sync_selected_from_active(active_id)
        managed_features = pending.get('managedFeatures')
        if isinstance(managed_features, list):
            machine.write_managed_features(managed_features, self.managed_features_path)
        else:
            self._sync_managed_features_from_active(active_id)

        tx_dir = self.tx(pending['id'])
        if not self._has_valid_good_marker(pending['id'], active_id):
            atomic(tx_dir / 'good.json', {'at': int(self.now()), 'snapshotId': active_id})
        done_status = self.status(
            state='done',
            bootArmed=False,
            phase='Boot, login, system services, Hyprland and Quickshell passed health checks.',
            error='',
            recovery='Confirmed snapshot and previous recovery snapshot retained.',
            restart='None',
        )
        self.pending_path.unlink(missing_ok=True)
        syncdir(self.state)
        self._delete_tx_base_snapshot(pending, active_id)
        return done_status

    def rollback_update(
        self,
        transaction: str | None = None,
        *,
        request_id: str | None = None,
    ) -> dict[str, Any]:
        """Restore a previous confirmed Arch snapshot and carry human passwords forward."""
        self._ensure_state_dirs()
        with self._with_request_context(request_id), locked(self.state / 'operation.lock'):
            return self._rollback_locked(transaction)

    def _rollback_locked(
        self,
        transaction: str | None = None,
        *,
        allow_locked_rollback: bool = False,
    ) -> dict[str, Any]:
        pending_present = self.pending_path.exists() or self.pending_path.is_symlink()
        pending: Any = None
        if pending_present:
            try:
                pending = read(self.pending_path)
            except (Failure, OSError) as error:
                raise Failure(
                    'Pending deployment record is unreadable or malformed; '
                    'recover it before rolling back.'
                ) from error
            if not isinstance(pending, dict):
                raise Failure(
                    'Pending deployment record is unreadable or malformed; '
                    'recover it before rolling back.'
                )
            is_locked = (
                pending.get('state') == 'recovery-failed' or pending.get('guard') == 'locked'
            )
            if is_locked and not (allow_locked_rollback and pending.get('phase') == 'rollback'):
                raise Failure(
                    'Pending deployment is locked in recovery-failed; '
                    'complete recovery before rolling back.'
                )
            _validate_pending_record(pending, expected_phases=('boot', 'rollback'))
        if self.boot_journal_path.exists() or self.boot_journal_path.is_symlink():
            if not pending_present:
                raise Failure(
                    'An unrecovered boot journal is present. '
                    'Run recovery before rolling back.'
                )
            try:
                journal_doc = read(self.boot_journal_path)
            except (Failure, OSError) as error:
                raise Failure(
                    'Boot journal is unreadable; run recovery before rolling back.'
                ) from error
            pending_target = pending.get('targetSnapshotId') or pending.get('previousSnapshotId')
            allowed_pending_phase = (
                pending.get('phase') == 'boot'
                or (allow_locked_rollback and pending.get('phase') == 'rollback')
            )
            if (not isinstance(journal_doc, dict)
                    or not allowed_pending_phase
                    or journal_doc.get('phase') not in ('armed', 'arming')
                    or journal_doc.get('candidate') != pending.get('snapshotId')
                    or journal_doc.get('previous') != pending_target):
                raise Failure(
                    'An unrecovered or mismatched boot journal is present. '
                    'Run recovery before rolling back.'
                )
        if not pending_present:
            current_status_doc, status_corrupt = self._inspect_status_file()
            if status_corrupt:
                raise Failure(
                    'Update status record is unreadable; complete recovery '
                    '(`sudo cybexos-admin recover`) before rolling back.'
                )
            if (isinstance(current_status_doc, dict)
                    and current_status_doc.get('state') == 'recovery-failed'):
                raise Failure(
                    'System update recovery has not been verified yet. '
                    'Complete recovery (`sudo cybexos-admin recover`) before rolling back.'
                )
        if transaction is not None:
            tx_dir = self.tx(transaction)
            if (tx_dir / 'retired.json').exists():
                raise Failure(
                    'This recovery point was retired by storage cleanup. '
                    'Choose a retained deployment.'
                )
            if isinstance(pending, dict) and pending.get('id') != transaction:
                raise Failure(
                    'Another deployment awaits confirmation or recovery. '
                    'Confirm or roll back that one first.'
                )
            record = read(tx_dir / 'deployment.json')
        else:
            record = pending

        if not isinstance(record, dict):
            raise Failure('Select a retained deployment from cybex update history.')
        if record.get('scope') == 'firmware':
            raise Failure('Device firmware cannot be reverted by a snapshot rollback.')

        if transaction is not None and record.get('id') != transaction:
            raise Failure('Invalid deployment identifier.')
        if isinstance(pending, dict):
            expected_target = pending.get('targetSnapshotId') or pending.get('previousSnapshotId')
            if (record.get('id') != pending.get('id')
                    or record.get('snapshotId') != pending.get('snapshotId')
                    or record.get('previousSnapshotId') != expected_target):
                raise Failure(
                    'Deployment record snapshot IDs do not match the pending deployment; '
                    'complete manual recovery before rolling back.'
                )
        tx_dir = self.tx(record.get('id'))
        target_id = record.get('previousSnapshotId')
        if not isinstance(target_id, str):
            raise Failure('Deployment record names no previous snapshot to restore.')
        target_id = btrfs.valid_root_id(target_id)

        active_id: str | None = None
        with contextlib.suppress(Failure):
            active_id = self.active_root_id()

        with self._roots_context() as roots_dir:
            target_root = roots_dir / target_id
            if target_root.is_symlink() or not target_root.is_dir():
                raise Failure(f'Previous root snapshot "{target_id}" is no longer present.')

            self.status(state='recovering', phase=f'Restoring previous root snapshot {target_id}')

            # Reconcile human accounts (UID >= 1000) so password changes behind LUKS2 survive!
            etc_merge.reconcile_accounts_on_rollback(self.live_root, target_root)

            # Keep pending.json (state='awaiting-boot') in place until the rollback target boots
            # so password changes cannot desync LUKS2 from the rollback snapshot's /etc/shadow.
            had_prior_pending = isinstance(pending, dict)
            needs_reboot = active_id != target_id
            clean_record = {
                k: v for k, v in record.items()
                if k not in ('guard', 'error', 'recovery')
            }
            rollback_pending = clean_record | {
                'phase': 'rollback',
                'state': 'awaiting-boot',
                'targetSnapshotId': target_id,
                'bootId': self.boot_id(),
                'rolledBackAt': int(self.now()),
            }
            if needs_reboot:
                atomic(self.pending_path, rollback_pending)
                syncdir(self.state)

            pre_grub = self._snapshot_grub_files()
            try:
                arch_boot.restore_default(
                    self.efi_dir,
                    target_id,
                    journal_path=self.boot_journal_path,
                    lock_path=self.state / 'boot.lock',
                )
                snapshots = arch_boot.load_snapshots(self.efi_dir)
                if snapshots:
                    arch_boot.generate_grub_cfg(
                        self.efi_dir,
                        snapshots,
                        default_id=target_id,
                        check_script=self.check_grub_script,
                        grub_script_check=self.grub_script_check,
                        run=self._grub_runner(),
                    )
            except BaseException as rb_error:
                grub_untouched = False
                try:
                    grub_untouched = (self._snapshot_grub_files() == pre_grub)
                except OSError:
                    grub_untouched = False
                if not had_prior_pending and grub_untouched:
                    self.pending_path.unlink(missing_ok=True)
                    syncdir(self.state)
                    self.status(
                        state='failed',
                        bootArmed=False,
                        phase='Rollback failed before GRUB was modified.',
                        error=(
                            str(rb_error)
                            if isinstance(rb_error, Failure)
                            else 'Rollback failed before modifying GRUB.'
                        ),
                        reviewToken=None,
                    )
                else:
                    self._lock_pending_recovery_failed(
                        rollback_pending,
                        phase=(
                            'Rollback failed while updating GRUB; password changes remain '
                            'locked until recovered.'
                        ),
                        error=(
                            str(rb_error)
                            if isinstance(rb_error, Failure)
                            else 'Rollback failed while updating GRUB.'
                        ),
                        recovery=self._default_manual_recovery_guidance(),
                        extra={'phase': 'rollback'},
                    )
                raise

        if not (tx_dir / 'good.json').exists():
            atomic(
                tx_dir / 'failed.json',
                {'reason': 'Explicit rollback requested', 'at': int(self.now())},
            )
        if not needs_reboot:
            self._sync_selected_from_active(active_id)
            self._sync_managed_features_from_active(active_id)
            self.pending_path.unlink(missing_ok=True)
            syncdir(self.state)
            self._delete_tx_base_snapshot(record, active_id)
        return self.status(
            state='rolled-back',
            bootArmed=False,
            phase=(
                'Previous root snapshot restored as default. Restart to boot into it.'
                if needs_reboot
                else 'Previous root snapshot kept as default.'
            ),
            error='',
            recovery='Human account credentials carried forward; personal data untouched.',
            restart='Reboot required' if needs_reboot else 'None',
        )

    def discard_update(
        self,
        transaction: str,
        *,
        request_id: str | None = None,
    ) -> dict[str, Any]:
        """Discard an unapplied staged Arch snapshot or dismiss a finished failure."""
        self._ensure_state_dirs()
        with self._with_request_context(request_id), locked(self.state / 'operation.lock'):
            tx_dir = self.tx(transaction)
            current, status_corrupt = self._inspect_status_file()
            if status_corrupt or not isinstance(current, dict):
                raise Failure(
                    'Update status record is unreadable; complete recovery '
                    '(`sudo cybexos-admin recover`) before discarding.'
                )
            if (self.pending_path.exists() or self.pending_path.is_symlink()
                    or current.get('transaction') != transaction
                    or current.get('state') not in (
                        'ready', 'stale', 'failed', 'interrupted', 'rolled-back', 'held',
                    )):
                raise Failure(
                    'Only the current unapplied preview or a finished failure can be dismissed.'
                )
            record = read(tx_dir / 'deployment.json', {}) or {}
            intent = read(tx_dir / 'intent.json', {}) or {}
            snap_id = record.get('snapshotId') or intent.get('snapshotId')
            base_snap_id = record.get('baseSnapshotId') or intent.get('baseSnapshotId')
            if (isinstance(snap_id, str)
                    and record.get('scope') != 'firmware'
                    and not (tx_dir / 'good.json').exists()):
                with self._roots_context() as roots_dir:
                    active_id = self.active_root_id()
                    if snap_id != active_id:
                        self._cleanup_efi_snapshot(snap_id, active_id)
                    cand = roots_dir / snap_id
                    if cand.exists():
                        btrfs.delete_snapshot(cand, active_id=active_id, run=self.run)
                    if isinstance(base_snap_id, str) and base_snap_id == f'{snap_id}-base':
                        base_cand = roots_dir / base_snap_id
                        if base_cand.exists():
                            btrfs.delete_snapshot(base_cand, active_id=active_id, run=self.run)
            self.stale_path.unlink(missing_ok=True)
            self._clear_etc_conflicts()
            self._conclude(transaction, 'discarded')
            return self.status(
                transaction=None,
                state='idle',
                changeKind=None,
                scope=None,
                reviewToken=None,
                hold=None,
                rebuildHold=None,
                phase=(
                    'Preview discarded. No update was applied.'
                    if current.get('state') in ('ready', 'stale')
                    else 'Dismissed. The running system was not changed.'
                ),
            )

    def _repair_corrupt_status_for_pending(
        self,
        pending: dict[str, Any],
        *,
        already_locked: bool,
    ) -> None:
        """Archive and rewrite a corrupt `status.json` on the same boot while `pending.json` exists."""
        _, status_corrupt = self._inspect_status_file()
        if not status_corrupt:
            return
        self._preserve_corrupt_status()
        tx_id = pending.get('id')
        if already_locked:
            self.status(
                transaction=tx_id,
                state='recovery-failed',
                bootArmed=False,
                phase=(
                    'Pending deployment requires manual recovery before unlocking password '
                    'changes or new updates.'
                ),
                error=str(pending.get('error') or 'Pending deployment is in recovery-failed.'),
                recovery=str(pending.get('recovery') or self._default_manual_recovery_guidance()),
                reviewToken=None,
            )
        elif pending.get('phase') == 'rollback':
            self.status(
                transaction=tx_id,
                state='rolled-back',
                bootArmed=False,
                phase='Previous root snapshot restored as default. Restart to boot into it.',
                error='',
                recovery='Human account credentials carried forward; personal data untouched.',
                restart='Reboot required',
                reviewToken=None,
            )
        else:
            self.status(
                transaction=tx_id,
                state='awaiting-boot',
                bootArmed=True,
                phase='Update prepared for next boot. Restart when ready, then sign in to confirm.',
                error='',
                recovery=(
                    'Previous root snapshot remains the default until the trial boot passes '
                    'health checks.'
                ),
                restart='Reboot required',
                reviewToken=None,
            )

    def recover(self) -> dict[str, Any]:
        """Reconcile boot-time trial state, fallback boot, or interrupted boot journal."""
        self._ensure_state_dirs()
        with locked(self.state / 'operation.lock', skip_busy=True) as acquired:
            if not acquired:
                return {'skipped': 'busy'}
            active_id: str | None = None
            with contextlib.suppress(Failure):
                active_id = self.active_root_id()

            current_boot_id = self.boot_id()
            if not self.pending_path.exists() and not self.pending_path.is_symlink():
                current, status_corrupt = self._inspect_status_file()
                if status_corrupt or (
                    isinstance(current, dict) and current.get('state') == 'recovery-failed'
                ):
                    preserved_status = self._preserve_corrupt_status() if status_corrupt else None
                    # Never replay a leftover boot journal after a manual recovery-failed
                    # quarantine or corrupt status.json! Wait until BOTH pending.json and
                    # arch-boot-journal.json are absent and grubenv positively matches active_id.
                    journal_present = (
                        self.boot_journal_path.exists() or self.boot_journal_path.is_symlink()
                    )
                    if not journal_present and active_id is not None:
                        try:
                            boot_state = arch_boot.read_boot_state(self.efi_dir)
                        except (Failure, OSError):
                            boot_state = {}
                        if (boot_state.get('savedEntry') == arch_boot.entry_id(active_id)
                                and not boot_state.get('nextEntry')):
                            if status_corrupt:
                                ok_phase = (
                                    'Manual recovery verified; corrupt status.json archived and '
                                    'running system is ready.'
                                    if preserved_status is not None
                                    else 'Manual recovery verified; corrupt status.json replaced '
                                    'and running system is ready.'
                                )
                            else:
                                ok_phase = 'Manual recovery verified; running system is ready.'
                            self.status(
                                state='idle',
                                bootArmed=False,
                                phase=ok_phase,
                                error='',
                                recovery='',
                                reviewToken=None,
                            )
                            return {
                                'state': 'idle',
                                'journal': {'skipped': 'recovery-failed'},
                            }
                    if status_corrupt:
                        prefix = (
                            f'Damaged status.json preserved at {preserved_status}. '
                            if preserved_status is not None
                            else ''
                        )
                        self.status(
                            state='recovery-failed',
                            bootArmed=False,
                            phase=(
                                'Update status record was unreadable; verify GRUB and active '
                                'root before continuing.'
                            ),
                            error='Update status record was corrupt, non-object, or a dangling symlink.',
                            recovery=prefix + self._default_manual_recovery_guidance(),
                            reviewToken=None,
                        )
                    return {
                        'state': 'recovery-failed',
                        'journal': {'skipped': 'recovery-failed'},
                    }

                had_orphan_journal = (
                    self.boot_journal_path.exists() or self.boot_journal_path.is_symlink()
                )
                guard_pending: dict[str, Any] | None = None
                if had_orphan_journal:
                    # Persist a durable recovery lock BEFORE replaying an orphan boot journal
                    # so a crash between journal unlink and GRUB verification can NEVER leave
                    # both files absent and unlock password changes against the wrong root.
                    guard_pending = {
                        'schema': 1,
                        'phase': 'recovery',
                        'state': 'recovery-failed',
                        'guard': 'locked',
                        'autoClearOnVerify': True,
                        'activeSnapshotId': active_id,
                        'error': 'Orphan boot journal recovery in progress.',
                        'recovery': self._default_manual_recovery_guidance(),
                    }
                    atomic(self.pending_path, guard_pending)
                    syncdir(self.state)
                journal_err = ''
                try:
                    journal_res = arch_boot.recover_boot_journal(
                        self.efi_dir,
                        journal_path=self.boot_journal_path,
                        active_id=active_id,
                        lock_path=self.state / 'boot.lock',
                        boot_id=current_boot_id,
                    )
                except (Failure, OSError) as error:
                    journal_res = {'recovered': False, 'action': 'error', 'error': str(error)}
                    journal_err = str(error)

                if had_orphan_journal:
                    # Positive verification: an orphan boot journal with missing pending.json
                    # must never silently unlock passwords or staging if GRUB points to a
                    # different root than the running one (e.g. a committing journal for
                    # another snapshot) or if the journal could not be cleared cleanly.
                    grub_matches_active = False
                    if (not journal_err
                            and active_id is not None
                            and not self.boot_journal_path.exists()
                            and not self.boot_journal_path.is_symlink()):
                        try:
                            boot_state = arch_boot.read_boot_state(self.efi_dir)
                            grub_matches_active = (
                                boot_state.get('savedEntry') == arch_boot.entry_id(active_id)
                                and not boot_state.get('nextEntry')
                            )
                        except (Failure, OSError) as error:
                            journal_err = str(error)
                    if not grub_matches_active:
                        return self._lock_pending_recovery_failed(
                            guard_pending,
                            phase=(
                                'Recovered orphan boot journal, but GRUB does not match the '
                                'running root. Password changes remain locked until verified.'
                            ),
                            error=journal_err or (
                                f'GRUB default entry does not match running root '
                                f'"{active_id or "unknown"}" after orphan boot journal recovery.'
                            ),
                            recovery=self._default_manual_recovery_guidance(),
                            extra={
                                'phase': 'recovery',
                                'autoClearOnVerify': False,
                                'activeSnapshotId': active_id,
                            },
                        )
                    # Persist corrected status BEFORE removing the durable recovery guard so a
                    # crash between guard removal and status cleanup cannot leave awaiting-boot
                    # permanently stale.
                    if isinstance(current, dict) and current.get('state') in BUSY:
                        self._conclude(current.get('transaction'), 'interrupted')
                        self.status(
                            state='interrupted',
                            bootArmed=False,
                            phase='Interrupted before applying; running system retained. Stage again.',
                            error='',
                            recovery='',
                            reviewToken=None,
                        )
                    elif (isinstance(current, dict)
                          and (current.get('state') in ('awaiting-boot', 'awaiting-login')
                               or current.get('bootArmed'))):
                        self.status(
                            state='idle',
                            bootArmed=False,
                            phase='Orphan boot journal recovered; running system is verified.',
                            error='',
                            recovery='',
                            restart='None',
                            reviewToken=None,
                        )
                    self.pending_path.unlink(missing_ok=True)
                    syncdir(self.state)
                elif isinstance(current, dict) and current.get('state') in BUSY:
                    self._conclude(current.get('transaction'), 'interrupted')
                    self.status(
                        state='interrupted',
                        phase='Interrupted before applying; running system retained. Stage again.',
                        reviewToken=None,
                    )
                final_status, _ = self._inspect_status_file()
                return {
                    'state': (final_status or {}).get('state', 'idle'),
                    'journal': journal_res,
                }

            def _manual_recovery_guidance(preserved_path: Path | None) -> str:
                prefix = (
                    f'Original pending.json preserved at {preserved_path}. '
                    if preserved_path is not None
                    else ''
                )
                return (
                    prefix
                    + 'Inspect `findmnt -n -o SOURCE /` and '
                    '`grub-editenv /efi/EFI/CybexOS/grubenv list`, verify `saved_entry` matches '
                    'the running root and `next_entry` is empty, then move '
                    f'{self.pending_path} (and {self.boot_journal_path} if present) aside to '
                    'distinct timestamped backup names without overwriting pending.json.corrupt*, '
                    'then run `sudo cybexos-admin recover` to verify GRUB and clear recovery-failed.'
                )

            try:
                raw_pending_bytes = self.pending_path.read_bytes()
            except OSError as error:
                ts = int(self.now())
                corrupt_path = self.state / f'pending.json.corrupt.{ts}'
                seq = 1
                while corrupt_path.exists() or corrupt_path.is_symlink():
                    corrupt_path = self.state / f'pending.json.corrupt.{ts}.{seq}'
                    seq += 1
                try:
                    # Hard-link original evidence BEFORE atomically replacing pending.json
                    # so pending.json is NEVER absent even across a crash or disk-full error!
                    os.link(self.pending_path, corrupt_path)
                    syncdir(self.state)
                except OSError:
                    # Leave the unreadable file in place so password changes stay locked!
                    self.status(
                        state='recovery-failed',
                        bootArmed=False,
                        phase='Pending deployment record is unreadable; password changes remain locked.',
                        error=str(error),
                        recovery=_manual_recovery_guidance(None),
                        reviewToken=None,
                    )
                    return {'state': 'recovery-failed', 'error': str(error)}
                return self._lock_pending_recovery_failed(
                    None,
                    phase='Pending deployment record is unreadable; password changes remain locked.',
                    error=str(error),
                    recovery=_manual_recovery_guidance(corrupt_path),
                )

            try:
                pending = parse(raw_pending_bytes)
            except (Failure, ValueError) as error:
                corrupt_path = self._preserve_corrupt_pending(raw_pending_bytes)
                return self._lock_pending_recovery_failed(
                    None,
                    phase='Pending deployment record is unreadable; password changes remain locked.',
                    error=str(error),
                    recovery=_manual_recovery_guidance(corrupt_path),
                )
            if not isinstance(pending, dict):
                corrupt_path = self._preserve_corrupt_pending(raw_pending_bytes)
                return self._lock_pending_recovery_failed(
                    None,
                    phase='Pending deployment record is malformed; password changes remain locked.',
                    error='Malformed pending.json: expected a JSON object.',
                    recovery=_manual_recovery_guidance(corrupt_path),
                )

            already_locked = (
                pending.get('state') == 'recovery-failed' or pending.get('guard') == 'locked'
            )
            if (already_locked
                    and pending.get('phase') == 'recovery'
                    and pending.get('autoClearOnVerify') is True):
                # Auto-heal our own pre-replay orphan recovery guard after a crash once the
                # boot journal is absent and GRUB positively matches the running root.
                journal_present = (
                    self.boot_journal_path.exists() or self.boot_journal_path.is_symlink()
                )
                if not journal_present and active_id is not None:
                    try:
                        boot_state = arch_boot.read_boot_state(self.efi_dir)
                    except (Failure, OSError):
                        boot_state = {}
                    if (boot_state.get('savedEntry') == arch_boot.entry_id(active_id)
                            and not boot_state.get('nextEntry')):
                        self.status(
                            state='idle',
                            bootArmed=False,
                            phase='Orphan boot journal recovery verified; running system is ready.',
                            error='',
                            recovery='',
                            restart='None',
                            reviewToken=None,
                        )
                        self.pending_path.unlink(missing_ok=True)
                        syncdir(self.state)
                        return {
                            'state': 'idle',
                            'journal': {'skipped': 'auto-cleared-recovery-guard'},
                        }
            if already_locked and pending.get('phase') != 'rollback':
                return self._lock_pending_recovery_failed(
                    pending,
                    phase=(
                        'Pending deployment requires manual recovery before unlocking password '
                        'changes or new updates.'
                    ),
                    error=str(pending.get('error') or 'Pending deployment is in recovery-failed.'),
                )

            try:
                _validate_pending_record(pending, expected_phases=('boot', 'rollback'))
            except Failure as error:
                if not already_locked:
                    corrupt_path = self._preserve_corrupt_pending(raw_pending_bytes)
                    guidance = _manual_recovery_guidance(corrupt_path)
                else:
                    guidance = None
                return self._lock_pending_recovery_failed(
                    pending,
                    phase=(
                        'Pending deployment record is missing or has invalid identifiers; '
                        'password changes remain locked.'
                    ),
                    error=str(error),
                    recovery=guidance,
                )

            if self.boot_journal_path.exists() or self.boot_journal_path.is_symlink():
                try:
                    journal_doc = read(self.boot_journal_path)
                except (Failure, OSError) as error:
                    return self._lock_pending_recovery_failed(
                        pending,
                        phase=(
                            'Boot journal is unreadable during recovery; password changes '
                            'remain locked until verified.'
                        ),
                        error=str(error),
                        recovery=self._default_manual_recovery_guidance(),
                    )
                if not _journal_matches_pending(journal_doc, pending):
                    return self._lock_pending_recovery_failed(
                        pending,
                        phase=(
                            'Boot journal does not match the pending deployment; password '
                            'changes remain locked until verified.'
                        ),
                        error='Boot journal does not match pending.json.',
                        recovery=self._default_manual_recovery_guidance(),
                    )
            try:
                journal_res = arch_boot.recover_boot_journal(
                    self.efi_dir,
                    journal_path=self.boot_journal_path,
                    active_id=active_id,
                    lock_path=self.state / 'boot.lock',
                    boot_id=current_boot_id,
                )
            except (Failure, OSError) as error:
                return self._lock_pending_recovery_failed(
                    pending,
                    phase=(
                        'Failed to recover boot journal; password changes remain locked '
                        'until verified.'
                    ),
                    error=str(error),
                    recovery=self._default_manual_recovery_guidance(),
                )

            phase = pending['phase']
            tx_id = pending['id']

            if phase == 'rollback':
                if current_boot_id == pending.get('bootId'):
                    self._repair_corrupt_status_for_pending(
                        pending, already_locked=already_locked,
                    )
                    if already_locked:
                        return {'state': 'recovery-failed', 'journal': journal_res}
                    return {'state': 'rolled-back', 'journal': journal_res}
                target_id = pending.get('targetSnapshotId') or pending.get('previousSnapshotId')
                origin_id = pending['snapshotId']
                if active_id is not None and active_id == target_id:
                    restored_clean = False
                    restore_err = ''
                    try:
                        arch_boot.restore_default(
                            self.efi_dir,
                            target_id,
                            journal_path=self.boot_journal_path,
                            lock_path=self.state / 'boot.lock',
                        )
                        snapshots = arch_boot.load_snapshots(self.efi_dir)
                        if not snapshots:
                            raise Failure('No bootable snapshot manifests found on /efi.')
                        arch_boot.generate_grub_cfg(
                            self.efi_dir,
                            snapshots,
                            default_id=target_id,
                            check_script=self.check_grub_script,
                            grub_script_check=self.grub_script_check,
                            run=self._grub_runner(),
                        )
                        boot_state = arch_boot.read_boot_state(self.efi_dir)
                        restored_clean = (
                            boot_state.get('nextEntry') == ''
                            and boot_state.get('savedEntry') == arch_boot.entry_id(target_id)
                            and not self.boot_journal_path.exists()
                        )
                    except (Failure, OSError) as error:
                        restore_err = str(error)
                        restored_clean = False
                    if not restored_clean:
                        return self._lock_pending_recovery_failed(
                            pending,
                            phase=(
                                'Booted rollback target, but GRUB default could not be verified '
                                'clean. Password changes remain locked.'
                            ),
                            error=restore_err or 'GRUB default could not be verified clean.',
                        )
                    self._sync_selected_from_active(active_id)
                    self._sync_managed_features_from_active(active_id)
                    self.pending_path.unlink(missing_ok=True)
                    syncdir(self.state)
                    self._delete_tx_base_snapshot(pending, active_id)
                    return self.status(
                        state='rolled-back',
                        bootArmed=False,
                        phase='Previous root snapshot is active.',
                        error='',
                        recovery='Previous root snapshot is active and safe.',
                        restart='None',
                    )
                if active_id is None or active_id not in (target_id, origin_id):
                    return self._lock_pending_recovery_failed(
                        pending,
                        phase=(
                            f'Booted unexpected root snapshot "{active_id or "unknown"}" '
                            'while rollback was pending. Verify GRUB and active root.'
                        ),
                        error=(
                            f'Active root "{active_id or "unknown"}" does not match rollback '
                            f'target "{target_id}".'
                        ),
                        extra={'activeSnapshotId': active_id},
                    )
                try:
                    return self._rollback_locked(tx_id, allow_locked_rollback=True)
                except (Failure, OSError) as error:
                    return self._lock_pending_recovery_failed(
                        pending,
                        phase=(
                            'Rollback retry failed during boot recovery; password changes '
                            'remain locked until recovered.'
                        ),
                        error=str(error),
                        recovery=self._default_manual_recovery_guidance(),
                        extra={'phase': 'rollback'},
                    )

            if current_boot_id == pending.get('bootId'):
                self._repair_corrupt_status_for_pending(pending, already_locked=False)
                return {'state': 'awaiting-boot', 'journal': journal_res}

            pending_id = pending['snapshotId']
            previous_id = pending['previousSnapshotId']
            if active_id != pending_id:
                if active_id is None or active_id != previous_id:
                    # Unknown active root (neither trial nor previous): FAIL CLOSED and keep locked!
                    return self._lock_pending_recovery_failed(
                        pending,
                        phase=(
                            f'Booted unexpected root snapshot "{active_id or "unknown"}" '
                            'while a trial update was pending. Verify GRUB state before continuing.'
                        ),
                        error=(
                            f'Active root "{active_id or "unknown"}" does not match trial '
                            f'snapshot "{pending_id}" or previous snapshot "{previous_id}".'
                        ),
                        extra={'activeSnapshotId': active_id},
                    )

                # Positively verified we fell back to previous_id; mark failed and verify GRUB!
                tx_dir = self.tx(tx_id)
                trial_started = bool(pending.get('trialStarted'))
                fail_reason = (
                    'Trial boot did not complete desktop confirmation'
                    if trial_started
                    else 'Failed trial boot'
                )
                atomic(
                    tx_dir / 'failed.json',
                    {'reason': fail_reason, 'at': int(self.now())},
                )
                restored_clean = False
                restore_err = ''
                try:
                    arch_boot.restore_default(
                        self.efi_dir,
                        previous_id,
                        journal_path=self.boot_journal_path,
                        lock_path=self.state / 'boot.lock',
                    )
                    boot_state = arch_boot.read_boot_state(self.efi_dir)
                    restored_clean = (
                        boot_state.get('nextEntry') == ''
                        and boot_state.get('savedEntry') == arch_boot.entry_id(previous_id)
                        and not self.boot_journal_path.exists()
                    )
                except (Failure, OSError) as error:
                    restore_err = str(error)
                    restored_clean = False

                if not restored_clean:
                    return self._lock_pending_recovery_failed(
                        pending,
                        phase=(
                            'Trial boot fell back, but GRUB default could not be verified clean. '
                            'Password changes remain locked.'
                        ),
                        error=restore_err or 'GRUB state could not be verified clean.',
                    )

                self._sync_selected_from_active(active_id)
                self._sync_managed_features_from_active(active_id)
                self.pending_path.unlink(missing_ok=True)
                syncdir(self.state)
                self._delete_tx_base_snapshot(pending, active_id)
                return self.status(
                    state='rolled-back',
                    bootArmed=False,
                    phase=(
                        'Trial boot did not complete desktop sign-in; previous root snapshot kept as default.'
                        if trial_started
                        else 'Trial boot did not start; previous root snapshot kept as default.'
                    ),
                    error='',
                    recovery='Previous root snapshot is active and safe.',
                )

            if self._has_valid_good_marker(tx_id, pending_id):
                try:
                    return self._confirm_locked(already_confirmed=True)
                except (Failure, OSError) as error:
                    return self._lock_pending_recovery_failed(
                        pending,
                        phase=(
                            'Confirmed deployment could not finish GRUB/state cleanup; '
                            'password changes remain locked until verified.'
                        ),
                        error=str(error),
                        recovery=self._default_manual_recovery_guidance(),
                    )

            if self._health_check_fn is not None:
                try:
                    self._health_check_fn('system')
                except Failure:
                    try:
                        return self._rollback_locked(tx_id)
                    except (Failure, OSError) as error:
                        # Preserve the richer inner lock if _rollback_locked already wrote one
                        # (e.g. failed mid-GRUB with current bootId and rolledBackAt).
                        inner_pending = None
                        if self.pending_path.exists() and not self.pending_path.is_symlink():
                            with contextlib.suppress(Failure, OSError):
                                inner_pending = read(self.pending_path)
                        if (isinstance(inner_pending, dict)
                                and inner_pending.get('guard') == 'locked'
                                and inner_pending.get('phase') == 'rollback'):
                            inner_status, status_corrupt = self._inspect_status_file()
                            if (not status_corrupt
                                    and isinstance(inner_status, dict)
                                    and inner_status.get('state') == 'recovery-failed'):
                                return inner_status
                        return self._lock_pending_recovery_failed(
                            pending,
                            phase=(
                                'Automatic rollback after failed system health check did not '
                                'complete; password changes remain locked until recovered.'
                            ),
                            error=str(error),
                            recovery=self._default_manual_recovery_guidance(),
                            extra={
                                'phase': 'rollback',
                                'targetSnapshotId': previous_id,
                                'bootId': current_boot_id,
                            },
                        )

            if not pending.get('trialStarted'):
                atomic(
                    self.pending_path,
                    pending | {'trialStarted': True, 'trialBootId': current_boot_id},
                    0o600,
                )
            return self.status(
                state='awaiting-login',
                phase='Trial boot passed system health. Sign in to confirm the desktop.',
                error='',
            )

    def update_status(self) -> dict[str, Any]:
        """Return reconciled Arch update status with request/worker crash recovery."""
        from ... import automatic
        from ... import cli as shared_cli
        default_status = {'state': 'idle', 'base': 'arch'}
        loaded_status, status_corrupt = self._inspect_status_file()
        if status_corrupt:
            status = {
                'state': 'recovery-failed',
                'base': 'arch',
                'error': (
                    'Update status record is unreadable or malformed; '
                    'run `sudo cybexos-admin recover`.'
                ),
            }
        else:
            status = dict(loaded_status) if loaded_status else dict(default_status)
        now = float(self.now())
        status['base'] = 'arch'
        status['installedIdentity'] = arch_software.pacman_local_digest(self.live_root)

        identifiers = {
            (read(self.state / 'update-request.json', {}) or {}).get('id'),
            status.get('requestId'),
        } - {None, ''}
        requests: list[dict[str, Any]] = []
        for identifier in identifiers:
            try:
                requests.append(
                    shared_cli.request_status(identifier, self.state) | {'id': identifier},
                )
            except (Failure, OSError):
                continue
        latest = max(requests, key=lambda value: value.get('createdAt', 0)) if requests else {}
        if (latest and latest.get('id') != status.get('requestId')
                and latest.get('createdAt', 0) < status.get('startedAt', 0)):
            latest = {}
        if (latest.get('id') == status.get('requestId') and latest.get('state') == 'failed'
                and status.get('state') in BUSY):
            # Workers write status.json before recording request failure; re-read
            # once so a failure completing during pacman_local_digest() is never
            # misclassified as an interrupted worker.
            refreshed, refreshed_corrupt = self._inspect_status_file()
            if refreshed_corrupt:
                status |= {
                    'state': 'recovery-failed',
                    'error': (
                        'Update status record is unreadable or malformed; '
                        'run `sudo cybexos-admin recover`.'
                    ),
                }
            elif refreshed and refreshed.get('requestId') == status.get('requestId'):
                status |= refreshed
        status['request'] = latest
        if (latest.get('id') == status.get('requestId')
                and isinstance(latest.get('unit'), str) and latest['unit']):
            status['workerUnit'] = latest['unit']

        status['automatic'] = automatic.policy(self.state)
        try:
            status['channel'] = channels.selected(self.state, self.policy)
        except Failure:
            status['channel'] = {'selected': 'stable', 'declared': 'stable', 'override': False}

        try:
            conflicts_doc = read(self.conflicts_path, {}) or {}
        except (Failure, OSError):
            conflicts_doc = {}
        if isinstance(conflicts_doc, dict) and isinstance(conflicts_doc.get('conflicts'), list):
            status['etcConflicts'] = conflicts_doc['conflicts']
        else:
            status['etcConflicts'] = []

        device_firmware = status.get('firmware') or {}
        if device_firmware.get('needsReboot') and device_firmware.get('bootId'):
            if device_firmware['bootId'] != self.boot_id():
                status['firmware'] = device_firmware | {'needsReboot': False}
        suggested = status.get('restartRecommended')
        if suggested is not None and (
            status.get('state') != 'done'
            or not isinstance(suggested, dict)
            or suggested.get('bootId') != self.boot_id()
        ):
            status['restartRecommended'] = None

        if (latest.get('id') == status.get('requestId') and latest.get('state') == 'failed'
                and status.get('state') in BUSY):
            recovery = status['state'] in ('activating', 'recovering')
            status |= {
                'state': 'recovery-failed' if recovery else 'interrupted',
                'phase': (
                    'The update worker stopped. Restore the previous snapshot before continuing.'
                    if recovery
                    else (
                        'Firmware installation was interrupted. Check the device before retrying; '
                        'firmware cannot be rolled back.'
                        if status['state'] == 'firmware'
                        else 'Preparation stopped before applying changes. You can prepare again.'
                    )
                ),
                'error': latest.get('error', ''),
                'reviewToken': None,
                'progress': None,
                'finishedAt': latest.get('finishedAt', status.get('updatedAt', now)),
            }
            if device_firmware.get('state') == 'installing':
                message = (
                    'Firmware installation was interrupted. Check the device before retrying; '
                    'firmware cannot be rolled back.'
                )
                status['firmware'] = device_firmware | {'state': 'failed', 'error': message}
                pending_phase = None
                try:
                    pending_phase = (read(self.pending_path, {}) or {}).get('phase')
                except (Failure, OSError):
                    pending_phase = None
                if pending_phase == 'boot' or status.get('bootArmed'):
                    status.update(
                        state='awaiting-boot',
                        phase='Restart when ready to finish the system update.',
                    )

        tx_id = status.get('transaction')
        if (status.get('state') == 'ready'
                and isinstance(tx_id, str) and TX_ID_RE.fullmatch(tx_id)):
            record: dict[str, Any] | None = None
            try:
                loaded = read(self.tx(tx_id) / 'deployment.json')
                if isinstance(loaded, dict):
                    record = loaded
            except (Failure, OSError):
                record = None
            if record is None:
                record = {
                    'id': tx_id,
                    'createdAt': status.get('stagedAt') or status.get('startedAt'),
                }
            if self._stale_marker_for(record) is not None:
                status['state'] = 'stale'
                status['reviewToken'] = None
                status['phase'] = (
                    'Installed packages changed outside Cybex OS after staging. '
                    'Stage again before applying.'
                )

        busy = status.get('state') in BUSY
        end = now if busy else status.get('finishedAt') or status.get('updatedAt', now)
        status['phaseElapsedSeconds'] = max(0, int(end - status.get('phaseStartedAt', end)))
        status['elapsedSeconds'] = max(
            0, int(end - status.get('operationStartedAt', status.get('startedAt', end))),
        )
        return status

    def update_history(self) -> list[dict[str, Any]]:
        found = []
        for tx_dir in sorted((self.state / 'transactions').glob('*')):
            if (tx_dir / 'deployment.json').exists():
                found.append(read(tx_dir / 'deployment.json') | {
                    'good': (tx_dir / 'good.json').exists(),
                    'failed': read(tx_dir / 'failed.json'),
                    'retired': (tx_dir / 'retired.json').exists(),
                    'outcome': read(tx_dir / 'outcome.json'),
                })
        return found

    def update_log(self, transaction: str) -> str:
        tx_dir = self.tx(transaction)
        path = tx_dir / 'build.log'
        if not path.is_file():
            raise Failure('No build log for this deployment.')
        with path.open('r', errors='replace') as stream:
            return ''.join(log_line(line) for line in stream)

    def retry_failed(self, transaction: str) -> dict[str, Any]:
        self._ensure_state_dirs()
        tx_dir = self.tx(transaction)
        if not (tx_dir / 'failed.json').exists():
            raise Failure('No failed deployment found.')
        with locked(self.state / 'operation.lock'):
            atomic(tx_dir / 'retry-authorized.json', {'authorizedAt': float(self.now())})
        return {'retryAuthorized': transaction, 'sameSystemDeployments': [transaction]}
