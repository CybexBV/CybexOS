"""Run the plugin CLI after its two-second filesystem timestamp window.

Only move the wall clock used for cache age. File metadata, subprocesses
and the monotonic clock used for lock deadlines stay real.
"""
from pathlib import Path
import runpy
import sys
import time

helper = Path(__file__).resolve().parents[2] / "desktop/quickshell/scripts/user-plugins.py"
sys.path.insert(0, str(helper.parent))
now = time.time_ns
time.time_ns = lambda: now() + 3_000_000_000
runpy.run_path(str(helper), run_name="__main__")
