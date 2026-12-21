"""Arch Linux ESP blob store, standalone GRUB, direct `grub.cfg` and trial-boot journal."""
from __future__ import annotations

import contextlib
from datetime import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time
from typing import Any

from ...boot import (
    BRAND,
    CURRENT,
    EARLIER,
    GENERATIONS,
    MONTHS,
    PENDING,
    ROWS,
    WARNING,
    dump_environment,
    menu,
    parse_environment,
    quote,
    replace,
)
from ...common import CommandFailure, Failure, Runner, atomic, parse, read, syncdir, syncfs
from .btrfs import subvol_name, valid_root_id

DEFAULT_EFI_DIR = Path('/efi')
BLOBS_SUBDIR = Path('cybexos/blobs')
SNAPSHOTS_SUBDIR = Path('cybexos/snapshots')
THEME_SUBDIR = Path('cybexos/theme')
GRUB_DIR_REL = Path('EFI/CybexOS')
FALLBACK_DIR_REL = Path('EFI/BOOT')
GRUB_CFG_REL = GRUB_DIR_REL / 'grub.cfg'
GRUBENV_REL = GRUB_DIR_REL / 'grubenv'
GRUB_EFI_REL = GRUB_DIR_REL / 'grubx64.efi'
FALLBACK_EFI_REL = FALLBACK_DIR_REL / 'BOOTX64.EFI'

BOOT_JOURNAL_DEFAULT = Path('/var/lib/cybexos/arch-boot-journal.json')
LOCK_DEFAULT = Path('/var/lib/cybexos/boot.lock')
CLOSING_CFG_DEFAULT = Path('/usr/share/cybexos/boot/closing.cfg')

ENTRY_PREFIX = 'cybexos-arch-'
SHA256_RE = re.compile(r'^[0-9a-f]{64}$')
UUID_RE = re.compile(r'^[0-9A-Za-z-]{1,64}$')
KERNEL_PARAM_RE = re.compile(r'^[A-Za-z0-9_.,:=@/+~-]{1,256}$')

GRUB_STANDALONE_MODULES = (
    'part_gpt',
    'fat',
    'btrfs',
    'normal',
    'boot',
    'linux',
    'configfile',
    'search',
    'search_fs_uuid',
    'search_fs_file',
    'loadenv',
    'echo',
    'test',
    'true',
    'gfxterm',
    'gfxmenu',
    'all_video',
    'png',
    'font',
    'halt',
    'reboot',
    'efi_gop',
    'efifwsetup',
    'sleep',
)

DEFAULT_CLOSING_CFG = """menuentry 'Firmware settings' --class firmware {
  fwsetup
  clear
  echo ""
  echo "If you see this message, your EFI system doesn't support this feature."
  echo ""
}
menuentry 'Shut down' --class power {
  halt
}
"""

_EMBEDDED_STANDALONE_CFG = """search --no-floppy --file --set=root /EFI/CybexOS/grub.cfg
set cybexos_dir=($root)/EFI/CybexOS
export cybexos_dir
configfile $cybexos_dir/grub.cfg
"""


def entry_id(snapshot_id: str) -> str:
    """Stable GRUB identifier path for an Arch root snapshot."""
    return f'{GENERATIONS}>{ENTRY_PREFIX}{valid_root_id(snapshot_id)}'


def _hash_file(path: Path) -> str:
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def store_blob(efi_dir: str | Path, source_path: str | Path) -> str:
    """Copy `source_path` into `/efi/cybexos/blobs/<sha256>` atomically (fsync + rename)."""
    efi = Path(efi_dir)
    src = Path(source_path)
    if not src.is_file():
        raise Failure(f'Boot image is missing: {src}')
    blobs_dir = efi / BLOBS_SUBDIR
    blobs_dir.mkdir(parents=True, exist_ok=True)

    src_sha = _hash_file(src)
    dest = blobs_dir / src_sha
    # Deduplicate only when the existing blob is a regular file matching its hash.
    if dest.is_file() and not dest.is_symlink() and _hash_file(dest) == src_sha:
        return src_sha

    copy_digest = hashlib.sha256()
    fd, temporary = tempfile.mkstemp(prefix='.blob-', dir=blobs_dir)
    try:
        with os.fdopen(fd, 'wb') as out, src.open('rb') as inp:
            while chunk := inp.read(1024 * 1024):
                copy_digest.update(chunk)
                out.write(chunk)
            out.flush()
            os.fsync(out.fileno())
        if copy_digest.hexdigest() != src_sha:
            raise Failure(f'Boot image changed while copying: {src}')
        syncfs(blobs_dir)
        os.replace(temporary, dest)
        syncdir(blobs_dir)
        syncfs(blobs_dir)
        return src_sha
    finally:
        Path(temporary).unlink(missing_ok=True)


