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
#
# The display is fixed at 1280×800 and drawn by Hyprland's software renderer,
# so this says nothing of how smooth a real GPU is.
{ pkgs, module }:
let
  text = name: lines: pkgs.writeShellScript "cybexos-motion-${name}-text" ''
    printf '${lines}'
    exec ${pkgs.coreutils}/bin/sleep 1777
  '';
  app = name: lines: "${pkgs.kitty}/bin/kitty -o confirm_os_window_close=0 -o font_size=13 --class ${name} ${text name lines}";
  first = app "wm-first" "\\n  Lofoten in March\\n\\n  Fly to Bodo on Friday,\\n  then the evening ferry.\\n";
  second = app "wm-second" "\\n  ~/Projects/fjord\\n  > npm run build\\n  built in 1.42 s\\n";
  third = app "wm-third" "\\n  Shopping\\n\\n  Bread, coffee, two lemons\\n";
  flown = app "wm-flown" "\\n  This one came out of an icon.\\n\\n  Its picture must never look squashed.\\n";
  notes = pkgs.makeDesktopItem {
    name = "wm-notes";
    desktopName = "Fjord notes";
    exec = app "wm-notes" "\\n  Fjord notes\\n\\n  Pack the rain jackets.\\n";
    icon = "accessories-text-editor";
  };
  hideDock = pkgs.writeShellScript "cybexos-motion-hide-dock" ''
    file=$HOME/.config/cybexos/shell.json
    ${pkgs.jq}/bin/jq '.dockAutoHide = true' "$file" > "$file.new" && mv "$file.new" "$file"
  '';
  helper = pkgs.writeText "cybexos-motion.lua" ''
    wm = { rows = {}, timers = {} }
    -- From here on this test says where the icons are, and nobody else.
    function wm.alone()
      local flight = require("window_flight")
      wm.dock, wm.started = flight.dock, flight.started
      for _, name in ipairs({ "dock", "started" }) do flight[name] = function() return true end end
      __cybexos_window_flight.docks, __cybexos_window_flight.started = {}, {}
    end
    function wm.window(class)
      for _, window in ipairs(hl.get_windows()) do if window.class == class then return window end end
    end
    local function show(place) return place and ("%g %g %g %g"):format(place.x, place.y, place.w, place.h) end
    -- The icon in the dock of that window, and the one the next window comes out of.
    function wm.icon(class) return show(require("window_flight").place(wm.window(class))) end
    function wm.expected() return show((__cybexos_window_flight.started[1] or {}).from) end
    function wm.later(ms, action) wm.timers[#wm.timers + 1] = hl.timer(action, { type = "oneshot", timeout = ms }) end
    local function line(spec)
      local m = hl.plugin.hyprbars.motion(spec)
      return m and ("%.2f %.2f %.2f %.2f %.2f %.6f %.2f"):format(m.at, m.x, m.y, m.w or 0, m.h or 0, m.speed, m.lift or 0)
    end
    -- Where things are for the next `ms` milliseconds, one line each time.
    function wm.sample(name, ms, spec)
      local rows = {}
      wm.rows[name] = nil
      local function look() rows[#rows + 1] = line(spec) end
      look()
      local timer = hl.timer(look, { type = "repeat", timeout = 4 })
      wm.timers[#wm.timers + 1] = timer
      wm.later(ms, function() timer:set_enabled(false); wm.rows[name] = table.concat(rows, "\n") end)
    end
    -- Does `action` in the middle of a movement, after `ms`: where the thing was
    -- and how fast it went just before that, and just after.
    function wm.turn(name, ms, spec, action)
      wm.rows[name] = nil
      wm.later(ms, function()
        local before = line(spec)
        action()
        wm.rows[name] = before .. "\n" .. line(spec)
      end)
    end
    function wm.place(class, x, y, w, h)
      local window = wm.window(class)
      if w then hl.dispatch(hl.dsp.window.resize({ x = w, y = h, relative = false, window = window })) end
      hl.dispatch(hl.dsp.window.move({ x = x, y = y, relative = false, window = window }))
    end
    -- The next window of that class, from its first moment on.
    function wm.follow(class, name, ms)
      local once
      once = hl.on("window.open", function(window)
        if window.class ~= class then return end
        once:remove()
        wm.sample(name, ms, { window = window })
      end)
    end
  '';
in pkgs.testers.runNixOSTest {
  name = "cybexos-window-motion";
  # A hang fails here, not after the driver's hour (and its retry): about
  # three times this test's run in the full check, at least 10 minutes.
  globalTimeout = 900;
  nodes.machine = { ... }: {
    imports = [ module ];
    cybexos = { enable = true; primaryUser = "tester"; features = { proprietary = false; steam = false; docker = false; }; };
    environment.systemPackages = [ notes ];
    networking.hostName = "machine";
    users.users.tester.initialPassword = "qualification-only";
    services.displayManager.autoLogin = { enable = true; user = "tester"; };
    systemd.tmpfiles.rules = [
      "d /home/tester/.config 0700 tester users -"
      "d /home/tester/.config/cybexos 0700 tester users -"
      "d /home/tester/Pictures 0755 tester users -"
      "d /home/tester/Pictures/Wallpapers 0755 tester users -"
      "L /home/tester/Pictures/Wallpapers/lake.jpg - - - - ${../../desktop/quickshell/assets/alpine/lake.jpg}"
      ''f /home/tester/.config/cybexos/shell.json 0600 tester users - {"v":30,"dock":false,"idleScreenOffMins":0,"opticalEffects":false}''
    ];
    virtualisation = {
      memorySize = 8192;
      cores = 8;
      graphics = true;
      diskSize = 4096;
      qemu.options = [ "-no-user-config" "-device virtio-vga,xres=1280,yres=800" ];
    };
    system.stateVersion = "26.05";
  };
  testScript = ''
    import json
    import shlex
    import subprocess
    import time
    from contextlib import contextmanager
    from pathlib import Path
    from typing import Any

    out = machine.out_dir
    PLUGIN = "/etc/cybexos/titlebars.so"
    # Rounded corners come out a little different each time they are redrawn: some
    # sixty pixels. A shadow or a picture that stays is thousands.
    NOISE = 300
    results: dict[str, Any] = {}

    machine.start()
    machine.wait_for_unit("display-manager.service")
    uid = machine.succeed("id -u tester").strip()
    # The shell answers later on a busy host than on a computer: the limit for VM checks (cybexos-runtime).
    session = f"XDG_RUNTIME_DIR=/run/user/{uid} HOME=/home/tester DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/{uid}/bus CYBEXOS_IPC_TIMEOUT=30"

    def user(command):
        return machine.succeed(f"runuser -u tester -- env {session} {command}")

    def ipc(*call):
        return user("cybexos-runtime ipc " + " ".join(call)).strip()

    def hypr(*query):
        return json.loads(user("hyprctl -i 0 -j " + " ".join(query)))

    def lua(code):
        """Runs it in Hyprland's configuration."""
        answer = user("hyprctl -i 0 eval " + shlex.quote(code)).strip()
        assert answer in ("ok", ""), (code, answer)

    def ask(expression):
        return user("hyprctl -i 0 repl " + shlex.quote(f"return tostring({expression})")).strip()

    def wait(predicate, timeout=10, every=0.1):
        deadline = time.monotonic() + timeout
        while True:
            value = predicate()
            if value or time.monotonic() >= deadline:
                return value
            time.sleep(every)

    def client(name) -> Any:
        return next((c for c in hypr("clients") if c["class"] == name), None)

    def box(name):
        window = client(name)
        return [*window["at"], *window["size"]]

    def start(command, name):
        user("hyprctl -i 0 dispatch " + shlex.quote(f'hl.dsp.exec_cmd("{command}")'))
        assert wait(lambda: client(name), 40), hypr("clients")

    def close(name):
        lua(f'hl.dispatch(hl.dsp.window.close({{ window = wm.window("{name}") }}))')

    def samples(name):
        """[{at, x, y, w, h, speed, lift}], once the time is over."""
        assert wait(lambda: ask(f'wm.rows["{name}"] ~= nil') == "true", 8), name
        keys = ("at", "x", "y", "w", "h", "speed", "lift")
        rows = [dict(zip(keys, map(float, line.split()))) for line in ask(f'wm.rows["{name}"]').splitlines()]
        (out / f"{name}.json").write_text(json.dumps(rows))
        return rows

    def pace(rows, key="x", over=3.0):
        """[(at, px a second)] over steps of about `over` ms."""
        steps, last = [], rows[0]
        for row in rows[1:]:
            if row["at"] - last["at"] >= over:
                steps.append((row["at"], (row[key] - last[key]) * 1000 / (row["at"] - last["at"])))
                last = row
        return steps

    def jolt(rows, key="x"):
        """The biggest change of pace from one step to the next. The spring's own
        pull is part of it: about 2000 px a second in a step here."""
        steps = pace(rows, key)
        return max(abs(b[1] - a[1]) for a, b in zip(steps, steps[1:]))

    # ---- pointer and pictures -------------------------------------------------
    def send(*events):
        assert machine.qmp_client is not None
        arguments: Any = {"events": list(events)}
        machine.qmp_client.send("input-send-event", arguments)

    def move(x, y, pause=0.02):
        def axis(name, value, extent):
            return {"type": "abs", "data": {"axis": name, "value": max(0, min(32767, round(value * 32767 / (extent - 1))))}}
        send(axis("x", x, 1280), axis("y", y, 800))
        time.sleep(pause)

    def button(down):
        send({"type": "btn", "data": {"down": down, "button": "left"}})
        time.sleep(0.05)

    def key(name, down):
        send({"type": "key", "data": {"down": down, "key": {"type": "qcode", "data": name}}})
        time.sleep(0.05)

    def dump(name) -> Path:
        path = out / f"{name}.ppm"
        machine.send_monitor_command(f"screendump {path}")
        return path

    def film(name, frames=26, every=0.02):
        """Frames named by when they were taken, in milliseconds."""
        for old in out.glob(f"{name}-[0-9]*.ppm"):
            old.unlink()
        begin = time.monotonic()
        for number in range(frames):
            time.sleep(max(0, begin + number * every - time.monotonic()))
            dump(f"{name}-{round((time.monotonic() - begin) * 1000):04d}")

    def pixels(path):
        return path.read_bytes().split(b"\n", 3)[3]

    def light(path, x, y, w, h):
        """The mean brightness of that part of the screen, 0 to 255."""
        data = pixels(path)
        part = b"".join(data[(row * 1280 + x) * 3:(row * 1280 + x + w) * 3] for row in range(y, y + h))
        return sum(part) / len(part)

    def differs(a, b, top=48, bottom=712, left=0):
        """How many pixels between the bar and the dock are not the same."""
        first, second = pixels(a), pixels(b)
        return sum(1 for i in range(top * 1280 * 3, bottom * 1280 * 3, 3) if i // 3 % 1280 >= left and first[i:i + 3] != second[i:i + 3] and any(abs(first[i + c] - second[i + c]) > 6 for c in range(3)))

    failures: list[str] = []

    @contextmanager
    def step(name):
        """A subtest; the others are judged too when one fails."""
        try:
            with subtest(name):
                yield
        except Exception as error:
            failures.append(f"{name}: {error}")
            for down in ("meta_l", "shift"):
                key(down, False)
            button(False)

    # ---- the session ----------------------------------------------------------
    machine.wait_until_succeeds(f"runuser -u tester -- env {session} systemctl --user is-active quickshell.service", timeout=600)
    machine.wait_until_succeeds(f"runuser -u tester -- env {session} cybexos-runtime ipc welcome status", timeout=300)
    assert wait(lambda: json.loads(ipc("welcome", "status"))["open"], 60)
    ipc("welcome", "close")
    assert wait(lambda: ipc("wallpaper", "set", "lake.jpg") == "ok", 10), ipc("wallpaper", "list")
    compositor = machine.succeed("pgrep -u tester -f '[H]yprland.*--config' | head -n 1").strip()

    def load(alone=True):
        """The plugin and this test's own functions; a reload forgets them."""
        assert wait(lambda: ask("type(hl.plugin.hyprbars.flight)") == "function", 10), "the plugin is not there"
        lua('dofile("${helper}")')
        if alone:
            lua("wm.alone()")
        lua('require("workspaces").set_layout(1, "floating")')

    def alive(what):
        time.sleep(0.5)
        assert machine.succeed("pgrep -u tester -f '[H]yprland.*--config' | head -n 1").strip() == compositor, f"Hyprland went: {what}"
        assert hypr("configerrors") in ([], [""], [{"errors": []}]), (what, hypr("configerrors"))
        machine.log(f"window-motion: still there after {what}")

    load()
    for error in ("window_flight", "window_light", "pointer_shake", "workspaces"):
        assert ask(f"__cybexos_{error}_error") == "nil", ask(f"__cybexos_{error}_error")
    machine.log("animations: " + user("hyprctl -i 0 animations | grep -A5 -e windows -e workspaces | head -60"))
    output = hypr("monitors")[0]["name"]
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

    with step("a window turned back halfway keeps its pace"):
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

    with step("an arrival passes its place by less than two pixels"):
        lua('wm.sample("arrival", 1200, { window = wm.window("wm-first") }); wm.place("wm-first", 700, 330, 420, 300)')
        rows = samples("arrival")
        assert abs(max(r["x"] for r in rows) - 700) < 2 and abs(rows[-1]["x"] - 700) < 0.5 and abs(rows[-1]["w"] - 420) < 0.5, rows[-1]
        began = rows[0]["at"]
        results["arrival"] = {"ms": round(next(r["at"] for r in rows if abs(r["x"] - 700) < 1) - began), "over": round(max(r["x"] for r in rows) - 700, 2)}
        lua('wm.place("wm-first", 60, 130, 520, 360)')

    with step("workspaces turn back and go on as one strip"):
        for number, (command, name) in enumerate((("${second}", "wm-second"), ("${third}", "wm-third")), 2):
            lua(f'require("workspaces").focus_id({number})')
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

    with step("the scratchpad, called back while it leaves, comes from where it is"):
        lua('hl.dispatch(hl.dsp.window.move({ workspace = "special:scratchpad", follow = false, window = wm.window("wm-third") }))')
        toggle = 'hl.dispatch(hl.dsp.workspace.toggle_special("scratchpad"))'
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
        lua('hl.dispatch(hl.dsp.window.move({ workspace = "3", follow = false, window = wm.window("wm-third") }))')
        time.sleep(0.5)

    time.sleep(0.5)
    desktop = dump("desktop")

    with step("an app grows out of the icon it was started from"):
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
        lua("cybexos_optical_effects(false)")
        # Spent: the next one opens in its place.
        close("wm-flown")
        assert wait(lambda: client("wm-flown") is None, 10)
        lua('wm.follow("wm-flown", "opened-plain", 600)')
        start("${flown}", "wm-flown")
        assert samples("opened-plain")[0]["w"] > plain[2] * 0.8

    with step("it flies into the dock, and back out of it"):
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
        assert min(r["w"] for r in rows) < plain[2] * 0.6 and [rows[-1][k] for k in "xywh"] == plain, rows[-1]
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
        assert [rows[-1][k] for k in "xywh"] == plain, rows[-1]
        # Without a dock there, as before.
        lua(f'wm.dock("{output}", {{}}); {window}.minimize("{address}"); wm.flying = hl.plugin.hyprbars.flight()')
        assert ask("wm.flying") == "0"
        time.sleep(0.6)
        lua(f'{window}.restore("{address}")')
        time.sleep(0.9)
        assert box("wm-flown") == plain

    with step("on a scaled and on a turned display"):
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

    with step("a dragged window rises over a deeper shadow, and settles"):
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

    with step("a tiled window can be lifted out of its place"):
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
        lua('require("workspaces").set_layout(1, "floating")')

    with step("the real dock and launcher: out of the icon clicked, into it and back"):
        # Hyprland reads its configuration again, and the shell, which hears of
        # that, says once more where its icons are.
        user("hyprctl -i 0 reload")
        time.sleep(1.5)
        load(alone=False)
        lua("hl.config({ decoration = { blur = { enabled = false } } })")

        def icon(name):
            """Where Hyprland takes the dock's icon of that window to be."""
            assert wait(lambda: ask(f'wm.icon("{name}")') != "nil", 10), f"the dock never said where {name}'s icon is"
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

    # ---- interrupted ----------------------------------------------------------
    user("hyprctl -i 0 reload")
    time.sleep(1.5)
    load()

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
        time.sleep(1)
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
        user("hyprctl -i 0 reload")
        time.sleep(1.5)
        load()
        alive("a reload while a picture flies")
        lua(f'require("workspaces").restore("{address}")')
        address = ready()
        lua("cybexos_reduced_motion(true)")
        lua(f'require("workspaces").minimize("{address}"); wm.flying = hl.plugin.hyprbars.flight()')
        assert ask("wm.flying") == "0"
        lua(f'require("workspaces").restore("{address}"); cybexos_reduced_motion(false)')
        alive("Reduce motion")

    # As frames they are gigabytes; most of one is the same as the next.
    frames = sorted(path.name for path in out.glob("*.ppm"))
    subprocess.run(["${pkgs.gnutar}/bin/tar", "-C", str(out), "-I", "${pkgs.zstd}/bin/zstd -3 --long=27 -T0", "--remove-files",
                    "-cf", str(out / "frames.tar.zst"), *frames], check=True)
    (out / "motion-results.json").write_text(json.dumps(results, indent=2) + "\n")
    machine.log("window-motion results: " + json.dumps(results))
    assert not failures, "\n".join(failures)
    machine.fail("coredumpctl --no-pager list 2>/dev/null | grep -i hyprland")
    compositor_log = machine.succeed("cat $(ls -t /run/user/*/hypr/*/hyprland.log | head -n 1) 2>/dev/null || true")
    (out / "hyprland.log").write_text(compositor_log)
    wrong = [line for line in compositor_log.splitlines() if ("ERR" in line or "CRIT" in line) and "aquamarine" not in line and any(word in line for word in ("hyprbars", "plugin", "lua", "Lua", "GL"))]
    assert not wrong, wrong[:10]
  '';
}
