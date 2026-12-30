# The frame round the focus, the spot under a carried tile and the handle in a gap.
# A part of tiling-motion.nix: it runs in that test's script, with the functions of motion-session.nix.
TILES = ("wm-first", "wm-second", "wm-third")
MARKS = '''
function wm.mark(which)
  local m = (hl.plugin.hyprbars.marks() or {})[which]
  return m and ("%.2f %.2f %.2f %.2f %.3f"):format(m.x, m.y, m.w, m.h, m.alpha) or "none"
end
-- All there is to know, in one go: the marks, the window in use, and of every
-- window where it belongs and where it is now.
function wm.state()
  local rows, active = {}, hl.get_active_window()
  for _, which in ipairs({ "frame", "spot", "handle" }) do rows[#rows + 1] = which .. " " .. wm.mark(which) end
  rows[#rows + 1] = "active " .. (active and active.class or "none")
  for _, w in ipairs(hl.get_windows()) do
    local m = hl.plugin.hyprbars.motion({ window = w })
    if m then rows[#rows + 1] = ("%s %d %d %d %d %.2f %.2f %.2f %.2f"):format(w.class, w.at.x, w.at.y, w.size.x, w.size.y, m.x, m.y, m.w, m.h) end
  end
  return table.concat(rows, "\\n")
end
-- The same once no window moves and those marks stand still and show whole,
-- for three looks in a row; "no" until then.
function wm.rested(...)
  local now, whole = wm.state(), true
  for _, which in ipairs({ ... }) do
    local alpha = tonumber(now:match(which .. " [%d.-]+ [%d.-]+ [%d.-]+ [%d.-]+ ([%d.]+)"))
    whole = whole and alpha ~= nil and alpha > 0.999
  end
  for _, x, y, w, h, a, b, c, d in now:gmatch("(wm%-%a+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+)") do
    whole = whole and math.abs(x - a) + math.abs(y - b) + math.abs(w - c) + math.abs(h - d) < 1
  end
  wm.same = whole and now == wm.seen and (wm.same or 0) + 1 or 0
  wm.seen = now
  return wm.same >= 2 and now or "no"
end
-- Moves the focus, and says where the frame is at its very first moment: until
-- this returns, nothing else happens in Hyprland.
function wm.begin(direction)
  require("tile_marks").focus(direction)
  local from = os.clock()
  while os.clock() - from < 0.004 do end
  return wm.mark("frame")
end
-- Three tiles laid out anew are a half and two quarters: turns and trades them
-- until every one is where three() says.
function wm.arrange()
  local names = { "wm-first", "wm-second", "wm-third" }
  local function trade(a, b)
    if a ~= b then hl.dispatch(hl.dsp.window.swap({ window = wm.window(a), target = "address:" .. wm.window(b).address })) end
  end
  local function turn(name, how)
    hl.dispatch(hl.dsp.focus({ window = wm.window(name) }))
    hl.dispatch(hl.dsp.layout(how))
  end
  hl.config({ cursor = { no_warps = true } })
  table.sort(names, function(a, b)
    local p, q = wm.window(a).size, wm.window(b).size
    return p.x * p.y > q.x * q.y
  end)
  local half, one = names[1], names[2]
  if wm.window(half).size.x > 1000 then turn(half, "togglesplit") end
  if wm.window(half).at.x > 100 then turn(half, "swapsplit") end
  if wm.window(one).size.y > 600 then turn(one, "togglesplit") end
  trade(half, "wm-first")
  if wm.window("wm-second").at.y > 100 then trade("wm-second", "wm-third") end
  hl.config({ cursor = { no_warps = false } })
  local first, second, third = wm.window("wm-first"), wm.window("wm-second"), wm.window("wm-third")
  return first.at.x < 100 and first.size.y > 600 and second.at.x > 100 and second.at.y < 100 and third.at.x > 100 and third.at.y > 100
end
-- The frame and the window it goes to, every 4 ms.
function wm.watch(name, ms, class)
  local rows = {}
  wm.rows[name] = nil
  local function look()
    local m = hl.plugin.hyprbars.motion({ window = wm.window(class) })
    if m then rows[#rows + 1] = ("%.2f %.2f %.2f %.2f "):format(m.at, m.x, m.y, m.lift) .. wm.mark("frame") end
  end
  look()
  local timer = hl.timer(look, { type = "repeat", timeout = 4 })
  wm.timers[#wm.timers + 1] = timer
  wm.later(ms, function() timer:set_enabled(false); wm.rows[name] = table.concat(rows, "\\n") end)
end
'''


