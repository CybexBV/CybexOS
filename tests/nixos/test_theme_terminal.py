"""Reloading the terminals after a theme change (scripts/theme_terminal.py)."""
import importlib
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

SCRIPTS = Path(__file__).resolve().parents[2] / 'desktop/quickshell/scripts'
sys.path.insert(0, str(SCRIPTS))
try:
    theme_terminal = importlib.import_module('theme_terminal')
    KITTY = importlib.import_module('theme_kitty').GUI_PATTERN
finally:
    sys.path.remove(str(SCRIPTS))

# Starts like kitty: the signal's default action at first, later blocked and
# read. It reports what it took.
TERMINAL = """
import signal, sys, time
print("started", flush=True)
time.sleep(float(sys.argv[1]))
signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGUSR1})
print("ready", flush=True)
deadline = time.monotonic() + 20
while signal.SIGUSR1 not in signal.sigpending() and time.monotonic() < deadline:
    time.sleep(0.01)
print("reload" if signal.SIGUSR1 in signal.sigpending() else "nothing", flush=True)
"""


class ReloadTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.script = Path(temp.name) / 'terminal.py'
        self.script.write_text(TERMINAL)

    def start(self, delay, name='kitty'):
        process = subprocess.Popen([name, str(self.script), str(delay)], executable=sys.executable,
                                   stdout=subprocess.PIPE, text=True)
        self.addCleanup(process.stdout.close)
        self.addCleanup(process.wait)
        self.addCleanup(process.kill)
        self.assertEqual(process.stdout.readline(), 'started\n')
        return process

    def reload(self, *processes):
        # Only the stand-ins: never a terminal of whoever runs the tests.
        found = subprocess.CompletedProcess([], 0, ''.join(f'{process.pid}\n' for process in processes), '')
        with mock.patch.object(theme_terminal.subprocess, 'run', return_value=found):
            theme_terminal.reload(KITTY, signal.SIGUSR1)

    def test_a_terminal_that_is_still_starting_survives_and_reloads(self):
        early, running = self.start(0.6), self.start(0)
        self.assertEqual(running.stdout.readline(), 'ready\n')
        self.reload(early, running)
        self.assertEqual(running.stdout.read(), 'reload\n')
        self.assertEqual(early.stdout.read(), 'ready\nreload\n')
        self.assertEqual((early.wait(10), running.wait(10)), (0, 0))

    def test_one_that_never_gets_ready_is_left_alone(self):
        stuck = self.start(30)
        with mock.patch.object(theme_terminal, 'READY_TIMEOUT', 0.2):
            before = time.monotonic()
            self.reload(stuck)
        self.assertLess(time.monotonic() - before, 5)
        self.assertIsNone(stuck.poll())

    def test_a_process_that_is_gone_or_became_another_program_gets_nothing(self):
        gone, other = self.start(0), self.start(0, name='fish')
        gone.kill()
        gone.wait()
        self.assertEqual(other.stdout.readline(), 'ready\n')
        self.reload(gone, other)
        time.sleep(0.2)
        self.assertIsNone(other.poll())


if __name__ == '__main__':
    unittest.main()
