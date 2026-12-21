"""3-way `/etc` reconciliation and human-account merge for Arch Linux root snapshots."""
from __future__ import annotations

import contextlib
import errno
import os
from pathlib import Path
import shutil
import stat
import time
from typing import Any

from ...common import Failure, atomic

HUMAN_UID_MIN = 1000
HUMAN_UID_MAX = 60000
HUMAN_GID_MIN = 1000
HUMAN_GID_MAX = 60000

ACCOUNT_FILES = ('passwd', 'shadow', 'group', 'gshadow')
ACCOUNT_DEFAULT_MODES = {
    'passwd': 0o644,
    'group': 0o644,
    'shadow': 0o600,
    'gshadow': 0o600,
}

# Live machine-state files modified directly on the running root after staging.
LIVE_STATE_FILES = frozenset({
    'localtime',
    'locale.conf',
    'vconsole.conf',
    'hostname',
    'cybexos/machine.json',
    'machine-id',
    'adjtime',
})
LIVE_STATE_PREFIXES = ('NetworkManager/system-connections/',)

# Files owned exclusively by the candidate root (never merged from live).
DEFAULT_CANDIDATE_WINS = frozenset({
    'cybexos/components.json',
    'cybexos/managed-features.json',
    'cybexos/software.json',
    'cybexos/software-selected.json',
    'cybexos/release.json',
})
CYBEX_MANAGED_PREFIXES = ('cybexos/',)
SKIP_PREFIXES = ('pacman.d/gnupg/',)

CONFLICT_SUFFIX = '.cybexos-conflict'
BACKUP_SUFFIX = '.cybexos-backup'


@contextlib.contextmanager
def _public_umask(mask: int = 0o022):
    """Temporarily apply a public umask (0022) while writing candidate root files/dirs."""
    previous = os.umask(mask)
    try:
        yield
    finally:
        os.umask(previous)


def _is_human_id(value: int, name: str, minimum: int, maximum: int) -> bool:
    return name != 'nobody' and minimum <= value < maximum


def _parse_colon_lines(text: str, min_fields: int) -> list[list[str]]:
    entries: list[list[str]] = []
    for raw in text.splitlines():
        if not raw or raw.startswith('#'):
            continue
        parts = raw.split(':')
        if len(parts) < min_fields or not parts[0]:
            continue
        entries.append(parts)
    return entries


def _format_colon_lines(entries: list[list[str]]) -> str:
    if not entries:
        return ''
    return '\n'.join(':'.join(parts) for parts in entries) + '\n'


def _parse_int(value: str) -> int | None:
    try:
        return int(value)
    except ValueError:
        return None


def merge_passwd(live_text: str, target_text: str) -> tuple[str, set[str], set[str]]:
    """Merge `/etc/passwd`: human accounts (`1000 <= UID < 60000`) from live, system from target.

    Returns `(merged_text, live_human_users, target_human_users)`.
    """
    live_entries = _parse_colon_lines(live_text, 7)
    target_entries = _parse_colon_lines(target_text, 7)

    live_humans: list[list[str]] = []
    live_human_names: set[str] = set()
    for parts in live_entries:
        uid = _parse_int(parts[2])
        if uid is not None and _is_human_id(uid, parts[0], HUMAN_UID_MIN, HUMAN_UID_MAX):
            live_humans.append(parts)
            live_human_names.add(parts[0])

    target_systems: list[list[str]] = []
    target_human_names: set[str] = set()
    for parts in target_entries:
        uid = _parse_int(parts[2])
        if uid is not None and _is_human_id(uid, parts[0], HUMAN_UID_MIN, HUMAN_UID_MAX):
            target_human_names.add(parts[0])
        else:
            if parts[0] not in live_human_names:
                target_systems.append(parts)

    merged = target_systems + live_humans
    return _format_colon_lines(merged), live_human_names, target_human_names


