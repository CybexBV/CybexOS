# The boot splash's hand-over to SDDM when automatic login is refused, as on
# a disk that isn't encrypted after all (nix/modules/desktop.nix). Just
# before SDDM starts, plymouth-quit stops the splash drawing instead of
# quitting it; no desktop then signs in to let it go, so the timer must,
# about ten seconds later, and the boot finishes only then. SDDM's login
# screen must then be on the display, and its password must start a session
# that says it has drawn. The pipe it says so through takes the word of the
# account that signs in by itself only, starts the splash's quit, and drops
# a word once the quit has ended. The desktop's first frames: once the
# wallpaper the system theme last exported is on screen, put there by the
# early wallpaper before the shell has loaded, no frame is black or flat
# until the shell's own has taken its place and stopped it
# (desktop/hypr/early_wallpaper.lua, Common/EarlyWallpaper.qml). Without a
# login screen, a splash stopped for one gives the console back in text
# mode. Logins start without waiting for the network. This is VM
# qualification of the units and their order, not of a physical display:
# hyprland-pointer checks that a session which signs in by itself says it
# has drawn.
{ pkgs, module }:
let
  # tty1's mode: 0 text, 1 graphics (KDGETMODE).
  consoleMode = pkgs.writeText "cybexos-console-mode.py" ''
    import fcntl, os, struct
    fd = os.open("/dev/tty1", os.O_RDONLY | os.O_NOCTTY)
    print(struct.unpack("i", fcntl.ioctl(fd, 0x4B3B, bytes(4)))[0])
  '';
