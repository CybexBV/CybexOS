{ config, options, lib, pkgs, modulesPath, ... }:
let
  cfg = config.cybexos;
  waylandApps = import ../packages/wayland-apps.nix { inherit pkgs; pins = cfg.apps.pins; };
  selected = map (name: {
    attribute = name;
    package = lib.attrByPath (lib.splitString "." name)
      (throw "Software package ${name} is unavailable in the machine's locked Nixpkgs")
      (pkgs // waylandApps // cfg.software.optionalPackages);
  }) cfg.software.packages;
  # Who declared each systemPackages entry, from its definition's file:
  # Software's own selections (this module), Cybex OS's vendor modules (this
  # source tree), the NixOS modules they enable, and everything else, which
  # is the machine's personal configuration and the inputs it imports.
  vendor = toString ../.. + "/";
  nixos = toString modulesPath + "/";
  origin = file:
    if file == toString ./software.nix then "software"
    else if lib.hasPrefix vendor file then "cybexos"
    else if lib.hasPrefix nixos file then "nixos"
    else "personal";
  definitions = map (definition: {
    origin = origin (toString definition.file);
    paths = map toString definition.value;
  }) options.environment.systemPackages.definitionsWithLocations;
  # Ardia's channels install the same files: the one Software selected.
  ardia = lib.findFirst (name: lib.elem name cfg.software.packages) null [ "ardia-nightly" "ardia" ];
  origins = path: lib.unique (map (definition: definition.origin)
    (builtins.filter (definition: builtins.elem path definition.paths) definitions));
  # Packages only the personal configuration brings, from another source than
  # this Nixpkgs (a flake of their maker): NixOS never prebuilds these.
  foreign = package: lib.isDerivation package && origins (toString package) == [ "personal" ]
    && !(lib.hasPrefix (toString pkgs.path + "/") (package.meta.position or ""));
in {
  options.cybexos.software.packages = lib.mkOption {
    type = lib.types.listOf (lib.types.strMatching "[A-Za-z0-9_][A-Za-z0-9_+.-]*");
    default = [];
    description = "Native package attributes selected through the staged Software interface.";
  };
  # Software's catalogue and check read these from the machine's configuration.
  options.cybexos.software.optionalPackages = lib.mkOption {
    type = lib.types.attrsOf lib.types.package;
    default = import ../packages/optional.nix { inherit pkgs; pins = cfg.apps.pins; };
    defaultText = lib.literalExpression "import nix/packages/optional.nix { inherit pkgs; pins = config.cybexos.apps.pins; }";
    readOnly = true;
    internal = true;
    description = "Cybex OS's own packages that Software installs by name, like Nixpkgs attributes.";
  };
  config = lib.mkIf cfg.enable {
    assertions = map (entry: {
      assertion = builtins.elem (toString entry.package) (map toString config.environment.systemPackages);
      message = "Software selection ${entry.attribute} is excluded by another systemPackages definition. Preserve that declaration and resolve the conflict explicitly.";
    }) selected ++ [ {
      assertion = !(lib.elem "ardia" cfg.software.packages && lib.elem "ardia-nightly" cfg.software.packages);
      message = "Ardia and Ardia Nightly install the same files. Keep one of them in cybexos.software.packages.";
    } ];
    environment.systemPackages = map (entry: entry.package) selected;
    # For the updater, which then doesn't say it waits for NixOS (staging.py).
    system.build.cybexosPersonalBuilds = map (package: builtins.unsafeDiscardStringContext package.drvPath)
      (builtins.filter foreign config.environment.systemPackages);
    # Like Chromium, Ardia needs user namespaces for its sandbox. Its launcher
    # checks the exact profile name and executable before starting the browser.
    security.apparmor.policies.ardia = lib.mkIf (ardia != null) {
      profile = ''
        abi <abi/4.0>,
        include <tunables/global>
        profile ardia ${cfg.software.optionalPackages.${ardia}}/lib/ardia/ardia flags=(unconfined) {
          userns,
          include if exists <local/ardia>
        }
      '';
    };
    # Schema 1 grows only by fields: `origins` lists "software", "cybexos",
    # "nixos" and/or "personal"; `managedElsewhere` (any origin but Software)
    # stays for older readers. `pin` names the machine pin that decides a
    # Nixpkgs package's version (nix/packages/vendor-apps.nix).
    environment.etc."cybexos/software.json".text = builtins.toJSON {
      schema = 1;
      selected = cfg.software.packages;
      packages = lib.unique (map (package: let path = toString package; from = origins path; in {
        inherit path;
        name = package.pname or (lib.getName package);
        version = package.version or "";
        description = package.meta.description or "";
        attributes = map (entry: entry.attribute)
          (builtins.filter (entry: toString entry.package == path) selected);
        origins = from;
        managedElsewhere = builtins.any (value: value != "software") from;
      } // lib.optionalAttrs (package ? cybexosPin) { pin = package.cybexosPin; }) config.environment.systemPackages);
    };
  };
}
