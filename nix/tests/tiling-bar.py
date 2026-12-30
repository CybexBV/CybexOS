# Minimized windows without a dock go to the clock or to the workspace number on a full bar.
# A part of tiling-motion.nix: it runs in that test's script, with the functions of motion-session.nix.
# Here the shell says where things are, first on the default Island and then on Hug.
reload(alone=False, layout="dwindle")
fresh()
BAR = {"top": 0, "bottom": 34, "right": 250} # the numbers, not the window's title beside them


def place_in_bar(name):
    """Where the bar says that window's workspace is, once it has: its middle."""
    assert wait(lambda: ask(f'wm.icon("{name}")') != "nil", 20), f"the bar never said where {name} would go"
    x, y, w, h = map(float, ask(f'wm.icon("{name}")').split())
    return x + w / 2, y + h / 2, w


def grown(name, spot, end):
    """From when it starts, every sample lies on the way from that number to where the window belongs."""
    rows = samples(name)
    small = min(rows, key=lambda row: row["w"])
    rows = rows[rows.index(small):]
    results[name] = {"from": small, "to": rows[-1]}
    machine.log(f"bar: {name} {results[name]}")
    for row in rows:
        done = (row["w"] - spot[2]) / (end[2] - spot[2])
        assert abs(row["x"] + row["w"] / 2 - (spot[0] + (end[0] + end[2] / 2 - spot[0]) * done)) < 2, (row, spot, end)
        assert abs(row["y"] + row["h"] / 2 - (spot[1] + (end[1] + end[3] / 2 - spot[1]) * done)) < 2, (row, spot, end)
    assert small["w"] < end[2] * 0.9 and near([rows[-1][k] for k in "xywh"], end), (small, rows[-1], end)


with step("the clock is the minimize target on the default Island"):
    start("wm-first")
    spot = place_in_bar("wm-first")
    assert abs(spot[0] - 640) <= 1 and 8 < spot[1] < 28, spot
    dump("bar-island")

fresh()
user(FULL_BAR)
assert wait(lambda: json.loads(ipc("settings", "values"))["barStyle"] == "hug"), "the full bar did not load"

bar_state: dict[str, Any] = {}


def step_bar_minimize():
    start("wm-first")
    start("wm-second")
    time.sleep(1)
    away()
    spot = place_in_bar("wm-second")
    # The chip of workspace 1, after the search button.
    assert 30 < spot[0] < 70 and 8 < spot[1] < 28, spot
    first, second = box("wm-first"), box("wm-second")
    empty = dump("bar-empty")
    bar_state.update(spot=spot, first=first, second=second, empty=empty)
    combo("meta_l", "ctrl", "alt", "m")
    assert wait(lambda: client("wm-second")["workspace"]["name"] == "special:cybexos-minimized", 4), client("wm-second")
    time.sleep(1.2)
    one = dump("bar-one")
    # Filmed from its first moment.
    lua('require("workspaces").restore_last(1)')
    time.sleep(1.2)
    assert box("wm-second") == second and differs(empty, dump("bar-none"), **BAR) == 0, (box("wm-second"), second)
    lua('wm.later(60, function() require("workspaces").minimize(wm.window("wm-second").address); wm.flying = hl.plugin.hyprbars.flight() end)')
    film("bar-put", 44, 0.018)
    assert ask("wm.flying") == "1", "no picture flew"
    time.sleep(0.5)
    assert differs(empty, dump("bar-one-more"), **BAR) == differs(empty, one, **BAR) > 4, "no dot"
    lua('require("workspaces").minimize(wm.window("wm-first").address)')
    time.sleep(1.2)
    two = dump("bar-two")
    assert differs(one, two, **BAR) > 2, "no second dot"


filmed_step("a minimized window goes into its number in the bar, and comes back out of it", step_bar_minimize, reset=fresh)


def reset_bar_restore():
    fresh()
    start("wm-first")
    start("wm-second")
    time.sleep(1)
    away()
    bar_state["spot"] = place_in_bar("wm-second")
    bar_state["first"], bar_state["second"] = box("wm-first"), box("wm-second")
    bar_state["empty"] = dump("bar-empty")
    lua('require("workspaces").minimize(wm.window("wm-second").address)')
    assert wait(lambda: client("wm-second")["workspace"]["name"] == "special:cybexos-minimized", 4), client("wm-second")
    time.sleep(1.2)
    lua('require("workspaces").minimize(wm.window("wm-first").address)')
    assert wait(lambda: client("wm-first")["workspace"]["name"] == "special:cybexos-minimized", 4), client("wm-first")
    time.sleep(1.2)


def step_bar_restore():
    spot, first, second, empty = bar_state["spot"], bar_state["first"], bar_state["second"], bar_state["empty"]
    move(spot[0], spot[1], 0.8)
    button(True)
    button(False)
    assert wait(lambda: client("wm-first")["workspace"].get("id") == 1, 4), client("wm-first")
    assert client("wm-second")["workspace"].get("id") != 1
    time.sleep(1)
    # The pointer is still there.
    lua('wm.sample("bar-back", 1500, { window = wm.window("wm-second") })')
    button(True)
    button(False)
    film("bar-back", 40, 0.02)
    grown("bar-back", spot, box("wm-second"))
    away(1)
    assert sorted((box("wm-first"), box("wm-second"))) == sorted((first, second)), (box("wm-first"), box("wm-second"))
    assert differs(empty, dump("bar-end"), **BAR) == 0, "the bar is not as it was"


filmed_step("a click on the number brings back the last one, and the next click the other", step_bar_restore, reset=reset_bar_restore)

with step("the dots of another workspace, and none of it with Reduce motion"):
    try:
        lua('require("workspaces").minimize(wm.window("wm-second").address); require("workspaces").focus_id(2)')
        time.sleep(1.2)
        dump("bar-elsewhere")
        lua('require("workspaces").focus_id(1); cybexos_reduced_motion(true)')
        lua('require("workspaces").restore_last(); require("workspaces").minimize(wm.window("wm-second").address); wm.flying = hl.plugin.hyprbars.flight()')
        assert ask("wm.flying") == "0"
        lua('require("workspaces").restore_last()')
        assert client("wm-second")["workspace"].get("id") == 1
    finally:
        lua('require("workspaces").focus_id(1); cybexos_reduced_motion(false)')
fresh()
