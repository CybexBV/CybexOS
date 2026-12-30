"""Arch Linux pacman inventory, curated catalogue merge, vendor recipes and software staging."""
from __future__ import annotations

from collections import deque
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
from typing import Any

from ... import flathub, paths, software as nix_software
from ...common import CommandFailure, Failure, Runner, atomic, parse, read

PACMAN_LOCAL_REL = Path('usr/lib/sysimage/pacman/local')
ROOT_SELECTED_REL = Path('etc/cybexos/software-selected.json')
DEFAULT_SELECTED_PATH = Path('/var/lib/cybexos/software-selected.json')
REPO_SOFTWARE_DIR = Path(__file__).resolve().parents[4] / 'desktop/software'
DEFAULT_VENDOR_DIRS = (
    Path('/usr/share/cybexos/vendor'),
    Path('arch/vendor'),
    Path(__file__).resolve().parents[4] / 'arch/vendor',
)

PKG_NAME_RE = re.compile(r'^[a-z0-9@._+-]{1,128}$')
ATTR_NAME_RE = re.compile(r'^[A-Za-z0-9@._+-]{1,128}$')
SHA256_RE = re.compile(r'^[0-9a-f]{64}$')

# System roots that mark a package (and its transitive dependencies) as owned by Cybex OS.
CYBEXOS_META_PREFIXES = ('cybexos-',)
CYBEXOS_CORE_ROOTS = frozenset({
    'cybexos-system',
    'cybexos-desktop',
    'cybexos-base',
    'base',
    'linux',
    'linux-firmware',
    'btrfs-progs',
    'grub',
    'hyprland',
    'quickshell',
    'sddm',
    'networkmanager',
    'nftables',
    'apparmor',
})

# Default Nix attribute -> Arch package name translations when no arch-packages.json overrides them.
DEFAULT_NIX_TO_ARCH: dict[str, str | None] = {
    'zed-editor': 'zed',
    'dbeaver-bin': 'dbeaver',
    'fontforge-gtk': 'fontforge',
    'bitwarden-desktop': 'bitwarden',
    'rustdesk-flutter': 'rustdesk',
    'wireshark': 'wireshark-qt',
    'zeroad': '0ad',
    'proton-vpn': 'proton-vpn-gtk-app',
    'gcompris': 'gcompris-qt',
    'google-chrome': None,  # proprietary vendor/Flathub
    'brave-origin': None,
    'ardia': None,
    'ardia-nightly': None,
    '1password': None,
    '1password-gui': None,
    '_1password-gui': None,
    'claude-code': None,
    'chatgpt': None,
    'vscode': None,
    'slack': None,
    'zoom': None,
    'zoom-us': None,
    'spotify': 'spotify-launcher',
    'discord': 'discord',
    'signal-desktop': 'signal-desktop',
    'telegram-desktop': 'telegram-desktop',
    'obsidian': 'obsidian',
    'onlyoffice-desktopeditors': None,
    'vscodium': None,
    'github-desktop': None,
    'postman': None,
    'insomnia': None,
    'bruno': None,
    'penpot-desktop': None,
    'super-productivity': 'super-productivity',
    'joplin-desktop': None,
    'logseq': None,
    'heroic': None,
    'prismlauncher': 'prismlauncher',
    'podman-desktop': 'podman-desktop',
    'upscayl': None,
    'vesktop': None,
    'warp-terminal': None,
    'vivaldi': 'vivaldi',
    'libreoffice': 'libreoffice-fresh',
    'synfigstudio': 'synfigstudio',
    'kdePackages.okular': 'okular',
    'kdePackages.kate': 'kate',
    'kdePackages.dolphin': 'dolphin',
    'kdePackages.gwenview': 'gwenview',
    'kdePackages.kdenlive': 'kdenlive',
    'kdePackages.marble': 'marble',
    'kdePackages.kalzium': 'kalzium',
}

# Known Nix attribute aliases for vendor recipes.
VENDOR_EXTRA_ALIASES: dict[str, tuple[str, ...]] = {
    '1password': ('1password-gui', '_1password-gui'),
    'brave-origin': ('brave',),
}

# Component package mapping for `/etc/cybexos/components.json`.
COMPONENT_PACMAN_PACKAGES: dict[str, tuple[str, ...]] = {
    'cybexos': ('cybexos-system', 'cybexos-desktop'),
    'kernel': ('linux',),
    'graphics': ('mesa',),
    'nvidia': ('nvidia-open-dkms', 'nvidia-dkms', 'nvidia-open', 'nvidia'),
    'firmware': ('linux-firmware',),
    'hyprland': ('hyprland',),
}


_DEP_SPLIT_RE = re.compile(r'[<>=:]')


def parse_pacman_desc(text: str) -> dict[str, list[str]]:
    """Parse a pacman local DB `desc` file into section -> list of non-empty lines."""
    sections: dict[str, list[str]] = {}
    current: list[str] | None = None
    for raw in text.splitlines():
        line = raw.strip()
        if not line:
            current = None
            continue
        if line[0] == '%' and line[-1] == '%' and len(line) > 2:
            key = line[1:-1]
            current = sections.get(key)
            if current is None:
                current = []
                sections[key] = current
        elif current is not None:
            current.append(line)
    return sections


def _strip_dep_name(dep: str) -> str:
    match = _DEP_SPLIT_RE.search(dep)
    return (dep[:match.start()] if match is not None else dep).strip()


def parse_desktop_file(path: Path) -> dict[str, str] | None:
    """Return a visible application for the launcher, or None for a hidden or invalid entry."""
    if not nix_software.DESKTOP_ID.fullmatch(path.name):
        return None
    try:
        text = path.read_text(encoding='utf-8', errors='replace')[:65536]
    except OSError:
        return None
    section = None
    values: dict[str, str] = {}
    for raw in text.splitlines():
        line = raw.strip()
        if line.startswith('['):
            section = line
        elif section == '[Desktop Entry]' and '=' in line and not line.startswith('#'):
            key, val = line.split('=', 1)
            values.setdefault(key.strip(), val.strip())
    if (values.get('Type') == 'Application' and values.get('Name')
            and values.get('NoDisplay', '').lower() != 'true'
            and values.get('Hidden', '').lower() != 'true'):
        return {
            'id': path.name,
            'name': values['Name'][:128],
            'icon': values.get('Icon', '')[:512],
        }
    return None