in
pkgs.testers.runNixOSTest {
  name = "cybexos-splash-handoff";
  # A hang fails here, not after the driver's hour (and its retry): about
  # three times this test's run in the full check, at least 10 minutes.
  globalTimeout = 600;
  extraPythonPackages = p: [ p.pillow ];
  nodes.machine = { lib, ... }: {
    imports = [ module ];
    # Declared encrypted, so SDDM tries to sign in by itself, and refused by
    # the runtime check of the VM's plain disk, so it asks for a password.
    cybexos = {
      enable = true; primaryUser = "tester"; encrypted = true; autoLogin = true;
      features = { proprietary = false; steam = false; docker = false; };
    };
    networking.hostName = "machine";
    users.users.tester.initialPassword = "qualification-only";
    # The instrumentation's serial console would switch Plymouth to its text
    # view; the splash draws on the VM's display as on a computer's.
    boot.kernelParams = [ "plymouth.ignore-serial-consoles" ];
    virtualisation = {
      memorySize = 8192;
      cores = 4;
      graphics = true;
      diskSize = 4096;
      qemu.options = [ "-no-user-config" "-device virtio-vga,xres=1280,yres=800" ];
    };
    system.stateVersion = "26.05";
  };
  testScript = ''
    import json
    import time
    from collections import Counter
    from PIL import Image

    def show(unit, prop):
        return machine.succeed(f"systemctl show -p {prop} --value {unit}").strip()

    def seconds(unit, prop):
        return int(show(unit, prop)) / 1e6

    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("display-manager.service")
    machine.wait_until_succeeds("pgrep -f 'sddm-greete[r]'", timeout=120)
    machine.fail("loginctl list-sessions --no-legend | grep -w tester")

    # ---- the timer lets the splash go ----------------------------------
    handed = seconds("plymouth-quit.service", "ExecMainExitTimestampMonotonic")
    released = seconds("cybexos-splash-quit.service", "ExecMainStartTimestampMonotonic")
    gone = seconds("plymouth-quit-wait.service", "ExecMainExitTimestampMonotonic")
    booted = seconds("multi-user.target", "ActiveEnterTimestampMonotonic")
    print(f"hand-over {handed:.2f} s, let go {released:.2f} s, splash gone {gone:.2f} s, boot finished {booted:.2f} s")
    # The splash stayed until the timer, on time: a timer's default
    # accuracy is a minute.
    assert 9 <= released - handed <= 20, f"the splash was let go {released - handed:.2f} s after the hand-over"
    assert gone >= released, "the splash went before the timer let it go"
    assert booted >= gone
    assert show("cybexos-splash-quit.timer", "LastTriggerUSecMonotonic") not in ("", "0")
    machine.fail("plymouth --ping")
    assert show("cybexos-splash-quit.service", "Result") == "success"

    # ---- the login screen, drawn over the splash's last frame ----------
    # The splash's frame is black but for its logo and bar in the middle.
    # The login screen keeps that look, its logo where the splash's was
    # (desktop/sddm), and adds its clock and power buttons along the bottom
    # edge, where the splash draws nothing: about 180 lit pixels for the
    # clock alone at this size, none for the splash.
    def lit_at_bottom(name):
        image = Image.open(machine.out_dir / f"{name}.png").convert("L")
        bottom = image.crop((0, image.height * 9 // 10, image.width, image.height))
        return bottom.point(lambda value: 255 if value > 24 else 0).histogram()[255]

    def greeter_drawn(_):
        machine.screenshot("greeter")
        return lit_at_bottom("greeter") > 40

    retry(greeter_drawn, timeout_seconds=60)

    # ---- the desktop's word ------------------------------------------
    # As cybexos-session-start says it, without waiting on the pipe.
    word = "dd of=/run/cybexos-splash-quit oflag=nonblock conv=nocreat,notrunc status=none <<<desktop"
    assert machine.succeed("stat -c '%U %a %F' /run/cybexos-splash-quit").strip() == "tester 200 fifo"
    machine.fail(f"runuser -u nobody -- bash -c '{word}'")
    assert show("cybexos-splash-quit.socket", "SubState") == "listening"

    # ---- the desktop's first frames -----------------------------------
    # A wallpaper of one colour no screen here has, and the tokens the shell
    # exported for it last time, over a base colour of their own. The
    # welcome guide has been seen: it would cover the desktop.
    picture = (214, 120, 48)
    home, uid = "/home/tester", machine.succeed("id -u tester").strip()
    Image.new("RGB", (1280, 800), picture).save(machine.out_dir / "early.png")
    seeded = {
        ".local/state/cybexos/theme/tokens.json": {"v": 1, "mode": "dark", "source": "fixed",
            "colors": {"background": "#203040"}, "wallpaper": f"{home}/Pictures/Wallpapers/early.png"},
        ".config/cybexos/shell.json": {"v": 36, "wall": "early.png", "paletteMode": "fixed"},
        ".local/state/cybexos/welcome.json": {"v": 1, "status": "dismissed", "step": "hello", "seen": [],
            "checklist": {}, "version": "", "notified": True},
    }
    for relative, document in seeded.items():
        (machine.out_dir / "seed.json").write_text(json.dumps(document))
        machine.copy_from_host(str(machine.out_dir / "seed.json"), f"/tmp/{relative.replace('/', '_')}")
    machine.copy_from_host(str(machine.out_dir / "early.png"), "/tmp/early.png")
    for folder in (".config", ".config/cybexos", ".local", ".local/state", ".local/state/cybexos",
                   ".local/state/cybexos/theme", "Pictures", "Pictures/Wallpapers"):
        machine.succeed(f"install -d -o tester -g users -m 0700 {home}/{folder}")
    for relative in seeded:
        machine.succeed(f"install -o tester -g users -m 0600 /tmp/{relative.replace('/', '_')} {home}/{relative}")
    machine.succeed(f"install -o tester -g users -m 0644 /tmp/early.png {home}/Pictures/Wallpapers/early.png")

    def frame_kind():
        machine.screenshot("desktop-start")
        image = Image.open(machine.out_dir / "desktop-start.png").convert("RGB").resize((160, 100), Image.Resampling.NEAREST)
        data = image.tobytes()
        pixels = [tuple(data[index:index + 3]) for index in range(0, len(data), 3)]
        share = lambda test: sum(1 for pixel in pixels if test(pixel)) / len(pixels)
        if share(lambda p: all(abs(a - b) <= 24 for a, b in zip(p, picture))) > 0.6:
            return "picture"
        if share(lambda p: max(p) <= 8) > 0.98:
            return "black"
        if Counter(pixels).most_common(1)[0][1] / len(pixels) > 0.9:
            return "flat"
        return "other"

    # The layers mapped, or None before Hyprland answers.
    def layers():
        status, out = machine.execute(f"runuser -u tester -- env XDG_RUNTIME_DIR=/run/user/{uid} hyprctl -i 0 -j layers")
        try:
            return {layer.get("namespace") for monitor in json.loads(out).values()
                    for level in monitor.get("levels", {}).values() for layer in level} if status == 0 else None
        except ValueError:
            return None

    marker = f"/run/user/{uid}/cybexos/early-wallpaper"

    # The password starts a session, which says it has drawn. The login
    # screen puts the only account's password box in focus.
    machine.send_chars("qualification-only\n")
    # Every frame from here until the shell's wallpaper has replaced the
    # early one, and a few after: what it shows, whether swaybg's layer
    # ("wallpaper") and the shell's are mapped.
    timeline, started, after, up = [], time.monotonic(), 0, None
    while after < 4 and time.monotonic() - started < 240:
        kind, mapped = frame_kind(), layers()
        now = round(time.monotonic() - started, 1)
        if mapped is None:
            mapped = set()
        elif up is None:
            up = now
        timeline.append((now, kind, "wallpaper" in mapped, "qs-wallpaper" in mapped))
        if "qs-wallpaper" in mapped and "wallpaper" not in mapped and machine.execute(f"test -e {marker}")[0] != 0:
            after += 1
    print("desktop start (s, frame, early wallpaper, shell's):", timeline)
    assert after >= 4, "the shell's wallpaper never replaced the early one"
    shown = [index for index, entry in enumerate(timeline) if entry[1] == "picture"]
    assert shown, "the wallpaper never came on screen"
    mapped_at = next(entry[0] for entry in timeline if entry[3])
    print(f"Hyprland answered at {up} s, the wallpaper was on screen at {timeline[shown[0]][0]} s, "
          f"the shell's wallpaper window mapped at {mapped_at} s")
    # The early wallpaper put it there, before the shell had loaded.
    assert any(kind == "picture" and early for _, kind, early, _ in timeline), timeline
    # Never black or a flat colour once it is there: not when the shell's
    # wallpaper window maps over it, nor when the early one goes.
    assert not [entry for entry in timeline[shown[0]:] if entry[1] in ("black", "flat")], timeline
    # It is gone, process and all, and the shell's wallpaper stays.
    machine.fail("pgrep -u tester swaybg")
    assert "qs-wallpaper" in layers()
    machine.wait_until_succeeds("loginctl list-sessions --no-legend | grep -w tester", timeout=120)
    machine.wait_until_succeeds("test \"$(systemctl show -p SubState --value cybexos-splash-quit.socket)\" = running", timeout=120)

    # Once the quit has ended, a word nobody read is dropped: it doesn't
    # start the quit again.
    machine.succeed("systemctl stop cybexos-splash-quit.service")
    time.sleep(2)
    assert show("cybexos-splash-quit.service", "ActiveState") == "inactive"
    assert show("cybexos-splash-quit.socket", "SubState") == "listening"
    machine.succeed(f"runuser -u tester -- bash -c '{word}'")
    machine.wait_until_succeeds("systemctl is-active cybexos-splash-quit.service", timeout=30)
    assert show("cybexos-splash-quit.socket", "SubState") == "running"
    # Saying it again does nothing and never waits.
    machine.succeed(f"timeout 5 runuser -u tester -- bash -c '{word}'")
    assert show("cybexos-splash-quit.service", "Result") == "success"

    # ---- logins don't wait for the network ------------------------------
    after = show("systemd-user-sessions.service", "After").split()
    assert "network.target" not in after, after
    assert "remote-fs.target" in after, after
    # NixOS's own settings for the unit came along: a switch never restarts it.
    machine.succeed("systemctl cat systemd-user-sessions.service | grep -qx 'X-RestartIfChanged=false'")
    assert show("systemd-user-sessions.service", "ActiveState") == "active"

    # ---- no login screen: the console comes back as text ----------------
    # A splash stopped for SDDM, as plymouth-quit stops it, and then no SDDM
    # (it failed to start): the quit must give tty1 back in text mode, not
    # leave a picture that never changes. Plymouth does that itself; a
    # stopped splash has closed the console, so this keeps it proven.
    def console_mode():
        return int(machine.succeed("${pkgs.python3.interpreter} ${consoleMode}").strip())

    machine.succeed("systemctl stop display-manager.service")
    machine.succeed("chvt 1")
    machine.succeed("systemd-run --unit=cybexos-splash-test --service-type=exec -- $(command -v plymouthd) --no-daemon --mode=boot --tty=/dev/tty1 --kernel-command-line='quiet splash plymouth.ignore-serial-consoles'")
    machine.wait_until_succeeds("plymouth --ping", timeout=30)
    machine.succeed("plymouth --show-splash")
    machine.wait_until_succeeds("test \"$(${pkgs.python3.interpreter} ${consoleMode})\" = 1", timeout=30)
    machine.succeed("plymouth deactivate")
    assert console_mode() == 1, "the stopped splash already gave the console back"
    machine.succeed("systemctl restart cybexos-splash-quit.service")
    machine.wait_until_fails("plymouth --ping", timeout=30)
    assert show("cybexos-splash-quit.service", "Result") == "success"
    assert console_mode() == 0, "the console stayed in graphics mode"
  '';
}
