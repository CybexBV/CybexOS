# The desktop that the tests of movement share (window-motion.nix and
# tiling-motion.nix), and what they are written with: windows with words in
# them, a pointer and keys through QEMU, films made of screendumps, and `wm`,
# functions inside Hyprland's own configuration (`helper` below) that sample
# where things are every 4 ms. A test is
#   pkgs.testers.runNixOSTest (session.over { name = ; globalTimeout = ; script = ; })
# Its script starts with the shell and the plugin there, on workspace 1 in the
# Floating layout; the frames are packed and the logs checked after it.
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
  helper = pkgs.writeText "cybexos-motion.lua" ''
    wm = { rows = {}, timers = {}, listeners = {} }
    function wm.clear()
      for _, timer in ipairs(wm.timers) do pcall(function() timer:set_enabled(false) end) end
      wm.timers = {}
      for _, once in pairs(wm.listeners) do pcall(function() once:remove() end) end
      wm.listeners = {}
      wm.rows = {}
    end
    -- From here on this test says where the icons are, and nobody else; the bar has no place for a window.
    function wm.alone()
      local flight = require("window_flight")
      wm.dock, wm.started = flight.dock, flight.started
      for _, name in ipairs({ "dock", "started", "bar" }) do flight[name] = function() return true end end
      __cybexos_window_flight.docks, __cybexos_window_flight.started, __cybexos_window_flight.bars = {}, {}, {}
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
      if wm.listeners[class] then pcall(function() wm.listeners[class]:remove() end); wm.listeners[class] = nil end
      local once
      once = hl.on("window.open", function(window)
        if window.class ~= class then return end
        once:remove()
        wm.listeners[class] = nil
        wm.sample(name, ms, { window = window })
      end)
      wm.listeners[class] = once
    end
  '';
