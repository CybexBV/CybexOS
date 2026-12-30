# Shell startup must never wait for network-online.target or slow system D-Bus
# daemons. NetworkManager-wait-online is held (and with it
# network-online.target, tailscaled, and multi-user.target) until the test has
# seen all this and lets the network come up. It used to wait 15 seconds
# instead: on a busy host the VM needs longer than that to boot at all, and
# the race failed releases 1.0.67 and 1.0.78 for nothing.
#   1. Quickshell reaches "Configuration Loaded" quickly after "Launching config".
#   2. The menubar and its clock island are mapped before network-online.target.
#   3. power-profiles-daemon starts early without waiting on multi-user.target,
#      display-manager.target, or network-online.target, and no other shell
#      startup dependency is ordered after network-online.target.
#   4. Once power-profiles-daemon is up, the shell's lazy PowerProfileState
#      bridge tracks live changes and the battery's panel switches profiles.
#
# This is VM qualification on Hyprland's software renderer, not physical
# Wi-Fi or hardware profiling.
{ pkgs, module }:
let
  dismissedWelcome = pkgs.writeText "cybexos-welcome-dismissed.json" (builtins.toJSON {
    v = 1;
    status = "dismissed";
    step = "hello";
    seen = [ ];
    checklist = { };
    version = "";
    notified = true;
  });
