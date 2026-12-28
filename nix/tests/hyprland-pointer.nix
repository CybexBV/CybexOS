# Boots the Cybex OS desktop into a real Hyprland session and drives it with
# real pointer input: QEMU's USB tablet through QMP input-send-event, as the
# installation qualification does, so Hyprland's own pointer-focus rules
# decide where every event goes. Headless Sway with a virtual pointer cannot
# show those rules.
#
# The Ask Cybex panel (`cybexos-runtime ipc assistant show|hide|toggle`), with
# real keys (QEMU's keyboard) and real clicks on a probe window that reports
# every key and button it receives. Nothing is assumed about how the panel
# starts: it is put away first. Put away, it takes no input: keys and a click
# where it would open reach the window. Shown, it maps its layer on the active
# workspace and takes the keyboard (the launcher's focus grab), so typed keys
# never reach the window (with a signed-in agent they land in its field; this
# VM usually has none, and the panel shows its sign-in instead); a click
# beside it closes it and gives the keyboard and the next click back to the
# window. Toggle opens and closes it. It stays on the workspace it was shown
# on: on another one its layer is unmapped until it is shown there. A
# full-screen window (not a maximized one) covers it, and a click where it
# stood reaches that window, until it is shown over it; back without the
# keyboard, a click beside it reaches the window. At a fractional scale it
# still maps and takes the keyboard.
#
# On that probe window, the light round a new window that the titlebars plugin
# draws (desktop/hypr/window_light.lua): it plays, and moves nothing.
#
# The keys that switch something without a sign of their own (Osd.qml): Caps
# Lock still does its work in that window and the indicator says so, on and
# off, also with Shift held; another keyboard layout is named, and Hyprland
# reading its configuration again is not news.
#
# Shaking the pointer (desktop/hypr/pointer_shake.lua) makes it large, crisp
# and with its tip where the pointer points, also on a turned display at 125%,
# and then normal again. An ordinary fast move, a held button, Reduce motion
# and the switch in Settings keep it as it is. The switch, another theme, a
# changed display and the plugin leaving end it halfway.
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
# automatic login requires verified LUKS), the display is fixed at 1280×800,
# and 1Password is a stand-in. This is VM qualification of the session's
# input handling, not of physical pointer hardware, of 1Password itself or of
# an agent's answers.
{ pkgs, module }:
let
  python = pkgs.python3.interpreter;
  # A terminal program that reports every key and mouse button it receives,
  # so a key or click is known to have reached the window rather than a
  # shell surface.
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
    exec hyprctl -i 0 dispatch 'hl.dsp.exec_cmd("${pkgs.kitty}/bin/kitty --class cxo-probe ${python} ${probe} /home/tester/probe.log", { float = true, size = { 880, 660 }, move = "200 120" })'
  '';
  # The probe's place, should the exec rule not apply: under the panel's
  # bottom-centre spot and well beside it.
  arrangeProbe = pkgs.writeShellScript "cybexos-pointer-probe-arrange" ''
    hyprctl -i 0 dispatch 'hl.dsp.window.float({ action = "set", window = "class:cxo-probe" })'
    hyprctl -i 0 dispatch 'hl.dsp.window.resize({ x = 880, y = 660, window = "class:cxo-probe" })'
    hyprctl -i 0 dispatch 'hl.dsp.window.move({ x = 200, y = 120, window = "class:cxo-probe" })'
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
  portalDialog = method: pkgs.writeShellScript "cybexos-portal-${method}" ''
    export GI_TYPELIB_PATH=${pkgs.lib.makeSearchPath "lib/girepository-1.0" [ pkgs.glib.out pkgs.gobject-introspection ]}
    exec ${pkgs.python3.withPackages (p: [ p.pygobject3 ])}/bin/python3 -I ${./portal-open.py} "Portal test" ${method} \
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
  extraPythonPackages = p: [ p.pillow ];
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
    # A shell settings file before the first sign-in, which "Show in
    # folder" below asks Folio to show.
    systemd.tmpfiles.rules = [
      "d /home/tester/.config 0700 tester users -"
      "d /home/tester/.config/cybexos 0700 tester users -"
      ''f /home/tester/.config/cybexos/shell.json 0600 tester users - {"v":30}''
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

    from PIL import Image, ImageChops

    QML_ERRORS = re.compile(r"TypeError|ReferenceError|Binding loop|is not a type|Type \w+ unavailable"
                            r"|Cannot assign|Unable to assign|Illegal method name|Failed to load configuration")
    PASSWORD = "1password"
    out = machine.out_dir

    machine.start()
    machine.wait_for_unit("display-manager.service")
    uid = machine.succeed("id -u tester").strip()
    # The shell answers later on a busy host than on a computer: the limit for VM checks (cybexos-runtime).
    session = f"XDG_RUNTIME_DIR=/run/user/{uid} HOME=/home/tester DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/{uid}/bus CYBEXOS_IPC_TIMEOUT=30"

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
    # The guide's notification leaves first.
    time.sleep(8)
    park = (width - 40, round(height * 0.55))
    move(*park, 0.5)

    # ---- the Ask Cybex panel ----------------------------------------------------
    # One panel at the bottom centre of the active output, at most 470 px
    # wide, on the workspace it was shown on. Its status keeps `shown` (open),
    # `here` (its workspace is on screen), `present` (both), `workspace`,
    # `screenWorkspace`, `fullscreen`, `composing` and `hasDraft`.
    panel_start = journal_cursor()

    def panel_open(s):
        return bool(s["shown"] and s["present"])

    # Nothing is assumed about how it starts: put away first.
    user("cybexos-runtime ipc assistant hide")
    initial = wait(lambda: (lambda s: s if not s["shown"] else None)(assistant()), 5) or assistant()
    assert initial["available"] and not initial["shown"] and not initial["present"], initial
    assert wait(lambda: not assistant_layers(), 5), assistant_layers()
    machine.screenshot("panel-hidden")

    # A normal window under the panel's spot and beside it, focused.
    user("${launchProbe}")
    machine.wait_until_succeeds(f"runuser -u tester -- env {session} hyprctl -i 0 -j clients | grep -q cxo-probe", timeout=60)
    machine.wait_until_succeeds("grep -q ready /home/tester/probe.log", timeout=60)

    def probe_window():
        return next(c for c in hypr("clients") if c["class"] == "cxo-probe")

    def covers(window, spot):
        (x, y), (w, h) = window["at"], window["size"]
        return x < spot[0] < x + w and y < spot[1] < y + h

    # Where the panel opens (its bottom edge is 24 px above the output's),
    # and a spot well left of its 470 px.
    PANEL_SPOT = (width // 2, height - 44)
    BESIDE = (300, 220)
    probe = probe_window()
    if not probe["floating"] or not covers(probe, PANEL_SPOT) or not covers(probe, BESIDE):
        user("${arrangeProbe}")
        time.sleep(1)
        probe = probe_window()
    assert probe["floating"] and covers(probe, PANEL_SPOT) and covers(probe, BESIDE), probe

    def presses():
        return int(machine.succeed("{ grep -o '<[0-9]*;[0-9]*;[0-9]*M' /home/tester/probe.log || true; } | wc -l").strip())

    def probe_log():
        return machine.succeed("cat /home/tester/probe.log")

    def click_reaches_probe(spot):
        before = presses()
        click(*spot)
        return bool(wait(lambda: presses() != before, 3))

    def keys_reach_probe(text="zq"):
        """Types `text` on QEMU's keyboard; whether any of it reached the probe.
        Its mouse reports and its "ready" hold neither letter."""
        mark = len(probe_log())
        machine.send_chars(text)
        return bool(wait(lambda: any(ch in probe_log()[mark:] for ch in text), 3))

    assert click_reaches_probe(BESIDE), probe_log()
    assert wait(lambda: hypr("activewindow").get("class") == "cxo-probe"), hypr("activewindow")
    home_ws = hypr("activeworkspace")["id"]

    # The light round a new window (desktop/hypr/window_light.lua), which the
    # titlebars plugin draws: it played as the probe opened. Played again it
    # leaves the window as it was, and without optical effects it stays off.
    def window_light():
        return user("hyprctl -i 0 repl 'return require(\"window_light\").opened(hl.get_active_window())'").strip()
    assert "Cybex OS Light" in user("hyprctl -i 0 decorations class:cxo-probe")
    placed = {key: probe_window()[key] for key in ("at", "size", "floating")}
    assert window_light() == "true", user("hyprctl -i 0 repl 'return __cybexos_window_light_error'")
    machine.screenshot("window-light")
    time.sleep(1.5)
    assert {key: probe_window()[key] for key in placed} == placed, (placed, probe_window())
    user("hyprctl -i 0 eval 'cybexos_optical_effects(false)'")
    assert window_light() == "false"
    user("hyprctl -i 0 eval 'cybexos_optical_effects(true)'")

    # ---- the on-screen indicators ------------------------------------------------
    def osd():
        return json.loads(user("cybexos-runtime ipc osd status"))

    def typed(key):
        mark = len(probe_log())
        machine.send_key(key)
        assert wait(lambda: len(probe_log()) > mark, 3), probe_log()
        return probe_log()[mark:].strip()

    # Cybex OS makes it the Compose key (input.lua); somebody wants it back.
    user("hyprctl -i 0 eval 'hl.config({ input = { kb_options = \"\" } })'")
    time.sleep(1)
    assert typed("z") == "b'z'", probe_log()
    machine.send_key("caps_lock")
    assert wait(lambda: osd()["kind"] == "caps" and osd()["caps"], 6), osd()
    machine.screenshot("indicator-caps-lock")
    assert typed("z") == "b'Z'", "the key still does its work: " + probe_log()
    machine.send_key("shift-caps_lock")
    assert wait(lambda: not osd()["caps"], 6), osd()
    assert typed("z") == "b'z'", probe_log()
    assert wait(lambda: not osd()["shown"], 10), osd()
    # The second layout, as Settings or a shortcut switches to it. What comes
    # with it, a layout for every keyboard as the option is read, says nothing.
    user("hyprctl -i 0 eval 'hl.config({ input = { kb_layout = \"us,nl\", kb_variant = \",\" } })'")
    time.sleep(3)
    assert osd()["kind"] == "caps" and not osd()["shown"], osd()
    user("hyprctl -i 0 switchxkblayout current next")
    assert wait(lambda: osd()["kind"] == "layout", 8), osd()
    machine.screenshot("indicator-layout")
    assert osd()["layouts"] == [{"label": "English (US)", "on": False}, {"label": "Dutch", "on": True}], osd()
    user("hyprctl -i 0 switchxkblayout current 0")
    assert wait(lambda: osd()["layouts"][0]["on"], 8), osd()
    user("hyprctl -i 0 eval 'hl.config({ input = { kb_layout = \"us\", kb_variant = \"\", kb_options = \"compose:caps,lv3:ralt_switch\" } })'")
    assert wait(lambda: not osd()["shown"], 10), osd()
    machine.log("indicators: passed")

    # ---- shake to find the pointer ------------------------------------------------
    # Beside the probe, on the wallpaper, where the pointer is an arrow.
    def evaluate(code):
        user("hyprctl -i 0 eval " + shlex.quote(code))

    def shaking():
        """The plugin's word: (on, how large the pointer is now, how often it grew)."""
        on, size, times = user("hyprctl -i 0 repl " + shlex.quote(
            'local s = hl.plugin.hyprbars.pointer_shake() '
            'return ("%s %.2f %d"):format(tostring(s.enabled), s.size, s.times)')).split()
        return on == "true", float(size), int(times)

    def shake(spot, swings=8, pause=0.06, width=80):
        for i in range(swings):
            move(spot[0] + (width if i % 2 else 0), spot[1], pause)
        move(*spot)

    def screen(name):
        machine.screenshot(name)
        return Image.open(out / f"{name}.png").convert("RGB")

    def difference(before, now, box):
        """The box around everything that differs clearly inside `box`."""
        found = ImageChops.difference(before.crop(box), now.crop(box)).convert("L").point(lambda v: 255 if v > 40 else 0).getbbox()
        return found and (found[0] + box[0], found[1] + box[1], found[2] + box[0], found[3] + box[1])

    def still(what):
        time.sleep(0.4)
        on, size, times = shaking()
        assert size == 1 and times == grown, f"{what}: size {size}, grew {times - grown} times"

    SPOT = (60, 420)
    AROUND = (0, 340, 195, 580)
    TUNED = 'local s = require("pointer_shake") s.tuning.hold = %d s.apply()'
    assert shaking()[0], user("hyprctl -i 0 repl 'return __cybexos_pointer_shake_error'")
    move(*BESIDE, 1)
    clear = screen("shake-clear")
    move(*SPOT, 1)
    rest = screen("shake-rest")
    grown = shaking()[2]

    # What isn't a shake: one fast sweep and back, and to and fro at leisure.
    for x in [*range(60, 1200, 120), *range(1200, 60, -120)]:
        move(x, 420, 0.012)
    still("a fast move")
    shake(SPOT, swings=6, pause=0.35)
    still("to and fro at leisure")
    # A held button: text being selected in the probe.
    move(*BESIDE, 0.2)
    button(True)
    shake(BESIDE)
    still("a held button")
    button(False, 0.8)

    # A shake: large for a moment, then exactly as before.
    move(*SPOT, 1)
    shake(SPOT)
    assert wait(lambda: shaking()[2] == grown + 1, 2, 0.05), shaking()
    assert wait(lambda: shaking()[1] == 1, 3, 0.05), shaking()
    time.sleep(0.3)
    assert difference(rest, screen("shake-after"), AROUND) is None, "the pointer is not as it was"

    # Held large to be looked at: 3.6 times the 24 px arrow, its tip where the
    # pointer points. The arrow fills most of its picture's height.
    def large(name, before, around):
        assert wait(lambda: abs(shaking()[1] - 3.6) < 0.01, 3, 0.05), shaking()
        # The plugin reports its new size before QEMU necessarily has the
        # frame. Look for that frame during the hold, without shaking again.
        box = wait(lambda: difference(before, screen(name), around), 2, 0.1)
        machine.log(f"{name}: drawn in {box}")
        assert box, name
        return box

    evaluate(TUNED % 4000)
    shake(SPOT)
    box = large("shake-large", clear, AROUND)
    assert abs(box[0] - SPOT[0]) <= 4 and abs(box[1] - SPOT[1]) <= 4 and 65 < box[3] - box[1] < 90, box
    # It follows the pointer into the window, where the app then asks for
    # another shape: that one is large at once.
    move(*BESIDE, 0.5)
    assert shaking()[1] > 3.5, shaking()
    assert difference(clear, screen("shake-large-window"), AROUND) is None, "it left something behind"
    terminal = machine.succeed("ps -o tty= -p $(pgrep -f '[c]ybexos-pointer-probe.py' | tail -n 1)").strip()
    machine.succeed(f"printf '\\033]22;text\\033\\\\' > /dev/{terminal}")
    # kitty hides its pointer a second after the last movement.
    move(BESIDE[0] + 4, BESIDE[1], 0.2)
    move(*BESIDE, 0.2)
    box = large("shake-large-text", rest, (250, 140, 400, 330))
    assert box[0] < BESIDE[0] - 5 and box[1] < BESIDE[1] - 20 and box[3] > BESIDE[1] + 20, box
    # Turned off halfway, it is normal at once.
    evaluate("cybexos_pointer_shake(false)")
    grown = shaking()[2]
    assert shaking() == (False, 1, grown), shaking()
    machine.succeed(f"printf '\\033]22;\\033\\\\' > /dev/{terminal}")
    evaluate("cybexos_pointer_shake(true)")

    # The switch, as Settings reads it from its file and sends it on.
    def store(value):
        user("${python} -c " + shlex.quote(
            "import json, os; path = '/home/tester/.config/cybexos/shell.json'; settings = json.load(open(path)); "
            f"settings['pointerShake'] = {value}; json.dump(settings, open(path + '.new', 'w')); os.replace(path + '.new', path)"))
        assert wait(lambda: shaking()[0] == value, 10), (value, shaking())
    store(False)
    shake(SPOT)
    still("turned off in Settings")
    store(True)

    # Another theme, halfway: normal again, in the new theme.
    evaluate(TUNED % 1000)
    move(*SPOT, 0.5)
    shake(SPOT)
    assert wait(lambda: shaking()[1] > 3.5, 3, 0.05), shaking()
    user("hyprctl -i 0 setcursor Bibata-Modern-Classic 24")
    assert wait(lambda: shaking()[1] == 1, 6, 0.1), shaking()
    time.sleep(0.3)
    assert difference(rest, screen("shake-theme"), AROUND), "still the old theme's pointer"
    user("hyprctl -i 0 setcursor Adwaita 24")
    time.sleep(0.5)
    assert difference(rest, screen("shake-theme-back"), AROUND) is None, "the pointer is not as it was"

    # A lock, halfway: normal at once, and no shake while locked.
    evaluate(TUNED % 4000)
    shake(SPOT)
    assert wait(lambda: shaking()[1] > 3.5, 3, 0.05), shaking()
    grown = shaking()[2]
    user("hyprctl -i 0 dispatch 'hl.dsp.exec_cmd(\"hyprlock\")'")
    assert wait(lambda: hypr("locked")["locked"], 10, 0.05), hypr("locked")
    assert wait(lambda: shaking()[1] == 1, 1, 0.05), shaking()
    time.sleep(1)
    shake(SPOT)
    still("locked")
    machine.succeed("pkill -USR1 -u tester hyprlock")
    assert wait(lambda: not hypr("locked")["locked"], 10), hypr("locked")
    time.sleep(1)

    # The display turned a quarter at 125%, halfway: normal at once. Shaken
    # there, it is as large and points at the same place.
    move(*SPOT, 0.5)
    shake(SPOT)
    assert wait(lambda: shaking()[1] > 3.5, 3, 0.05), shaking()
    def arrange(scale, transform):
        evaluate(f'hl.monitor({{ output = "{monitor["name"]}", mode = "preferred", position = "0x0", scale = {scale}, transform = {transform} }})')
        assert wait(lambda: (lambda m: abs(m["scale"] - scale) < 0.01 and m["transform"] == transform)(hypr("monitors")[0]), 10)
    arrange(1.25, 1)
    assert wait(lambda: shaking()[1] == 1, 1, 0.05), shaking()
    width, height = 640, 1024
    time.sleep(2)
    move(20, 1000, 1)
    turned = screen("shake-turned-clear")
    move(300, 500, 0.5)
    shake((300, 500))
    # On the panel as it is wired, the desktop's top is at its left.
    box = large("shake-turned", turned, (560, 280, 800, 470))
    tip = (500 * 1.25, 800 - 300 * 1.25)
    assert abs(box[0] - tip[0]) <= 5 and abs(box[3] - tip[1]) <= 5 and 80 < box[2] - box[0] < 112, (box, tip)
    arrange(1, 0)
    width, height = 1280, 800
    time.sleep(2)
    evaluate(TUNED % 320)
    if {key: probe_window()[key] for key in placed} != placed:
        user("${arrangeProbe}")
        time.sleep(1)

    # Reduce motion.
    grown = shaking()[2]
    evaluate("cybexos_reduced_motion(true)")
    shake(SPOT)
    still("Reduce motion")
    evaluate("cybexos_reduced_motion(false)")
    assert click_reaches_probe(BESIDE), probe_log()
    machine.log("pointer-shake: passed")

    # Put away, it takes nothing: keys and a click where it would open reach
    # the window.
    hidden: dict[str, Any] = {"keysReachWindow": keys_reach_probe(),
                              "panelSpotClickReachesWindow": click_reaches_probe(PANEL_SPOT),
                              "layers": assistant_layers()}
    hidden["passed"] = bool(hidden["keysReachWindow"] and hidden["panelSpotClickReachesWindow"] and not hidden["layers"])

    # Shown, it opens on this workspace and takes the keyboard: typed keys
    # never reach the window. A signed-in agent's field takes them as a
    # draft; without one (this VM has no provider sign-in as a rule) the
    # panel shows its sign-in instead of the field, and the keys still stay
    # in the panel. A click beside it ends the focus grab, which closes it;
    # the keyboard and the next click are the window's again. Hyprland may
    # keep the click that ends the grab, so that one is only recorded.
    user("cybexos-runtime ipc assistant show")
    opened = wait(lambda: (lambda s: s if panel_open(s) and s["composing"] else None)(assistant()), 5) or assistant()
    focus: dict[str, Any] = {"opened": opened, "layersMapped": bool(wait(lambda: assistant_layers(), 5))}
    focus["remembersWorkspace"] = opened["workspace"] == home_ws and opened["screenWorkspace"] == home_ws
    # The keyboard first, then the focus grab.
    time.sleep(1)
    machine.screenshot("panel-open")
    focus["keysReachWindow"] = keys_reach_probe()
    typed = assistant()
    focus.update(setupRequired=typed.get("setupRequired"), agentReady=typed.get("agentReady"),
                 hasDraft=typed["hasDraft"], draftExpected=typed.get("setupRequired") is False,
                 stillOpen=panel_open(typed), layers=assistant_layers())
    machine.screenshot("panel-typed")
    focus["besideClickReachedWindow"] = click_reaches_probe(BESIDE)
    focus["closedByBesideClick"] = bool(wait(lambda: not assistant()["shown"], 5)) \
        and bool(wait(lambda: not assistant_layers(), 3))
    focus["keysBackToWindow"] = keys_reach_probe()
    focus["nextClickReachesWindow"] = click_reaches_probe(BESIDE)
    focus["windowFocused"] = hypr("activewindow").get("class") == "cxo-probe"
    focus["passed"] = bool(panel_open(opened) and opened["composing"] and focus["layersMapped"]
                           and focus["remembersWorkspace"] and not focus["keysReachWindow"] and focus["stillOpen"]
                           and (focus["hasDraft"] or not focus["draftExpected"])
                           and focus["closedByBesideClick"] and focus["keysBackToWindow"]
                           and focus["nextClickReachesWindow"] and focus["windowFocused"])

    # Toggle opens it and closes it again.
    toggle: dict[str, Any] = {}
    user("cybexos-runtime ipc assistant toggle")
    toggle["opens"] = bool(wait(lambda: panel_open(assistant()), 5)) and bool(wait(lambda: assistant_layers(), 3))
    user("cybexos-runtime ipc assistant toggle")
    toggle["closes"] = bool(wait(lambda: not assistant()["shown"], 5)) and bool(wait(lambda: not assistant_layers(), 3))
    toggle["passed"] = toggle["opens"] and toggle["closes"]

    # It stays on the workspace it was shown on: on another one it is away,
    # its layer unmapped, until it is shown there.
    work: dict[str, Any] = {}
    user("cybexos-runtime ipc assistant show")
    work["home"] = wait(lambda: (lambda s: s if panel_open(s) and s["workspace"] == home_ws else None)(assistant()), 5) \
        or assistant()
    # The shell can report the panel open before Hyprland maps its layer
    # and hands it the keyboard. Switch only once it is on screen.
    assert wait(assistant_layers, 5), work["home"]
    user("${workspace "2"}")
    assert wait(lambda: hypr("activeworkspace")["id"] == 2), hypr("activeworkspace")
    assert wait(lambda: not hypr("activewindow").get("class")), hypr("activewindow")
    second = hypr("activeworkspace")["id"]
    work["away"] = wait(lambda: (lambda s: s if s["screenWorkspace"] == second and not s["here"] else None)(assistant()), 5) \
        or assistant()
    work["awayUnmapped"] = bool(wait(lambda: not assistant_layers(), 3))
    machine.screenshot("panel-away")
    user("cybexos-runtime ipc assistant show")
    work["brought"] = wait(lambda: (lambda s: s if panel_open(s) and s["workspace"] == second else None)(assistant()), 5) \
        or assistant()
    work["broughtMapped"] = bool(wait(lambda: assistant_layers(), 5))
    machine.screenshot("panel-second-workspace")
    user("${workspace "1"}")
    assert wait(lambda: hypr("activeworkspace")["id"] == home_ws), hypr("activeworkspace")
    work["stayed"] = bool(wait(lambda: (lambda s: s["workspace"] == second and not s["present"])(assistant()), 5)) \
        and bool(wait(lambda: not assistant_layers(), 3))
    user("cybexos-runtime ipc assistant show")
    work["back"] = wait(lambda: (lambda s: s if panel_open(s) and s["workspace"] == home_ws else None)(assistant()), 5) \
        or assistant()
    work["backMapped"] = bool(wait(lambda: assistant_layers(), 5))
    away = work["away"]
    work["passed"] = bool(panel_open(work["home"]) and work["home"]["workspace"] == home_ws and second != home_ws
                          and away["shown"] and not away["here"] and not away["present"]
                          and away["workspace"] == home_ws and work["awayUnmapped"]
                          and panel_open(work["brought"]) and work["brought"]["workspace"] == second
                          and work["broughtMapped"] and work["stayed"]
                          and panel_open(work["back"]) and work["back"]["workspace"] == home_ws and work["backMapped"])

    # ---- a full-screen window covers it -----------------------------------------
    # A maximized window keeps it; one in full screen covers its workspace,
    # and a click where it stood reaches that window, until it is shown over
    # it. Out of full screen it is back, full screen again covers it again,
    # and back once more, without the keyboard, only its own rectangle takes
    # input: a click beside it, and then keys, reach the window.
    def probe_state():
        return next((c.get("fullscreen") for c in hypr("clients") if c["class"] == "cxo-probe"), None)

    cover: dict[str, Any] = {"before": assistant()}
    user("${probeFullscreen "maximized"}")
    cover["maximized"] = wait(lambda: probe_state() == 1, 5) and probe_state()
    time.sleep(1)
    cover["maximizedKeeps"] = (lambda s: panel_open(s) and not s["fullscreen"])(assistant()) and bool(assistant_layers())
    user("${probeFullscreen "maximized"}")
    wait(lambda: probe_state() == 0, 5)
    user("${probeFullscreen "fullscreen"}")
    cover["fullscreen"] = wait(lambda: probe_state() == 2, 5) and probe_state()
    cover["fullscreenCovers"] = bool(wait(lambda: (lambda s: s["fullscreen"] and not s["present"])(assistant()), 5)) \
        and bool(wait(lambda: not assistant_layers(), 3))
    cover["coveredClickReachesWindow"] = click_reaches_probe(PANEL_SPOT)
    machine.screenshot("panel-fullscreen-covers")
    user("cybexos-runtime ipc assistant show")
    cover["calledOver"] = bool(wait(lambda: (lambda s: s["fullscreen"] and panel_open(s))(assistant()), 5)) \
        and bool(wait(lambda: assistant_layers(), 3))
    machine.screenshot("panel-fullscreen-called")
    user("${probeFullscreen "fullscreen"}")
    cover["backAfter"] = bool(wait(lambda: (lambda s: not s["fullscreen"] and panel_open(s))(assistant()), 5))
    user("${probeFullscreen "fullscreen"}")
    cover["coversAgain"] = bool(wait(lambda: (lambda s: s["fullscreen"] and not s["present"])(assistant()), 5)) \
        and bool(wait(lambda: not assistant_layers(), 3))
    user("${probeFullscreen "fullscreen"}")
    cover["after"] = wait(lambda: (lambda s: s if not s["fullscreen"] and panel_open(s) else None)(assistant()), 5) \
        or assistant()
    cover["afterMapped"] = bool(wait(lambda: assistant_layers(), 3))
    time.sleep(1)
    cover["besideClickReachesWindow"] = click_reaches_probe(BESIDE)
    cover["keysReachWindow"] = keys_reach_probe()
    # Recorded only: without the grab, a click beside it may leave it open.
    cover["openAfterBesideClick"] = panel_open(assistant())
    machine.screenshot("panel-unfocused")
    user("cybexos-runtime ipc assistant hide")
    cover["hidden"] = bool(wait(lambda: not assistant()["shown"], 5)) and bool(wait(lambda: not assistant_layers(), 3))
    cover["passed"] = bool(cover["maximized"] == 1 and cover["maximizedKeeps"] and cover["fullscreen"] == 2
                           and cover["fullscreenCovers"] and cover["coveredClickReachesWindow"] and cover["calledOver"]
                           and cover["backAfter"] and cover["coversAgain"] and panel_open(cover["after"])
                           and cover["afterMapped"] and cover["besideClickReachesWindow"] and cover["keysReachWindow"]
                           and cover["hidden"])

    # ---- at a fractional scale ----------------------------------------------------
    # The panel maps and takes the keyboard at 1.25 too, and gives it back.
    frac: dict[str, Any] = {}
    output = monitor["name"]
    user(f"hyprctl -i 0 eval 'hl.monitor({{ output = \"{output}\", mode = \"preferred\", position = \"0x0\", scale = 1.25 }})'")
    scaled = wait(lambda: (lambda m: m if abs(m["scale"] - 1.25) < 0.01 else None)(hypr("monitors")[0]), 10)
    frac["monitor"] = scaled or hypr("monitors")[0]
    if scaled:
        width, height = round(scaled["width"] / scaled["scale"]), round(scaled["height"] / scaled["scale"])
        time.sleep(2)
        assert click_reaches_probe(BESIDE), probe_log()
        user("cybexos-runtime ipc assistant show")
        frac["opened"] = bool(wait(lambda: panel_open(assistant()), 5)) and bool(wait(lambda: assistant_layers(), 3))
        time.sleep(1)
        frac["layers"] = assistant_layers()
        frac["keysReachWindow"] = keys_reach_probe()
        machine.screenshot("panel-fractional")
        user("cybexos-runtime ipc assistant hide")
        frac["hidden"] = bool(wait(lambda: not assistant()["shown"], 5)) and bool(wait(lambda: not assistant_layers(), 3))
        frac["nextClickReachesWindow"] = click_reaches_probe(BESIDE)
        frac["keysBackToWindow"] = keys_reach_probe()
    user(f"hyprctl -i 0 eval 'hl.monitor({{ output = \"{output}\", mode = \"preferred\", position = \"0x0\", scale = 1 }})'")
    assert wait(lambda: abs(hypr("monitors")[0]["scale"] - 1) < 0.01, 10), hypr("monitors")
    width, height = 1280, 800
    time.sleep(2)
    frac["passed"] = bool(scaled and frac["opened"] and not frac["keysReachWindow"] and frac["hidden"]
                          and frac["nextClickReachesWindow"] and frac["keysBackToWindow"])

    panel: dict[str, dict[str, Any]] = {"hidden": hidden, "focus": focus, "toggle": toggle, "workspace": work,
                                        "fullscreen": cover, "fractional": frac}
    for name, record in panel.items():
        machine.log(f"panel-{name}: " + ("passed" if record["passed"] else "FAILED") + " " + json.dumps(
            {key: value for key, value in record.items() if not isinstance(value, (dict, list))}))
    panel_journal = shell_journal(panel_start).splitlines()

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

    user("${launch "omawrite" "omawrite"}")
    assert wait(lambda: windows("omawrite"), 60), hypr("clients")
    close("omawrite")

    user("cybexos-apps files")
    assert wait(lambda: windows("folio"), 60), hypr("clients")
    machine.screenshot("default-apps-files")
    close("folio")
    # "Show in folder", as browsers ask for a download: Folio starts over D-Bus.
    # Its last window can disappear before the old process releases the name.
    # Require a cold start so ShowItems cannot reach the closing instance.
    owner = ("gdbus call --session --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus"
             " --method org.freedesktop.DBus.NameHasOwner org.freedesktop.FileManager1")
    assert wait(lambda: user(owner).strip() == "(false,)", 30), "Folio kept its D-Bus name"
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
    # The portal also asks for a Save dialog; Folio's own dialog answers, floating and
    # centred at its size, and closing it cancels. Firefox is told to ask the
    # portal too (Firefox itself is not run here).
    for name, script in (("portal", "${launch "portal" (portalDialog "OpenFile")}"),
                         ("save", "${launch "save" (portalDialog "SaveFile")}"),
                         ("gtk4", "${launch "gtk4" gtkOpen}"),
                         ("qt", "${launch "qt" qtOpen}")):
        user(script)
        found = wait(lambda: windows("folio-chooser"), 60)
        assert found, f"{name}: no Folio dialog: " + json.dumps([client.get("class") for client in hypr("clients")])
        dialog = found[0]
        size = dialog.get("size") or [0, 0]
        assert dialog.get("floating") and abs(size[0] - 875) <= 2 and abs(size[1] - 600) <= 2, (name, dialog)
        machine.screenshot(f"open-dialog-{name}")
        close("folio-chooser")
        if name in ("portal", "save"):
            # Closing the dialog answers the app: cancelled.
            assert wait(lambda: machine.succeed("cat /home/tester/portal-answer").strip() == "1", 15), \
                machine.succeed("cat /home/tester/portal-answer")
    policies = json.loads(machine.succeed("cat /etc/firefox/policies/policies.json"))["policies"]
    assert policies["Preferences"]["widget.use-xdg-desktop-portal.file-picker"] == {"Value": 1, "Status": "default"}, policies
    machine.log("open-dialogs: passed")

    # ---- the plugin leaves while the pointer is large ------------------------------
    # Hyprland goes on, with its own pointer.
    move(*SPOT, 1)
    before = screen("shake-unload-before")
    evaluate(TUNED % 4000)
    shake(SPOT)
    assert wait(lambda: shaking()[1] > 3.5, 3, 0.05), shaking()
    compositor = machine.succeed("pgrep -u tester -f '[H]yprland.*--config' | head -n 1")
    user("hyprctl -i 0 plugin unload /etc/cybexos/titlebars.so")
    time.sleep(2)
    assert machine.succeed("pgrep -u tester -f '[H]yprland.*--config' | head -n 1") == compositor
    assert difference(before, screen("shake-unloaded"), AROUND) is None, "the pointer stayed large"
    machine.log("pointer-shake unload: passed")

    log = shell_journal()
    # The whole log is kept; the Assistant's own files must be clean.
    warnings = [line for line in log.splitlines() if QML_ERRORS.search(line) or "warn" in line.lower()]
    errors = [line for line in warnings if QML_ERRORS.search(line) and "Assistant" in line]
    (out / "quickshell.log").write_text(log)
    (out / "pointer-results.json").write_text(json.dumps({"output": monitor, "panel": panel, "panelJournal": panel_journal,
                                                          "warnings": warnings, "assistantQmlErrors": errors},
                                                         indent=2) + "\n")
    failed = {name: record for name, record in panel.items() if not record["passed"]}
    assert not failed, "Panel scenarios failed: " + ", ".join(failed) + "\n" + json.dumps(failed, indent=1)
    assert not errors, "\n".join(errors)
  '';
}