def _validate_manifest(data: Any) -> dict[str, Any]:
    if not isinstance(data, dict):
        raise Failure('Invalid Arch boot snapshot manifest.')
    snap_id = valid_root_id(str(data.get('id', '')))
    subvol = data.get('subvol')
    if subvol != subvol_name(snap_id):
        raise Failure(f'Boot manifest subvol mismatch for snapshot {snap_id}.')
    for key in ('kernelBlob', 'initrdBlob'):
        val = data.get(key)
        if not isinstance(val, str) or not SHA256_RE.fullmatch(val):
            raise Failure(f'Boot manifest has invalid {key} for snapshot {snap_id}.')
    root_uuid = data.get('rootUuid')
    if not isinstance(root_uuid, str) or not UUID_RE.fullmatch(root_uuid):
        raise Failure(f'Boot manifest has invalid rootUuid for snapshot {snap_id}.')
    encrypted = bool(data.get('encrypted', False))
    luks_uuid = data.get('luksUuid')
    if encrypted and (not isinstance(luks_uuid, str) or not UUID_RE.fullmatch(luks_uuid)):
        raise Failure(f'Encrypted boot manifest is missing luksUuid for snapshot {snap_id}.')
    params = data.get('kernelParams', [])
    if (not isinstance(params, list)
            or any(not isinstance(p, str) or not KERNEL_PARAM_RE.fullmatch(p) for p in params)):
        raise Failure(f'Boot manifest has invalid kernelParams for snapshot {snap_id}.')
    return {
        'schema': 1,
        'id': snap_id,
        'subvol': subvol,
        'kernelBlob': data['kernelBlob'],
        'initrdBlob': data['initrdBlob'],
        'kernelVersion': str(data.get('kernelVersion', ''))[:128],
        'cybexosVersion': str(data.get('cybexosVersion', ''))[:64],
        'createdAt': int(data.get('createdAt', 0)),
        'kernelParams': list(params),
        'encrypted': encrypted,
        'luksUuid': luks_uuid if encrypted else None,
        'rootUuid': root_uuid,
    }


def install_snapshot_blobs(
    efi_dir: str | Path,
    root_path: str | Path,
    snapshot_id: str,
    *,
    cybexos_version: str,
    kernel_version: str,
    kernel_params: list[str] | tuple[str, ...] = (),
    encrypted: bool = False,
    luks_uuid: str | None = None,
    root_uuid: str,
    created_at: int | None = None,
    kernel_rel: str = 'boot/vmlinuz-linux',
    initrd_rel: str = 'boot/initramfs-linux.img',
) -> dict[str, Any]:
    """Store kernel/initramfs in the content-addressed store and write the snapshot manifest."""
    efi = Path(efi_dir)
    root = Path(root_path)
    snap_id = valid_root_id(snapshot_id)
    kernel_sha = store_blob(efi, root / kernel_rel)
    initrd_sha = store_blob(efi, root / initrd_rel)
    manifest = _validate_manifest({
        'schema': 1,
        'id': snap_id,
        'subvol': subvol_name(snap_id),
        'kernelBlob': kernel_sha,
        'initrdBlob': initrd_sha,
        'kernelVersion': kernel_version,
        'cybexosVersion': cybexos_version,
        'createdAt': int(time.time()) if created_at is None else int(created_at),
        'kernelParams': list(kernel_params),
        'encrypted': encrypted,
        'luksUuid': luks_uuid if encrypted else None,
        'rootUuid': root_uuid,
    })
    snap_dir = efi / SNAPSHOTS_SUBDIR
    snap_dir.mkdir(parents=True, exist_ok=True)
    payload = (json.dumps(manifest, sort_keys=True, indent=2) + '\n').encode('utf-8')
    replace(snap_dir / f'{snap_id}.json', payload)
    return manifest


