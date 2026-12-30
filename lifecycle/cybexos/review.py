"""Readable changes from the exact built systems' native software manifests."""
from collections import defaultdict
from pathlib import Path
import json
import re

from . import paths
from .common import Failure, parse

NIX_STORE_PATH = re.compile(r'/nix/store/[a-z0-9]{32}-[^/]+')
ARCH_NAME = re.compile(r'[A-Za-z0-9@._+-]{1,255}')
ARCH_VERSION = re.compile(r'[A-Za-z0-9_.+:~-]{1,128}')


def _parse_arch_package(package):
    name, version = package.get('name'), package.get('version')
    if (not isinstance(name, str) or not ARCH_NAME.fullmatch(name)
            or not isinstance(version, str) or not ARCH_VERSION.fullmatch(version)):
        return None
    path = package.get('path')
    if path is None or path == '':
        identifier = f'arch:{name}={version}'
    elif isinstance(path, str) and '\x00' not in path and '..' not in path.split('/'):
        identifier = path
    else:
        return None
    return {'name': name, 'version': version, 'path': identifier}


def inventory(body, *, base=None):
    value = parse(body)
    if (not isinstance(value, dict) or value.get('schema') != 1
            or not isinstance(value.get('packages'), list)):
        raise Failure('The built system has no supported software inventory. No update was applied.')
    resolved_base = paths.os_base() if base is None else base
    result = defaultdict(list)
    for package in value['packages']:
        if not isinstance(package, dict):
            raise Failure('The built software inventory is invalid. No update was applied.')
        if resolved_base == 'arch':
            entry = _parse_arch_package(package)
            if entry is None:
                raise Failure('The built software inventory is invalid. No update was applied.')
        else:
            if (any(not isinstance(package.get(key), str) for key in ('name', 'version', 'path'))
                    or not package['name']
                    or not NIX_STORE_PATH.fullmatch(package['path'])):
                raise Failure('The built software inventory is invalid. No update was applied.')
            entry = {key: package[key] for key in ('name', 'version', 'path')}
        entry['description'] = str(package.get('description', ''))[:2048]
        if entry not in result[entry['name']]:
            result[entry['name']].append(entry)
    return result


def compare(before, after, *, base=None):
    """Include same-version rebuilds and multiple installed versions honestly."""
    old, new = inventory(before, base=base), inventory(after, base=base)
    changes = []
    for name in sorted(set(old) | set(new), key=str.casefold):
        previous = {item['path']: item for item in old[name]}
        candidate = {item['path']: item for item in new[name]}
        common = previous.keys() & candidate.keys()
        previous = sorted((v for k, v in previous.items() if k not in common), key=lambda p: (p['version'], p['path']))
        candidate = sorted((v for k, v in candidate.items() if k not in common), key=lambda p: (p['version'], p['path']))
        for index in range(max(len(previous), len(candidate))):
            left = previous[index] if index < len(previous) else None
            right = candidate[index] if index < len(candidate) else None
            kind = ('added' if left is None else 'removed' if right is None
                    else 'rebuilt' if left['version'] == right['version'] else 'updated')
            changes.append({'name': name, 'before': left['version'] if left else None,
                            'after': right['version'] if right else None, 'kind': kind,
                            'oldPath': left['path'] if left else None,
                            'newPath': right['path'] if right else None,
                            'description': (right or left)['description']})
    return changes


def identity(changes):
    return json.dumps(changes, sort_keys=True, separators=(',', ':'))


# Components a person recognises, in review order. The built system declares
# their exact versions in /etc/cybexos/components.json; nothing is inferred
# from store path names.
COMPONENTS = ('cybexos', 'nixos', 'arch', 'kernel', 'graphics', 'nvidia', 'firmware', 'hyprland')
# Closure-diff names the component rows already represent.
COMPONENT_PACKAGES = {'kernel': ('linux',), 'graphics': ('mesa',), 'nvidia': ('nvidia-x11',),
                      'firmware': ('linux-firmware',), 'hyprland': ('hyprland',)}
