# Four fingers on a touchpad pull the row of the Scrolling layout along.
# A part of tiling-motion.nix: it runs in that test's script, with the functions of motion-session.nix.
fresh("scrolling")
ROW = ("wm-first", "wm-second", "wm-third", "wm-flown")


def fingers(*steps):
    """They come down a second and a half later; the unit is gone once they are done."""
    machine.wait_until_fails("systemctl is-active cxo-fingers", timeout=20)
    machine.succeed("modprobe uinput; systemd-run --quiet --collect --unit=cxo-fingers " + FINGERS + " " + " ".join(map(str, steps)))


def lifted():
    machine.wait_until_fails("systemctl is-active cxo-fingers", timeout=20)
    time.sleep(0.8)


def lefts():
    return [box(name)[0] for name in ROW]


def focused():
    return next((c["class"] for c in hypr("clients") if c["address"] == hypr("activewindow").get("address")), "")


def swiped(name, *steps, filmed=False):
    """Swipes with four fingers; from the first movement on, every 4 ms, where the first window was drawn and
    where it belonged."""
    lua('''
      wm.rows["NAME"] = nil
      local rows, started = {}, false
      local rest = wm.window("wm-first").at.x
      local timer
      timer = hl.timer(function()
        local m, goal = hl.plugin.hyprbars.motion({ window = wm.window("wm-first") }), wm.window("wm-first").at.x
        if goal ~= rest or math.abs(m.x - rest) > 0.5 then started = true end
        if started then rows[#rows + 1] = ("%.2f %.2f %.2f"):format(m.at, m.x, goal) end
        if #rows > 420 then timer:set_enabled(false); wm.rows["NAME"] = table.concat(rows, "\\n") end
      end, { type = "repeat", timeout = 4 })
      wm.timers[#wm.timers + 1] = timer
    '''.replace("NAME", name))
    fingers(4, *steps)
    if filmed:
        time.sleep(1.9)
        film(name, 60, 0.025)
    assert wait(lambda: ask(f'wm.rows["{name}"] ~= nil') == "true", 12), "the row never moved"
    rows = [tuple(map(float, line.split())) for line in ask(f'wm.rows["{name}"]').splitlines()]
    (out / f"{name}.json").write_text(json.dumps(rows))
    lifted()
    return rows


with step("the row stays under four fingers, and glides on to the next window"):
    for name in ROW:
        start(name)
    lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-first") }))')
    time.sleep(1.2)
    start_of_row = lefts()
    wide = start_of_row[1] - start_of_row[0]
    machine.log(f"fingers: the row {start_of_row}, {wide} from one to the next")
    rows = swiped("fingers-on", "left", 22, 260, "lift", "wait", 500, filmed=True)
    # While they pull, it is drawn where it was put: nothing trails behind.
    pulled = [r for r in rows if 20 < start_of_row[0] - r[1] < wide * 0.25]
    behind = max((abs(r[1] - r[2]) for r in pulled), default=None)
    results["fingers-on"] = {"before": start_of_row, "after": lefts(), "behind": behind, "farthest": min(r[1] for r in rows)}
    machine.log(f"fingers: {results['fingers-on']}")
    assert behind is not None and behind < 30, rows[:60]
    # On by one, with whole windows in view, and the focus on the nearest of them.
    assert lefts() == [x - wide for x in start_of_row] and focused() == "wm-second", (lefts(), focused())
    # It never stops and starts again: from the pull into the glide it only slows down at the end.
    # Until it is there: its spring settles within a pixel after that, and on a
    # busy host sixty of its fewer frames reached into it (2026-12-24).
    there = next(i for i, r in enumerate(rows) if abs(r[1] - (start_of_row[0] - wide)) < 1)
    steps = [a[1] - b[1] for a, b in zip(rows[:there], rows[8:there])][:60]
    assert len(steps) > 8 and min(steps) > 0, steps

with step("a flick goes on however short it is, and a small pull goes back"):
    here = lefts()
    swiped("fingers-flick", "left", 7, 60, "lift", "wait", 500)
    assert lefts() == [x - wide for x in here] and focused() == "wm-third", (here, lefts(), focused())
    here = lefts()
    swiped("fingers-little", "right", 6, 200, "rest", 250, "lift", "wait", 500)
    assert lefts() == here and focused() == "wm-third", (here, lefts(), focused())

with step("past its end it gives way less and less, and comes back"):
    here = lefts()
    rows = swiped("fingers-end", "left", 40, 400, "rest", 300, "lift", "wait", 500, filmed=True)
    past = here[0] - min(r[1] for r in rows)
    results["fingers-end"] = {"past": past}
    machine.log(f"fingers: {results['fingers-end']}")
    assert 60 < past < 40 * 9 * 0.55, (past, rows[:60])
    assert lefts() == here and abs(rows[-1][1] - here[0]) < 1 and focused() == "wm-third", (here, rows[-1], focused())

with step("the other way too, to its beginning"):
    swiped("fingers-back", "right", 45, 260, "lift", "wait", 700)
    # The focus stays with a window that is still whole.
    assert lefts() == [x + wide for x in here] and focused() == "wm-third", (here, lefts(), focused())
    swiped("fingers-begin", "right", 45, 260, "lift", "wait", 700)
    assert lefts() == start_of_row and focused() == "wm-second", (start_of_row, lefts(), focused())

with step("a window that fills the screen is in the row as well"):
    lua('hl.dispatch(hl.dsp.window.fullscreen_state({ internal = 2, client = 2, action = "set", window = wm.window("wm-second") }))')
    time.sleep(0.8)
    whole = box("wm-second")
    assert whole == [0, 0, 1280, 800], whole
    fingers(4, "right", 30, 220, "rest", 2500, "lift", "wait", 400)
    assert wait(lambda: box("wm-second")[0] > 200, 6), box("wm-second")
    time.sleep(0.4)
    shown_at = float(ask('hl.plugin.hyprbars.motion({ window = wm.window("wm-second") }).x'))
    assert box("wm-second")[0] == shown_at > 200, (box("wm-second"), shown_at)
    lifted()
    assert box("wm-second") == whole and focused() == "wm-second", (box("wm-second"), focused())
    # Far enough, and it makes way for the one before it.
    fingers(4, "right", 50, 260, "lift", "wait", 500)
    time.sleep(1.5)
    lifted()
    assert box("wm-first")[0] == start_of_row[0] and focused() == "wm-first", (lefts(), focused())
    lua('hl.dispatch(hl.dsp.window.fullscreen_state({ internal = 0, client = 0, action = "set", window = wm.window("wm-second") }))')
    time.sleep(0.8)
    assert [b - a for a, b in zip(lefts(), lefts()[1:])] == [wide] * 3, lefts()

with step("three fingers still change the workspace there, and four do nothing in Tiled"):
    fingers(3, "left", 45, 220, "lift", "wait", 400)
    assert wait(lambda: hypr("activeworkspace")["id"] == 2, 6), hypr("activeworkspace")
    lua('require("workspaces").focus_id(1); require("workspaces").set_layout(1, "dwindle")')
    lifted()
    here = [box(name) for name in ROW]
    fingers(4, "left", 30, 220, "lift", "wait", 400)
    lifted()
    assert here == [box(name) for name in ROW] and hypr("activeworkspace")["id"] == 1
    alive("fingers on a touchpad")
fresh()