def load_snapshot_manifest(efi_dir: str | Path, snapshot_id: str) -> dict[str, Any]:
    """Load and validate a single snapshot manifest from `/efi/cybexos/snapshots/<id>.json`."""
    snap_id = valid_root_id(snapshot_id)
    path = Path(efi_dir) / SNAPSHOTS_SUBDIR / f'{snap_id}.json'
    if not path.is_file():
        raise Failure(f'No boot manifest found for snapshot {snap_id}.')
    return _validate_manifest(parse(path.read_bytes()))


def load_snapshots(efi_dir: str | Path) -> list[dict[str, Any]]:
    """Load all retained snapshot manifests sorted newest-first."""
    snap_dir = Path(efi_dir) / SNAPSHOTS_SUBDIR
    if not snap_dir.is_dir():
        return []
    manifests = []
    for path in sorted(snap_dir.glob('*.json')):
        if path.is_symlink() or not path.is_file():
            continue
        manifests.append(_validate_manifest(parse(path.read_bytes())))
    manifests.sort(key=lambda m: (m['createdAt'], m['id']), reverse=True)
    return manifests


def remove_snapshot_manifest(efi_dir: str | Path, snapshot_id: str) -> bool:
    """Remove a retired snapshot's manifest from `/efi/cybexos/snapshots/`."""
    snap_id = valid_root_id(snapshot_id)
    path = Path(efi_dir) / SNAPSHOTS_SUBDIR / f'{snap_id}.json'
    if not path.exists():
        return False
    path.unlink()
    syncdir(path.parent)
    syncfs(path.parent)
    return True


def verify_snapshot_blobs(efi_dir: str | Path, snapshot_id: str) -> dict[str, Any]:
    """Ensure a snapshot manifest and both of its blobs exist on `/efi`."""
    efi = Path(efi_dir)
    manifest = load_snapshot_manifest(efi, snapshot_id)
    blobs_dir = efi / BLOBS_SUBDIR
    for key in ('kernelBlob', 'initrdBlob'):
        blob = blobs_dir / manifest[key]
        if not blob.is_file():
            raise Failure(
                f'Boot blob {manifest[key][:12]} for snapshot {snapshot_id} is missing from {efi}.'
            )
    return manifest


def gc_blobs(
    efi_dir: str | Path,
    kept_ids: set[str] | list[str] | tuple[str, ...],
) -> dict[str, Any]:
    """Reference-counted GC: remove `/efi/cybexos/blobs/*` referenced by NO kept snapshot."""
    efi = Path(efi_dir)
    kept = {valid_root_id(item) for item in kept_ids}
    if not kept:
        raise Failure('Refusing to garbage-collect boot blobs with no kept snapshots.')
    referenced: set[str] = set()
    for snap_id in sorted(kept):
        manifest = load_snapshot_manifest(efi, snap_id)
        referenced.add(manifest['kernelBlob'])
        referenced.add(manifest['initrdBlob'])

    blobs_dir = efi / BLOBS_SUBDIR
    removed: list[str] = []
    reclaimed = 0
    if blobs_dir.is_dir():
        for path in sorted(blobs_dir.iterdir()):
            if not path.is_file() or path.is_symlink() or not SHA256_RE.fullmatch(path.name):
                continue
            if path.name in referenced:
                continue
            reclaimed += path.stat().st_size
            path.unlink()
            removed.append(path.name)
        if removed:
            syncdir(blobs_dir)
            syncfs(blobs_dir)
    return {
        'removed': removed,
        'kept': sorted(referenced),
        'reclaimedBytes': reclaimed,
    }