def merge_shadow(
    live_text: str,
    target_text: str,
    live_human_users: set[str],
    target_human_users: set[str],
) -> str:
    """Merge `/etc/shadow`: preserve live human password hashes & revocations; keep system rows."""
    live_by_name = {parts[0]: parts for parts in _parse_colon_lines(live_text, 2)}
    target_entries = _parse_colon_lines(target_text, 2)
    all_humans = live_human_users | target_human_users

    merged: list[list[str]] = []
    seen: set[str] = set()
    for parts in target_entries:
        name = parts[0]
        if name in all_humans:
            continue
        merged.append(parts)
        seen.add(name)

    for parts in _parse_colon_lines(live_text, 2):
        name = parts[0]
        if name in live_human_users and name not in seen:
            merged.append(live_by_name[name])
            seen.add(name)

    return _format_colon_lines(merged)


def _merge_member_list(
    live_members_csv: str,
    target_members_csv: str,
    live_humans: set[str],
    all_humans: set[str],
) -> str:
    live_members = [m for m in live_members_csv.split(',') if m]
    target_members = [m for m in target_members_csv.split(',') if m]
    # Keep non-human (system) members from target; reconcile human memberships from live.
    system_members = [m for m in target_members if m not in all_humans]
    human_members = [m for m in live_members if m in live_humans]
    combined: list[str] = []
    for member in system_members + human_members:
        if member not in combined:
            combined.append(member)
    return ','.join(combined)


def _vendor_groups(etc: Path) -> set[str]:
    """Only installed vendor packages declare groups in sysusers.d."""
    names = set()
    for path in (etc.parent / 'usr/lib/sysusers.d').glob('cybexos-vendor-*.conf'):
        for line in path.read_text(encoding='utf-8').splitlines():
            fields = line.split()
            if len(fields) >= 3 and fields[0] == 'g' and fields[2].isdigit():
                names.add(fields[1])
    return names


def merge_group(
    live_text: str,
    target_text: str,
    live_human_users: set[str],
    target_human_users: set[str],
    vendor_groups: frozenset[str] | set[str] = frozenset(),
) -> tuple[str, set[str], set[str]]:
    """Merge `/etc/group`: system groups from target with live human memberships."""
    live_entries = _parse_colon_lines(live_text, 4)
    target_entries = _parse_colon_lines(target_text, 4)
    all_humans = live_human_users | target_human_users

    live_by_name = {parts[0]: parts for parts in live_entries}
    live_human_groups: list[list[str]] = []
    live_human_group_names: set[str] = set()
    for parts in live_entries:
        gid = _parse_int(parts[2])
        if (parts[0] not in vendor_groups and gid is not None
                and _is_human_id(gid, parts[0], HUMAN_GID_MIN, HUMAN_GID_MAX)):
            live_human_groups.append(parts)
            live_human_group_names.add(parts[0])

    merged: list[list[str]] = []
    target_human_group_names: set[str] = set()
    for parts in target_entries:
        gname = parts[0]
        gid = _parse_int(parts[2])
        if gname in vendor_groups:
            # A new personal group may have appeared since staging.
            for other in live_human_groups:
                if _parse_int(other[2]) == gid:
                    raise Failure(f'GID {gid} for {gname} already belongs to {other[0]}')
        elif gid is not None and _is_human_id(gid, gname, HUMAN_GID_MIN, HUMAN_GID_MAX):
            target_human_group_names.add(gname)
            continue
        if gname in live_human_group_names:
            continue
        live_row = live_by_name.get(gname)
        live_csv = live_row[3] if live_row and len(live_row) >= 4 else ''
        reconciled_members = _merge_member_list(live_csv, parts[3], live_human_users, all_humans)
        merged.append([parts[0], parts[1], parts[2], reconciled_members])

    merged.extend(live_human_groups)
    return _format_colon_lines(merged), live_human_group_names, target_human_group_names


