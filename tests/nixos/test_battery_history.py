#!/usr/bin/env python3
"""Read UPower's charge record for the Power tab, against a stand-in busctl."""
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / 'desktop/quickshell/scripts/battery-history.py'

# Answers by argument list, as busctl --json=short prints them. A missing
# answer fails the way busctl does.
FAKE_BUSCTL = '''#!{python}
import json, os, sys
args = sys.argv[1:]
with open(os.environ["FAKE_BUSCTL_LOG"], "a") as log:
    log.write(json.dumps(args) + "\\n")
answers = json.load(open(os.environ["FAKE_BUSCTL_ANSWERS"]))
key = " ".join(arg for arg in args if not arg.startswith("--"))
if key not in answers:
    print("Call failed: " + key, file=sys.stderr)
    sys.exit(1)
print(json.dumps(answers[key]))
'''

MANAGER = 'call org.freedesktop.UPower /org/freedesktop/UPower org.freedesktop.UPower EnumerateDevices'
BAT0 = '/org/freedesktop/UPower/devices/battery_BAT0'
BAT1 = '/org/freedesktop/UPower/devices/battery_BAT1'
MOUSE = '/org/freedesktop/UPower/devices/mouse_dev_1'
LINE = '/org/freedesktop/UPower/devices/line_power_AC'


def prop(path, name):
    return f'get-property org.freedesktop.UPower {path} org.freedesktop.UPower.Device {name}'


def history(path):
    return f'call org.freedesktop.UPower {path} org.freedesktop.UPower.Device GetHistory suu charge 90000 1500'


class BatteryHistoryTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        base = Path(self.temp.name)
        (base / 'busctl').write_text(FAKE_BUSCTL.format(python=sys.executable))
        (base / 'busctl').chmod(0o700)
        self.answers = base / 'answers.json'
        self.log = base / 'log'
        self.env = {**os.environ, 'PATH': f'{base}:{os.environ["PATH"]}',
                    'FAKE_BUSCTL_ANSWERS': str(self.answers), 'FAKE_BUSCTL_LOG': str(self.log)}

    def tearDown(self):
        self.temp.cleanup()

    def run_helper(self, answers):
        self.answers.write_text(json.dumps(answers))
        return subprocess.run([sys.executable, '-B', str(SCRIPT)], env=self.env,
                              capture_output=True, text=True, timeout=20)

    def test_reads_every_system_battery_and_skips_other_devices(self):
        answers = {
            MANAGER: {'type': 'ao', 'data': [[LINE, BAT0, MOUSE, BAT1]]},
            prop(LINE, 'Type'): {'type': 'u', 'data': 1},
            prop(MOUSE, 'Type'): {'type': 'u', 'data': 2},
            prop(MOUSE, 'PowerSupply'): {'type': 'b', 'data': False},
            prop(BAT0, 'Type'): {'type': 'u', 'data': 2},
            prop(BAT0, 'PowerSupply'): {'type': 'b', 'data': True},
            prop(BAT0, 'EnergyFull'): {'type': 'd', 'data': 52.5},
            history(BAT0): {'type': 'a(udu)', 'data': [[[300, 79.456, 2], [100, 81, 1], ['x', 1, 2], [200, 80, 4]]]},
            prop(BAT1, 'Type'): {'type': 'u', 'data': 2},
            prop(BAT1, 'PowerSupply'): {'type': 'b', 'data': True},
            prop(BAT1, 'EnergyFull'): {'type': 'd', 'data': 23.0},
            # UPower keeps no history for this one: it answers with an error.
        }
        result = self.run_helper(answers)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), {'batteries': [
            {'path': BAT0, 'energyFull': 52.5, 'history': [[100, 81.0, 1], [200, 80.0, 4], [300, 79.46, 2]]},
            {'path': BAT1, 'energyFull': 23.0, 'history': []},
        ]})
        # Only reads, on the system bus.
        calls = [json.loads(line) for line in self.log.read_text().splitlines()]
        self.assertTrue(all(call[:3] == ['--system', '--no-pager', '--json=short'] for call in calls))
        self.assertTrue(all(call[3] in ('call', 'get-property') for call in calls))
        self.assertEqual({call[7] for call in calls if call[3] == 'call'}, {'EnumerateDevices', 'GetHistory'})

    def test_no_battery(self):
        result = self.run_helper({MANAGER: {'type': 'ao', 'data': [[]]}})
        self.assertEqual((result.returncode, json.loads(result.stdout)), (0, {'batteries': []}))

    def test_without_upower_it_says_so(self):
        result = self.run_helper({})
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, '')
        self.assertIn('Battery history unavailable', result.stderr)


if __name__ == '__main__':
    unittest.main()
