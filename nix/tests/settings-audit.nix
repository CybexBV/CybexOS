# The installed-desktop audits of Settings and of Omarchy plugin packages, in
# a disposable signed-in Cybex OS desktop.
#
# tests/settings-runtime.py inventories every Settings page and tab and sets
# each of their preferences through the real controls, with the test-only
# IPC target it injects into a private copy of the shell (--prepare; see
# docs/measurements/settings-audit-2026-10-27.md). tests/omarchy-runtime.py
# then installs Omarchy plugin fixtures with `cybex plugin` and drives their
# widgets in the same shell, with a local mpv playing a short tone over MPRIS.
# Both refuse to run outside a guest that carries their marker, hostname and
# QEMU identity, and both require that exactly one managed shell runs.
#
# The extended Settings cases (network, VPN, hotspot and display trials,
# backups and more) need hardware and services a VM test doesn't have; they
# stay with the manual audit.
#
# Two checks run it, `part` 1 and 2, each with half of the pages (settings-runtime.py --part);
# the second one also runs the Omarchy audit, which needs the same prepared shell.
#
# Test-only settings: SDDM signs the user in directly (Cybex OS's own automatic
# login requires verified LUKS).
{ pkgs, module, source, part }:
let
  # What the audits read, so another change to the source doesn't run them again.
  audits = import ../package-source.nix {
    inherit (pkgs) lib;
    inherit source;
    paths = [ "VERSION" "assets" "desktop" "tests/lib" "tests/omarchy-plugins" "tests/omarchy-runtime.py"
      "tests/qml/settings-audit-ipc.fragment" "tests/settings-runtime.py" ];
  };
  mpv = pkgs.mpv.override { scripts = [ pkgs.mpvScripts.mpris ]; };
in pkgs.testers.runNixOSTest {
  name = "cybexos-settings-audit${pkgs.lib.optionalString (part > 1) "-${toString part}"}";
  # A hang fails here, not after the driver's hour (and its retry): about
  # three times this test's run in the full check, at least 10 minutes.
  globalTimeout = 1800;
  nodes.machine = { ... }: {
    imports = [ module ];
    cybexos = { enable = true; primaryUser = "cybexqa"; features = { proprietary = false; steam = false; docker = false; }; };
    networking.hostName = "cybexos-qa";
    users.users.cybexqa = { uid = 1000; initialPassword = "qualification-only"; };
    services.displayManager.autoLogin = { enable = true; user = "cybexqa"; };
    virtualisation = {
      memorySize = 6144;
      cores = 4;
      graphics = true;
      diskSize = 4096;
      qemu.options = [ "-no-user-config" ];
      additionalPaths = [ audits mpv ];
    };
    system.stateVersion = "26.05";
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("display-manager.service")
    session = "XDG_RUNTIME_DIR=/run/user/1000 HOME=/home/cybexqa DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus"
    machine.wait_until_succeeds(f"runuser -u cybexqa -- env {session} systemctl --user is-active quickshell.service", timeout=600)
    machine.succeed("touch /run/cybexos-settings-audit")

    failed = []

    def audit(name, command):
        status, output = machine.execute(f"cd /tmp && PYTHONDONTWRITEBYTECODE=1 ${pkgs.python3.interpreter} -B {command} 2>&1")
        machine.log(output)
        if machine.execute(f"test -e /tmp/{name}.json")[0] == 0:
            machine.copy_from_machine(f"/tmp/{name}.json", "")
        if status != 0:
            failed.append(name)

    # Both run, so one test reports every failure; the reports list each case.
    audit("settings-audit", "${audits}/tests/settings-runtime.py --prepare --part ${toString part} --report /tmp/settings-audit.json")
    if ${if part == 2 then "True" else "False"}:
        audit("omarchy-audit", "${audits}/tests/omarchy-runtime.py --mpv ${mpv}/bin/mpv --report /tmp/omarchy-audit.json")
    assert not failed, f"{', '.join(failed)} failed; see the reports and the log above"
  '';
}
