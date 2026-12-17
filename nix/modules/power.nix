{ config, lib, pkgs, ... }:
let
  guard = pkgs.callPackage ../packages/lid-guard.nix {};
in {
  config = lib.mkIf config.cybexos.enable {
    # Docking is defined by connected DRM outputs, not logind's enabled/DPMS
    # test or a dock switch that can remain present after its display is gone.
    # The guard inhibits only handle-lid-switch, never sleep or idle suspend.
    services.logind.settings.Login = {
      HandleLidSwitch = lib.mkDefault "suspend";
      HandleLidSwitchExternalPower = lib.mkDefault "suspend";
      HandleLidSwitchDocked = lib.mkDefault "suspend";
    };
    systemd.services.cybexos-lid-guard = {
      description = "Keep external-display lid policy independent of DPMS";
      wantedBy = [ "multi-user.target" "systemd-logind.service" ];
      after = [ "systemd-logind.service" ];
      before = [ "display-manager.service" ];
      partOf = [ "systemd-logind.service" ];
      # The fd store only survives restart jobs. switch-to-configuration's
      # default stop-before-activation releases it, and logind suspends the
      # closed lid in the gap (seen applying 1.0.47 -> 1.0.50). An explicit
      # stop must still release the inhibitor, so never preserve past stops.
      stopIfChanged = false;
      serviceConfig = {
        Type = "notify";
        # Keep the inhibitor alive while an update restarts the service, even
        # with the lid closed and the external display already in DPMS off.
        FileDescriptorStoreMax = 1;
        FileDescriptorStorePreserve = "restart";
        ExecStart = "${guard}/bin/cybexos-lid-guard";
        Restart = "on-failure";
        RestartSec = 1;
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        RestrictAddressFamilies = [ "AF_UNIX" "AF_NETLINK" ];
      };
    };
    cybexos.updates.additionalHealthServices = [ "cybexos-lid-guard.service" ];
    # Apple's Studio Display XDR drops its picture about 22 s after its USB
    # hubs autosuspend over Thunderbolt, while its camera and speakers keep
    # working (Omarchy #7388, Dell XPS 14). Keep its two hubs and the display
    # itself awake. "bind" comes after the hub driver has turned autosuspend
    # on; "add" also covers a display connected at boot.
    services.udev.extraRules = ''
      ACTION=="add|bind", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="05ac", ATTR{idProduct}=="8011|8012|1116", TEST=="power/control", ATTR{power/control}="on"
    '';
  };
}
