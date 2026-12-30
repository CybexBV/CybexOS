# Tiles that push each other, trade places and come along to another workspace.
# A part of tiling-motion.nix: it runs in that test's script, with the functions of motion-session.nix.
fresh()
# Where things are drawn, all of them at one moment, every 4 ms: positions are
# compared with each other and never with the clock.
lua('''
mv = { rows = {}, timers = {}, listeners = {}, turns = {} }
function mv.clear()
  for _, timer in ipairs(mv.timers) do pcall(function() timer:set_enabled(false) end) end
  mv.timers = {}
  for _, once in pairs(mv.listeners) do pcall(function() once:remove() end) end
  mv.listeners = {}
  mv.rows = {}
  mv.turns = {}
end
function mv.sample(name, ms, classes)
  local rows = {}
  mv.rows[name] = nil
  local function look()
    local line = {}
    for _, class in ipairs(classes) do
      local window = wm.window(class)
      local spec = class == "leaving" and { how = "leaving" } or window and { window = window, how = "where" }
      local m = spec and hl.plugin.hyprbars.moves(spec)
      if m then
        local values = { m.x, m.y, m.w, m.h, m.alpha or m.left, m.top, m.right, m.bottom }
        for index = 1, #values do values[index] = ("%.3f"):format(values[index]) end
        line[#line + 1] = class .. "=" .. table.concat(values, ",")
      end
    end
    rows[#rows + 1] = table.concat(line, " ")
  end
  look()
  local timer = hl.timer(look, { type = "repeat", timeout = 4 })
  mv.timers[#mv.timers + 1] = timer
  mv.timers[#mv.timers + 1] = hl.timer(function() timer:set_enabled(false); mv.rows[name] = table.concat(rows, "\\n") end, { type = "oneshot", timeout = ms })
end
function mv.opening(class, name, ms, classes)
  if mv.listeners[class] then pcall(function() mv.listeners[class]:remove() end); mv.listeners[class] = nil end
  local once
  once = hl.on("window.open", function(window)
    if window.class ~= class then return end
    once:remove()
    mv.listeners[class] = nil
    mv.sample(name, ms, classes)
  end)
  mv.listeners[class] = once
end
''')


def tracks(name):
    """[{class: [x, y, w, h, ...]}], once the time is over."""
    assert wait(lambda: ask(f'mv.rows["{name}"] ~= nil') == "true", 8), name
    rows = [{part.split("=")[0]: [float(v) for v in part.split("=")[1].split(",")] for part in line.split()} for line in ask(f'mv.rows["{name}"]').splitlines()]
    (out / f"moves-{name}.json").write_text(json.dumps(rows))
    return rows


def launch(name):
    user("hyprctl -i 0 dispatch " + shlex.quote(f'hl.dsp.exec_cmd("{APPS[name]}")'))


def boxes(*names):
    return {name: box(name) for name in names}


def drawn(name):
    return tuple(float(ask(f'hl.plugin.hyprbars.moves({{ window = wm.window("{name}"), how = "where" }}).{key}')) for key in "xywh")


def opens(name, film_name, *others):
    lua(f'mv.opening("{name}", "{film_name}", 900, {{ "{name}", {", ".join(json.dumps(o) for o in others)} }})')
    launch(name)
    film(f"moves-{film_name}", 62, 0.018)
    assert wait(lambda: client(name), 40), hypr("clients")
    return tracks(film_name)


def closes(name, film_name, *others):
    lua(f'mv.sample("{film_name}", 750, {{ "leaving", {", ".join(json.dumps(o) for o in others)} }}); hl.dispatch(hl.dsp.window.close({{ window = wm.window("{name}") }}))')
    film(f"moves-{film_name}", 28, 0.018)
    rows = tracks(film_name)
    assert client(name) is None
    return rows


def aside():
    """The pointer in its corner: where a new tile goes depends on it. A place it
    was sent to before says nothing new, though Hyprland took it elsewhere."""
    move(1200, 760, 0.1)
    move(1240, 780, 0.2)


def filmed(name, *keys):
    """A shortcut, on film from the moment it is complete."""
    for one in keys[:-1]:
        key(one, True)
    send({"type": "key", "data": {"down": True, "key": {"type": "qcode", "data": keys[-1]}}})
    film(f"moves-{name}", 30, 0.018)
    for one in reversed(keys):
        key(one, False)


