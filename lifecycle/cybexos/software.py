"""Native package choices in the machine's single, locked package universe.

Software installs prebuilt packages only. `catalogue` merges the app
catalogue shipped with Cybex OS with this machine's state; `check` asks Nix,
without building anything, whether chosen packages would compile here.
"""
from array import array
from bisect import bisect_left, bisect_right
import hashlib
import json
import mmap
import os
from pathlib import Path
import re
import sys

from .common import CommandFailure, Failure, Runner, atomic, locked, parse, read


def _config_digest(config):
    # config_tree, not engine: Software's plumbing must not import the updater.
    from .config_tree import config_digest
    return config_digest(config)

ATTRIBUTE = re.compile(r'[A-Za-z0-9_][A-Za-z0-9_+-]*(?:\.[A-Za-z0-9_][A-Za-z0-9_+-]*)*')
OUTPUT_NAME = re.compile(r'[A-Za-z0-9_+-]+')
APP_ID = re.compile(r'[a-z0-9]{2,32}')
DESKTOP_ID = re.compile(r'[A-Za-z0-9_@.+-]{1,200}\.desktop')
STORE_PATH = re.compile(r'/nix/store/[a-z0-9]{32}-[^/]+')
FLATPAK_ID = re.compile(r'[A-Za-z][A-Za-z0-9_-]*(?:\.[A-Za-z0-9_-]+){2,}')
# The default-app roles Software offers apps for (cybexos-apps names them).
ROLES = ('browser', 'terminal', 'editor', 'files', 'mail', 'music', 'video', 'pdf', 'image', 'password')
# Follows the selected system generation, like the shell's own runtime.
SHIPPED = Path('/run/current-system/sw/share/cybexos/software')
EXPRESSION = Path(__file__).with_name('software-catalogue.nix')
CHECK_LIMIT = 64
# Who put a package on this computer. Software's own choices can be removed
# there; Cybex OS's (and the NixOS modules it enables) and personal modules'
# stay with their owners.
OWNERS = ('cybexos', 'personal', 'software')


def packages(value):
    if (not isinstance(value, list) or len(value) > 512
            or any(not isinstance(p, str) or len(p) > 200 or not ATTRIBUTE.fullmatch(p) for p in value)
            or len(set(value)) != len(value)):
        raise Failure('Choose up to 512 distinct package attributes from the catalogue.')
    return sorted(value)


def document(config):
    path = Path(config) / 'local/software.json'
    value = read(path)
    if (path.is_symlink() or not isinstance(value, dict) or set(value) != {'schema', 'packages'}
            or value['schema'] != 1):
        raise Failure('The machine-owned local/software.json declaration is missing or unsupported. Preserve personal modules.')
    return {'schema': 1, 'packages': packages(value['packages'])}


def prepare(config, request):
    if not isinstance(request, dict) or set(request) != {'packages', 'previous'}:
        raise Failure('Invalid software request')
    current = document(config)
    if packages(request['previous']) != current['packages']:
        raise Failure('Package choices changed. Refresh Software before previewing again.')
    wanted = packages(request['packages'])
    atomic(Path(config) / 'local/software.json', {'schema': 1, 'packages': wanted}, 0o644)
    return {'packages': wanted, 'previous': current['packages']}


def inventory(path='/etc/cybexos/software.json', config='/etc/nixos'):
    result = read(path)
    if not isinstance(result, dict) or result.get('schema') != 1:
        raise Failure('The installed software inventory is unavailable.')
    desired = document(config)['packages']
    # Claude Code and Codex at the versions this account really runs.
    from . import tools
    if isinstance(result.get('packages'), list):
        result = result | {'packages': tools.overlay(result['packages'])}
    return result | {'desired': desired, 'configurationChanged': desired != result['selected']}


def owner(package):
    """Who installed an inventory package; read-only owners win.

    Older inventories have no `origins`: anything declared outside Software
    is reported as Cybex OS's, which is equally read-only here.
    """
    origins = package.get('origins')
    if not isinstance(origins, list):
        origins = (['software'] if package.get('attributes') else []) + (['cybexos'] if package.get('managedElsewhere') else [])
    if 'cybexos' in origins or 'nixos' in origins:
        return 'cybexos'
    if 'personal' in origins:
        return 'personal'
    return 'software' if 'software' in origins or package.get('attributes') else 'cybexos'