ANSI = re.compile(r'\x1b\[[0-9;]*m')
CLOSURE_LINE = re.compile(r'^(?P<name>[^:\s][^:]*): (?P<detail>.+)$')
# Nix writes a plus before what grows, or nothing at all (2.35).
CLOSURE_SIZE = re.compile(r'([+-]?[0-9]+(?:\.[0-9]+)?) ([KMGT])iB')
# Not packages: paths without a name of their own, and the system itself.
UNNAMED = re.compile(r'[a-z0-9]{32}|nixos-system-.+')
VERSIONED = re.compile(r'(?P<name>.+?)-[0-9].*')
# Built from the configuration or stamped with the release: D-Bus's, NixOS's own
# tools and manual, Cybex OS's own packages, and the start-up image.
STAMPED = re.compile(r'(nixos|cybexos|initrd)-.+|dbus-1')


def components(body):
    """A missing or unsupported manifest lists nothing; it never blocks review."""
    try:
        value = parse(body)
    except Failure:
        return {}
    if not isinstance(value, dict) or value.get('schema') != 1 or not isinstance(value.get('components'), dict):
        return {}
    return {name: version for name, version in value['components'].items()
            if name in COMPONENTS and isinstance(version, str) and 0 < len(version) <= 128}


def desktop_entry(path):
    """The first visible application entry a package installs, if any."""
    try:
        files = sorted(Path(path, 'share', 'applications').glob('*.desktop'))[:64]
    except OSError:
        return None
    for file in files:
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
            return {'title': values['Name'][:128], 'icon': values.get('Icon', '')[:512]}
    return None


def versions(text):
    """One side of a closure line. Nix lists a package's outputs as versions (`2.1, 2.1_fish`)."""
    found = [item for item in text.split(', ') if item not in ('∅', 'ε', '')]
    plain = [item for item in found
             if not any(item.startswith((other + '_', other + '-')) for other in found)]
    return ', '.join(plain) or None


def row_kind(before, after):
    return 'added' if before is None else 'removed' if after is None else 'updated'


def closure(changes):
    """Version changes and net size of `nix store diff-closures`; presentation only."""
    rows, size = [], 0.0
    for line in ANSI.sub('', changes).splitlines():
        match = CLOSURE_LINE.match(line.strip())
        if not match:
            continue
        detail, _, last = match['detail'].rpartition(', ')
        sized = CLOSURE_SIZE.fullmatch(last)
        if sized:
            size += float(sized[1]) * 1024 ** ('KMGT'.index(sized[2]) + 1)
        else:
            detail = match['detail']
        old, arrow, new = detail.partition(' → ')
        before, after = versions(old), versions(new)
        if arrow and before != after and not UNNAMED.fullmatch(match['name']):
            rows.append({'name': match['name'], 'kind': row_kind(before, after), 'before': before, 'after': after})
    return rows, int(size)


def part_of(row, whole):
    """Whether a package is a piece of another: `docker-runc` of `docker`, at the same versions."""
    return (row['before'], row['after']) == (whole['before'], whole['after']) and (
        row['name'].startswith(whole['name'] + '-') or row['name'].endswith('-' + whole['name']))


def other_packages(rows, shown):
    """The changed packages the rest of the review doesn't show, pieces and Qt's modules folded."""
    qt = next((row for row in rows if row['name'] == 'qtbase'), None)
    if qt:
        rows = [qt | {'name': 'Qt'}] + [row for row in rows if not (
            row['name'].startswith('qt') and (row['before'], row['after']) == (qt['before'], qt['after']))]
    names = {row['name'] for row in shown}
    left = [row for row in rows if row['name'] not in names]
    return sorted((row for row in left if not any(part_of(row, whole) for whole in (*shown, *left))),
                  key=lambda row: row['name'].casefold())