def turned(name, ms, class_name, action):
    """`action` in the middle of a movement: where that window is drawn just before and just after."""
    lua(f'''mv.turns = mv.turns or {{}}; mv.turns["{name}"] = nil
      wm.later({ms}, function() local spec = {{ window = wm.window("{class_name}"), how = "where" }}
        local a = hl.plugin.hyprbars.moves(spec); {action}; local b = hl.plugin.hyprbars.moves(spec)
        mv.turns["{name}"] = ("%.3f %.3f %.3f %.3f"):format(a.x, a.y, b.x, b.y) end)''')


def turn(name):
    assert wait(lambda: ask(f'mv.turns["{name}"] ~= nil') == "true", 5), name
    ax, ay, bx, by = map(float, ask(f'mv.turns["{name}"]').split())
    results[f"turn-{name}"] = [round(v, 1) for v in (ax, ay, bx, by)]
    return max(abs(ax - bx), abs(ay - by))


def straight(rows, name, start_box, end_box):
    """Each place it was drawn at lies on the way from the one to the other, never
    back to an earlier one, and it never faded. The lift is 3 px up at most; and
    its place and its size hang on two springs, which Hyprland starts one after
    the other: on a busy host some px apart."""
    changes = [b - a for a, b in zip(start_box, end_box)]
    way = max((0, 2, 3), key=lambda i: abs(changes[i]))  # the lift changes y
    last = 0.0
    for row in rows:
        assert row[name][4] == 1, (name, row[name])
        done = (row[name][way] - start_box[way]) / changes[way]
        for i, change in enumerate(changes):
            off = row[name][i] - (start_box[i] + change * done)
            assert -8 < off < 5, (name, row[name], done)
        assert done >= min(last, 1) - 0.01, (name, row[name], done, last)
        last = done

def gaps(rows, name, other, axis, tile="leaving"):
    """The gap between the two at each moment both are there."""
    i, size = axis, axis + 2
    return [row[tile][i] - row[other][i] - row[other][size] for row in rows if tile in row and other in row]

