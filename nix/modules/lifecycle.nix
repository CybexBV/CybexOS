{ config, lib, pkgs, ... }:
let cfg = config.cybexos;
    xps14or16 = cfg.hardware.xps.enable && lib.elem cfg.hardware.xps.sku [ "0DB9" "0DBA" ];
    worker = action: {
      description = "Cybex OS ${action}";
      unitConfig.ConditionPathExists = "!/etc/cybexos/installer";
      path = [ cfg.updaterPackage cfg.desktopPackage pkgs.nix pkgs.systemd pkgs.util-linux pkgs.hyprland ];
      restartIfChanged = false;
      stopIfChanged = false;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${cfg.updaterPackage}/bin/cybexos-admin ${action}";
        TimeoutStartSec = "infinity";
        UMask = "0077";
        KillMode = "control-group";
      };
    };
in {
  options.cybexos.updates = {
    channel = lib.mkOption {
      type = lib.types.enum [ "stable" "beta" ];
      # The stable channel rejects prereleases, so a prerelease vendor release
      # follows beta by default. Administrators may still select either.
      default = if builtins.match "[0-9]+\\.[0-9]+\\.[0-9]+-.+" cfg.release.version != null then "beta" else "stable";
      defaultText = lib.literalMD ''`"beta"` for a prerelease `cybexos.release.version`, otherwise `"stable"`'';
      description = ''
        The Cybex OS release channel this machine declares. Stable takes the
        newest release published to stable; beta also takes releases on the
        beta channel first. An administrator's runtime choice
        (`cybex update channel`, Settings or Software Update, kept in
        /var/lib/cybexos/update-channel.json) overrides it without a rebuild.
        NixOS packages come with the releases of the channel: each release
        pins its Nixpkgs revision.
      '';
    };
    additionalHealthServices = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "my-critical-service.service" ];
      description = "Additional systemd units that must be active before a deployment can be accepted.";
    };
    reportedHealthServices = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "my-optional-device.service" ];
      description = "Systemd units whose failure is reported after a deployment but never rejects or rolls it back.";
    };
  };
  config = lib.mkMerge [ (lib.mkIf (cfg.enable || cfg.installationMedium) {
    # The medium installs its own release and passes its channel policy on.
    # The NixOS branch is the machine's own flake.lock's, not a policy here.
    environment.etc."cybexos/update.json".text = builtins.toJSON { schema = 1; channel = cfg.updates.channel; };
  }) (lib.mkIf cfg.enable {
    # units and userUnits must work: a deployment that breaks one is rolled
    # back. The reported lists cover optional devices such as a camera or
    # speaker tuning: a failure there is shown after the deployment, but never
    # holds back the whole update. Release qualification catches those.
    environment.etc."cybexos/health-services.json".text = builtins.toJSON {
      schema = 1;
      units = lib.unique ([ "multi-user.target" "NetworkManager.service" "display-manager.service" ]
        ++ lib.optional config.services.libreswan.enable "ipsec.service"
        ++ cfg.updates.additionalHealthServices);
      userUnits = lib.optional config.systemd.user.services.hypridle.enable "hypridle.service";
      # The haptic touchpad and speaker voicing are known on the XPS 14/16; the
      # XPS 13 starts the haptic daemon only if its touchpad turns out to be one.
      reportedUnits = lib.unique (lib.optional xps14or16 "xps-haptic-touchpad.service"
        ++ lib.optionals (cfg.hardware.xps.enable && cfg.hardware.xps.camera)
          [ "xps-ipu7-abi.service" "v4l2-relayd-ipu7.service" ]
        ++ cfg.updates.reportedHealthServices);
      reportedUserUnits = lib.optional xps14or16 "xps-speaker-tuning.service";
    };
    systemd.tmpfiles.rules = [
      "d /var/lib/cybexos 0755 root root -"
      "d /var/lib/cybexos/transactions 0700 root root -"
      "d /var/lib/cybexos/working 0755 root root -"
      "d /var/lib/cybexos/cache 0700 root root -"
      "d /var/lib/cybexos/requests 0700 root root -"
      "d /var/lib/cybexos/request-status 0755 root root -"
    ];
    systemd.services = {
      "cybexos-update@" = worker "update %i";
      cybexos-region = worker "region";
      "cybexos-software@" = worker "software %i";
      "cybexos-maintenance-policy@" = worker "maintenance-policy %i";
      "cybexos-maintenance@" = worker "maintenance %i";
      # Only background requests can also install verified coding tool
      # updates, with the administrator's prior opt-in. No caller input.
      cybexos-update-auto = lib.recursiveUpdate (worker "update-auto") {
        description = "Cybex OS background update preparation";
        unitConfig.ConditionACPower = true;
        serviceConfig.TimeoutStartSec = "15min";
      };
      # Started by the signed-in desktop after a trial boot; desktop health decides.
      cybexos-update-confirm = lib.recursiveUpdate (worker "update-confirm") {
        description = "Cybex OS restart confirmation";
        serviceConfig.TimeoutStartSec = "5min";
      };
      cybexos-recover = (worker "recover") // {
        wantedBy = [ "multi-user.target" ];
        # Recovery runs once per boot. NixOS activation starts active targets
        # again; leaving this oneshot inactive would rerun it inside apply's
        # operation lock and make both activation and restoration fail.
        serviceConfig = (worker "recover").serviceConfig // { RemainAfterExit = true; };
        # systemd suppresses a target's implicit reverse ordering when an
        # explicit After=target is present. Keep normal service dependencies,
        # and wait for SDDM as well: graphical.target starts it beside this
        # target, while trial-boot health requires an active login manager.
        after = [ "multi-user.target" "display-manager.service" ];
      };
    };
    systemd.timers.cybexos-update-auto = {
      wantedBy = [ "timers.target" ];
      timerConfig = { OnBootSec = "15min"; OnUnitInactiveSec = "6h"; RandomizedDelaySec = "30min"; };
    };
    # Both units validate the updater's own state as root and take no input.
    # An active local administrator session may start them without a prompt.
    # Every privileged desktop request (updates, Software, Settings) runs
    # through `pkexec cybexos-request`. NixOS 26.11 makes the setuid pkexec
    # wrapper opt-in; without it those requests fail with ENOENT.
    security.polkit.enablePkexecWrapper = true;
    security.polkit.extraConfig = ''
      polkit.addRule(function (action, subject) {
        if (action.id == "org.freedesktop.systemd1.manage-units" && action.lookup("verb") == "start"
            && (action.lookup("unit") == "cybexos-update-auto.service"
                || action.lookup("unit") == "cybexos-update-confirm.service")
            && subject.local && subject.active && subject.isInGroup("wheel")) {
          return polkit.Result.YES;
        }
        // Reading update history and build logs changes nothing. Ask Cybex
        // runs each command on its own, so a prompt per read meant typing the
        // password again and again.
        // Manual preparation, confirmation and discard never install an
        // update. Applying, restoring and policy changes ask for approval.
        if ((action.id == "org.cybexos.update-records" || action.id == "org.cybexos.update-routine")
            && subject.local && subject.active && subject.isInGroup("wheel")) {
          return polkit.Result.YES;
        }
      });
    '';
    # cybexos-request does many jobs, so each has an action of its own, chosen
    # by the helper's first argument: the password box then says what happens
    # (desktop/quickshell/Common/PolkitHelpers.js) instead of the command line.
    # Who may do them is what pkexec's own action allows: an administrator, at
    # the computer or over SSH, after a password.
    environment.systemPackages = [ (pkgs.writeTextDir "share/polkit-1/actions/org.cybexos.request.policy" ''
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN" "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
      <policyconfig>
        ${lib.concatStrings (lib.mapAttrsToList (job: text: ''
          <action id="org.cybexos.request.${job}">
            <description>${text.en}</description>
            <description xml:lang="nl">${text.nl}</description>
            <message>Authentication is needed: ${text.en}</message>
            <message xml:lang="nl">Verificatie is nodig: ${text.nl}</message>
            <defaults><allow_any>auth_admin</allow_any><allow_inactive>auth_admin</allow_inactive><allow_active>auth_admin</allow_active></defaults>
            <annotate key="org.freedesktop.policykit.exec.path">${cfg.updaterPackage}/bin/cybexos-request</annotate>
            <annotate key="org.freedesktop.policykit.exec.argv1">${job}</annotate>
          </action>
        '') (import ./request-jobs.nix))}
      </policyconfig>
    '') (pkgs.writeTextDir "share/polkit-1/actions/org.cybexos.update-records.policy" ''
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN" "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
      <policyconfig>
        <action id="org.cybexos.update-records">
          <description>Read update history and build logs</description>
          <message>Authenticate to read the update history and build logs</message>
          <defaults><allow_any>no</allow_any><allow_inactive>no</allow_inactive><allow_active>auth_admin</allow_active></defaults>
          <annotate key="org.freedesktop.policykit.exec.path">${cfg.updaterPackage}/bin/cybexos-update-records</annotate>
        </action>
      </policyconfig>
    '') (pkgs.writeTextDir "share/polkit-1/actions/org.cybexos.update-routine.policy" ''
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN" "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
      <policyconfig>
        <action id="org.cybexos.update-routine">
          <description>Prepare, keep or discard a system update</description>
          <message>Authenticate to prepare, keep or discard a system update</message>
          <defaults><allow_any>no</allow_any><allow_inactive>no</allow_inactive><allow_active>auth_admin</allow_active></defaults>
          <annotate key="org.freedesktop.policykit.exec.path">${cfg.updaterPackage}/bin/cybexos-update-routine</annotate>
        </action>
      </policyconfig>
    '') ];
    # Exact versions of the components a person recognises. The update review
    # compares the running and the prepared system's copies of this file.
    environment.etc."cybexos/components.json".text = builtins.toJSON {
      schema = 1;
      components = lib.filterAttrs (_: version: version != null) {
        cybexos = cfg.release.version;
        nixos = config.system.nixos.version;
        kernel = config.boot.kernelPackages.kernel.version;
        graphics = if config.hardware.graphics.enable then config.hardware.graphics.package.version or null else null;
        nvidia = if lib.elem "nvidia" config.services.xserver.videoDrivers then config.hardware.nvidia.package.version else null;
        firmware = if config.hardware.enableRedistributableFirmware then pkgs.linux-firmware.version else null;
        hyprland = if config.programs.hyprland.enable then config.programs.hyprland.package.version else null;
      };
      # What the next login starts and a running session never tries: an update
      # that changes one of these gets a trial boot (config_tree.boot_path).
      stack = map (package: "${package}") (lib.optional config.hardware.graphics.enable config.hardware.graphics.package
        ++ lib.optional config.programs.hyprland.enable config.programs.hyprland.package
        ++ lib.optional config.services.displayManager.sddm.enable config.services.displayManager.sddm.package
        ++ lib.optionals config.services.pipewire.enable [ config.services.pipewire.package config.services.pipewire.wireplumber.package ]
        ++ lib.optionals config.xdg.portal.enable ([ pkgs.xdg-desktop-portal ] ++ config.xdg.portal.extraPortals)
        ++ [ pkgs.quickshell pkgs.qt6.qtbase pkgs.xdg-desktop-portal-hyprland pkgs.gnome-keyring ]);
    };
    # Ordinary nix-collect-garbage cannot delete the indirect roots retained by
    # deployments. The Cybex OS maintenance worker owns recovery-aware retention.
    nix.gc.automatic = lib.mkDefault false;
  }) ];
}