def numbers(text):
    return None if text == "none" else [float(number) for number in text.split()]


def state(told=""):
    """{frame, spot, handle: [x, y, w, h, alpha] or None, active, windows: {class: ([x, y, w, h], the same now)}}"""
    now: dict[str, Any] = {"windows": {}}
    for line in (told or ask("wm.state()")).splitlines():
        what, rest = line.split(" ", 1)
        if what in ("frame", "spot", "handle"):
            now[what] = numbers(rest)
        elif what == "active":
            now[what] = rest
        else:
            places = [float(number) for number in rest.split()]
            now["windows"][what] = (places[:4], places[4:])
    return now


def rest(*marks):
    """The state, once no window moves and those marks stand still and show whole."""
    question = shlex.quote("return wm.rested(" + ", ".join(f'"{which}"' for which in marks) + ")")
    # Asked over and over in there: a look from out here takes a quarter of a second.
    told = user("sh -c " + shlex.quote(f'for i in $(seq 400); do now=$(hyprctl -i 0 repl {question}); [ "$now" = no ] || break; sleep 0.012; done; echo "$now"')).strip()
    assert told != "no", (marks, state())
    return state(told)


def places_of(now):
    return {name: now["windows"][name][0] for name in TILES if name in now["windows"]}


def still():
    return places_of(rest())


def gone(which, timeout=4):
    assert wait(lambda: state()[which] is None, timeout, 0.02), (which, state())


def around(place, by=1):
    """A window with its border of 1 px, and so much more on every side."""
    x, y, w, h = place
    return [x - by, y - by, w + 2 * by, h + 2 * by]


def far(a, b):
    return max(abs(p - q) for p, q in zip(a[:4], b[:4]))


def watched(name):
    """[{at, x, y, lift, frame}] where the window was, and the frame round it."""
    assert wait(lambda: ask(f'wm.rows["{name}"] ~= nil') == "true", 8), name
    rows = []
    for line in ask(f'wm.rows["{name}"]').splitlines():
        at, x, y, lift, *frame = line.split()
        rows.append({"at": float(at), "x": float(x), "y": float(y), "lift": float(lift), "frame": numbers(" ".join(frame))})
    (out / f"{name}.json").write_text(json.dumps(rows))
    return rows


def focus(name):
    lua(f'hl.dispatch(hl.dsp.focus({{ window = wm.window("{name}") }}))')


def three(layout="dwindle", names=TILES):
    """Those windows as tiles, laid out anew: in Tiled the first one on the
    left, the second above the third on the right."""
    windows = hypr("clients")
    if sorted(window["class"] for window in windows) != sorted(names) or any(window["floating"] or window["grouped"] for window in windows):
        fresh(layout)
        for name in names:
            start(name)
    lua(MARKS)
    move(1240, 700, 0.05)
    if layout == "dwindle" and len(names) == 3:
        # A layout is changed right after the call, not in it.
        lua('require("workspaces").set_layout(1, "scrolling")')
        lua('require("workspaces").set_layout(1, "dwindle")')
        rest()
        assert ask("wm.arrange()") == "true", hypr("clients")
    else:
        lua(f'require("workspaces").set_layout(1, "{layout}")')
    return still()


marks_places: dict[str, list[float]] = {}


def reset_marks_dwindle():
    global marks_places
    fresh()
    marks_places = three()