def step_moves_push():
    start("wm-first")
    time.sleep(0.8)
    alone, empty = box("wm-first"), dump("moves-one")
    rows = opens("wm-second", "open-side", "wm-first")
    apart = gaps(rows, "open-side", "wm-first", 0, "wm-second")
    two = boxes("wm-first", "wm-second")
    # The first one had margins: it has less far to go, so the gap closes.
    results["open-side"] = {"from": rows[0]["wm-second"][:4], "to": rows[-1]["wm-second"][:4], "gap": [round(apart[0], 1), round(apart[-1], 1)], "samples": len(rows)}
    assert rows[0]["wm-second"][0] >= 1280 and apart == sorted(apart, reverse=True) or min(apart) > 10, (rows[0], apart)
    assert all(row["wm-second"][1:5] == [*two["wm-second"][1:], 1] for row in rows), "its size changed, or it faded"
    assert near(rows[-1]["wm-second"][:4], two["wm-second"]), rows[-1]

    rows = opens("wm-third", "open-below", "wm-second", "wm-first")
    apart = gaps(rows, "open-below", "wm-second", 1, "wm-third")
    laid = boxes("wm-first", "wm-second", "wm-third")
    results["open-below"] = {"from": rows[0]["wm-third"][:4], "to": rows[-1]["wm-third"][:4], "gap": [round(min(apart), 2), round(max(apart), 2)]}
    assert max(apart) - min(apart) < 0.6, results
    assert rows[0]["wm-third"][1] >= 799 and all(row["wm-first"][:4] == laid["wm-first"] for row in rows), rows[0]
    assert near(rows[-1]["wm-third"][:4], laid["wm-third"]), rows[-1]

    # Between two others: out from under the edge of its own place.
    lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-first") })); hl.dispatch(hl.dsp.layout("preselect r"))')
    time.sleep(0.4)
    before = dump("moves-between-before")
    rows = opens("wm-flown", "open-between", "wm-first")
    four = boxes("wm-first", "wm-second", "wm-third", "wm-flown")
    apart = gaps(rows, "open-between", "wm-first", 0, "wm-flown")
    edge = four["wm-second"][0] - 4
    over = max(differs(before, path, left=edge) for path in sorted(out.glob("moves-open-between-[0-9]*.ppm")))
    results["open-between"] = {"from": rows[0]["wm-flown"][:4], "to": four["wm-flown"], "gap": [round(min(apart), 2), round(max(apart), 2)], "over others": over}
    assert max(apart) - min(apart) < 0.6 and rows[0]["wm-flown"][0] > edge - 12 and over < NOISE, results
    before = dump("moves-between-open")
    rows = closes("wm-flown", "close-between", "wm-first")
    apart = gaps(rows, "close-between", "wm-first", 0)
    over = max(differs(before, path, left=edge) for path in sorted(out.glob("moves-close-between-[0-9]*.ppm")))
    results["close-between"] = {"gap": [round(min(apart), 2), round(max(apart), 2)], "over others": over, "samples": len(apart)}
    assert apart and max(apart) - min(apart) < 0.6 and over < NOISE, results
    assert boxes("wm-first", "wm-second", "wm-third") == laid

    # Two take the room of one, and push it out to the left.
    rows = closes("wm-first", "close-two", "wm-second", "wm-third")
    apart = [row["wm-second"][0] - row["leaving"][0] - row["leaving"][2] for row in rows if "leaving" in row]
    results["close-two"] = {"gap": [round(min(apart), 2), round(max(apart), 2)], "last": round(min(row["leaving"][0] + row["leaving"][2] for row in rows if "leaving" in row))}
    assert apart and max(apart) - min(apart) < 0.6, results
    rows = closes("wm-third", "close-below", "wm-second")
    apart = gaps(rows, "close-below", "wm-second", 1)
    results["close-below"] = {"gap": [round(min(apart), 2), round(max(apart), 2)], "samples": len(apart)}
    assert apart, results
    assert box("wm-second") == alone, box("wm-second")
    close("wm-second")
    start("wm-first")
    time.sleep(0.8)
    aside()
    results["left behind"] = differs(empty, dump("moves-one-again"))
    assert results["left behind"] < NOISE, results
    assert ask("hl.plugin.hyprbars.moves()") == "0"
    machine.log(f"pushes: {results}")


filmed_step("a new tile pushes its neighbour, and is pushed out again", step_moves_push, reset=fresh)


def reset_moves_halfway():
    lua('package.loaded.tile_moves = nil; require("tile_moves")')
    fresh()
    start("wm-first")
    time.sleep(0.8)


def step_moves_halfway():
    if not client("wm-first"):
        start("wm-first")
        time.sleep(0.8)
    aside()
    start("wm-second")
    time.sleep(0.8)
    lua('''local once; once = hl.on("window.open", function(window) once:remove()
      wm.later(130, function() mv.sample("halfway", 900, { "leaving", "wm-second" }); hl.dispatch(hl.dsp.window.close({ window = window })) end) end)''')
    launch("wm-third")
    film("moves-halfway", 70, 0.018)
    rows = tracks("halfway")
    results["halfway"] = [row["leaving"][:4] for row in rows if "leaving" in row][:3]
    assert ask("hl.plugin.hyprbars.moves()") == "0"
    results["halfway"] = results["halfway"][:1]
    # And one goes on when its workspace leaves, in view for as long as that is.
    lua('require("workspaces").focus_id(1); mv.sample("slides", 900, { "leaving", "wm-second" }); wm.later(50, function() require("workspaces").focus_id(2) end); hl.dispatch(hl.dsp.window.close({ window = wm.window("wm-first") }))')
    film("moves-slides", 40, 0.018)
    rows = [row for row in tracks("slides") if "leaving" in row]
    assert rows, "no leaving sample captured while workspace slid away"
    results["slides"] = [rows[0]["leaving"][0], rows[-1]["leaving"][0]]
    assert ask("hl.plugin.hyprbars.moves()") == "0"
    # It gets its real size at once, and only once: as without the push.
    machine.succeed("printf '%s\\n' '#!/bin/sh' 'note() { stty size >> $1; }' 'trap \"note $1\" WINCH' 'note $1' 'while :; do sleep 0.05; done' > /tmp/sizes.sh; chmod 755 /tmp/sizes.sh")
    kitty = APPS["wm-first"].split(" --class")[0]
    told = {}
    lua('require("workspaces").focus_id(1)')
    time.sleep(0.4)
    try:
        for how in ("pushed", "plain"):
            if how == "plain":
                lua("for _, subscription in ipairs(__cybexos_tile_moves.subscriptions) do subscription:remove() end")
            machine.succeed(f"rm -f /tmp/{how}")
            start(f"{kitty} --class wm-sizes /tmp/sizes.sh /tmp/{how}", "wm-sizes")
            time.sleep(0.9)
            told[how] = machine.succeed(f"cat /tmp/{how}").split("\n")
            close("wm-sizes")
            assert wait(lambda: client("wm-sizes") is None, 10)
            time.sleep(0.4)
        results["sizes"] = told
        assert told["pushed"] == told["plain"], told
    finally:
        lua('package.loaded.tile_moves = nil; require("tile_moves")')


