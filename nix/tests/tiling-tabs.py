# The tabs of a window group.
# A part of tiling-motion.nix: it runs in that test's script, with the functions of motion-session.nix.
fresh()
lua('''
  local function row(class)
    local t = hl.plugin.hyprbars.tabs({ window = wm.window(class) })
    return t and ("%d %d %.4f %.3f %.2f %.2f %.2f %.2f %.3f %.3f %.3f %.2f"):format(t.count, t.current, t.mark, t.lit, t.x, t.y, t.w, t.h, t.shift, t.fade, t.under,
      hl.plugin.hyprbars.motion({ window = wm.window(class) }).at)
  end
  wm.tabs = row
  -- What the tabs of that window's group do in the next `ms` milliseconds, after `action`.
  function wm.tabbing(name, ms, class, action)
    local rows = {}
    wm.rows[name] = nil
    local function look() rows[#rows + 1] = row(class) end
    look(); action(); look()
    local timer = hl.timer(look, { type = "repeat", timeout = 4 })
    wm.timers[#wm.timers + 1] = timer
    wm.later(ms, function() timer:set_enabled(false); wm.rows[name] = table.concat(rows, "\\n") end)
  end
''')
TAB = ("count", "current", "mark", "lit", "x", "y", "w", "h", "shift", "fade", "under", "at")


def tabs(name="wm-third"):
    answer = ask(f'wm.tabs("{name}")')
    return None if answer == "nil" else dict(zip(TAB, map(float, answer.split())))


def rested():
    """The mark on the tab in front, and that one's window alone."""
    now = tabs()
    return now["mark"] == now["current"] and now["shift"] == 0 and now["under"] == 0


def tabbed(name):
    assert wait(lambda: ask(f'wm.rows["{name}"] ~= nil') == "true", 8), name
    rows = [dict(zip(TAB, map(float, line.split()))) for line in ask(f'wm.rows["{name}"]').splitlines()]
    (out / f"{name}.json").write_text(json.dumps(rows))
    return rows


def front():
    return next(c["class"] for c in hypr("clients") if c["address"] == hypr("activewindow")["address"])


with step("a group has one mark, on the tab in front"):
    start("wm-first")
    start("wm-second")
    lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-second") })); hl.dispatch(hl.dsp.group.toggle())')
    time.sleep(0.5)
    start("wm-third")
    start("wm-flown")
    time.sleep(0.8)
    now = tabs()
    assert now and (now["count"], now["current"], now["mark"], now["lit"], now["shift"]) == (3, 2, 2, 1, 0), (now, hypr("clients"))
    left, top, wide, high = box("wm-flown")
    machine.log(f"tabs: {now}, window {box('wm-flown')}")
    # Three as wide as the window, with the gaps between them; the mark on the last.
    assert abs(now["x"] + now["w"] - (left + wide)) < 2 and abs(now["w"] - (wide - 8) / 3) < 2 and top - 40 < now["y"] < top - 20, now

def bring_tab(name):
    lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-third") }))')
    for _ in range(4):
        if front() == name:
            break
        lua('hl.dispatch(hl.dsp.group.next())')
        time.sleep(0.5)
    assert wait(rested, 4) and front() == name, (front(), tabs())
    away(0.5)


tabs_second: Path = out / "tabs-second.ppm"


def step_tabs_glide():
    global tabs_second
    dump("tabs-third")
    # Once to warm up: the processor that draws here takes its time over every shader it sees for the first time.
    lua('wm.tabbing("tabs-cold", 600, "wm-third", function() hl.dispatch(hl.dsp.group.prev()) end)')
    cold = tabbed("tabs-cold")
    lua('hl.dispatch(hl.dsp.group.next())')
    time.sleep(1)
    lua('wm.later(60, function() wm.tabbing("tabs-next", 900, "wm-third", function() hl.dispatch(hl.dsp.group.prev()) end) end)')
    film("tabs-next", 34, 0.02)
    rows = tabbed("tabs-next")
    away()
    tabs_second = dump("tabs-second")
    moving = [r for r in rows if 1.02 < r["mark"] < 1.98]
    results["tabs-next"] = {"first": rows[1], "last": rows[-1], "steps between": len(moving), "faintest old": min((r["under"] for r in rows if r["fade"] < 0.99), default=1),
                            "first frame, ms": [round(r[2]["at"] - r[1]["at"]) for r in (cold, rows)]}
    machine.log(f"tabs: {results['tabs-next']}")
    assert near([rows[-1][k] for k in ("mark", "shift", "under")], [1, 0, 0], 0.5) and front() == "wm-third", rows[-1]
    assert wait(rested, 4), tabs()
    # From the left, where its tab is; until it covers the old window that one is whole.
    assert rows[1]["shift"] < -20 and max(r["shift"] for r in rows) < 1, rows[:4]
    assert all(r["under"] > 0.999 for r in rows[2:] if r["fade"] < 0.99), rows[:12]
    # The wallpaper is light there; it never shines through.
    left, top, wide, high = box("wm-third")
    spot = (left + 60, top + high - 200, wide - 120, 120)
    lights = {path.name: light(path, *spot) for path in sorted(out.glob("tabs-next-*.ppm"))}
    settled = max(light(out / "tabs-third.ppm", *spot), light(tabs_second, *spot))
    results["tabs-light"] = {"settled": round(settled, 1), "brightest": round(max(lights.values()), 1)}
    machine.log(f"tabs: {results['tabs-light']}")
    assert max(lights.values()) < settled + 3, lights


