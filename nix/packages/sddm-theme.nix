# The login screen: an SDDM theme for its Qt 6 greeter (desktop/sddm), with
# the brand's wordmark (docs/branding.md).
{ lib, stdenvNoCC, kdePackages, source }:
stdenvNoCC.mkDerivation {
  pname = "cybexos-sddm-theme";
  # Not the release version: SDDM's configuration names this package, and
  # a release that leaves the login screen alone must leave that file
  # identical, so the updater installs it without a test boot
  # (LOGIN_SCREEN in lifecycle/cybexos/config_tree.py).
  version = "1";
  src = import ../package-source.nix {
    inherit lib source;
    paths = [ "desktop/sddm" "assets/brand/logo/svg/cybexos-logo-on-dark.svg" ];
  };
  # What the greeter needs beside its own Qt modules, which the module adds
  # to it (services.displayManager.sddm.extraPackages): the wordmark is an
  # SVG. QtQuick and QtQuick.Shapes come with the greeter's qtdeclarative.
  propagatedBuildInputs = [ kdePackages.qtsvg ];
  dontWrapQtApps = true;
  dontBuild = true;
  installPhase = ''
    runHook preInstall
    theme=$out/share/sddm/themes/cybexos
    install -Dm444 -t "$theme" desktop/sddm/Main.qml desktop/sddm/metadata.desktop desktop/sddm/theme.conf
    install -Dm444 assets/brand/logo/svg/cybexos-logo-on-dark.svg "$theme/logo.svg"
    runHook postInstall
  '';
  passthru.themeDirectory = "share/sddm/themes/cybexos";
  meta = { description = "Cybex OS login screen (SDDM theme)"; license = lib.licenses.mit; platforms = lib.platforms.linux; };
}