filmed_step("a tile closed halfway in goes back out, and one goes on beside its workspace", step_moves_halfway, reset=reset_moves_halfway)
fresh()


def take(name, film_name, number, *others):
    begin = drawn(name)
    lua(f'mv.sample("{film_name}", 800, {{ "{name}", {", ".join(json.dumps(o) for o in others)} }})')
    filmed(film_name, "meta_l", "shift", number)
    rows = tracks(film_name)
    # On a busy host the lift settles later than the film ends.
    wait(lambda: list(drawn(name)) == box(name), 4)
    return begin, rows, drawn(name)


def setup_moves_take():
    lua("cybexos_reduced_motion(false)")
    fresh()
    aside()
    lua('require("workspaces").focus_id(2); require("workspaces").set_layout(2, "dwindle")')
    start("wm-flown")
    lua('require("workspaces").focus_id(1)')
    for name in ("wm-first", "wm-second", "wm-third"):
        start(name)
        time.sleep(0.3)
    time.sleep(0.4)


def step_moves_take():
    try:
        setup_moves_take()
        before, rows, after = take("wm-third", "take", "2", "wm-first", "wm-flown")
        results["take"] = {"from": before, "to": after, "places": len({r["wm-third"][3] for r in rows}), "other": [rows[0]["wm-flown"][0], rows[-1]["wm-flown"][0]]}
        machine.log(f"take: {results['take']} {client('wm-third')}")
        assert client("wm-third")["workspace"]["id"] == 2 and hypr("activeworkspace")["id"] == 2 and hypr("activewindow")["class"] == "wm-third"
        straight(rows, "wm-third", before, after)
        assert list(after) == box("wm-third") and ask("hl.plugin.hyprbars.moves()") == "0", (after, box("wm-third"))
        # The same places as without all this.
        lua('cybexos_reduced_motion(true); require("workspaces").move(nil, 1)')
        time.sleep(0.4)
        home = boxes("wm-first", "wm-second", "wm-third")
        lua('require("workspaces").move(nil, 2)')
        time.sleep(0.4)
        assert box("wm-third") == list(after) and hypr("activeworkspace")["id"] == 2
        lua('cybexos_reduced_motion(false)')
        before, rows, after = take("wm-third", "take-back", "1")
        straight(rows, "wm-third", before, after)
        assert boxes("wm-first", "wm-second", "wm-third") == home
    finally:
        lua("cybexos_reduced_motion(false)")


filmed_step("a window is taken along and stays in view", step_moves_take)


def step_moves_turns():
    for name, action in (("back", 'require("workspaces").move(nil, 1)'), ("on", 'require("workspaces").move(nil, 3)'),
                         ("left", 'require("workspaces").focus_id(1)')):
        lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-third") }))')
        time.sleep(0.6)
        lua(f'mv.sample("take-{name}", 1000, {{ "wm-third", "wm-flown", "wm-first" }}); require("workspaces").move(nil, 2)')
        turned(name, 130, "wm-third", action)
        film(f"moves-take-{name}", 40, 0.018)
        rows = tracks(f"take-{name}")
        assert turn(name) < 0.6, results
        assert all(row["wm-third"][4] == 1 for row in rows)
        x = [row["wm-third"][0] for row in rows]
        results[f"take-{name}"] = {"end": rows[-1]["wm-third"][:4], "steps": round(max(abs(b - a) for a, b in zip(x, x[1:])))}
        assert ask("hl.plugin.hyprbars.moves()") == "0", results
        assert hypr("activeworkspace")["id"] == {"back": 1, "on": 3, "left": 1}[name]
        if name != "left":
            assert near(rows[-1]["wm-third"][:4], box("wm-third")), (rows[-1], box("wm-third"))
            assert all(-40 < v < 1280 for v in x), "it left the screen"
        lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-third") })); require("workspaces").move(nil, 1)')
        time.sleep(0.6)
    machine.log(f"turns: {results}")


