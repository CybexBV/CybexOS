# What may cover the whole screen (desktop/quickshell/Common/ScreenCover.qml),
# in a real Hyprland session: the picture of the screen that melts away when
# dark turns to light, the dimming before an idle lock, and the black before
# the session ends. Each must show, and each must go again: a cover that stays
# is a computer that looks broken.
#
# hypridle itself dims here, ten seconds before a one-minute lock, and a real
# pointer movement (QEMU's USB tablet through QMP) lifts it; left alone, the
# session locks.
#
# On the same desktop, the small movements that need a compositor: the
# workspace mark that answers a window sent to it, the dock icon that catches
# a minimized one, an app coming to and leaving the dock, a notification going
# into the bell, dismissed ones, a turning page, and the overview following
# three fingers on a touchpad (touchpad.py). The test only holds that they end
# where they should with a clean log; it films each as frames beside its log,
# for a person to look at. And the window switcher, the dock's menu and the
# overview: only here do they show real windows, and give one the keyboard.
#
# The display is fixed at 1280×800 and drawn by Hyprland's software renderer,
# so this says nothing of how smooth a real GPU is.
{ pkgs, module }:
let
  dispatch = name: expression: pkgs.writeShellScript "cybexos-cover-${name}" ''
    exec hyprctl -i 0 dispatch '${expression}'
  '';
  terminal = name: text: dispatch "open-${name}"
    ''hl.dsp.exec_cmd("${pkgs.kitty}/bin/kitty -o confirm_os_window_close=0 -o font_size=13 --class ${name} ${pkgs.writeShellScript "cybexos-cover-${name}-text" ''
      printf '${text}'
      exec ${pkgs.coreutils}/bin/sleep 1777
    ''}")'';
  first = terminal "kitty" "\\n  Lofoten in March\\n\\n  Fly to Bodo on Friday,\\n  then the evening ferry.\\n";
  second = terminal "cxo-second" "\\n  ~/Projects/fjord\\n  > npm run build\\n  built in 1.42 s\\n";
  # Changes the saved setting as an editor would; the shell reads it again.
  idleLock = pkgs.writeShellScript "cybexos-cover-idle-lock" ''
    file=$HOME/.config/cybexos/shell.json
    ${pkgs.jq}/bin/jq '.idleLockMins = 1' "$file" > "$file.new" && mv "$file.new" "$file"
  '';
  extra = terminal "cxo-extra" "\\n  Another app\\n";
  touchpad = pkgs.writeShellScript "cybexos-cover-touchpad" ''
    exec ${pkgs.python3.withPackages (packages: [ packages.evdev ])}/bin/python3 -B ${./touchpad.py} "$@"
  '';
