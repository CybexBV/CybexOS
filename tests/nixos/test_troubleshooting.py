"""Ask Cybex's bounded local troubleshooting history and measurements."""

import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "desktop/assistant"))
from cybexos_assistant import troubleshooting as support
from cybexos_assistant.history import MONTH_MS

REPORT = {"checks": [{"id": "hardware-support", "facts": {
    "release": {"version": "1.0.50", "owner": "secret"}, "kernel": "6.18.1",
    "nixpkgs": {"rev": "b" * 40}, "configuration": {"detail": "secret"}}}]}


class Troubleshooting(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.settings = {"glassEnabled": True, "other": "secret"}
        self.book = support.Notebook(self.root / "checks.json", lambda: self.settings)
        self.clock = patch.object(support, "now_ms", return_value=2 * MONTH_MS).start()
        self.addCleanup(patch.stopall)

    def heat(self, temp, busy=80, status=None):
        self.clock.return_value += 1000
        readings = {"cpuBusyPercent": busy}
        if temp is not None:
            readings["cpuC"] = temp
        return support.snapshot("heat", REPORT, self.settings, status or {}, readings)

    def test_cpu_uses_deltas_and_only_cpu_sensors(self):
        stat = self.root / "stat"
        stat.write_text("cpu  100 0 0 200 30 0 0 0 0 0\n")
        for index, (chip, temp) in enumerate((("coretemp", "61000"), ("k10temp", "80000"),
                                               ("nvme", "95000"), ("coretemp", "bad"))):
            path = self.root / f"hwmon{index}"
            path.mkdir()
            (path / "name").write_text(chip)
            (path / "temp1_input").write_text(temp)
        with patch.object(support.time, "sleep", side_effect=lambda _: stat.write_text("cpu  140 0 0 250 40 0 0 0 0 0")):
            self.assertEqual(support.heat(self.root, stat), {"cpuC": 80, "cpuBusyPercent": 40})
        with patch.object(support.time, "sleep"):
            self.assertEqual(support.heat(self.root / "missing", stat), {})

    def test_comparison_respects_undo_and_filters_what_goes_to_the_provider(self):
        healthy = self.heat(53)
        self.assertIsNone(self.book.compare("heat", healthy)["lastHealthy"])
        self.settings.update(glassEnabled=False, reducedMotion=True)
        changed = dict(kind="setting", at=healthy["atMs"] + 100, question="secret", state="applied",
                       key="glassEnabled", after=False)
        entries = [changed, dict(changed, key="reducedMotion", after=True, state="undone"),
                   dict(changed, key="other", after="secret")]
        now = self.heat(88, status={"state": "done", "finishedAt": 2000, "phase": "secret"})
        result = self.book.compare("heat", now, entries=entries)
        self.assertEqual(result["lastHealthy"], healthy)
        self.assertEqual(result["recentAssistantSettingChangesMs"], {"glassEnabled": changed["at"]})
        self.assertIn("glassEnabled", result["changedSinceHealthy"])
        self.assertEqual(result["now"]["packages"], "b" * 12)
        self.assertEqual(result["now"]["updateFinishedMs"], 2000000)
        self.assertEqual(set(result["possibleTrials"]), {"pause-work", "saver", "undo"})
        self.assertNotIn("secret", json.dumps(result))
        self.assertNotIn("secret", self.book.path.read_text())
        self.assertFalse(support.recent_settings([changed], healthy, None))
        self.assertFalse(support.recent_settings([changed], now, now))

    def test_power_profile_comparison_excludes_unknown_values_and_trials_already_in_use(self):
        with patch.object(support, "heat", side_effect=lambda: {"cpuC": 84, "cpuBusyPercent": 76}), \
                patch.object(support.subprocess, "check_output", side_effect=["power-saver\n", "secret", FileNotFoundError]):
            self.book.compare("heat", dict(self.heat(53), powerProfile="balanced"))
            current = support.snapshot("heat", REPORT, self.settings, {}, support.heat_check())
            result = self.book.compare("heat", current)
            self.assertIn("powerProfile", result["changedSinceHealthy"])
            self.assertNotIn("saver", result["possibleTrials"])
            self.assertNotIn("powerProfile", support.heat_check())
            self.assertNotIn("powerProfile", support.heat_check())
        self.assertNotIn("powerProfile", support.clean("heat", dict(current, powerProfile="secret")))
        self.assertNotIn("powerProfile", support.clean("audio", current))

    def test_relative_rise_does_not_replace_baseline_and_only_finished_updates_count(self):
        healthy = self.heat(47)
        self.book.compare("heat", healthy)
        for state in ("failed", "done"):
            status = {"state": state, "finishedAt": (healthy["atMs"] + 500) / 1000}
            reply = self.book.compare("heat", self.heat(68, status=status))
            self.assertEqual(reply["lastHealthy"], healthy)
            self.assertEqual(reply["now"]["state"], "suggestion")
            self.assertEqual(reply.get("updateSinceHealthy", False), state == "done")

    def test_only_a_measured_recovery_replaces_the_reference_and_records_the_trial(self):
        normal = self.heat(50)
        self.book.compare("heat", normal)
        self.book.compare("heat", self.heat(90))
        failed = self.book.compare("heat", self.heat(83), "saver")
        self.assertEqual(failed["verification"], "still flagged")
        missing = self.book.compare("heat", self.heat(None), "saver")
        self.assertEqual(missing["verification"], "inconclusive")
        self.assertEqual(missing["lastHealthy"], normal)
        hot = self.heat(86)
        self.book.compare("heat", hot)
        recovered = self.heat(54)
        result = self.book.compare("heat", recovered, "pause-work")
        self.assertEqual(result["beforeRepair"], hot)
        self.assertEqual(result["verification"], "check recovered")
        book = support.Notebook(self.book.path, lambda: self.settings)
        book.load()
        again = book.compare("heat", self.heat(81, busy=2))
        self.assertEqual(again["lastHealthy"], recovered)
        self.assertEqual(again["previousRecovery"], dict(recovered, repair="pause-work"))
        self.assertEqual(list(again["possibleTrials"]), ["saver"])

    def test_stale_results_do_not_verify_and_session_mode_removes_the_disk_copy(self):
        self.book.compare("heat", self.heat(95))
        self.clock.return_value += 3600000
        reply = self.book.compare("heat", self.heat(54), "saver")
        self.assertEqual(reply["verification"], "inconclusive")
        self.clock.return_value += MONTH_MS + 1
        self.book.enforce()
        self.assertFalse(self.book.records)
        self.assertFalse(self.book.path.exists())
        self.book.compare("heat", self.heat(55))
        self.settings["assistantHistory"] = "session"
        self.book.enforce()
        self.assertFalse(self.book.path.exists())
        self.assertIsNotNone(self.book.compare("heat", self.heat(81))["lastHealthy"])
        self.assertFalse(self.book.path.exists())

    def test_doctor_topics_and_reloaded_data_are_allowlisted(self):
        cases = [
            ("audio", {"soundCards": 1, "outputs": ["secret"]}, {"soundCards": 1, "outputs": 1}),
            ("storage", {"filesystems": [{"mount": "secret", "freeBytes": 12 * 2**30}]}, {"leastFreeGiB": 12}),
            ("desktop", {"hyprland": {"configErrors": ["secret"]}, "shell": {"safeMode": False}},
             {"configErrors": 1, "safeMode": False}),
            ("services", {"system": ["secret"], "user": []}, {"failedSystem": 1, "failedUser": 0}),
        ]
        for topic, facts, expected in cases:
            report = {"checks": [{"id": topic, "state": "problem", "facts": facts}]}
            sample = support.snapshot(topic, report, {}, {}, {})
            self.assertEqual(sample, dict(expected, state="problem", atMs=self.clock.return_value))
            self.book.path.write_text(json.dumps({topic: {"last": dict(sample, repair="secret", name="secret",
                                                                       kernel="secret", glassEnabled="secret")}}))
            self.book.load()
            self.assertEqual(self.book.records[topic]["last"], sample)
            self.assertNotIn("secret", self.book.path.read_text())


if __name__ == "__main__":
    unittest.main()
