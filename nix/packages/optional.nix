# Cybex OS's own packages that are not installed by default: Software offers
# them by these attribute names beside Nixpkgs' (cybexos.software.packages).
# Like unfree vendor apps, they unpack their maker's download on the computer
# (nix/modules/prebuilt.nix).
{ pkgs, pins ? {} }: {
  # Ardia's two channels, one choice in the browser picker.
  ardia = pkgs.callPackage ./ardia.nix { pin = pins.ardia or null; };
  ardia-nightly = pkgs.callPackage ./ardia.nix { channel = "nightly"; pin = pins.ardia-nightly or null; };
  # Brave Origin, an install in Software's browser picker.
  brave-origin = pkgs.callPackage ./brave { pin = pins.brave-origin or null; };
}