def rebuilt(before, after):
    """How many packages are built again at the same version, from two systems' store names (closure.paths).

    A fix without a new version, or one in a library the package uses, shows
    up nowhere else in the review.
    """
    again = {name[33:] for name in before - after} & {name[33:] for name in after - before}
    return len({match['name'] for match in map(VERSIONED.fullmatch, again)
                if match and not STAMPED.fullmatch(match[0])})


def highlights(package_changes, before, after, changes, entry=desktop_entry, again=None):
    """Group a built change for people: components, apps, tools, other packages.

    `again` counts the packages rebuilt at the same version (`rebuilt`), None
    when unknown. Those are counted, not listed; the full diff stays in the
    review.
    """
    components = []
    for name in COMPONENTS:
        old, new = before.get(name), after.get(name)
        if old == new or (old is None and not before) or (new is None and not after):
            continue
        components.append({'id': name, 'before': old, 'after': new})
    # Cybex OS's own packages carry its version: its component row says it all.
    release = [row | {'name': row['id']} for row in components if row['id'] == 'cybexos']
    shown = release + [row | {'name': package} for row in components for package in COMPONENT_PACKAGES.get(row['id'], ())]
    apps, tools = [], []
    for change in package_changes:
        row = {key: change[key] for key in ('name', 'kind', 'before', 'after')}
        if change['kind'] == 'rebuilt' or row in shown or any(part_of(row, whole) for whole in release):
            continue
        shown.append(row)
        application = entry(change['newPath'] or change['oldPath'])
        if application:
            apps.append(row | application)
        else:
            tools.append(row)
    rows, size = closure(changes)
    packages = other_packages(rows, shown)
    return {'schema': 1, 'components': components, 'apps': apps, 'tools': tools, 'packages': packages,
            'background': len(packages), 'rebuilt': again, 'sizeChange': size}


# The desktop's own user units (nix/modules/desktop.nix). Activation restarts
# a changed shell; the assistant is never restarted by it and renews itself
# once idle. Adding or removing an app changes neither unit.
SESSION_UNITS = (('desktop', 'quickshell.service'), ('assistant', 'cybexos-assistant.service'))
SESSION_NOTICES = {
    # Apps the shell started (launcher, dock, app shortcuts) run in its
    # service and end with it (nix/tests/session-restarts.nix).
    ('desktop', 'apply'): ('Applying this restarts the desktop shell: the screen goes blank for a moment, '
                           'and apps opened from the launcher, the dock or app shortcuts close. Save your work first.'),
    ('assistant', 'apply'): 'Applying this restarts the assistant, ending an answer in progress.',
    ('assistant', 'idle'): ('The assistant keeps running through this change and restarts into its '
                            'update once it has been idle for a few minutes, or at the next login.'),
}


def session_unit(read, system, unit):
    """A user unit's text in a built system, or None when it has none."""
    try:
        return read(system + '/etc/systemd/user/' + unit)
    except Failure:
        return None


def session_restarts(before, after):
    """Which of the desktop's own services a change restarts, and when.

    `before` and `after` map each unit name to its file in the running and
    the built system (None when absent). The unit text is exactly what
    switch-to-configuration compares; a unit only one system has is started
    or stopped with its feature, not restarted.
    """
    rows = []
    for role, unit in SESSION_UNITS:
        old, new = before.get(unit), after.get(unit)
        if old is None or new is None or old == new:
            continue
        deferred = any(line.strip() == 'X-RestartIfChanged=false' for line in new.splitlines())
        rows.append({'id': role, 'unit': unit, 'when': 'idle' if deferred else 'apply'})
    return rows


def session_notice(rows):
    """The sentence `cybex update status` shows before applying; empty when nothing restarts."""
    return ' '.join(SESSION_NOTICES[(row['id'], row['when'])] for row in rows)
