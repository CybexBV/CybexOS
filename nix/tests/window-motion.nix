# How windows move (desktop/hypr/looknfeel.lua, window_flight.lua and the
# titlebars plugin), in a real Hyprland session: springs that turn back
# without a jolt, workspaces that slide as one strip, a window that grows out
# of the icon it was started from and shrinks into the dock and back, and the
# lift of a window that is dragged. Everything must end exactly where it would
# have without them, leave nothing on the screen, and survive windows that
# close and a plugin that is unloaded halfway.
#
# The shell's half (which icon is where) is played by hyprctl here, except in
# the step with the real dock and launcher, where the pointer clicks an icon.
# Positions are sampled inside Hyprland, every 4 ms, and what happens at a turn
# is judged by what is the same however busy the host is. Each movement is also
# filmed, for a person to look at: the frames are beside the log, packed.
# The desktop it runs in is motion-session.nix.
{ pkgs, module }:
let
  session = import ./motion-session.nix { inherit pkgs module; };
  inherit (session) first second third flown;
  hideDock = pkgs.writeShellScript "cybexos-motion-hide-dock" ''
    file=$HOME/.config/cybexos/shell.json
    ${pkgs.jq}/bin/jq '.dockAutoHide = true' "$file" > "$file.new" && mv "$file.new" "$file"
  '';
  showDock = pkgs.writeShellScript "cybexos-motion-show-dock" ''
    file=$HOME/.config/cybexos/shell.json
    ${pkgs.jq}/bin/jq 'del(.dockAutoHide)' "$file" > "$file.new" && mv "$file.new" "$file"
  '';