def install_standalone_grub(
    efi_dir: str | Path,
    *,
    phase: str = 'install',
    modules: tuple[str, ...] = GRUB_STANDALONE_MODULES,
    run: Any = None,
) -> dict[str, str]:
    """Build and install standalone GRUB EFI binaries (`grub-mkstandalone`).

    Only permitted at install time (`phase='install'`) or post-confirmation
    (`phase='post-confirm'`), never pre-trial-boot and never in a pacman hook.
    """
    if phase not in ('install', 'post-confirm'):
        raise Failure(
            'Standalone GRUB may only be installed at install time or after boot confirmation.'
        )
    efi = Path(efi_dir)
    (efi / GRUB_DIR_REL).mkdir(parents=True, exist_ok=True)
    (efi / FALLBACK_DIR_REL).mkdir(parents=True, exist_ok=True)
    runner = run or Runner()

    with tempfile.TemporaryDirectory(prefix='cybexos-grub-standalone-') as tmpdir:
        tmp = Path(tmpdir)
        embedded = tmp / 'grub.cfg'
        embedded.write_text(_EMBEDDED_STANDALONE_CFG, encoding='utf-8')
        built = tmp / 'grubx64.efi'
        try:
            runner(
                'grub-mkstandalone',
                '-O', 'x86_64-efi',
                '-o', str(built),
                f'--modules={" ".join(modules)}',
                f'boot/grub/grub.cfg={embedded}',
                timeout=180,
            )
        except (CommandFailure, OSError) as error:
            raise Failure('Could not build standalone GRUB EFI binary.') from error
        if not built.is_file():
            raise Failure('grub-mkstandalone did not produce an EFI binary.')
        binary = built.read_bytes()

    primary = efi / GRUB_EFI_REL
    fallback = efi / FALLBACK_EFI_REL
    replace(primary, binary)
    replace(fallback, binary)
    return {'primary': str(primary), 'fallback': str(fallback)}


def _format_title(manifest: dict[str, Any], now: datetime | None = None) -> str:
    now = now or datetime.now()
    version = manifest.get('cybexosVersion', '')
    words = [f'{BRAND} {version}' if version else BRAND]
    created = manifest.get('createdAt', 0)
    if isinstance(created, int) and created > 0:
        moment = datetime.fromtimestamp(created)
        year = '' if moment.year == now.year else f' {moment.year}'
        words.append(f'{moment.day} {MONTHS[moment.month - 1]}{year}, {moment.strftime("%H:%M")}')
    if manifest.get('kernelVersion'):
        words.append(f'Linux {manifest["kernelVersion"]}')
    return '  ·  '.join(words)


def _cmdline(manifest: dict[str, Any]) -> str:
    args: list[str] = []
    if manifest['encrypted']:
        args.append(f'rd.luks.name={manifest["luksUuid"]}=cryptroot')
    args.append(f'root=UUID={manifest["rootUuid"]}')
    args.append(f'rootflags=subvol={manifest["subvol"]}')
    args.append('rw')
    for param in manifest['kernelParams']:
        if param not in args:
            args.append(param)
    return ' '.join(args)


def _entry_block(manifest: dict[str, Any], *, entry_name: str, icon: str, indent: str = '') -> str:
    title = quote(_format_title(manifest))
    cmdline = _cmdline(manifest)
    lines = [
        f'{indent}menuentry {title} --class {icon} --id {entry_name} {{',
        f'{indent}  set {PENDING}=pending',
        f'{indent}  save_env -f $cybexos_dir/grubenv {PENDING}',
        f'{indent}  linux /cybexos/blobs/{manifest["kernelBlob"]} {cmdline}',
        f'{indent}  initrd /cybexos/blobs/{manifest["initrdBlob"]}',
        f'{indent}}}',
    ]
    return '\n'.join(lines)