def _read_local_db_and_digest(
    root: str | Path = '/',
    *,
    compute_digest: bool = False,
) -> tuple[dict[str, dict[str, Any]], str]:
    """Read all installed packages directly from `<root>/usr/lib/sysimage/pacman/local`."""
    root_path = Path(root)
    local_dir = os.path.join(os.fspath(root_path), 'usr/lib/sysimage/pacman/local')
    packages: dict[str, dict[str, Any]] = {}
    digest = hashlib.sha256() if compute_digest else None
    try:
        with os.scandir(local_dir) as it:
            entries = sorted((e for e in it if e.is_dir()), key=lambda e: e.name)
    except OSError:
        return packages, digest.hexdigest() if digest is not None else ''

    update = digest.update if digest is not None else None
    for entry in entries:
        entry_path = entry.path
        try:
            with open(entry_path + '/desc', 'rb') as fh:
                raw_desc = fh.read()
        except OSError:
            continue
        if update is not None:
            update(entry.name.encode('utf-8'))
            update(b'\0')
            update(raw_desc)
            update(b'\0')

        sections = parse_pacman_desc(raw_desc.decode('utf-8', errors='replace'))
        names = sections.get('NAME')
        versions = sections.get('VERSION')
        if not names or not versions:
            continue
        name = names[0]
        version = versions[0]
        desc_lines = sections.get('DESC')
        desc = ' '.join(desc_lines)[:2048] if desc_lines else ''
        raw_depends = sections.get('DEPENDS')
        depends = [s for d in raw_depends if (s := _strip_dep_name(d))] if raw_depends else []
        raw_provides = sections.get('PROVIDES')
        provides = [s for p in raw_provides if (s := _strip_dep_name(p))] if raw_provides else []
        raw_conflicts = sections.get('CONFLICTS')
        conflicts = [s for c in raw_conflicts if (s := _strip_dep_name(c))] if raw_conflicts else []
        raw_reason = sections.get('REASON')
        reason = int(raw_reason[0]) if raw_reason and raw_reason[0].isdigit() else 0
        raw_size = sections.get('SIZE')
        size = int(raw_size[0]) if raw_size and raw_size[0].isdigit() else 0

        apps: list[dict[str, str]] = []
        try:
            with open(entry_path + '/files', 'rb') as fh:
                raw_files = fh.read()
        except OSError:
            raw_files = b''
        if b'usr/share/applications/' in raw_files:
            in_files = False
            for raw_line in raw_files.splitlines():
                line = raw_line.strip()
                if not line:
                    in_files = False
                elif line[0] == 37 and line[-1] == 37 and len(line) > 2:
                    in_files = line == b'%FILES%'
                elif (in_files and line.startswith(b'usr/share/applications/')
                      and line.endswith(b'.desktop')):
                    rel_file = line.decode('utf-8', errors='replace')
                    parsed = parse_desktop_file(root_path / rel_file)
                    if parsed is not None:
                        apps.append(parsed)

        packages[name] = {
            'name': name,
            'version': version,
            'description': desc,
            'depends': depends,
            'provides': provides,
            'conflicts': conflicts,
            'explicit': reason == 0,
            'size': size,
            'apps': apps,
        }
    return packages, digest.hexdigest() if digest is not None else ''


def read_local_db(root: str | Path = '/') -> dict[str, dict[str, Any]]:
    """Read all installed packages directly from `<root>/usr/lib/sysimage/pacman/local`."""
    packages, _ = _read_local_db_and_digest(root, compute_digest=False)
    return packages


def pacman_local_digest(root: str | Path = '/') -> str:
    """Deterministic SHA-256 digest of the installed pacman local DB for drift detection."""
    local_dir = os.path.join(os.fspath(root), 'usr/lib/sysimage/pacman/local')
    digest = hashlib.sha256()
    try:
        with os.scandir(local_dir) as it:
            entries = sorted((e for e in it if e.is_dir()), key=lambda e: e.name)
    except OSError:
        return digest.hexdigest()
    update = digest.update
    for entry in entries:
        try:
            with open(entry.path + '/desc', 'rb') as fh:
                data = fh.read()
        except OSError:
            continue
        update(entry.name.encode('utf-8'))
        update(b'\0')
        update(data)
        update(b'\0')
    return digest.hexdigest()


def read_selected(selected_path: str | Path = DEFAULT_SELECTED_PATH) -> list[str]:
    """Read packages chosen via Software (`/var/lib/cybexos/software-selected.json`)."""
    data = read(Path(selected_path), {'schema': 1, 'packages': []})
    if (not isinstance(data, dict) or data.get('schema') != 1
            or not isinstance(data.get('packages'), list)):
        return []
    return sorted({
        pkg for pkg in data['packages']
        if isinstance(pkg, str) and PKG_NAME_RE.fullmatch(pkg)
    })


def write_selected(
    packages: list[str],
    selected_path: str | Path = DEFAULT_SELECTED_PATH,
) -> list[str]:
    """Persist validated Software-selected Arch package list atomically."""
    clean = validate_package_names(packages)
    atomic(Path(selected_path), {'schema': 1, 'packages': clean}, 0o644)
    return clean


