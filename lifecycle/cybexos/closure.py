"""Whether two built systems differ only in the apps whose pins moved, or not at all.

An app update that installs itself (staging.py, the `apps` policy) must change
nothing else, and one new version of an app renames a good part of a system:
the units, the `/etc` tree and the system itself name its store path. So the
two systems are compared by what each path is, not by its name: every changed
store path a file mentions is replaced by the identity of that path's own
content, down to the apps themselves, which stand for their names. When the
two systems then have the same identity, only the apps differ.

New NixOS packages are compared the same way (`only_nixos`): most of those
sets change nothing on a given computer except NixOS's own version number and
manual, and such an update isn't offered (staging.py, `_changes_nothing`).

Everything here reads the store itself. Whatever it doesn't expect, a list it
can't read, a path nothing accounts for, a file it doesn't know may differ,
means the update waits for its review.
"""
import hashlib
import json
import os
from pathlib import Path
import re
import stat

from .common import Failure, parse

STORE = '/nix/store'
NAME = re.compile(r'([a-z0-9]{32})-([A-Za-z0-9+._?=-]+)')
# Built from every installed package's own files, so an app's new files show
# up in them: indexes that name no program to run.
INDEXES = re.compile(
    r'share/(applications/mimeinfo\.cache|mime(/.*)?|icons/[^/]+/icon-theme\.cache|glib-2\.0/schemas/gschemas\.compiled|info/dir)')
# Where an app's new version may bring or drop files of its own. Elsewhere,
# in bin, polkit's actions or D-Bus's services, a new file needs a look.
OWN_FILES = re.compile(r'share/(icons|locale|doc|man|licenses|metainfo|appdata|help)(/.*)?')
# NixOS's own manual, made again from every set of modules.
MANUAL = {'nixos-manual-html', 'nixos-configuration-reference-manpage'}
# Nixpkgs' own source, which the system only names, for `nix` commands.
NIXPKGS = 'nixpkgs'
MENTION = re.compile(rb'(?<![a-z0-9])([a-z0-9]{32})(-[A-Za-z0-9+._?=-]+)?')


class Unlike(Failure):
    """The systems differ in more than the apps, or can't be compared."""


def paths(run, system):
    """The system's closure, as Nix lists it: one store path per line."""
    lines = run('nix-store', '-qR', system).splitlines()
    names = {line.removeprefix(STORE + '/') for line in lines}
    if (system.removeprefix(STORE + '/') not in names
            or any(not line.startswith(STORE + '/') or not NAME.fullmatch(name)
                   for line, name in zip(lines, (line.removeprefix(STORE + '/') for line in lines)))):
        raise Unlike('The closure of a system could not be read')
    return names