def merge_gshadow(
    live_text: str,
    target_text: str,
    live_human_users: set[str],
    target_human_users: set[str],
    live_human_groups: set[str],
    target_human_groups: set[str],
) -> str:
    """Merge `/etc/gshadow` mirroring `merge_group`."""
    live_entries = _parse_colon_lines(live_text, 4)
    target_entries = _parse_colon_lines(target_text, 4)
    live_by_name = {parts[0]: parts for parts in live_entries}
    all_humans = live_human_users | target_human_users
    all_human_groups = live_human_groups | target_human_groups

    merged: list[list[str]] = []
    seen: set[str] = set()
    for parts in target_entries:
        gname = parts[0]
        if gname in all_human_groups:
            continue
        live_row = live_by_name.get(gname)
        live_admins = live_row[2] if live_row and len(live_row) >= 4 else ''
        live_members = live_row[3] if live_row and len(live_row) >= 4 else ''
        admins = _merge_member_list(live_admins, parts[2], live_human_users, all_humans)
        members = _merge_member_list(live_members, parts[3], live_human_users, all_humans)
        merged.append([gname, parts[1], admins, members])
        seen.add(gname)

    for parts in live_entries:
        gname = parts[0]
        if gname in live_human_groups and gname not in seen:
            merged.append(parts)
            seen.add(gname)

    return _format_colon_lines(merged)


def _file_mode(path: Path, fallback: int) -> int:
    try:
        return stat.S_IMODE(os.lstat(path).st_mode)
    except OSError:
        return fallback


def _file_owner(path: Path) -> tuple[int, int] | None:
    try:
        st = os.lstat(path)
        return st.st_uid, st.st_gid
    except OSError:
        return None


def _preserve_owner(path: Path, owner: tuple[int, int] | None, *, symlink: bool = False) -> None:
    if owner is None or os.geteuid() != 0:
        return
    uid, gid = owner
    if symlink:
        os.lchown(path, uid, gid)
    else:
        os.chown(path, uid, gid)


def _read_text_with_mode(path: Path, default_mode: int) -> tuple[str | None, int]:
    if not path.exists():
        return None, default_mode
    mode = _file_mode(path, default_mode)
    # Handle 0o000 shadow/gshadow files cleanly when running as non-root in tests
    # or root in production: root ignores mode bits, non-root cannot read 0o000.
    try:
        return path.read_text(encoding='utf-8'), mode
    except PermissionError as error:
        raise Failure(f'Cannot read {path}: insufficient permissions.') from error


def reconcile_accounts(live_etc: str | Path, target_etc: str | Path) -> dict[str, Any]:
    """Reconcile human accounts (`UID >= 1000`) from `live_etc` into `target_etc`."""
    with _public_umask(0o022):
        return _reconcile_accounts_inner(live_etc, target_etc)