def desktop_entries(path, limit=24):
    """Visible application entries a package installs: id, name and icon."""
    if not isinstance(path, str) or not STORE_PATH.fullmatch(path):
        return []
    try:
        files = sorted(Path(path, 'share', 'applications').glob('*.desktop'))[:64]
    except OSError:
        return []
    entries = []
    for file in files:
        if not DESKTOP_ID.fullmatch(file.name):
            continue
        try:
            text = file.read_text(errors='replace')[:65536]
        except OSError:
            continue
        section, values = None, {}
        for line in text.splitlines():
            line = line.strip()
            if line.startswith('['):
                section = line
            elif section == '[Desktop Entry]' and '=' in line and not line.startswith('#'):
                key, value = line.split('=', 1)
                values.setdefault(key.strip(), value.strip())
        if (values.get('Type') == 'Application' and values.get('Name')
                and values.get('NoDisplay', '').lower() != 'true' and values.get('Hidden', '').lower() != 'true'):
            entries.append({'id': file.name, 'name': values['Name'][:128], 'icon': values.get('Icon', '')[:512]})
        if len(entries) >= limit:
            break
    return entries


# Desktop entries a store path installs, remembered per path: a /nix/store
# path never changes, so opening Software reads one small file instead of
# every installed package's applications folder.
ENTRIES_FILE = 'desktop-entries.json'


def remembered_entries(cache):
    try:
        value = read(Path(cache) / ENTRIES_FILE, {})
    except Failure:
        return {}
    if not isinstance(value, dict) or value.get('schema') != 1 or not isinstance(value.get('paths'), dict):
        return {}
    valid = lambda entry: (isinstance(entry, dict) and set(entry) == {'id', 'name', 'icon'}  # noqa: E731
                           and isinstance(entry['id'], str) and DESKTOP_ID.fullmatch(entry['id'])
                           and isinstance(entry['name'], str) and 0 < len(entry['name']) <= 128
                           and isinstance(entry['icon'], str) and len(entry['icon']) <= 512)
    return {path: entries for path, entries in value['paths'].items()
            if STORE_PATH.fullmatch(path) and isinstance(entries, list) and len(entries) <= 24
            and all(valid(entry) for entry in entries)}


def package_entries(path, memo, seen):
    """desktop_entries(path), remembered for store paths that exist."""
    if isinstance(path, str) and STORE_PATH.fullmatch(path):
        if path in memo:
            seen[path] = memo[path]
            return [{'id': entry['id'], 'name': entry['name'], 'icon': entry['icon']} for entry in memo[path]]
        entries = desktop_entries(path)
        if os.path.isdir(path):
            seen[path] = [dict(entry) for entry in entries]
        return entries
    return desktop_entries(path)


def cache_directory(cache=None):
    path = Path(cache or (Path(os.environ.get('XDG_CACHE_HOME', str(Path.home() / '.cache'))) / 'cybexos/software'))
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    return path


def evaluate(run, config, attributes, *, derivations=False):
    """Offline metadata for validated attributes in the machine's own packages."""
    if any(not ATTRIBUTE.fullmatch(attribute) for attribute in attributes):
        raise Failure('Invalid package attribute')
    expression = ('import (builtins.toPath ' + json.dumps(str(EXPRESSION)) + ') { machine = '
                  + json.dumps('path:' + str(config)) + '; attributes = [ '
                  + ' '.join(json.dumps(attribute) for attribute in attributes) + ' ]; derivations = '
                  + ('true' if derivations else 'false') + '; }')
    try:
        data = parse(run('nix', 'eval', '--json', '--offline', '--no-update-lock-file',
                         '--impure', '--expr', expression, timeout=600, sensitive=True))
    except CommandFailure:
        raise Failure("Software couldn't read this computer's package set. Check your configuration and refresh.") from None
    if (not isinstance(data, dict) or not isinstance(data.get('packages'), list)
            or not isinstance(data.get('allowUnfree'), bool)):
        raise Failure('Nix returned invalid package metadata.')
    rows = {}
    for meta in data['packages']:
        if not isinstance(meta, dict) or meta.get('attribute') not in attributes:
            continue
        drv = meta.get('drvPath')
        raw_outputs = meta.get('outputs')
        if raw_outputs is None:
            outputs = ['out']
        elif (isinstance(raw_outputs, list) and raw_outputs
              and all(isinstance(out, str) and OUTPUT_NAME.fullmatch(out) for out in raw_outputs)):
            outputs = list(dict.fromkeys(raw_outputs))
        else:
            outputs = None
        rows[meta['attribute']] = {
            'exists': meta.get('exists') is True,
            'pname': str(meta.get('pname', ''))[:200],
            'version': str(meta.get('version', ''))[:128],
            'unfree': meta.get('unfree') is True,
            'available': meta.get('exists') is True and meta.get('available') is not False,
            'broken': meta.get('broken') is True,
            'own': meta.get('own') is True,
            'drvPath': drv if isinstance(drv, str) and STORE_PATH.fullmatch(drv) and drv.endswith('.drv') else None,
            'outputs': outputs,
        }
    return {'allowUnfree': data['allowUnfree'], 'packages': rows}