in {
  inherit app first second third flown notes helper;
  over = { script, ... }@test: removeAttrs test [ "script" ] // {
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
    from collections.abc import Callable
    from contextlib import contextmanager
    from pathlib import Path
    from typing import Any

    out = machine.out_dir
    PLUGIN = "/etc/cybexos/titlebars.so"
    # Rounded corners come out a little different each time they are redrawn: some
    # sixty pixels. A shadow or a picture that stays is thousands.
    NOISE = 300
    results: dict[str, Any] = {}
    # What start() below runs, by the class of its window.
    APPS = {"wm-first": "${first}", "wm-second": "${second}", "wm-third": "${third}", "wm-flown": "${flown}"}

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

    def near(a, b, by=1.0):
        """The same place, give or take what a spring has left when a film ends: a busy host is later."""
        return max(abs(p - q) for p, q in zip(a, b, strict=True)) < by

    def start(command, name=""):
        """An app, by its command and the class of its window, or one of APPS by its name."""
        command, name = (command, name) if name else (APPS[command], command)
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

    def combo(*names):
        """A shortcut, pressed and let go."""
        for name in names:
            key(name, True)
        for name in reversed(names):
            key(name, False)

    def move(x, y, pause=0.02):
        def axis(name, value, extent):
            return {"type": "abs", "data": {"axis": name, "value": max(0, min(32767, round(value * 32767 / (extent - 1))))}}
        send(axis("x", x, 1280), axis("y", y, 800))
        time.sleep(pause)

    def away(pause=0.3):
        """The pointer out of the way of what is compared. Hyprland may have put it somewhere else
        since the last time, and the kernel doesn't pass on a place it has passed on before."""
        move(1200, 770)
        move(1240, 780, pause)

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

    def differs(a, b, top=48, bottom=712, left=0, right=1280):
        """How many pixels between the bar and the dock are not the same."""
        first, second = pixels(a), pixels(b)
        return sum(1 for i in range(top * 1280 * 3, bottom * 1280 * 3, 3) if left <= i // 3 % 1280 < right and first[i:i + 3] != second[i:i + 3] and any(abs(first[i + c] - second[i + c]) > 6 for c in range(3)))

    failures: list[str] = []
    retries: list[str] = []

    def release_inputs():
        for down in ("meta_l", "shift", "ctrl", "alt"):
            key(down, False)
        button(False)

    def clear_motion_timers():
        """Cancel any lingering Lua sample/turn timers or listeners left by a failed attempt."""
        code = (
            'if type(wm) == "table" and wm.clear then wm.clear() end; '
            'if type(mv) == "table" and mv.clear then mv.clear() end'
        )
        machine.execute(f"runuser -u tester -- env {session} hyprctl -i 0 eval " + shlex.quote(code))

    @contextmanager
    def step(name):
        """A subtest; the others are judged too when one fails."""
        try:
            with subtest(name):
                yield
        except Exception as error:
            failures.append(f"{name}: {error}")
            release_inputs()

    def filmed_step(
        name: str,
        body: Callable[[], Any],
        reset: Callable[[], Any] | None = None,
        attempts: int = 2,
    ) -> None:
        """Run a motion subtest with at most one clean in-VM re-film on a transient host stall.
        Every pixel, timing and motion assertion stays identically strict; any retry is logged."""
        assert 1 <= attempts <= 2, attempts
        try:
            with subtest(name):
                for attempt in range(1, attempts + 1):
                    try:
                        body()
                        if attempt > 1:
                            retries.append(name)
                            machine.log(f"motion-retry: {name!r} passed on in-VM re-film {attempt}/{attempts}")
                        return
                    except Exception as error:
                        release_inputs()
                        clear_motion_timers()
                        if attempt >= attempts:
                            raise
                        status, pid = machine.execute("pgrep -u tester -f '[H]yprland.*--config' | head -n 1")
                        if status != 0 or pid.strip() != compositor:
                            raise
                        machine.log(
                            f"motion-retry: {name!r} failed on attempt {attempt}/{attempts} ({error}); "
                            "resetting state for single in-VM re-film"
                        )
                        if reset is not None:
                            reset()
        except Exception as error:
            failures.append(f"{name}: {error}")
            release_inputs()

    # ---- the session ----------------------------------------------------------
    def wait_for_desktop(service_timeout=600, ipc_timeout=300):
        machine.wait_until_succeeds(f"runuser -u tester -- env {session} systemctl --user is-active quickshell.service", timeout=service_timeout)
        machine.wait_until_succeeds(f"runuser -u tester -- env {session} cybexos-runtime ipc welcome status", timeout=ipc_timeout)

    wait_for_desktop()
    assert wait(lambda: json.loads(ipc("welcome", "status"))["open"], 60)
    ipc("welcome", "close")
    assert wait(lambda: ipc("wallpaper", "set", "lake.jpg") == "ok", 10), ipc("wallpaper", "list")
    compositor = machine.succeed("pgrep -u tester -f '[H]yprland.*--config' | head -n 1").strip()

    def lua_ready(timeout=30):
        """Wait for Hyprland's Lua IPC, titlebars plugin and startup modules to answer."""
        probe = "hyprctl -i 0 repl " + shlex.quote(
            'local loaded = false; '
            'for _, entry in ipairs(hl.get_loaded_plugins()) do if entry.name == "hyprbars" then loaded = true; break end end; '
            'return (loaded and type(hl.plugin.hyprbars.flight) == "function" '
            'and type(package.loaded.workspaces) == "table" '
            'and type(package.loaded.pointer_shake) == "table" '
            'and package.loaded.pointer_shake.__reload_pending == nil) and "ready" or "wait"'
        )

        def ready():
            status, reply = machine.execute(f"runuser -u tester -- env {session} {probe}")
            return status == 0 and reply.strip() == "ready"

        assert wait(ready, timeout, 0.2), "Hyprland Lua IPC did not become ready"

    def reload_hyprland(timeout=30):
        """Reload Hyprland and wait until its Lua IPC and plugins finish reloading."""
        lua('if type(package.loaded.pointer_shake) == "table" then package.loaded.pointer_shake.__reload_pending = true end')
        status, reply = machine.execute(f"runuser -u tester -- env {session} hyprctl -i 0 reload")
        if status != 0:
            machine.log(f"reload_hyprland: hyprctl reload exited {status}: {reply.strip()}")
        lua_ready(timeout)

    def load(alone=True, layout="floating"):
        """The plugin and this test's own functions; a reload forgets them."""
        lua_ready()
        lua('dofile("${helper}")')
        if alone:
            lua("wm.alone()")
        lua('require("workspaces").set_layout(1, "' + layout + '")')

    def reload(alone=True, layout="floating", timeout=30):
        """Reload Hyprland, wait for Lua IPC readiness, and restore the test helpers."""
        reload_hyprland(timeout)
        load(alone=alone, layout=layout)

    def alive(what):
        time.sleep(0.5)
        assert machine.succeed("pgrep -u tester -f '[H]yprland.*--config' | head -n 1").strip() == compositor, f"Hyprland went: {what}"
        assert hypr("configerrors") in ([], [""], [{"errors": []}]), (what, hypr("configerrors"))
        machine.log(f"still there after {what}")

    load()
    for error in ("window_flight", "window_light", "tile_marks", "tile_moves", "pointer_shake", "workspaces"):
        assert ask(f"__cybexos_{error}_error") == "nil", ask(f"__cybexos_{error}_error")
    output = hypr("monitors")[0]["name"]
    '' + script + ''
    # As frames they are gigabytes; most of one is the same as the next.
    frames = sorted(path.name for path in out.glob("*.ppm"))
    if frames:
        subprocess.run(["${pkgs.gnutar}/bin/tar", "-C", str(out), "-I", "${pkgs.zstd}/bin/zstd -3 --long=27 -T0", "--remove-files",
                        "-cf", str(out / "frames.tar.zst"), *frames], check=True)
    (out / "motion-results.json").write_text(json.dumps(results, indent=2) + "\n")
    machine.log("results: " + json.dumps(results))
    if retries:
        machine.log("retried subtests: " + json.dumps(retries))
    assert not failures, "\n".join(failures)
    machine.fail("coredumpctl --no-pager list 2>/dev/null | grep -i hyprland")
    compositor_log = machine.succeed("cat $(ls -t /run/user/*/hypr/*/hyprland.log | head -n 1) 2>/dev/null || true")
    (out / "hyprland.log").write_text(compositor_log)
    wrong = [line for line in compositor_log.splitlines() if ("ERR" in line or "CRIT" in line) and "aquamarine" not in line and any(word in line for word in ("hyprbars", "plugin", "lua", "Lua", "GL"))]
    assert not wrong, wrong[:10]
    '';
  };
}
