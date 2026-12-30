# The installation ISO's screen and its privileged state service.
#
# cybexos-installer: the Rust/Slint kiosk, drawn with the software renderer
#   straight to KMS/DRM and driven by libinput through a logind seat. No
#   compositor, browser, Qt or GPU stack.
# cybexos-installerd: the root service that owns the draft plan, Wi-Fi, time
#   zone detection and diagnostics, and drives the cybexos-install
#   worker over its private JSON protocol.
# share/cybexos-installer/software: the release's software catalogue and app
#   icons for the Software step. The service reads the catalogue and gives
#   the screen each icon's path.
# share/cybexos-installer/art: the ready-made pictures of the X
#   (installer/kiosk/art has what they are made from).
{ lib, stdenvNoCC, rustPlatform, source, python3, makeWrapper, callPackage, pkg-config,
  fontconfig, libinput, libxkbcommon, udev, seatd, networkmanager, coreutils, iproute2, iw,
  kbd, util-linux, systemd, pciutils, tzdata, makeFontsConf, dejavu_fonts }:
let
  version = lib.trim (builtins.readFile (source + "/VERSION"));
  # Not the release version: screen gets the release version over IPC from
  # cybexos-installerd, so keeping its crate version avoids a ~6.5-minute
  # Rust/Slint LTO rebuild on every release VERSION bump when installer/kiosk
  # is unchanged (matching plymouth, sddm-theme, symbols-font and desktop.images).
  screenVersion = (builtins.fromTOML (builtins.readFile (source + "/installer/kiosk/Cargo.toml"))).package.version;
  updater = callPackage ./updater.nix { inherit source; };
  kioskSource = builtins.path {
    name = "cybexos-installer-kiosk-source";
    path = source + "/installer/kiosk";
    # The pictures behind the screens are files beside the program.
    filter = path: type: !(type == "directory" && builtins.elem (baseNameOf path) [ "target" "art" ]);
  };
  screen = rustPlatform.buildRustPackage {
    pname = "cybexos-installer-screen";
    version = screenVersion;
    src = kioskSource;
    # Read during evaluation: Nix 2.35's `flake check --no-build` doesn't add
    # the filtered copy to an empty store, so it can't be read from there, and
    # passing `source + "/installer/kiosk/Cargo.lock"` as `cargoLock.lockFile`
    # embeds the unfiltered repo store path in cargo-vendor-dir's symlink
    # (forcing a full Rust rebuild on every unrelated commit or VERSION bump).
    cargoLock.lockFileContents = builtins.readFile (source + "/installer/kiosk/Cargo.lock");
    # Slint 1.18's KMS software renderer drops the cursor callback, repaints
    # triple buffers in full and blends in uncached display memory. Its
    # libinput backend also has no held-key repeat. Patch pinned dependencies
    # in this build's private vendor copy, never the shared package cache.
    postPatch = ''
      patch -d "$cargoDepsCopy" -p1 < ${kioskSource}/slint-kms.patch
      cp ${kioskSource}/kms-shadow.rs "$cargoDepsCopy/i-slint-backend-linuxkms-1.18.1/renderer/sw_shadow.rs"
      ${python3}/bin/python3 - "$cargoDepsCopy" <<'PY'
      import hashlib, json, pathlib, sys
      vendor = pathlib.Path(sys.argv[1])
      for name in ('i-slint-backend-linuxkms-1.18.1', 'i-slint-renderer-software-1.18.1'):
          directory = vendor / name
          checksum = directory / '.cargo-checksum.json'
          data = json.loads(checksum.read_text())
          if name == 'i-slint-backend-linuxkms-1.18.1':
              data['files']['renderer/sw_shadow.rs'] = ""
          for name in data['files']:
              data['files'][name] = hashlib.sha256((directory / name).read_bytes()).hexdigest()
          checksum.write_text(json.dumps(data))
      PY
    '';
    nativeBuildInputs = [ pkg-config ];
    buildInputs = [ fontconfig libinput libxkbcommon udev seatd ];
    cargoBuildFlags = [ "--bin" "cybexos-installer" ];
    # The time zone tests read real TZif data, the same tzdata as the medium.
    env.TZDIR = "${tzdata}/share/zoneinfo";
    meta.mainProgram = "cybexos-installer";
  };
  # Slint embeds Space Grotesk and JetBrains Mono. Its fallback resolver still
  # consults Fontconfig, which the minimal medium does not configure globally.
  fonts = makeFontsConf { fontDirectories = [ dejavu_fonts.minimal ]; };
  python = python3;
in stdenvNoCC.mkDerivation {
  pname = "cybexos-installer";
  inherit version;
  src = import ../package-source.nix {
    inherit lib source;
    paths = [ "installer/cybexos-installerd" "desktop/quickshell/scripts/network-tool.py"
              "desktop/software/catalogue.json" "desktop/software/icons"
              "desktop/software/marks/THIRD_PARTY_LICENSES.md" "installer/kiosk/assets/art" ];
  };
  nativeBuildInputs = [ makeWrapper ];
  dontBuild = true;
  installPhase = ''
    mkdir -p $out/bin $out/libexec $out/share/cybexos-installer/software
    cp installer/cybexos-installerd $out/libexec/cybexos-installerd
    cp desktop/quickshell/scripts/network-tool.py $out/libexec/network-tool.py
    cp -r desktop/software/catalogue.json desktop/software/icons $out/share/cybexos-installer/software/
    cp desktop/software/marks/THIRD_PARTY_LICENSES.md $out/share/cybexos-installer/software/
    cp -r installer/kiosk/assets/art $out/share/cybexos-installer/art
    patchShebangs $out/libexec
    makeWrapper ${screen}/bin/cybexos-installer $out/bin/cybexos-installer \
      --set-default FONTCONFIG_FILE ${fonts} \
      --set-default CYBEXOS_INSTALLER_ZOOM auto \
      --set-default CYBEXOS_INSTALLER_ART $out/share/cybexos-installer/art
    makeWrapper ${python}/bin/python3 $out/bin/cybexos-installerd \
      --add-flags "-B $out/libexec/cybexos-installerd" \
      --prefix PYTHONPATH : ${updater}/lib \
      --prefix PATH : ${lib.makeBinPath [ updater networkmanager coreutils iproute2 iw kbd util-linux systemd pciutils ]} \
      --set PYTHONDONTWRITEBYTECODE 1 \
      --set TZDIR ${tzdata}/share/zoneinfo \
      --set CYBEXOS_NETWORK_HELPER $out/libexec/network-tool.py \
      --set CYBEXOS_INSTALLER_SOFTWARE $out/share/cybexos-installer/software
  '';
  passthru = { inherit screen updater; };
  meta = {
    license = lib.licenses.mit;
    mainProgram = "cybexos-installer";
  };
}
