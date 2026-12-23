import contextlib
import ctypes
import fcntl
import hashlib
import json
import os
from pathlib import Path
import time

_LIBC = None


class Failure(RuntimeError):
    # What kind of problem this is, where a person can act on it: the
    # installer's failure codes (docs/installation.md).
    code = ''


def coded(code, message):
    """A Failure that says what kind of problem it is."""
    failure = Failure(message)
    failure.code = code
    return failure


class CommandFailure(Failure):
    def __init__(self, command, returncode, output=''):
        self.returncode = returncode
        self.command = Path(str(command)).name
        # Keep diagnostics private: callers may inspect them, but str(error)
        # and public status files must never include command output/secrets.
        self.output = output
        super().__init__(f'{Path(str(command)).name} failed (exit {returncode}). '
                         'Use cybex update log with the deployment ID for private diagnostics.')


def parse(data):
    def unique(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise Failure('Duplicate metadata field')
            result[key] = value
        return result
    try:
        return json.loads(data, object_pairs_hook=unique)
    except (ValueError, UnicodeError) as error:
        raise Failure('Invalid JSON document') from error


def read(path, default=None):
    try:
        return parse(Path(path).read_bytes())
    except FileNotFoundError:
        return default


def syncdir(path):
    fd = os.open(path, os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def syncfs(path):
    """Flush all dirty data and metadata (including FAT32 allocation tables) for `path`'s mount."""
    global _LIBC
    if _LIBC is None:
        libc = ctypes.CDLL(None, use_errno=True)
        libc.syncfs.argtypes = [ctypes.c_int]
        libc.syncfs.restype = ctypes.c_int
        _LIBC = libc
    fd = os.open(path, os.O_RDONLY)
    try:
        if _LIBC.syncfs(fd) != 0:
            err = ctypes.get_errno()
            raise OSError(err, os.strerror(err), str(path))
    finally:
        os.close(fd)


def atomic(path, value, mode=0o600):
    import tempfile
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix='.publish-', dir=path.parent)
    try:
        with os.fdopen(fd, 'wb') as stream:
            os.fchmod(stream.fileno(), mode)
            stream.write(value if isinstance(value, bytes) else (json.dumps(value, sort_keys=True, indent=2) + '\n').encode())
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
        syncdir(path.parent)
    finally:
        Path(temporary).unlink(missing_ok=True)


def link(target, path):
    path = Path(path)
    temporary = path.with_name(path.name + '.new')
    temporary.unlink(missing_ok=True)
    temporary.symlink_to(target)
    os.replace(temporary, path)
    syncdir(path.parent)


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


@contextlib.contextmanager
def locked(path, *, skip_busy=False):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open('a') as handle:
        try:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            if skip_busy:
                yield False
                return
            raise Failure('Another Cybex OS operation is running. Check cybex update status.') from error
        yield True


class Tail:
    """The last `limit` bytes of a stream, starting at a whole line.

    Commands such as an hours-long `nix build --log-format internal-json`
    write far more than a laptop should hold; the private log on disk keeps
    everything, memory keeps what error handling reads: the end.
    """

    def __init__(self, limit):
        self.limit, self.data, self.truncated = limit, bytearray(), False

    def extend(self, data):
        self.data.extend(data)
        # Trim in amortized batches rather than on every chunk.
        if len(self.data) > 2 * self.limit:
            self.trim()

    def trim(self):
        excess = len(self.data) - self.limit
        if excess <= 0:
            return
        # Start after a line break, so parsers see whole lines; a last line
        # longer than the limit keeps its end.
        newline = self.data.find(b'\n', excess - 1, len(self.data) - 1)
        del self.data[:newline + 1 if newline >= 0 else excess]
        self.truncated = True

    def value(self):
        self.trim()
        return bytes(self.data)


class Runner:
    # How much of a command's combined output stays in memory and in
    # CommandFailure.output. Nix prints its errors (a failed builder with its
    # last log lines, an evaluation trace) at the end; the private log on
    # disk keeps everything.
    TAIL = 1024 * 1024

    def __init__(self, log=None):
        self.log = log
        self.observer = None

    def __call__(self, *args, capture=True, timeout=7200, input=None, sensitive=False, diagnostics=False, watch=None):
        """Run a command; return its stdout.

        `input` is written to the command's stdin from a thread, so a long
        input and a long output can't wait on each other's pipe buffers
        (the installer feeds `nix copy --stdin` and passwords this way).

        `capture=False` keeps stdout only as part of the bounded tail, for
        commands whose answer is unused (`nix-store --gc` lists every path it
        deletes). `diagnostics=True` returns stdout and stderr in full, for
        the few answers written to stderr (`nix build --dry-run`); everything
        else keeps only the last TAIL bytes of the combined output.

        `watch` is called with each piece of stdout as it arrives, for a
        progress count; its errors never reach the command.
        """
        # A fixed system PATH is supplied by the package wrapper; callers never
        # pass shell text or include credentials in argv.
        def observe(data):
            if self.observer and not sensitive:
                # Optional instrumentation must not abort the command.
                try:
                    self.observer(data)
                except Exception:
                    pass

        import selectors
        import subprocess
        import threading
        with subprocess.Popen(list(map(str, args)), stdin=subprocess.DEVNULL if input is None else subprocess.PIPE,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE) as process:
            if input is not None:
                def feed():
                    try:
                        process.stdin.write(input)
                    except (BrokenPipeError, ValueError):
                        pass
                    finally:
                        try:
                            process.stdin.close()
                        except (BrokenPipeError, ValueError):
                            pass
                threading.Thread(target=feed, daemon=True).start()
            output = bytearray() if capture else None
            wanted = diagnostics
            combined = bytearray() if wanted else Tail(self.TAIL)
            started = time.monotonic()
            with contextlib.ExitStack() as stack:
                log = stack.enter_context(Path(self.log).open('ab')) if self.log and not sensitive else None
                selector = stack.enter_context(selectors.DefaultSelector())
                selector.register(process.stdout, selectors.EVENT_READ, True)
                selector.register(process.stderr, selectors.EVENT_READ, False)
                try:
                    while selector.get_map():
                        if time.monotonic() - started > timeout:
                            raise Failure(f'{Path(str(args[0])).name} timed out; inspect the transaction log and retry.')
                        for key, _ in selector.select(timeout=1):
                            data = os.read(key.fd, 65536)
                            if not data:
                                selector.unregister(key.fileobj)
                                continue
                            if key.data:
                                if output is not None:
                                    output.extend(data)
                                if watch:
                                    with contextlib.suppress(Exception):
                                        watch(data)
                            else:
                                observe(data)
                            combined.extend(data)
                            if log:
                                log.write(data)
                                log.flush()
                        # Flush throttled trailing events even when a compiler
                        # is silent for minutes after its activity starts.
                        observe(b'')
                    code = process.wait(timeout=10)
                except BaseException:
                    process.kill()
                    process.wait()
                    raise
            combined = bytes(combined) if wanted else combined.value()
            if code:
                raise CommandFailure(args[0], code, combined.decode(errors='replace'))
            # Some answers (e.g. `nix build --dry-run`) are written to stderr.
            return (combined if wanted else bytes(output or b'')).decode()