def sync_selected_from_root(
    root: str | Path,
    selected_path: str | Path = DEFAULT_SELECTED_PATH,
) -> list[str] | None:
    """Restore `/var/lib/cybexos/software-selected.json` from `<root>/etc/cybexos/software-selected.json`."""
    src = Path(root) / ROOT_SELECTED_REL
    if not src.is_file() or src.is_symlink():
        return None
    try:
        data = read(src)
    except (Failure, OSError):
        return None
    if (not isinstance(data, dict) or data.get('schema') != 1
            or not isinstance(data.get('packages'), list)):
        return None
    clean = sorted({
        pkg for pkg in data['packages']
        if isinstance(pkg, str) and PKG_NAME_RE.fullmatch(pkg)
    })
    return write_selected(clean, selected_path)


def validate_package_names(values: Any) -> list[str]:
    if (not isinstance(values, list) or len(values) > 512
            or any(not isinstance(p, str) or not PKG_NAME_RE.fullmatch(p) for p in values)
            or len(set(values)) != len(values)):
        raise Failure('Choose up to 512 distinct Arch package names.')
    return sorted(values)


def _cybexos_owned_closure(installed: dict[str, dict[str, Any]]) -> set[str]:
    """Compute all packages owned by Cybex OS (core/feature meta-packages and their deps)."""
    provide_map: dict[str, list[str]] = {}
    for pkg_name, meta in installed.items():
        provide_map.setdefault(pkg_name, []).append(pkg_name)
        for prov in meta.get('provides') or []:
            provide_map.setdefault(prov, []).append(pkg_name)

    roots = [
        name for name in installed
        if name in CYBEXOS_CORE_ROOTS or name.startswith(CYBEXOS_META_PREFIXES)
    ]
    owned: set[str] = set()
    queue = deque(roots)
    while queue:
        current = queue.popleft()
        if current in owned or current not in installed:
            continue
        owned.add(current)
        for dep in installed[current].get('depends') or []:
            for provider in provide_map.get(dep, ()):
                if provider not in owned:
                    queue.append(provider)
    return owned


def classify_origins(
    installed: dict[str, dict[str, Any]],
    selected: set[str],
) -> dict[str, list[str]]:
    """Classify every installed package into `cybexos`, `software`, and/or `personal` origins."""
    cybex_owned = _cybexos_owned_closure(installed)
    origins: dict[str, list[str]] = {}
    for name, meta in installed.items():
        tags: list[str] = []
        if name in cybex_owned:
            tags.append('cybexos')
        if name in selected:
            tags.append('software')
        if not tags and meta.get('explicit'):
            tags.append('personal')
        if not tags:
            # Transitive dependency of a software or personal package: inherit conservatively.
            tags.append('personal')
        origins[name] = tags
    return origins


def build_software_inventory(
    root: str | Path = '/',
    *,
    selected_path: str | Path = DEFAULT_SELECTED_PATH,
    desired: list[str] | None = None,
    _installed: dict[str, dict[str, Any]] | None = None,
) -> dict[str, Any]:
    """Build `/etc/cybexos/software.json`-compatible inventory from the Arch pacman DB."""
    installed = _installed if _installed is not None else read_local_db(root)
    selected = read_selected(selected_path)
    selected_set = set(selected)
    origins_map = classify_origins(installed, selected_set)

    rows: list[dict[str, Any]] = []
    for name in sorted(installed):
        meta = installed[name]
        pkg_origins = origins_map[name]
        # Keep explicit packages and cybexos/software-managed packages prominent.
        if not (meta['explicit'] or 'cybexos' in pkg_origins or 'software' in pkg_origins):
            continue
        rows.append({
            'name': name,
            'version': meta['version'],
            'path': f'arch:{name}={meta["version"]}',
            'description': meta['description'],
            'origins': pkg_origins,
            'attributes': [name] if 'software' in pkg_origins else [],
            'apps': meta.get('apps') or [],
        })
    effective_desired = sorted(desired) if desired is not None else list(selected)
    return {
        'schema': 1,
        'packages': rows,
        'selected': selected,
        'desired': effective_desired,
        'configurationChanged': effective_desired != selected,
    }


def build_components_manifest(
    root: str | Path = '/',
    *,
    snapshot_label: str = '',
    cybexos_version: str | None = None,
) -> dict[str, Any]:
    """Build `/etc/cybexos/components.json` from installed pacman packages in `root`."""
    root_path = Path(root)
    installed = read_local_db(root_path)
    existing = read(root_path / 'etc/cybexos/components.json', {})
    existing_comp = (
        existing.get('components')
        if isinstance(existing, dict) and isinstance(existing.get('components'), dict)
        else {}
    )
    components: dict[str, str] = {}
    for comp, pkg_names in COMPONENT_PACMAN_PACKAGES.items():
        for pkg_name in pkg_names:
            if pkg_name in installed:
                components[comp] = installed[pkg_name]['version']
                break
    if cybexos_version:
        components['cybexos'] = cybexos_version
    else:
        rel = read(root_path / 'etc/cybexos/release.json', {})
        rel_ver = rel.get('version') if isinstance(rel, dict) else None
        if isinstance(rel_ver, str) and rel_ver:
            components['cybexos'] = rel_ver
        elif isinstance(existing_comp.get('cybexos'), str) and existing_comp['cybexos']:
            components['cybexos'] = existing_comp['cybexos']
        elif 'cybexos' in components:
            # Strip pacman -pkgrel when falling back to cybexos-system package version.
            components['cybexos'] = components['cybexos'].rsplit('-', 1)[0]
    if snapshot_label:
        components['arch'] = snapshot_label
    elif isinstance(existing_comp.get('arch'), str) and existing_comp['arch']:
        components['arch'] = existing_comp['arch']
    return {'schema': 1, 'components': components}


