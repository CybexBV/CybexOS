"""Arch Linux pacman inventory, curated catalogue merge, vendor recipes and software staging."""
from __future__ import annotations

from collections import deque
import hashlib
from pathlib import Path
import re
from typing import Any

from ... import flathub, paths, software as nix_software
from ...common import CommandFailure, Failure, Runner, atomic, parse, read

PACMAN_LOCAL_REL = Path('usr/lib/sysimage/pacman/local')
DEFAULT_SELECTED_PATH = Path('/var/lib/cybexos/software-selected.json')
DEFAULT_VENDOR_DIRS = (
    Path('/usr/share/cybexos/vendor'),
    Path('arch/vendor'),
    Path(__file__).resolve().parents[4] / 'arch/vendor',
)

PKG_NAME_RE = re.compile(r'^[a-z0-9@._+-]{1,128}$')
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
DEFAULT_NIX_TO_ARCH: dict[str, str] = {
    'zed-editor': 'zed',
    'dbeaver-bin': 'dbeaver',
    'fontforge-gtk': 'fontforge',
    'google-chrome': None,  # proprietary vendor/Flathub
    'vscode': None,
    'slack': None,
    'zoom': None,
    'spotify': None,
    '1password-gui': None,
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
    'super-productivity': None,
    'joplin-desktop': None,
    'logseq': None,
    'heroic': None,
    'prismlauncher': None,
    'podman-desktop': None,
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

# Component package mapping for `/etc/cybexos/components.json`.
COMPONENT_PACMAN_PACKAGES: dict[str, tuple[str, ...]] = {
    'cybexos': ('cybexos-system', 'cybexos-desktop'),
    'kernel': ('linux',),
    'graphics': ('mesa',),
    'nvidia': ('nvidia-open-dkms', 'nvidia-dkms', 'nvidia-open', 'nvidia'),
    'firmware': ('linux-firmware',),
    'hyprland': ('hyprland',),
}


def parse_pacman_desc(text: str) -> dict[str, list[str]]:
    """Parse a pacman local DB `desc` file into section -> list of non-empty lines."""
    sections: dict[str, list[str]] = {}
    current: str | None = None
    for raw in text.splitlines():
        line = raw.strip()
        if not line:
            current = None
            continue
        if line.startswith('%') and line.endswith('%') and len(line) > 2:
            current = line[1:-1]
            sections.setdefault(current, [])
        elif current is not None:
            sections[current].append(line)
    return sections


def _strip_dep_name(dep: str) -> str:
    return re.split(r'[<>=:]', dep, maxsplit=1)[0].strip()


def _parse_desktop_file(path: Path) -> dict[str, str] | None:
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


def read_local_db(root: str | Path = '/') -> dict[str, dict[str, Any]]:
    """Read all installed packages directly from `<root>/usr/lib/sysimage/pacman/local`."""
    root_path = Path(root)
    local_dir = root_path / PACMAN_LOCAL_REL
    packages: dict[str, dict[str, Any]] = {}
    if not local_dir.is_dir():
        return packages

    for entry in sorted(local_dir.iterdir()):
        desc_path = entry / 'desc'
        if not entry.is_dir() or not desc_path.is_file():
            continue
        sections = parse_pacman_desc(desc_path.read_text(encoding='utf-8', errors='replace'))
        names = sections.get('NAME') or []
        versions = sections.get('VERSION') or []
        if not names or not versions:
            continue
        name = names[0]
        version = versions[0]
        desc = ' '.join(sections.get('DESC') or [])[:2048]
        depends = [
            _strip_dep_name(d) for d in sections.get('DEPENDS') or [] if _strip_dep_name(d)
        ]
        provides = [
            _strip_dep_name(p) for p in sections.get('PROVIDES') or [] if _strip_dep_name(p)
        ]
        raw_reason = sections.get('REASON')
        reason = int(raw_reason[0]) if raw_reason and raw_reason[0].isdigit() else 0
        raw_size = sections.get('SIZE')
        size = int(raw_size[0]) if raw_size and raw_size[0].isdigit() else 0

        apps: list[dict[str, str]] = []
        files_path = entry / 'files'
        if files_path.is_file():
            files_sec = parse_pacman_desc(files_path.read_text(encoding='utf-8', errors='replace'))
            for rel_file in files_sec.get('FILES') or []:
                if rel_file.startswith('usr/share/applications/') and rel_file.endswith('.desktop'):
                    parsed = _parse_desktop_file(root_path / rel_file)
                    if parsed is not None:
                        apps.append(parsed)

        packages[name] = {
            'name': name,
            'version': version,
            'description': desc,
            'depends': depends,
            'provides': provides,
            'explicit': reason == 0,
            'size': size,
            'apps': apps,
        }
    return packages


def pacman_local_digest(root: str | Path = '/') -> str:
    """Deterministic SHA-256 digest of the installed pacman local DB for drift detection."""
    local_dir = Path(root) / PACMAN_LOCAL_REL
    digest = hashlib.sha256()
    if not local_dir.is_dir():
        return digest.hexdigest()
    for entry in sorted(local_dir.iterdir(), key=lambda p: p.name):
        desc = entry / 'desc'
        if entry.is_dir() and desc.is_file():
            digest.update(entry.name.encode('utf-8'))
            digest.update(b'\0')
            digest.update(desc.read_bytes())
            digest.update(b'\0')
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
) -> dict[str, Any]:
    """Build `/etc/cybexos/software.json`-compatible inventory from the Arch pacman DB."""
    installed = read_local_db(root)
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
    installed = read_local_db(root)
    components: dict[str, str] = {}
    for comp, pkg_names in COMPONENT_PACMAN_PACKAGES.items():
        for pkg_name in pkg_names:
            if pkg_name in installed:
                components[comp] = installed[pkg_name]['version']
                break
    if cybexos_version:
        components['cybexos'] = cybexos_version
    elif 'cybexos' not in components:
        rel = read(Path(root) / 'etc/cybexos/release.json', {})
        if isinstance(rel, dict) and isinstance(rel.get('version'), str) and rel['version']:
            components['cybexos'] = rel['version']
    if snapshot_label:
        components['arch'] = snapshot_label
    return {'schema': 1, 'components': components}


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
                recipes.setdefault(app_id, data)
                aliases = data.get('aliases')
                if isinstance(aliases, list):
                    for alias in aliases:
                        if isinstance(alias, str) and alias:
                            recipes.setdefault(alias, data)
    return recipes


