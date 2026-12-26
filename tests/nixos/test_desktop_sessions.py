"""Desktop sessions persist app IDs and geometry, never recorded commands."""
import importlib.machinery
import importlib.util
import json
import socket
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch, Mock

SCRIPT = Path(__file__).resolve().parents[2] / "assets/scripts/cybexos-sessions"
loader = importlib.machinery.SourceFileLoader("sessions", str(SCRIPT))
sessions = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
loader.exec_module(sessions)


def client(app, address, workspace=1):
    return {"class": app, "initialClass": app, "address": address, "pid": 42, "mapped": True,
            "workspace": {"id": workspace, "name": str(workspace)}, "focusHistoryID": 0,
            "title": "Private document", "monitor": 1, "at": [110, 40], "size": [400, 300],
            "fullscreen": 0, "floating": True}


class DesktopSessions(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        folder = Path(temp.name)
        self.state = folder / "cybexos/sessions.json"
        snapshot = folder / "workspaces.json"
        snapshot.write_text(json.dumps({"workspaces": [{"id": 1, "layout": "floating"}]}))
        self.terminal = Mock()
        self.terminal.get_display_name.return_value = "Kitty"
        self.terminal.get_executable.return_value = "kitty"
        self.terminal.get_commandline.return_value = "kitty"
        self.terminal.get_string.return_value = None
        self.terminal.get_boolean.return_value = False
        self.entries = {"kitty.desktop": self.terminal}
        self.lookup = {"kitty": "kitty.desktop"}
        self.windows = [client("kitty", "0xa"), client("org.quickshell", "0xb")]
        self.cwd = folder / "a; touch file"
        self.cwd.mkdir()
        self.calls = []
        self.popen = Mock()
        changes = patch.multiple(sessions, STATE=self.state, SNAPSHOT=snapshot, hypr=self.hypr,
            apps=lambda: (self.entries, self.lookup), terminal_folders=lambda *_: {"": str(self.cwd)})
        changes.start()
        self.addCleanup(changes.stop)
        process = patch.object(sessions.subprocess, "Popen", self.popen)
        process.start()
        self.addCleanup(process.stop)

    def hypr(self, mode, command):
        if mode == "eval":
            self.calls.append(command)
        elif command == "clients":
            return self.windows
        elif command == "monitors":
            return [dict(id=1, name="DP-1", x=100, y=0, width=1280, height=1640, scale=2,
                         transform=1, reserved=[10, 40, 10, 0], activeWorkspace={"id": 1})]
        else:
            self.fail(command)

    def test_lifecycle_and_privacy(self):
        self.assertEqual(sessions.run(["list"])["sessions"], [])
        reply = sessions.run(["save", "--", "-My desk"])
        self.assertEqual(reply["skipped"], 0)
        info = reply["sessions"][0]
        self.assertEqual((info["windows"], info["workspaces"], info["apps"]), (1, 1, ["Kitty"]))
        self.assertNotIn("Private document", self.state.read_text())
        self.assertNotIn("0xa", self.state.read_text())
        self.assertEqual(self.state.stat().st_mode & 0o777, 0o600)
        self.assertEqual(self.state.parent.stat().st_mode & 0o777, 0o700)
        with self.assertRaises(sessions.SessionError):
            sessions.run(["save", "-My desk"])
        sessions.run(["startup", "-My desk"])
        self.windows.append(client("kitty", "0xc", 2))
        reply = sessions.run(["replace", "-My desk"])
        self.assertEqual(reply["startup"], "-My desk")
        self.assertEqual(reply["sessions"][0]["workspaces"], 2)
        reply = sessions.run(["remove", "-My desk"])
        self.assertEqual((reply["startup"], reply["sessions"]), ("", []))
        self.calls.clear()
        sessions.run(["startup-restore"])
        self.assertFalse(self.calls)

    def test_one_launch_per_missing_window_and_scaled_geometry(self):
        self.windows.append(client("kitty", "0x2", 2))
        sessions.run(["save", "Work"])
        sessions.run(["startup", "Work"])
        self.windows.pop()
        self.popen.side_effect = lambda *a, **k: self.windows.append(client("kitty", "0x3"))
        with patch.object(sessions.time, "sleep"), patch.object(sessions.subprocess, "run") as probe:
            probe.side_effect = [Mock(returncode=1), Mock(returncode=0)]
            result = sessions.run(["startup-restore"])
            self.assertEqual(probe.call_count, 2)
        self.assertEqual((result["launched"], result["reused"], result["skipped"]), (1, 1, 0))
        self.assertEqual(self.popen.call_args.args[0],
                         ["cybexos-launch", "cybexos-kitty-window", "--directory", str(self.cwd)])
        self.assertNotIn(str(self.cwd), "".join(self.calls))
        self.assertTrue(any('place_saved("0xa",1,"DP-1","floating",true,0,0,0.0,0.0,0.5,0.5,true)' in c
                            for c in self.calls))
        self.assertTrue(any('place_saved("0x3",2' in c for c in self.calls))
        self.assertEqual(sessions.run(["restore", "Work"])["reused"], 2)
        self.popen.assert_called_once()

    def test_launch_uses_current_desktop_entry_and_missing_directory_fallback(self):
        sessions.run(["save", "Desk"])
        self.cwd.rmdir()
        self.windows.clear()
        self.terminal.get_filename.return_value = "/installed/kitty.desktop"
        self.terminal.get_commandline.return_value = "kitty --class work"
        self.popen.side_effect = lambda *a, **k: self.windows.append(client("kitty", "0x4"))
        with patch.object(sessions.time, "sleep"):
            self.assertEqual(sessions.run(["restore", "Desk"])["launched"], 1)
        self.assertEqual(self.popen.call_args.args[0], ["cybexos-launch", "gio", "launch", "/installed/kitty.desktop"])

    def test_restore_respects_custom_kitty_and_other_terminals(self):
        row = dict(desktop="kitty.desktop", cwd=str(self.cwd))
        self.terminal.get_filename.return_value = "/installed/kitty.desktop"
        for command, path in (("kitty --class work", None), ("kitty", "/personal")):
            self.terminal.get_commandline.return_value = command
            self.terminal.get_string.return_value = path
            sessions.launch(row, self.terminal)
            self.assertEqual(self.popen.call_args.args[0],
                             ["cybexos-launch", "gio", "launch", "/installed/kitty.desktop"])
        self.terminal.get_executable.return_value = "foot"
        sessions.launch(dict(row, desktop="foot.desktop"), self.terminal)
        self.assertEqual(self.popen.call_args.args[0],
                         ["cybexos-launch", "foot", "--working-directory", str(self.cwd)])

    def test_shared_kitty_matches_per_window_without_recording_tags(self):
        self.windows[0]["xdgTag"] = "cybexos-a"
        self.windows.append(dict(client("kitty", "0xc", 2), xdgTag="cybexos-b"))
        with patch.object(sessions, "terminal_folders", return_value={
                "cybexos-a": str(self.cwd), "cybexos-b": str(self.cwd.parent)}) as folders:
            sessions.run(["save", "Desk"])
            folders.assert_called_once_with(42, True)
            self.assertNotIn("cybexos-a", self.state.read_text())
            rows = json.loads(self.state.read_text())["sessions"]["Desk"]["windows"]
            self.assertEqual({r["workspace"]: r["cwd"] for r in rows}, {1: str(self.cwd), 2: str(self.cwd.parent)})
            self.windows.pop()
            self.popen.side_effect = lambda *a, **k: self.windows.append(dict(client("kitty", "0x4"), xdgTag="cybexos-b"))
            result = sessions.run(["restore", "Desk"])
            self.assertEqual((result["launched"], result["reused"]), (1, 1))
            self.assertEqual(self.popen.call_args.args[0],
                             ["cybexos-launch", "cybexos-kitty-window", "--directory", str(self.cwd.parent)])

    def test_no_launch_from_damaged_state(self):
        sessions.run(["save", "Desk"])
        doc = json.loads(self.state.read_text())
        window = doc["sessions"]["Desk"]["windows"][0]
        for field in ("monitor", "layout", "workspace", "box", "desktop"):
            bad = '");error("unsafe") --' if field != "desktop" else "/tmp/other.desktop"
            window[field], old = bad, window[field]
            raw = json.dumps(doc)
            self.state.write_text(raw)
            self.calls.clear()
            with self.assertRaises(sessions.SessionError):
                sessions.run(["restore", "Desk"])
            self.assertFalse(self.calls)
            self.assertEqual(self.state.read_text(), raw)
            window[field] = old
        self.popen.assert_not_called()

    def test_skips_unsupported_and_uninstalled(self):
        self.windows.extend([client("unknown", "0x3"), client("kitty", "0x4", -1)])
        self.assertEqual(sessions.run(["save", "Desk"])["skipped"], 1)
        self.entries.clear()
        result = sessions.run(["restore", "Desk"])
        self.assertEqual(result["skipped"], 1)
        self.assertIn("no longer available", result["message"])
        self.popen.assert_not_called()

    def test_ready_windows_are_placed_while_another_app_is_still_missing(self):
        self.windows.extend([dict(client("notes", "0xc"), focusHistoryID=1),
                             dict(client("slow", "0xd", 2), focusHistoryID=2)])
        for name in ("notes", "slow"):
            self.lookup[name] = name + ".desktop"
            self.entries[name + ".desktop"] = self.terminal
        sessions.run(["save", "Desk"])
        self.windows = [self.windows[-2]]
        self.calls.clear()
        launched = []
        clock = [0.0]

        def wake(events, remaining):
            if clock[0] == 0:
                self.assertEqual(launched, [1, 2])
                self.assertTrue(any('place_saved("0xc",1' in c for c in self.calls))
                clock[0] = 0.075
                self.windows.append(client("kitty", "0xe"))
            else:
                self.assertTrue(any('place_saved("0xe",1' in c for c in self.calls))
                self.assertIn('require("workspaces").activate("0xe")', self.calls)
                clock[0] += remaining

        with patch.object(sessions, "launch", side_effect=lambda row, _: launched.append(row["workspace"])), \
                patch.object(sessions.time, "monotonic", side_effect=lambda: clock[0]), \
                patch.object(sessions, "wait_for_window", side_effect=wake):
            result = sessions.run(["restore", "Desk"])
        self.assertEqual(clock[0], 22)
        self.assertEqual((result["placed"], result["reused"], result["launched"], result["skipped"]), (2, 1, 1, 1))
        self.assertEqual(sum("place_saved" in c for c in self.calls), 2)
        self.assertEqual(sum("activate" in c for c in self.calls), 1)

    def test_window_event_wakes_restore_and_disconnect_falls_back_to_polling(self):
        reader, writer = socket.socketpair()
        with reader, writer, patch.object(sessions.time, "sleep") as sleep:
            writer.sendall(b"openwindow>>abcd,1,kitty,ignored\n")
            sessions.wait_for_window(reader, 5)
            sleep.assert_not_called()
            writer.close()
            sessions.wait_for_window(reader, 5)
            self.assertEqual(reader.fileno(), -1)
            sessions.wait_for_window(reader, 0.1)
            sleep.assert_called_once_with(0.1)

    def test_unresponsive_apps_share_deadline(self):
        self.windows.append(client("kitty", "0x4"))
        sessions.run(["save", "Desk"])
        self.windows.clear()
        with patch.object(sessions.time, "monotonic", side_effect=[0, 1, 23]), patch.object(sessions.time, "sleep"):
            result = sessions.run(["restore", "Desk"])
        self.assertEqual(result["skipped"], 2)
        self.assertEqual(len(result["reasons"]), 1)


if __name__ == "__main__":
    unittest.main()