def build_staged_highlights(
    package_changes: list[dict[str, Any]],
    before_components: dict[str, str],
    after_components: dict[str, str],
    live_db: dict[str, dict[str, Any]],
    cand_db: dict[str, dict[str, Any]],
) -> dict[str, Any]:
    """Group staged Arch package changes into components, apps, tools and background."""
    from ... import review

    comp_rows: list[dict[str, Any]] = []
    for name in review.COMPONENTS:
        old, new = before_components.get(name), after_components.get(name)
        if old == new or (old is None and not before_components) or (new is None and not after_components):
            continue
        comp_rows.append({'id': name, 'before': old, 'after': new})

    comp_pkg_names = {
        pkg
        for row in comp_rows
        for pkg in COMPONENT_PACMAN_PACKAGES.get(row['id'], ())
    }
    apps_rows: list[dict[str, Any]] = []
    tools_rows: list[dict[str, Any]] = []
    shown_names = set(comp_pkg_names)
    background: dict[str, dict[str, Any]] = {}

    def add_background(name: str) -> None:
        old = (live_db.get(name) or {}).get('version')
        new = (cand_db.get(name) or {}).get('version')
        background[name] = {'name': name, 'kind': review.row_kind(old, new), 'before': old, 'after': new}


    for change in package_changes:
        name = change.get('name') or ''
        if not name or name in comp_pkg_names:
            continue
        if change.get('kind') == 'updated' and change.get('before') == change.get('after'):
            continue
        meta = cand_db.get(name) or live_db.get(name) or {}
        pkg_apps = meta.get('apps') or []
        if pkg_apps:
            apps_rows.append(
                change | {'title': pkg_apps[0]['name'], 'icon': pkg_apps[0]['icon']}
            )
            shown_names.add(name)
        elif meta.get('explicit'):
            tools_rows.append(change)
            shown_names.add(name)
        else:
            add_background(name)

    for pkg_name in set(live_db) | set(cand_db):
        if pkg_name in shown_names:
            continue
        old_ver = (live_db.get(pkg_name) or {}).get('version')
        new_ver = (cand_db.get(pkg_name) or {}).get('version')
        if old_ver != new_ver:
            add_background(pkg_name)

    size_change = (
        sum(int(m.get('size') or 0) for m in cand_db.values())
        - sum(int(m.get('size') or 0) for m in live_db.values())
    )
    return {
        'schema': 1,
        'components': comp_rows,
        'apps': apps_rows,
        'tools': tools_rows,
        'packages': [background[name] for name in sorted(background, key=str.casefold)],
        'background': len(background),
        # A rebuilt Arch package has a new release number, so it is listed.
        'rebuilt': 0,
        'sizeChange': size_change,
    }


def resolve_software_source(source: str | Path | None = None) -> Path:
    """Resolve the directory holding `catalogue.json` and `arch-packages.json`."""
    if source is not None:
        return Path(source)
    installed = paths.share_dir('arch') / 'software'
    if (installed / 'arch-packages.json').is_file() or (installed / 'catalogue.json').is_file():
        return installed
    if (REPO_SOFTWARE_DIR / 'arch-packages.json').is_file():
        return REPO_SOFTWARE_DIR
    return installed


def vendor_package_name(recipe: dict[str, Any]) -> str:
    """Return the local pacman package name produced by `cybexos-vendor-install` for `recipe`."""
    pkg_meta = recipe.get('package')
    if isinstance(pkg_meta, dict) and isinstance(pkg_meta.get('name'), str) and pkg_meta['name']:
        return pkg_meta['name']
    return str(recipe['id'])


def load_vendor_recipes(
    vendor_dirs: tuple[Path, ...] | list[Path] = DEFAULT_VENDOR_DIRS,
) -> dict[str, dict[str, Any]]:
    """Load verified client-side vendor recipes (never proprietary binaries from `[cybexos]`)."""
    recipes: dict[str, dict[str, Any]] = {}
    for directory in vendor_dirs:
        path = Path(directory)
        if not path.is_dir():
            continue
        for recipe_file in sorted(path.glob('*.json')):
            try:
                data = parse(recipe_file.read_bytes())
            except (Failure, OSError):
                continue
            if not isinstance(data, dict):
                continue
            app_id = data.get('id')
            url = data.get('url')
            sha = data.get('sha256')
            if (isinstance(app_id, str) and app_id
                    and isinstance(url, str) and url.startswith('https://')
                    and isinstance(sha, str) and SHA256_RE.fullmatch(sha)):
                keys = [app_id, recipe_file.stem, vendor_package_name(data)]
                aliases = data.get('aliases')
                if isinstance(aliases, list):
                    keys.extend(a for a in aliases if isinstance(a, str) and a)
                keys.extend(VENDOR_EXTRA_ALIASES.get(app_id, ()))
                for key in keys:
                    recipes.setdefault(key, data)
    return recipes


def _version_key(version: str) -> tuple[tuple[int, int | str], ...]:
    """Split a version string into comparable numeric/lexical tokens, ordered
    as vercmp does: 1.0nightly.2 is older than 1.0, and that older than 1.0.1."""
    tokens = re.findall(r'\d+|[A-Za-z]+', version)
    return (*((2, int(t)) if t.isdigit() else (0, t.lower()) for t in tokens), (1, 0))


def _pacman_version_older(installed_ver: str, target_ver: str) -> bool:
    """True when `installed_ver` (`ver-rel`) is strictly older than `target_ver`."""
    if installed_ver == target_ver:
        return False
    vercmp = shutil.which('vercmp')
    if vercmp:
        res = subprocess.run([vercmp, installed_ver, target_ver], text=True, capture_output=True, check=False)
        if res.returncode == 0:
            try:
                return int(res.stdout.strip()) < 0
            except ValueError:
                pass
    old_v, _, old_r = installed_ver.rpartition('-')
    new_v, _, new_r = target_ver.rpartition('-')
    if old_v != new_v:
        return _version_key(old_v) < _version_key(new_v)
    return (int(old_r) if old_r.isdigit() else 0) < (int(new_r) if new_r.isdigit() else 0)