filmed_step("turned back halfway, on to a third, or left behind", step_moves_turns, reset=setup_moves_take)


def step_moves_float_group():
    lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-third") })); require("workspaces").toggle_floating(); wm.place("wm-third", 300, 200, 500, 300)')
    time.sleep(0.6)
    before, rows, after = take("wm-third", "take-floating", "2")
    assert before == after and {row["wm-third"][0] for row in rows} == {300} and all(196.9 <= row["wm-third"][1] <= 200 for row in rows), rows[:20]
    results["take-floating"] = {"top": min(row["wm-third"][1] for row in rows)}
    lua('require("workspaces").move(nil, 1)')
    time.sleep(0.6)
    lua('require("workspaces").toggle_floating()')
    time.sleep(0.6)
    lua('hl.dispatch(hl.dsp.group.toggle()); hl.dispatch(hl.dsp.focus({ window = wm.window("wm-second") }))')
    lua('for _, way in ipairs({ "left", "right", "up", "down" }) do hl.dispatch(hl.dsp.window.move({ into_group = way })) end')
    time.sleep(0.6)
    machine.log(f"group: {[(c['class'], c['grouped'], c['at'], c['size']) for c in hypr('clients')]}")
    name = hypr("activewindow")["class"]
    before, rows, after = take(name, "take-group", "2")
    straight(rows, name, before, after)
    assert client("wm-second")["workspace"]["id"] == client("wm-third")["workspace"]["id"] == 2 and len(client("wm-second")["grouped"]) == 2, hypr("clients")
    lua('hl.dispatch(hl.dsp.group.toggle())')
    time.sleep(0.6)
    sent = hypr("activewindow")["class"]
    combo("meta_l", "shift", "alt", "1")
    assert wait(lambda: client(sent)["workspace"]["id"] == 1, 3) and hypr("activeworkspace")["id"] == 2, (sent, hypr("clients"))
    machine.log(f"takes: {results}")


filmed_step("floating windows stay where they are, groups go whole, and one can be sent", step_moves_float_group, reset=setup_moves_take)
fresh()


def reset_moves_swap():
    lua("cybexos_reduced_motion(false)")
    fresh()


