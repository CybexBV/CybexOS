"""How many packages of a new system are in place, counted from the new system itself.

The installer's screen shows a real count (docs/installation.md): what has
arrived in the target's Nix store, or in pacman's cache and database there. A
count of what exists can't count a resumed download twice. One thread looks
about twice a second, without starting a process per package, and nothing it
does or fails to do may stop or slow the installation.
"""
import contextlib
import os
from pathlib import Path
import re
import threading
import time

STORE_NAME = re.compile(r'[0-9a-z]{32}-(.+)')
# Split outputs of one package: openssl-3.5.4-bin is openssl-3.5.4 to a person.
OUTPUTS = re.compile(r'-(?:bin|dev|doc|info|lib|man|out|static|debug)$')
VERSIONED = re.compile(r'-[0-9]')
PACMAN_FILE = re.compile(r'(.+)-[0-9.]+-(?:x86_64|any)\.pkg\.tar\.[a-z0-9]+')
PACMAN_TOTAL = re.compile(rb'^Packages? \(([0-9]{1,6})\)', re.M)


def store_label(name):
    """A store path's name as a person knows it: firefox-161.0."""
    match = STORE_NAME.fullmatch(name)
    return OUTPUTS.sub('', match[1])[:64] if match else ''


def pacman_label(name):
    """firefox-161.0 for a package file, or for a database entry such as firefox-1:161.0-2."""
    match = PACMAN_FILE.fullmatch(name)
    name = match[1] if match else name.rpartition('-')[0]
    return re.sub(r'-[0-9]+:(?=[^-]*$)', '-', name)[:64]


def entries(directory):
    """The names in a directory; none while it does not exist."""
    try:
        return os.listdir(directory)
    except (FileNotFoundError, NotADirectoryError):
        return []


class StoreCount:
    """Expected store paths that are complete in the target's store.

    Nix holds PATH.lock while it writes PATH, so a path with a lock is still
    on its way: it names what is being handled and does not count yet.
    """

    def __init__(self, target):
        self.store = Path(target) / 'nix/store'
        self.expected = frozenset()
        self.done = frozenset()
        self.name = ''

    def expect(self, paths):
        self.expected = self.expected | {Path(path).name for path in paths}

    def scan(self):
        names = set(entries(self.store))
        present = self.expected & names
        busy = {name for name in self.expected if name + '.lock' in names}
        done = present - busy
        new = done - self.done
        # Prefer what is being written now; it changes only when that is done.
        # Paths without a version (unit files, "all") say nothing to a person.
        named = sorted((name for name in busy or new if VERSIONED.search(store_label(name))), key=store_label)
        if named and self.name not in busy:
            self.name = named[-1]
        self.done = frozenset(done)
        return len(done), len(self.expected), store_label(self.name)


class PacmanCount:
    """Every package is two steps: its file is downloaded, then it is installed.

    pacman says itself how many packages the transaction has (`feed` reads its
    output); the steps done are counted in the target's cache and database.
    """

    def __init__(self, target, database):
        self.cache = Path(target) / 'var/cache/pacman/pkg'
        self.database = Path(target) / str(database).lstrip('/') / 'local'
        self.packages, self.tail = 0, b''
        self.files, self.installed, self.name = set(), set(), ''

    def feed(self, data):
        self.tail = (self.tail + data)[-65536:]
        match = PACMAN_TOTAL.search(self.tail)
        if match:
            self.packages = max(self.packages, int(match[1]))

    def scan(self):
        listed = entries(self.cache)
        # pacman 7 downloads into its own folder and moves the files afterwards.
        names = listed + [name for folder in listed if folder.startswith('download-') for name in entries(self.cache / folder)]
        files = {name for name in names if PACMAN_FILE.fullmatch(name)}
        partial = sorted(name[:-len('.part')] for name in names
                         if name.endswith('.part') and PACMAN_FILE.fullmatch(name[:-len('.part')]))
        # A package's desc is written once its files are in place.
        installed = {name for name in entries(self.database)
                     if name in self.installed or (self.database / name / 'desc').is_file()}
        if installed - self.installed:
            self.name = pacman_label(max(installed - self.installed))
        elif not installed and partial:
            if self.name not in map(pacman_label, partial):
                self.name = pacman_label(partial[0])
        elif files - self.files:
            self.name = pacman_label(max(files - self.files))
        # A file stays counted when it moves out of the download folder.
        self.files |= files
        self.installed |= installed
        if not self.packages:
            return 0, 0, ''
        return (min(len(self.files), self.packages) + min(len(self.installed), self.packages),
                2 * self.packages, self.name)


class Watch:
    """Looks at a count from its own thread and reports (done, total, name) when it changed.

    What it reports never goes down, never passes the total, and comes at most
    once per interval. An error ends the counting, never the installation.
    """

    def __init__(self, count, report, interval=0.5):
        self.count, self.report, self.interval = count, report, interval
        self.last = (0, 0, '')
        self.finished = threading.Event()
        self.thread = threading.Thread(target=self.loop, daemon=True)

    def look(self):
        done, total, name = self.count.scan()
        total = max(total, self.last[1])
        value = (min(max(done, self.last[0]), total), total, name)
        if total and value != self.last:
            self.last = value
            self.report(*value)

    def loop(self):
        with contextlib.suppress(Exception):
            while True:
                started = time.monotonic()
                self.look()
                # A slow disk gets proportionally fewer looks.
                if self.finished.wait(max(self.interval, 20 * (time.monotonic() - started))):
                    return

    def __enter__(self):
        with contextlib.suppress(Exception):
            self.thread.start()
        return self

    def __exit__(self, *_error):
        self.finished.set()
        with contextlib.suppress(Exception):
            self.thread.join()
            self.look()