def vendor_upgrades(root: Path) -> list[str]:
    """Return installed Cybex OS vendor apps whose signed candidate recipe is newer.

    Pacman's -Su ignores local vendor packages. Check every installed package
    built by `Cybex OS vendor installer` against the candidate root's signed
    `/usr/share/cybexos/vendor/*.json` recipes so both upstream version bumps
    and fixed-group pkgrel bumps upgrade automatically during staging.
    """
    recipes = load_vendor_recipes([root / 'usr/share/cybexos/vendor'])
    installed = read_local_db(root)
    upgrades: list[str] = []
    for key, recipe in recipes.items():
        if key != recipe['id']:
            continue
        name = vendor_package_name(recipe)
        if name not in installed:
            continue
        # As cybexos-vendor-install's package_version names it.
        version = recipe['version'].replace('-nightly.', 'nightly.').replace('-', '_')
        release = int((recipe.get('package') or {}).get('pkgrel', 1))
        target = f'{version}-{release}'
        has_fixed_groups = any('gid' in g for g in recipe.get('install', {}).get('groups', []))
        if has_fixed_groups and not (root / f'usr/lib/sysusers.d/cybexos-vendor-{name}.conf').is_file():
            # Same-version fixed-group rebuild requires sysusers.d; allow normal version upgrades.
            fixed_group_ready = False
        else:
            fixed_group_ready = True
        for desc in (root / PACMAN_LOCAL_REL).glob(f'{name}-*/desc'):
            fields = parse_pacman_desc(desc.read_text(encoding='utf-8', errors='replace'))
            if fields.get('NAME') != [name] or fields.get('PACKAGER') != ['Cybex OS vendor installer']:
                continue
            current = (fields.get('VERSION') or [''])[0]
            if not current:
                continue
            prev_ver, _, prev_rel = current.rpartition('-')
            if prev_ver == version:
                if has_fixed_groups and not fixed_group_ready:
                    continue
                if prev_rel.isdigit() and int(prev_rel) < release:
                    upgrades.append(key)
                    break
            elif _pacman_version_older(current, target):
                upgrades.append(key)
                break
    return sorted(upgrades)


def vendor_group_upgrades(root: Path) -> list[str]:
    """Backwards-compatible alias for `vendor_upgrades`."""
    return vendor_upgrades(root)


def load_arch_mapping(source: str | Path | None = None) -> dict[str, str | None]:
    """Load `arch-packages.json` mapping Nix attribute -> Arch package name (or null)."""
    mapping = dict(DEFAULT_NIX_TO_ARCH)
    src = resolve_software_source(source)
    override_path = src / 'arch-packages.json'
    if override_path.is_file():
        data = read(override_path, {})
        if isinstance(data, dict):
            for key, val in data.items():
                if key in ('schema', 'apps', 'profiles', 'roles'):
                    continue
                if isinstance(key, str) and (val is None or isinstance(val, str)):
                    mapping[key] = val
    return mapping


def translate_attribute(attribute: str, mapping: dict[str, str | None]) -> str | None:
    """Map a Nix catalogue attribute to an Arch pacman package name, or None."""
    if attribute in mapping:
        return mapping[attribute]
    if '.' in attribute:
        tail = attribute.rsplit('.', 1)[1].lower()
        return tail if PKG_NAME_RE.fullmatch(tail) else None
    lowered = attribute.lower()
    return lowered if PKG_NAME_RE.fullmatch(lowered) else None


def resolve_software_item(
    attribute: str,
    mapping: dict[str, str | None],
    vendor_recipes: dict[str, dict[str, Any]],
) -> tuple[str, str | None, dict[str, Any] | None]:
    """Normalize a Nix attribute or Arch package name consistently across catalogue/check/stage.

    Returns `(kind, arch_package, vendor_recipe)` where `kind` is `'pacman'`,
    `'vendor'`, or `'unavailable'`.
    """
    if attribute in mapping:
        mapped = mapping[attribute]
        if mapped is not None:
            return 'pacman', mapped, None
        vendor = vendor_recipes.get(attribute)
        if vendor is not None:
            return 'vendor', vendor_package_name(vendor), vendor
        return 'unavailable', None, None

    vendor = vendor_recipes.get(attribute)
    if vendor is not None:
        return 'vendor', vendor_package_name(vendor), vendor

    arch_pkg = translate_attribute(attribute, mapping)
    if arch_pkg is not None:
        return 'pacman', arch_pkg, None
    return 'unavailable', None, None


def load_arch_apps_spec(source: str | Path | None = None) -> dict[str, str]:
    """Load the `apps` delivery map from `arch-packages.json` (`id -> repo:pkg|flathub:id|vendor:id`)."""
    src = resolve_software_source(source)
    override_path = src / 'arch-packages.json'
    if not override_path.is_file():
        return {}
    data = read(override_path, {})
    apps = data.get('apps') if isinstance(data, dict) else None
    if not isinstance(apps, dict):
        return {}
    return {
        k: v for k, v in apps.items()
        if isinstance(k, str) and isinstance(v, str)
    }


def resolve_catalogue_entry(
    app: dict[str, Any],
    *,
    source: str | Path | None = None,
    vendor_dirs: tuple[Path, ...] | list[Path] = DEFAULT_VENDOR_DIRS,
    mapping: dict[str, str | None] | None = None,
    vendor_recipes: dict[str, dict[str, Any]] | None = None,
    apps_spec: dict[str, str] | None = None,
) -> dict[str, Any]:
    """Resolve a catalogue app entry to its Arch delivery (`native`, `vendor`, or `flathub`)."""
    src = resolve_software_source(source)
    pkg_map = mapping if mapping is not None else load_arch_mapping(src)
    recipes = vendor_recipes if vendor_recipes is not None else load_vendor_recipes(vendor_dirs)
    specs = apps_spec if apps_spec is not None else load_arch_apps_spec(src)

    attribute = str(app.get('attribute') or '')
    app_id = str(app.get('id') or '')
    kind, resolved_pkg, vendor = resolve_software_item(attribute, pkg_map, recipes)
    if vendor is None and app_id:
        vendor = recipes.get(app_id)
        if vendor is not None and kind == 'unavailable':
            kind = 'vendor'
            resolved_pkg = vendor_package_name(vendor)

    delivery = 'native' if kind == 'pacman' else ('vendor' if kind == 'vendor' else 'flathub')
    flathub_id = app.get('appstream') if delivery == 'flathub' else None
    if delivery == 'flathub' and not flathub_id and app_id:
        spec = specs.get(app_id, '')
        if spec.startswith('flathub:'):
            flathub_id = spec.split(':', 1)[1].strip() or None
    return {
        'delivery': delivery,
        'package': resolved_pkg,
        'archPackage': resolved_pkg if kind == 'pacman' else None,
        'vendorRecipe': vendor['id'] if vendor else None,
        'flathub': flathub_id,
    }


