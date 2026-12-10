"""Unit and real-timerfd tests for desktop/quickshell/scripts/clock-watch.py."""
from __future__ import annotations

import errno
import importlib.util
from pathlib import Path
import signal
import subprocess
import sys
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "desktop/quickshell/scripts/clock-watch.py"


def load_module():
    spec = importlib.util.spec_from_file_location("clock_watch", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    sys.modules["clock_watch"] = module
    spec.loader.exec_module(module)
    return module


CW = load_module()


class FakeTimer:
    def __init__(self, actions):
        self.actions = list(actions)
        self.armed = []

    def arm(self, target_secs):
        self.armed.append(target_secs)
        if self.actions and self.actions[0][0] == "arm_error":
            _, err = self.actions.pop(0)
            raise OSError(err, "injected arm error")

    def wait(self):
        kind, payload = self.actions.pop(0)
        if kind == "wait_error":
            raise OSError(payload, "injected wait error")
        return payload


class ClockWatchUnitTest(unittest.TestCase):
    def test_next_boundary(self):
        self.assertEqual(CW.next_boundary(0.0, 60), 60)
        self.assertEqual(CW.next_boundary(59.999, 60), 60)
        self.assertEqual(CW.next_boundary(60.0, 60), 120)
        self.assertEqual(CW.next_boundary(1796895005.4, 60), 1796895060)
        self.assertEqual(CW.next_boundary(10.2, 1), 11)
        with self.assertRaises(ValueError):
            CW.next_boundary(10.0, 0)

    def test_classify_event(self):
        self.assertEqual(CW.classify_event(True, 120.0, 120), "jump")
        self.assertEqual(CW.classify_event(False, 120.01, 120), "tick")
        self.assertEqual(CW.classify_event(False, 121.9, 120), "tick")
        # A shallow suspend-to-idle wake past the armed minute boundary reports
        # a normal expiry late; classify it as a jump so the bar snaps.
        self.assertEqual(CW.classify_event(False, 122.0, 120), "jump")
        self.assertEqual(CW.classify_event(False, 1000.0, 120), "jump")

    def test_run_loop_handles_ticks_resume_cancel_settime_cancel_and_eintr(self):
        # Timestamps read by: initial sync, loop1 arm, loop1 fired (normal tick),
        # loop2 arm (ECANCELED in wait: kernel resume / NTP step), loop2 fired,
        # loop3 arm (ECANCELED in timerfd_settime itself), loop3 fired,
        # loop4 arm (EINTR -> retry), loop4 retry arm, loop4 fired (late wake).
        times = iter([
            100.2,   # initial sync
            100.3,   # loop 1 now -> target 120
            120.01,  # loop 1 fired -> tick
            120.02,  # loop 2 now -> target 180
            7200.5,  # loop 2 fired after ECANCELED in wait -> jump
            7200.6,  # loop 3 now -> target 7260
            7200.7,  # loop 3 fired after ECANCELED in arm -> jump
            7200.8,  # loop 4 now -> target 7260 (wait raises EINTR)
            7200.9,  # loop 4 retry now -> target 7260
            7265.0,  # loop 4 fired 5s past target (shallow s2idle) -> jump
        ])
        timer = FakeTimer([
            ("ok", 1),
            ("wait_error", errno.ECANCELED),
            ("arm_error", errno.ECANCELED),
            ("wait_error", errno.EINTR),
            ("ok", 1),
        ])
        events = []
        CW.run_loop(
            timer,
            step=60,
            now_fn=lambda: next(times),
            emit=lambda kind, at: events.append((kind, at)),
            max_events=4,
        )
        self.assertEqual(
            events,
            [
                ("sync", 100.2),
                ("tick", 120.01),
                ("jump", 7200.5),
                ("jump", 7200.7),
                ("jump", 7265.0),
            ],
        )
        self.assertEqual(timer.armed, [120, 180, 7260, 7260, 7260])

    def test_real_timerfd_emits_sync_and_boundary_tick_and_exits_cleanly(self):
        with subprocess.Popen(
            [sys.executable, "-B", str(SCRIPT), "--step", "1"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        ) as proc:
            try:
                assert proc.stdout is not None
                first = proc.stdout.readline().strip()
                second = proc.stdout.readline().strip()
                proc.send_signal(signal.SIGTERM)
                rc = proc.wait(timeout=5)
                stderr = proc.stderr.read() if proc.stderr else ""
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait(timeout=5)
        self.assertEqual(rc, 0, stderr)
        self.assertEqual(stderr, "")
        kind1, ms1 = first.split()
        kind2, ms2 = second.split()
        self.assertEqual(kind1, "sync")
        self.assertEqual(kind2, "tick")
        self.assertGreater(int(ms2), int(ms1))
        self.assertLessEqual(int(ms2) - int(ms1), 2500)
        self.assertLess(abs(int(ms2) / 1000.0 - time.time()), 5.0)


if __name__ == "__main__":
    unittest.main()