def unavailable(meta, allow_unfree):
    """Why a package cannot be installed here, or '' when it can."""
    if not meta or not meta['exists']:
        return 'missing'
    if meta['available']:
        return ''
    if meta['unfree'] and not allow_unfree:
        return 'unfree'
    return 'broken' if meta['broken'] else 'unsupported'


def shipped_catalogue(source):
    data = read(Path(source) / 'catalogue.json')
    if (not isinstance(data, dict) or data.get('schema') != 1
            or not all(isinstance(data.get(key), list) for key in ('categories', 'profiles', 'featured', 'apps'))):
        raise Failure("The app catalogue that ships with Cybex OS is missing or unsupported.")
    apps = [app for app in data['apps'] if isinstance(app, dict) and isinstance(app.get('id'), str)
            and APP_ID.fullmatch(app['id']) and isinstance(app.get('attribute'), str)
            and len(app['attribute']) <= 200 and ATTRIBUTE.fullmatch(app['attribute'])]
    return data, apps


def shipped_roles(data):
    """Each role's options, keeping only well-formed ones: an option's desktop
    entry and attribute reach cybexos-apps and Nix, its Flathub ID flatpak."""
    def valid(option):
        attribute, flathub, nightly = option.get('attribute'), option.get('flathub'), option.get('nightly')
        return (isinstance(option, dict) and isinstance(option.get('id'), str) and APP_ID.fullmatch(option['id'])
                and isinstance(option.get('desktop'), str) and DESKTOP_ID.fullmatch(option['desktop'])
                and (attribute is None or (isinstance(attribute, str) and len(attribute) <= 200 and ATTRIBUTE.fullmatch(attribute)))
                and (nightly is None or (attribute is not None and isinstance(nightly, str) and len(nightly) <= 200
                                         and ATTRIBUTE.fullmatch(nightly)))
                and (flathub is None or (isinstance(flathub, str) and len(flathub) <= 255 and FLATPAK_ID.fullmatch(flathub)
                                         and option.get('flathubDesktop') == flathub + '.desktop'))
                and (attribute is not None or flathub is not None or option.get('included') is True or option.get('web') is True))
    roles = data.get('roles') if isinstance(data.get('roles'), list) else []
    return [{'id': role['id'], 'options': [option for option in role['options'] if valid(option)]}
            for role in roles if isinstance(role, dict) and role.get('id') in ROLES and isinstance(role.get('options'), list)]