def _parse_pacman_search(output: str) -> list[dict[str, str]]:
    """Parse `pacman -Ss` output into catalogue-compatible search rows."""
    rows: list[dict[str, str]] = []
    lines = output.splitlines()
    idx = 0
    while idx < len(lines):
        header = lines[idx]
        idx += 1
        if not header or header.startswith(' '):
            continue
        parts = header.split()
        if len(parts) < 2 or '/' not in parts[0]:
            continue
        repo, name = parts[0].split('/', 1)
        version = parts[1]
        description = ''
        if idx < len(lines) and lines[idx].startswith(' '):
            description = lines[idx].strip()[:2048]
            idx += 1
        if PKG_NAME_RE.fullmatch(name):
            rows.append({
                'attribute': name,
                'name': name,
                'repo': repo,
                'version': version,
                'description': description,
            })
    return rows


def _parse_pacman_info(output: str) -> dict[str, dict[str, Any]]:
    """Parse `pacman -Si` output into per-package version and download size metadata."""
    results: dict[str, dict[str, Any]] = {}
    current: dict[str, Any] = {}
    for line in output.splitlines():
        stripped = line.strip()
        if not stripped:
            if current.get('name'):
                results[current['name']] = current
            current = {}
            continue
        if ':' not in line or line.startswith(' '):
            continue
        key, val = line.split(':', 1)
        k = key.strip().lower()
        if k in ('error', 'warning'):
            continue
        v = val.strip()
        if k == 'name':
            current['name'] = v
        elif k == 'version':
            current['version'] = v
        elif k == 'repository':
            current['repository'] = v
        elif k == 'download size':
            current['downloadBytes'] = _parse_size(v)
        elif k == 'description':
            current['description'] = v[:2048]
    if current.get('name'):
        results[current['name']] = current
    return results


def _query_pacman_info(runner: Any, names: list[str]) -> dict[str, dict[str, Any]]:
    """Query `pacman -Si` gracefully so one missing package never discards all others."""
    unique = sorted(set(names))
    if not unique:
        return {}
    try:
        return _parse_pacman_info(runner('pacman', '-Si', *unique, timeout=60))
    except CommandFailure as error:
        partial = _parse_pacman_info(error.output) if error.output else {}
        if partial:
            return partial
    except (Failure, OSError):
        pass

    results: dict[str, dict[str, Any]] = {}
    for pkg in unique:
        try:
            results.update(_parse_pacman_info(runner('pacman', '-Si', pkg, timeout=60)))
        except (CommandFailure, Failure, OSError):
            continue
    return results


def _parse_size(text: str) -> int:
    match = re.fullmatch(r'([0-9]+(?:\.[0-9]+)?)\s*([KMGTP]?i?B)', text.strip())
    if not match:
        return 0
    num = float(match.group(1))
    unit = match.group(2).upper()
    multipliers = {
        'B': 1, 'KB': 1000, 'KIB': 1024, 'MB': 1000**2, 'MIB': 1024**2,
        'GB': 1000**3, 'GIB': 1024**3, 'TB': 1000**4, 'TIB': 1024**4,
    }
    return int(num * multipliers.get(unit, 1))