def step_marks_glide():
    global marks_places
    marks_places = three()
    places = marks_places
    machine.log(f"tiles: {places}")
    focus("wm-first")
    time.sleep(0.4)
    assert state()["frame"] is None, "a frame without a key"
    quiet = dump("marks-quiet")
    begin = around(places["wm-first"], 2)
    # By the keys, as someone presses them.
    lua('wm.watch("glide", 1100, "wm-second")')
    combo("meta_l", "right")
    frames = [row["frame"] for row in watched("glide") if row["frame"]]
    now = state()
    end = around(places[now["active"]], 2)
    results["glide"] = {"begin": begin, "end": end, "last": frames[-1], "strongest": max(f[4] for f in frames)}
    machine.log(f"glide: {results['glide']}")
    assert now["active"] != "wm-first" and now["frame"] is None, now
    assert far(frames[-1], end) < 0.6 and results["glide"]["strongest"] > 0.99, results["glide"]
    # All of it lies on the way from the one to the other.
    for x, y, w, h, _ in frames:
        done = (x - begin[0]) / (end[0] - begin[0])
        assert -0.01 < done < 1.02 and far([x, y, w, h], [b + (e - b) * done for b, e in zip(begin, end)]) < 1.5, (x, y, w, h)
    focus("wm-first")
    time.sleep(0.5)
    assert differs(quiet, dump("marks-after-glide")) < NOISE, "something stayed on the screen"
    # It starts round the tile that is left.
    starts = numbers(ask('wm.begin("right")'))
    assert starts and far(starts, begin) < 0.1 and starts[4] < 0.5, (starts, begin)
    gone("frame")

    focus("wm-first")
    time.sleep(0.4)
    lua('wm.later(120, function() require("tile_marks").focus("right") end)')
    film("glide", 32)
    # Turned back halfway: from where it is, at its speed.
    focus("wm-first")
    time.sleep(0.4)
    lua('wm.watch("glide-back", 1300, "wm-first"); require("tile_marks").focus("right"); wm.later(110, function() require("tile_marks").focus("left") end)')
    film("glide-back", 26)
    frames = [(row["at"], row["frame"]) for row in watched("glide-back") if row["frame"]]
    # The spring never goes faster than 8 times its way in a second. (The two
    # clocks are a tick apart, which is 5 px at that pace.)
    leap = max(abs(b[1][0] - a[1][0]) - 8 * (end[0] - begin[0]) * (b[0] - a[0]) / 1000 for a, b in zip(frames, frames[1:]))
    results["glide-back"] = {"leap": round(leap, 1), "farthest": max(f[0] for _, f in frames), "last": frames[-1][1]}
    machine.log(f"glide-back: {results['glide-back']}")
    assert leap < 25 and far(frames[-1][1], begin) < 0.6, results["glide-back"]


filmed_step("Super and an arrow: the frame glides to the next tile", step_marks_glide, reset=fresh)


def step_marks_nudge():
    places = marks_places or three()
    lowest = max(TILES, key=lambda name: places[name][1])
    focus(lowest)
    time.sleep(0.4)
    before = dump("marks-before-nudge")
    lua(f'wm.watch("nudge", 900, "{lowest}")')
    combo("meta_l", "down")
    rows = watched("nudge")
    low, high = min(-row["lift"] for row in rows), max(-row["lift"] for row in rows)
    results["nudge"] = {"there": high, "back": low}
    machine.log(f"nudge: {results['nudge']}")
    assert state()["active"] == lowest
    assert -1 <= low <= 0 and 1 <= high <= 5 and rows[-1]["lift"] == 0 and rows[-1]["frame"] is None, results["nudge"]
    for row in rows:  # the frame and the tile together
        assert not row["frame"] or abs(row["frame"][1] + row["lift"] - (places[lowest][1] - 2)) < 0.02, row
    assert differs(before, dump("marks-after-nudge")) < NOISE
    lua('wm.later(120, function() require("tile_marks").focus("down") end)')
    film("nudge", 14)
    for way in ("right", "down"):
        combo("meta_l", way)
        assert state()["active"] == lowest, way
    alive("nudges")