def _reconcile_accounts_inner(live_etc: str | Path, target_etc: str | Path) -> dict[str, Any]:
    live = Path(live_etc)
    target = Path(target_etc)
    live_passwd, passwd_mode = _read_text_with_mode(
        live / 'passwd', ACCOUNT_DEFAULT_MODES['passwd'],
    )
    target_passwd, target_passwd_mode = _read_text_with_mode(
        target / 'passwd', ACCOUNT_DEFAULT_MODES['passwd'],
    )
    if live_passwd is None or target_passwd is None:
        return {'humanUsers': [], 'files': []}

    passwd_owner = _file_owner(live / 'passwd') or _file_owner(target / 'passwd')
    merged_passwd, live_humans, target_humans = merge_passwd(live_passwd, target_passwd)
    atomic(target / 'passwd', merged_passwd.encode('utf-8'), passwd_mode or target_passwd_mode)
    _preserve_owner(target / 'passwd', passwd_owner)
    written = ['passwd']

    live_shadow, shadow_mode = _read_text_with_mode(
        live / 'shadow', ACCOUNT_DEFAULT_MODES['shadow'],
    )
    target_shadow, target_shadow_mode = _read_text_with_mode(
        target / 'shadow', ACCOUNT_DEFAULT_MODES['shadow'],
    )
    if live_shadow is not None and target_shadow is not None:
        # Preserve exact strict mode (0o000 or 0o600/0o400) and ownership from live/target.
        shadow_owner = _file_owner(live / 'shadow') or _file_owner(target / 'shadow')
        final_shadow_mode = shadow_mode if (live / 'shadow').exists() else target_shadow_mode
        if final_shadow_mode & 0o077:
            final_shadow_mode = ACCOUNT_DEFAULT_MODES['shadow']
        merged_shadow = merge_shadow(live_shadow, target_shadow, live_humans, target_humans)
        atomic(target / 'shadow', merged_shadow.encode('utf-8'), final_shadow_mode)
        _preserve_owner(target / 'shadow', shadow_owner)
        written.append('shadow')

    live_group, group_mode = _read_text_with_mode(live / 'group', ACCOUNT_DEFAULT_MODES['group'])
    target_group, target_group_mode = _read_text_with_mode(
        target / 'group', ACCOUNT_DEFAULT_MODES['group'],
    )
    live_human_groups: set[str] = set()
    target_human_groups: set[str] = set()
    if live_group is not None and target_group is not None:
        group_owner = _file_owner(live / 'group') or _file_owner(target / 'group')
        merged_group, live_human_groups, target_human_groups = merge_group(
            live_group, target_group, live_humans, target_humans,
            _vendor_groups(live) | _vendor_groups(target),
        )
        atomic(target / 'group', merged_group.encode('utf-8'), group_mode or target_group_mode)
        _preserve_owner(target / 'group', group_owner)
        written.append('group')

    live_gshadow, gshadow_mode = _read_text_with_mode(
        live / 'gshadow', ACCOUNT_DEFAULT_MODES['gshadow'],
    )
    target_gshadow, target_gshadow_mode = _read_text_with_mode(
        target / 'gshadow', ACCOUNT_DEFAULT_MODES['gshadow'],
    )
    if live_gshadow is not None and target_gshadow is not None:
        gshadow_owner = _file_owner(live / 'gshadow') or _file_owner(target / 'gshadow')
        final_gshadow_mode = gshadow_mode if (live / 'gshadow').exists() else target_gshadow_mode
        if final_gshadow_mode & 0o077:
            final_gshadow_mode = ACCOUNT_DEFAULT_MODES['gshadow']
        merged_gshadow = merge_gshadow(
            live_gshadow, target_gshadow,
            live_humans, target_humans,
            live_human_groups, target_human_groups,
        )
        atomic(target / 'gshadow', merged_gshadow.encode('utf-8'), final_gshadow_mode)
        _preserve_owner(target / 'gshadow', gshadow_owner)
        written.append('gshadow')

    return {'humanUsers': sorted(live_humans), 'files': written}


def reconcile_accounts_on_rollback(from_root: str | Path, to_root: str | Path) -> dict[str, Any]:
    """Carry human account credentials across a rollback so shadow stays synced with LUKS2."""
    return reconcile_accounts(Path(from_root) / 'etc', Path(to_root) / 'etc')


def _snapshot_entry(root: Path, rel: str) -> tuple[str, Any, int, int, int] | None:
    """Represent a file or symlink at `root / rel` for exact 3-way comparison."""
    path = root / rel
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return None
    if stat.S_ISLNK(st.st_mode):
        return ('symlink', os.readlink(path), 0, st.st_uid, st.st_gid)
    if stat.S_ISREG(st.st_mode):
        return ('file', path.read_bytes(), stat.S_IMODE(st.st_mode), st.st_uid, st.st_gid)
    return None