def catalogue(*, config='/etc/nixos', installed='/etc/cybexos/software.json', source=SHIPPED, cache=None, run=None):
    """The shipped app catalogue with this machine's state.

    Each app says whether it is installed and by whom, its version in the
    machine's own locked Nixpkgs, and whether it is unavailable here (for
    instance unfree while proprietary apps are disabled). Inventory packages
    carry their visible desktop entries, so the shell can tell apps apart.
    Metadata is evaluated offline once per configuration identity.
    """
    config = Path(config).resolve()
    data, apps = shipped_catalogue(source)
    roles = shipped_roles(data)
    attributes = sorted({app['attribute'] for app in apps} | {option['attribute'] for role in roles
                                                              for option in role['options'] if option.get('attribute')})
    before = _config_digest(config)
    identity = hashlib.sha256((before + '\0' + '\0'.join(attributes)).encode()).hexdigest()
    cache = cache_directory(cache)
    run = run or Runner()
    with locked(cache / 'apps.lock'):
        try:
            index = read(cache / 'apps.json', {})
        except Failure:
            index = {}
        if (not isinstance(index, dict) or index.get('identity') != identity
                or not isinstance(index.get('packages'), dict) or not isinstance(index.get('allowUnfree'), bool)):
            index = evaluate(run, config, attributes) | {'identity': identity}
            if _config_digest(config) != before:
                raise Failure('The machine configuration changed while indexing. Refresh Software.')
            atomic(cache / 'apps.json', index)
    current = inventory(installed, config)
    if _config_digest(config) != before:
        raise Failure('The machine configuration changed. Refresh Software.')
    rows, by_attribute, by_desktop, by_name = [], {}, {}, {}
    memo, seen = remembered_entries(cache), {}
    for package in current.get('packages') or []:
        if not isinstance(package, dict) or not isinstance(package.get('name'), str):
            continue
        row = package | {'owner': owner(package), 'apps': package_entries(package.get('path'), memo, seen)}
        rows.append(row)
        for attribute in row.get('attributes') or []:
            by_attribute.setdefault(attribute, row)
        for entry in row['apps']:
            by_desktop.setdefault(entry['id'], row)
        by_name.setdefault(row['name'], []).append(row)
    if seen != memo:
        # Only the installed packages' paths are kept, so the file stays small.
        try:
            atomic(cache / ENTRIES_FILE, {'schema': 1, 'paths': seen})
        except OSError:
            pass
    selected, desired = set(current['selected']), set(current['desired'])
    allow_unfree = index['allowUnfree']
    merged = []
    for app in apps:
        meta = index['packages'].get(app['attribute'])
        matches = ([by_attribute[app['attribute']]] if app['attribute'] in by_attribute else []) + [
            by_desktop[name] for name in app.get('desktopIds') or [] if isinstance(name, str) and name in by_desktop]
        if not matches and meta and meta['pname']:
            matches = by_name.get(meta['pname'], [])
        match = min(matches, key=lambda row: OWNERS.index(row['owner'])) if matches else None
        merged.append(app | {
            'installed': match is not None,
            'owner': match['owner'] if match else '',
            'installedVersion': match.get('version', '') if match else '',
            'version': meta['version'] if meta else '',
            'unavailable': unavailable(meta, allow_unfree),
            'selected': app['attribute'] in selected,
            'desired': app['attribute'] in desired,
        })
    # Whether an option can be installed here; installed or not is read from
    # its desktop entry, which is what a default needs.
    choices = [{'id': role['id'], 'options': [option | {
        'unavailable': unavailable(index['packages'].get(option['attribute']), allow_unfree) if option.get('attribute') else '',
        'version': (index['packages'].get(option['attribute']) or {}).get('version', '') if option.get('attribute') else ''}
        for option in role['options']]} for role in roles]
    return {'schema': 1, 'identity': before, 'nixpkgs': data.get('nixpkgs', ''),
            'icons': str(Path(source) / 'icons'), 'allowUnfree': allow_unfree,
            'categories': data['categories'], 'profiles': data['profiles'],
            'featured': [name for name in data['featured'] if isinstance(name, str)],
            'apps': merged, 'packages': rows, 'roles': choices,
            'selected': current['selected'], 'desired': current['desired'],
            'configurationChanged': current['configurationChanged']}


def attributes_to_check(value):
    if (not isinstance(value, (list, tuple)) or not 0 < len(value) <= CHECK_LIMIT
            or any(not isinstance(p, str) or len(p) > 200 or not ATTRIBUTE.fullmatch(p) for p in value)
            or len(set(value)) != len(value)):
        raise Failure(f'Check between 1 and {CHECK_LIMIT} distinct package attributes.')
    return list(value)


class Remembered:
    """One `nix derivation show` per check, however many roots ask for it."""
    def __init__(self, run):
        self.run, self.answers = run, {}

    def __call__(self, *args, **kwargs):
        key = (args, tuple(sorted(kwargs.items())))
        if key not in self.answers:
            self.answers[key] = self.run(*args, **kwargs)
        return self.answers[key]


