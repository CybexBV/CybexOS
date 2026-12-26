"""How many packages of a new system are in place, counted from the new system itself.

The installer's screen shows a real count (docs/installation.md): what has
arrived in the target's Nix store. A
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


def store_label(name):
    """A store path's name as a person knows it: firefox-161.0."""
    match = STORE_NAME.fullmatch(name)
    return OUTPUTS.sub('', match[1])[:64] if match else ''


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