def _write_entry(
    root: Path,
    rel: str,
    entry: tuple[str, Any, int] | tuple[str, Any, int, int, int] | None,
    *,
    source_root: Path | None = None,
) -> None:
    path = root / rel
    if entry is None:
        if path.is_symlink() or path.is_file():
            path.unlink()
        return
    if len(entry) == 5:
        kind, payload, mode, uid, gid = entry
        owner: tuple[int, int] | None = (uid, gid)
    else:
        kind, payload, mode = entry
        owner = None
    _ensure_parent_dirs(root, path.parent, source_root=source_root)
    if kind == 'symlink':
        tmp = path.with_name(f'.cybexos-link-{path.name}')
        tmp.unlink(missing_ok=True)
        tmp.symlink_to(payload)
        _preserve_owner(tmp, owner, symlink=True)
        os.replace(tmp, path)
    elif kind == 'file':
        if path.is_symlink():
            path.unlink()
        atomic(path, payload, mode)
        _preserve_owner(path, owner)


def _ensure_parent_dirs(root: Path, parent: Path, *, source_root: Path | None = None) -> None:
    """Create missing parent directories under `root`, preserving sensitive source dir modes."""
    if parent.exists():
        return
    try:
        rel_parent = parent.relative_to(root)
    except ValueError:
        parent.mkdir(parents=True, exist_ok=True)
        return
    current = root
    for part in rel_parent.parts:
        current = current / part
        if current.exists():
            continue
        dir_mode = 0o755
        src_owner: tuple[int, int] | None = None
        if source_root is not None:
            src_dir = source_root / current.relative_to(root)
            try:
                st = os.lstat(src_dir)
                if stat.S_ISDIR(st.st_mode):
                    dir_mode = stat.S_IMODE(st.st_mode)
                    src_owner = (st.st_uid, st.st_gid)
            except OSError:
                pass
        current.mkdir(mode=dir_mode)
        os.chmod(current, dir_mode)
        _preserve_owner(current, src_owner)


def _stage_conflict_proposal(staging_dir: Path, rel: str, cand_entry: tuple | None) -> Path | None:
    """Write candidate's proposed file under `staging_dir / rel` (root-readable 0o700/0o600)."""
    if cand_entry is None:
        return None
    rel_path = Path(rel)
    if rel_path.is_absolute() or '..' in rel_path.parts:
        raise Failure(f'Unsafe relative conflict path: {rel!r}')
    staging_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(staging_dir, 0o700)
    target = staging_dir / rel_path
    current = staging_dir
    for part in rel_path.parts[:-1]:
        current = current / part
        if not current.exists():
            current.mkdir(mode=0o700)
            os.chmod(current, 0o700)
    kind = cand_entry[0]
    payload = cand_entry[1]
    if kind == 'symlink':
        content = f'SYMLINK -> {payload}\n'.encode()
        atomic(target, content, 0o600)
    elif kind == 'file':
        atomic(target, payload, 0o600)
    return target


def _snapshot_entry_fast(
    root_str: str, rel: str, is_symlink: bool,
) -> tuple[str, Any, int, int, int] | None:
    """Read exact file/symlink snapshot using one path lookup for regular files."""
    path = f'{root_str}/{rel}'
    if is_symlink:
        try:
            st = os.lstat(path)
        except FileNotFoundError:
            return None
        if stat.S_ISLNK(st.st_mode):
            return ('symlink', os.readlink(path), 0, st.st_uid, st.st_gid)
        if not stat.S_ISREG(st.st_mode):
            return None
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
    except FileNotFoundError:
        return None
    except OSError as error:
        if error.errno in (errno.ENXIO, errno.ENODEV):
            return None
        if error.errno == errno.ELOOP:
            try:
                st = os.lstat(path)
            except FileNotFoundError:
                return None
            if stat.S_ISLNK(st.st_mode):
                return ('symlink', os.readlink(path), 0, st.st_uid, st.st_gid)
            return None
        raise
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            return None
        size = st.st_size
        if size == 0:
            data = b''
        else:
            buf = os.read(fd, size + 1)
            if not buf:
                data = b''
            elif len(buf) == size:
                extra = os.read(fd, 65536)
                if not extra:
                    data = buf
                else:
                    chunks = [buf, extra]
                    while more := os.read(fd, 65536):
                        chunks.append(more)
                    data = b''.join(chunks)
            else:
                chunks = [buf]
                while more := os.read(fd, 65536):
                    chunks.append(more)
                data = b''.join(chunks)
        return ('file', data, stat.S_IMODE(st.st_mode), st.st_uid, st.st_gid)
    finally:
        os.close(fd)


