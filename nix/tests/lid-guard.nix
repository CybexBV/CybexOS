# Real logind, DRM udev events and a virtual input lid in a disposable VM.
# Only DRM status files and the final sleep operation are fixtures: no physical
# display, firmware sleep or desktop lock qualification is claimed here.
# The Apple display USB rule runs against gadgets on a dummy USB host.
{ pkgs }:
let
  python = pkgs.python3.withPackages (p: [ p.evdev ]);
  lid = pkgs.writeText "cybexos-test-lid.py" ''
    import os
    from evdev import UInput, ecodes
    with UInput({ecodes.EV_SW: [ecodes.SW_LID]}, name='Cybex OS test lid') as device:
        os.mkfifo('/run/test-lid', 0o600)
        with os.fdopen(os.open('/run/test-lid', os.O_RDWR)) as commands:
            for command in commands:
                device.write(ecodes.EV_SW, ecodes.SW_LID, int(command.strip()))
                device.syn()
  '';
  sleep = pkgs.writeShellScript "cybexos-test-sleep" ''
    echo sleep >> /run/test-sleeps
  '';
in pkgs.testers.runNixOSTest {
  name = "cybexos-lid-guard";
  # A hang fails here, not after the driver's hour (and its retry): about
  # three times this test's run in the full check, at least 10 minutes.
  globalTimeout = 600;
  nodes.machine = { lib, ... }: {
    imports = [ ../modules/power.nix ];
    options.cybexos = {
      enable = lib.mkEnableOption "Cybex OS test policy";
      updates.additionalHealthServices = lib.mkOption { type = lib.types.listOf lib.types.str; default = []; };
    };
    config = {
      cybexos.enable = true;
      boot.kernelModules = [ "uinput" ];
      services.logind.settings.Login.HoldoffTimeoutSec = 1;
      systemd.tmpfiles.rules = [
        "d /run/test-drm/card1-DP-1 0755 root root -"
        "f /run/test-drm/card1-DP-1/status 0644 root root - connected"
        "f /run/test-drm/card1-DP-1/enabled 0644 root root - disabled"
      ];
      systemd.services.cybexos-lid-guard = {
        # Mount the fixture only into the guard. logind and udev remain real.
        serviceConfig.BindReadOnlyPaths = [ "/run/test-drm:/sys/class/drm" ];
      };
      systemd.services.test-lid = {
        wantedBy = [ "multi-user.target" ];
        after = [ "systemd-logind.service" ];
        serviceConfig.ExecStart = "${python}/bin/python3 ${lid}";
      };
      systemd.services.systemd-suspend.serviceConfig.ExecStart = lib.mkForce [ "" "${sleep}" ];
      # Stands in for the kernel's hub default and for power tools: every USB
      # device is first allowed to autosuspend, before Cybex OS's own rule.
      services.udev.packages = [ (pkgs.writeTextDir "lib/udev/rules.d/70-test-usb-autosuspend.rules" ''
        ACTION=="add|bind", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", TEST=="power/control", ATTR{power/control}="auto"
      '') ];
      # An update changes the guard's unit (new store path). The switch must
      # carry the stored inhibitor across it, lid closed and display off.
      specialisation.updated.configuration = {
        systemd.services.cybexos-lid-guard.environment.CYBEXOS_TEST_SWITCH = "updated";
      };
      virtualisation = { memorySize = 1024; cores = 2; graphics = true; qemu.options = [ "-no-user-config" ]; };
      system.stateVersion = "26.05";
    };
  };
  testScript = ''
    import time

    def lid(closed):
        machine.succeed("echo " + str(int(closed)) + " > /run/test-lid")
        expected = "true" if closed else "false"
        machine.wait_until_succeeds("busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager LidClosed | grep -w " + expected)

    def output(status):
        machine.succeed("echo " + status + " > /run/test-drm/card1-DP-1/status")
        machine.succeed("udevadm trigger --action=change --subsystem-match=drm; udevadm settle")

    def sleeps():
        return int(machine.succeed("if test -f /run/test-sleeps; then wc -l < /run/test-sleeps; else echo 0; fi").strip())

    def inhibited():
        return machine.execute("systemd-inhibit --list --no-pager | grep -F 'Cybex OS external display'")[0] == 0

    machine.start()
    machine.wait_for_unit("cybexos-lid-guard.service")
    machine.wait_for_unit("test-lid.service")
    machine.wait_until_succeeds("test -p /run/test-lid")
    machine.wait_until_succeeds("journalctl -b -u systemd-logind --no-pager | grep -F 'Cybex OS test lid'")
    # Ensure this test has an actual DRM device/event source to trigger.
    machine.succeed("test -n \"$(find /sys/class/drm -name card0 -print)\"")
    assert inhibited()
    lid(True)
    time.sleep(4)
    assert sleeps() == 0, 'DPMS-disabled connected output must keep lid handling inhibited'

    # The updater must be able to restart the guard while the lid is closed
    # and the external output is disabled, with no inhibitor gap.
    before = machine.succeed("systemctl show cybexos-lid-guard -p MainPID --value")
    machine.succeed("systemctl restart cybexos-lid-guard.service")
    after = machine.succeed("systemctl show cybexos-lid-guard -p MainPID --value")
    assert before != after and inhibited()
    time.sleep(4)
    assert sleeps() == 0, 'service restart exposed logind to the closed lid'

    # The updater's real path is a configuration switch with a changed unit.
    # The default stop-before-activation releases the stored inhibitor, and
    # logind handles the still-closed lid at once (observed applying
    # 1.0.47 -> 1.0.50). The unit must be restarted after activation instead.
    before = machine.succeed("systemctl show cybexos-lid-guard -p MainPID --value")
    machine.succeed("/run/current-system/specialisation/updated/bin/switch-to-configuration test >&2")
    after = machine.succeed("systemctl show cybexos-lid-guard -p MainPID --value")
    assert before != after, 'the switch did not restart the changed guard'
    assert inhibited()
    time.sleep(4)
    assert sleeps() == 0, 'configuration switch exposed logind to the closed lid'

    output('disconnected')
    time.sleep(0.6)
    output('connected')
    time.sleep(4)
    assert inhibited() and sleeps() == 0, 'subsecond dropout caused suspend'

    start = time.monotonic()
    output('disconnected')
    time.sleep(1)
    assert inhibited() and sleeps() == 0, 'disconnect was not debounced'
    machine.wait_until_succeeds("test -s /run/test-sleeps", timeout=10)
    elapsed = time.monotonic() - start
    lid(False)
    assert elapsed >= 3, elapsed
    assert not inhibited(), 'sustained disconnect must restore logind lid handling'

    # No external connection: a fresh lid close must not wait for the grace.
    previous = sleeps()
    start = time.monotonic()
    lid(True)
    machine.wait_until_succeeds("test $(wc -l < /run/test-sleeps) -gt " + str(previous), timeout=5)
    elapsed = time.monotonic() - start
    lid(False)
    assert elapsed < 3, elapsed

    # The inhibitor covers only lid handling: explicit sleep still works.
    output('connected')
    machine.wait_until_succeeds("systemd-inhibit --list --no-pager | grep -F 'Cybex OS external display'")
    previous = sleeps()
    machine.succeed("systemctl suspend")
    machine.wait_until_succeeds("test $(wc -l < /run/test-sleeps) -gt " + str(previous), timeout=5)
    assert sleeps() > previous and inhibited()

    machine.succeed("systemctl restart systemd-logind.service")
    machine.wait_for_unit("cybexos-lid-guard.service")
    machine.wait_until_succeeds("systemd-inhibit --list --no-pager | grep -F 'Cybex OS external display'")
    machine.succeed("systemctl stop cybexos-lid-guard.service")
    assert not inhibited(), 'stopping the guard leaked its stored inhibitor'
    machine.succeed("systemctl start cybexos-lid-guard.service")
    assert inhibited()
    machine.fail("journalctl -b -u cybexos-lid-guard --no-pager | grep -E 'Traceback|Failed to store|Failed to remove'")

    # The Studio Display XDR's USB hubs stay awake. A dummy USB host plugs in
    # two gadgets through real udev: one with the display's USB 3.1 hub ID
    # and one with another Apple ID, which must keep the earlier policy.
    machine.succeed("modprobe dummy_hcd num=2 && modprobe libcomposite")
    machine.succeed("mountpoint -q /sys/kernel/config || mount -t configfs none /sys/kernel/config")

    def plug(name, product, udc):
        g = "/sys/kernel/config/usb_gadget/" + name
        machine.succeed(
            f"mkdir -p {g}/configs/c.1 {g}/functions/acm.usb0"
            f" && echo 0x05ac > {g}/idVendor && echo 0x{product} > {g}/idProduct"
            f" && ln -s {g}/functions/acm.usb0 {g}/configs/c.1/"
            f" && echo {udc} > {g}/UDC")

    def usb_power(product):
        return machine.succeed(
            "for d in /sys/bus/usb/devices/*; do"
            " if [ \"$(cat $d/idVendor 2>/dev/null)\" = 05ac ] && [ \"$(cat $d/idProduct)\" = " + product + " ];"
            " then cat $d/power/control; fi; done").strip()

    plug("display-hub", "8012", "dummy_udc.0")
    plug("other", "12a8", "dummy_udc.1")
    machine.wait_until_succeeds("test -n \"$(for d in /sys/bus/usb/devices/*; do grep -lx 12a8 $d/idProduct; done 2>/dev/null)\"")
    machine.wait_until_succeeds("test -n \"$(for d in /sys/bus/usb/devices/*; do grep -lx 8012 $d/idProduct; done 2>/dev/null)\"")
    machine.succeed("udevadm settle")
    assert usb_power("8012") == "on", 'the Studio Display hub may still autosuspend: ' + usb_power("8012")
    assert usb_power("12a8") == "auto", 'the rule reached another Apple device: ' + usb_power("12a8")
  '';
}
