#!/usr/bin/env python3
"""Wake Quickshell's wall clock on minute boundaries, resume, and clock steps.

Qt's QTimer (and therefore Quickshell's SystemClock) tracks Linux
CLOCK_MONOTONIC, which pauses while the machine sleeps and ignores wall-clock
steps from NTP or timedatectl. That leaves minute-precision clocks stale for
up to a full minute after waking from sleep.

This helper holds a single CLOCK_REALTIME timerfd armed with
TFD_TIMER_ABSTIME | TFD_TIMER_CANCEL_ON_SET for the next boundary:
  - Normal awake ticks fire right on the wall-clock boundary (`tick`).
  - Suspend/hibernate resume (timerfd_resume) and any discontinuous clock step
    (NTP step, timedatectl set-time) cancel the timer immediately with
    ECANCELED (`jump`).
  - Even a shallow suspend-to-idle that skips timekeeping_resume still expires
    an absolute CLOCK_REALTIME timer the instant userspace thaws past the
    boundary (`jump` when late, `tick` otherwise).
"""
from __future__ import annotations

import argparse
import ctypes
import errno
import math
import os
import signal
import struct
import sys
import time

CLOCK_REALTIME = 0
TFD_CLOEXEC = 0o2000000
TFD_TIMER_ABSTIME = 1
TFD_TIMER_CANCEL_ON_SET = 2
JUMP_TOLERANCE_SECS = 2.0


class Timespec(ctypes.Structure):
    _fields_ = [("tv_sec", ctypes.c_long), ("tv_nsec", ctypes.c_long)]


class Itimerspec(ctypes.Structure):
    _fields_ = [("it_interval", Timespec), ("it_value", Timespec)]


def _load_libc():
    libc = ctypes.CDLL("libc.so.6", use_errno=True)
    libc.timerfd_create.argtypes = [ctypes.c_int, ctypes.c_int]
    libc.timerfd_create.restype = ctypes.c_int
    libc.timerfd_settime.argtypes = [
        ctypes.c_int,
        ctypes.c_int,
        ctypes.POINTER(Itimerspec),
        ctypes.POINTER(Itimerspec),
    ]
    libc.timerfd_settime.restype = ctypes.c_int
    return libc


def next_boundary(now: float, step: int = 60) -> int:
    """Return the next whole `step`-second epoch boundary strictly after `now`."""
    if step < 1:
        raise ValueError("step must be at least 1 second")
    return (math.floor(now) // step + 1) * step


def classify_event(
    canceled: bool, now: float, target: int, tolerance: float = JUMP_TOLERANCE_SECS
) -> str:
    """Distinguish a normal boundary tick from a resume or wall-clock jump."""
    if canceled or abs(now - target) >= tolerance:
        return "jump"
    return "tick"


class TimerFd:
    """Minimal Linux CLOCK_REALTIME timerfd wrapper."""

    def __init__(self, libc=None):
        self._libc = libc if libc is not None else _load_libc()
        fd = self._libc.timerfd_create(CLOCK_REALTIME, TFD_CLOEXEC)
        if fd < 0:
            err = ctypes.get_errno()
            raise OSError(err, os.strerror(err))
        self.fd = fd

    def arm(self, target_secs: int) -> None:
        spec = Itimerspec(Timespec(0, 0), Timespec(int(target_secs), 0))
        flags = TFD_TIMER_ABSTIME | TFD_TIMER_CANCEL_ON_SET
        rc = self._libc.timerfd_settime(self.fd, flags, ctypes.byref(spec), None)
        if rc < 0:
            err = ctypes.get_errno()
            raise OSError(err, os.strerror(err))

    def wait(self) -> int:
        while True:
            try:
                data = os.read(self.fd, 8)
            except InterruptedError:
                continue
            if len(data) != 8:
                raise EOFError("short read from timerfd")
            return struct.unpack("Q", data)[0]

    def close(self) -> None:
        if self.fd >= 0:
            fd, self.fd = self.fd, -1
            os.close(fd)

    def __enter__(self) -> TimerFd:
        return self

    def __exit__(self, *_exc) -> None:
        self.close()


def _emit_stdout(kind: str, epoch_secs: float) -> None:
    sys.stdout.write(f"{kind} {int(epoch_secs * 1000)}\n")
    sys.stdout.flush()


def run_loop(
    timer,
    *,
    step: int = 60,
    now_fn=time.time,
    emit=_emit_stdout,
    max_events: int | None = None,
) -> None:
    """Emit `sync`, then wait for each wall-clock boundary or discontinuity."""
    emit("sync", now_fn())
    emitted = 0
    while max_events is None or emitted < max_events:
        now = now_fn()
        target = next_boundary(now, step)
        canceled = False
        try:
            timer.arm(target)
            timer.wait()
        except OSError as exc:
            if exc.errno == errno.ECANCELED:
                canceled = True
            elif exc.errno == errno.EINTR:
                continue
            else:
                raise
        fired = now_fn()
        emit(classify_event(canceled, fired, target), fired)
        emitted += 1


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Watch Linux CLOCK_REALTIME boundaries and jumps.")
    parser.add_argument("--step", type=int, default=60, help="Boundary interval in seconds")
    args = parser.parse_args(argv)
    if args.step < 1:
        parser.error("--step must be at least 1")

    def _stop(_signum, _frame):
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)

    try:
        with TimerFd() as timer:
            run_loop(timer, step=args.step)
    except (BrokenPipeError, KeyboardInterrupt, SystemExit):
        return 0
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