def _scan_rel_files(root: Path) -> dict[str, bool]:
    """Walk `root` via `os.scandir`, returning `{relative_path: is_symlink}`."""
    result: dict[str, bool] = {}
    root_str = os.fspath(root)
    if not os.path.isdir(root_str):
        return result
    stack: list[tuple[str, str]] = [(root_str, '')]
    while stack:
        dirpath, rel_prefix = stack.pop()
        try:
            with os.scandir(dirpath) as entries:
                for entry in entries:
                    rel = f'{rel_prefix}{entry.name}' if rel_prefix else entry.name
                    try:
                        if entry.is_symlink():
                            result[rel] = True
                        elif entry.is_dir(follow_symlinks=False):
                            stack.append((entry.path, rel + '/'))
                        elif entry.is_file(follow_symlinks=False):
                            result[rel] = False
                    except OSError:
                        continue
        except OSError:
            continue
    return result


def _walk_rel_files(root: Path) -> set[str]:
    return set(_scan_rel_files(root))


def _is_live_state(rel: str, candidate_wins: set[str]) -> bool:
    if rel in candidate_wins:
        return False
    if rel in LIVE_STATE_FILES:
        return True
    return any(rel.startswith(prefix) for prefix in LIVE_STATE_PREFIXES)


def _is_skipped(rel: str, candidate_wins: set[str]) -> bool:
    if rel in ACCOUNT_FILES or rel in candidate_wins:
        return True
    if rel.endswith(CONFLICT_SUFFIX) or rel.endswith(BACKUP_SUFFIX):
        return True
    return any(rel.startswith(prefix) for prefix in SKIP_PREFIXES)


def _is_cybex_managed(rel: str, cand_entry: tuple | None) -> bool:
    """True for files owned/generated by Cybex OS where candidate updates win cleanly."""
    if rel in LIVE_STATE_FILES:
        return False
    if any(rel.startswith(prefix) for prefix in CYBEX_MANAGED_PREFIXES):
        return True
    if cand_entry is not None and cand_entry[0] == 'file':
        head = cand_entry[1][:256]
        if b'Managed by Cybex OS' in head:
            return True
    return False