def generate_grub_cfg(
    efi_dir: str | Path,
    snapshots: list[dict[str, Any]],
    *,
    default_id: str | None = None,
    root_path: str | Path | None = None,
    closing_cfg: str | Path | None = None,
    theme_dir: str | Path | None = None,
    check_script: bool = True,
    grub_script_check: str | None = None,
    run: Any = None,
) -> str:
    """Generate `/efi/EFI/CybexOS/grub.cfg` directly and validate via grub-script-check."""
    if not snapshots:
        raise Failure('Cannot generate grub.cfg with no bootable snapshots.')
    validated = [_validate_manifest(snap) for snap in snapshots]
    efi = Path(efi_dir)
    (efi / GRUB_DIR_REL).mkdir(parents=True, exist_ok=True)

    current = next(
        (m for m in validated if default_id is not None and m['id'] == default_id),
        validated[0],
    )

    closing_text = ''
    root_closing = (
        Path(root_path) / 'usr/share/cybexos/boot/closing.cfg'
        if root_path is not None else None
    )
    if isinstance(closing_cfg, Path):
        if closing_cfg.is_file():
            closing_text = closing_cfg.read_text(encoding='utf-8')
    elif isinstance(closing_cfg, str):
        closing_text = closing_cfg
    elif root_closing is not None and root_closing.is_file():
        closing_text = root_closing.read_text(encoding='utf-8')
    elif CLOSING_CFG_DEFAULT.is_file():
        closing_text = CLOSING_CFG_DEFAULT.read_text(encoding='utf-8')
    else:
        closing_text = DEFAULT_CLOSING_CFG

    resolved_theme = Path(theme_dir) if theme_dir is not None else efi / THEME_SUBDIR
    has_theme = resolved_theme.is_dir()

    def theme_variant(prefix_name: str, rows: int) -> str:
        clamped = max(1, min(rows, ROWS))
        name = f'{prefix_name}-{clamped}.txt'
        if has_theme and (resolved_theme / name).is_file():
            return f'set theme=/cybexos/theme/{name}'
        return ''

    closing_entries = len(re.findall(r'^\s*menuentry\s', closing_text, re.M))
    top_rows = 2 + closing_entries
    startup_theme = theme_variant('startup', top_rows)
    notice_theme = theme_variant('notice', top_rows)
    earlier_theme = theme_variant('earlier', len(validated))

    selected_current = entry_id(current['id'])
    parts = [
        '# Generated directly by Cybex OS for Arch Linux. Do not edit manually.',
        'if [ -z "${cybexos_dir}" ]; then',
        '  set cybexos_dir=($root)/EFI/CybexOS',
        'fi',
        'export cybexos_dir',
        'if [ -s $cybexos_dir/grubenv ]; then',
        '  load_env -f $cybexos_dir/grubenv',
        'fi',
        '',
        'if [ "${next_entry}" ]; then',
        '  set default="${next_entry}"',
        '  set next_entry=',
        '  save_env -f $cybexos_dir/grubenv next_entry',
        '  set boot_once=true',
        'elif [ "${saved_entry}" ]; then',
        '  set default="${saved_entry}"',
        'else',
        f'  set default="{CURRENT}"',
        'fi',
        '',
        'if loadfont unicode; then',
        '  set gfxmode=1920x1200,1920x1080,1366x768,1280x800,1280x720,1200x1920,1024x768,800x1280,800x600,auto',
        '  insmod all_video',
        '  insmod gfxterm',
        '  terminal_output gfxterm',
        "  background_color '#000000'",
        'fi',
        '',
        'set timeout_style=hidden',
        'set timeout=1',
    ]
    if startup_theme:
        parts.append(startup_theme)
    parts.extend([
        f'if [ "${{{PENDING}}}" = "pending" ]; then',
        *([] if not notice_theme else [f'  {notice_theme}']),
        '  set timeout_style=menu',
        '  set timeout=30',
        'fi',
        f'if [ "${{default}}" = "{selected_current}" ]; then',
        f'  set default="{CURRENT}"',
        'fi',
        '',
        _entry_block(current, entry_name=CURRENT, icon='cybexos'),
        '',
        f"submenu {quote(EARLIER)} --class history --id {GENERATIONS} {{",
        *([] if not earlier_theme else [f'  {earlier_theme}']),
    ])
    for snap in validated:
        icon = 'cybexos' if snap['id'] == current['id'] else 'history'
        parts.append(
            _entry_block(snap, entry_name=f'{ENTRY_PREFIX}{snap["id"]}', icon=icon, indent='  '),
        )
    parts.append('}')
    parts.append('')
    if closing_text:
        parts.append(closing_text.rstrip('\n'))

    content = '\n'.join(parts) + '\n'

    def _validate(temp_path: str) -> None:
        if not check_script:
            return
        validate_grub_cfg(temp_path, grub_script_check=grub_script_check, run=run)

    replace(efi / GRUB_CFG_REL, content.encode('utf-8'), check=_validate if check_script else None)
    return content


def validate_grub_cfg(
    path: str | Path,
    *,
    grub_script_check: str | None = None,
    run: Any = None,
) -> None:
    """Validate a GRUB configuration file using `grub-script-check` or an injected runner."""
    if run is not None:
        checker = grub_script_check or shutil.which('grub-script-check') or 'grub-script-check'
        try:
            run(checker, str(path), timeout=30)
        except (CommandFailure, Failure, OSError) as error:
            raise Failure('Generated Arch grub.cfg failed syntax validation.') from error
        return
    checker = grub_script_check or shutil.which('grub-script-check')
    if not checker:
        raise Failure('grub-script-check is missing; grub.cfg was not updated.')
    res = subprocess.run([checker, str(path)], capture_output=True, text=True, timeout=30)
    if res.returncode != 0:
        detail = (res.stdout + res.stderr).strip()[-1000:]
        raise Failure(f'Generated Arch grub.cfg failed syntax validation: {detail}')