def step_moves_swap():
    try:
        aside()
        for name in ("wm-first", "wm-second", "wm-third"):
            start(name)
            time.sleep(0.3)
        time.sleep(0.4)
        # Of two beside it Hyprland takes the one used last, as Super+arrow does.
        lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-second") }))')
        lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-first") }))')
        places = boxes("wm-first", "wm-second", "wm-third")
        for way, other in (("right", "wm-second"), ("down", "wm-third"), ("left", "wm-second")):
            a, b = box("wm-first"), box(other)
            lua(f'mv.sample("swap-{way}", 1200, {{ "wm-first", "{other}" }}); wm.sample("swap-lift-{way}", 1200, {{ window = wm.window("wm-first") }})')
            filmed(f"swap-{way}", "meta_l", "shift", way)
            rows, lifts = tracks(f"swap-{way}"), samples(f"swap-lift-{way}")
            results[f"swap-{way}"] = {"lift": max(r["lift"] for r in lifts), "places": len({tuple(r["wm-first"]) for r in rows})}
            assert box("wm-first") == b and box(other) == a and near(rows[-1]["wm-first"][:4], b) and near(rows[-1][other][:4], a), (a, b, rows[-1])
            assert max(r["lift"] for r in lifts) == 3 and lifts[-1]["lift"] == 0, results
            assert hypr("activewindow")["class"] == "wm-first"
        assert boxes("wm-first") == {"wm-first": places["wm-first"]}
        # Nothing further that way.
        before = boxes("wm-first", "wm-second", "wm-third")
        combo("meta_l", "shift", "left")
        combo("meta_l", "shift", "up")
        time.sleep(0.6)
        assert boxes("wm-first", "wm-second", "wm-third") == before and hypr("configerrors") in ([], [""]), hypr("configerrors")
        # Floating ones stay out of it.
        lua('require("workspaces").toggle_floating()')
        time.sleep(0.7)
        before = boxes("wm-first", "wm-second", "wm-third")
        combo("meta_l", "shift", "right")
        time.sleep(0.6)
        assert boxes("wm-first", "wm-second", "wm-third") == before
        lua('require("workspaces").toggle_floating()')
        time.sleep(0.7)
        # A group trades places whole.
        lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-second") })); hl.dispatch(hl.dsp.group.toggle())')
        time.sleep(0.3)
        lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-first") })); for _, way in ipairs({"left","right","up","down"}) do hl.dispatch(hl.dsp.window.move({ into_group = way })) end')
        time.sleep(0.8)
        machine.log(f"group: {[(c['class'], len(c['grouped']), c['at'], c['size']) for c in hypr('clients')]}")
        group, single = box("wm-first"), box("wm-third")
        lua(f'hl.dispatch(hl.dsp.focus({{ window = wm.window("{next(c["class"] for c in hypr("clients") if c["grouped"] and not c["hidden"])}") }}))')
        lua(f'require("tile_moves").swap("{"up" if group[1] > single[1] else "down" if group[1] < single[1] - 60 else "left" if group[0] > single[0] else "right"}")')
        time.sleep(0.9)
        machine.log(f"group: {[(c['class'], len(c['grouped']), c['at'], c['size']) for c in hypr('clients')]}")
        assert len(client("wm-first")["grouped"]) == 2 and box("wm-first") == box("wm-second") and box("wm-first") != group and box("wm-third") != single, hypr("clients")
        # With Reduce motion the key does the same at once.
        lua('hl.dispatch(hl.dsp.group.toggle()); cybexos_reduced_motion(true)')
        time.sleep(0.6)
        name = hypr("activewindow")["class"]
        before = boxes("wm-first", "wm-second", "wm-third")
        for way in ("left", "right", "up", "down"):
            if box(name) == before[name]:
                combo("meta_l", "shift", way)
        assert sorted(boxes("wm-first", "wm-second", "wm-third").values()) == sorted(before.values()) and box(name) != before[name], before
        assert ask("hl.plugin.hyprbars.moves()") == "0"
        machine.log(f"swaps: {results}")
    finally:
        lua("cybexos_reduced_motion(false)")


filmed_step("two tiles trade places", step_moves_swap, reset=reset_moves_swap)
fresh()


def step_moves_strip():
    aside()
    lua('require("workspaces").set_layout(1, "scrolling")')
    for name in ("wm-first", "wm-second"):
        start(name)
        time.sleep(0.6)
    rows = opens("wm-third", "strip-open", "wm-first", "wm-second")
    apart = gaps(rows, "strip-open", "wm-second", 0, "wm-third")
    laid = boxes("wm-first", "wm-second", "wm-third")
    results["strip-open"] = {"from": rows[0]["wm-third"][0], "gap": [round(min(apart), 2), round(max(apart), 2)]}
    # Beside the last column the strip keeps 5 px more than between two: it
    # starts that much further away, to be out of sight.
    assert rows[0]["wm-third"][0] >= 1280 and max(apart) - min(apart) < 5.6, results
    # What you swap stays in view, and the strip has no holes.
    for way in ("left", "left", "right"):
        lua(f'require("tile_moves").swap("{way}")')
        film(f"moves-strip-{way}", 26, 0.018)
        time.sleep(0.3)
        x, _, w, _ = box("wm-third")
        assert x >= 0 and x + w <= 1280, (way, x, w)
        columns = sorted(box(name)[0] for name in laid)
        assert columns[1] - columns[0] == columns[2] - columns[1] == laid["wm-third"][0] - laid["wm-second"][0], columns
    lua('require("tile_moves").swap("right")')
    time.sleep(0.6)
    assert boxes("wm-first", "wm-second", "wm-third") == laid, laid
    rows = closes("wm-third", "strip-close", "wm-second")
    apart = gaps(rows, "strip-close", "wm-second", 0)
    results["strip-close"] = {"gap": [round(min(apart), 2), round(max(apart), 2)]}
    assert max(apart) - min(apart) < 5.6 and box("wm-second") == laid["wm-third"], results
    machine.log(f"strip: {results}")


