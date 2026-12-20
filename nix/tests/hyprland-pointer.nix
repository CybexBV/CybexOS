# Boots the Cybex OS desktop into a real Hyprland session and drives it with
# real pointer input: QEMU's USB tablet through QMP input-send-event, as the
# installation qualification does, so Hyprland's own pointer-focus rules
# decide where every event goes. Headless Sway with a virtual pointer cannot
# show those rules (tests/assistant-overlay.py).
#
# The Assistant character is dragged with and without the hover that opens
# its box, on an empty workspace and with a focused window, and in a few
# steps longer than its own radius; each drag must land where the pointer let
# go. A click on it must still open the box, and the desktop must still
# receive clicks once it is put away. Over a window, a quick approach that
# stops on him and clicks must open his box and never reach the window (with
# either hover setting); a pass right across him must fade him so a click
# there reaches the window, and once he is back under the resting pointer a
# click without moving, at once, must reach him again, also one pressed the
# moment he reports back. An approach that overshoots him and comes straight
# back must not fade him; a pointer that rests on him and moves on is never
# pulled back; and at a fractional scale the pointer Hyprland reports and the
# shell's output agree. He keeps to the workspace he was called to: on
# another one his surface is unmapped until he is called there, and a
# full-screen window (not a maximized one) covers him until he is called
# over it.
#
# First, the welcome guide's Connect step on the same session: a stand-in
# 1Password (a terminal window of its app id) must make the guide step
# aside on Hyprland's openwindow event and return on its closewindow event,
# and a click on the resume pill's Resume must close its window.
# The real `cybex doctor` runs inside the session, and Ready reports it.
#
# Default apps in the same session: the jobs cybexos-apps reports with
# Cybex OS's picks, a web mail handler chosen and reset, the Files command
# opening Folio, and the terminals and Folio seeded to follow the shell's
# theme. "Show in folder" starts Folio over D-Bus, and Folio's own floating
# dialog answers an Open dialog asked of the portal directly (as Chromium,
# Electron and Flatpak apps ask), by a GTK 4 app and by a Qt app.
#
# Software beyond NixOS packages, in the same session: the account's Flathub
# remote (added once, and a removal stays), exported Flatpak apps on the
# shell's data path, a program built for a standard distribution running
# through nix-ld, and AppImages registered with binfmt. There is no network,
# so nothing is installed from Flathub here (tests/software-app.py drives that).
#
# Test-only settings: SDDM signs the user in directly (Cybex OS's own
# automatic login requires verified LUKS), the display is fixed at 1280×800
# and the character starts at a known place, and 1Password is a stand-in.
# This is VM qualification of the session's input handling, not of physical
# pointer hardware or of 1Password itself.
{ pkgs, module }:
let
  python = pkgs.python3.interpreter;
  # Moves the character while the shell is stopped: it reads shell.json as it
  # starts. He claims the workspace shown as the shell starts, wherever he was
  # before. A third argument, a JSON object, sets more preferences; every
  # other preference is left alone.
  place = pkgs.writeText "cybexos-assistant-place.py" ''
    import json, os, sys
    path = os.path.expanduser("~/.config/cybexos/shell.json")
    with open(path) as source:
        data = json.load(source)
    data.update(assistantShown=True, assistantX=int(sys.argv[1]), assistantY=int(sys.argv[2]), assistantWorkspace=0)
    data.update(json.loads(sys.argv[3]) if len(sys.argv) > 3 else {})
    with open(path + ".pointer-test", "w") as target:
        json.dump(data, target, indent=2)
    os.replace(path + ".pointer-test", path)
  '';
  # A terminal program that reports every mouse button it receives, so a
  # click is known to have reached the window rather than a shell surface.
  probe = pkgs.writeText "cybexos-pointer-probe.py" ''
    import os, sys, tty
    log = open(sys.argv[1], "a", buffering=1)
    tty.setraw(0)
    # Button presses and releases, in SGR coordinates.
    sys.stdout.write("\x1b[?1000h\x1b[?1006h")
    sys.stdout.flush()
    log.write("ready\n")
    while True:
        data = os.read(0, 1024)
        if not data:
            break
        log.write(repr(data) + "\n")
  '';
  launchProbe = pkgs.writeShellScript "cybexos-pointer-probe-launch" ''
    exec hyprctl -i 0 dispatch 'hl.dsp.exec_cmd("${pkgs.kitty}/bin/kitty --class cxo-probe ${python} ${probe} /home/tester/probe.log", { float = true, size = { 420, 300 }, move = "40 120" })'
  '';
  # The probe's place, should the exec rule not apply.
  arrangeProbe = pkgs.writeShellScript "cybexos-pointer-probe-arrange" ''
    hyprctl -i 0 dispatch 'hl.dsp.window.float({ action = "set", window = "class:cxo-probe" })'
    hyprctl -i 0 dispatch 'hl.dsp.window.resize({ x = 420, y = 300, window = "class:cxo-probe" })'
    hyprctl -i 0 dispatch 'hl.dsp.window.move({ x = 40, y = 120, window = "class:cxo-probe" })'
  '';
  # pigz as another distribution builds it: the standard dynamic loader and
  # no Nix library path, so its zlib must come from nix-ld.
  foreign = pkgs.runCommand "cybexos-foreign-pigz" { nativeBuildInputs = [ pkgs.patchelf ]; } ''
    cp ${pkgs.pigz}/bin/pigz $out
    chmod u+w $out
    patchelf --set-interpreter /lib64/ld-linux-x86-64.so.2 --remove-rpath $out
  '';
  # Apps asking for an Open dialog, each the way its toolkit does, started
  # through Hyprland so they have the session's environment.
  # The portal closes a request whose caller has gone, so this one waits for
  # the answer, as an app does, and writes it down (portal-open.py).
  portalOpen = pkgs.writeShellScript "cybexos-portal-open" ''
    export GI_TYPELIB_PATH=${pkgs.lib.makeSearchPath "lib/girepository-1.0" [ pkgs.glib.out pkgs.gobject-introspection ]}
    exec ${pkgs.python3.withPackages (p: [ p.pygobject3 ])}/bin/python3 -I ${./portal-open.py} "Portal test" \
      > /home/tester/portal-answer
  '';
  gtkOpen = pkgs.writeShellScript "cybexos-gtk4-open" ''
    exec ${pkgs.zenity}/bin/zenity --file-selection --title "GTK 4 test"
  '';
  qtDialog = pkgs.writeText "cybexos-qt-dialog.qml" ''
    import QtQuick
    import QtQuick.Dialogs
    Window {
        width: 240; height: 120; visible: true; title: "Qt dialog test"
        FileDialog { id: dialog; title: "Qt test"; onAccepted: Qt.quit(); onRejected: Qt.quit() }
        // A Qt app asks the portal for its version as it starts; a dialog
        // opened before the answer is Qt's own.
        Timer { interval: 2000; running: true; onTriggered: dialog.open() }
    }
  '';
  qtOpen = pkgs.runCommand "cybexos-qt-open" {
    nativeBuildInputs = [ pkgs.qt6.wrapQtAppsHook pkgs.makeWrapper ];
    buildInputs = [ pkgs.qt6.qtbase pkgs.qt6.qtdeclarative pkgs.qt6.qtwayland ];
  } ''
    makeQtWrapper ${pkgs.qt6.qtdeclarative}/bin/qml $out --add-flags ${qtDialog}
  '';
  launch = name: program: pkgs.writeShellScript "cybexos-launch-${name}" ''
    exec hyprctl -i 0 dispatch 'hl.dsp.exec_cmd("${program}")'
  '';
  workspace = number: pkgs.writeShellScript "cybexos-pointer-workspace-${number}" ''
    exec hyprctl -i 0 dispatch 'hl.dsp.focus({ workspace = "${number}" })'
  '';
  # Toggles the probe window maximized (the bar stays) or full screen.
  probeFullscreen = mode: pkgs.writeShellScript "cybexos-pointer-probe-${mode}" ''
    exec hyprctl -i 0 dispatch 'hl.dsp.window.fullscreen({ mode = "${mode}", action = "toggle", window = "class:cxo-probe" })'
  '';