def check(attributes, *, config='/etc/nixos', run=None):
    """Would installing these packages compile anything on this computer?

    A dry run of the machine's own packages (the same universe as search)
    against its store and configured caches; nothing is built. Unfree vendor
    packages are never in the NixOS cache: unpacking their download is
    expected, and so is anything needed only to build them. Cybex OS's own
    optional packages (Brave Origin) unpack their maker's download the same way.
    """
    wanted = attributes_to_check(attributes)
    config = Path(config).resolve()
    run = run or Runner()
    meta = evaluate(run, config, wanted, derivations=True)
    result, roots = {}, {}
    for attribute in wanted:
        info = meta['packages'].get(attribute)
        reason = unavailable(info, meta['allowUnfree']) or ('' if info['drvPath'] else 'unsupported')
        row = {'state': 'unavailable' if reason else 'checking', 'reason': reason, 'compiles': [],
               'vendor': bool(info and (info['unfree'] or info.get('own'))), 'version': info['version'] if info else ''}
        result[attribute] = row
        if not reason:
            roots[attribute] = info['drvPath']
    plan = {'build': [], 'fetch': [], 'downloadBytes': 0}
    if roots:
        machine = 'path:' + str(config) + '#nixosConfigurations.cybexos.'
        own = {attribute for attribute in roots if meta['packages'][attribute].get('own')}
        installables = [machine + ('config.cybexos.software.optionalPackages.' if attribute in own else 'pkgs.') + attribute
                        for attribute in roots]
        drv_installables = []
        used_drv = False
        used_flake = False
        for attribute, root in roots.items():
            pkg_meta = meta['packages'][attribute]
            raw_outputs = pkg_meta['outputs'] if 'outputs' in pkg_meta else ['out']
            if (isinstance(root, str) and STORE_PATH.fullmatch(root) and root.endswith('.drv')
                    and isinstance(raw_outputs, list) and raw_outputs
                    and all(isinstance(out, str) and OUTPUT_NAME.fullmatch(out) for out in raw_outputs)):
                drv_installables.append(f"{root}^{','.join(dict.fromkeys(raw_outputs))}")
                used_drv = True
            else:
                drv_installables.append(
                    machine + ('config.cybexos.software.optionalPackages.' if attribute in own else 'pkgs.') + attribute
                )
                used_flake = True
        try:
            # The lock is never refreshed. Querying `.drv^outputs` from evaluate()
            # avoids re-evaluating the NixOS flake; fall back to flake installables
            # if concurrent GC deleted a `.drv` in between.
            from . import prebuilt
            if used_drv:
                try:
                    dry_options = ('--no-update-lock-file',) if used_flake else ()
                    plan = prebuilt.dry_run(run, *drv_installables, options=dry_options)
                except CommandFailure:
                    plan = prebuilt.dry_run(run, *installables, options=('--no-update-lock-file',))
            else:
                plan = prebuilt.dry_run(run, *installables, options=('--no-update-lock-file',))
            shared = Remembered(run)
            expected = [root for attribute, root in roots.items() if result[attribute]['vendor']]
            # An unfree download builds here; the Nixpkgs packages it needs don't.
            vendor = [root for attribute, root in roots.items()
                      if meta['packages'][attribute]['unfree'] and not meta['packages'][attribute].get('own')]
            for attribute, root in roots.items():
                found = prebuilt.compiles(shared, plan['build'], root=root, expected=expected,
                                          vendor=vendor) if plan['build'] else []
                result[attribute] |= {'state': 'compiles' if found else 'prebuilt', 'compiles': found}
        except CommandFailure:
            raise Failure("Software couldn't check NixOS's package cache. Check your internet connection and try again.") from None
    compiles = sorted({name for row in result.values() for name in row['compiles']})
    return {'prebuilt': all(row['state'] == 'prebuilt' for row in result.values()),
            'downloadBytes': plan['downloadBytes'], 'compiles': compiles, 'packages': result}


# ---- search ------------------------------------------------------------------
#
# catalogue.json (every package of the machine's Nixpkgs, tens of thousands)
# stays the index search() trusts. Beside it, search.index holds the same rows
# prepared for matching: each package's case-folded text, attribute and name,
# and its row as catalogue.json holds it. A search then reads one file and
# decodes only the rows it returns, instead of parsing every package. The
# file names the catalogue.json it was made from (configuration identity and
# file status) and is made again whenever either differs; anything about it
# that doesn't add up sends search() back to catalogue.json.
SEARCH_INDEX = 'search.index'
SEARCH_MAGIC = b'cybexos-software-search 1\n'
SEARCH_RESULTS = 200


