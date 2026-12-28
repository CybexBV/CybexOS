# Software Update is as large as what it says: its window grows and shrinks
# around its middle, in one movement, and keeps the keyboard meanwhile.
# A part of window-motion.nix: it runs in that test's script, with the functions of motion-session.nix.
UPDATE_STATE = "/var/lib/cybexos/status.json"
UPDATE_PARTS = {"schema": 1, "background": 213, "sizeChange": 0, "tools": [],
                "components": [{"id": "kernel", "before": "6.12.55", "after": "6.12.58"}],
                "apps": [{"name": name.lower(), "title": name, "kind": "updated", "before": "1.0", "after": "1.1"}
                         for name in ("Firefox", "GIMP", "Krita")]}
UPDATE_READY = {"state": "ready", "transaction": "a" * 32, "reviewToken": "b" * 64, "scope": "both", "changeKind": "update",
                "installedVersion": "1.0.95", "availableVersion": "1.0.96", "changes": "", "packageChanges": [],
                "highlights": UPDATE_PARTS, "notes": "Settings opens faster. A page is there before you let go.\n\n"
                                                     "Reply to a message where it appears. Codes are large.\n"}
UPDATE_RESTART = {"state": "awaiting-boot", "transaction": "a" * 32, "scope": "both", "changeKind": "update"}


def updates():
    return next((c for c in hypr("clients") if c["title"] == "Software Update"), None)


def told(status):
    """What the updater would have written down."""
    machine.succeed(f"printf %s {shlex.quote(json.dumps(status))} > {UPDATE_STATE}.new && chmod 0644 {UPDATE_STATE}.new"
                    f" && mv {UPDATE_STATE}.new {UPDATE_STATE}")


def settled(taller=None, than=0):
    """Its place, once it has stood still for a moment."""
    def look():
        first = updates()
        time.sleep(0.6)
        second = updates()
        if not first or not second or (first["at"], first["size"]) != (second["at"], second["size"]):
            return None
        height = second["size"][1]
        return second if taller is None or (height > than + 40 if taller else height < than - 40) else None
    found = wait(look, 40, 0.1)
    assert found, (taller, than, updates())
    return found


def middle(window):
    return [window["at"][n] + window["size"][n] / 2 for n in (0, 1)]


lua('''
  function wm.titled(title)
    for _, window in ipairs(hl.get_windows()) do if window.title == title then return window end end
  end
''')
told(UPDATE_RESTART)
ipc("updates", "open")
small = settled()
machine.screenshot("update-restart")
assert small["floating"] and abs(middle(small)[0] - 640) < 2, small

for name, status, taller in (("grows", UPDATE_READY, True), ("shrinks", UPDATE_RESTART, False)):
    before = settled()
    lua(f'wm.sample("update-{name}", 4000, {{ window = wm.titled("Software Update") }})')
    told(status)
    film(f"update-{name}", 70, 0.03)
    rows = samples(f"update-{name}")
    after = settled(taller, before["size"][1])
    machine.screenshot(f"update-{name}")
    heights = [row["h"] for row in rows]
    ways = [b - a for a, b in zip(heights, heights[1:]) if a != b]
    results[f"update-{name}"] = {"from": before["size"], "to": after["size"], "steps": len(ways)}
    machine.log(f"software update: {name}: {results[f'update-{name}']}")
    # One way only, never sideways, and its middle stays where it was.
    assert ways and all((way > 0) == taller or abs(way) < 1 for way in ways), ways
    assert max(abs(row["x"] - rows[0]["x"]) + abs(row["w"] - rows[0]["w"]) for row in rows) < 1, name
    held = [row["y"] + row["h"] / 2 for row in rows]
    assert max(held) - min(held) < 1.5, (name, min(held), max(held))
    assert hypr("activewindow")["title"] == "Software Update", hypr("activewindow")

# A key in the middle of it arrives: Escape closes the window.
told(UPDATE_READY)
assert wait(lambda: updates()["size"][1] > small["size"][1] + 40, 20, 0.02), updates()
machine.send_key("esc")
assert wait(lambda: updates() is None, 5), updates()

# One that was tiled keeps the tile's size, whatever it has to say, and is as
# large as what it says once it floats again.
ipc("updates", "open")
large = settled()
lua('require("workspaces").set_layout(1, "dwindle")')
if not wait(lambda: not updates()["floating"], 3):
    lua(f'require("workspaces").toggle_floating("{large["address"]}")')
assert wait(lambda: not updates()["floating"], 10), updates()
tiled = settled()
told(UPDATE_RESTART)
time.sleep(3)
assert not tiled["floating"] and updates()["size"] == tiled["size"], (tiled, updates())
machine.screenshot("update-tiled")
lua(f'require("workspaces").toggle_floating("{large["address"]}")')
floats = settled(False, tiled["size"][1])
assert near(floats["size"], small["size"], 2), (floats, small)
ipc("updates", "close")
assert wait(lambda: updates() is None, 5), updates()

# Tiled and closed: it opens at its own size again, and still follows what it says.
ipc("updates", "open")
lua(f'require("workspaces").toggle_floating("{settled()["address"]}")')
assert wait(lambda: not updates()["floating"], 10), updates()
ipc("updates", "close")
assert wait(lambda: updates() is None, 5), updates()
ipc("updates", "open")
again = settled()
assert again["floating"] and near(again["size"], small["size"], 2), (again, small)
told(UPDATE_READY)
assert near(settled(True, small["size"][1])["size"], large["size"], 2), (updates(), large)
ipc("updates", "close")