def catalogue(
    *,
    root: str | Path = '/',
    selected_path: str | Path = DEFAULT_SELECTED_PATH,
    source: str | Path | None = None,
    vendor_dirs: tuple[Path, ...] | list[Path] = DEFAULT_VENDOR_DIRS,
    run: Any = None,
    available_versions: dict[str, str] | None = None,
) -> dict[str, Any]:
    """Merge the shipped Cybex OS catalogue with Arch state, Flathub and vendor recipes."""
    src = resolve_software_source(source)
    data, apps = nix_software.shipped_catalogue(src)
    roles = nix_software.shipped_roles(data)
    mapping = load_arch_mapping(src)
    vendor_recipes = load_vendor_recipes(vendor_dirs)
    installed, identity = _read_local_db_and_digest(root, compute_digest=True)
    inv = build_software_inventory(root, selected_path=selected_path, _installed=installed)
    installed_rows = inv['packages']

    by_name: dict[str, dict[str, Any]] = {}
    by_desktop: dict[str, dict[str, Any]] = {}
    for row in installed_rows:
        owned = nix_software.owner(row)
        enriched = row | {'owner': owned}
        by_name[row['name']] = enriched
        for app_entry in row.get('apps') or []:
            by_desktop.setdefault(app_entry['id'], enriched)

    repo_versions = dict(available_versions) if available_versions is not None else {}
    if available_versions is None and run is not None:
        arch_names = sorted({
            pkg for app in apps
            for kind, pkg, _ in (resolve_software_item(app['attribute'], mapping, vendor_recipes),)
            if kind == 'pacman' and pkg is not None
        })
        if arch_names:
            info = _query_pacman_info(run, arch_names)
            repo_versions = {k: v.get('version', '') for k, v in info.items()}

    selected_set = set(inv['selected'])
    desired_set = set(inv['desired'])
    merged_apps: list[dict[str, Any]] = []
    for app in apps:
        kind, resolved_pkg, vendor = resolve_software_item(
            app['attribute'], mapping, vendor_recipes,
        )
        if vendor is None:
            vendor = vendor_recipes.get(app['id'])
            if vendor is not None and kind == 'unavailable':
                kind = 'vendor'
                resolved_pkg = vendor_package_name(vendor)
        arch_pkg = resolved_pkg if kind == 'pacman' else None
        vendor_pkg = resolved_pkg if kind == 'vendor' else None

        matches: list[dict[str, Any]] = []
        if arch_pkg and arch_pkg in by_name:
            matches.append(by_name[arch_pkg])
        if vendor_pkg and vendor_pkg in by_name:
            matches.append(by_name[vendor_pkg])
        for desktop_id in app.get('desktopIds') or []:
            if isinstance(desktop_id, str) and desktop_id in by_desktop:
                matches.append(by_desktop[desktop_id])
        match = (
            min(matches, key=lambda r: nix_software.OWNERS.index(r['owner']))
            if matches else None
        )
        delivery = 'native' if kind == 'pacman' else ('vendor' if kind == 'vendor' else 'flathub')
        flathub_id = app.get('appstream') if delivery == 'flathub' else None
        unavailable_reason = ''
        if (delivery == 'native' and repo_versions
                and arch_pkg not in repo_versions and match is None):
            unavailable_reason = 'missing'
        elif delivery == 'flathub' and not flathub_id:
            unavailable_reason = 'unsupported'

        sel_keys = {k for k in (arch_pkg, vendor_pkg, vendor['id'] if vendor else None) if k}
        merged_apps.append(app | {
            'archPackage': arch_pkg,
            'delivery': delivery,
            'flathub': flathub_id,
            'vendorRecipe': vendor['id'] if vendor else None,
            'installed': match is not None,
            'owner': match['owner'] if match else '',
            'installedVersion': match.get('version', '') if match else '',
            'version': (
                repo_versions.get(arch_pkg, '') if arch_pkg
                else (vendor.get('version', '') if vendor else '')
            ),
            'unavailable': unavailable_reason,
            'selected': bool(sel_keys & selected_set),
            'desired': bool(sel_keys & desired_set),
        })

    allow_unfree = (Path(root) / 'etc/cybexos/proprietary-enabled').is_file()
    choices = []
    for role in roles:
        role_opts = []
        for option in role['options']:
            attr = option.get('attribute')
            if attr:
                opt_kind, opt_pkg, opt_vendor = resolve_software_item(
                    attr, mapping, vendor_recipes,
                )
            else:
                opt_kind, opt_pkg, opt_vendor = 'unavailable', None, None
            arch_pkg = opt_pkg if opt_kind == 'pacman' else None
            if attr == 'chromium':
                option = option | {'desktop': 'chromium.desktop'}
            role_opts.append(option | {
                'archPackage': arch_pkg,
                'vendorRecipe': opt_vendor['id'] if opt_vendor else None,
                'unavailable': (
                    'unfree' if option.get('free') is False and not allow_unfree
                    else 'missing' if arch_pkg and repo_versions and arch_pkg not in repo_versions else ''
                ),
                'version': (
                    repo_versions.get(arch_pkg, '') if arch_pkg
                    else (opt_vendor.get('version', '') if opt_vendor else '')
                ),
            })
        choices.append({'id': role['id'], 'options': role_opts})

    return {
        'schema': 1,
        'identity': identity,
        'nixpkgs': '',
        'icons': str(src / 'icons'),
        'allowUnfree': allow_unfree,
        'categories': data['categories'],
        'profiles': data['profiles'],
        'featured': [name for name in data['featured'] if isinstance(name, str)],
        'apps': merged_apps,
        'packages': [row | {'owner': nix_software.owner(row)} for row in installed_rows],
        'roles': choices,
        'selected': inv['selected'],
        'desired': inv['desired'],
        'configurationChanged': inv['configurationChanged'],
    }


def search(
    query: str = '',
    *,
    root: str | Path = '/',
    selected_path: str | Path = DEFAULT_SELECTED_PATH,
    vendor_dirs: tuple[Path, ...] | list[Path] = DEFAULT_VENDOR_DIRS,
    run: Any = None,
) -> dict[str, Any]:
    """Search native Arch repositories (`pacman -Ss`) merged with local inventory."""
    if not isinstance(query, str) or len(query) > 200:
        raise Failure('Search is limited to 200 characters.')
    installed, identity = _read_local_db_and_digest(root, compute_digest=True)
    inv = build_software_inventory(root, selected_path=selected_path, _installed=installed)
    trimmed = query.strip()
    if not trimmed:
        return inv | {'identity': identity, 'total': 0, 'results': []}

    runner = run or Runner()
    try:
        output = runner('pacman', '-Ss', '--', trimmed, timeout=60)
    except CommandFailure as error:
        if error.returncode == 1:
            output = ''
        else:
            raise Failure('Software could not search Arch repositories.') from error

    rows = _parse_pacman_search(output)
    folded = trimmed.casefold()
    # The native password manager comes directly from its maker, so pacman -Ss
    # cannot find it. Offer the same recipe on machines that need it installed.
    if folded in '1password' and (Path(root) / 'etc/cybexos/proprietary-enabled').is_file():
        recipe = load_vendor_recipes(vendor_dirs).get('1password')
        if recipe:
            installed = any(p['name'] == '1password' and p['apps'] for p in inv['packages'])
            rows.append({'attribute': '1password', 'name': '1Password', 'repo': 'vendor',
                         'version': recipe['version'], 'description': recipe['package']['description'],
                         'installed': installed})
    rows.sort(key=lambda p: (
        p['attribute'].casefold() != folded,
        not p['name'].casefold().startswith(folded),
        p['attribute'],
    ))
    return inv | {
        'identity': identity,
        'total': len(rows),
        'results': rows[:nix_software.SEARCH_RESULTS],
    }