filmed_step("at the last tile a nudge, and nothing jumps", step_marks_nudge, reset=reset_marks_dwindle)


def step_marks_only_keys():
    places = marks_places or three()
    try:
        gone("frame")
        lua('hl.dispatch(hl.dsp.focus({ direction = "left" }))')
        assert state()["frame"] is None
        left, top, wide, high = places["wm-second"]
        move(left + wide // 2, top + high // 2)
        button(True)
        button(False)
        assert state()["frame"] is None
        focus("wm-first")
        # Another workspace: it doesn't stay behind over that one.
        lua('require("tile_marks").focus("right"); require("workspaces").focus_id(2)')
        gone("frame", 1)
        lua('require("workspaces").focus_id(1)')
        time.sleep(0.6)
        focus("wm-first")
        lua('hl.dispatch(hl.dsp.window.fullscreen({ mode = "fullscreen", action = "set" }))')
        time.sleep(0.3)
        combo("meta_l", "right")
        assert state()["frame"] is None
        lua('hl.dispatch(hl.dsp.window.fullscreen({ mode = "fullscreen", action = "unset" }))')
        time.sleep(0.3)
        # In the Floating layout as well.
        lua('require("workspaces").set_layout(1, "floating"); wm.place("wm-first", 60, 130, 420, 300); wm.place("wm-second", 700, 130, 420, 300); wm.place("wm-third", 700, 480, 420, 240)')
        focus("wm-first")
        rest()
        combo("meta_l", "right")
        now = state()
        assert now["active"] != "wm-first" and now["frame"], now
        dump("marks-floating")
    finally:
        lua('require("workspaces").focus_id(1); require("workspaces").set_layout(1, "dwindle")')


filmed_step("only those keys, and never round a window in full screen", step_marks_only_keys, reset=reset_marks_dwindle)


def step_marks_scrolling():
    places = three("scrolling")
    order = sorted(TILES, key=lambda name: places[name][0])
    focus(order[2])
    rest()
    lua('wm.watch("glide-scrolling", 1200, "wm-second"); wm.later(100, function() require("tile_marks").focus("left"); require("tile_marks").focus("left") end)')
    film("glide-scrolling", 32)
    frames = [row["frame"] for row in watched("glide-scrolling") if row["frame"]]
    now = rest()
    end = around(now["windows"][now["active"]][0], 2)
    assert now["active"] == order[0] and far(frames[-1], end) < 0.6, (frames[-1], end)


filmed_step("in the Scrolling layout it goes to where the window will be", step_marks_scrolling, reset=lambda: fresh("scrolling"))


# ---- the spot of a carried tile ------------------------------------------------
def pick(name, x, y):
    """Takes a tile, one that is to be seen, and carries it there."""
    left, top, wide, high = state()["windows"][name][0]
    fx, fy = int(left + wide / 2), int(top + high / 2)
    assert 0 < fx < 1280, (name, fx)
    move(fx, fy, 0.03)
    key("meta_l", True)
    button(True)
    move(fx + (x - fx) // 3, fy + (y - fy) // 3, 0.02)
    move(x, y, 0.02)


def drop():
    button(False)
    key("meta_l", False)


# Over the tiles, in a gap, on the bar and beside every tile.
GRID = [(200, 200), (640, 400), (1000, 180), (330, 620), (1100, 640), (820, 420), (90, 440), (1185, 330), (6, 400), (600, 14), (1276, 60), (640, 796)]
landed: dict[str, list[Any]] = {}


def lands(where, name, x, y, picture=None):
    """Carries it there, lets go, and compares where it said and where it is."""
    pick(name, x, y)
    now = rest("spot")
    assert now["active"] == name, now
    if picture:
        dump(picture)
    drop()
    after = rest()
    place = around(after["windows"][name][0])
    row = {"at": [x, y], "spot": now["spot"][:4], "window": place, "off": round(far(now["spot"], place), 2)}
    landed.setdefault(where, []).append(row)
    return after


def exact(where):
    rows = landed[where]
    results[f"lands-{where}"] = {"most off": max(row["off"] for row in rows), "places": len(rows)}
    machine.log(f"lands {where}: {rows}")
    assert results[f"lands-{where}"]["most off"] <= 2, [row for row in rows if row["off"] > 2]


def spring(stiffness, damping):
    lua(f'hl.curve("cybexWindow", {{ type = "spring", mass = 1, stiffness = {stiffness}, damping = {damping} }})')


# Only where things end counts in the next two steps: no waiting for the way there.
spring(8000, 170)


def run_marks_lands(layout):
    landed.pop(layout, None)
    places = three(layout)
    for number, (x, y) in enumerate(GRID):
        seen = [name for name in TILES if 0 < places[name][0] + places[name][2] / 2 < 1280]
        places = places_of(lands(layout, seen[number % len(seen)], x, y))
    exact(layout)


def reset_marks_lands(layout):
    landed.pop(layout, None)
    fresh(layout)


for layout in ("dwindle", "scrolling"):
    filmed_step(
        f"a carried tile lands on its spot: {layout}",
        lambda layout=layout: run_marks_lands(layout),
        reset=lambda layout=layout: reset_marks_lands(layout),
    )


def reset_marks_few():
    for layout in ("dwindle", "scrolling"):
        landed.pop(f"few-{layout}", None)
    fresh()


def step_marks_few():
    for layout in ("dwindle", "scrolling"):
        where = f"few-{layout}"
        landed.pop(where, None)
        three(layout)
        lua('hl.dispatch(hl.dsp.window.float({ action = "on", window = wm.window("wm-third") })); wm.place("wm-third", 500, 250, 300, 260)')
        rest()
        lands(where, "wm-second", 640, 380, f"spot-over-floating-{layout}")
        # A floating window that is dragged has none.
        pick("wm-third", 300, 300)
        assert state()["spot"] is None
        drop()
        lua('hl.dispatch(hl.dsp.window.float({ action = "off", window = wm.window("wm-third") }))')
        rest()
        focus("wm-first")
        lua("hl.dispatch(hl.dsp.group.toggle())")
        places = still()
        name = next(name for name, place in places.items() if name != "wm-first" and 0 < place[0] + place[2] / 2 < 1280)
        pick(name, 640, 400)
        x, y, w, h = rest("spot")["windows"]["wm-first"][0]
        move(int(max(x, 0) + w / 3), int(y + h / 2), 0.02)
        spot = rest("spot")["spot"]
        dump(f"spot-group-{layout}")
        drop()
        rest()
        joined = client(name)
        x, y, w, h = around([*joined["at"], *joined["size"]])
        assert len(joined["grouped"]) == 2, joined
        # The whole group, with its tabs.
        assert max(abs(spot[0] - x), abs(spot[2] - w), abs(spot[1] + spot[3] - y - h)) <= 2 and 20 < y - spot[1] < 40, (spot, joined)
        close(name)
        assert wait(lambda: client(name) is None, 10)
        lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-first") })); hl.dispatch(hl.dsp.group.toggle())')
        rest()
        lands(where, "wm-first", 300, 300)
        lands(where, "wm-first", 900, 500)
        close("wm-second" if name == "wm-third" else "wm-third")
        assert wait(lambda: len(hypr("clients")) == 1, 10)
        rest()
        lands(where, "wm-first", 300, 300)
        lands(where, "wm-first", 30, 400)
        exact(where)


filmed_step("over a floating window and a group, two tiles, and one alone", step_marks_few, reset=reset_marks_few)

spring(320, 32)


def step_marks_spot_glide():
    places = three()
    x, y, w, h = map(int, places["wm-first"])
    pick("wm-third", x + w // 4, y + h // 4)
    rest("spot")
    move(x + w // 2, y + h - 90, 0)
    film("spot", 24)
    dump("spot-held")
    drop()
    film("spot-release", 14)
    gone("spot")


filmed_step("the spot glides from place to place", step_marks_spot_glide, reset=fresh)


# ---- the handle in a gap ---------------------------------------------------------
def between(a, b, axis):
    """The middle of the gap between two windows, sideways (0) or down (1)."""
    return int(a[axis] + a[axis + 2] + b[axis]) // 2


def pull(name, x, y, dx, dy):
    """Grabs the gap at x, y and pulls it; where the windows are then."""
    move(x, y, 0.05)
    rest("handle")
    dump(f"{name}-handle")
    button(True)
    for part in range(1, 7):
        move(x + dx * part // 6, y + dy * part // 6, 0.016)
    now = rest("handle")
    dump(f"{name}-pulled")
    button(False)
    return places_of(now)


def moved(before, after, name, x=0, y=0, w=0, h=0):
    """Whether that window changed by so much, and by nothing else."""
    return all(abs(b + d - a) <= (1 if d else 0) for b, a, d in zip(before[name], after[name], (x, y, w, h)))


def step_marks_gap_tiled():
    places = three()
    upper, lower = sorted(TILES[1:], key=lambda name: places[name][1])
    x = between(places["wm-first"], places[upper], 0)
    now = pull("gap-columns", x, 300, 106, 40)
    results["gap-columns"] = {"before": places, "after": now}
    machine.log(f"gap-columns: {results['gap-columns']}")
    assert moved(places, now, "wm-first", w=106) and moved(places, now, upper, x=106, w=-106) and moved(places, now, lower, x=106, w=-106), (places, now)
    move(300, 300, 0.05)
    gone("handle")
    # The other one: only up and down.
    after = pull("gap-rows", 900, between(now[upper], now[lower], 1), 30, -62)
    assert moved(now, after, "wm-first") and moved(now, after, upper, h=-62) and moved(now, after, lower, y=-62, h=62), (now, after)
    # Far beyond: something stays of both.
    x = between(after["wm-first"], after[upper], 0)
    most = pull("gap-most", x, 200, 1270 - x, 0)
    assert min(most[name][2] for name in TILES) >= 80, most
    move(300, 300, 0.05)
    gone("handle")
    x = between(most["wm-first"], most[upper], 0)
    move(x, 300, 0)
    film("handle-in", 10)
    button(True)
    move(x - 200, 300, 0)
    film("handle-pull", 22)
    move(x - 500, 300, 0)
    film("handle-pull-on", 22)
    button(False)
    move(100, 300, 0)
    film("handle-out", 10)


filmed_step("the gap can be pulled: Tiled", step_marks_gap_tiled, reset=fresh)


def step_marks_gap_scrolling():
    places = three("scrolling")
    a, b = [name for name in sorted(TILES, key=lambda name: places[name][0]) if 0 <= places[name][0] < 1240][:2]
    third = (set(TILES) - {a, b}).pop()
    now = pull("gap-strip", between(places[a], places[b], 0), 300, -90, 0)
    results["gap-strip"] = {"before": places, "after": now}
    machine.log(f"gap-strip: {results['gap-strip']}")
    assert moved(places, now, a, w=-90) and moved(places, now, b, x=-90, w=90) and moved(places, now, third), (places, now)
    # Two in one column: the one on the right joins the other, below it.
    pick(b, 640, 400)
    x, y, w, h = rest("spot")["windows"][a][0]  # the strip may have moved up
    move(int(x + w / 2), int(y + h * 0.8), 0.02)
    rest("spot")
    drop()
    places = still()
    assert places[b][0] == places[a][0] and places[b][1] > places[a][1], places
    now = pull("gap-column", int(places[a][0]) + 100, between(places[a], places[b], 1), 0, 77)
    assert moved(places, now, a, h=77) and moved(places, now, b, y=77, h=-77) and moved(places, now, third), (places, now)


filmed_step("the gap can be pulled: Scrolling, between columns and in one", step_marks_gap_scrolling, reset=lambda: fresh("scrolling"))


def reset_marks_no_handle():
    combo("esc")
    time.sleep(0.4)
    fresh()


def step_marks_no_handle():
    places = three()
    x = between(places["wm-first"], places["wm-second"], 0)
    # The edges of the screen, and the bar.
    for px, py in ((3, 300), (1277, 300), (300, 797), (x, 20)):
        move(px, py, 0.05)
        assert state()["handle"] is None, (px, py)
    # A press with Super moves a window, as ever.
    move(x, 300, 0.05)
    rest("handle")
    key("meta_l", True)
    button(True)
    move(x + 80, 360, 0.05)
    gone("handle")
    assert state()["spot"], "that was a window"
    drop()
    places = three()
    x = between(places["wm-first"], places["wm-second"], 0)
    # A floating window over it, that comes while the pointer is there.
    move(x, 300, 0.05)
    rest("handle")
    start("wm-flown")
    lua(f'hl.dispatch(hl.dsp.window.float({{ action = "on", window = wm.window("wm-flown") }})); wm.place("wm-flown", {x} - 150, 200, 300, 260)')
    gone("handle")
    close("wm-flown")
    assert wait(lambda: client("wm-flown") is None, 10)
    places = three()
    x = between(places["wm-first"], places["wm-second"], 0)
    # The launcher.
    combo("meta_l", "spc")
    try:
        assert wait(lambda: ask('#hl.get_layers({ namespace = "qs-launcher" }) > 0') == "true", 5)
        time.sleep(0.4)
        move(x, 401, 0.05)
        move(x, 400, 0.05)
        assert state()["handle"] is None
    finally:
        combo("esc")
        time.sleep(0.4)


filmed_step("no handle where there is something else to do", step_marks_no_handle, reset=reset_marks_no_handle)


def reset_marks_reduced():
    lua("cybexos_reduced_motion(false)")
    fresh()


def step_marks_reduced():
    try:
        places = three()
        lua("cybexos_reduced_motion(true)")
        focus("wm-first")
        for _ in range(3):
            combo("meta_l", "right")
            now = state()
            assert now["active"] != "wm-first" and now["frame"] is None, now
        pick("wm-third", 300, 300)
        assert state()["spot"] is None
        drop()
        places = three()
        x = between(places["wm-first"], places["wm-second"], 0)
        now = pull("gap-still", x, 300, 70, 0)
        assert moved(places, now, "wm-first", w=70), (places, now)
        move(300, 200, 0.02)
        assert state()["handle"] is None
    finally:
        lua("cybexos_reduced_motion(false)")


filmed_step("with Reduce motion only the handle, and it is there at once", step_marks_reduced, reset=reset_marks_reduced)


def step_marks_display():
    lua("cybexos_reduced_motion(false)")
    three()
    try:
        for name, scale, transform in (("scaled", 1.25, 0), ("turned", 1, 1)):
            lua(f'hl.monitor({{ output = "{output}", mode = "preferred", position = "0x0", scale = {scale}, transform = {transform} }})')
            time.sleep(1.2)
            lua(MARKS)
            focus("wm-first")
            time.sleep(0.5)
            before = dump(f"{name}-before")
            lua('wm.later(100, function() require("tile_marks").focus("right"); require("tile_marks").focus("down") end)')
            film(f"{name}-glide", 14)
            gone("frame")
            focus("wm-first")
            time.sleep(0.4)
            # On the turned display the bar is at the left.
            results[f"{name}-marks"] = differs(before, dump(f"{name}-after"), left=96 if name == "turned" else 0)
            assert results[f"{name}-marks"] < NOISE, results[f"{name}-marks"]
    finally:
        lua(f'hl.monitor({{ output = "{output}", mode = "preferred", position = "0x0", scale = 1, transform = 0 }})')
        time.sleep(1.2)


filmed_step("on a scaled and on a turned display", step_marks_display, reset=fresh)


def step_marks_second_screen():
    user("hyprctl -i 0 output create headless beside")
    try:
        lua('hl.monitor({ output = "beside", mode = "1000x800@60", position = "1280x0", scale = 1 })')
        assert wait(lambda: len(hypr("monitors")) == 2, 5)
        time.sleep(0.8)
        places = three()

        def across(x, y):
            """QEMU's pointer spans both screens."""
            move(x * 1279 / 2279, y, 0.05)

        # The pointer is over there, and most of the tile still here: Hyprland
        # would leave it here.
        lua("hl.config({ binds = { drag_center_window = false } })")
        left, top, wide, high = places["wm-third"]
        across(left + wide * 0.9, top + high / 2)
        key("meta_l", True)
        button(True)
        across(1290, 300)
        across(1330, 300)
        now = rest("spot")
        x, _, w, _ = now["windows"]["wm-third"][0]
        assert x + w / 2 < 1280 <= now["spot"][0], now
        drop()
        lua("hl.config({ binds = { drag_center_window = true } })")
        after = rest()
        screens = {monitor["name"]: monitor["id"] for monitor in hypr("monitors")}
        assert client("wm-third")["monitor"] == screens["beside"], client("wm-third")
        assert far(now["spot"], around(after["windows"]["wm-third"][0])) <= 2, (now, after)
        focus("wm-second")
        starts = numbers(ask('wm.begin("right")'))
        assert state()["active"] == "wm-third" and starts and far(starts, around(after["windows"]["wm-third"][0], 2)) < 0.1, (starts, after)
        # That screen goes, with the frame on it.
        lua('require("tile_marks").nudge("left")')
    finally:
        lua("hl.config({ binds = { drag_center_window = true } })")
        user("hyprctl -i 0 output remove beside")
    alive("a screen that goes with the frame on it")


filmed_step("a second screen: the frame shows there, and the spot is where the pointer is", step_marks_second_screen, reset=fresh)

with step("windows close, and the plugin goes, in the middle of each"):
    for window in TILES:
        if client(window):
            close(window)
    assert wait(lambda: not hypr("clients"), 10)
    three()
    lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-first") })); require("tile_marks").focus("right"); hl.dispatch(hl.dsp.window.close({ window = hl.get_active_window() }))')
    alive("closing under the frame")
    three()
    pick("wm-third", 300, 300)
    rest("spot")
    close("wm-third")
    assert wait(lambda: client("wm-third") is None, 10)
    gone("spot")
    move(500, 500)
    drop()
    alive("closing in the hand")
    a, b = sorted(still().values())
    x = between(a, b, 0)
    move(x, 300, 0.05)
    rest("handle")
    button(True)
    move(x + 60, 300, 0.05)
    close("wm-second")
    assert wait(lambda: client("wm-second") is None, 10)
    move(x + 90, 300, 0.05)
    gone("handle")
    button(False)
    alive("closing beside a gap that is pulled")

    MARKS_UNLOAD = f"hyprctl -i 0 plugin unload {PLUGIN}"

    def back():
        user(f"hyprctl -i 0 plugin load {PLUGIN}")
        load(layout="dwindle")
        return three()

    def grab_gap(places):
        x = between(places["wm-first"], places["wm-second"], 0)
        move(x, 300, 0.05)
        rest("handle")
        button(True)
        move(x + 60, 300, 0.05)
        return x

    three()
    focus("wm-first")
    lua('require("tile_marks").focus("right")')
    user(MARKS_UNLOAD)
    lua('require("tile_marks").focus("left"); require("tile_marks").nudge("left")')
    assert hypr("activewindow")["class"] == "wm-first"
    alive("unloading under the frame")
    back()
    pick("wm-third", 300, 300)
    rest("spot")
    user(MARKS_UNLOAD)
    move(400, 300)
    drop()
    alive("unloading with a tile in the hand")
    x = grab_gap(back())
    reload_hyprland()
    move(x + 90, 300, 0.05)
    button(False)
    alive("a reload while a gap is pulled")
    load(layout="dwindle")
    x = grab_gap(three())
    user(MARKS_UNLOAD)
    move(x + 90, 300, 0.05)
    button(False)
    alive("unloading while a gap is pulled")
    user(f"hyprctl -i 0 plugin load {PLUGIN}")
    load(layout="dwindle")
fresh()
