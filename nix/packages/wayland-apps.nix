{ pkgs, pins ? {} }:
let
  vendor = import ./vendor-apps.nix { inherit pkgs pins; };
  nativeWayland = pkgs.callPackage ./native-wayland.nix {};
in {
  spotify = nativeWayland { package = pkgs.spotify; executable = "spotify"; };
  chatgpt = nativeWayland { package = pkgs.chatgpt; executable = "chatgpt"; };
  _1password-gui = nativeWayland { package = vendor._1password-gui; executable = "1password"; };
  # Its own wrapper selects Wayland (nix/modules/applications.nix).
  inherit (vendor) google-chrome;
}