def check(
    attributes: list[str],
    *,
    source: str | Path | None = None,
    vendor_dirs: tuple[Path, ...] | list[Path] = DEFAULT_VENDOR_DIRS,
    run: Any = None,
) -> dict[str, Any]:
    """Check Arch availability and download size for requested native packages."""
    if (not isinstance(attributes, (list, tuple))
            or not 0 < len(attributes) <= nix_software.CHECK_LIMIT
            or any(not isinstance(a, str) or len(a) > 200 for a in attributes)
            or len(set(attributes)) != len(attributes)):
        raise Failure(f'Check between 1 and {nix_software.CHECK_LIMIT} distinct package names.')

    src = resolve_software_source(source)
    mapping = load_arch_mapping(src)
    vendor_recipes = load_vendor_recipes(vendor_dirs)
    runner = run or Runner()

    resolved: dict[str, tuple[str, str | None, dict[str, Any] | None]] = {}
    query_names: list[str] = []
    for attr in attributes:
        item = resolve_software_item(attr, mapping, vendor_recipes)
        resolved[attr] = item
        if item[0] == 'pacman' and item[1] is not None:
            query_names.append(item[1])

    info_map = _query_pacman_info(runner, query_names) if query_names else {}

    packages_out: dict[str, dict[str, Any]] = {}
    total_download = 0
    for attr in attributes:
        kind, arch_name, vendor = resolved[attr]
        if kind == 'vendor' and vendor is not None:
            packages_out[attr] = {
                'state': 'prebuilt',
                'reason': '',
                'compiles': [],
                'vendor': True,
                'vendorRecipe': vendor['id'],
                'archPackage': arch_name,
                'version': str(vendor.get('version', '')),
            }
            continue
        if kind == 'unavailable' or arch_name is None:
            packages_out[attr] = {
                'state': 'unavailable',
                'reason': 'flathub',
                'compiles': [],
                'vendor': False,
                'version': '',
            }
            continue
        meta = info_map.get(arch_name)
        if not meta:
            packages_out[attr] = {
                'state': 'unavailable',
                'reason': 'missing',
                'compiles': [],
                'vendor': False,
                'archPackage': arch_name,
                'version': '',
            }
            continue
        total_download += int(meta.get('downloadBytes', 0))
        packages_out[attr] = {
            'state': 'prebuilt',
            'reason': '',
            'compiles': [],
            'vendor': False,
            'archPackage': arch_name,
            'version': meta.get('version', ''),
        }

    return {
        'prebuilt': all(row['state'] == 'prebuilt' for row in packages_out.values()),
        'downloadBytes': total_download,
        'compiles': [],
        'packages': packages_out,
    }


def _validate_raw_attributes(values: Any) -> list[str]:
    if (not isinstance(values, list) or len(values) > 512
            or any(
                not isinstance(p, str) or not ATTR_NAME_RE.fullmatch(p)
                or p.startswith('-') or '..' in p
                for p in values
            )
            or len(set(values)) != len(values)):
        raise Failure('Choose up to 512 distinct package names.')
    return list(values)


def plan_software_change(
    payload: dict[str, Any],
    *,
    root: str | Path = '/',
    selected_path: str | Path = DEFAULT_SELECTED_PATH,
    source: str | Path | None = None,
    vendor_dirs: tuple[Path, ...] | list[Path] = DEFAULT_VENDOR_DIRS,
) -> dict[str, Any]:
    """Validate a `software_stage` payload, normalize attributes, and separate vendor apps."""
    if not isinstance(payload, dict) or set(payload) != {'packages', 'previous'}:
        raise Failure('Invalid software request.')
    mapping = load_arch_mapping(source)
    vendor_recipes = load_vendor_recipes(vendor_dirs)

    def _normalize(raw_items: list[str], *, strict: bool) -> tuple[list[str], dict[str, str]]:
        canonical: set[str] = set()
        vendor_by_pkg: dict[str, str] = {}
        for item in raw_items:
            kind, pkg_name, vendor = resolve_software_item(item, mapping, vendor_recipes)
            if kind == 'unavailable' or pkg_name is None:
                if strict:
                    raise Failure(
                        f'"{item}" is not available as a native Arch or vendor package.'
                    )
                if PKG_NAME_RE.fullmatch(item):
                    canonical.add(item)
                continue
            canonical.add(pkg_name)
            if kind == 'vendor' and vendor is not None:
                vendor_by_pkg[pkg_name] = vendor['id']
        return sorted(canonical), vendor_by_pkg

    current_selected_raw = read_selected(selected_path)
    current_selected, _ = _normalize(current_selected_raw, strict=False)
    previous, _ = _normalize(_validate_raw_attributes(payload['previous']), strict=False)
    if previous != current_selected:
        raise Failure('Package choices changed. Refresh Software before previewing again.')

    wanted, wanted_vendors = _normalize(_validate_raw_attributes(payload['packages']), strict=True)
    current_set = set(current_selected)
    wanted_set = set(wanted)

    to_add_all = sorted(wanted_set - current_set)
    add_vendor = sorted(wanted_vendors[pkg] for pkg in to_add_all if pkg in wanted_vendors)
    add_pacman = sorted(pkg for pkg in to_add_all if pkg not in wanted_vendors)
    to_remove = sorted(current_set - wanted_set)

    # Protect Cybex OS system packages from accidental removal.
    installed = read_local_db(root)
    cybex_owned = _cybexos_owned_closure(installed)
    protected = [pkg for pkg in to_remove if pkg in cybex_owned]
    if protected:
        raise Failure(
            f'Cannot remove system-managed package(s): {", ".join(protected)}.'
        )

    return {
        'packages': wanted,
        'previous': current_selected,
        'add': add_pacman,
        'addVendor': add_vendor,
        'remove': to_remove,
    }


def flathub_delegate() -> Any:
    """Expose the shared Flathub module for proprietary/Flatpak apps."""
    return flathub