in pkgs.testers.runNixOSTest (session.over {
  name = "cybexos-window-motion";
  # A hang fails here, not after the driver's hour (and its retry): about
  # three times this test's run in the full check, at least 10 minutes.
  globalTimeout = 900;
  script = ''
    machine.log("animations: " + user("hyprctl -i 0 animations | grep -A5 -e windows -e workspaces | head -60"))
    start("${first}", "wm-first")
    lua('wm.place("wm-first", 60, 130, 520, 360)')
    # The guide's own notifications leave first.
    time.sleep(8)
    move(1240, 780, 0.5)

    # Blur drawn by the processor holds Hyprland up for half a second whenever
    # a window appears: too long to see how it does. The interruptions below
    # have it back.
    lua("hl.config({ decoration = { blur = { enabled = false } } })")

    def halfway(name, begin, tries=5):
        """Runs `begin` until its turn came in the middle of the movement: a busy
        host stands still now and then for longer than that takes. Returns what
        was sampled, and the moments just before and just after the turn."""
        for _ in range(tries):
            begin()
            rows, (before, after) = samples(name), samples(f"{name}-turn")
            if before["at"] - rows[0]["at"] < 200:
                break
            machine.log(f"window-motion: {name} turned after {before['at'] - rows[0]['at']:.0f} ms: again")
        return rows, before, after

    def reset_window_first():
        lua('hl.plugin.hyprbars.motion({ correct = true }); wm.place("wm-first", 60, 130, 520, 360)')
        time.sleep(0.9)

    def step_window_turn():
        for name, correct in (("plain", "false"), ("carried", "true")):
            lua(f"hl.plugin.hyprbars.motion({{ correct = {correct} }})")

            def there_and_back():
                lua('wm.place("wm-first", 60, 130)')
                time.sleep(0.9)
                lua(f'local first = {{ window = wm.window("wm-first") }}; wm.sample("window-{name}", 1200, first); wm.place("wm-first", 700, 130); '
                    f'wm.turn("window-{name}-turn", 130, first, function() wm.place("wm-first", 60, 130) end)')
                film(f"turn-{name}")

            rows, before, after = halfway(f"window-{name}", there_and_back)
            # Its speed is a share of the way it goes: 640 px there, and back what it has done.
            results[f"window-{name}"] = {"before": round(before["speed"] * 640), "after": round(after["speed"] * (60 - before["x"])),
                                         "jolt": round(jolt(rows)), "farthest": max(r["x"] for r in rows)}
            assert abs(rows[-1]["x"] - 60) < 0.5 and box("wm-first")[0] == 60, rows[-1]
        machine.log(f"window: {results}")
        plain, carried = results["window-plain"], results["window-carried"]
        assert plain["after"] < 0 < plain["before"] and carried["before"] > 0, results
        assert abs(carried["after"] - carried["before"]) < 2 + carried["before"] * 0.02, results

    filmed_step("a window turned back halfway keeps its pace", step_window_turn, reset=reset_window_first)

    def step_arrival():
        try:
            lua('wm.sample("arrival", 1200, { window = wm.window("wm-first") }); wm.place("wm-first", 700, 330, 420, 300)')
            rows = samples("arrival")
            assert abs(max(r["x"] for r in rows) - 700) < 2 and abs(rows[-1]["x"] - 700) < 0.5 and abs(rows[-1]["w"] - 420) < 0.5, rows[-1]
            began = rows[0]["at"]
            results["arrival"] = {"ms": round(next(r["at"] for r in rows if abs(r["x"] - 700) < 1) - began), "over": round(max(r["x"] for r in rows) - 700, 2)}
        finally:
            lua('wm.place("wm-first", 60, 130, 520, 360)')

    filmed_step("an arrival passes its place by less than two pixels", step_arrival, reset=reset_window_first)

    def reset_workspaces():
        lua('hl.plugin.hyprbars.motion({ correct = true }); require("workspaces").focus_id(1)')
        time.sleep(0.9)

    def step_workspaces():
        try:
            for number, (command, name) in enumerate((("${second}", "wm-second"), ("${third}", "wm-third")), 2):
                lua(f'require("workspaces").focus_id({number})')
                if not client(name):
                    start(command, name)
            time.sleep(1)
            for name, correct in (("plain", "false"), ("carried", "true")):
                lua(f"hl.plugin.hyprbars.motion({{ correct = {correct} }})")
                for path, goals in (("back", (1, 2, 1)), ("on", (1, 2, 3))):
                    lua(f'require("workspaces").focus_id({goals[0]})')
                    time.sleep(0.9)
                    lua("".join(f'wm.sample("{path}-{name}-{n}", 1200, {{ workspace = "{n}" }}); ' for n in (1, 2, 3))
                        + f'require("workspaces").focus_id({goals[1]}); '
                        f'wm.turn("{path}-{name}-turn", 130, {{ workspace = "2" }}, function() require("workspaces").focus_id({goals[2]}) end)')
                    film(f"workspaces-{path}-{name}")
                    tracks = {n: samples(f"{path}-{name}-{n}") for n in (1, 2, 3)}
                    came = tracks[goals[2]]
                    assert abs(came[-1]["x"]) < 0.5, came[-1]
                    # The two that are to be seen from the turn on: how far apart.
                    turned = samples(f"{path}-{name}-turn")[1]["at"]
                    apart = [abs(b["x"] - a["x"]) for a in tracks[2] for b in came
                             if a["at"] > turned and abs(a["at"] - b["at"]) < 0.2 and (abs(a["x"]) < 1300 or abs(b["x"]) < 1300)]
                    results[f"workspaces-{path}-{name}"] = {"leap": round(max(abs(b["x"] - a["x"]) for a, b in zip(came, came[1:]) if abs(a["x"]) < 1200)),
                                                            "apart": [round(min(apart)), round(max(apart))]}
            lua('require("workspaces").focus_id(1)')
            machine.log(f"workspaces: {results}")
            for path in ("back", "on"):
                low, high = results[f"workspaces-{path}-carried"]["apart"]
                assert 1304 - 12 <= low and high <= 1304 + 12, results
            time.sleep(0.8)
        finally:
            lua('hl.plugin.hyprbars.motion({ correct = true }); require("workspaces").focus_id(1)')

    filmed_step("workspaces turn back and go on as one strip", step_workspaces, reset=reset_workspaces)

    def close_scratchpad():
        if hypr("monitors")[0]["specialWorkspace"]["name"] == "special:scratchpad":
            lua('hl.dispatch(hl.dsp.workspace.toggle_special("scratchpad"))')
            time.sleep(0.9)

    def reset_scratchpad():
        close_scratchpad()
        lua('hl.plugin.hyprbars.motion({ correct = true })')

    def step_scratchpad():
        lua('hl.dispatch(hl.dsp.window.move({ workspace = "special:scratchpad", follow = false, window = wm.window("wm-third") }))')
        toggle = 'hl.dispatch(hl.dsp.workspace.toggle_special("scratchpad"))'
        close_scratchpad()
        for name, correct in (("plain", "false"), ("carried", "true")):
            lua(f"hl.plugin.hyprbars.motion({{ correct = {correct} }})")

            def away_and_back():
                lua(toggle)
                time.sleep(0.9)
                lua(f'local pad = {{ workspace = "special:scratchpad" }}; wm.sample("scratchpad-{name}", 1200, pad); {toggle}; '
                    f'wm.turn("scratchpad-{name}-turn", 120, pad, function() {toggle} end)')
                samples(f"scratchpad-{name}")
                lua(toggle)
                time.sleep(0.9)

            rows, before, after = halfway(f"scratchpad-{name}", away_and_back)
            assert abs(rows[-1]["y"]) < 0.5, rows[-1]
            results[f"scratchpad-{name}"] = {"left at": round(before["y"]), "came from": round(after["y"])}
        machine.log(f"scratchpad: {results}")
        # Without that it starts all over again, from the far end.
        assert abs(results["scratchpad-carried"]["came from"]) < abs(results["scratchpad-plain"]["came from"]) * 0.95, results

    try:
        filmed_step("the scratchpad, called back while it leaves, comes from where it is", step_scratchpad, reset=reset_scratchpad)
    finally:
        close_scratchpad()
        lua('hl.plugin.hyprbars.motion({ correct = true }); hl.dispatch(hl.dsp.window.move({ workspace = "3", follow = false, window = wm.window("wm-third") }))')
        time.sleep(0.5)

    time.sleep(0.5)
    desktop = dump("desktop")

    def reset_flown_open():
        lua("cybexos_optical_effects(false); __cybexos_window_flight.started = {}")
        if client("wm-flown"):
            close("wm-flown")
            assert wait(lambda: client("wm-flown") is None, 10)
        time.sleep(0.8)

    def step_open_flight():
        # As it opens by itself. (A next one lies a little further: they cascade.)
        start("${flown}", "wm-flown")
        time.sleep(1)
        plain = box("wm-flown")
        close("wm-flown")
        assert wait(lambda: client("wm-flown") is None, 10)
        time.sleep(0.8)
        assert differs(desktop, dump("before-flight")) < NOISE
        spec = "names = { \"WM-Flown\" }, prefixes = {}, x = 798, y = 731, w = 46, h = 46, seconds = 20"
        lua("cybexos_optical_effects(true)")  # with the light on its edge
        try:
            lua(f'wm.follow("wm-flown", "opened", 1200); assert(wm.started({{ {spec} }}))')
            user("hyprctl -i 0 dispatch " + shlex.quote('hl.dsp.exec_cmd("${flown}")'))
            film("open", 80, 0.018)
            assert wait(lambda: client("wm-flown"), 40, 0.01)
            rows = samples("opened")
            first_row, last = rows[0], rows[-1]
            results["opened"] = {"from": first_row, "to": last, "plain": plain}
            machine.log(f"opened: {results['opened']}")
            assert abs(first_row["x"] + first_row["w"] / 2 - 821) < 40 and first_row["w"] < 130, first_row
            assert abs(first_row["w"] / first_row["h"] - plain[2] / plain[3]) < 0.1, "squashed"
            assert [last[k] for k in "xywh"] == box("wm-flown") and [last["w"], last["h"]] == plain[2:], (last, plain)
        finally:
            lua("cybexos_optical_effects(false)")
        # Spent: the next one opens in its place.
        close("wm-flown")
        assert wait(lambda: client("wm-flown") is None, 10)
        lua('wm.follow("wm-flown", "opened-plain", 600)')
        start("${flown}", "wm-flown")
        assert samples("opened-plain")[0]["w"] > plain[2] * 0.8

    filmed_step("an app grows out of the icon it was started from", step_open_flight, reset=reset_flown_open)

    def reset_flown_dock():
        if not client("wm-flown"):
            start("${flown}", "wm-flown")
            time.sleep(0.9)
        elif client("wm-flown")["workspace"]["name"] == "special:cybexos-minimized":
            addr = client("wm-flown")["address"]
            lua(f'require("workspaces").restore("{addr}")')
            assert wait(lambda: client("wm-flown")["workspace"]["name"] != "special:cybexos-minimized", 10)
            time.sleep(0.9)
        lua(f'wm.dock("{output}", {{}})')
        time.sleep(0.5)

    def step_dock_flight():
        address, plain = client("wm-flown")["address"], box("wm-flown")
        window = 'require("workspaces")'
        lua(f'assert(wm.dock("{output}", {{ ["{address}"] = {{ x = 798, y = 731, w = 46, h = 46 }} }}))')
        time.sleep(0.5)
        lua(f'{window}.minimize("{address}"); wm.flying = hl.plugin.hyprbars.flight()')
        assert ask("wm.flying") == "1", "no picture flew"
        film("minimize-late", 4)
        assert client("wm-flown")["workspace"]["name"] == "special:cybexos-minimized", client("wm-flown")
        time.sleep(0.6)
        assert ask("hl.plugin.hyprbars.flight()") == "0"
        assert differs(desktop, dump("minimized")) < NOISE, "something stayed on the screen"
        lua(f'{window}.restore("{address}"); wm.sample("restored", 1200, {{ window = wm.window("wm-flown") }})')
        film("restore", 26)
        rows = samples("restored")
        assert box("wm-flown") == plain, (box("wm-flown"), plain)
        assert min(r["w"] for r in rows) < plain[2] * 0.6 and near([rows[-1][k] for k in "xywh"], plain), rows[-1]
        time.sleep(0.4)
        # Again, filmed from the first moment.
        lua(f'wm.later(60, function() {window}.minimize("{address}") end)')
        film("minimize", 26)
        time.sleep(0.5)
        # Called back halfway: out of its own picture.
        lua(f'{window}.restore("{address}")')
        time.sleep(0.9)
        lua(f'wm.sample("called-back", 1200, {{ window = wm.window("wm-flown") }}); {window}.minimize("{address}"); '
            f'wm.later(150, function() {window}.restore("{address}") end)')
        film("called-back", 26)
        rows = samples("called-back")
        assert near([rows[-1][k] for k in "xywh"], plain), rows[-1]
        # With neither a dock nor a bar there, as before. (tiling-bar.py has the bar.)
        lua(f'wm.dock("{output}", {{}}); {window}.minimize("{address}"); wm.flying = hl.plugin.hyprbars.flight()')
        assert ask("wm.flying") == "0"
        time.sleep(0.6)
        lua(f'{window}.restore("{address}")')
        time.sleep(0.9)
        assert box("wm-flown") == plain

    filmed_step("it flies into the dock, and back out of it", step_dock_flight, reset=reset_flown_dock)

    def reset_scaled_turned():
        lua(f'hl.monitor({{ output = "{output}", mode = "preferred", position = "0x0", scale = 1, transform = 0 }})')
        time.sleep(1.5)
        reset_flown_dock()

    def step_scaled_turned():
        address = client("wm-flown")["address"]
        for name, scale, transform in (("scaled", 1.25, 0), ("turned", 1, 1)):
            lua(f'hl.monitor({{ output = "{output}", mode = "preferred", position = "0x0", scale = {scale}, transform = {transform} }})')
            time.sleep(1.5)
            wide, high = (1024, 640) if name == "scaled" else (800, 1280)
            lua(f'wm.place("wm-flown", 100, 90, 600, 320); wm.dock("{output}", {{ ["{address}"] = {{ x = {wide - 200}, y = {high - 60}, w = 40, h = 40 }} }})')
            lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-flown") }))')
            time.sleep(0.9)
            there = dump(f"{name}-before")
            lua(f'wm.later(60, function() require("workspaces").minimize("{address}") end)')
            film(f"{name}-minimize", 22)
            assert client("wm-flown")["workspace"]["name"] == "special:cybexos-minimized", client("wm-flown")
            lua(f'wm.later(60, function() require("workspaces").restore("{address}"); hl.dispatch(hl.dsp.focus({{ window = wm.window("wm-flown") }})) end)')
            film(f"{name}-restore", 26)
            time.sleep(0.6)
            assert box("wm-flown") == [100, 90, 600, 320], box("wm-flown")
            # And drawn there again. On the turned display the bar is at the left,
            # and the window's titlebar, which fits its title only when it is
            # drawn anew.
            results[f"{name}-differs"] = differs(there, dump(f"{name}-after"), left=96 if name == "turned" else 0)
            assert results[f"{name}-differs"] < NOISE, results
        machine.log(f"displays: {results}")

    filmed_step("on a scaled and on a turned display", step_scaled_turned, reset=reset_scaled_turned)
    lua(f'hl.monitor({{ output = "{output}", mode = "preferred", position = "0x0", scale = 1, transform = 0 }})')
    time.sleep(1.5)
    lua('wm.place("wm-flown", 278, 195, 819, 464); wm.place("wm-first", 60, 130, 520, 360)')
    time.sleep(0.9)

    def grab(name, x, y, held="meta_l"):
        """Takes a window and carries it a bit, still in the hand."""
        move(x, y, 0.2)
        if held:
            key(held, True)
        button(True)
        for step in range(1, 11):
            move(x + 6 * step, y - 3 * step, 0.015)

    def release(held="meta_l"):
        button(False)
        if held:
            key(held, False)

    def lift(name):
        return float(ask(f'hl.plugin.hyprbars.motion({{ window = wm.window("{name}") }}).lift'))

    def lifted(name, height):
        return wait(lambda: lift(name) == height, 4)

    def reset_drag():
        lua('wm.place("wm-flown", 278, 195, 819, 464); wm.place("wm-first", 60, 130, 520, 360)')
        move(1240, 780, 0.5)
        time.sleep(0.9)

    def step_drag_shadow():
        for name, held in (("wm-flown", "meta_l"), ("wm-flown", None)):
            left, top, wide, high = box(name)
            how = "key" if held else "titlebar"
            grab(name, left + wide // 2, top + high // 2 if held else top - 17, held)
            assert lifted(name, 3), (how, lift(name), hypr("clients"))
            time.sleep(0.2)
            left, top, wide, high = box(name)
            under = (left + 60, min(top + high + 14, 780), wide - 120, 18)
            dark = light(dump(f"drag-{how}-held"), *under)
            release(held)
            film(f"drag-{how}-release", 20)
            assert lifted(name, 0), (how, lift(name))
            time.sleep(0.2)
            settled = light(dump(f"drag-{how}-after"), *under)
            results[f"drag-{how}"] = {"held": round(dark, 1), "settled": round(settled, 1)}
            machine.log(f"drag {how}: {results[f'drag-{how}']}")
            assert dark < settled - 3, results
        # Nothing of it stays: the same place, never lifted since.
        left, top, wide, high = box("wm-flown")
        lua(f'wm.place("wm-flown", {left} - 200, {top})')
        time.sleep(0.9)
        lua(f'wm.place("wm-flown", {left}, {top})')
        time.sleep(0.9)
        assert differs(out / "drag-titlebar-after.ppm", dump("drag-again")) < NOISE

    filmed_step("a dragged window rises over a deeper shadow, and settles", step_drag_shadow, reset=reset_drag)

    def reset_drag_tiled():
        lua('require("workspaces").set_layout(1, "floating")')
        time.sleep(0.8)

    def step_drag_tiled():
        try:
            lua('require("workspaces").set_layout(1, "dwindle")')
            time.sleep(1)
            left, top, wide, high = box("wm-flown")
            grab("wm-flown", left + wide // 2, top + high // 2)
            assert lifted("wm-flown", 3), lift("wm-flown")
            dump("drag-tiled-held")
            release()
            film("drag-tiled-release", 24)
            assert lifted("wm-flown", 0), lift("wm-flown")
            time.sleep(0.2)
            assert not client("wm-flown")["floating"], client("wm-flown")
            # Resizing lifts nothing.
            left, top, wide, high = box("wm-flown")
            key("shift", True)
            grab("wm-flown", left + wide // 2, top + high // 2)
            assert lift("wm-flown") == 0
            release()
            key("shift", False)
        finally:
            lua('require("workspaces").set_layout(1, "floating")')

    filmed_step("a tiled window can be lifted out of its place", step_drag_tiled, reset=reset_drag_tiled)

    def reset_dock_and_launcher():
        user("${showDock}")
        combo("esc")
        for extra in ("folio", "wm-notes"):
            if client(extra):
                close(extra)
                assert wait(lambda: client(extra) is None, 10)
        reset_flown_dock()
        move(1240, 780, 0.5)

    def step_real_dock_and_launcher():
        # Hyprland reads its configuration again, and the shell, which hears of
        # that, says once more where its icons are.
        reload(alone=False)
        lua("hl.config({ decoration = { blur = { enabled = false } } })")

        def icon(name):
            """Where Hyprland takes the dock's icon of that window to be."""
            assert wait(lambda: ask(f'wm.icon("{name}")') != "nil", 20), f"the dock never said where {name}'s icon is"
            return [float(number) for number in ask(f'wm.icon("{name}")').split()]

        def middle(spot):
            return spot[0] + spot[2] / 2, spot[1] + spot[3] / 2

        def click():
            send({"type": "btn", "data": {"down": True, "button": "left"}})
            time.sleep(0.03)
            send({"type": "btn", "data": {"down": False, "button": "left"}})

        def grows(name, spot):
            """All of it lies on the way from that icon to where it belongs."""
            rows = samples(name)
            to, x, y = rows[-1], *middle(spot)
            small = min(rows, key=lambda row: row["w"])
            results[name] = {"icon": spot, "from": small, "to": to}
            machine.log(f"{name}: {results[name]}")
            for row in rows:
                done = (row["w"] - spot[2]) / (to["w"] - spot[2])
                assert abs(row["x"] + row["w"] / 2 - (x + (to["x"] + to["w"] / 2 - x) * done)) < 2, (name, row, results[name])
                assert abs(row["y"] + row["h"] / 2 - (y + (to["y"] + to["h"] / 2 - y) * done)) < 2, (name, row, results[name])
            assert small["w"] < to["w"] * 0.9, results[name]

        lua('hl.dispatch(hl.dsp.focus({ window = wm.window("wm-flown") }))')
        plain, spot = box("wm-flown"), icon("wm-flown")
        move(*middle(spot), 1)
        dump("dock-pointed")
        # A click on the icon of the window in use minimizes it: were the icon
        # somewhere else, the click would miss. The next one brings it back.
        click()
        film("dock-minimize", 34)
        assert wait(lambda: client("wm-flown")["workspace"]["name"] == "special:cybexos-minimized", 4), client("wm-flown")
        time.sleep(0.6)
        lua('wm.sample("dock-restored", 1600, { window = wm.window("wm-flown") })')
        click()
        film("dock-restore", 40)
        grows("dock-restored", spot)
        assert box("wm-flown") == plain, (box("wm-flown"), plain)

        # Files is pinned: two icons and the line before the first window's.
        first_icon, next_icon = icon("wm-first"), icon("wm-second")
        pitch = next_icon[0] - first_icon[0]
        files = [first_icon[0] - pitch * 2.22, *first_icon[1:]]
        move(*middle(files), 1)
        lua('wm.follow("folio", "dock-started", 1600)')
        click()
        film("dock-start", 110, 0.018)
        assert wait(lambda: client("folio"), 40), hypr("clients")
        grows("dock-started", files)

        # An app without an icon in the dock comes out of its row in the launcher.
        close("folio")
        assert wait(lambda: client("folio") is None, 10)
        move(1240, 780, 0.5)
        key("meta_l", True)
        key("spc", True)
        key("spc", False)
        key("meta_l", False)
        time.sleep(1)
        machine.send_chars("fjord", delay=0.05)
        time.sleep(1)
        dump("launcher-found")
        surface = 'hl.get_layers({ namespace = "qs-launcher" })[1]'
        left, top, wide, high = (float(ask(f"{surface}.{key}")) for key in "xywh")
        lua('wm.follow("wm-notes", "launcher-started", 1600)')
        key("ret", True)
        key("ret", False)
        expected = ask("wm.expected()")
        film("launcher-start", 80, 0.018)
        assert wait(lambda: client("wm-notes"), 40), hypr("clients")
        assert expected != "nil", "the launcher never said where its icon was"
        row = [float(number) for number in expected.split()]
        assert left < row[0] < left + 90 and top < row[1] < top + high, (row, left, top, wide, high)
        grows("launcher-started", row)
        close("wm-notes")
        assert wait(lambda: client("wm-notes") is None, 10)

        # A dock that hides itself: into the edge of the screen, where it waits.
        user("${hideDock}")
        assert wait(lambda: middle(icon("wm-flown"))[1] > 790, 8), icon("wm-flown")
        address, plain = client("wm-flown")["address"], box("wm-flown")
        lua(f'require("workspaces").minimize("{address}"); wm.flying = hl.plugin.hyprbars.flight()')
        assert ask("wm.flying") == "1", "no picture flew to the hidden dock"
        film("dock-hidden", 22)
        time.sleep(0.4)
        lua(f'require("workspaces").restore("{address}"); wm.sample("edge-restored", 1200, {{ window = wm.window("wm-flown") }})')
        grows("edge-restored", icon("wm-flown"))
        assert box("wm-flown") == plain, (box("wm-flown"), plain)

    filmed_step("the real dock and launcher: out of the icon clicked, into it and back", step_real_dock_and_launcher, reset=reset_dock_and_launcher)

    # ---- interrupted ----------------------------------------------------------
    reload()

    def ready():
        """wm-flown, in the dock's list."""
        if not client("wm-flown"):
            start("${flown}", "wm-flown")
            time.sleep(0.8)
        address = client("wm-flown")["address"]
        lua(f'wm.dock("{output}", {{ ["{address}"] = {{ x = 798, y = 731, w = 46, h = 46 }} }})')
        return address

    lua("hl.config({ decoration = { blur = { enabled = true } } })")

    ANNOUNCE = 'wm.started({ names = { "wm-flown" }, x = 798, y = 731, w = 46, h = 46, seconds = 20 })'
    UNLOAD = f"hyprctl -i 0 plugin unload {PLUGIN}"

    def again():
        user(f"hyprctl -i 0 plugin load {PLUGIN}")
        load()

    with step("a window closes in the middle of each"):
        address = ready()
        lua(f'require("workspaces").minimize("{address}"); hl.dispatch(hl.dsp.window.close({{ window = wm.window("wm-flown") }}))')
        assert wait(lambda: client("wm-flown") is None, 10)
        alive("closing while it flies away")
        lua(ANNOUNCE)
        user("hyprctl -i 0 dispatch " + shlex.quote('hl.dsp.exec_cmd("${flown}")'))
        assert wait(lambda: client("wm-flown"), 40, 0.01)
        close("wm-flown")
        assert wait(lambda: client("wm-flown") is None, 10)
        alive("closing while it opens")
        ready()
        left, top, wide, high = box("wm-flown")
        grab("wm-flown", left + wide // 2, top + high // 2)
        close("wm-flown")
        assert wait(lambda: client("wm-flown") is None, 10)
        move(500, 500)
        release()
        alive("closing in the hand")
        time.sleep(0.5)
        dump("after-closing")

    with step("the plugin goes in the middle of each"):
        address = ready()
        lua(f'require("workspaces").minimize("{address}")')
        user(UNLOAD)
        time.sleep(0.6)
        alive("unloading while a picture flies")
        again()
        lua(f'require("workspaces").restore("{address}")')
        time.sleep(0.8)
        lua('wm.place("wm-first", 700, 130); require("workspaces").focus_id(2)')
        user(UNLOAD)
        lua('require("workspaces").focus_id(1)')
        alive("unloading while windows and workspaces move")
        again()
        ready()
        left, top, wide, high = box("wm-flown")
        grab("wm-flown", left + wide // 2, top + high // 2)
        user(UNLOAD)
        move(600, 400)
        release()
        alive("unloading with a window in the hand")
        again()
        close("wm-flown")
        assert wait(lambda: client("wm-flown") is None, 10)
        lua(ANNOUNCE)
        user("hyprctl -i 0 dispatch " + shlex.quote('hl.dsp.exec_cmd("${flown}")'))
        assert wait(lambda: client("wm-flown"), 40, 0.01)
        user(UNLOAD)
        alive("unloading while a window opens")
        again()

    with step("a reload in the middle, and none of it with Reduce motion"):
        address = ready()
        lua(f'require("workspaces").minimize("{address}")')
        reload()
        alive("a reload while a picture flies")
        lua(f'require("workspaces").restore("{address}")')
        address = ready()
        lua("cybexos_reduced_motion(true)")
        lua(f'require("workspaces").minimize("{address}"); wm.flying = hl.plugin.hyprbars.flight()')
        assert ask("wm.flying") == "0"
        lua(f'require("workspaces").restore("{address}"); cybexos_reduced_motion(false)')
        alive("Reduce motion")

  '';
})
