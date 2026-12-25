# Nixpkgs' Google Chrome and 1Password, at the version this machine has pinned
# when that is newer (lifecycle/cybexos/app_pins.py). Nixpkgs' own packages
# take the maker's package as their source, so everything they do to it stays,
# and so do Cybex OS's wrappers, policies and native messaging around them.
# Nothing compiles: both unpack a download, on the computer that uses it.
{ pkgs, pins ? {} }:
let
  inherit (pkgs) lib;
  pinned = name: package: attributes: let
    pin = pins.${name} or null;
    newer = pin != null && builtins.compareVersions pin.version package.version > 0;
  in package.overrideAttrs (old: {
    # software.json marks the copy a pin reaches (nix/modules/software.nix).
    passthru = (old.passthru or {}) // { cybexosPin = name; defaultVersion = package.version; };
  } // lib.optionalAttrs newer ({
    inherit (pin) version;
    src = pkgs.fetchurl { inherit (pin) url hash; };
  } // attributes));
in {
  # The .deb Nixpkgs' package takes.
  google-chrome = pinned "google-chrome" pkgs.google-chrome {};
  # Nixpkgs takes 1Password's .tar.gz, which its signed package list doesn't
  # name. The .deb it does name holds the same folder.
  _1password-gui = pinned "1password" pkgs._1password-gui {
    unpackPhase = ''
      runHook preUnpack
      ar x $src
      tar xf data.tar.*
      runHook postUnpack
    '';
    sourceRoot = "opt/1Password";
  };
}