in pkgs.testers.runNixOSTest {
  name = "cybexos-hyprland-pointer";
  # A hang fails here, not after the driver's hour (and its retry): about
  # three times this test's run in the full check, at least 10 minutes.
  globalTimeout = 600;
  nodes.machine = { lib, ... }: {
    imports = [ module ];
    cybexos = { enable = true; primaryUser = "tester"; features = { proprietary = false; steam = false; docker = false; }; };
    networking.hostName = "machine";
    users.users.tester.initialPassword = "qualification-only";
    services.displayManager.autoLogin = { enable = true; user = "tester"; };
    # 1Password's desktop entry id since 8.12.42, opening a window of the app
    # id its windows keep.
    environment.systemPackages = [ (pkgs.makeDesktopItem {
      name = "com.onepassword.OnePassword";
      desktopName = "1Password";
      exec = "${pkgs.kitty}/bin/kitty -o confirm_os_window_close=0 --class 1password ${pkgs.coreutils}/bin/sleep 1777";
    }) ];
    # The character's place before the first sign-in, right of the probe
    # window and below the bar, as tests/assistant-overlay.py seeds it.
    # Hovering opens the box here (Settings → Assistant can choose that;
    # the default shows a status line), which is what these drags start from.
    systemd.tmpfiles.rules = [
      "d /home/tester/.config 0700 tester users -"
      "d /home/tester/.config/cybexos 0700 tester users -"
      ''f /home/tester/.config/cybexos/shell.json 0600 tester users - {"v":30,"assistantShown":true,"assistantX":880,"assistantY":240,"assistantHover":"open"}''
    ];
    virtualisation = {
      memorySize = 8192;
      cores = 8;
      graphics = true;
      diskSize = 4096;
      # The installation harness's display; the default usb-tablet is the pointer.
      qemu.options = [ "-no-user-config" "-device virtio-vga,xres=1280,yres=800" ];
    };
    system.stateVersion = "26.05";
  };
  testScript = ''
    import json
    import re
    import shlex
    import time
    from typing import Any

    QML_ERRORS = re.compile(r"TypeError|ReferenceError|Binding loop|is not a type|Type \w+ unavailable"
                            r"|Cannot assign|Unable to assign|Illegal method name|Failed to load configuration")
    TOLERANCE = 3
    PASSWORD = "1password"
    out = machine.out_dir

    machine.start()
    machine.wait_for_unit("display-manager.service")
    uid = machine.succeed("id -u tester").strip()
    session = f"XDG_RUNTIME_DIR=/run/user/{uid} HOME=/home/tester DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/{uid}/bus"

    def user(command):
        return machine.succeed(f"runuser -u tester -- env {session} {command}")

    def hypr(*query):
        return json.loads(user("hyprctl -i 0 -j " + " ".join(query)))

    def assistant():
        return json.loads(user("cybexos-runtime ipc assistant status"))

    def journal_cursor():
        return machine.succeed("journalctl -n 0 --show-cursor -q").strip().split("cursor: ", 1)[-1]

    def shell_journal(cursor=None):
        after = f" --after-cursor='{cursor}'" if cursor else ""
        # Not --user-unit: for root that also matches _UID=0.
        return machine.succeed(f"journalctl _SYSTEMD_USER_UNIT=quickshell.service -b --no-pager -o short-monotonic{after}")

    def wait(predicate, timeout=10, every=0.25):
        deadline = time.monotonic() + timeout
        while True:
            value = predicate()
            if value or time.monotonic() >= deadline:
                return value
            time.sleep(every)

    # ---- real pointer input -------------------------------------------------
    # The USB tablet's absolute axes span the whole output, 0..32767. USB polls
    # its reports: events in one polling interval can merge, so every motion
    # and button change is given time to be read on its own.
    def send(*events):
        assert machine.qmp_client is not None
        arguments: Any = {"events": list(events)}
        machine.qmp_client.send("input-send-event", arguments)

    def axis(name, value, extent):
        return {"type": "abs", "data": {"axis": name, "value": max(0, min(32767, round(value * 32767 / (extent - 1))))}}

    def move(x, y, pause=0.05):
        send(axis("x", x, width), axis("y", y, height))
        time.sleep(pause)

    def button(down, pause=0.1):
        send({"type": "btn", "data": {"down": down, "button": "left"}})
        time.sleep(pause)

    def click(x, y):
        move(x, y, 0.2)
        button(True)
        button(False, 0.3)

    def cursor():
        return hypr("cursorpos")

    def layer_names():
        return {layer.get("namespace") for monitor in hypr("layers").values()
                for level in monitor.get("levels", {}).values() for layer in level}

    def assistant_layers():
        return [layer for monitor in hypr("layers").values() for level in monitor.get("levels", {}).values()
                for layer in level if layer.get("namespace") == "qs-assistant"]

    # ---- the session ------------------------------------------------------
    machine.wait_until_succeeds(f"runuser -u tester -- env {session} systemctl --user is-active quickshell.service", timeout=600)
    machine.wait_until_succeeds(f"runuser -u tester -- env {session} cybexos-runtime ipc assistant status | grep -q available", timeout=300)
    # The session said it has drawn, which lets the boot splash go
    # (cybexos-session-start, nix/tests/splash-handoff.nix).
    assert machine.succeed("systemctl show -p SubState --value cybexos-splash-quit.socket").strip() == "running"
    machine.succeed("systemctl is-active cybexos-splash-quit.service")
    # The session's word did it, not the timer ten seconds after the hand-over.
    handed, released = (int(machine.succeed(f"systemctl show -p {prop} --value {unit}")) / 1e6 for unit, prop in (
        ("plymouth-quit.service", "ExecMainExitTimestampMonotonic"),
        ("cybexos-splash-quit.service", "ExecMainStartTimestampMonotonic")))
    assert 0 < released - handed < 9.5, f"the splash was let go {released - handed:.2f} s after the hand-over"
    # The early wallpaper (desktop/hypr/early_wallpaper.lua) went once the
    # shell's own was on screen: its marker, its process and its layer.
    machine.wait_until_succeeds(f"test ! -e /run/user/{uid}/cybexos/early-wallpaper", timeout=60)
    machine.fail("pgrep -u tester swaybg")
    assert "wallpaper" not in layer_names() and "qs-wallpaper" in layer_names(), layer_names()
    monitor = hypr("monitors")[0]
    width, height = round(monitor["width"] / monitor["scale"]), round(monitor["height"] / monitor["scale"])
    assert (width, height) == (1280, 800), monitor
    machine.screenshot("session")

    # ---- software beyond NixOS packages -----------------------------------
    machine.wait_until_succeeds(f"runuser -u tester -- env {session} systemctl --user show cybexos-personal-init.service"
                                " -p Result --value | grep -qx success", timeout=120)
    assert user("flatpak remotes --user --columns=name").split() == ["flathub"]
    machine.succeed("test -s /home/tester/.local/state/cybexos/flathub-remote")
    flathub = json.loads(user("cybex software flathub status"))
    assert flathub["enabled"] and flathub["available"] and flathub["remote"] and flathub["installed"] == [], flathub
    # A change runs as a transient user service and records its result: an
    # app that is not installed is already removed.
    user("cybex software flathub remove org.example.NotInstalled")
    machine.wait_until_succeeds(f"runuser -u tester -- env {session} cybex software flathub status"
                                " | grep -q '\"state\": \"done\"'", timeout=60)
    assert json.loads(user("cybex software flathub status"))["task"]["action"] == "remove"
    user("flatpak remote-delete --user flathub")
    user("systemctl --user restart cybexos-personal-init.service")
    assert "flathub" not in user("flatpak remotes --user --columns=name").split(), "a removed remote stays removed"
    shell_pid = user("systemctl --user show quickshell.service -p MainPID --value").strip()
    shell_env = dict(line.split("=", 1) for line in machine.succeed(f"tr '\\0' '\\n' < /proc/{shell_pid}/environ").splitlines() if "=" in line)
    data_dirs = shell_env.get("XDG_DATA_DIRS", "").split(":")
    assert "/home/tester/.local/share/flatpak/exports/share" in data_dirs and "/var/lib/flatpak/exports/share" in data_dirs, data_dirs
    # Online Accounts' Google sign-in returns through a link that its OAuth2
    # handler opens. The shell, the session environment, and xdg-desktop-portal
    # itself must all find that handler in Recommended applications (OpenURI
    # skips the empty Open With chooser only when recommended/all has a choice),
    # even when a pre-1.0.35 session left GOA's unindexed share dir ahead of sw.
    handler = machine.succeed("sed -n 's/^MimeType=//p' /run/current-system/sw/share/applications/org.gnome.OnlineAccounts.OAuth2.desktop").strip()
    mimes = [m for m in handler.split(";") if m]
    assert mimes, handler
    session_env = dict(line.split("=", 1) for line in user("systemctl --user show-environment").splitlines() if "=" in line)
    for mime in mimes:
        scheme = mime.removeprefix("x-scheme-handler/")
        supported = user(f"gdbus call --session --dest org.freedesktop.portal.Desktop --object-path /org/freedesktop/portal/desktop --method org.freedesktop.portal.OpenURI.SchemeSupported {shlex.quote(scheme)} '{{}}'").strip()
        assert supported == "(true,)", (scheme, supported)
    portal_pid = user("systemctl --user show xdg-desktop-portal.service -p MainPID --value").strip()
    portal_env = dict(line.split("=", 1) for line in machine.succeed(f"tr '\\0' '\\n' < /proc/{portal_pid}/environ").splitlines() if "=" in line)
    stale_dirs = "${pkgs.gnome-online-accounts}/share:" + session_env.get("XDG_DATA_DIRS", "")
    for name, dirs in (("shell", shell_env["XDG_DATA_DIRS"]), ("session", session_env.get("XDG_DATA_DIRS", "")), ("portal", portal_env.get("XDG_DATA_DIRS", "")), ("stale", stale_dirs)):
        for mime in mimes:
            found = machine.succeed(f"runuser -u tester -- env XDG_DATA_DIRS={shlex.quote(dirs)} ${pkgs.glib.bin}/bin/gio mime {mime}")
            assert "Recommended applications:\n\torg.gnome.OnlineAccounts.OAuth2.desktop" in found, (name, mime, found)
    # Settings draws each provider's mark from the icon theme: the logos GOA
    # installs, on the shell's data path through the desktop's icon folders.
    # Qt reads the hicolor theme's index from any of those folders.
    for icon in ["index.theme"] + [f"scalable/apps/goa-account-{mark}.svg" for mark in ("google", "ms365", "owncloud", "exchange")]:
        machine.succeed("for d in " + " ".join(map(shlex.quote, data_dirs)) + "; do "
                        f"test -e \"$d/icons/hicolor/{icon}\" && exit 0; done; exit 1")
    # Settings' Add account: cybexos-goa-account lists this GOA build's kinds,
    # opens GOA's own dialog for one in a window of its own (app id
    # cybexos-online-accounts, no GNOME account list) and, cancelled the way
    # Settings cancels it, reports that nothing was added. Nextcloud's
    # dialog asks for a server before any browser opens.
    providers = [p["type"] for p in json.loads(user("cybexos-goa-account list"))["providers"]]
    assert {"google", "ms_graph", "owncloud", "exchange", "imap_smtp", "webdav", "kerberos"} <= set(providers), providers
    assert "fedora" not in providers, providers
    def goa_window():
        # Hyprland can be slow to answer while a GTK window maps in the VM.
        try:
            return any(c["class"] == "cybexos-online-accounts" for c in hypr("clients"))
        except Exception:
            return False
    wayland = machine.succeed(f"ls /run/user/{uid} | grep -xE 'wayland-[0-9]+' | head -n 1").strip()
    machine.succeed(f"runuser -u tester -- env {session} WAYLAND_DISPLAY={wayland} sh -c 'cybexos-goa-account add owncloud"
                    " > /tmp/goa-add.json 2> /tmp/goa-add.err & echo $! > /tmp/goa-add.pid; wait $!; echo $? > /tmp/goa-add.status'"
                    " >/dev/null 2>&1 &")
    shown = wait(goa_window, 90)
    assert shown, machine.succeed("cat /tmp/goa-add.json /tmp/goa-add.err /tmp/goa-add.status 2>&1; true")
    time.sleep(2)
    machine.screenshot("goa-dialog")
    # It floats at its own size in the top-right corner (looknfeel.lua).
    dialog = next(c for c in hypr("clients") if c["class"] == "cybexos-online-accounts")
    output = hypr("monitors")[0]
    assert dialog["floating"] and dialog["at"][0] + dialog["size"][0] > output["width"] * 0.75, (dialog, output)
    helper = machine.succeed("cat /tmp/goa-add.pid").strip()
    machine.succeed(f"kill -TERM {helper}")
    ended = wait(lambda: machine.execute(f"kill -0 {helper}")[0] != 0, 60)
    report = machine.succeed("cat /tmp/goa-add.json /tmp/goa-add.err /tmp/goa-add.status 2>&1;"
                             " ps -o pid,stat,args -u tester | grep -i -e goa -e ' sh ' ; true")
    assert ended, report
    assert json.loads(machine.succeed("cat /tmp/goa-add.json")) == {"result": "cancelled"}, report
    machine.wait_until_succeeds("test -s /tmp/goa-add.status", timeout=15)
    assert machine.succeed("cat /tmp/goa-add.status").strip() == "3", report
    assert wait(lambda: not goa_window(), 15), hypr("clients")
    objects = user("gdbus call --session --dest org.gnome.OnlineAccounts --object-path /org/gnome/OnlineAccounts"
                   " --method org.freedesktop.DBus.ObjectManager.GetManagedObjects")
    assert "org.gnome.OnlineAccounts.Account" not in objects, objects
    reconnect = json.loads(machine.succeed(f"runuser -u tester -- env {session} WAYLAND_DISPLAY={wayland}"
                                           " cybexos-goa-account reconnect account_0 || true"))
    assert reconnect == {"result": "failed", "reason": "gone"}, reconnect
    # Microsoft 365 and Exchange calendars: the calendar service runs with
    # evolution-ews's backends on its module path.
    user("systemctl --user start evolution-source-registry.service")
    registry = user("systemctl --user show -p MainPID --value evolution-source-registry.service").strip()
    prefixes = machine.succeed(f"tr '\\0' '\\n' < /proc/{registry}/environ | sed -n 's/^EDS_EXTRA_PREFIXES=//p'").strip()
    ews = [p for p in prefixes.split(":") if "evolution-ews" in p]
    assert ews, prefixes
    machine.succeed(f"test -e {ews[0]}/lib/evolution-data-server/registry-modules/module-microsoft365-backend.so")
    machine.succeed(f"test -e {ews[0]}/lib/evolution-data-server/calendar-backends/libecalbackendmicrosoft365.so")
    assert machine.succeed("${pkgs.patchelf}/bin/patchelf --print-interpreter --print-rpath ${foreign}").split() == ["/lib64/ld-linux-x86-64.so.2"]
    loader = " ".join(f"{key}={shell_env[key]}" for key in ("NIX_LD", "NIX_LD_LIBRARY_PATH"))
    assert "pigz" in machine.succeed(f"runuser -u tester -- env -i {loader} ${foreign} --version 2>&1")
    machine.succeed("grep -qx enabled /proc/sys/fs/binfmt_misc/appimage_type_2")
    interpreter = machine.succeed("awk '/^interpreter/ { print $2 }' /proc/sys/fs/binfmt_misc/appimage_type_2").strip()
    assert "appimage-run" in machine.succeed(f"readlink -f {interpreter}"), interpreter
    machine.log("software-flexibility: passed")

    # The first sign-in shows the welcome guide over everything.
    def welcome():
        return json.loads(user("cybexos-runtime ipc welcome status"))
    assert wait(lambda: welcome()["open"], 60)

    # ---- Connect and the system check -------------------------------------------
    assert user("cybexos-runtime ipc welcome open connect").strip() == "ok"
    assert wait(lambda: welcome()["step"] == "connect" and "qs-welcome" in layer_names(), 15), welcome()
    connect = welcome()["connect"]
    assert connect["password"] == "available" and connect["assistant"] in ("required", "ready"), connect
    machine.screenshot("connect")
    assert user("cybexos-runtime ipc welcome connect password").strip() == "ok"
    assert wait(lambda: any(c["class"] == PASSWORD for c in hypr("clients")), 60), hypr("clients")
    assert wait(lambda: welcome()["aside"] and "qs-welcome-resume" in layer_names(), 15), (welcome(), layer_names())
    machine.screenshot("connect-1password")
    # Another window closing leaves the guide aside; the 1Password one brings it back.
    user("${pkgs.kitty}/bin/kitty --class cxo-other ${pkgs.coreutils}/bin/sleep 1888 >/dev/null 2>&1 &")
    assert wait(lambda: any(c["class"] == "cxo-other" for c in hypr("clients")), 60), hypr("clients")
    machine.succeed("pkill -f '[s]leep 1888'")
    assert wait(lambda: not any(c["class"] == "cxo-other" for c in hypr("clients")), 15), hypr("clients")
    time.sleep(1)
    assert welcome()["aside"], welcome()
    machine.succeed("pkill -f '[s]leep 1777'")
    assert wait(lambda: not welcome()["aside"] and "qs-welcome" in layer_names(), 15), (welcome(), layer_names())
    assert welcome()["step"] == "connect" and welcome()["connect"]["password"] == "opened", welcome()
    machine.screenshot("connect-returned")
    # Opened again and left by Resume, clicked on the pill: its window closes.
    assert user("cybexos-runtime ipc welcome connect password").strip() == "ok"
    assert wait(lambda: any(c["class"] == PASSWORD for c in hypr("clients")), 60), hypr("clients")
    assert wait(lambda: welcome()["aside"] and "qs-welcome-resume" in layer_names(), 15), (welcome(), layer_names())
    pill = next(layer for monitor in hypr("layers").values() for level in monitor.get("levels", {}).values()
                for layer in level if layer.get("namespace") == "qs-welcome-resume")
    machine.screenshot("connect-1password-again")
    # Resume ends 14 pixels left of the 40-pixel close button, 10 from the pill's end.
    click(pill["x"] + pill["w"] - 10 - 40 - 14 - 20, pill["y"] + pill["h"] // 2)
    assert wait(lambda: not welcome()["aside"] and "qs-welcome" in layer_names(), 15), (welcome(), layer_names())
    assert wait(lambda: not any(c["class"] == PASSWORD for c in hypr("clients")), 15), hypr("clients")
    machine.screenshot("connect-resumed")

    # The system check the guide runs, in this session, and Ready's report of it.
    IDS = ["graphics", "drivers", "firmware-files", "services", "audio", "secure-boot", "firmware-updates",
           "storage", "battery", "time", "desktop", "laptop", "hardware-support"]
    report = json.loads(user("cybex doctor --json"))
    (out / "doctor.json").write_text(json.dumps(report, indent=2) + "\n")
    assert [check["id"] for check in report["checks"]] == IDS, report
    assert report["overall"] in ("ok", "suggestion", "problem"), report
    assert user("cybexos-runtime ipc welcome open finish").strip() == "ok"
    doctor = wait(lambda: (lambda d: d if d["overall"] and not d["running"] else None)(welcome()["doctor"]), 60)
    assert doctor and doctor["error"] == "", welcome()["doctor"]
    machine.log("doctor: " + report["overall"] + " " + json.dumps(doctor["attention"]))
    machine.screenshot("ready")
    user("cybexos-runtime ipc welcome close")
    assert wait(lambda: not layer_names() & {"qs-welcome", "qs-welcome-resume"}, 30), layer_names()
    user("cybexos-runtime ipc assistant show")
    assert wait(lambda: (lambda s: s["shown"] and (s["x"], s["y"]) == (880, 240))(assistant()), 15), assistant()
    # The guide's notification leaves first.
    time.sleep(8)
    park = (width - 40, round(height * 0.55))
    move(*park, 0.5)
    machine.screenshot("placed")

    def place(x, y, settings=None):
        """Start the shell again with the character at (x, y), and `settings`."""
        user("systemctl --user stop quickshell.service")
        user(f"${python} ${place} {x} {y} " + (shlex.quote(json.dumps(settings)) if settings else ""))
        user("systemctl --user start quickshell.service")
        def starting():
            status, output = machine.execute(f"runuser -u tester -- env {session} cybexos-runtime ipc assistant status")
            try:
                return json.loads(output) if status == 0 else {}
            except ValueError:
                return {}
        assert wait(lambda: (lambda s: (s.get("x"), s.get("y")) == (x, y))(starting()), 60), starting()
        assert wait(lambda: "qs-assistant" in layer_names() and not layer_names() & {"qs-welcome", "qs-welcome-resume"}, 30), layer_names()
        time.sleep(2)

    results = []

    def drag(name, start, end, dwell, window, steps=20):
        """Drag the character's centre from its place at `start` to `end` in `steps` pointer motions.

        A scenario starts where the previous one should have left the
        character; after a failed drag the shell is started again with it there.
        """
        journal_start = journal_cursor()
        before = assistant()
        replaced = (before["x"], before["y"]) != tuple(start)
        if replaced:
            place(*start)
            journal_start = journal_cursor()
            before = assistant()
        dx, dy = end[0] - start[0], end[1] - start[1]
        size = before["size"]
        x, y = before["x"] + size / 2, before["y"] + size / 2
        record = {"scenario": name, "window": window, "hoverDwell": dwell, "steps": steps, "offset": [dx, dy], "shellRestarted": replaced,
                  "before": before, "activeWindow": hypr("activewindow"), "layersBefore": assistant_layers()}
        # Come in from beside the character, so its surface sees the pointer arrive.
        move(x - size, y)
        move(x, y)
        # Without the dwell the button goes down well inside its 260 ms.
        if dwell:
            time.sleep(0.6)
            record["boxOpenAtPress"] = assistant()["composing"]
            record["cursorAtPress"] = cursor()
            machine.screenshot(f"{name}-hover")
        button(True)
        for step in range(1, steps + 1):
            move(x + dx * step / steps, y + dy * step / steps)
            if step == steps // 2:
                machine.screenshot(f"{name}-held")
        record["cursorAtRelease"] = cursor()
        button(False)
        target = (before["x"] + dx, before["y"] + dy)
        landed = lambda s: abs(s["x"] - target[0]) <= TOLERANCE and abs(s["y"] - target[1]) <= TOLERANCE
        after = wait(lambda: (lambda s: s if landed(s) else None)(assistant()), 3) or assistant()
        machine.screenshot(f"{name}-dropped")
        record.update(after=after, target=list(target), moved=[after["x"] - before["x"], after["y"] - before["y"]],
                      boxOpenAtDrop=after["composing"], passed=landed(after) and after["screen"] == before["screen"],
                      layersAfter=assistant_layers(), activeWindowAfter=hypr("activewindow"))
        # Put the pointer away; a box the hover opened closes after it leaves.
        move(*park, 0.2)
        record["boxClosedAfter"] = bool(wait(lambda: not assistant()["composing"]))
        record["journal"] = shell_journal(journal_start).splitlines()
        results.append(record)
        machine.log(f"{name}: {before['x']},{before['y']} -> {after['x']},{after['y']} (wanted {target[0]},{target[1]}): "
                    + ("passed" if record["passed"] else "FAILED"))

    # An empty workspace: no surface has the keyboard.
    drag("a-empty-hover", (880, 240), (580, 460), dwell=True, window=False)
    drag("c-empty-press", (580, 460), (840, 280), dwell=False, window=False)

    # A focused normal window, away from the character's path.
    user("${launchProbe}")
    machine.wait_until_succeeds(f"runuser -u tester -- env {session} hyprctl -i 0 -j clients | grep -q cxo-probe", timeout=60)
    machine.wait_until_succeeds("grep -q ready /home/tester/probe.log", timeout=60)
    probe = next(c for c in hypr("clients") if c["class"] == "cxo-probe")
    if not probe["floating"] or probe["at"][0] + probe["size"][0] > 560:
        user("${arrangeProbe}")
        time.sleep(1)
        probe = next(c for c in hypr("clients") if c["class"] == "cxo-probe")
    assert probe["floating"] and probe["at"][0] + probe["size"][0] <= 560, probe
    assert hypr("activewindow").get("class") == "cxo-probe", hypr("activewindow")
    drag("b-window-hover", (840, 280), (620, 480), dwell=True, window=True)
    drag("c-window-press", (620, 480), (900, 280), dwell=False, window=True)

    # He keeps to the workspace he was called to: on another one he is away,
    # his surface unmapped, until he is called there.
    home = assistant()
    assert home["present"] and home["workspace"] == hypr("activeworkspace")["id"], home
    user("${workspace "2"}")
    assert wait(lambda: not hypr("activewindow").get("class")), hypr("activewindow")
    second = hypr("activeworkspace")["id"]
    away = wait(lambda: (lambda s: s if s["screenWorkspace"] == second and not s["here"] else None)(assistant()), 5) \
        or assistant()
    assert away["shown"] and not away["here"] and not away["present"] and away["workspace"] == home["workspace"], away
    assert wait(lambda: not assistant_layers(), 3), assistant_layers()
    machine.screenshot("e-away")
    user("cybexos-runtime ipc assistant show")
    brought = wait(lambda: (lambda s: s if s["present"] and s["workspace"] == second else None)(assistant()), 5) \
        or assistant()
    assert brought["present"] and brought["workspace"] == second, brought
    assert wait(lambda: assistant_layers(), 5), "Whiz's surface on the second workspace"
    time.sleep(1)
    # A quick drag on an empty workspace: every step leaves the character's
    # disc before it can follow, and no surface has the keyboard.
    drag("e-empty-flick", (900, 280), (700, 480), dwell=False, window=False, steps=4)
    user("${workspace "1"}")
    assert wait(lambda: hypr("activewindow").get("class") == "cxo-probe"), hypr("activewindow")
    # He stayed on the second workspace; called here, he comes along.
    assert wait(lambda: not assistant()["here"], 5) and wait(lambda: not assistant_layers(), 3), assistant()
    user("cybexos-runtime ipc assistant show")
    assert wait(lambda: (lambda s: s["present"] and s["workspace"] == home["workspace"])(assistant()), 5), assistant()
    assert wait(lambda: assistant_layers(), 5), "Whiz's surface back on the first workspace"
    time.sleep(1)

    # ---- after the drags ------------------------------------------------------
    journal_start = journal_cursor()
    # A click on the empty desktop, left of the box's column, puts away a box
    # a failed drag may have left open.
    desktop = (round(width * 0.3), round(height * 0.85))
    clicks = {"boxOpenBefore": assistant()["composing"]}
    if clicks["boxOpenBefore"]:
        click(*desktop)
        assert wait(lambda: not assistant()["composing"]), assistant()
    clicks["before"] = assistant()
    size = clicks["before"]["size"]
    centre = (clicks["before"]["x"] + size / 2, clicks["before"]["y"] + size / 2)
    move(centre[0] - size, centre[1])
    # A click, quicker than the hover dwell. Only a click keeps the box open
    # once the pointer leaves it.
    move(*centre)
    button(True)
    button(False, 0.3)
    move(*park)
    time.sleep(1.5)
    clicks["afterClick"] = assistant()
    clicks["clickOpensBox"] = clicks["afterClick"]["composing"]
    machine.screenshot("d-clicked")
    click(*desktop)
    clicks["boxClosedByDesktopClick"] = bool(wait(lambda: not assistant()["composing"]))
    presses = lambda: machine.succeed("{ grep -o '<[0-9]*;[0-9]*;[0-9]*M' /home/tester/probe.log || true; } | wc -l").strip()
    clicks["probePressesBefore"] = presses()
    click(probe["at"][0] + probe["size"][0] // 2, probe["at"][1] + probe["size"][1] // 2)
    clicks["probePressesAfter"] = wait(lambda: (lambda n: n if n != clicks["probePressesBefore"] else None)(presses()), 5) or presses()
    clicks["windowReceivesClick"] = clicks["probePressesAfter"] != clicks["probePressesBefore"]
    clicks["activeWindow"] = hypr("activewindow")
    clicks["windowFocused"] = clicks["activeWindow"].get("class") == "cxo-probe"
    clicks["layers"] = assistant_layers()
    clicks["cursor"] = cursor()
    clicks["journal"] = shell_journal(journal_start).splitlines()
    clicks["passed"] = clicks["clickOpensBox"] and clicks["boxClosedByDesktopClick"] and clicks["windowReceivesClick"] and clicks["windowFocused"]
    machine.screenshot("d-window-clicked")
    machine.log("d-clicks: " + ("passed" if clicks["passed"] else "FAILED") + " " + json.dumps(
        {key: clicks[key] for key in ("clickOpensBox", "boxClosedByDesktopClick", "windowReceivesClick", "windowFocused")}))

    # ---- a full-screen window covers him ---------------------------------------
    # A maximized window keeps him; one in full screen covers his workspace,
    # and he goes until he is called over it. Out of full screen he is back,
    # and full screen again covers him again.
    def probe_state():
        return next((c.get("fullscreen") for c in hypr("clients") if c["class"] == "cxo-probe"), None)

    cover = {"before": assistant()}
    user("${probeFullscreen "maximized"}")
    cover["maximized"] = wait(lambda: probe_state() == 1, 5) and probe_state()
    time.sleep(1)
    cover["maximizedKeeps"] = (lambda s: s["present"] and not s["fullscreen"])(assistant()) and bool(assistant_layers())
    user("${probeFullscreen "maximized"}")
    wait(lambda: probe_state() == 0, 5)
    user("${probeFullscreen "fullscreen"}")
    cover["fullscreen"] = wait(lambda: probe_state() == 2, 5) and probe_state()
    cover["fullscreenCovers"] = bool(wait(lambda: (lambda s: s["fullscreen"] and s["shown"] and not s["present"])(
        assistant()), 5)) and bool(wait(lambda: not assistant_layers(), 3))
    machine.screenshot("g-fullscreen-covers")
    user("cybexos-runtime ipc assistant show")
    cover["calledOver"] = bool(wait(lambda: assistant()["present"], 5)) and bool(wait(lambda: assistant_layers(), 3))
    machine.screenshot("g-fullscreen-called")
    user("${probeFullscreen "fullscreen"}")
    cover["backAfter"] = bool(wait(lambda: (lambda s: not s["fullscreen"] and s["present"])(assistant()), 5))
    user("${probeFullscreen "fullscreen"}")
    cover["coversAgain"] = bool(wait(lambda: (lambda s: s["fullscreen"] and not s["present"])(assistant()), 5))
    user("${probeFullscreen "fullscreen"}")
    cover["after"] = wait(lambda: (lambda s: s if not s["fullscreen"] and s["present"] else None)(assistant()), 5) \
        or assistant()
    cover["passed"] = bool(cover["maximized"] == 1 and cover["maximizedKeeps"] and cover["fullscreen"] == 2
                           and cover["fullscreenCovers"] and cover["calledOver"] and cover["backAfter"]
                           and cover["coversAgain"] and cover["after"]["present"])
    machine.log("g-fullscreen: " + ("passed" if cover["passed"] else "FAILED") + " " + json.dumps(
        {key: value for key, value in cover.items() if key not in ("before", "after")}))
    assert wait(lambda: assistant_layers(), 3), "Whiz's surface after the full-screen window"
    time.sleep(1)

    # ---- quick approaches and passes over a window -------------------------
    # He stands over the probe window, so a click that falls through him is
    # seen there. Approaches are a person's: about 25 px every 25 ms, ending
    # past his middle, a short stop and a click. A pass is 25 px every 16 ms
    # right across him.
    over = (300, 200)
    approaches = {}

    def glide(x0, y0, x1, y1, steps, every):
        """Motions paced by the clock, not by sleeps after each: a QMP call
        takes time of its own. Returns the milliseconds a step really took."""
        start = time.monotonic()
        for step in range(steps + 1):
            move(x0 + (x1 - x0) * step / steps, y0 + (y1 - y0) * step / steps, 0)
            time.sleep(max(0.0, start + (step + 1) * every - time.monotonic()))
        return round((time.monotonic() - start) * 1000 / (steps + 1), 1)

    def box_closed():
        if assistant()["composing"]:
            click(*desktop)
        return bool(wait(lambda: not assistant()["composing"]))

    for hover in ("status", "open"):
        name = f"f-approach-{hover}"
        place(*over, {"assistantHover": hover})
        journal_start = journal_cursor()
        state = assistant()
        size = state["size"]
        centre = (state["x"] + size / 2, state["y"] + size / 2)
        before = presses()
        move(centre[0] - 300, centre[1], 0.4)
        step_ms = glide(centre[0] + 20 - 11 * 25, centre[1], centre[0] + 20, centre[1], 11, 0.025)
        time.sleep(0.15)
        record = {"scenario": name, "stepMs": step_ms, "fadedBeforeClick": assistant().get("faded")}
        button(True)
        button(False, 0.3)
        record["composing"] = bool(wait(lambda: assistant()["composing"], 3))
        record["fadedAfter"] = assistant().get("faded")
        time.sleep(0.5)
        record["probeGotClick"] = presses() != before
        machine.screenshot(name)
        record["boxClosed"] = box_closed()
        record["journal"] = shell_journal(journal_start).splitlines()
        record["passed"] = record["composing"] and not record["probeGotClick"] and not record["fadedBeforeClick"]
        approaches[name] = record
        machine.log(f"{name}: " + ("passed" if record["passed"] else "FAILED") + " " + json.dumps(
            {key: record[key] for key in ("stepMs", "fadedBeforeClick", "composing", "probeGotClick", "fadedAfter")}))

    # Swept across, he fades and a click where he stands reaches the window;
    # resting on him brings him back, and the very next click, without a
    # motion between, is his again.
    name = "g-sweep-click-under"
    journal_start = journal_cursor()
    state = assistant()
    size = state["size"]
    centre = (state["x"] + size / 2, state["y"] + size / 2)
    sweep = {"scenario": name}
    move(centre[0] - 220, centre[1], 0.5)
    sweep["stepMs"] = glide(centre[0] - 220, centre[1], centre[0] + 220, centre[1], 18, 0.016)
    sweep["faded"] = bool(wait(lambda: assistant().get("faded"), 2))
    machine.screenshot(f"{name}-faded")
    before = presses()
    move(*centre, 0.05)
    button(True)
    button(False, 0.1)
    sweep["probeGotClickWhileFaded"] = bool(wait(lambda: presses() != before, 3))
    sweep["composingWhileFaded"] = assistant()["composing"]
    sweep["back"] = bool(wait(lambda: not assistant().get("faded"), 3))
    # At once: the pointer is his again as soon as he is back.
    before = presses()
    button(True)
    button(False, 0.3)
    sweep["clickAfterReturnOpens"] = bool(wait(lambda: assistant()["composing"], 3))
    time.sleep(0.3)
    sweep["clickAfterReturnReachedProbe"] = presses() != before
    machine.screenshot(f"{name}-back")
    sweep["boxClosed"] = box_closed()
    sweep["journal"] = shell_journal(journal_start).splitlines()
    # What the character's request to Hyprland answers, for the record.
    sweep["cursorMove"] = machine.execute(f"runuser -u tester -- env {session} hyprctl -i 0 eval"
                                          f" 'hl.dispatch(hl.dsp.cursor.move({{ x = {round(centre[0]) + 30}, y = {round(centre[1])} }}))' 2>&1")
    sweep["cursorAfterMove"] = cursor()
    sweep["passed"] = (sweep["faded"] and sweep["probeGotClickWhileFaded"] and not sweep["composingWhileFaded"]
                       and sweep["back"] and sweep["clickAfterReturnOpens"] and not sweep["clickAfterReturnReachedProbe"])
    approaches[name] = sweep
    machine.log(f"{name}: " + ("passed" if sweep["passed"] else "FAILED") + " " + json.dumps(
        {key: sweep[key] for key in ("stepMs", "faded", "probeGotClickWhileFaded", "composingWhileFaded", "back",
                                     "clickAfterReturnOpens", "clickAfterReturnReachedProbe", "cursorMove",
                                     "cursorAfterMove")}))
    for line in sweep["journal"]:
        if "assistant" in line.lower() or "hyprctl" in line:
            machine.log("g journal: " + line)

    def report(record, keys):
        approaches[record["scenario"]] = record
        machine.log(f"{record['scenario']}: " + ("passed" if record["passed"] else "FAILED") + " "
                    + json.dumps({key: record.get(key) for key in keys}))

    def sweep_fade(centre):
        """A pass right across him; whether he faded."""
        move(centre[0] - 220, centre[1], 0.5)
        glide(centre[0] - 220, centre[1], centre[0] + 220, centre[1], 18, 0.016)
        return bool(wait(lambda: assistant().get("faded"), 2))

    # A quick approach that overshoots his far side by 25 px and comes
    # straight back to click him is no pass: he never fades, and the click
    # at once opens his box and never reaches the window.
    name = "h-overshoot-return"
    journal_start = journal_cursor()
    state = assistant()
    size = state["size"]
    centre = (state["x"] + size / 2, state["y"] + size / 2)
    far = state["x"] + size + 6 + 25
    before = presses()
    move(centre[0] - 300, centre[1], 0.4)
    record = {"scenario": name, "stepMs": glide(centre[0] - 250, centre[1], far, centre[1], 12, 0.025)}
    glide(far, centre[1], centre[0], centre[1], 3, 0.025)
    button(True)
    button(False, 0.3)
    record["composing"] = bool(wait(lambda: assistant()["composing"], 3))
    record["fadedAfter"] = assistant().get("faded")
    time.sleep(0.5)
    record["probeGotClick"] = presses() != before
    machine.screenshot(name)
    record["boxClosed"] = box_closed()
    record["journal"] = shell_journal(journal_start).splitlines()
    record["passed"] = record["composing"] and not record["probeGotClick"] and not record["fadedAfter"]
    report(record, ("stepMs", "composing", "probeGotClick", "fadedAfter"))

    # Back under a resting pointer that then moves on, whenever it moves on,
    # the pointer is never pulled back to where it rested.
    name = "i-return-move-away"
    journal_start = journal_cursor()
    record = {"scenario": name, "tries": []}
    away = (round(centre[0] - 160), round(centre[1] + 60))
    for delay in (0.26, 0.32, 0.38, 0.45):
        faded = sweep_fade(centre)
        move(*centre, 0)
        time.sleep(delay)
        move(*away, 0)
        time.sleep(0.8)
        at = cursor()
        record["tries"].append({"delay": delay, "faded": faded, "cursor": at,
                                "kept": abs(at["x"] - away[0]) <= 1 and abs(at["y"] - away[1]) <= 1})
        # Back once the pointer has stayed away, for the next try.
        wait(lambda: not assistant().get("faded"), 5)
    record["journal"] = shell_journal(journal_start).splitlines()
    record["passed"] = all(t["faded"] and t["kept"] for t in record["tries"])
    report(record, ("tries",))

    # With fractional scaling, hyprctl's pointer and the shell's output agree:
    # faded by a pass, back under the resting pointer, and the click at once
    # is his.
    name = "j-fractional-return"
    journal_start = journal_cursor()
    record = {"scenario": name}
    output = monitor["name"]
    user(f"hyprctl -i 0 eval 'hl.monitor({{ output = \"{output}\", mode = \"preferred\", position = \"0x0\", scale = 1.25 }})'")
    scaled = wait(lambda: (lambda m: m if abs(m["scale"] - 1.25) < 0.01 else None)(hypr("monitors")[0]), 10)
    record["monitor"] = scaled or hypr("monitors")[0]
    if scaled:
        width, height = round(scaled["width"] / scaled["scale"]), round(scaled["height"] / scaled["scale"])
        time.sleep(2)
        state = assistant()
        centre = (state["x"] + size / 2, state["y"] + size / 2)
        record["faded"] = sweep_fade(centre)
        before = presses()
        move(*centre, 0.05)
        record["back"] = bool(wait(lambda: not assistant().get("faded"), 3))
        button(True)
        button(False, 0.3)
        record["clickOpens"] = bool(wait(lambda: assistant()["composing"], 3))
        time.sleep(0.3)
        record["probeGotClick"] = presses() != before
        machine.screenshot(name)
        record["boxClosed"] = box_closed()
    user(f"hyprctl -i 0 eval 'hl.monitor({{ output = \"{output}\", mode = \"preferred\", position = \"0x0\", scale = 1 }})'")
    assert wait(lambda: abs(hypr("monitors")[0]["scale"] - 1) < 0.01, 10), hypr("monitors")
    width, height = 1280, 800
    time.sleep(2)
    record["journal"] = shell_journal(journal_start).splitlines()
    record["passed"] = bool(scaled) and record["faded"] and record["back"] and record["clickOpens"] \
        and not record["probeGotClick"]
    report(record, ("monitor", "faded", "back", "clickOpens", "probeGotClick"))

    # Pressed the moment he reports back under the resting pointer, the
    # press is his: he looks back, and reports back, only once the pointer
    # is his again. Hovering shows the status line here, so only the press
    # opens his box.
    name = "k-press-on-return"
    place(*over, {"assistantHover": "status"})
    journal_start = journal_cursor()
    state = assistant()
    size = state["size"]
    centre = (state["x"] + size / 2, state["y"] + size / 2)
    record = {"scenario": name}
    record["faded"] = sweep_fade(centre)
    move(*centre, 0)
    rested = time.monotonic()
    record["back"] = bool(wait(lambda: not assistant().get("faded"), 3, every=0.02))
    record["backAfterMs"] = round((time.monotonic() - rested) * 1000)
    before = presses()
    button(True)
    button(False, 0.3)
    record["composing"] = bool(wait(lambda: assistant()["composing"], 3))
    time.sleep(0.3)
    record["probeGotClick"] = presses() != before
    machine.screenshot(name)
    record["boxClosed"] = box_closed()
    record["journal"] = shell_journal(journal_start).splitlines()
    record["passed"] = record["faded"] and record["back"] and record["composing"] and not record["probeGotClick"]
    report(record, ("faded", "back", "backAfterMs", "composing", "probeGotClick"))

    # ---- default apps -------------------------------------------------------
    # Every job Software offers, with Cybex OS's picks from the machine's
    # mimeapps.list and terminal list; a web mail handler chosen and reset;
    # Super+E's command opening the selected file manager; and the terminals
    # Software offers seeded to follow the shell's theme.
    roles = json.loads(user("cybexos-apps status"))["roles"]
    assert set(roles) == {"browser", "terminal", "editor", "files", "mail", "music", "video", "pdf", "image", "password"}, roles.keys()
    assert roles["password"]["effective"] == "com.onepassword.OnePassword.desktop", roles["password"]
    picks = {role: (roles[role]["system"], roles[role]["effective"], roles[role]["personal"])
             for role in ("terminal", "files", "music", "mail")}
    assert picks == {"terminal": ("kitty.desktop", "kitty.desktop", False),
                     "files": ("folio.desktop", "folio.desktop", False),
                     "music": ("mpv.desktop", "mpv.desktop", False), "mail": ("", "", False)}, picks
    assert {"cybexos-mail-gmail.desktop", "cybexos-mail-outlook.desktop"} <= {c["value"] for c in roles["mail"]["choices"]}
    mail = json.loads(user("cybexos-apps set mail cybexos-mail-outlook.desktop"))["roles"]["mail"]
    assert (mail["effective"], mail["personal"]) == ("cybexos-mail-outlook.desktop", True), mail
    mail = json.loads(user("cybexos-apps reset mail"))["roles"]["mail"]
    assert (mail["effective"], mail["personal"]) == ("", False), mail
    def windows(name):
        return [client for client in hypr("clients") if client.get("class") == name]

    def close(name):
        user(f"hyprctl -i 0 dispatch 'hl.dsp.window.close({{ window = \"class:{name}\" }})'")
        assert wait(lambda: not windows(name), 30), f"{name} stayed open"

    user("cybexos-apps files")
    assert wait(lambda: windows("folio"), 60), hypr("clients")
    machine.screenshot("default-apps-files")
    close("folio")
    # "Show in folder", as browsers ask for a download: Folio starts over D-Bus.
    user("gdbus call --session --dest org.freedesktop.FileManager1 --object-path /org/freedesktop/FileManager1"
         " --method org.freedesktop.FileManager1.ShowItems \"['file:///home/tester/.config/cybexos/shell.json']\" \"\"")
    assert wait(lambda: windows("folio"), 60), hypr("clients")
    close("folio")
    machine.succeed("grep -q '^accent = ' /home/tester/.local/state/cybexos/theme/folio/theme/colors.toml")
    for path in (".config/ghostty/config", ".config/alacritty/alacritty.toml", ".config/foot/foot.ini"):
        machine.succeed(f"test -s /home/tester/{path}")
    for name in ("kitty.conf", "ghostty.conf", "alacritty.toml", "foot.ini"):
        machine.succeed(f"grep -q background /home/tester/.local/state/cybexos/theme/{name}")
    machine.log("default-apps: passed")

    # ---- Open and Save dialogs ------------------------------------------------
    # Each asks for an Open dialog; Folio's own dialog answers, floating and
    # centred at its size, and closing it cancels. Firefox is told to ask the
    # portal too (Firefox itself is not run here).
    for name, script in (("portal", "${launch "portal" portalOpen}"), ("gtk4", "${launch "gtk4" gtkOpen}"),
                         ("qt", "${launch "qt" qtOpen}")):
        user(script)
        found = wait(lambda: windows("folio-chooser"), 60)
        assert found, f"{name}: no Folio dialog: " + json.dumps([client.get("class") for client in hypr("clients")])
        dialog = found[0]
        size = dialog.get("size") or [0, 0]
        assert dialog.get("floating") and abs(size[0] - 875) <= 2 and abs(size[1] - 600) <= 2, (name, dialog)
        machine.screenshot(f"open-dialog-{name}")
        close("folio-chooser")
        if name == "portal":
            # Closing the dialog answers the app: cancelled.
            assert wait(lambda: machine.succeed("cat /home/tester/portal-answer").strip() == "1", 15), \
                machine.succeed("cat /home/tester/portal-answer")
    policies = json.loads(machine.succeed("cat /etc/firefox/policies/policies.json"))["policies"]
    assert policies["Preferences"]["widget.use-xdg-desktop-portal.file-picker"] == {"Value": 1, "Status": "default"}, policies
    machine.log("open-dialogs: passed")

    log = shell_journal()
    # The whole log is kept; the Assistant's own files must be clean.
    warnings = [line for line in log.splitlines() if QML_ERRORS.search(line) or "warn" in line.lower()]
    errors = [line for line in warnings if QML_ERRORS.search(line) and "Assistant" in line]
    (out / "quickshell.log").write_text(log)
    (out / "pointer-results.json").write_text(json.dumps({"output": monitor, "drags": results, "clicks": clicks,
                                                          "fullscreen": cover,
                                                          "approaches": approaches, "warnings": warnings,
                                                          "assistantQmlErrors": errors}, indent=2) + "\n")
    failed = [r["scenario"] for r in results if not r["passed"]] + ([] if clicks["passed"] else ["d-clicks"]) \
        + ([] if cover["passed"] else ["g-fullscreen"]) \
        + [name for name, r in approaches.items() if not r["passed"]]
    assert not failed, "Pointer scenarios failed: " + ", ".join(failed) + "\n" + json.dumps(
        [{key: r[key] for key in ("scenario", "target", "moved", "after")} for r in results], indent=1)
    assert not errors, "\n".join(errors)
  '';
}
