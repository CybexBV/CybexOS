"""OS-neutral path, binary trust and capability resolver for Cybex OS."""
import os
from pathlib import Path
import shutil

from .common import Failure, read

RELEASE_FILE = Path('/etc/cybexos/release.json')
RUNTIME_DIR = Path('/etc/cybexos/runtime')
BASES = ('nixos', 'arch')

NIXOS_CAPABILITIES = {
    'immediateRegion': False,
    'separateUpdateSources': True,
    'rebootRequiredForUpdates': False,
    'supportsRepoRebuildHold': False,
    'supportsPrebuiltHold': True,
    'immediateMaintenancePolicy': False,
    'configModel': 'nixos',
}

ARCH_CAPABILITIES = {
    'immediateRegion': True,
    'separateUpdateSources': False,
    'rebootRequiredForUpdates': True,
    'supportsRepoRebuildHold': True,
    'supportsPrebuiltHold': False,
    'immediateMaintenancePolicy': True,
    'configModel': 'arch',
}

_NIXOS_TRUSTED_PREFIXES = (
    '/nix/store/',
    '/run/current-system/sw/bin/',
    '/run/wrappers/bin/',
)

_ARCH_TRUSTED_PREFIXES = (
    '/usr/bin/',
    '/usr/lib/cybexos/',
    '/usr/sbin/',
)


def _release_path(path=None) -> Path:
    if path is not None:
        return Path(path)
    override = os.environ.get('CYBEXOS_RELEASE_FILE')
    return Path(override) if override else RELEASE_FILE


def _resolve_base(base=None, path=None) -> str:
    if base is None:
        return os_base(path)
    if base not in BASES:
        raise ValueError(f'Unsupported OS base: {base!r}')
    return base


def load_release(path=None) -> dict:
    """Read `/etc/cybexos/release.json` (or `CYBEXOS_RELEASE_FILE`), returning `{}` if absent."""
    try:
        value = read(_release_path(path), {})
    except (Failure, OSError):
        return {}
    return dict(value) if isinstance(value, dict) else {}


def os_base(path=None) -> str:
    """Active base OS (`'nixos'` or `'arch'`), defaulting to `'nixos'` when absent."""
    value = load_release(path).get('base')
    return value if value in BASES else 'nixos'


def is_arch(path=None) -> bool:
    return os_base(path) == 'arch'


def is_nixos(path=None) -> bool:
    return os_base(path) == 'nixos'


def default_capabilities(base=None) -> dict:
    resolved = _resolve_base(base)
    return dict(ARCH_CAPABILITIES if resolved == 'arch' else NIXOS_CAPABILITIES)


def capabilities(path=None) -> dict:
    """Effective OS capabilities merged with defaults for the active base."""
    release = load_release(path)
    base = release.get('base') if release.get('base') in BASES else 'nixos'
    result = default_capabilities(base)
    declared = release.get('capabilities')
    if isinstance(declared, dict):
        for key, default in result.items():
            value = declared.get(key)
            if type(value) is type(default):
                result[key] = value
        for key, value in declared.items():
            if key not in result and isinstance(value, (bool, str, int, float)):
                result[key] = value
    return result


def share_dir(base=None) -> Path:
    """Packaged read-only Cybex OS share directory."""
    override = os.environ.get('CYBEXOS_SHARE_DIR')
    if override:
        return Path(override)
    resolved = _resolve_base(base)
    return (Path('/usr/share/cybexos') if resolved == 'arch'
            else Path('/run/current-system/sw/share/cybexos'))


def runtime_dir() -> Path:
    """Active Cybex OS runtime directory."""
    return RUNTIME_DIR


def is_trusted_system_binary(path, *, base=None) -> bool:
    """Whether `path` (and its resolved symlink target) lives in a trusted system directory."""
    if not isinstance(path, (str, os.PathLike)):
        return False
    raw = os.fspath(path)
    if not raw or not raw.startswith('/') or '\x00' in raw or raw.endswith('/'):
        return False
    segments = raw.split('/')
    if '..' in segments or '.' in segments:
        return False
    resolved_base = _resolve_base(base)
    prefixes = _ARCH_TRUSTED_PREFIXES if resolved_base == 'arch' else _NIXOS_TRUSTED_PREFIXES

    def matches(candidate: str) -> bool:
        return any(candidate.startswith(prefix) and len(candidate) > len(prefix)
                   for prefix in prefixes)

    if not matches(raw):
        return False
    try:
        canonical = os.path.realpath(raw)
    except OSError:
        return False
    return matches(canonical)


def executable(name: str, *, wrapper: bool = False, base=None) -> str:
    """Resolve a system executable path for the active OS without trusting hostile PATH entries."""
    if (not isinstance(name, str) or not name or '/' in name
            or '\x00' in name or name in ('.', '..')):
        raise ValueError(f'Invalid executable name: {name!r}')
    resolved_base = _resolve_base(base)
    if resolved_base == 'arch':
        candidates = (f'/usr/bin/{name}',)
    elif wrapper:
        candidates = (f'/run/wrappers/bin/{name}', f'/run/current-system/sw/bin/{name}')
    else:
        candidates = (f'/run/current-system/sw/bin/{name}',)
    for candidate in candidates:
        if os.path.exists(candidate):
            return candidate
    if not (wrapper and resolved_base == 'nixos'):
        found = shutil.which(name)
        if found and is_trusted_system_binary(found, base=resolved_base):
            return found
    return candidates[0]


def booted_system_root(base=None) -> Path:
    """Root directory of the currently booted system."""
    resolved = _resolve_base(base)
    return Path('/') if resolved == 'arch' else Path('/run/booted-system')
