# Adapted from https://github.com/ardia-browser/ardia/blob/v0.2.52/nix/package.nix (GPL-3.0-only).
# Both bases use the same verified tarballs (arch/vendor/ardia.json and
# ardia-nightly.json) and the same changes to them: a private window action,
# saved passwords in the GNOME keyring, the polkit question before Ardia shows
# them, and updates left to Cybex OS. Stable and Nightly install the same files
# and share one profile, so a machine has one of them.
{
  channel ? "stable",
  pin ? null,
  lib,
  stdenvNoCC,
  stdenv,
  fetchurl,
  writeShellScript,
  autoPatchelfHook,
  wrapGAppsHook3,
  desktop-file-utils,
  alsa-lib,
  at-spi2-core,
  cairo,
  coreutils,
  cups,
  dbus,
  expat,
  fontconfig,
  glib,
  gnugrep,
  gsettings-desktop-schemas,
  gtk3,
  gtk4,
  libdrm,
  libgbm,
  libglvnd,
  libpulseaudio,
  libsecret,
  libva,
  libx11,
  libxcb,
  libxcomposite,
  libxdamage,
  libxext,
  libxfixes,
  libxkbcommon,
  libxrandr,
  nspr,
  nss,
  pango,
  pipewire,
  qt6,
  systemdLibs,
  vulkan-loader,
  xdg-utils,
}:
let
  managedUpdate = writeShellScript "ardia-update" ''
    [ "$#" -eq 1 ] && [ "$1" = kind ] || exit 1
    echo managed
  '';
  pname = if channel == "nightly" then "ardia-nightly" else "ardia";
  default = lib.importJSON (../../arch/vendor + "/${pname}.json");
  # 0.2.53-nightly.9 comes before 0.2.53, which Nix only knows of "pre".
  order = lib.replaceStrings [ "-nightly." ] [ "pre" ];
  release =
    if pin != null && builtins.compareVersions (order pin.version) (order default.version) > 0
    then pin else default;
in
stdenvNoCC.mkDerivation (finalAttrs: {
  inherit pname;
  inherit (release) version;

  # A machine's own pin has an SRI hash, the shared recipe pacman's hex one.
  src = fetchurl (
    { inherit (release) url; }
    // (if release ? hash then { inherit (release) hash; } else { inherit (release) sha256; })
  );

  nativeBuildInputs = [
    autoPatchelfHook
    wrapGAppsHook3
    qt6.wrapQtAppsHook
    desktop-file-utils
  ];

  buildInputs = [
    alsa-lib
    at-spi2-core
    cairo
    cups
    dbus
    expat
    glib
    gsettings-desktop-schemas
    gtk3
    libgbm
    libx11
    libxcb
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxkbcommon
    libxrandr
    nspr
    nss
    pango
    qt6.qtbase
    qt6.qtwayland
    stdenv.cc.cc.lib
    systemdLibs
  ];

  runtimeDependencies = map lib.getLib [
    fontconfig
    gtk3
    gtk4
    libdrm
    libglvnd
    libpulseaudio
    libsecret
    libva
    pipewire
  ];

  appendRunpaths = [ "${lib.getLib vulkan-loader}/lib" ];

  dontStrip = true;
  dontAutoPatchelf = true;
  dontWrapGApps = true;
  dontWrapQtApps = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/bin" "$out/share" "$out/lib/ardia-cli/current"
    cp -r share/{applications,icons,polkit-1} "$out/share/"
    cp -r lib/ardia "$out/lib/"
    cd "$out/lib/ardia"
    tar -xzf cli/ardia-cli-${finalAttrs.version}-linux-x64.tar.gz \
      --strip-components=1 -C "$out/lib/ardia-cli/current"
    ln -s "$out/lib/ardia-cli/current/bin/ardia" "$out/bin/ardia-cli"
    rm -r cli chrome-sandbox libqt5_shim.so ardia-update-verify
    ln -sf ${managedUpdate} ardia-update
    # Ardia's own steps for Nix and pacman would have people add its flake or
    # repository; any other name says to update where it was installed.
    echo cybexos > package-manager
    # Chromium does not know Hyprland as a desktop with a keyring and would
    # keep saved passwords in a form it only obfuscates, as Chrome does
    # (nix/modules/applications.nix). `ardia tabs` and the like never get here.
    substituteInPlace ardia-launch --replace-fail \
      $'if userns_ready || setuid_ready; then\n  exec "$browser" "$@"' \
      $'if userns_ready || setuid_ready; then\n  exec "$browser" --password-store=gnome-libsecret "$@"'
    # The action for Ardia's own updater, which Cybex OS replaces.
    sed -i '/<action id="dev.ardia.linux.update">/,/<\/action>/d' \
      "$out/share/polkit-1/actions/dev.ardia.linux.policy"
    ln -sfn ${lib.getLib vulkan-loader}/lib/libvulkan.so.1 libvulkan.so.1
    cat >> "$out/share/applications/ardia.desktop" <<'EOF'
    Actions=new-private-window;

    [Desktop Action new-private-window]
    Name=New Private Window
    Exec=ardia --incognito
    EOF
    substituteInPlace "$out"/share/applications/*.desktop \
      --replace-fail "Exec=ardia " "Exec=$out/bin/ardia "
    runHook postInstall
  '';

  postFixup = ''
    (
      unset runtimeDependencies appendRunpaths
      autoPatchelf "$out/lib/ardia-cli"
    )
    autoPatchelf "$out/lib/ardia"
    makeQtWrapper "$out/lib/ardia/ardia-launch" "$out/bin/ardia" \
      "''${gappsWrapperArgs[@]}" \
      --set-default ARDIA_CLI_HOME "$out/lib/ardia-cli" \
      --prefix PATH : "${
        lib.makeBinPath [
          coreutils
          gnugrep
          xdg-utils
        ]
      }"
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/lib/ardia/ardia" --version
    "$out/bin/ardia" --json --version
    "$out/bin/ardia-cli" --version
    desktop-file-validate "$out"/share/applications/*.desktop
    test "$(cat "$out/lib/ardia/VERSION")" = "${finalAttrs.version}"
    test "$(env -i "$out/lib/ardia/ardia-update" kind)" = managed
    test "$(cat "$out/lib/ardia/package-manager")" = cybexos
    grep -q -- '--password-store=gnome-libsecret "$@"' "$out/lib/ardia/ardia-launch"
    test "$(grep -o 'action id="[^"]*"' "$out/share/polkit-1/actions/dev.ardia.linux.policy")" = \
      'action id="dev.ardia.linux.reauthenticate"'
    if "$out/lib/ardia/ardia-update" install "$TMPDIR"; then exit 1; fi
    test -s "$out/lib/ardia/Resources/Extensions/ublock/manifest.json"
    test -s "$out/share/icons/hicolor/256x256/apps/ardia.png"
    runHook postInstallCheck
  '';

  passthru = {
    cybexosLocalBuilds = [ finalAttrs.src managedUpdate ];
    defaultVersion = default.version;
  };

  meta = {
    description = "Chromium browser with a native sidebar, spaces and command line tools"
      + lib.optionalString (channel == "nightly") " (Nightly)";
    homepage = "https://ardia.dev";
    license = lib.licenses.gpl3Only;
    mainProgram = "ardia";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
