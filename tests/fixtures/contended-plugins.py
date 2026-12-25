"""Run a real plugin edit with another process holding the registry lock."""
import fcntl
import importlib.util
from pathlib import Path
import subprocess
import sys

helper = Path(__file__).resolve().parents[2] / "desktop/quickshell/scripts/user-plugins.py"


class Clock:
    elapsed = 0.0

    def monotonic(self):
        return self.elapsed

    def sleep(self, seconds):
        assert seconds > 0
        self.elapsed += seconds


def edit():
    # Advance only the lock retry clock, leaving the kernel flock, CLI
    # parsing, error reporting and parent watchdog intact.
    sys.path.insert(0, str(helper.parent))
    spec = importlib.util.spec_from_file_location("plugins", helper)
    plugins = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(plugins)
    plugins.time = Clock()
    try:
        return plugins.main()
    finally:
        assert plugins.time.elapsed == 5, plugins.time.elapsed


if sys.argv[1] == "merge":
    sys.exit(edit())

registry = Path(sys.argv[1])
before = registry.read_bytes()
with open(str(registry) + ".lock", "a") as holder:
    fcntl.flock(holder, fcntl.LOCK_EX)
    result = subprocess.run([sys.executable, __file__, "merge", "example.locked",
                             '{"preserved":"lost","partial":true}'],
                            capture_output=True, text=True, timeout=10)
    assert result.returncode == 2, result
    assert "preferences are busy" in result.stderr and "retry" in result.stderr, result.stderr
    assert registry.read_bytes() == before
    # A waiter expiring must not remove or replace the lock inode.
    with open(holder.name, "a") as contender:
        try:
            fcntl.flock(contender, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            pass
        else:
            raise AssertionError("lock holder was bypassed")