def reconcile(
    base_etc: str | Path,
    live_etc: str | Path,
    candidate_etc: str | Path,
    *,
    policy: str = 'keep-live',
    conflict_report_path: str | Path | None = None,
    conflict_staging_dir: str | Path | None = None,
    candidate_wins: set[str] | frozenset[str] = DEFAULT_CANDIDATE_WINS,
    fail_on_conflict: bool = False,
) -> dict[str, Any]:
    """Perform full 3-way `/etc` reconciliation from `(base, live)` into `candidate`.

    - Human accounts (`UID >= 1000`) are merged entry-by-entry from live;
      system accounts follow candidate.
    - Live machine-state files (timezone, locale, vconsole, hostname,
      NetworkManager connections, machine.json) survive from live.
    - Cybex-managed config files let candidate win cleanly (saving live edits
      to `<file>.cybexos-backup`).
    - Other modified `/etc` files undergo exact 3-way merge; true conflicts
      write `<file>.cybexos-conflict`, stage candidate proposals under
      `conflict_staging_dir` when given, and are recorded in the conflict report.
    - When `fail_on_conflict=True`, conflicts are detected and staged BEFORE
      mutating `candidate`, keeping the candidate clean for a later retry with
      an explicit resolution policy.
    """
    policy_aliases = {
        'keep-live': 'keep-live',
        'keep-mine': 'keep-live',
        'keep-candidate': 'keep-candidate',
        'take-new': 'keep-candidate',
    }
    resolved_policy = policy_aliases.get(policy)
    if resolved_policy is None:
        raise Failure(f'Unsupported /etc conflict policy: {policy!r}')

    base = Path(base_etc)
    live = Path(live_etc)
    candidate = Path(candidate_etc)
    wins = set(DEFAULT_CANDIDATE_WINS) | set(candidate_wins)
    staging_dir = Path(conflict_staging_dir) if conflict_staging_dir is not None else None
    if staging_dir is not None and staging_dir.exists() and not staging_dir.is_symlink():
        shutil.rmtree(staging_dir)

    base_map = _scan_rel_files(base)
    live_map = _scan_rel_files(live)
    cand_map = _scan_rel_files(candidate)
    base_str = os.fspath(base)
    live_str = os.fspath(live)
    cand_str = os.fspath(candidate)
    all_paths = sorted(base_map.keys() | live_map.keys() | cand_map.keys())

    # Single exact pass over all three trees: never skip byte comparisons based
    # on mtime, discard untouched file contents immediately, and reuse the plan
    # in Pass 2 so `/etc` is never read from disk twice.
    pacnew_entries: list[dict[str, Any]] = []
    plan: list[tuple[Any, ...]] = []
    pre_conflict_items: list[tuple[str, Any]] = []

    for rel in all_paths:
        if _is_skipped(rel, wins):
            continue
        in_base = rel in base_map
        in_live = rel in live_map
        in_cand = rel in cand_map
        is_pacnew = rel.endswith('.pacnew')

        if _is_live_state(rel, wins):
            live_entry = _snapshot_entry_fast(live_str, rel, live_map[rel]) if in_live else None
            cand_entry = _snapshot_entry_fast(cand_str, rel, cand_map[rel]) if in_cand else None
            if is_pacnew and cand_entry is not None:
                base_entry = _snapshot_entry_fast(base_str, rel, base_map[rel]) if in_base else None
                if cand_entry != base_entry:
                    base_rel = rel[:-len('.pacnew')]
                    pacnew_entries.append({
                        'path': '/etc/' + base_rel,
                        'pacnewPath': '/etc/' + rel,
                        'relativePath': rel,
                        'reason': 'Package update wrote a .pacnew file alongside a locally modified config.',
                    })
            if live_entry != cand_entry:
                plan.append(('live_state', rel, live_entry))
            continue

        base_entry = _snapshot_entry_fast(base_str, rel, base_map[rel]) if in_base else None
        live_entry = _snapshot_entry_fast(live_str, rel, live_map[rel]) if in_live else None
        cand_entry = _snapshot_entry_fast(cand_str, rel, cand_map[rel]) if in_cand else None

        if is_pacnew and cand_entry is not None and cand_entry != base_entry:
            base_rel = rel[:-len('.pacnew')]
            pacnew_entries.append({
                'path': '/etc/' + base_rel,
                'pacnewPath': '/etc/' + rel,
                'relativePath': rel,
                'reason': 'Package update wrote a .pacnew file alongside a locally modified config.',
            })

        if live_entry == base_entry:
            # No local edit on live: keep candidate's version (including updates/removals).
            if cand_entry != base_entry:
                plan.append(('took_candidate', rel))
            continue

        if cand_entry == base_entry:
            # Package did not change the file: preserve live's edit/addition/removal.
            plan.append(('keep_live', rel, live_entry))
            continue

        if live_entry == cand_entry:
            # Both changed identically.
            continue

        # Cybex-managed configs let candidate win cleanly and preserve user edit as backup.
        if _is_cybex_managed(rel, cand_entry):
            plan.append(('managed', rel, live_entry))
            continue

        # True 3-way conflict: both live and candidate diverged from base.
        plan.append(('conflict', rel, live_entry, cand_entry))
        if fail_on_conflict:
            pre_conflict_items.append((rel, cand_entry))

    if fail_on_conflict and pre_conflict_items:
        pre_conflicts: list[dict[str, Any]] = []
        for rel, cand_entry in pre_conflict_items:
            conflict_rel = rel + CONFLICT_SUFFIX
            proposed_path = (
                _stage_conflict_proposal(staging_dir, rel, cand_entry)
                if staging_dir is not None else None
            )
            pre_conflicts.append({
                'path': '/etc/' + rel,
                'livePath': '/etc/' + rel,
                'relativePath': rel,
                'proposedPath': str(proposed_path) if proposed_path is not None else None,
                'conflictFile': '/etc/' + conflict_rel,
                'kept': 'live' if resolved_policy == 'keep-live' else 'candidate',
                'reason': 'Modified both locally and by the system update.',
            })
        if conflict_report_path is not None:
            atomic(
                Path(conflict_report_path),
                {
                    'schema': 1,
                    'conflicts': pre_conflicts,
                    'pacnew': pacnew_entries,
                    'conflictsDir': str(staging_dir) if staging_dir is not None else None,
                    'updatedAt': int(time.time()),
                },
                0o644,
            )
        return {
            'accounts': {'humanUsers': [], 'files': []},
            'preservedLiveState': [],
            'keptLive': [],
            'tookCandidate': [],
            'managedBackups': [],
            'changed': [],
            'pacnew': pacnew_entries,
            'conflicts': pre_conflicts,
        }

    with _public_umask(0o022):
        accounts = reconcile_accounts(live, candidate)

        preserved_live_state: list[str] = []
        kept_live: list[str] = []
        took_candidate: list[str] = []
        managed_backups: list[str] = []
        changed: list[str] = []
        conflicts: list[dict[str, Any]] = []

        for item in plan:
            action = item[0]
            rel = item[1]
            if action == 'live_state':
                _write_entry(candidate, rel, item[2], source_root=live)
                preserved_live_state.append('/etc/' + rel)
                changed.append('/etc/' + rel)
            elif action == 'took_candidate':
                took_candidate.append('/etc/' + rel)
            elif action == 'keep_live':
                _write_entry(candidate, rel, item[2], source_root=live)
                kept_live.append('/etc/' + rel)
                changed.append('/etc/' + rel)
            elif action == 'managed':
                live_entry = item[2]
                if live_entry is not None:
                    backup_rel = rel + BACKUP_SUFFIX
                    _write_entry(candidate, backup_rel, live_entry, source_root=live)
                    managed_backups.append('/etc/' + backup_rel)
                took_candidate.append('/etc/' + rel)
            elif action == 'conflict':
                live_entry, cand_entry = item[2], item[3]
                conflict_rel = rel + CONFLICT_SUFFIX
                if resolved_policy == 'keep-live':
                    _write_entry(candidate, rel, live_entry, source_root=live)
                    if cand_entry is not None:
                        _write_entry(candidate, conflict_rel, cand_entry, source_root=candidate)
                    changed.append('/etc/' + rel)
                    kept = 'live'
                else:
                    if live_entry is not None:
                        _write_entry(candidate, conflict_rel, live_entry, source_root=live)
                    kept = 'candidate'

                proposed_path = (
                    _stage_conflict_proposal(staging_dir, rel, cand_entry)
                    if staging_dir is not None else None
                )
                conflicts.append({
                    'path': '/etc/' + rel,
                    'livePath': '/etc/' + rel,
                    'relativePath': rel,
                    'proposedPath': str(proposed_path) if proposed_path is not None else None,
                    'conflictFile': '/etc/' + conflict_rel,
                    'kept': kept,
                    'reason': 'Modified both locally and by the system update.',
                })

    if conflict_report_path is not None:
        atomic(
            Path(conflict_report_path),
            {
                'schema': 1,
                'conflicts': conflicts,
                'pacnew': pacnew_entries,
                'conflictsDir': str(staging_dir) if staging_dir is not None else None,
                'updatedAt': int(time.time()),
            },
            0o644,
        )

    return {
        'accounts': accounts,
        'preservedLiveState': preserved_live_state,
        'keptLive': kept_live,
        'tookCandidate': took_candidate,
        'managedBackups': managed_backups,
        'changed': sorted(set(changed)),
        'pacnew': pacnew_entries,
        'conflicts': conflicts,
    }