filmed_step("columns in Scrolling come and go as on a strip", step_moves_strip, reset=fresh)
fresh()

with step("they survive what comes between"):
    UNLOAD = f"hyprctl -i 0 plugin unload {PLUGIN}"
    lua("hl.config({ decoration = { blur = { enabled = true } } })")

    def again():
        user(f"hyprctl -i 0 plugin load {PLUGIN}")
        load(layout="dwindle")

    def tiles(*names):
        for name in names:
            if not client(name):
                start(name)
        lua('for _, w in ipairs(hl.get_windows()) do hl.dispatch(hl.dsp.window.move({ window = w, workspace = "1", follow = false })) end; require("workspaces").focus_id(1)')
        time.sleep(0.7)

    CLOSE = 'hl.dispatch(hl.dsp.window.close({ window = wm.window("%s") }))'
    ON_OPEN = 'local once; once = hl.on("window.open", function() once:remove(); wm.later(%d, function() %s end) end)'
    tiles("wm-first", "wm-second")
    # The one that pushes goes, and the one that is pushed out loses its pusher.
    lua(ON_OPEN % (60, CLOSE % "wm-second"))
    launch("wm-third")
    assert wait(lambda: client("wm-second") is None, 20)
    alive("the pusher closes while a tile comes in")
    lua(f'{CLOSE % "wm-third"}; wm.later(40, function() {CLOSE % "wm-first"} end)')
    assert wait(lambda: not hypr("clients"), 10)
    alive("all of them close at once")
    tiles("wm-first", "wm-second")
    # The plugin goes in the middle of each: one comes in as another goes, and one
    # is taken along as two trade places.
    lua(ON_OPEN % (1, CLOSE % "wm-first"))
    launch("wm-third")
    assert wait(lambda: client("wm-third"), 20, 0.01)
    user(UNLOAD)
    alive("unloading while a tile comes in and one goes")
    again()
    tiles("wm-first", "wm-second")
    lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-second") })); require("tile_moves").swap("left"); require("tile_moves").swap("right"); require("workspaces").move(nil, 2)')
    user(UNLOAD)
    alive("unloading while a window is taken along, still lifted")
    again()
    # The window goes while it is taken along; a reload in the middle of all three.
    tiles("wm-first", "wm-second", "wm-third")
    lua(f'hl.dispatch(hl.dsp.focus({{ window = wm.window("wm-second") }})); require("workspaces").move(nil, 2); wm.later(60, function() {CLOSE % "wm-second"} end)')
    assert wait(lambda: client("wm-second") is None, 10)
    alive("closing while it is taken along")
    tiles("wm-first", "wm-second", "wm-third")
    lua(f'require("tile_moves").swap("left"); require("workspaces").move(nil, 2); {CLOSE % "wm-first"}')
    reload(layout="dwindle")
    alive("a reload in the middle")
    # On a turned display with another scale.
    try:
        lua(f'hl.monitor({{ output = "{output}", mode = "preferred", position = "0x0", scale = 1.25, transform = 1 }})')
        time.sleep(1.2)
        tiles("wm-first", "wm-second")
        lua(ON_OPEN % (500, CLOSE % "wm-flown"))
        launch("wm-flown")
        film("moves-turned", 90, 0.018)
        lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-second") })); require("workspaces").move(nil, 2)')
        film("moves-turned-take", 26, 0.018)
        alive("a turned display")
    finally:
        lua(f'hl.monitor({{ output = "{output}", mode = "preferred", position = "0x0", scale = 1, transform = 0 }})')
        time.sleep(1.2)
    try:
        lua("cybexos_reduced_motion(true)")
        lua(CLOSE % "wm-second")
        assert ask("hl.plugin.hyprbars.moves()") == "0"
    finally:
        lua("cybexos_reduced_motion(false)")
fresh()
