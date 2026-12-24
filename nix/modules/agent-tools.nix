# Claude Code and Codex. Every release ships a pinned copy of each, so they
# work offline and on a new account. Each account then keeps its own newer,
# verified copy (lifecycle/cybexos/tools.py), without a rebuild, a password, a
# boot entry or a restart (John's decision, 2026-12-24; docs/updates.md).
{ config, lib, pkgs, ... }:
let
  cfg = config.cybexos;
  # The makers' own binaries find their loader and libraries through nix-ld.
  accountCopies = config.programs.nix-ld.enable;
  tools = pkgs.callPackage ../packages/agent-tools { inherit accountCopies; };
  # Found by their mark: Claude Code is unfree, and a machine without it must
  # not evaluate it.
  installed = builtins.filter (package: package ? agentTool) config.environment.systemPackages;
in {
  options.cybexos.apps.agentTools = lib.mkOption {
    type = lib.types.attrsOf lib.types.package;
    default = tools;
    defaultText = lib.literalExpression "pkgs.callPackage nix/packages/agent-tools { }";
    readOnly = true;
    internal = true;
    description = "The `claude` and `codex` commands: the account's newer copy, or this release's.";
  };
  config = lib.mkIf cfg.enable {
    # The versions this system ships, for the updater, Software and the system
    # check. Names no tool when accounts keep no copies of their own.
    environment.etc."cybexos/tools.json".text = builtins.toJSON {
      schema = 1;
      tools = lib.optionalAttrs accountCopies
        (lib.listToAttrs (map (tool: lib.nameValuePair tool.agentTool tool.version) installed));
    };
    # Soon after sign-in, then about every two hours, for each person's
    # account: never the login screen's or root's. The command itself reads
    # the account's choice and skips metered connections.
    systemd.user.services.cybexos-tools-update = lib.mkIf accountCopies {
      description = "Update this account's Claude Code and Codex";
      unitConfig = {
        ConditionUser = "!@system";
        ConditionPathExists = "!/etc/cybexos/installer";
      };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${cfg.updaterPackage}/bin/cybex update tools --background --json";
        TimeoutStartSec = "3h";
        Nice = 10;
        IOSchedulingClass = "idle";
        UMask = "0077";
        NoNewPrivileges = true;
      };
    };
    systemd.user.timers.cybexos-tools-update = lib.mkIf accountCopies {
      description = "Update this account's Claude Code and Codex";
      wantedBy = [ "timers.target" ];
      unitConfig.ConditionUser = "!@system";
      timerConfig = { OnStartupSec = "3min"; OnUnitInactiveSec = "2h"; RandomizedDelaySec = "15min"; };
    };
  };
}