in pkgs.testers.runNixOSTest {
  name = "cybexos-screen-cover";
  # A hang fails here, not after the driver's hour (and its retry): about
  # three times this test's run in the full check, at least 10 minutes.
  globalTimeout = 900;
  nodes.machine = { ... }: {
    imports = [ module ];
    cybexos = { enable = true; primaryUser = "tester"; features = { proprietary = false; steam = false; docker = false; }; };
    networking.hostName = "machine";
    users.users.tester.initialPassword = "qualification-only";
    services.displayManager.autoLogin = { enable = true; user = "tester"; };
    systemd.tmpfiles.rules = [
      "d /home/tester/.config 0700 tester users -"
      "d /home/tester/.config/cybexos 0700 tester users -"
      "d /home/tester/Pictures 0755 tester users -"
      "d /home/tester/Pictures/Wallpapers 0755 tester users -"
      "L /home/tester/Pictures/Wallpapers/lake.jpg - - - - ${../../desktop/quickshell/assets/alpine/lake.jpg}"
      ''f /home/tester/.config/cybexos/shell.json 0600 tester users - {"v":30,"dock":true,"idleScreenOffMins":0,"drawerOverview":{"updates":false}}''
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
    import re
    import subprocess
    import time
    from typing import Any

    QML_ERRORS = re.compile(r"TypeError|ReferenceError|Binding loop|is not a type|Type \w+ unavailable"
                            r"|Cannot assign|Unable to assign|Illegal method name|Failed to load configuration")
    out = machine.out_dir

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

    def wait(predicate, timeout=10, every=0.1):
        deadline = time.monotonic() + timeout
        while True:
            value = predicate()
            if value or time.monotonic() >= deadline:
                return value
            time.sleep(every)

    def layers(namespace):
        return [layer for monitor in hypr("layers").values() for level in monitor.get("levels", {}).values()
                for layer in level if layer.get("namespace") == namespace]

    def covered():
        return bool(layers("qs-cover"))

    def send(*events):
        assert machine.qmp_client is not None
        arguments: Any = {"events": list(events)}
        machine.qmp_client.send("input-send-event", arguments)

    def move(x, y, pause=0.05):
        def axis(name, value, extent):
            return {"type": "abs", "data": {"axis": name, "value": max(0, min(32767, round(value * 32767 / (extent - 1))))}}
        send(axis("x", x, 1280), axis("y", y, 800))
        time.sleep(pause)

    def click(x, y):
        move(x, y, 0.3)
        for down in (True, False):
            send({"type": "btn", "data": {"down": down, "button": "left"}})
            time.sleep(0.06)

    def press(*keys):
        """The last key while the others are held, as a hand does it."""
        def key(name, down):
            send({"type": "key", "data": {"down": down, "key": {"type": "qcode", "data": name}}})
            time.sleep(0.03)
        for name in keys:
            key(name, True)
        for name in reversed(keys):
            key(name, False)

    # ---- pictures -----------------------------------------------------------
    def dump(name):
        path = out / f"{name}.ppm"
        machine.send_monitor_command(f"screendump {path}")
        return path

    def light(name, path=None):
        """The mean brightness of the screen, 0 to 255."""
        data = (path or dump(name)).read_bytes()
        # P6, "1280 800", 255: three header lines, then the pixels.
        pixels = data.split(b"\n", 3)[3]
        sample = pixels[::97]
        return sum(sample) / len(sample)

    def film(name, frames=18, every=0.045):
        """Frames named by when they were taken, in milliseconds."""
        start, paths = time.monotonic(), []
        for number in range(frames):
            time.sleep(max(0, start + number * every - time.monotonic()))
            paths.append(dump(f"{name}-{round((time.monotonic() - start) * 1000):04d}"))
        return paths

    # ---- the session ----------------------------------------------------------
    machine.wait_until_succeeds(f"runuser -u tester -- env {session} systemctl --user is-active quickshell.service", timeout=600)
    machine.wait_until_succeeds(f"runuser -u tester -- env {session} cybexos-runtime ipc welcome status", timeout=300)
    assert wait(lambda: json.loads(ipc("welcome", "status"))["open"], 60)
    ipc("welcome", "close")
    assert wait(lambda: not layers("qs-welcome"), 30)
    user("${first}")
    user("${second}")
    assert wait(lambda: len(hypr("clients")) == 2, 60), hypr("clients")
    assert wait(lambda: ipc("wallpaper", "set", "lake.jpg") == "ok", 10), ipc("wallpaper", "list")
    # The guide's own notifications leave first.
    time.sleep(9)
    move(640, 700, 0.5)
    assert not covered(), "nothing covers the screen at rest"
    bright = light("desktop-dark")

    with subtest("the screen dims, and input or the caller lifts it"):
        ipc("cover", "dim", "2")
        assert wait(covered, 5)
        time.sleep(2.5)
        dimmed = light("dimmed")
        assert dimmed < bright * 0.6, (bright, dimmed)
        # A dimmed screen takes no clicks from the windows under it.
        assert hypr("activewindow")["class"] in ("kitty", "cxo-second")
        ipc("cover", "wake")
        assert wait(lambda: not covered(), 5), "the dim layer stayed"
        assert abs(light("woken") - bright) < bright * 0.1

    with subtest("it goes black for the end of a session, and back when there is none"):
        assert ipc("cover", "black") == "yes"
        time.sleep(1.2)
        black = light("black")
        assert black < 2, black
        ipc("cover", "clear")
        assert wait(lambda: not covered(), 5), "the black layer stayed"
        assert abs(light("cleared") - bright) < bright * 0.1

    with subtest("dark melts into light and back"):
        for mode in ("light", "dark"):
            ipc("popouts", "open", "control")
            time.sleep(1.5)
            dump(f"control-before-{mode}")
            # The Dark mode tile: the first of the four switches. The
            # pointer comes from elsewhere, as a hand would bring it.
            move(700, 600, 0.2)
            click(862, 462)
            paths = film(f"to-{mode}", 50)
            frames = [light("", path) for path in paths]
            assert wait(lambda: json.loads(ipc("settings", "values"))["themeMode"] == mode, 5), "the tile did not switch"
            assert wait(lambda: not covered(), 5), "the picture stayed"
            low, high = sorted((frames[0], light(f"control-after-{mode}")))
            assert high > low * 2, (low, high)
            assert min(frames) > low * 0.9, ("the screen went dark in between", frames)
            between = [value for value in frames if low * 1.25 < value < high * 0.85]
            # The cover waits 0.8 seconds for its picture, and without one the
            # change simply happens: that is right on a host so busy that it
            # began later still.
            began = next(int(path.stem.rsplit("-", 1)[1]) for path, value in zip(paths, frames)
                         if abs(value - frames[0]) > (high - low) * 0.2)
            assert len(between) >= 2 or began > 1100, ("it jumped instead of melting", began, frames)
            ipc("popouts", "close")
            time.sleep(1.5)
            dump(f"desktop-{mode}-after")

    with subtest("a window sent away, and one minimized"):
        def place(name):
            return next(c["workspace"] for c in hypr("clients") if c["class"] == name)
        user("${dispatch "focus" ''hl.dsp.focus({ window = "class:cxo-second" })''}")
        time.sleep(0.5)
        # The person goes along with a window they move.
        press("meta_l", "shift", "3")
        film("sent-along", 16)
        assert wait(lambda: place("cxo-second")["id"] == 3, 5), hypr("clients")
        press("meta_l", "1")
        assert wait(lambda: hypr("activeworkspace")["id"] == 1, 5)
        time.sleep(0.8)
        # One they send goes alone.
        press("meta_l", "shift", "alt", "3")
        film("sent-off", 16)
        assert wait(lambda: place("kitty")["id"] == 3, 5), hypr("clients")
        assert hypr("activeworkspace")["id"] == 1, "sending a window away took the person along"
        press("meta_l", "3")
        time.sleep(1)
        press("meta_l", "ctrl", "alt", "m")
        film("minimized")
        assert wait(lambda: any(c["workspace"]["name"] == "special:cybexos-minimized" for c in hypr("clients")), 5)
        press("meta_l", "1")
        time.sleep(1)

    with subtest("an app comes to the dock and leaves it"):
        user("${extra}")
        film("dock-open", 24)
        assert wait(lambda: any(c["class"] == "cxo-extra" for c in hypr("clients")), 20)
        time.sleep(1)
        wide = layers("qs-dock")[0]["w"]
        user("${dispatch "close-extra" ''hl.dsp.window.close({ window = "class:cxo-extra" })''}")
        film("dock-close", 18)
        assert wait(lambda: layers("qs-dock")[0]["w"] < wide, 5), "the dock kept an app that is gone"

    with subtest("notifications leave one by one"):
        for number, (summary, body) in enumerate((("Mara", "Are you coming on Thursday?"), ("Your ferry booking", "Bodo to Moskenes at 19:15."),
                                                  ("Download finished", "cabin-directions.pdf"), ("Build finished", "It took 4 minutes."))):
            user(f"notify-send -a 'Test {number}' '{summary}' '{body}'")
        time.sleep(1)
        ipc("popouts", "open", "notifications")
        time.sleep(2)
        dump("notifications")
        click(1227, 326)
        film("dismissed", 16)
        time.sleep(1)
        click(1227, 326)
        time.sleep(1)
        dump("notifications-fewer")

    with subtest("a notification whose time is up goes into the bell"):
        ipc("popouts", "close")
        time.sleep(1)
        user("notify-send -a Folio 'Copied 12 files' 'Everything is in Documents.'")
        assert wait(lambda: layers("qs-notifications"), 5)
        time.sleep(7.5)
        film("into-the-bell", 40, 0.03)
        assert wait(lambda: not layers("qs-notifications"), 12), "the notification stayed"

    with subtest("the overview follows three fingers"):
        def touch(*steps):
            machine.succeed("modprobe uinput; systemd-run --quiet --collect --unit=cxo-touchpad ${touchpad} " + " ".join(str(step) for step in steps))

        def opened():
            return bool(layers("qs-overview"))

        # With windows on the screen, for the film.
        press("meta_l", "3")
        assert wait(lambda: hypr("activeworkspace")["id"] == 3, 5)
        time.sleep(1)
        # A little way up it is there, under way; then it goes back.
        touch("up", 5, 300, "rest", 1200, "lift", "wait", 200)
        assert wait(opened, 8, 0.05), "it did not follow the fingers"
        film("overview-back", 40, 0.05)
        assert wait(lambda: not opened(), 5), "it stayed after a small swipe"
        machine.wait_until_fails("systemctl is-active cxo-touchpad", timeout=20)
        # A flick opens it, and one down closes it.
        touch("up", 16, 180, "lift", "wait", 2500, "down", 16, 180, "lift", "wait", 200)
        assert wait(opened, 8, 0.05), "a flick did not open it"
        film("overview-flick", 24, 0.03)
        assert opened(), "it did not stay open"
        film("overview-down", 60, 0.04)
        assert wait(lambda: not opened(), 8, 0.05), "a flick down did not close it"
        press("meta_l", "1")
        time.sleep(0.5)
        machine.wait_until_fails("systemctl is-active cxo-touchpad", timeout=20)

    with subtest("the window switcher, the dock's menu and the overview go to a window"):
        def active(name, timeout=8.0):
            return wait(lambda: hypr("activewindow").get("class") == name, timeout)

        def hold(name, down):
            send({"type": "key", "data": {"down": down, "key": {"type": "qcode", "data": name}}})
            time.sleep(0.05)

        # Three windows: two here, and one on workspace 3.
        user("${terminal "cxo-map" "\\n  Bodo\\n  Moskenes\\n  Reine\\n"}")
        assert active("cxo-map", 20), hypr("clients")
        user("${dispatch "restore" ''hl.dsp.focus({ window = "class:cxo-second" })''}")
        time.sleep(1.5)
        user("${dispatch "map" ''hl.dsp.focus({ window = "class:cxo-map" })''}")
        assert active("cxo-map")
        time.sleep(1)
        # A quick Alt+Tab goes to the window used before, and back.
        press("alt", "tab")
        assert active("cxo-second"), hypr("activewindow")
        press("alt", "tab")
        assert active("cxo-map"), hypr("activewindow")
        # Held, it shows the windows, and Escape goes nowhere.
        hold("alt", True)
        press("tab")
        time.sleep(1.5)
        assert layers("qs-switcher")
        dump("switcher")
        press("right")
        time.sleep(0.6)
        dump("switcher-next")
        press("esc")
        hold("alt", False)
        assert wait(lambda: not layers("qs-switcher"), 5), "the switcher stayed"
        assert active("cxo-map"), "Escape went somewhere"

        # The menu of the last icon in the dock. It holds the keyboard, and
        # the window gets it after that.
        user("${dispatch "leave-map" ''hl.dsp.focus({ window = "class:cxo-second" })''}")
        assert active("cxo-second")
        time.sleep(1.5)
        dock = layers("qs-dock")[0]
        move(640, 300, 0.3)
        move(dock["x"] + dock["w"] - 174, dock["y"] + dock["h"] - 43, 0.6)
        dump("dock-name")
        for down in (True, False):
            send({"type": "btn", "data": {"down": down, "button": "right"}})
            time.sleep(0.06)
        assert wait(lambda: layers("qs-dock-menu"), 5), "the dock's menu did not open"
        time.sleep(1)
        dump("dock-menu")
        press("ret")
        assert wait(lambda: not layers("qs-dock-menu"), 5), "the dock's menu stayed"
        assert active("cxo-map"), ("its first window did not get the keyboard", hypr("activewindow"))

        move(640, 700, 0.3)
        press("meta_l", "tab")
        assert wait(lambda: layers("qs-overview"), 5)
        time.sleep(2)
        dump("overview")
        # Up to the strip, along it to the last workspace, and its window.
        press("up")
        press("right")
        time.sleep(1.2)
        dump("overview-strip")
        press("down")
        press("ret")
        assert wait(lambda: not layers("qs-overview"), 8), "the overview stayed"
        assert wait(lambda: hypr("activeworkspace")["id"] == 3, 5), hypr("activeworkspace")
        user("${dispatch "close-map" ''hl.dsp.window.close({ window = "class:cxo-map" })''}")
        press("meta_l", "1")
        time.sleep(0.5)

    with subtest("the calendar turns its pages"):
        ipc("popouts", "open", "calendar")
        time.sleep(2)
        dump("calendar")
        click(510, 136)
        film("month", 12, 0.03)
        time.sleep(0.5)
        ipc("popouts", "close")

    with subtest("the Control Center opens a tray and Settings turns a page"):
        ipc("popouts", "open", "control")
        time.sleep(1.5)
        click(950, 369)
        film("tray", 14, 0.03)
        time.sleep(1)
        ipc("popouts", "close")
        ipc("settings", "open", "sound")
        time.sleep(3)
        ipc("settings", "open", "power")
        film("settings", 16, 0.03)
        ipc("settings", "close")

    with subtest("hypridle dims before it locks"):
        user("${idleLock}")
        assert wait(lambda: json.loads(ipc("settings", "values"))["idleLockMins"] == 1, 10)
        time.sleep(2)
        move(600, 600)
        assert not covered()
        assert wait(covered, 70, 1), "the screen did not dim before the lock"
        time.sleep(4)
        assert user("hyprctl -i 0 locked").strip() == "false", "it locked while it was still dimming"
        move(660, 640)
        assert wait(lambda: not covered(), 5), "moving the pointer did not bring the screen back"
        dump("idle-woken")
        machine.wait_until_succeeds(f"runuser -u tester -- env {session} hyprctl -i 0 locked | grep -qx true", timeout=90)

    # As frames the films are gigabytes; most of one is the same as the next.
    frames = sorted(path.name for path in out.glob("*.ppm"))
    subprocess.run(["${pkgs.gnutar}/bin/tar", "-C", str(out), "-I", "${pkgs.zstd}/bin/zstd -3 --long=27 -T0", "--remove-files",
                    "-cf", str(out / "frames.tar.zst"), *frames], check=True)
    journal = machine.succeed("journalctl _SYSTEMD_USER_UNIT=quickshell.service -b --no-pager -o short-monotonic")
    (out / "quickshell.log").write_text(journal)
    assert not QML_ERRORS.findall(journal), [line for line in journal.splitlines() if QML_ERRORS.search(line)][:10]
  '';
}