@contextlib.contextmanager
def _boot_lock(lock_path: str | Path | None = None):
    path = Path(lock_path) if lock_path is not None else LOCK_DEFAULT
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open('a') as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        yield


def _read_grubenv(efi_dir: Path) -> tuple[dict[str, str], list[bytes], int]:
    env_path = efi_dir / GRUBENV_REL
    try:
        raw = env_path.read_bytes()
    except FileNotFoundError:
        return {}, [WARNING], 1024
    values, comments = parse_environment(raw)
    return values, comments, len(raw)


def _write_grubenv(efi_dir: Path, values: dict[str, str], size: int, comments: list[bytes]) -> None:
    env_path = efi_dir / GRUBENV_REL
    env_path.parent.mkdir(parents=True, exist_ok=True)
    replace(env_path, dump_environment(values, size, comments))


def read_boot_state(efi_dir: str | Path = DEFAULT_EFI_DIR) -> dict[str, Any]:
    """Read current `grubenv` selections and snapshot manifests."""
    efi = Path(efi_dir)
    values, _, _ = _read_grubenv(efi)
    return {
        'savedEntry': values.get('saved_entry', ''),
        'nextEntry': values.get('next_entry', ''),
        'pending': values.get(PENDING, ''),
        'snapshots': load_snapshots(efi),
    }


def boot_entries(
    menu_text: str | None = None,
    *,
    efi_dir: str | Path = DEFAULT_EFI_DIR,
) -> dict[str, Any]:
    """Parse `/efi/EFI/CybexOS/grub.cfg` menu entries."""
    text = (
        (Path(efi_dir) / GRUB_CFG_REL).read_text(encoding='utf-8')
        if menu_text is None else menu_text
    )
    return menu(text)


def _current_boot_id(boot_id: str | None = None) -> str:
    if isinstance(boot_id, str) and boot_id.strip():
        return boot_id.strip()
    try:
        return Path('/proc/sys/kernel/random/boot_id').read_text(encoding='utf-8').strip()
    except OSError:
        return ''


def arm_trial(
    efi_dir: str | Path,
    candidate_id: str,
    previous_id: str,
    *,
    journal_path: str | Path = BOOT_JOURNAL_DEFAULT,
    lock_path: str | Path | None = None,
    boot_id: str | None = None,
) -> dict[str, Any]:
    """Arm one-shot trial boot for `candidate_id` with `previous_id` as persistent default."""
    efi = Path(efi_dir)
    journal = Path(journal_path)
    cand = valid_root_id(candidate_id)
    prev = valid_root_id(previous_id)
    verify_snapshot_blobs(efi, cand)
    verify_snapshot_blobs(efi, prev)
    armed_boot_id = _current_boot_id(boot_id)

    with _boot_lock(lock_path):
        record = {
            'schema': 1,
            'phase': 'arming',
            'candidate': cand,
            'previous': prev,
            'bootId': armed_boot_id,
            'at': int(time.time()),
        }
        atomic(journal, record)
        values, comments, size = _read_grubenv(efi)
        values['saved_entry'] = entry_id(prev)
        values['next_entry'] = entry_id(cand)
        _write_grubenv(efi, values, size, comments)
        record['phase'] = 'armed'
        atomic(journal, record)
    return {
        'savedEntry': values['saved_entry'],
        'nextEntry': values['next_entry'],
        'bootId': armed_boot_id,
    }


