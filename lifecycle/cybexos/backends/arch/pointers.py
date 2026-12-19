"""Verified optional cursor theme installer for Arch Linux (`~/.local/share/icons`)."""
from __future__ import annotations

import hashlib
import io
import os
from pathlib import Path
import re
import shutil
import tarfile
import tempfile
from typing import Any
from urllib.parse import urlsplit
import urllib.request
import zipfile

from ...common import Failure, atomic, read

DEFAULT_MANIFEST = Path('/etc/cybexos/pointers-arch.json')
FALLBACK_MANIFEST = Path('/usr/share/cybexos/pointers/sources.json')
DEFAULT_SYSTEM_ICONS = Path('/usr/share/icons')
MANAGED_MARKER = '.cybexos-pointer-managed'
MAX_ARCHIVE_BYTES = 64 * 1024 * 1024
THEME_NAME_RE = re.compile(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$')
SHA256_RE = re.compile(r'^[0-9a-f]{64}$')


def user_icons_dir(icons_dir: str | Path | None = None) -> Path:
    if icons_dir is not None:
        return Path(icons_dir)
    xdg_data = os.environ.get('XDG_DATA_HOME')
    base = Path(xdg_data) if xdg_data else Path.home() / '.local/share'
    return base / 'icons'


def validate_theme_name(name: str) -> str:
    if not isinstance(name, str) or not THEME_NAME_RE.fullmatch(name) or '..' in name:
        raise Failure(f'Invalid cursor theme name: {name!r}')
    return name


def load_sources(manifest_path: str | Path | None = None) -> dict[str, dict[str, Any]]:
    """Load verified archive source definitions for optional Arch cursor themes."""
    candidates = (
        [Path(manifest_path)]
        if manifest_path is not None
        else [DEFAULT_MANIFEST, FALLBACK_MANIFEST]
    )
    for path in candidates:
        if not path.is_file():
            continue
        data = read(path, {})
        if not isinstance(data, dict) or data.get('schema', 1) != 1:
            continue
        raw_sources = data.get('themes') if isinstance(data.get('themes'), dict) else {}
        validated: dict[str, dict[str, Any]] = {}
        for theme_id, spec in raw_sources.items():
            if not isinstance(theme_id, str) or not THEME_NAME_RE.fullmatch(theme_id):
                continue
            if not isinstance(spec, dict):
                continue
            url = spec.get('url')
            sha = spec.get('sha256')
            if (isinstance(url, str) and urlsplit(url).scheme == 'https'
                    and isinstance(sha, str) and SHA256_RE.fullmatch(sha.lower())):
                validated[theme_id] = {
                    'url': url,
                    'sha256': sha.lower(),
                    'subdir': str(spec.get('subdir', '')),
                }
        return validated
    return {}


def _download_verified(url: str, expected_sha256: str, *, fetcher: Any = None) -> bytes:
    parsed = urlsplit(url)
    if parsed.scheme != 'https' or not parsed.hostname:
        raise Failure('Cursor theme downloads require HTTPS URLs.')
    if fetcher is not None:
        data = fetcher(url)
    else:
        req = urllib.request.Request(url, headers={'User-Agent': 'CybexOS-pointers/1'})
        try:
            with urllib.request.urlopen(req, timeout=60) as resp:
                if urlsplit(resp.url).scheme != 'https':
                    raise Failure('Cursor theme download redirected away from HTTPS.')
                data = resp.read(MAX_ARCHIVE_BYTES + 1)
        except Exception as error:
            raise Failure('Could not download cursor theme archive.') from error
    if not isinstance(data, (bytes, bytearray)):
        raise Failure('Cursor theme fetcher returned invalid data.')
    if len(data) > MAX_ARCHIVE_BYTES:
        raise Failure('Cursor theme archive exceeds maximum allowed size.')
    actual = hashlib.sha256(data).hexdigest()
    if actual != expected_sha256.lower():
        raise Failure(
            f'Cursor theme archive checksum mismatch (expected {expected_sha256[:12]}, '
            f'got {actual[:12]}). Installation refused.'
        )
    return bytes(data)


def _safe_extract_tar(data: bytes, dest: Path) -> None:
    dest_resolved = dest.resolve()
    with tarfile.open(fileobj=io.BytesIO(data), mode='r:*') as archive:
        for member in archive.getmembers():
            if member.isdev() or member.isfifo():
                raise Failure('Cursor theme archive contains unsafe device or FIFO entries.')
            target = (dest_resolved / member.name).resolve()
            if not target.is_relative_to(dest_resolved):
                raise Failure('Cursor theme archive contains path traversal entries.')
            if member.issym() or member.islnk():
                link_target = Path(member.linkname)
                if link_target.is_absolute():
                    raise Failure('Cursor theme archive contains absolute symlinks.')
                resolved_link = (target.parent / link_target).resolve()
                if not resolved_link.is_relative_to(dest_resolved):
                    raise Failure('Cursor theme archive contains escaping symlinks.')
        archive.extractall(dest_resolved, filter='data')


def _safe_extract_zip(data: bytes, dest: Path) -> None:
    dest_resolved = dest.resolve()
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        for info in archive.infolist():
            target = (dest_resolved / info.filename).resolve()
            if not target.is_relative_to(dest_resolved):
                raise Failure('Cursor theme zip archive contains path traversal entries.')
        archive.extractall(dest_resolved)


def _find_cursor_theme_dir(root: Path, theme_id: str, subdir: str = '') -> Path | None:
    if subdir:
        candidate = (root / subdir).resolve()
        if candidate.is_relative_to(root.resolve()) and (candidate / 'cursors').is_dir():
            return candidate
    direct = root / theme_id
    if (direct / 'cursors').is_dir():
        return direct
    for dirpath, dirnames, _ in os.walk(root):
        path = Path(dirpath)
        if path.name == theme_id and (path / 'cursors').is_dir():
            return path
        if 'cursors' in dirnames and len(list(root.iterdir())) == 1:
            return path
    return None


def install_theme(
    theme_id: str,
    *,
    icons_dir: str | Path | None = None,
    system_icons_dir: str | Path = DEFAULT_SYSTEM_ICONS,
    manifest_path: str | Path | None = None,
    fetcher: Any = None,
) -> dict[str, Any]:
    """Install an optional cursor theme into `~/.local/share/icons/<theme_id>`."""
    name = validate_theme_name(theme_id)
    dest_root = user_icons_dir(icons_dir)
    dest_root.mkdir(parents=True, exist_ok=True)
    target = dest_root / name

    # 1. If shipped locally in /usr/share/icons (e.g. from [cybexos]), link or confirm present.
    sys_theme = Path(system_icons_dir) / name
    if (sys_theme / 'cursors').is_dir():
        return {'success': True, 'id': name, 'source': 'system', 'path': str(sys_theme)}

    # 2. Otherwise fetch from verified archive hash manifest.
    sources = load_sources(manifest_path)
    spec = sources.get(name)
    if spec is None:
        raise Failure(f'Cursor theme "{name}" has no verified download source configured.')

    if target.exists() and not (target / MANAGED_MARKER).is_file():
        raise Failure(
            f'"{name}" already exists in {dest_root} and is not managed by Cybex OS.'
        )

    archive_bytes = _download_verified(spec['url'], spec['sha256'], fetcher=fetcher)
    with tempfile.TemporaryDirectory(prefix='cybexos-pointer-') as tmpdir:
        tmp = Path(tmpdir)
        extract_dir = tmp / 'extract'
        extract_dir.mkdir()
        if spec['url'].endswith('.zip') or archive_bytes[:4] == b'PK\x03\x04':
            _safe_extract_zip(archive_bytes, extract_dir)
        else:
            _safe_extract_tar(archive_bytes, extract_dir)

        theme_src = _find_cursor_theme_dir(extract_dir, name, spec.get('subdir', ''))
        if theme_src is None:
            raise Failure(f'Downloaded archive does not contain a valid "{name}" cursor theme.')

        staging = dest_root / f'.{name}.cybexos-staging'
        if staging.exists():
            shutil.rmtree(staging)
        shutil.copytree(theme_src, staging, symlinks=True)
        atomic(staging / MANAGED_MARKER, {'schema': 1, 'id': name, 'sha256': spec['sha256']}, 0o644)

        backup = dest_root / f'.{name}.cybexos-old'
        if backup.exists():
            shutil.rmtree(backup)
        if target.exists():
            target.rename(backup)
        try:
            staging.rename(target)
        except BaseException:
            if backup.exists() and not target.exists():
                backup.rename(target)
            raise
        finally:
            if backup.exists():
                shutil.rmtree(backup, ignore_errors=True)
            if staging.exists():
                shutil.rmtree(staging, ignore_errors=True)

    return {'success': True, 'id': name, 'source': 'download', 'path': str(target)}


def remove_theme(
    theme_id: str,
    *,
    icons_dir: str | Path | None = None,
) -> dict[str, Any]:
    """Remove a Cybex OS-managed downloaded cursor theme from `~/.local/share/icons`."""
    name = validate_theme_name(theme_id)
    target = user_icons_dir(icons_dir) / name
    if not target.exists():
        return {'success': True, 'removed': False, 'id': name}
    if not (target / MANAGED_MARKER).is_file():
        raise Failure(f'"{name}" is not a downloaded Cybex OS cursor theme and cannot be removed.')
    shutil.rmtree(target)
    return {'success': True, 'removed': True, 'id': name}


def list_installed(*, icons_dir: str | Path | None = None) -> list[dict[str, Any]]:
    """List cursor themes installed in the user icons directory."""
    root = user_icons_dir(icons_dir)
    if not root.is_dir():
        return []
    found = []
    for entry in sorted(root.iterdir()):
        if entry.is_dir() and (entry / 'cursors').is_dir() and THEME_NAME_RE.fullmatch(entry.name):
            found.append({
                'id': entry.name,
                'managed': (entry / MANAGED_MARKER).is_file(),
                'path': str(entry),
            })
    return found