filmed_step("the mark glides, and the new window covers the old one before that goes", step_tabs_glide, reset=lambda: bring_tab("wm-flown"))


def step_tabs_click():
    now = tabs()
    move(now["x"] - now["w"] / 2, now["y"] + now["h"] / 2, 0.3)
    button(True)
    button(False)
    film("tabs-click", 20, 0.02)
    assert wait(lambda: front() == "wm-second", 3) and wait(lambda: tabs()["mark"] == 0, 3), (front(), tabs())
    lua('hl.dispatch(hl.dsp.group.prev())')
    assert wait(lambda: front() == "wm-flown", 3) and wait(lambda: tabs()["mark"] == 2, 3), (front(), tabs())
    away(0.1)


filmed_step("a click on a tab goes there, and back round the end", step_tabs_click, reset=lambda: bring_tab("wm-third"))

with step("the mark goes out when the group isn't in use"):
    lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-first") }))')
    assert wait(lambda: tabs()["lit"] == 0, 3), tabs()
    dump("tabs-unused")
    lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-flown") }))')
    assert wait(lambda: tabs()["lit"] == 1, 3), tabs()


def step_tabs_quick():
    for _ in range(3):
        lua('hl.dispatch(hl.dsp.group.next()); wm.later(40, function() hl.dispatch(hl.dsp.group.next()) end); wm.later(90, function() hl.dispatch(hl.dsp.group.prev()) end)')
        time.sleep(0.4)
        assert wait(rested, 4), tabs()
    # Left with the group's third tab, as before: the same picture.
    while front() != "wm-third":
        lua('hl.dispatch(hl.dsp.group.next())')
        time.sleep(0.9)
    away()
    assert differs(tabs_second, dump("tabs-again")) < NOISE, "it doesn't look as it did"


filmed_step("quickly on and back it ends right, with one window there", step_tabs_quick, reset=lambda: bring_tab("wm-flown"))


def reset_tabs_reduced():
    lua('cybexos_reduced_motion(false)')
    bring_tab("wm-third")


def step_tabs_reduced():
    try:
        lua('cybexos_reduced_motion(true); hl.dispatch(hl.dsp.group.prev())')
        now = tabs()
        assert (now["mark"], now["current"], now["shift"], now["fade"]) == (0, 0, 0, 1), now
        lua('hl.dispatch(hl.dsp.group.next()); cybexos_reduced_motion(false)')
        away(0.6)
        assert differs(tabs_second, dump("tabs-still")) < NOISE, "it looks different without movement"
    finally:
        lua('cybexos_reduced_motion(false)')


filmed_step("without movement it is the same row", step_tabs_reduced, reset=reset_tabs_reduced)

with step("it survives a tab that closes, and a plugin that goes, halfway"):
    lua('hl.dispatch(hl.dsp.group.next()); hl.dispatch(hl.dsp.window.close({ window = wm.window("wm-flown") }))')
    assert wait(lambda: client("wm-flown") is None, 10)
    alive("closing a tab that slides in")
    assert wait(rested, 4) and tabs()["count"] == 2, tabs()
    lua('hl.dispatch(hl.dsp.group.next())')
    user(f"hyprctl -i 0 plugin unload {PLUGIN}")
    alive("unloading while a tab slides in")
    dump("tabs-hyprlands-own")
    lua('hl.dispatch(hl.dsp.group.next())')
    user(f"hyprctl -i 0 plugin load {PLUGIN}")
    load(layout="dwindle")
    assert hypr("clients") and len(client("wm-third")["grouped"]) == 2, hypr("clients")
fresh()