def _line(text):
    """One line of UTF-8 for any text. The escape is a prefix code, so
    equality and startswith mean the same on lines as on the text."""
    return text.replace('\\', '\\\\').replace('\n', '\\n').encode('utf-8', 'surrogatepass')


def _file_status(path):
    status = os.stat(path)
    return [status.st_dev, status.st_ino, status.st_size, status.st_mtime_ns]


class SearchIndex:
    """catalogue.json's rows, sorted by attribute, ready to match.

    One line per package in each text block: `texts` is what search() matches
    terms against, case-folded, each run of white space one space (a term
    never holds white space, so it is in a package's text exactly when it is
    in this; UTF-8 keeps substrings). `attributes` and `names` are case-folded
    for search()'s order, each line after a newline. `rows` holds the packages
    as catalogue.json has them. `starts`, `name_starts` and `offsets` locate
    the lines and rows, so a search decodes only the rows it returns.
    """

    BLOCKS = ('texts', 'starts', 'attributes', 'names', 'name_starts', 'offsets', 'rows')

    def __init__(self, data, bounds, count, *, mapped=None):
        self.data, self.bounds, self.count, self._mapped = data, bounds, count, mapped
        self._views = []
        try:
            self.starts, self.name_starts, self.offsets = (
                self.numbers(name) for name in ('starts', 'name_starts', 'offsets')
            )
        except BaseException:
            for view in self._views:
                view.release()
            self._views.clear()
            raise

    def close(self):
        for view in self._views:
            view.release()
        self._views.clear()
        self.starts = self.name_starts = self.offsets = ()
        self.data = None
        if self._mapped is not None:
            self._mapped.close()
            self._mapped = None

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()

    def numbers(self, name):
        start, end = self.bounds[name]
        if (end - start) % 8 != 0:
            raise ValueError('Damaged search index')
        raw = memoryview(self.data)
        try:
            sliced = raw[start:end]
        finally:
            raw.release()
        try:
            casted = sliced.cast('Q')
        except TypeError as error:
            sliced.release()
            raise ValueError('Damaged search index') from error
        except BaseException:
            sliced.release()
            raise
        sliced.release()
        self._views.append(casted)
        return casted

    @staticmethod
    def encode(packages, sort_keys):
        """The index file's blocks and row count, or None for rows search() can't match."""
        if not all(isinstance(p, dict) and isinstance(p.get('attribute'), str) and p['attribute']
                   and isinstance(p.get('name'), str) and isinstance(p.get('description'), str) for p in packages):
            return None
        # The order of search()'s final sort when nothing else differs.
        ordered = sorted(packages, key=lambda p: p['attribute'])
        texts, attributes, names, rows = [], [], [], []
        starts, name_starts, offsets = array('Q', [0]), array('Q', [1]), array('Q', [0])
        for p in ordered:
            text = ' '.join((p['attribute'] + ' ' + p['name'] + ' ' + p['description']).casefold().split())
            texts.append(text.encode('utf-8', 'surrogatepass'))
            starts.append(starts[-1] + len(texts[-1]) + 1)
            attributes.append(_line(p['attribute'].casefold()))
            names.append(_line(p['name'].casefold()))
            name_starts.append(name_starts[-1] + len(names[-1]) + 1)
            rows.append(json.dumps(p, sort_keys=sort_keys).encode())
            offsets.append(offsets[-1] + len(rows[-1]))
        lines = lambda values: b'\n' + b'\n'.join(values) + b'\n' if values else b''  # noqa: E731
        blocks = [b'\n'.join(texts), starts.tobytes(), lines(attributes), lines(names), name_starts.tobytes(),
                  offsets.tobytes(), b''.join(rows)]
        return blocks, len(ordered)

    @classmethod
    def save(cls, cache, packages, identity, *, sort_keys):
        """Write search.index for catalogue.json as it is now; never fails a search."""
        path = Path(cache) / SEARCH_INDEX
        try:
            encoded = cls.encode(packages, sort_keys)
            if encoded is None:
                path.unlink(missing_ok=True)
                return
            blocks, count = encoded
            header = {'identity': identity, 'source': _file_status(Path(cache) / 'catalogue.json'),
                      'count': count, 'byteorder': sys.byteorder, 'sizes': [len(block) for block in blocks]}
            atomic(path, b''.join([SEARCH_MAGIC, json.dumps(header).encode(), b'\n', *blocks]))
        except (OSError, ValueError, TypeError):
            pass

    @classmethod
    def load(cls, cache, identity):
        """The index made from this identity's catalogue.json as it is, or None."""
        mapped = None
        try:
            with open(Path(cache) / SEARCH_INDEX, 'rb') as fh:
                size = os.fstat(fh.fileno()).st_size
                if size < len(SEARCH_MAGIC):
                    return None
                mapped = mmap.mmap(fh.fileno(), 0, access=mmap.ACCESS_READ)
            if mapped[:len(SEARCH_MAGIC)] != SEARCH_MAGIC:
                mapped.close()
                return None
            end = mapped.find(b'\n', len(SEARCH_MAGIC))
            if end == -1:
                mapped.close()
                return None
            header = json.loads(mapped[len(SEARCH_MAGIC):end])
            sizes, count = header.get('sizes'), header.get('count')
            if (header.get('identity') != identity or header.get('byteorder') != sys.byteorder
                    or header.get('source') != _file_status(Path(cache) / 'catalogue.json')
                    or not isinstance(count, int) or count < 0
                    or not isinstance(sizes, list) or len(sizes) != len(cls.BLOCKS)
                    or not all(isinstance(size, int) and size >= 0 for size in sizes)
                    or sum(sizes) != len(mapped) - end - 1):
                mapped.close()
                return None
            bounds, start = {}, end + 1
            for name, bsize in zip(cls.BLOCKS, sizes):
                bounds[name] = (start, start + bsize)
                start += bsize
            index = cls(mapped, bounds, count, mapped=mapped)
            texts, names, rows = sizes[0], sizes[3], sizes[6]
            if (any(len(numbers) != count + 1 for numbers in (index.starts, index.name_starts, index.offsets))
                    or (index.starts[0], index.starts[-1]) != (0, texts + 1 if count else 0)
                    or (index.name_starts[0], index.name_starts[-1]) != (1, names if count else 1)
                    or (index.offsets[0], index.offsets[-1]) != (0, rows)):
                index.close()
                return None
            return index
        except (OSError, ValueError, AttributeError):
            if mapped is not None:
                mapped.close()
            return None

    def lines(self, name):
        """A block's lines (`attributes` or `names`)."""
        start, end = self.bounds[name]
        value = self.data[start + 1:end - 1].split(b'\n') if self.count else []
        if len(value) != self.count:
            raise ValueError('Damaged search index')
        return value

    def matching(self, terms):
        """Indices of the packages whose text holds every term, in order."""
        if not terms:
            return range(self.count)
        data, (start, end), starts = self.data, self.bounds['texts'], self.starts
        first, *others = terms
        matched, line, position = [], 0, data.find(first, start, end)
        while position != -1:
            line = bisect_right(starts, position - start, line) - 1
            matched.append(line)
            # On from the next line: a line matches once, however often it holds the term.
            position = data.find(first, start + max(starts[line + 1], position - start + 1), end)
        for term in others:
            matched = [line for line in matched if term in data[start + starts[line]:start + starts[line + 1] - 1]]
        return matched

    def prefixed(self, wanted):
        """Indices of the packages whose case-folded name starts with `wanted`, in order."""
        data, (start, end), starts = self.data, self.bounds['names'], self.name_starts
        found, line, needle = [], 0, b'\n' + wanted
        position = data.find(needle, start, end)
        while position != -1:
            line = bisect_left(starts, position + 1 - start, line)
            if line >= self.count or starts[line] != position + 1 - start:
                raise ValueError('Damaged search index')
            found.append(line)
            position = data.find(needle, position + 1, end)
        return found

    def search(self, query):
        """search()'s matches for `query`: their number and the first rows,
        in search()'s order (exact attribute, then name prefix, then attribute)."""
        folded = query.casefold()
        # The longest term is the rarest, as a rule: fewest lines to test.
        terms = sorted((term.encode('utf-8', 'surrogatepass') for term in folded.split()), key=len, reverse=True)
        matched = self.matching(terms)
        wanted, data = _line(folded), self.data
        if wanted:
            start, end = self.bounds['attributes']
            exact = []
            if data.find(b'\n' + wanted + b'\n', start, end) != -1:
                attributes = self.lines('attributes')
                exact = [line for line in matched if attributes[line] == wanted]
            # A name starting with the query holds every term: those lines matched.
            named = self.prefixed(wanted)
            first, skip = set(named), set(exact)

            def ordered():
                yield from (line for line in exact if line in first)
                yield from (line for line in exact if line not in first)
                yield from (line for line in named if line not in skip)
                yield from (line for line in matched if line not in skip and line not in first)
        else:
            # Every name starts with "", and no attribute is "".
            ordered = lambda: iter(matched)  # noqa: E731
        rows, offsets, (start, _) = [], self.offsets, self.bounds['rows']
        for line in ordered():
            if len(rows) == SEARCH_RESULTS:
                break
            rows.append(json.loads(data[start + offsets[line]:start + offsets[line + 1]]))
        return len(matched), rows