def confirm_entry(
    efi_dir: str | Path,
    snapshot_id: str | None = None,
    *,
    journal_path: str | Path = BOOT_JOURNAL_DEFAULT,
    lock_path: str | Path | None = None,
) -> bool:
    """Commit `snapshot_id` as default boot, or clear GRUB's pending start mark when omitted."""
    efi = Path(efi_dir)
    journal = Path(journal_path)
    if snapshot_id is None:
        with _boot_lock(lock_path):
            env_path = efi / GRUBENV_REL
            if not env_path.is_file():
                return False
            values, comments, size = _read_grubenv(efi)
            if values.pop(PENDING, None) is None:
                return False
            _write_grubenv(efi, values, size, comments)
        return True

    target = valid_root_id(snapshot_id)
    verify_snapshot_blobs(efi, target)
    with _boot_lock(lock_path):
        atomic(journal, {
            'schema': 1,
            'phase': 'committing',
            'candidate': target,
            'at': int(time.time()),
        })
        values, comments, size = _read_grubenv(efi)
        values['saved_entry'] = entry_id(target)
        values.pop('next_entry', None)
        values.pop(PENDING, None)
        _write_grubenv(efi, values, size, comments)
        journal.unlink(missing_ok=True)
    return True


def restore_default(
    efi_dir: str | Path,
    snapshot_id: str | None = None,
    *,
    journal_path: str | Path = BOOT_JOURNAL_DEFAULT,
    lock_path: str | Path | None = None,
) -> None:
    """Restore `snapshot_id` as persistent default, or disarm `next_entry` when omitted."""
    efi = Path(efi_dir)
    journal = Path(journal_path)
    if snapshot_id is not None:
        target = valid_root_id(snapshot_id)
        verify_snapshot_blobs(efi, target)
    else:
        target = None

    with _boot_lock(lock_path):
        if target is not None:
            atomic(journal, {
                'schema': 1,
                'phase': 'restoring',
                'previous': target,
                'at': int(time.time()),
            })
        values, comments, size = _read_grubenv(efi)
        values.pop('next_entry', None)
        if target is not None:
            values['saved_entry'] = entry_id(target)
        _write_grubenv(efi, values, size, comments)
        if target is not None:
            journal.unlink(missing_ok=True)


def recover_boot_journal(
    efi_dir: str | Path,
    *,
    journal_path: str | Path = BOOT_JOURNAL_DEFAULT,
    active_id: str | None = None,
    lock_path: str | Path | None = None,
    boot_id: str | None = None,
) -> dict[str, Any]:
    """Finish or roll back an interrupted boot update recorded in `arch-boot-journal.json`."""
    efi = Path(efi_dir)
    journal = Path(journal_path)
    record = read(journal)
    if not isinstance(record, dict):
        return {'recovered': False, 'action': 'none'}

    phase = record.get('phase')
    candidate = record.get('candidate')
    previous = record.get('previous')

    if phase == 'arming':
        # Power lost before trial boot finished arming: restore previous cleanly.
        if isinstance(previous, str):
            restore_default(efi, previous, journal_path=journal, lock_path=lock_path)
        else:
            restore_default(efi, None, journal_path=journal, lock_path=lock_path)
            journal.unlink(missing_ok=True)
        return {'recovered': True, 'action': 'disarmed-interrupted-arm'}

    if phase == 'armed':
        if active_id is not None and active_id == candidate:
            return {'recovered': False, 'action': 'awaiting-confirm'}
        armed_boot_id = record.get('bootId')
        current_boot_id = _current_boot_id(boot_id)
        if (isinstance(armed_boot_id, str) and armed_boot_id
                and current_boot_id and current_boot_id == armed_boot_id):
            return {'recovered': False, 'action': 'awaiting-reboot'}
        if active_id is not None and isinstance(previous, str) and active_id == previous:
            restore_default(efi, previous, journal_path=journal, lock_path=lock_path)
            return {'recovered': True, 'action': 'cleaned-fallback'}
        return {'recovered': False, 'action': 'armed'}

    if phase == 'committing':
        if isinstance(candidate, str):
            confirm_entry(efi, candidate, journal_path=journal, lock_path=lock_path)
            return {'recovered': True, 'action': 'finished-commit'}
        journal.unlink(missing_ok=True)
        return {'recovered': True, 'action': 'cleared-invalid-journal'}

    if phase == 'restoring':
        if isinstance(previous, str):
            restore_default(efi, previous, journal_path=journal, lock_path=lock_path)
            return {'recovered': True, 'action': 'finished-restore'}
        journal.unlink(missing_ok=True)
        return {'recovered': True, 'action': 'cleared-invalid-journal'}

    journal.unlink(missing_ok=True)
    return {'recovered': True, 'action': 'cleared-unknown-phase'}
