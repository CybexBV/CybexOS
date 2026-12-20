"""Btrfs subvolume lifecycle, active root detection and space guards for Arch Linux."""
from __future__ import annotations

import contextlib
import os
from pathlib import Path
import re
from typing import Any

from ...common import CommandFailure, Failure, Runner

ROOTS_PREFIX = '@roots'
PERSISTENT_SUBVOLS = ('@var', '@home', '@var_log', '@var_cache_pacman')
DEFAULT_TOPLEVEL_MOUNT = Path('/run/cybexos-btrfs')
DEFAULT_ROOTS_DIR = DEFAULT_TOPLEVEL_MOUNT / ROOTS_PREFIX
LEGACY_ROOTS_DIR = Path('/mnt/cybexos-btrfs/@roots')

DEFAULT_MIN_ROOT_BYTES = 4 * 1024**3
DEFAULT_MIN_METADATA_BYTES = 256 * 1024**2
DEFAULT_MIN_EFI_BYTES = 128 * 1024**2

ROOT_ID_RE = re.compile(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$')
_SIZE_USED_RE = re.compile(r'Size:\s*(\d+),\s*Used:\s*(\d+)')
_BYTES_RE = re.compile(r'(\d+)')
_SUBVOL_OPT_RE = re.compile(r'(?:^|,)subvol=/?([^,\s]+)')
_SOURCE_SUBVOL_RE = re.compile(r'\[/?([^\]]+)\]$')
_FS_UUID_RE = re.compile(r'^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$')


def _fmt_bytes(value: int) -> str:
    if value >= 1024**3:
        return f'{value / 1024**3:.1f} GiB'
    if value >= 1024**2:
        return f'{value / 1024**2:.0f} MiB'
    return f'{value} B'


def valid_root_id(root_id: str) -> str:
    """Validate a snapshot identifier used under `@roots/<id>`."""
    if (not isinstance(root_id, str) or not ROOT_ID_RE.fullmatch(root_id)
            or root_id in ('.', '..') or '/' in root_id):
        raise Failure(f'Invalid root snapshot identifier: {root_id!r}')
    return root_id


def subvol_name(root_id: str, *, base: bool = False) -> str:
    """Return `@roots/<id>` or `@roots/<id>-base` for a validated root ID."""
    clean = valid_root_id(root_id)
    if base:
        clean = clean if clean.endswith('-base') else f'{clean}-base'
    return f'{ROOTS_PREFIX}/{clean}'


def root_id_from_subvol(subvol: str) -> str:
    """Extract `<id>` from `@roots/<id>` (with or without leading slash)."""
    normalized = subvol.strip().lstrip('/')
    prefix = ROOTS_PREFIX + '/'
    if not normalized.startswith(prefix):
        raise Failure(f'Active root subvolume is not managed under {ROOTS_PREFIX}: {subvol!r}')
    return valid_root_id(normalized[len(prefix):])


def _unescape_mountinfo(field: str) -> str:
    return (field.replace('\\040', ' ')
            .replace('\\011', '\t')
            .replace('\\012', '\n')
            .replace('\\134', '\\'))


def parse_mountinfo_subvol(text: str, target: str = '/') -> str | None:
    """Parse the active Btrfs subvolume mounted at `target` from `/proc/self/mountinfo`."""
    found: str | None = None
    for line in text.splitlines():
        if ' - ' not in line:
            continue
        left, right = line.split(' - ', 1)
        left_parts = left.split()
        right_parts = right.split()
        if len(left_parts) < 6 or len(right_parts) < 3:
            continue
        mount_point = _unescape_mountinfo(left_parts[4])
        if mount_point != target:
            continue
        fstype = right_parts[0]
        if fstype != 'btrfs':
            continue
        super_opts = right_parts[2]
        match = _SUBVOL_OPT_RE.search(super_opts)
        if match:
            found = match.group(1).lstrip('/')
            continue
        mount_root = _unescape_mountinfo(left_parts[3]).lstrip('/')
        if mount_root:
            found = mount_root
    return found


def parse_findmnt_subvol(output: str) -> str | None:
    """Parse `findmnt -n -o SOURCE,OPTIONS --target /` output for a Btrfs subvolume."""
    for line in output.splitlines():
        parts = line.strip().split(None, 1)
        if not parts:
            continue
        source = parts[0]
        options = parts[1] if len(parts) > 1 else ''
        match = _SUBVOL_OPT_RE.search(options)
        if match:
            return match.group(1).lstrip('/')
        src_match = _SOURCE_SUBVOL_RE.search(source)
        if src_match:
            return src_match.group(1).lstrip('/')
    return None


def active_root_subvol(
    *,
    mountinfo_path: str | Path = '/proc/self/mountinfo',
    run: Any = None,
) -> str:
    """Detect the currently mounted Btrfs root subvolume (e.g. `@roots/<id>`)."""
    info = Path(mountinfo_path)
    if info.is_file():
        try:
            detected = parse_mountinfo_subvol(info.read_text(encoding='utf-8', errors='replace'))
        except OSError:
            detected = None
        if detected:
            return detected
    runner = run or Runner()
    try:
        output = runner('findmnt', '-n', '-o', 'SOURCE,OPTIONS', '--target', '/', timeout=30)
    except (Failure, OSError) as error:
        raise Failure('Could not determine the active Btrfs root subvolume.') from error
    detected = parse_findmnt_subvol(output)
    if not detected:
        raise Failure('Active root filesystem is not a Btrfs subvolume.')
    return detected


def active_root_id(
    *,
    mountinfo_path: str | Path = '/proc/self/mountinfo',
    run: Any = None,
) -> str:
    """Return the active root snapshot ID `<id>` from `@roots/<id>`."""
    return root_id_from_subvol(active_root_subvol(mountinfo_path=mountinfo_path, run=run))


def parse_btrfs_usage(text: str) -> dict[str, int]:
    """Parse `btrfs filesystem usage -b <mount>` output into exact byte counts."""
    device_size: int | None = None
    unallocated: int | None = None
    free_estimated: int | None = None
    data_size = 0
    data_used = 0
    data_dup = 1
    meta_size = 0
    meta_used = 0
    meta_dup = 1
    saw_meta = False
    saw_data = False

    for raw in text.splitlines():
        line = raw.strip()
        if line.startswith('Device size:'):
            match = _BYTES_RE.search(line.split(':', 1)[1])
            if match:
                device_size = int(match.group(1))
        elif line.startswith('Device unallocated:'):
            match = _BYTES_RE.search(line.split(':', 1)[1])
            if match:
                unallocated = int(match.group(1))
        elif line.startswith('Free (estimated):'):
            match = _BYTES_RE.search(line.split(':', 1)[1])
            if match:
                free_estimated = int(match.group(1))
        elif line.startswith('Data,'):
            match = _SIZE_USED_RE.search(line)
            if match:
                saw_data = True
                data_size += int(match.group(1))
                data_used += int(match.group(2))
                profile = line.split(':', 1)[0].upper()
                if any(tag in profile for tag in ('DUP', 'RAID1', 'RAID10')):
                    data_dup = max(data_dup, 2)
        elif line.startswith('Metadata,'):
            match = _SIZE_USED_RE.search(line)
            if match:
                saw_meta = True
                meta_size += int(match.group(1))
                meta_used += int(match.group(2))
                profile = line.split(':', 1)[0].upper()
                if any(tag in profile for tag in ('DUP', 'RAID1', 'RAID10')):
                    meta_dup = max(meta_dup, 2)

    if unallocated is None or not saw_meta or (free_estimated is None and not saw_data):
        raise Failure('Could not parse Btrfs filesystem usage output.')

    data_free = (
        free_estimated
        if free_estimated is not None
        else max(0, data_size - data_used) + unallocated // data_dup
    )
    meta_free = max(0, meta_size - meta_used) + unallocated // meta_dup
    return {
        'deviceSize': device_size or (data_size + meta_size + unallocated),
        'unallocated': unallocated,
        'dataSize': data_size,
        'dataUsed': data_used,
        'dataFree': data_free,
        'metadataSize': meta_size,
        'metadataUsed': meta_used,
        'metadataFree': meta_free,
    }


def check_space(
    root_mount: str | Path = '/',
    efi_mount: str | Path = '/efi',
    *,
    min_root_bytes: int = DEFAULT_MIN_ROOT_BYTES,
    min_metadata_bytes: int = DEFAULT_MIN_METADATA_BYTES,
    min_efi_bytes: int = DEFAULT_MIN_EFI_BYTES,
    run: Any = None,
    statvfs: Any = os.statvfs,
) -> dict[str, int]:
    """Verify Btrfs data, Btrfs metadata, and `/efi` FAT32 free space before staging."""
    runner = run or Runner()
    try:
        usage_output = runner(
            'btrfs', 'filesystem', 'usage', '-b', str(root_mount), timeout=60,
        )
    except (CommandFailure, Failure, OSError) as error:
        raise Failure(
            f'Could not inspect Btrfs free space on {root_mount}. '
            'No snapshot was created.'
        ) from error
    usage = parse_btrfs_usage(usage_output)
    if usage['dataFree'] < min_root_bytes:
        raise Failure(
            f'Not enough free space on the system disk to stage an update: '
            f'{_fmt_bytes(usage["dataFree"])} free, at least {_fmt_bytes(min_root_bytes)} needed. '
            'Run cybex cleanup to free old snapshots before retrying.'
        )
    if usage['metadataFree'] < min_metadata_bytes:
        raise Failure(
            f'Not enough Btrfs metadata space to stage an update: '
            f'{_fmt_bytes(usage["metadataFree"])} free, '
            f'at least {_fmt_bytes(min_metadata_bytes)} needed. '
            'Run cybex cleanup or free space on the system disk before retrying.'
        )

    try:
        efi_stat = statvfs(str(efi_mount))
    except OSError as error:
        raise Failure(
            f'Could not inspect EFI system partition space at {efi_mount}. '
            'Ensure /efi is mounted before updating.'
        ) from error
    efi_free = int(efi_stat.f_bavail * efi_stat.f_frsize)
    efi_total = int(efi_stat.f_blocks * efi_stat.f_frsize)
    if efi_free < min_efi_bytes:
        raise Failure(
            f'Not enough free space on the EFI system partition ({efi_mount}): '
            f'{_fmt_bytes(efi_free)} free, at least {_fmt_bytes(min_efi_bytes)} needed. '
            'Run cybex cleanup to prune old boot kernels before retrying.'
        )

    return {
        'rootTotal': usage['deviceSize'],
        'rootFree': usage['dataFree'],
        'metadataFree': usage['metadataFree'],
        'efiTotal': efi_total,
        'efiFree': efi_free,
    }


def list_snapshots(roots_dir: str | Path) -> list[str]:
    """List root snapshot directory names under the mounted `@roots` directory."""
    directory = Path(roots_dir)
    if not directory.is_dir():
        return []
    return sorted(
        entry.name for entry in directory.iterdir()
        if entry.is_dir() and not entry.is_symlink() and ROOT_ID_RE.fullmatch(entry.name)
    )


def list_roots(roots_dir: str | Path) -> list[str]:
    """Alias for `list_snapshots` returning all managed `@roots/*` subvolume names."""
    return list_snapshots(roots_dir)


def snapshot(
    source: str | Path,
    dest: str | Path,
    *,
    readonly: bool = False,
    run: Any = None,
) -> Path:
    """Create a writable or read-only Btrfs snapshot from `source` to `dest`."""
    src = Path(source)
    dst = Path(dest)
    if not src.exists():
        raise Failure(f'Snapshot source does not exist: {src}')
    if dst.exists():
        raise Failure(f'Snapshot destination already exists: {dst}')
    dst.parent.mkdir(parents=True, exist_ok=True)
    runner = run or Runner()
    cmd = ['btrfs', 'subvolume', 'snapshot']
    if readonly:
        cmd.append('-r')
    cmd.extend([str(src), str(dst)])
    try:
        runner(*cmd, timeout=300)
    except (CommandFailure, OSError) as error:
        raise Failure(f'Could not create Btrfs snapshot {dst.name}.') from error
    return dst


def set_readonly(path: str | Path, readonly: bool, *, run: Any = None) -> None:
    """Toggle the Btrfs read-only property on a subvolume."""
    runner = run or Runner()
    flag = 'true' if readonly else 'false'
    try:
        runner('btrfs', 'property', 'set', '-ts', str(path), 'ro', flag, timeout=60)
    except (CommandFailure, OSError) as error:
        raise Failure(f'Could not set read-only={flag} on snapshot {Path(path).name}.') from error


def list_nested_subvolumes(path: str | Path, *, run: Any = None) -> list[str]:
    """Return nested subvolume paths inside `path` reported by `btrfs subvolume list -o`."""
    runner = run or Runner()
    try:
        output = runner('btrfs', 'subvolume', 'list', '-o', str(path), timeout=60)
    except (CommandFailure, OSError) as error:
        raise Failure(f'Could not inspect nested subvolumes under {Path(path).name}.') from error
    nested = []
    for line in output.splitlines():
        if ' path ' in line:
            rel = line.split(' path ', 1)[1].strip()
            if rel:
                nested.append(rel)
    return nested


def _is_protected_name(name: str, protected_ids: set[str], active_id: str | None) -> bool:
    if name in PERSISTENT_SUBVOLS or name.startswith('@'):
        return True
    canonical = name[:-len('-base')] if name.endswith('-base') else name
    if active_id is not None and (name == active_id or canonical == active_id):
        return True
    return name in protected_ids or canonical in protected_ids


def _resolve_nested_subvol(target: Path, item: str) -> Path:
    """Resolve a `btrfs subvolume list -o` path strictly inside `target`.

    `btrfs subvolume list -o <path>` reports paths relative to `subvolid=5`
    (e.g. `@roots/<snap>/var/lib/machines`), so resolve against the top-level
    mountpoint (`roots_dir.parent`) first, while still supporting relative
    paths returned by mocks and refusing anything outside `target`.
    """
    clean = item.strip().lstrip('/')
    if not clean or '..' in Path(clean).parts:
        raise Failure(f'Unsafe nested subvolume path {item!r} under "{target.name}".')
    toplevel = target.parent.parent
    roots_prefix = f'{target.parent.name}/{target.name}/'
    if clean.startswith(roots_prefix):
        candidate = toplevel / clean
    elif clean.startswith(f'{target.name}/'):
        candidate = target.parent / clean
    else:
        candidate = target / clean
    resolved_target = target.resolve()
    resolved_cand = candidate.resolve()
    if not resolved_cand.is_relative_to(resolved_target) or resolved_cand == resolved_target:
        raise Failure(
            f'Refused to delete nested subvolume "{item}" outside "{target.name}".'
        )
    return candidate


def delete_snapshot(
    path: str | Path,
    *,
    protected_ids: set[str] | frozenset[str] = frozenset(),
    active_id: str | None = None,
    run: Any = None,
    allow_nested: bool = False,
) -> bool:
    """Safely delete a Btrfs root snapshot with protected-root and nested-subvolume guards."""
    target = Path(path)
    name = target.name
    protected = set(protected_ids)
    if _is_protected_name(name, protected, active_id):
        raise Failure(
            f'Refused to delete protected root snapshot "{name}". '
            'Active, confirmed, pending and recovery snapshots cannot be removed.'
        )
    if target.is_symlink():
        raise Failure(f'Refused to delete symlinked snapshot path: {target}')
    if not target.exists():
        return False

    runner = run or Runner()
    nested = list_nested_subvolumes(target, run=runner)
    if nested:
        for item in nested:
            base = Path(item).name
            if _is_protected_name(base, protected, active_id):
                raise Failure(
                    f'Snapshot "{name}" contains protected nested subvolume "{item}"; '
                    'deletion refused.'
                )
        if not allow_nested:
            raise Failure(
                f'Snapshot "{name}" contains nested Btrfs subvolumes ({", ".join(nested[:5])}); '
                'deletion refused to prevent unintended data loss.'
            )
        # Delete deepest nested subvolumes first.
        for item in sorted(nested, key=lambda p: p.count('/'), reverse=True):
            sub_target = _resolve_nested_subvol(target, item)
            if sub_target.exists():
                try:
                    runner('btrfs', 'subvolume', 'delete', str(sub_target), timeout=180)
                except (CommandFailure, OSError) as error:
                    raise Failure(f'Could not delete nested subvolume "{item}".') from error

    # Read-only snapshots (such as `@roots/<id>-base`) may need ro=false on some kernels/tools.
    if name.endswith('-base'):
        with contextlib.suppress(Failure):
            set_readonly(target, False, run=runner)

    try:
        runner('btrfs', 'subvolume', 'delete', str(target), timeout=300)
    except (CommandFailure, OSError) as error:
        raise Failure(f'Could not delete Btrfs snapshot "{name}".') from error
    return True


def root_device(live_root: str | Path = '/', *, run: Any = None) -> str:
    """Resolve the underlying block device backing the Btrfs root filesystem."""
    runner = run or Runner()
    try:
        output = runner('findmnt', '-n', '-o', 'SOURCE', '--target', str(live_root), timeout=30)
    except (CommandFailure, Failure, OSError) as error:
        raise Failure(
            f'Could not determine the Btrfs block device backing {live_root}.'
        ) from error
    source = output.strip().splitlines()[0].split('[')[0].strip() if output.strip() else ''
    if not source:
        raise Failure(f'Root filesystem at {live_root} has no discoverable block device.')
    return source


def _mountinfo_entry(
    mountpoint: Path,
    mountinfo_path: str | Path = '/proc/self/mountinfo',
) -> tuple[str, str, str, str, str] | None:
    """Return `(fstype, mount_source, super_opts, mount_root, mount_opts)` for `mountpoint`."""
    info = Path(mountinfo_path)
    if not info.is_file():
        return None
    try:
        text = info.read_text(encoding='utf-8', errors='replace')
    except OSError:
        return None
    targets = {str(mountpoint)}
    with contextlib.suppress(OSError):
        targets.add(str(mountpoint.resolve()))
    found: tuple[str, str, str, str, str] | None = None
    for line in text.splitlines():
        if ' - ' not in line:
            continue
        left, right = line.split(' - ', 1)
        left_parts = left.split()
        right_parts = right.split()
        if len(left_parts) < 6 or len(right_parts) < 3:
            continue
        mp = _unescape_mountinfo(left_parts[4])
        if mp not in targets:
            continue
        mount_root = _unescape_mountinfo(left_parts[3])
        mount_opts = left_parts[5]
        mount_source = _unescape_mountinfo(right_parts[1])
        found = (right_parts[0], mount_source, right_parts[2], mount_root, mount_opts)
    return found


def _same_device(left: str, right: str) -> bool:
    if left == right:
        return True
    try:
        lp, rp = Path(left), Path(right)
        if lp.exists() and rp.exists():
            ls, rs = os.stat(lp), os.stat(rp)
            if ls.st_rdev and rs.st_rdev and ls.st_rdev == rs.st_rdev:
                return True
            if lp.resolve() == rp.resolve():
                return True
    except OSError:
        pass
    return False


def _extract_uuid(output: str) -> str:
    for raw in output.splitlines():
        candidate = raw.strip()
        if _FS_UUID_RE.fullmatch(candidate):
            return candidate.lower()
    return ''


def _mount_matches_source(
    target: Path,
    mount_source: str,
    expected_source: str,
    *,
    run: Any,
) -> bool:
    if _same_device(mount_source, expected_source):
        return True
    try:
        target_uuid = _extract_uuid(
            run('findmnt', '-n', '-o', 'UUID', '--target', str(target), timeout=30)
        )
    except (CommandFailure, Failure, OSError):
        return False
    if not target_uuid:
        return False
    expected_uuid = ''
    try:
        expected_uuid = _extract_uuid(
            run('findmnt', '-n', '-o', 'UUID', '--source', expected_source, timeout=30)
        )
    except (CommandFailure, Failure, OSError):
        expected_uuid = ''
    if not expected_uuid:
        try:
            expected_uuid = _extract_uuid(
                run('blkid', '-s', 'UUID', '-o', 'value', expected_source, timeout=30)
            )
        except (CommandFailure, Failure, OSError):
            expected_uuid = ''
    return bool(expected_uuid and target_uuid == expected_uuid)


@contextlib.contextmanager
def mount_toplevel(
    source: str,
    mountpoint: str | Path = DEFAULT_TOPLEVEL_MOUNT,
    *,
    run: Any = None,
    mountinfo_path: str | Path = '/proc/self/mountinfo',
):
    """Mount the top-level Btrfs subvolume (`subvolid=5`) temporarily for `@roots` management."""
    if not isinstance(source, str) or not source.strip():
        raise Failure('Missing Btrfs block device for top-level subvolume mount.')
    runner = run or Runner()
    target = Path(mountpoint)
    target.mkdir(mode=0o700, parents=True, exist_ok=True)
    mounted_by_us = False
    existing = _mountinfo_entry(target, mountinfo_path=mountinfo_path)
    if existing is not None:
        fstype, mount_source, super_opts, mount_root, mount_opts = existing
        opts = super_opts.split(',')
        if (fstype != 'btrfs' or mount_root != '/'
                or ('subvolid=' in super_opts and 'subvolid=5' not in opts)):
            raise Failure(
                f'Mountpoint {target} is already mounted with unexpected filesystem '
                f'({fstype}, root={mount_root}).'
            )
        if 'noexec' in mount_opts.split(','):
            raise Failure(
                f'Mountpoint {target} is already mounted with noexec; unmount it before retrying.'
            )
        if not _mount_matches_source(target, mount_source, source, run=runner):
            raise Failure(
                f'Mountpoint {target} is already mounted from a different device '
                f'({mount_source}; expected {source}).'
            )
    else:
        try:
            runner(
                'mount', '-t', 'btrfs', '-o', 'nosuid,nodev,subvolid=5',
                source, str(target), timeout=60,
            )
        except (CommandFailure, Failure, OSError) as error:
            raise Failure(
                f'Could not mount the Btrfs top-level subvolume (subvolid=5) at {target}.'
            ) from error
        mounted_by_us = True
    body_failed = False
    try:
        yield target
    except BaseException:
        body_failed = True
        raise
    finally:
        if mounted_by_us:
            try:
                runner('umount', str(target), timeout=60)
            except (CommandFailure, Failure, OSError) as error:
                if not body_failed:
                    raise Failure(
                        f'Could not unmount the Btrfs top-level subvolume at {target}.'
                    ) from error


@contextlib.contextmanager
def toplevel_roots(
    roots_dir: str | Path | None = None,
    *,
    live_root: str | Path = '/',
    mountpoint: str | Path = DEFAULT_TOPLEVEL_MOUNT,
    run: Any = None,
    mountinfo_path: str | Path = '/proc/self/mountinfo',
):
    """Yield the mounted `@roots` directory, mounting `subvolid=5` privately unless overridden.

    Tests may inject an explicit temporary `roots_dir`. When using the default
    system roots path (or `None`), the Btrfs top-level subvolume (`subvolid=5`)
    is mounted privately under `/run/cybexos-btrfs` and unmounted in `finally`,
    failing closed if the mount fails or `@roots` is absent.
    """
    if roots_dir is not None:
        custom = Path(roots_dir)
        if custom not in (DEFAULT_ROOTS_DIR, LEGACY_ROOTS_DIR):
            if custom.resolve() == Path('/'):
                raise Failure('Refusing to use / directly as the Btrfs @roots directory.')
            yield custom
            return
    source = root_device(live_root, run=run)
    with mount_toplevel(source, mountpoint, run=run, mountinfo_path=mountinfo_path) as top:
        roots = top / ROOTS_PREFIX
        if not roots.is_dir():
            raise Failure(
                f'Btrfs top-level subvolume does not contain {ROOTS_PREFIX} at {roots}.'
            )
        yield roots