class Side:
    """One of the two systems: identities of the paths only it has."""

    def __init__(self, store, changed, apps, own=None, stamps=()):
        self.store, self.apps = Path(store), apps
        # What this side's NixOS calls itself: its version, revision and date.
        self.stamps = sorted((stamp.encode() for stamp in stamps), key=len, reverse=True)
        self.names = {name[:32]: name for name in changed}
        # The apps' own paths, by the exact names their versions give them.
        self.own = {name[:32]: app for name in changed for app, own in apps.items() if name[33:] in own['names']}
        # Which of its app's paths each is: the program and its wrapper differ.
        self.part = {name[:32]: own['names'][name[33:]] for name in changed for own in apps.values() if name[33:] in own['names']}
        for name in changed & (own or {}).keys():
            self.own[name[:32]] = self.part[name[:32]] = own[name]
        self.known, self.open = {}, set()

    def replaced(self, data, inside):
        """`data` with every changed path it mentions replaced by its identity."""
        def identity(match):
            key = match[1].decode()
            if key not in self.names:
                return match[0]
            tail = (match[2] or b'').decode()
            name = self.names[key]
            rest = tail[len(name) - 32:] if tail.startswith(name[32:]) else tail
            what = 'itself' if key == inside else self.identity(key)
            if self.part.get(key) == NIXPKGS and data[match.end():match.end() + 1] == b'/':
                raise Unlike('The system uses a file from Nixpkgs itself')
            return f'<{what}>{rest}'.encode()

        for stamp in self.stamps:
            data = data.replace(stamp, b'<nixos>')
        return MENTION.sub(identity, data)

    def identity(self, key):
        """What a changed path is: the app it belongs to, or its content's digest."""
        if key in self.own:
            return 'app ' + self.part[key]
        if key not in self.known:
            if key in self.open:
                raise Unlike('Two store paths mention each other')
            self.open.add(key)
            digest = hashlib.sha256(self.names[key][33:].encode() + b'\0')
            for entry in self.entries(key):
                digest.update(entry)
            self.known[key] = digest.hexdigest()
        return self.known[key]

    def entries(self, key):
        """The path's content, entry by entry, in a fixed order."""
        name = self.names[key]
        root, aggregate = self.store / name, name[33:] == 'system-path'

        def visit(path, relative):
            found = os.lstat(path)
            if stat.S_ISLNK(found.st_mode):
                target = self.replaced(os.readlink(path).encode(), key)
                if aggregate and target.startswith(f'{STORE}/<app '.encode()) and OWN_FILES.fullmatch(relative):
                    return []
                return [b'link', relative.encode(), target]
            if stat.S_ISDIR(found.st_mode):
                inner = [item for child in sorted(os.listdir(path))
                         for item in visit(path / child, f'{relative}/{child}' if relative else child)]
                # A folder that only held an app's own files is one of them.
                return inner if aggregate and not inner and OWN_FILES.fullmatch(relative) else [b'folder', relative.encode(), *inner]
            if not stat.S_ISREG(found.st_mode):
                raise Unlike('A store path holds a special file')
            if aggregate and INDEXES.fullmatch(relative):
                return [b'index', relative.encode()]
            data = path.read_bytes()
            if name[33:] == 'etc-cybexos-software.json':
                data = self.software(data)
            data = self.replaced(data, key)
            if name[33:].startswith('apparmor-closure-rules'):
                # One independent rule a line, in the order of the store's hashes.
                data = b'\n'.join(sorted(data.split(b'\n')))
            return [b'program' if found.st_mode & 0o111 else b'file', relative.encode(), data]

        for entry in visit(root, ''):
            yield len(entry).to_bytes(8, 'big') + entry

    def software(self, data):
        """The package list, with each app's own version taken out after a look."""
        value = parse(data)
        for package in value['packages']:
            app = self.apps.get(package.get('name'))
            if app:
                if package.get('version') != app['version']:
                    raise Unlike('The package list names another version than the update')
                package['version'] = ''
        return json.dumps(value, sort_keys=True).encode()


def identity(side, system):
    """What a whole system is, once everything only it has is accounted for."""
    key = system.removeprefix(STORE + '/')[:32]
    if key not in side.names:
        raise Unlike('The two systems are the same')
    try:
        found = side.identity(key)
    except (OSError, ValueError, KeyError, TypeError, AttributeError, RecursionError) as error:
        raise Unlike('A changed store path could not be compared') from error
    # A path that only an app mentions is a new dependency of it.
    if side.known.keys() | side.own.keys() != side.names.keys():
        raise Unlike('The update brings other changed packages')
    return found


def only_apps(run, before, after, apps, *, store=STORE):
    """Raise Unlike unless `after` is `before` with only these apps moved.

    `apps` maps an app to its two versions and the store names it goes by:
    {'1password': {'before': '1', 'after': '2', 'names': ('1password', '1password-wayland')}}.
    """
    old, new = paths(run, before), paths(run, after)
    identities = []
    for system, changed, when in ((before, old - new, 'before'), (after, new - old, 'after')):
        # Beside each package, the completions NixOS makes from its own manual.
        side = Side(store, changed, {app: {'version': moved[when], 'names': {
            f'{name}-{moved[when]}{part}': name + part for name in moved['names'] for part in ('', '_fish-completions')}}
                                     for app, moved in apps.items()})
        if set(side.own.values()) != set(apps):
            raise Unlike('An updated app is not in the system under its own name')
        identities.append(identity(side, system))
    if identities[0] != identities[1]:
        raise Unlike('The update changes more than its apps')


def only_nixos(run, before, after, *, store=STORE):
    """Raise Unlike unless `after` is `before` with only NixOS's own version and manual moved.

    Each is {'system': its store path, 'source': its Nixpkgs' store path,
    'stamps': what that NixOS calls itself}.
    """
    if before['system'] == after['system']:
        return
    old, new = paths(run, before['system']), paths(run, after['system'])
    identities = []
    for found, changed in ((before, old - new), (after, new - old)):
        own = {name: name[33:] for name in changed if name[33:] in MANUAL} | {found['source'].removeprefix(STORE + '/'): NIXPKGS}
        identities.append(identity(Side(store, changed, {}, own, found['stamps']), found['system']))
    if identities[0] != identities[1]:
        raise Unlike('The update changes more than the version of NixOS')