def search(query='', *, config='/etc/nixos', installed='/etc/cybexos/software.json', cache=None, run=None):
    return _search(query, config=config, installed=installed, cache=cache, run=run, indexed=True)


def _search(query, *, config, installed, cache, run, indexed):
    if not isinstance(query, str) or len(query) > 200:
        raise Failure('Search is limited to 200 characters.')
    config = Path(config).resolve()
    before = _config_digest(config)
    cache = cache_directory(cache)
    run = run or Runner()
    with locked(cache / 'catalogue.lock'):
        prepared = SearchIndex.load(cache, before) if indexed else None
        if prepared is None:
            fresh = False
            try:
                index = read(cache / 'catalogue.json', {})
            except Failure:
                index = {}  # a damaged cache is rebuilt, like catalogue()'s
            if (not isinstance(index, dict) or index.get('identity') != before
                    or not isinstance(index.get('packages'), list)):
                # Includes machine overlays; neither discovery nor lock refresh.
                expression = 'import (builtins.toPath ' + json.dumps(str(EXPRESSION)) + ') { machine = ' + json.dumps('path:' + str(config)) + '; }'
                try:
                    data = parse(run('nix', 'eval', '--json', '--offline', '--no-update-lock-file',
                                     '--impure', '--expr', expression, timeout=600, sensitive=True))
                except CommandFailure:
                    # Its message points at a deployment's build log; a search has none.
                    raise Failure("Software couldn't read this computer's package set. Check your configuration and refresh.") from None
                if not isinstance(data, list):
                    raise Failure('Nix returned an invalid package catalogue.')
                rows = []
                for meta in data:
                    if not isinstance(meta, dict) or not ATTRIBUTE.fullmatch(meta.get('attribute', '')):
                        continue
                    rows.append({'attribute': meta['attribute'], 'name': str(meta.get('name', meta['attribute'])),
                                 'version': str(meta.get('version', '')),
                                 'description': str(meta.get('description', ''))[:2048]})
                if _config_digest(config) != before:
                    raise Failure('The machine configuration changed while indexing. Refresh Software.')
                index = {'identity': before, 'packages': rows}
                atomic(cache / 'catalogue.json', index)
                fresh = True
            if indexed:
                # Rows read back from catalogue.json have its sorted keys.
                SearchIndex.save(cache, index['packages'], before, sort_keys=fresh)
    try:
        current = inventory(installed, config)
        if _config_digest(config) != before:
            raise Failure('The machine configuration changed. Refresh Software.')
        if prepared is not None:
            try:
                total, rows = prepared.search(query)
            except (ValueError, IndexError, UnicodeError):
                prepared.close()
                prepared = None
                (cache / SEARCH_INDEX).unlink(missing_ok=True)
                return _search(query, config=config, installed=installed, cache=cache, run=run, indexed=False)
            return current | {'identity': before, 'total': total, 'results': rows}
    finally:
        if prepared is not None:
            prepared.close()
    terms = query.casefold().split()
    rows = [p for p in index['packages'] if all(term in
            (p['attribute'] + ' ' + p['name'] + ' ' + p['description']).casefold() for term in terms)]
    rows.sort(key=lambda p: (p['attribute'].casefold() != query.casefold(),
                            not p['name'].casefold().startswith(query.casefold()), p['attribute']))
    return current | {'identity': before, 'total': len(rows), 'results': rows[:SEARCH_RESULTS]}