in pkgs.testers.runNixOSTest {
  name = "cybexos-shell-startup";
  # A hang fails here, not after the driver's hour (and its retry): about
  # three times this test's run in the full check, at least 10 minutes.
  globalTimeout = 600;
  nodes.machine = { ... }: {
    imports = [ module ];
    cybexos = {
      enable = true;
      primaryUser = "tester";
      features = { proprietary = false; steam = false; docker = false; tailscale = true; };
    };
    networking.hostName = "machine";
    users.users.tester.initialPassword = "qualification-only";
    services.displayManager.autoLogin = { enable = true; user = "tester"; };
    # Simulate late Wi-Fi: hold NetworkManager-wait-online (which holds
    # network-online.target, tailscaled.service, and multi-user.target)
    # until the test creates the file.
    systemd.services.NetworkManager-wait-online.serviceConfig.ExecStartPre =
      [ (pkgs.writeShellScript "hold-the-network" "until [ -e /run/cybexos-network-arrives ]; do ${pkgs.coreutils}/bin/sleep 0.2; done") ];
    # Keep the desktop uncovered on login, as on every boot after first run.
    systemd.tmpfiles.rules = [
      "d /home/tester/.local 0700 tester users -"
      "d /home/tester/.local/state 0700 tester users -"
      "d /home/tester/.local/state/cybexos 0700 tester users -"
      "C /home/tester/.local/state/cybexos/welcome.json 0600 tester users - ${dismissedWelcome}"
    ];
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
    import re
    import time

    QML_ERRORS = re.compile(
        r"TypeError|ReferenceError|Binding loop|is not a type|Type \w+ unavailable"
        r"|Cannot assign|Unable to assign|Illegal method name|Failed to load configuration"
    )

    ANSI_RE = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")

    def show(unit, prop):
        return machine.succeed(f"systemctl show -p {prop} --value {unit}").strip()

    def decode_message(entry):
        msg = entry.get("MESSAGE", "")
        if isinstance(msg, list):
            msg = bytes(msg).decode("utf-8", "replace")
        return ANSI_RE.sub("", str(msg))

    def shell_entries():
        out = machine.succeed("journalctl _SYSTEMD_USER_UNIT=quickshell.service -b --no-pager -o json || true")
        entries = []
        for line in out.splitlines():
            if not line.strip():
                continue
            entry = json.loads(line)
            entry["_text"] = decode_message(entry)
            entries.append(entry)
        return entries

    machine.start()
    # Wait for SDDM, not multi-user.target (which is held with the network).
    machine.wait_for_unit("display-manager.service")
    uid = machine.succeed("id -u tester").strip()
    session = f"XDG_RUNTIME_DIR=/run/user/{uid} HOME=/home/tester DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/{uid}/bus"

    def user(command):
        return machine.succeed(f"runuser -u tester -- env {session} {command}")

    def bar_mapped():
        status, out = machine.execute(f"runuser -u tester -- env {session} hyprctl -i 0 -j layers")
        if status != 0:
            return False
        try:
            data = json.loads(out)
        except ValueError:
            return False
        # The bar reserves the space. The clock itself is on the second layer.
        return any(
            {"qs-bar", "qs-bar-popout"} <= {
                layer.get("namespace")
                for level in monitor.get("levels", {}).values()
                for layer in level
                if layer.get("w", 0) > 0 and layer.get("h", 0) > 0
            }
            for monitor in data.values()
        )

    def loaded_and_bar_visible(_):
        entries = shell_entries()
        loaded = any("Configuration Loaded" in e["_text"] for e in entries)
        return loaded and bar_mapped()

    # ---- bar visible before network-online.target ------------------------
    retry(loaded_and_bar_visible, timeout_seconds=120)
    bar_uptime = float(machine.succeed("cut -d' ' -f1 /proc/uptime").strip())
    net_state_at_bar = show("network-online.target", "ActiveState")
    nm_wait_state_at_bar = show("NetworkManager-wait-online.service", "ActiveState")
    print(f"qs-bar mapped at uptime {bar_uptime:.2f} s; "
          f"network-online.target={net_state_at_bar}, NetworkManager-wait-online={nm_wait_state_at_bar}")
    machine.screenshot("bar-before-network-online")
    # The network is still held, so nothing up to here can have waited for it.
    assert (net_state_at_bar, nm_wait_state_at_bar) == ("inactive", "activating"), (
        f"the network was not held back: network-online.target={net_state_at_bar}, "
        f"NetworkManager-wait-online={nm_wait_state_at_bar}"
    )

    # ---- fast Configuration Loaded ---------------------------------------
    entries = shell_entries()
    launching_us = next(int(e["__MONOTONIC_TIMESTAMP"]) for e in entries if "Launching config" in e["_text"])
    loaded_us = next(int(e["__MONOTONIC_TIMESTAMP"]) for e in entries if "Configuration Loaded" in e["_text"])
    load_seconds = (loaded_us - launching_us) / 1e6
    print(f"Quickshell Launching config -> Configuration Loaded: {load_seconds:.3f} s")
    # Software rendering in a KVM VM adds ~0.4 s of Mesa EGL probe overhead on top
    # of QML compilation (~1.7 s on bare KVM, ~3-4 s in nested-KVM CI when the
    # image job runs alongside, vs >15 s when blocked on network-online).
    assert load_seconds <= 6.0, f"Quickshell took {load_seconds:.3f} s from Launching config to Configuration Loaded"

    # ---- software GL detection in KVM virtio-vga VM ----------------------
    qs_pid = user("systemctl --user show -p MainPID --value quickshell.service").strip()
    assert qs_pid.isdigit() and int(qs_pid) > 0, f"unexpected quickshell MainPID: {qs_pid!r}"
    qs_env = machine.succeed(f"tr '\\0' '\\n' < /proc/{qs_pid}/environ")
    assert "CYBEXOS_SOFTWARE_GL=1" in qs_env.splitlines(), (
        "cybexos-runtime did not export CYBEXOS_SOFTWARE_GL=1 in KVM virtio-vga VM; "
        f"/sys/class/drm={machine.succeed('ls -la /sys/class/drm')}"
    )

    # ---- unit ordering and early power-profiles-daemon -------------------
    ppd_after = show("power-profiles-daemon.service", "After").split()
    forbidden = {"multi-user.target", "display-manager.target", "network-online.target"}
    assert not (forbidden & set(ppd_after)), f"power-profiles-daemon After= still contains {forbidden & set(ppd_after)}: {ppd_after}"
    for unit in ("systemd-user-sessions.service", "display-manager.service", "upower.service", "polkit.service", "dbus.service"):
        after = show(unit, "After").split()
        assert "network-online.target" not in after, f"{unit} waits for network-online.target: {after}"
    machine.wait_for_unit("power-profiles-daemon.service", timeout=120)
    ppd_active_us = int(show("power-profiles-daemon.service", "ActiveEnterTimestampMonotonic"))
    assert show("network-online.target", "ActiveState") != "active", (
        "power-profiles-daemon did not become active before network-online.target"
    )

    # ---- the network arrives, and what waits for it follows ---------------
    machine.succeed("touch /run/cybexos-network-arrives")
    machine.wait_for_unit("network-online.target")
    machine.wait_for_unit("multi-user.target")
    net_online_us = int(show("network-online.target", "ActiveEnterTimestampMonotonic"))
    print(f"PPD active at {ppd_active_us / 1e6:.2f} s, QS loaded at {loaded_us / 1e6:.2f} s, "
          f"network-online at {net_online_us / 1e6:.2f} s")
    assert loaded_us < net_online_us, f"Quickshell loaded ({loaded_us}) after network-online ({net_online_us})"
    assert ppd_active_us < net_online_us, f"PPD started ({ppd_active_us}) after network-online ({net_online_us})"

    # ---- power-profile control works once PPD is up ----------------------
    def animations_enabled():
        data = json.loads(user("hyprctl -i 0 -j getoption animations:enabled"))
        if "bool" in data:
            return bool(data["bool"])
        return bool(data.get("int", 0))

    def has_layer(namespace):
        data = json.loads(user("hyprctl -i 0 -j layers"))
        return any(
            layer.get("namespace") == namespace
            for monitor in data.values()
            for level in monitor.get("levels", {}).values()
            for layer in level
        )

    assert machine.succeed("powerprofilesctl get").strip() == "balanced"
    retry(lambda _: animations_enabled() is True, timeout_seconds=30)
    # External change to power-saver must propagate through the lazy bridge ->
    # Activity.powerSaver -> Hyprland compositor effects.
    machine.succeed("powerprofilesctl set power-saver")
    assert machine.succeed("powerprofilesctl get").strip() == "power-saver"
    retry(lambda _: animations_enabled() is False, timeout_seconds=30)

    # Open the battery's panel and switch back to Balanced via the control.
    user("CYBEXOS_IPC_TIMEOUT=15 cybexos-runtime ipc popouts open battery")
    retry(lambda _: has_layer("qs-bar-popout"), timeout_seconds=30)
    time.sleep(0.5)
    # The first Tab stop is the power profile (at Saver); choose Balanced.
    machine.send_key("tab")
    time.sleep(0.2)
    machine.send_key("right")
    retry(lambda _: machine.succeed("powerprofilesctl get").strip() == "balanced", timeout_seconds=15)
    retry(lambda _: animations_enabled() is True, timeout_seconds=30)
    machine.screenshot("power-drawer-balanced")
    user("CYBEXOS_IPC_TIMEOUT=15 cybexos-runtime ipc popouts close")

    # ---- sound, dialogs and the administrator prompt ----------------------
    # The updater asks the same before and after an update (health.PROBES);
    # new NixOS packages must pass this before machines get them.
    probes = json.loads(machine.succeed("cybexos-health baseline"))["probes"]
    assert {"audio", "portal", "administrator"} <= set(probes), probes

    # ---- no QML errors ---------------------------------------------------
    journal = machine.succeed("journalctl _SYSTEMD_USER_UNIT=quickshell.service -b --no-pager")
    assert not QML_ERRORS.search(journal), journal
  '';
}
