{ config, lib, pkgs, ... }:
let cfg = config.cybexos;
    assistant = pkgs.callPackage ../packages/assistant.nix {};
    titlebars = pkgs.callPackage ../packages/titlebars.nix { hyprland = config.programs.hyprland.package; };
    encryptionCheck = pkgs.callPackage ../packages/encryption-check.nix { source = ../..; };
    # The login screen's look (desktop/sddm, docs/branding.md).
    loginTheme = pkgs.callPackage ../packages/sddm-theme.nix { source = ../..; };
    # Hyprland runs in the desktop login's session scope. Kept out of swap,
    # the compositor stays quick when apps fill the memory: they start in
    # app.slice instead (assets/scripts/cybexos-launch), where they swap as
    # usual. MemoryMax stays unset, so no limit ever kills the session. pam_exec runs this as root once pam_systemd
    # has made the scope; only SDDM's desktop logins have it, not SSH or a
    # console, whose work should swap normally.
    sessionMemory = pkgs.writeShellScript "cybexos-session-memory" ''
      id=''${XDG_SESSION_ID:-}
      case $id in ""|*[!A-Za-z0-9]*) exit 0 ;; esac
      exec ${config.systemd.package}/bin/systemctl set-property --runtime "session-$id.scope" MemorySwapMax=0
    '';
    # The login screen must stay identical across releases that do not change
    # how logging in works, so the updater can skip their test boot: the
    # session runs the booted generation's own cybexos-session, whose script
    # (not its desktop-environment wrapper) the updater compares.
    session = pkgs.writeTextDir "share/wayland-sessions/cybexos.desktop" ''
      [Desktop Entry]
      Name=Cybex OS
      Comment=Hyprland with the Cybex OS desktop
      Exec=/run/current-system/sw/bin/cybexos-session
      Type=Application
      DesktopNames=Hyprland
    '';
    # Settings -> Appearance -> Pointer (docs/settings.md). The catalogue's
    # downloadable themes are recorded as bare store paths at this machine's
    # Nixpkgs, without their context: Settings substitutes one from the
    # binary cache when it is chosen, so none is built or installed with the
    # system. A package Nixpkgs no longer has is left out of the gallery.
    pointerCatalogue = builtins.fromJSON (builtins.readFile ../../desktop/quickshell/assets/pointers/catalogue.json);
    pointerDownloads = lib.listToAttrs (lib.concatMap (theme:
      let
        found = lib.attrByPath (lib.splitString "." theme.package) null pkgs;
        path = builtins.tryEval (if found == null then null else found.outPath);
      in lib.optional (!(theme.bundled or false) && path.success && path.value != null)
        { name = theme.package; value = builtins.unsafeDiscardStringContext path.value; })
      pointerCatalogue.themes);
    # The running system's packages for the desktop's user units, through the
    # profile link that activation moves (see quickshell.service).
    sessionPath = "/run/current-system/sw";
    pointerDefaultSize = builtins.tryEval (lib.toInt (toString (config.environment.sessionVariables.XCURSOR_SIZE or "24")));
    pointerDefault = {
      theme = toString (config.environment.sessionVariables.XCURSOR_THEME or "Adwaita");
      size = if pointerDefaultSize.success then pointerDefaultSize.value else 24;
    };
    plymouth = lib.getExe' config.boot.plymouth.package "plymouth";
    systemctl = "${config.systemd.package}/bin/systemctl";
    # The boot splash hands the screen straight to a desktop that SDDM signs
    # in by itself (plymouth-quit below).
    splashHandOff = config.boot.plymouth.enable && config.services.displayManager.sddm.enable
      && config.services.displayManager.autoLogin.enable;
    splashStop = pkgs.writeShellScript "cybexos-splash-stop" ''
      # Nothing to do when no splash runs (plymouth.enable=0, text boots).
      ${plymouth} --ping || exit 0
      # SDDM's start waits for this unit on a boot to the desktop.
      if ${systemctl} list-jobs --no-legend display-manager.service \
          | ${pkgs.gawk}/bin/awk '$2 == "display-manager.service" && $3 == "start" { found = 1 } END { exit !found }'; then
        ${plymouth} update --status=cybexos-desktop-ready || true
        ${pkgs.coreutils}/bin/sleep 0.15
        exec ${plymouth} deactivate
      fi
      exec ${plymouth} quit
    '';
    splashQuit = pkgs.writeShellScript "cybexos-splash-quit" ''
      # Nothing to do once the splash has gone.
      ${plymouth} --ping || exit 0
      # A login screen or desktop draws over the splash's last frame. Without
      # one, the console comes back instead of a picture that never changes;
      # a splash stopped for SDDM gives it back as text by itself
      # (nix/tests/splash-handoff.nix).
      if ${systemctl} is-active --quiet display-manager.service; then
        exec ${plymouth} quit --retain-splash
      fi
      exec ${plymouth} quit
    '';
    # systemd's own unit without network.target, which made every login wait
    # for NetworkManager to start (Omarchy drops it too). It matters only for
    # logins that need the network: home folders on a server, which
    # remote-fs.target still covers, and network accounts, whose services
    # order themselves before nss-user-lookup.target or the unit itself. On
    # shutdown, sessions may now end after the network instead of before it.
    # A drop-in can't remove an After=, and a suppressed unit loses the
    # settings NixOS and personal modules give it, so they come along as the
    # drop-in NixOS would have written: among them that a switch never
    # restarts the unit (systemd/user.nix), which would end every session.
    # Settings a drop-in can't carry are refused below.
    userSessionsUnit = config.systemd.units."systemd-user-sessions.service" or { };
    userSessions = pkgs.runCommand "cybexos-user-sessions" {
      overrides = userSessionsUnit.text or "";
      passAsFile = [ "overrides" ];
    } ''
      unit=$out/lib/systemd/system/systemd-user-sessions.service
      mkdir -p $unit.d
      sed -e '/^After=/s/ network\.target//' \
        ${config.systemd.package}/example/systemd/system/systemd-user-sessions.service > $unit
      grep -q '^After=.*remote-fs\.target' $unit
      if grep -q 'network\.target' $unit; then echo "$unit still waits for the network"; exit 1; fi
      cp "$overridesPath" $unit.d/overrides.conf
      grep -qx 'X-RestartIfChanged=false' $unit.d/overrides.conf
    '';
    # Upstream's power-profiles-daemon.service orders itself after
    # multi-user.target and display-manager.target. multi-user.target waits for
    # tailscaled -> network-online.target -> NetworkManager-wait-online, so
    # D-Bus-activating PPD from a graphical session stalled until the network
    # came up. A drop-in can't clear After=, so ship the packaged unit without
    # that line while keeping Nixpkgs' prebuilt daemon and D-Bus/polkit files.
    powerProfilesDaemon = pkgs.runCommandLocal "cybexos-power-profiles-daemon" { } ''
      mkdir -p $out/lib/systemd/system
      for entry in ${pkgs.power-profiles-daemon}/*; do
        name=$(basename "$entry")
        if [ "$name" != lib ]; then
          ln -s "$entry" "$out/$name"
        fi
      done
      for entry in ${pkgs.power-profiles-daemon}/lib/*; do
        name=$(basename "$entry")
        if [ "$name" != systemd ]; then
          ln -s "$entry" "$out/lib/$name"
        fi
      done
      upstream=${pkgs.power-profiles-daemon}/lib/systemd/system/power-profiles-daemon.service
      grep -qx 'After=multi-user.target display-manager.target' "$upstream"
      unit=$out/lib/systemd/system/power-profiles-daemon.service
      sed -e '/^After=multi-user\.target display-manager\.target$/d' "$upstream" > "$unit"
      if grep -qE 'multi-user\.target|display-manager\.target|network-online\.target' "$unit"; then
        echo "$unit still waits for multi-user, display-manager or network-online"
        exit 1
      fi
      grep -qx 'BusName=org.freedesktop.UPower.PowerProfiles' "$unit"
    '';
in {
  config = lib.mkIf cfg.enable {
    # Cybex OS starts Hyprland itself (cybexos-session), never through UWSM.
    # NixOS's module rebuilds any package whose override accepts withUWSM
    # (genFinalPackage in nixos/modules/programs/wayland/lib.nix), here as an
    # uncached NO_UWSM variant; xdg-desktop-portal-hyprland then follows it.
    # NO_UWSM only omits the hyprland-uwsm.desktop session file, so hand the
    # module Nixpkgs' prebuilt default build as a package it leaves as given.
    # withUWSM = false still keeps programs.uwsm off; SDDM lists that build's
    # own "Hyprland (uwsm-managed)" entry beside the default Cybex OS session.
    programs.hyprland = {
      enable = true;
      withUWSM = false;
      package = lib.mkDefault (pkgs.hyprland // {
        override = lib.setFunctionArgs pkgs.hyprland.override
          (builtins.removeAttrs (lib.functionArgs pkgs.hyprland.override) [ "withUWSM" ]);
      });
    };
    # A font path rebuilds Xwayland (programs.xwayland.defaultFontPath). Keep
    # NixOS's prebuilt package; applications use fontconfig, not X core fonts.
    programs.xwayland.defaultFontPath = lib.mkDefault "";
    services.displayManager.sddm = {
      enable = true;
      wayland.enable = true;
      # By its store path, so SDDM's configuration changes with the theme and
      # the updater test-boots a release that changes it (LOGIN_SCREEN in
      # lifecycle/cybexos/config_tree.py). A personal module may pick another.
      theme = lib.mkDefault "${loginTheme}/${loginTheme.themeDirectory}";
      # The Qt modules the theme needs beside the greeter's own.
      extraPackages = [ loginTheme ];
    };
    services.displayManager.sessionPackages = [ (session.overrideAttrs (_: { passthru.providedSessions = [ "cybexos" ]; })) ];
    services.displayManager.defaultSession = lib.mkDefault "cybexos";
    services.displayManager.autoLogin = lib.mkIf cfg.autoLogin { enable = true; user = cfg.primaryUser; };
    services.displayManager.sddm.autoLogin.relogin = false;
    # A declaration alone cannot prove encryption. Refuse autologin when runtime
    # block-device ancestry does not prove encryption of root and personal data.
    security.pam.services.sddm-autologin.rules.auth.cybexos-encryption = lib.mkIf cfg.autoLogin {
      order = 50; control = "requisite";
      modulePath = "${pkgs.pam}/lib/security/pam_exec.so";
      args = [ "quiet" "${encryptionCheck}/bin/cybexos-verify-encryption" ];
    };
    # Both SDDM logins, the password and the automatic one, include this
    # session stack; it runs after the login stack's pam_systemd.
    security.pam.services.sddm.rules.session.cybexos-session-memory = {
      order = 10200; control = "optional";
      modulePath = "${pkgs.pam}/lib/security/pam_exec.so";
      args = [ "quiet" "type=open_session" "${sessionMemory}" ];
    };
    # One automatic login per boot: a restarted SDDM daemon would otherwise
    # treat its first display as a fresh boot. The marker lives on tmpfs.
    security.pam.services.sddm-autologin.rules.auth.cybexos-once = lib.mkIf cfg.autoLogin {
      order = 10250; control = "requisite";
      modulePath = "${pkgs.pam}/lib/security/pam_exec.so";
      args = [ "quiet" "${pkgs.coreutils}/bin/mkdir" "/run/cybexos-autologin-used" ];
    };
    # pam_systemd_loadkey reads root's user keyring, which systemd-cryptsetup
    # filled at unlock; SDDM's own session keyring must be linked to it.
    systemd.services.display-manager.serviceConfig.KeyringMode = lib.mkIf cfg.autoLogin "shared";
    # Indexing every installed manual page at multi-user.target burns CPU and
    # disk I/O right through login and the shell's first frame; defer it until
    # after the desktop settles and keep it at idle priority.
    systemd.services.mandb = lib.mkIf config.documentation.man.cache.enable {
      wantedBy = lib.mkForce [ ];
      serviceConfig = {
        Nice = 19;
        IOSchedulingClass = "idle";
        CPUWeight = 10;
      };
    };
    systemd.timers.mandb = lib.mkIf config.documentation.man.cache.enable {
      description = "Index manual pages after boot";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "3min";
        AccuracySec = "1min";
      };
    };
    systemd.suppressedSystemUnits = [ "systemd-user-sessions.service" ];
    assertions = [{
      assertion = (userSessionsUnit.enable or true) && (userSessionsUnit.aliases or [ ]) == [ ]
        && (userSessionsUnit.wantedBy or [ ]) == [ ] && (userSessionsUnit.requiredBy or [ ]) == [ ]
        && (userSessionsUnit.upheldBy or [ ]) == [ ] && (config.systemd.services.systemd-user-sessions.restartIfChanged or false) == false
        && (config.systemd.services.systemd-user-sessions.reloadIfChanged or false) == false;
      message = "Cybex OS replaces systemd-user-sessions.service so that logins don't wait for the network, and keeps only what a drop-in can carry: it can't be disabled, given aliases or links of its own (set them on the other unit), or restarted or reloaded on a switch, which would end every session.";
    }];
    systemd.packages = [ userSessions ];
    # Upstream's unit came with its place in multi-user.target.
    systemd.targets.multi-user.wants = [ "systemd-user-sessions.service" ];
    # Start power-profiles-daemon early in graphical.target without waiting on
    # multi-user.target or network-online.target, so graphical logins never
    # stall behind NetworkManager-wait-online when querying or changing profiles.
    services.power-profiles-daemon.package = lib.mkIf config.services.power-profiles-daemon.enable
      (lib.mkDefault powerProfilesDaemon);
    systemd.services.power-profiles-daemon = lib.mkIf config.services.power-profiles-daemon.enable {
      wantedBy = [ "graphical.target" ];
    };
    # The splash stays on screen until the desktop draws over it, as GDM does
    # it. Just before SDDM starts, plymouth-quit fills the splash's bar and
    # stops it drawing (`plymouth deactivate`), which leaves its last frame
    # on screen; the session's first command lets it go once Hyprland owns
    # the screen (cybexos-session-start). NixOS quits it before SDDM, which
    # showed a black screen in between. multi-user.target waits until the
    # splash has gone (plymouth-quit-wait), so a timer lets it go if no
    # desktop does, as when SDDM refuses automatic login and asks for a
    # password, or fails to start. A boot without SDDM quits it as before.
    # Hyprland's first frame starts the early wallpaper, which shows the
    # wallpaper until the shell's own takes its place (desktop/hypr/
    # early_wallpaper.lua, docs/branding.md).
    systemd.services.plymouth-quit = lib.mkIf splashHandOff {
      serviceConfig.ExecStart = [ "" "-${splashStop}" ];
      # Once per boot: a switch must not hand the screen over again.
      restartIfChanged = false;
    };
    systemd.services.cybexos-splash-quit = lib.mkIf splashHandOff {
      description = "Let the boot splash go behind the desktop";
      after = [ "plymouth-quit.service" ];
      restartIfChanged = false;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = splashQuit;
        TimeoutStartSec = "15s";
      };
    };
    systemd.timers.cybexos-splash-quit = lib.mkIf splashHandOff {
      description = "Let the boot splash go if no desktop did";
      wantedBy = [ "plymouth-quit.service" ];
      after = [ "plymouth-quit.service" ];
      timerConfig = { OnActiveSec = "10s"; AccuracySec = "1s"; };
    };
    # The desktop's word that it has the screen: the session's first command
    # writes to this pipe, which starts cybexos-splash-quit. Writing can do
    # nothing else, and only the account that signs in by itself may write.
    systemd.sockets.cybexos-splash-quit = lib.mkIf splashHandOff {
      description = "The desktop's word that the boot splash may go";
      wantedBy = [ "sockets.target" ];
      socketConfig = {
        ListenFIFO = "/run/cybexos-splash-quit";
        SocketUser = config.services.displayManager.autoLogin.user;
        SocketMode = "0200";
        RemoveOnStop = true;
        # Nothing reads the word: when the quit stops or fails, what the
        # pipe holds is dropped, so a word starts the quit at most once.
        FlushPending = true;
      };
    };
    environment.etc."cybexos/runtime".source = "${cfg.desktopPackage}/share/cybexos/runtime";
    environment.etc."cybexos/titlebars.so".source = "${titlebars}/lib/omarchy-hyprland-titlebars/titlebars.so";
    # Cybex OS's own builds (nix/modules/prebuilt.nix), including Voxtype's
    # product-owned dictation patch. Its Nixpkgs metadata still names the
    # upstream recipe, so it must be declared explicitly rather than mistaken
    # for a Nixpkgs package awaiting its binary cache. The encryption check is
    # reached only through the autologin PAM rule, never a package list, so it
    # is declared here too: otherwise any Nixpkgs update that rebuilds it waits
    # for NixOS to build a package NixOS never builds. The login screen's
    # theme is reached only through SDDM's settings, so it is declared too.
    # What they need must still come prebuilt.
    cybexos.updates.ownBuilds = [ titlebars cfg.dictationPackage encryptionCheck loginTheme ];
    environment.etc."cybexos/fingerprint-enabled" = lib.mkIf cfg.authentication.fingerprint { text = "enabled\n"; };
    environment.etc."cybexos/proprietary-enabled" = lib.mkIf cfg.features.proprietary { text = "enabled\n"; };
    environment.etc."cybexos/developer-enabled" = lib.mkIf cfg.features.developer { text = "enabled\n"; };
    environment.sessionVariables = {
      XCURSOR_THEME = lib.mkDefault "Adwaita";
      XCURSOR_SIZE = lib.mkDefault "24";
      XCURSOR_PATH = lib.mkDefault "~/.icons:~/.local/share/icons:${pkgs.bibata-cursors}/share/icons:/run/current-system/sw/share/icons";
      # Additional Chromium/Electron applications Nixpkgs wraps (Google Chrome,
      # VS Code, Discord, Obsidian) prefer Wayland. The bundled Chromium/Electron apps
      # explicitly select it in their executable wrappers; Spotify's upstream
      # wrapper only unsets DISPLAY and can still select X11 without the flag.
      # Hyprland draws native applications' pointer
      # (cursor-shape-v1), so it follows Settings -> Appearance -> Pointer at
      # once, and they render at the display's own scale, not stretched from 1x.
      NIXOS_OZONE_WL = lib.mkDefault "1";
      # Qt applications follow the shell's appearance through qt5ct (Qt 5)
      # and qt6ct (Qt 6, which answers to this name too), both installed in
      # applications.nix: its colours, fonts and icons, written by the
      # shell's Qt theme target (desktop/quickshell/scripts/theme_qt.py).
      # Their Open and Save dialogs still go to xdg-desktop-portal, which
      # Folio answers (applications.nix). Nixpkgs' Qt finds the plugins in
      # the system profile through PATH, so no QT_PLUGIN_PATH is needed.
      # NixOS's `qt` module is not used: it sets the theme for shells only
      # (environment.variables), not for the session, and a personal
      # module's own session value would then conflict with it.
      QT_QPA_PLATFORMTHEME = lib.mkDefault "qt5ct";
      # Qt Quick draws text in its default (distance field) mode with colour
      # subpixel smoothing whenever the scene graph runs on desktop OpenGL,
      # ignoring fontconfig's rgba. On the HiDPI panels Cybex OS targets that
      # leaves blue and orange fringes that read as blur (the bar's date, for
      # one). Grey smoothing matches fontconfig's rgba "none" and the
      # shell's natively rendered labels.
      QSG_DISTANCEFIELD_ANTIALIASING = lib.mkDefault "gray";
      CYBEXOS_ASSISTANT = if cfg.features.assistant then "1" else "0";
      CYBEXOS_DEVELOPER_TOOLS = if cfg.features.developer then "1" else "0";
      CYBEXOS_PROPRIETARY_APPS = if cfg.features.proprietary then "1" else "0";
    };
    # The pointer gallery's bundled themes: Bibata's twelve variants and Adwaita.
    environment.systemPackages = [ pkgs.bibata-cursors pkgs.adwaita-icon-theme ];
    environment.etc."cybexos/pointers.json".text = builtins.toJSON {
      v = 1;
      # The pointer this installation starts with, personal modules included;
      # Settings returns to it on reset.
      default = pointerDefault;
      downloads = pointerDownloads;
    };
    system.build.cybexosPointerDownloads = lib.unique (lib.attrValues pointerDownloads);
    environment.pathsToLink = [ "/share/icons" ];
    # No icon cache for the system's own icon folders (gtk.iconCache, which
    # NixOS builds only with X11 on): Qt reads a folder's cache once per
    # process and never again, so the shell, which keeps running while apps
    # are installed, would miss every icon an installed app brings until the
    # next login. The desktop's fixed folders have caches instead
    # (nix/packages/desktop.nix), and the shell remembers its lookups
    # (Common/Icons.qml).
    # The desktop package's icon cache lists only its own icons. In the
    # system's hicolor folder, which every application adds icons to, it
    # would hide all the others when NixOS writes no cache of its own there:
    # better none than that one.
    environment.extraSetup = ''
      cache=$out/share/icons/hicolor/icon-theme.cache
      if [ -L "$cache" ] && [ "$(readlink -f "$cache")" = "$(readlink -f ${cfg.desktopPackage}/share/icons/hicolor/icon-theme.cache)" ]; then
        rm "$cache"
      fi
    '';
    # The installation's pointer, personal modules included. The person's own
    # choice reaches GTK through gsettings (Wayland) and XSETTINGS (X11,
    # cybexos-xsettings below), which both take precedence over these files.
    environment.etc."xdg/gtk-3.0/settings.ini".text = ''
      [Settings]
      gtk-cursor-theme-name=${pointerDefault.theme}
      gtk-cursor-theme-size=${toString pointerDefault.size}
    '';
    environment.etc."xdg/gtk-4.0/settings.ini".text = ''
      [Settings]
      gtk-cursor-theme-name=${pointerDefault.theme}
      gtk-cursor-theme-size=${toString pointerDefault.size}
    '';
    services.displayManager.sddm.settings.Theme = {
      CursorTheme = "Adwaita";
      CursorSize = 24;
    };
    programs.dconf.profiles.user.databases = [{
      settings."org/gnome/desktop/interface" = {
        cursor-theme = pointerDefault.theme;
        cursor-size = lib.gvariant.mkInt32 pointerDefault.size;
        # GTK's monospace text (Text Editor, code views) in the
        # terminals' face. A default: the person's own choice wins.
        monospace-font-name = "JetBrainsMono Nerd Font 11";
      };
    }];
    xdg.portal = {
      enable = true;
      extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
      # xdg-desktop-portal reads <desktop>-portals.conf with the desktop's
      # name in lower case (1.22: "hyprland-portals.conf" for Hyprland), so
      # the attribute is lower case too. "Hyprland" wrote a file it never read.
      config.hyprland.default = [ "hyprland" "gtk" ];
    };
    systemd.user.targets.hyprland-session = {
      description = "Cybex OS Hyprland session";
      bindsTo = [ "graphical-session.target" ];
      wants = [ "graphical-session-pre.target" ];
      after = [ "graphical-session-pre.target" ];
      before = [ "graphical-session.target" ];
    };
    systemd.user.services.quickshell = {
      description = "Cybex OS Quickshell desktop";
      partOf = [ "hyprland-session.target" ];
      wantedBy = [ "hyprland-session.target" ];
      # User units do not inherit a login shell's system-profile PATH. The
      # machine's selected packages are on it, so personal widgets can invoke
      # locally declared tools as well as the bundled desktop helpers. Through
      # the stable profile link, not config.system.path: that store path
      # names every installed app, so adding or removing one would change
      # this unit and make switch-to-configuration restart the desktop.
      # The link follows activation, so new apps are found right away.
      path = [ sessionPath ];
      serviceConfig = {
        ExecStart = "${cfg.desktopPackage}/bin/cybexos-runtime exec quickshell";
        ExecStopPost = "${cfg.desktopPackage}/bin/cybexos-runtime shell record-stop";
        Restart = "on-failure"; RestartSec = 2;
        # The bar, launcher and panels stay in RAM, as Hyprland does
        # (sessionMemory above); apps the shell starts get scopes of their
        # own in app.slice (AppEnvironment.scoped).
        MemorySwapMax = 0;
      };
      environment = {
        PYTHONDONTWRITEBYTECODE = "1";
        # The shell picks folders and files inside its own surfaces
        # (Settings/FolderDialog.qml) and draws its own colours, so it keeps
        # Qt's default platform theme rather than the portal's.
        QT_QPA_PLATFORMTHEME = "";
      };
    };
    # X11 applications under XWayland draw their own pointer. GTK (and
    # Chromium through it) reads the theme from XSETTINGS; Settings rewrites
    # the file and reloads this service, so running applications follow
    # (desktop/quickshell/scripts/pointer.py). Hyprland starts XWayland with
    # the session; without it (xwayland.enabled = false) this stays off.
    systemd.user.services.cybexos-xsettings = {
      description = "Cybex OS pointer settings for X11 applications";
      partOf = [ "hyprland-session.target" ]; wantedBy = [ "hyprland-session.target" ];
      unitConfig.ConditionEnvironment = "DISPLAY";
      serviceConfig = {
        ExecStart = "${cfg.desktopPackage}/bin/cybexos-runtime exec xsettings";
        ExecReload = "${pkgs.coreutils}/bin/kill -HUP $MAINPID";
        Restart = "on-failure"; RestartSec = 2;
      };
    };
    # Restore only at login. Updating the desktop, or restarting the bar,
    # must never open applications or rearrange the person's windows.
    systemd.user.services.cybexos-restore-desktop = {
      description = "Open the saved desktop chosen for sign-in";
      partOf = [ "hyprland-session.target" ];
      wantedBy = [ "hyprland-session.target" ];
      after = [ "quickshell.service" ];
      restartIfChanged = false;
      path = [ sessionPath ];
      unitConfig.ConditionPathExists = "%S/cybexos/sessions.json";
      serviceConfig = {
        Type = "exec";
        ExecStart = "${cfg.desktopPackage}/bin/cybexos-sessions startup-restore";
        RemainAfterExit = true;
        StandardOutput = "null";
        UMask = "0077";
      };
    };
    systemd.user.services.cybexos-session-lock = {
      partOf = [ "hyprland-session.target" ];
      serviceConfig = { ExecStart = "${cfg.desktopPackage}/bin/cybexos-runtime exec hyprlock"; };
    };
    systemd.user.services.hypridle = {
      partOf = [ "hyprland-session.target" ]; wantedBy = [ "hyprland-session.target" ];
      # Each saved timeout change restarts the service. Legitimate rapid edits
      # must not trip systemd's start limit and leave idle locking stopped.
      startLimitIntervalSec = 0;
      serviceConfig = {
        ExecStart = "${cfg.desktopPackage}/bin/cybexos-runtime exec hypridle";
        Restart = "on-failure"; RestartSec = 2;
      };
    };
    systemd.user.services.cybexos-backup = {
      description = "Encrypted personal backup and overdue reminder";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${cfg.desktopPackage}/bin/cybexos-backup scheduled";
        UMask = "0077";
      };
      path = with pkgs; [ restic openssh libsecret libnotify ];
    };
    systemd.user.services.external-monitor-toggle = {
      description = "Restore display policy after lid and dock changes";
      partOf = [ "hyprland-session.target" ]; wantedBy = [ "hyprland-session.target" ];
      serviceConfig = { ExecStart = "${cfg.desktopPackage}/bin/external-monitor-toggle"; Restart = "on-failure"; RestartSec = 3; };
      path = with pkgs; [ hyprland jq socat glib coreutils gnugrep ];
    };
    environment.etc."cybexos/models/ggml-base.bin".source = pkgs.fetchurl {
      name = "ggml-base.bin";
      url = "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-base.bin";
      hash = "sha256-YO1bw90U7qhWST0zQ0m0BXgt3K8AKNS130CINF+6Lv4=";
    };
    systemd.user.services.voxtype = {
      description = "Push-to-talk dictation";
      partOf = [ "hyprland-session.target" ]; wantedBy = [ "hyprland-session.target" ];
      after = [ "cybexos-personal-init.service" "pipewire.service" "pipewire-pulse.service" ];
      requires = [ "cybexos-personal-init.service" ];
      # The package's CPU path is built for AVX2 (nix/modules/default.nix):
      # skipped cleanly on an older processor instead of crashing in a loop.
      # systemd has no name for FMA, which every AVX2 processor has.
      unitConfig.ConditionCPUFeature = [ "sse4_2" "avx" "avx2" "f16c" "bmi2" ];
      path = with pkgs; [ wtype wl-clipboard libnotify ];
      # Loading on demand is a config.toml choice: live text needs the model
      # resident, and Settings turns it off with live text (docs/dictation.md).
      # Lower priority keeps model loading from competing with Quickshell at login.
      serviceConfig = {
        ExecStart = "${cfg.dictationPackage}/bin/voxtype daemon";
        Restart = "on-failure";
        RestartSec = 5;
        Nice = 10;
        IOSchedulingClass = "idle";
        CPUWeight = 20;
      };
    };
    # Owns the assistant's agent processes, so a Quickshell restart (including
    # one the assistant's own change causes) never ends a turn. The agents
    # inherit this PATH: the machine's selected packages, as for Quickshell.
    systemd.user.services.cybexos-assistant = lib.mkIf cfg.features.assistant {
      description = "Cybex OS Assistant agent service";
      partOf = [ "hyprland-session.target" ]; wantedBy = [ "hyprland-session.target" ];
      # The agents find the Cybex OS skill through the links in $HOME. Wants,
      # not Requires: without the links the assistant still answers.
      after = [ "cybexos-agent-skills.service" ];
      wants = [ "cybexos-agent-skills.service" ];
      path = [ sessionPath ];
      # An update the assistant applies for the person must not end the
      # answer that reports it. Activation never restarts this service: once
      # its own unit has changed, the service restarts itself after it has
      # been idle for a while (server.py: renewal), or at the next login.
      restartIfChanged = false;
      serviceConfig = {
        ExecStart = "${assistant}/bin/cybexos-assistant serve";
        UMask = "0077";
        Restart = "on-failure"; RestartSec = 2;
        # The idle self-restart into the new unit (cybexos_assistant.server.RENEW_EXIT).
        RestartForceExitStatus = 75; SuccessExitStatus = 75;
        TimeoutStopSec = 10;
      };
      environment.PYTHONDONTWRITEBYTECODE = "1";
    };
    systemd.user.timers.cybexos-backup = {
      wantedBy = [ "timers.target" ];
      timerConfig = { OnStartupSec = "15m"; OnUnitActiveSec = "1h"; RandomizedDelaySec = "5m"; };
    };
    # The skill links alone, when the user manager starts (the first login
    # of a boot, or boot itself with lingering): SSH and console sessions get
    # them before the first graphical login, without the desktop's seeded
    # configuration. A later login to a running manager does not run it
    # again; cybex doctor names `systemctl --user start` for that. System
    # users (the greeter's among them) get none.
    systemd.user.services.cybexos-agent-skills = {
      description = "Link the Cybex OS skill for coding agents";
      wantedBy = [ "default.target" ];
      unitConfig.ConditionUser = "!@system";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${cfg.updaterPackage}/bin/cybexos-personal-init --skills";
      };
    };
    systemd.user.services.cybexos-personal-init = {
      description = "Install vendor agent skills without replacing user skills";
      wantedBy = [ "hyprland-session.target" ];
      # Both make the skill links; one at a time. Runs alongside Quickshell
      # rather than blocking it, so seeding defaults or adding Flathub never
      # holds back the desktop.
      after = [ "cybexos-agent-skills.service" ];
      # Adds the account's Flathub remote once (lifecycle/bin/cybexos-personal-init).
      path = lib.optional config.services.flatpak.enable config.services.flatpak.package;
      serviceConfig = {
        Type = "oneshot";
        Nice = 10;
        IOSchedulingClass = "idle";
        ExecStart = "${cfg.updaterPackage}/bin/cybexos-personal-init";
        # The helper records removed defaults and never recreates them.
        ExecStartPost = "-${cfg.desktopPackage}/bin/cybexos-webapp seed";
      };
    };
  };
}