def load_arch_mapping(source: Path) -> dict[str, str | None]:
    """Load optional `arch-packages.json` mapping Nix attribute -> Arch package name (or null)."""
    mapping = dict(DEFAULT_NIX_TO_ARCH)
    override_path = source / 'arch-packages.json'
    if override_path.is_file():
        data = read(override_path, {})
        if isinstance(data, dict):
            for key, val in data.items():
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
        if not line.strip():
            if current.get('name'):
                results[current['name']] = current
            current = {}
            continue
        if ':' not in line or line.startswith(' '):
            continue
        key, val = line.split(':', 1)
        k = key.strip().lower()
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
    src = Path(source) if source is not None else paths.share_dir('arch') / 'software'
    data, apps = nix_software.shipped_catalogue(src)
    roles = nix_software.shipped_roles(data)
    mapping = load_arch_mapping(src)
    vendor_recipes = load_vendor_recipes(vendor_dirs)
    inv = build_software_inventory(root, selected_path=selected_path)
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
            if (pkg := translate_attribute(app['attribute'], mapping)) is not None
        })
        if arch_names:
            try:
                info = _parse_pacman_info(run('pacman', '-Si', *arch_names, timeout=60))
                repo_versions = {k: v.get('version', '') for k, v in info.items()}
            except (Failure, CommandFailure, OSError):
                repo_versions = {}

    selected_set = set(inv['selected'])
    desired_set = set(inv['desired'])
    merged_apps: list[dict[str, Any]] = []
    for app in apps:
        arch_pkg = translate_attribute(app['attribute'], mapping)
        vendor = vendor_recipes.get(app['id']) or vendor_recipes.get(app['attribute'])
        matches: list[dict[str, Any]] = []
        if arch_pkg and arch_pkg in by_name:
            matches.append(by_name[arch_pkg])
        for desktop_id in app.get('desktopIds') or []:
            if isinstance(desktop_id, str) and desktop_id in by_desktop:
                matches.append(by_desktop[desktop_id])
        match = (
            min(matches, key=lambda r: nix_software.OWNERS.index(r['owner']))
            if matches else None
        )
        delivery = 'native' if arch_pkg else ('vendor' if vendor else 'flathub')
        flathub_id = app.get('appstream') if delivery == 'flathub' else None
        unavailable_reason = ''
        if (delivery == 'native' and repo_versions
                and arch_pkg not in repo_versions and match is None):
            unavailable_reason = 'missing'
        elif delivery == 'flathub' and not flathub_id:
            unavailable_reason = 'unsupported'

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
            'selected': bool(arch_pkg and arch_pkg in selected_set),
            'desired': bool(arch_pkg and arch_pkg in desired_set),
        })

    choices = []
    for role in roles:
        role_opts = []
        for option in role['options']:
            attr = option.get('attribute')
            arch_pkg = translate_attribute(attr, mapping) if attr else None
            role_opts.append(option | {
                'archPackage': arch_pkg,
                'unavailable': (
                    'missing'
                    if (arch_pkg and repo_versions and arch_pkg not in repo_versions) else ''
                ),
                'version': repo_versions.get(arch_pkg, '') if arch_pkg else '',
            })
        choices.append({'id': role['id'], 'options': role_opts})

    identity = pacman_local_digest(root)
    return {
        'schema': 1,
        'identity': identity,
        'nixpkgs': '',
        'icons': str(src / 'icons'),
        'allowUnfree': True,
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
    run: Any = None,
) -> dict[str, Any]:
    """Search native Arch repositories (`pacman -Ss`) merged with local inventory."""
    if not isinstance(query, str) or len(query) > 200:
        raise Failure('Search is limited to 200 characters.')
    inv = build_software_inventory(root, selected_path=selected_path)
    identity = pacman_local_digest(root)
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

    src = Path(source) if source is not None else paths.share_dir('arch') / 'software'
    mapping = load_arch_mapping(src)
    vendor_recipes = load_vendor_recipes(vendor_dirs)
    runner = run or Runner()

    translated: dict[str, str | None] = {}
    query_names: list[str] = []
    for attr in attributes:
        if PKG_NAME_RE.fullmatch(attr) and attr not in mapping:
            arch_name: str | None = attr
        else:
            arch_name = translate_attribute(attr, mapping)
        translated[attr] = arch_name
        if arch_name is not None:
            query_names.append(arch_name)

    info_map: dict[str, dict[str, Any]] = {}
    if query_names:
        for pkg in query_names:
            try:
                parsed = _parse_pacman_info(runner('pacman', '-Si', pkg, timeout=60))
                info_map.update(parsed)
            except (CommandFailure, Failure, OSError):
                continue

    packages_out: dict[str, dict[str, Any]] = {}
    total_download = 0
    for attr in attributes:
        arch_name = translated[attr]
        if arch_name is None:
            vendor = vendor_recipes.get(attr)
            if vendor:
                packages_out[attr] = {
                    'state': 'prebuilt',
                    'reason': '',
                    'compiles': [],
                    'vendor': True,
                    'version': str(vendor.get('version', '')),
                }
            else:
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
            vendor = vendor_recipes.get(attr)
            if vendor:
                packages_out[attr] = {
                    'state': 'prebuilt',
                    'reason': '',
                    'compiles': [],
                    'vendor': True,
                    'version': str(vendor.get('version', '')),
                }
                continue
            packages_out[attr] = {
                'state': 'unavailable',
                'reason': 'missing',
                'compiles': [],
                'vendor': False,
                'version': '',
            }
            continue
        total_download += int(meta.get('downloadBytes', 0))
        packages_out[attr] = {
            'state': 'prebuilt',
            'reason': '',
            'compiles': [],
            'vendor': False,
            'version': meta.get('version', ''),
        }

    return {
        'prebuilt': all(row['state'] == 'prebuilt' for row in packages_out.values()),
        'downloadBytes': total_download,
        'compiles': [],
        'packages': packages_out,
    }


def plan_software_change(
    payload: dict[str, Any],
    *,
    root: str | Path = '/',
    selected_path: str | Path = DEFAULT_SELECTED_PATH,
) -> dict[str, Any]:
    """Validate a `software_stage` payload and compute transactional add/remove sets."""
    if not isinstance(payload, dict) or set(payload) != {'packages', 'previous'}:
        raise Failure('Invalid software request.')
    current_selected = read_selected(selected_path)
    previous = validate_package_names(payload['previous'])
    if previous != current_selected:
        raise Failure('Package choices changed. Refresh Software before previewing again.')
    wanted = validate_package_names(payload['packages'])
    current_set = set(current_selected)
    wanted_set = set(wanted)

    to_add = sorted(wanted_set - current_set)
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
        'add': to_add,
        'remove': to_remove,
    }


def flathub_delegate() -> Any:
    """Expose the shared Flathub module for proprietary/Flatpak apps."""
    return flathub
