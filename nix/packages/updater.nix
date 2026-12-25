# `installedSource` is what the system carries as the release's source: all of
# it, but for the flake's checks (checkModule in flake.nix).
{ lib, stdenv, source, installedSource ? source, python3, makeBinaryWrapper, nix, openssl, gnupg, git, systemd, util-linux,
  coreutils, glibc, bubblewrap, cryptsetup, parted, dosfstools, e2fsprogs, btrfs-progs, gptfdisk, shadow,
  nixos-install-tools, curl, dbus, procps, bash, callPackage, quickshell, hyprland, qt6, libxcrypt, iproute2,
  gnutar, zstd, wireplumber }:
let desktopPackage = callPackage ./desktop.nix { inherit source; }; in
stdenv.mkDerivation {
  pname = "cybexos-updater";
  version = lib.trim (builtins.readFile (source + /VERSION));
  src = installedSource;
  nativeBuildInputs = [ makeBinaryWrapper python3 ];
  dontBuild = true;
  installPhase = ''
    mkdir -p $out/lib/cybexos $out/bin $out/share/cybexos $out/share/fish/vendor_completions.d
    cp -r lifecycle/cybexos $out/lib/
    cp lifecycle/completions/cybex.fish $out/share/fish/vendor_completions.d/
    cp -r templates/machine $out/share/cybexos/
    cp -r agent-skills/cybexos $out/share/cybexos/skill
    # The release that installed this skill. cybex doctor compares a person's
    # own copy in ~/.claude/skills, ~/.codex/skills or ~/.agents/skills with it.
    printf '%s\n' ${lib.escapeShellArg (lib.trim (builtins.readFile (source + /VERSION)))} > $out/share/cybexos/skill/VERSION
    cp -r assets/brand $out/share/cybexos/
    ln -s ${installedSource} $out/share/cybexos/source
    cp lifecycle/bin/* installer/cybexos-install $out/bin/
    cp -r tests/lib $out/share/cybexos/
    cp -r tests/desktop-smoke $out/share/cybexos/
    cp desktop/runtime-compatibility.json $out/share/cybexos/desktop-compatibility.json
    cat > $out/share/cybexos/desktop-runtime.json <<'RUNTIME'
    ${builtins.toJSON { quickshell = quickshell.version; qt = qt6.qtbase.version; hyprland = hyprland.version; }}
    RUNTIME
    patchShebangs $out
    ${python3}/bin/python3 -m compileall -q --invalidation-mode unchecked-hash "$out/lib/cybexos"
    for script in $out/bin/*; do
      wrapProgram "$script" --prefix PYTHONPATH : $out/lib \
        --set PYTHONDONTWRITEBYTECODE 1 \
        --set CYBEXOS_UPDATER_SHARE $out/share/cybexos \
        --set CYBEXOS_LIBCRYPT ${libxcrypt}/lib/libcrypt.so.2 \
        --prefix QML_IMPORT_PATH : ${desktopPackage.images}/lib/qt-6/qml \
        --prefix PATH : ${lib.makeBinPath [ python3 nix openssl gnupg git systemd util-linux coreutils glibc.bin bubblewrap cryptsetup parted dosfstools e2fsprogs btrfs-progs gptfdisk shadow nixos-install-tools curl dbus procps bash quickshell hyprland desktopPackage iproute2 gnutar zstd wireplumber ]} \
        --prefix PATH : "$out/bin"
    done
  '';
  doInstallCheck = stdenv.buildPlatform.canExecute stdenv.hostPlatform;
  installCheckPhase = ''
    # Dispatch must resolve sibling helpers without a system-profile PATH.
    # On a builder the helper should refuse the absent live marker cleanly.
    if env -i HOME="$TMPDIR" "$out/bin/cybex" install >dispatch.log 2>&1; then
      echo 'Installer unexpectedly accepted a non-live environment' >&2
      exit 1
    fi
    if ! grep -q 'Fresh installation is available only from the Cybex OS installation ISO' dispatch.log; then
      cat dispatch.log >&2
      exit 1
    fi
    env -i HOME="$TMPDIR" "$out/bin/cybex" --help | grep -q 'Apps & Desktop'
    test -r "$out/share/fish/vendor_completions.d/cybex.fish"
  '';
  meta.license = lib.licenses.mit;
}
