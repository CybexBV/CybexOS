{ lib, stdenv, source, cmake, ninja, pkg-config, qt6, makeBinaryWrapper, bash, python3, coreutils, glibc,
  quickshell, hyprland, hyprlock, hypridle, systemd, dbus, glib, openssl, git,
  gobject-introspection, wrapGAppsNoGuiHook, networkmanager, libsecret,
  gnome-online-accounts, evolution-data-server, libical, fwupd, glib-networking,
  gsettings-desktop-schemas, adwaita-icon-theme, gtk3,
  callPackage, runCommand, wayfreeze, tesseract, zbar, qrencode, hyprpicker, hyprsunset, imagemagick, matugen,
  libnotify, wtype, pulseaudio, pipewire, wireplumber, wl-clipboard, cliphist, grim, slurp,
  wf-recorder, ffmpeg, libva-utils, jq, procps, findutils, gnugrep, gnused, gawk,
  xdg-utils, xdg-terminal-exec, curl, nodejs, iw, iproute2, brightnessctl, playerctl, bluez, upower,
  power-profiles-daemon, gnome-keyring, restic, openssh, age, gnutar, zstd, util-linux, kitty, libxkbcommon, xkeyboard-config,
  pciutils, xsettingsd, xrdb, xsetroot, swaybg, file,
  fetchFromGitHub }:
let
  lazyvimStarter = fetchFromGitHub {
    owner = "LazyVim"; repo = "starter";
    rev = "803bc181d7c0d6d5eeba9274d9be49b287294d99";
    hash = "sha256-QrpnlDD4r1X4C8PqBhQ+S3ar5C+qDrU1Jm/lPqyMIFM=";
  };
  # `screenshot` runs it (nix/packages/omasnap.nix).
  omasnap = callPackage ./omasnap.nix {};
  # QML helpers inherit this interpreter from the managed desktop. A plain
  # python3 earlier in PATH would shadow the system's withPackages environment.
  # websockets, like QtWebSockets and Qt5Compat on the QML path below, is for
  # plugins: no core shell file imports them, but widgets moved out to plugins
  # (the T3 Code and Hermes ones, Model Usage) and Omarchy plugins do.
  python = python3.withPackages (p: [ p.pygobject3 p.pillow p.dbus-python p.websockets ]);
  # QML and shell helpers run these commands directly. Bind them into the
  # desktop environment so optional developer tools or ambient host PATH cannot
  # conceal a missing product dependency (notably Node, which plugins may use).
  runtimeTools = [ bash python coreutils glibc.bin quickshell hyprland hyprlock hypridle systemd dbus glib openssl git
    omasnap wayfreeze tesseract zbar qrencode hyprpicker hyprsunset imagemagick matugen libnotify wtype
    pulseaudio pipewire wireplumber wl-clipboard cliphist grim slurp wf-recorder ffmpeg libva-utils jq
    procps findutils gnugrep gnused gawk xdg-utils xdg-terminal-exec curl nodejs iw iproute2 brightnessctl playerctl
    networkmanager bluez upower power-profiles-daemon gnome-keyring restic openssh age gnutar zstd util-linux kitty libsecret fwupd
    libxkbcommon  # xkbcli: the shortcut recorder's keycode -> keysym map
    pciutils  # lspci: device names in cybex doctor
    xsettingsd xrdb xsetroot  # the pointer for X11 applications (scripts/pointer.py)
    file  # an image's type when clipboard-history-store puts a copy back
    swaybg ];  # the wallpaper before the shell has loaded (desktop/hypr/early_wallpaper.lua)
  # Only the icons of the desktop's GNOME packages go on the helpers'
  # XDG_DATA_DIRS. Their applications folders have no MIME index, so GIO
  # would let those copies hide the system's indexed ones: through Hyprland
  # this list reaches the whole session and xdg-desktop-portal, and Google's
  # sign-in in Online Accounts then found no app for its return link.
  # They share one folder with an icon cache. Qt looks a name up in every
  # icon folder on that list, and without a cache it checks each of a theme's
  # few hundred subfolders for each name it can't find: about 1,000 file
  # checks per folder for each missing icon, which kept the shell from drawing
  # for seconds after login.
  # Folders are copied and files linked; some packages' hicolor folder is
  # itself a link.
  iconCache = "${gtk3.out}/bin/gtk-update-icon-cache --force --ignore-theme-index --quiet";
  iconData = runCommand "cybexos-desktop-icons" { } ''
    mkdir -p $out/share/icons
    for package in ${adwaita-icon-theme} ${gnome-online-accounts} ${evolution-data-server}; do
      cp -rsL --remove-destination $package/share/icons/. $out/share/icons/
      chmod -R u+w $out/share/icons
    done
    for theme in $out/share/icons/*; do
      [ -d "$theme" ] || continue
      rm -f "$theme/icon-theme.cache"
      ${iconCache} "$theme"
    done
  '';
  images = stdenv.mkDerivation {
    pname = "cybexos-notification-images";
    version = "1";
    src = lib.cleanSource (source + /desktop/notification-images);
    nativeBuildInputs = [ cmake ninja pkg-config qt6.wrapQtAppsHook ];
    buildInputs = [ qt6.qtbase qt6.qtdeclarative ];
    cmakeFlags = [ "-DNOTIFICATION_IMAGES_QML_DIR=lib/qt-6/qml/CybexOS/Images" ];
    doCheck = true;
    preCheck = "export QT_QPA_PLATFORM=offscreen";
  };
in stdenv.mkDerivation {
  pname = "cybexos-desktop";
  version = lib.trim (builtins.readFile (source + /VERSION));
  src = import ../package-source.nix {
    inherit lib source;
    paths = [
      "desktop/quickshell" "desktop/hypr" "desktop/defaults"
      # Software's app catalogue and icons; not its maintainer sources.
      "desktop/software/catalogue.json" "desktop/software/icons" "desktop/software/marks/THIRD_PARTY_LICENSES.md"
      "desktop/icons/hicolor" "desktop/bin" "desktop/bin-src" "assets/brand"
      "assets/EDM115-newline2.omp.json" "assets/scripts"
      "nix/tests/desktop-runtime.py"
    ] ++ map (name: "desktop/${name}")
      (builtins.filter (lib.hasSuffix ".desktop") (builtins.attrNames (builtins.readDir (source + /desktop))));
  };
  nativeBuildInputs = [ pkg-config makeBinaryWrapper gobject-introspection wrapGAppsNoGuiHook ];
  buildInputs = [ python glib systemd networkmanager libsecret gnome-online-accounts
    evolution-data-server libical fwupd glib-networking gsettings-desktop-schemas adwaita-icon-theme ];
  dontWrapGApps = true;
  dontBuild = true;
  installPhase = ''
    mkdir -p $out/share/cybexos/runtime $out/bin $out/libexec
    cp -r desktop/quickshell $out/share/cybexos/runtime/
    for shader in $out/share/cybexos/runtime/quickshell/Shaders/*.frag; do
      ${lib.getExe' qt6.qtshadertools "qsb"} --qt6 --silent -o "$shader.qsb" "$shader"
    done
    cp -r desktop/hypr $out/share/cybexos/runtime/
    cp -r desktop/defaults $out/share/cybexos/
    # fastfetch's logos, from the brand kit (scripts/export-brand.py).
    mkdir -p $out/share/cybexos/fastfetch
    cp assets/brand/ascii/* $out/share/cybexos/fastfetch/
    # /share/cybexos is linked into the system profile: Software reads
    # /run/current-system/sw/share/cybexos/software, following the generation.
    mkdir -p $out/share/cybexos/software
    cp desktop/software/catalogue.json $out/share/cybexos/software/
    cp -r desktop/software/icons $out/share/cybexos/software/
    cp desktop/software/marks/THIRD_PARTY_LICENSES.md $out/share/cybexos/software/
    cp -r assets/brand $out/share/cybexos/
    mkdir -p $out/share/icons $out/share/applications
    cp -r desktop/icons/hicolor $out/share/icons/
    cp desktop/*.desktop $out/share/applications/
    substituteInPlace $out/share/cybexos/defaults/fastfetch.jsonc \
      --replace-fail @CYBEXOS_FASTFETCH@ $out/share/cybexos/fastfetch/cybexos-large.fastfetch.txt
    cp -r ${lazyvimStarter} $out/share/cybexos/defaults/nvim
    cp assets/EDM115-newline2.omp.json $out/share/cybexos/defaults/prompt.json
    cp assets/scripts/* $out/bin/
    cp desktop/bin/* $out/bin/
    # Install the authoritative Python `cybexos-apps` and `cybexos-webapp` under
    # share/cybexos (not libexec, so they are not double-wrapped with a second
    # XDG_DATA_DIRS prefix) and put native C fast-paths and helpers in $out/bin.
    mv $out/bin/cybexos-apps $out/share/cybexos/cybexos-apps.py
    $CC -O2 -Wall -Wextra -Werror \
      -DCYBEXOS_APPS_PY="\"$out/share/cybexos/cybexos-apps.py\"" \
      desktop/bin-src/cybexos-apps-fast.c -o $out/bin/cybexos-apps
    mv $out/bin/cybexos-webapp $out/share/cybexos/cybexos-webapp.py
    $CC -O2 -Wall -Wextra -Werror \
      -DCYBEXOS_WEBAPP_PY="\"$out/share/cybexos/cybexos-webapp.py\"" \
      desktop/bin-src/cybexos-webapp-fast.c -o $out/bin/cybexos-webapp
    rm -f $out/bin/cybexos-launch
    $CC -O2 -Wall -Wextra -Werror \
      desktop/bin-src/cybexos-launch.c $(pkg-config --cflags --libs libsystemd) \
      -o $out/bin/cybexos-launch
    $CC -O2 -Wall -Wextra -Werror \
      desktop/bin-src/cybexos-secure-dir.c -o $out/bin/cybexos-secure-dir
    $CC -O2 -Wall -Wextra -Werror \
      desktop/bin-src/cybexos-processes.c -o $out/bin/cybexos-processes
    $CC -O2 -Wall -Wextra -Werror \
      desktop/bin-src/cybexos-file-preview.c -o $out/bin/cybexos-file-preview
    cp nix/tests/desktop-runtime.py $out/libexec/cybexos-desktop-runtime-check
    chmod +x $out/bin/*
    chmod +x $out/share/cybexos/cybexos-apps.py
    chmod +x $out/share/cybexos/cybexos-webapp.py
    chmod +x $out/libexec/cybexos-desktop-runtime-check
    chmod +x $out/share/cybexos/runtime/quickshell/scripts/system-settings.py
    export PATH=${lib.makeBinPath [ python ]}:$PATH
    patchShebangs $out
    # Skip site.py's Nix site-packages scan and .pyc writes on the stdlib-first
    # cybexos-apps fallback; it lazily invokes site.main() before importing gi.
    # (system-settings.py is invoked via `python3 -SB` in QML so its installed
    # file keeps an unchanged shebang for source/image parity.)
    sed -i '1s|^\(#![^[:space:]]*python3\)$|\1 -SB|' "$out/share/cybexos/cybexos-apps.py"
    # Precompile Python helper modules in the Nix store with unchecked-hash
    # PEP 552 headers so hot snapshots skip reparsing and re-hashing immutable
    # source on every invocation while scripts/check-image-parity verifies each
    # .pyc's source hash against its sibling .py file.
    ${python}/bin/python3 -m compileall -q --invalidation-mode unchecked-hash "$out/share/cybexos/runtime/quickshell/scripts"
    # Quickshell loads -p configs via virtual qs:@/ URLs, which Qt refuses to
    # load or save in its QML disk cache. Loading the real root through a tiny
    # file:// entry stub lets Qt load precompiled sibling .qmlc/.jsc bytecode
    # directly from the read-only Nix store on every boot, including the first
    # boot after an install or update. Development checkouts keep the raw
    # shell.qml and hot-reload untouched.
    qsRoot=$out/share/cybexos/runtime/quickshell
    grep -q '^ShellRoot {$' "$qsRoot/shell.qml"
    sed '0,/^ShellRoot {$/s//Scope {/' "$qsRoot/shell.qml" > "$qsRoot/ShellMain.qml"
    cat > "$qsRoot/shell.qml" <<'EOF'
import Quickshell

ShellRoot {
    settings.watchFiles: false
    LazyLoader {
        active: true
        source: "file://" + Quickshell.shellDir + "/ShellMain.qml"
    }
}
EOF
    # Nix canonicalizes every store file's mtime to 1; match that timestamp
    # before generating bytecode so Qt accepts every sibling .qmlc/.jsc.
    find "$qsRoot" -type f \( -name '*.qml' -o -name '*.js' \) \
      ! -path "$qsRoot/shell.qml" ! -path "$qsRoot/safe-mode/*" \
      ! -path "$qsRoot/scripts/*" ! -path "$qsRoot/compat/*" \
      -exec touch -d @1 {} +
    jobs=''${NIX_BUILD_CORES:-4}
    [ "$jobs" -gt 0 ] 2>/dev/null || jobs=$(nproc)
    [ "$jobs" -le 16 ] || jobs=16
    find "$qsRoot" -type f \( -name '*.qml' -o -name '*.js' \) \
      ! -path "$qsRoot/shell.qml" ! -path "$qsRoot/safe-mode/*" \
      ! -path "$qsRoot/scripts/*" ! -path "$qsRoot/compat/*" -print0 \
      | xargs -0 -P "$jobs" -I{} sh -eu -c '
          exec "$2" --only-bytecode -o "$1c" "$1"
        ' _ {} "${qt6.qtdeclarative}/libexec/qmlcachegen"
    # qmlcachegen also writes compiler statistics, which nothing loads.
    find "$qsRoot" -type f -name '*.aotstats' -delete
  '';
  # The desktop's own icons get a cache too, for the same reason as the icons
  # above: after fixup, whose GTK hook drops icon caches from packages.
  postFixup = ''
    ${iconCache} $out/share/icons/hicolor
  '';
  preFixup = ''
    # Share the GI, GSettings and GIO environment with every helper and the
    # Quickshell process it launches, including source-development runtimes.
    # Nixpkgs' Quickshell brings no WebP decoder: the welcome guide's pictures
    # and WebP wallpapers need Qt's image formats beside its own plugins.
    for script in $out/bin/* $out/libexec/*; do
      wrapProgram "$script" "''${gappsWrapperArgs[@]}" \
        --prefix PATH : ${lib.makeBinPath runtimeTools} \
        --prefix PATH : "$out/bin" \
        --prefix PATH : /run/wrappers/bin \
        --set-default XKB_CONFIG_ROOT ${xkeyboard-config}/etc/X11/xkb \
        --prefix XDG_DATA_DIRS : ${iconData}/share \
        --prefix QT_PLUGIN_PATH : ${qt6.qtimageformats}/lib/qt-6/plugins \
        --prefix QML_IMPORT_PATH : ${lib.makeSearchPath "lib/qt-6/qml" [ images qt6.qtwebsockets qt6.qtmultimedia qt6.qt5compat ]}
    done
  '';
  doInstallCheck = stdenv.buildPlatform.canExecute stdenv.hostPlatform;
  installCheckPhase = ''
    runHook preInstallCheck
    for module in bindings keybinding_helpers keybinding_json keybinding_preferences; do
      test -r "$out/share/cybexos/runtime/hypr/$module.lua"
    done
    for module in Keybindings.qml KeybindingsModel.js KeybindEditor.js OpticalRim.qml WallpaperMorph.qml VoiceOrb.qml AssistantOrb.qml; do
      test -r "$out/share/cybexos/runtime/quickshell/Common/$module"
    done
    for shader in specular_rim wallpaper_morph media_aura weather_sky dock_caustic voice_orb biometric_halo island_drop; do
      test -r "$out/share/cybexos/runtime/quickshell/Shaders/$shader.frag.qsb"
    done
    for state in ready listening thinking; do
      test -s "$out/share/cybexos/runtime/quickshell/assets/ask-$state.png"
    done
    # Precompiled QML/JS bytecode sits beside each file for instant file:// loading.
    for cached in ShellMain.qmlc Bar/Bar.qmlc Common/Settings.qmlc Common/SettingsHelpers.jsc; do
      test -r "$out/share/cybexos/runtime/quickshell/$cached"
      [ "$(head -c 8 "$out/share/cybexos/runtime/quickshell/$cached")" = "qv4cdata" ]
    done
    test -r $out/share/cybexos/software/catalogue.json
    test -r $out/share/cybexos/software/icons/firefox.png
    # Each cache indexes the icons its folder holds.
    grep -aq cybexos $out/share/icons/hicolor/icon-theme.cache
    grep -aq goa-account-google-symbolic ${iconData}/share/icons/hicolor/icon-theme.cache
    grep -aq folder-documents-symbolic ${iconData}/share/icons/Adwaita/icon-theme.cache
    for module in system_settings_keybindings system_settings_keymap; do
      test -r "$out/share/cybexos/runtime/quickshell/scripts/$module.py"
    done
    # cybexos-runtime scales the lock screen with it (exec hyprlock).
    test -r $out/share/cybexos/runtime/quickshell/scripts/hyprlock-scale.py
    PATH=${lib.makeBinPath [ libxkbcommon ]} xkbcli compile-keymap --layout us > /dev/null
    # Settings → Keyboard lists layouts from the same data (no /usr/share on NixOS).
    test -r ${xkeyboard-config}/etc/X11/xkb/rules/evdev.xml
    # Nothing on the session launcher's data path outside $out/share may carry
    # applications: an unindexed desktop file there shadows /run/current-system/sw
    # for the whole session and xdg-desktop-portal.
    dirs=$(tr '\0' '\n' < $out/bin/cybexos-session | grep -aoE "/nix/store/[^':\"[:space:]]+" | sort -u)
    test -n "$dirs"
    for dir in $dirs; do
      [ "$dir" = "$out/share" ] && continue
      if [ -e "$dir/applications" ]; then echo "$dir has applications"; exit 1; fi
    done
    for helper in cybexos-apps cybexos-webapp cybexos-launch cybexos-secure-dir cybexos-processes cybexos-file-preview; do
      test -x "$out/bin/$helper"
    done
    env -i HOME="$TMPDIR" $out/libexec/cybexos-desktop-runtime-check
    runHook postInstallCheck
  '';
  passthru = {
    inherit images omasnap python runtimeTools;
    # Built separately; expected local builds like this package (nix/modules/prebuilt.nix).
    # The machine's own Omasnap follows its app pin, so once a newer one is
    # pinned this one is no longer the system's and nothing else names it.
    cybexosLocalBuilds = [ images omasnap ];
  };
  meta.license = lib.licenses.mit;
}
