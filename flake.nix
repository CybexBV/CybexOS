{
  description = "Cybex OS: a personal, independently updatable NixOS desktop";
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
  };
  outputs = inputs@{ self, nixpkgs, ... }:
    let
      systems = [ "x86_64-linux" ];
      each = nixpkgs.lib.genAttrs systems;
      # Evaluate one stock and one unfree Nixpkgs per system so packages,
      # checks and pure-eval tests share them instead of re-importing Nixpkgs.
      stockPkgsFor = each (system: import nixpkgs { inherit system; config = { }; overlays = [ ]; });
      unfreePkgsFor = each (system: import nixpkgs { inherit system; config.allowUnfree = true; overlays = [ ]; });
      sharedStockFor = system: {
        nixpkgs.pkgs = stockPkgsFor.${system};
        cybexos.updates.stockKernel = stockPkgsFor.${system}.linuxPackages_latest.kernel;
      };
      sharedUnfreeFor = system: {
        nixpkgs.pkgs = unfreePkgsFor.${system};
        cybexos.updates.stockKernel = stockPkgsFor.${system}.linuxPackages_latest.kernel;
      };
      # Carry the tested input sources in the live store. A fresh machine starts
      # from this lock, without resolving its moving NixOS branch during install.
      inputNodes = builtins.genericClosure {
        startSet = map (value: { key = value.outPath; inherit value; })
          (builtins.attrValues (builtins.removeAttrs inputs [ "self" ]));
        operator = node: map (value: { key = value.outPath; inherit value; })
          (builtins.attrValues (node.value.inputs or {}));
      };
      inputSources = map (node: node.key) inputNodes;
      inputNarHashes = map (node: node.value.narHash) inputNodes;
      # The default desktop the installation ISO carries as an offline payload.
      installerPayload = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ module ./nix/modules/installer-payload.nix (sharedStockFor "x86_64-linux") ];
      };
      module = {
        imports = [ ./nix/modules ];
        cybexos.release = {
          version = nixpkgs.lib.mkDefault (nixpkgs.lib.trim (builtins.readFile ./VERSION));
          revision = nixpkgs.lib.mkDefault (self.rev or "uncommitted");
          narHash = nixpkgs.lib.mkDefault (self.narHash or "unavailable");
        };
      };
      # The checks' machines carry the product's own files as their source,
      # without the tests, the documentation and the release tools
      # (release/product.json), and no commit: a commit that changes only
      # those keeps every result, instead of running all VM tests again for a
      # changed test. checks.system and the lifecycle test use the real module,
      # whose updater compares the release with this source.
      productFiles = nixpkgs.lib.importJSON ./release/product.json;
      # Only named as a build input, never read here: `nix flake check
      # --no-build` evaluates without writing to the store, so it isn't there.
      productSource = builtins.path {
        name = "source";
        path = self.outPath;
        filter = path: type: let
          relative = nixpkgs.lib.removePrefix (self.outPath + "/") path;
          within = nixpkgs.lib.any (entry: relative == entry || nixpkgs.lib.hasPrefix (entry + "/") relative);
          above = nixpkgs.lib.any (nixpkgs.lib.hasPrefix (relative + "/"));
        in !(within productFiles.not) || within productFiles.but || (type == "directory" && above productFiles.but);
      };
      checkModule = { lib, pkgs, ... }: {
        imports = [ ./nix/modules ];
        cybexos.release = {
          version = lib.mkDefault (lib.trim (builtins.readFile ./VERSION));
          revision = lib.mkDefault "uncommitted";
          narHash = lib.mkDefault "unavailable";
        };
        cybexos.updaterPackage = lib.mkDefault (pkgs.callPackage ./nix/packages/updater.nix {
          source = self;
          installedSource = productSource;
        });
        cybexos.updates.stockKernel = lib.mkDefault stockPkgsFor.${pkgs.stdenv.hostPlatform.system}.linuxPackages_latest.kernel;
      };
      # Non-boot QEMU VM tests never touch NVIDIA hardware; dropping the ~1.3 GB
      # NVIDIA GSP firmware from their initrd shrinks each initrd from ~1.46 GB
      # to ~100 MB. boot.nix, initrd-firmware.nix, parity.nix, lifecycle.nix,
      # product, xps-system, system and installer keep real hardware defaults.
      vmCheckModule = { lib, ... }: {
        imports = [ checkModule ];
        cybexos.hardware.earlyNouveau = lib.mkDefault false;
      };
    in {
      nixosModules = { default = module; cybexos = module; installer = ./nix/modules/installer.nix; };
      packages = each (system: let pkgs = unfreePkgsFor.${system}; in rec {
        desktop = pkgs.callPackage ./nix/packages/desktop.nix { source = self; };
        updater = pkgs.callPackage ./nix/packages/updater.nix { source = self; };
        installer-ui = pkgs.callPackage ./nix/packages/installer.nix { source = self; };
        plymouth = pkgs.callPackage ./nix/packages/plymouth.nix { source = self; };
        sddm-theme = pkgs.callPackage ./nix/packages/sddm-theme.nix { source = self; };
        symbols-font = pkgs.callPackage ./nix/packages/symbols-font.nix { source = self; };
        t3-code = pkgs.callPackage ./nix/packages/t3-code.nix {};
        ardia = pkgs.callPackage ./nix/packages/ardia.nix {};
        ardia-nightly = pkgs.callPackage ./nix/packages/ardia.nix { channel = "nightly"; };
        # Built by the vendor-updates workflow before it releases a Brave update.
        brave-origin = pkgs.callPackage ./nix/packages/brave {};
        # The agent CLIs from the vendors' own builds, kept current the same way.
        codex = pkgs.callPackage ./nix/packages/codex {};
        claude-code = pkgs.callPackage ./nix/packages/claude-code {};
        # The commands that start them, or an account's own newer copy.
        agent-tools = pkgs.linkFarm "cybexos-agent-tools" (nixpkgs.lib.getAttrs [ "codex" "claude-code" ]
          (pkgs.callPackage ./nix/packages/agent-tools {}));
        titlebars = pkgs.callPackage ./nix/packages/titlebars.nix {};
        omasnap = pkgs.callPackage ./nix/packages/omasnap.nix {};
        omawrite = pkgs.callPackage ./nix/packages/omawrite.nix {};
        folio = pkgs.callPackage ./nix/packages/folio.nix {};
        iso = self.nixosConfigurations.installer.config.system.build.isoImage;
        default = desktop;
      });
      nixosConfigurations.installer = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ module ./nix/modules/installer.nix (sharedStockFor "x86_64-linux") {
          cybexos.installer.payload = installerPayload;
          system.extraDependencies = inputSources;
          environment.etc."cybexos/installer-inputs.json".text = builtins.toJSON
            (map builtins.unsafeDiscardStringContext inputSources);
        } ];
      };
      checks = each (system: let
        pkgs = nixpkgs.legacyPackages.${system};
        stockPkgs = stockPkgsFor.${system};
        unfreePkgs = unfreePkgsFor.${system};
        sharedStock = sharedStockFor system;
        sharedUnfree = sharedUnfreeFor system;
        # The default test machine, evaluated once for both checks that use it.
        machine = nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [ module ./nix/tests/machine.nix sharedStock ];
        };
        # Evaluate the open NVIDIA configuration once for both nvidia-evaluation
        # (proving allowUnfreePredicate works without proprietary = true) and
        # nvidia-kernels (building the open kernel modules and userspace).
        nvidiaSystem = open: nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [ checkModule ./nix/tests/machine.nix {
            cybexos.hardware = { nvidia = true; nvidiaOpen = open; };
          } ];
        };
        nvidiaOpen = nvidiaSystem true;
        nvidiaClosed = nvidiaSystem false;
        # Evaluate the stock XPS configuration once for both xps-system and
        # xps-power-ordering.
        xpsSystem = nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [ checkModule ./nix/tests/machine.nix sharedStock {
            cybexos.hardware.xps = { enable = true; sku = "0DB9"; camera = false; };
          } ];
        };
      in {
        parity = import ./nix/tests/parity.nix {
          inherit nixpkgs pkgs stockPkgs unfreePkgs module system inputSources inputNarHashes;
          installer = self.nixosConfigurations.installer.config;
        };
        kernel-policy = import ./nix/tests/kernel-policy.nix {
          inherit nixpkgs pkgs stockPkgs unfreePkgs module system;
          installer = self.nixosConfigurations.installer.config;
          approvedProfiles = map (profile: profile.id) (builtins.filter (profile: profile.approved)
            (builtins.fromJSON (builtins.readFile ./lifecycle/cybexos/hardware-profiles.json)).profiles);
        };
        hardware-profiles = import ./nix/tests/hardware-profiles.nix { inherit nixpkgs stockPkgs system; };
        # An all-AMD laptop's initrd: no NVIDIA firmware, about 100 MB.
        initrd-firmware = import ./nix/tests/initrd-firmware.nix { inherit nixpkgs pkgs stockPkgs system; module = checkModule; };
        xps-power-ordering = import ./nix/tests/xps-power-ordering.nix {
          inherit nixpkgs pkgs;
          xpsConfig = xpsSystem.config;
        };
        # Codex and Claude Code run, report their pins and offer what Ask Cybex uses.
        agent-clis = import ./nix/tests/agent-clis.nix {
          inherit pkgs;
          inherit (self.packages.${system}) codex claude-code agent-tools;
        };
        # The account's own copies in a real login: nix-ld, the user timer, rollback and root.
        agent-tools = import ./nix/tests/agent-tools.nix {
          module = vmCheckModule;
          pkgs = unfreePkgs;
        };
        system = machine.config.system.build.toplevel;
        # Qualify the complete default application selection too. The small
        # VM/installer choices must not hide unsupported proprietary packages.
        product = (nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [ checkModule ./nix/tests/machine.nix sharedUnfree ({ lib, ... }: {
            cybexos.features = {
              proprietary = lib.mkForce true;
              steam = lib.mkForce true;
              docker = lib.mkForce true;
            };
          }) ];
        }).config.system.build.toplevel;
        nvidia-evaluation = pkgs.writeText "cybexos-nvidia-application-independence"
          (builtins.unsafeDiscardStringContext nvidiaOpen.config.system.build.toplevel.drvPath);
        # Compile both supported NVIDIA module families against the selected
        # kernel, with matching userspace. Evaluation alone misses build failures.
        nvidia-kernels = pkgs.linkFarmFromDrvs "cybexos-nvidia-kernels"
          (nixpkgs.lib.concatMap (system': system'.config.boot.extraModulePackages
            ++ [ system'.config.hardware.nvidia.package ]) [ nvidiaOpen nvidiaClosed ]);
        # Build the supported stock configuration. The optional legacy camera
        # recipe remains available separately; processed capture is unsupported.
        # This remains a source/build check, never physical qualification.
        xps-system = xpsSystem.config.system.build.toplevel;
        vm = import ./nix/tests/lifecycle.nix {
          inherit pkgs stockPkgs nixpkgs module inputSources;
          candidate = self.checks.${system}.system;
        };
        boot = import ./nix/tests/boot.nix { inherit pkgs; module = checkModule; };
        firmware = import ./nix/tests/firmware.nix { inherit pkgs; module = vmCheckModule; };
        hyprland-pointer = import ./nix/tests/hyprland-pointer.nix { inherit pkgs; module = vmCheckModule; };
        # The boot splash's hand-over when SDDM asks for a password, and logins not waiting for the network.
        splash-handoff = import ./nix/tests/splash-handoff.nix { inherit pkgs; module = vmCheckModule; };
        # Shell first frame and power-profiles-daemon must never wait for network-online.target.
        shell-startup = import ./nix/tests/shell-startup.nix { inherit pkgs; module = vmCheckModule; };
        # Print, Shift+Print and Alt+Print through Omasnap in a real Hyprland session.
        screenshots = import ./nix/tests/screenshots.nix { inherit pkgs; module = vmCheckModule; };
        # The screen dimming, going black and melting between dark and light, and coming back each time.
        screen-cover = import ./nix/tests/screen-cover.nix { inherit pkgs; module = vmCheckModule; };
        # Windows that turn back, fly out of an icon and into the dock, and rise when they are dragged.
        window-motion = import ./nix/tests/window-motion.nix { inherit pkgs; module = vmCheckModule; };
        # Focus, carried tiles and gaps between tiles, tiles that push each other or come along, and group tabs.
        # Two halves, side by side: one that misses on a busy host runs again without the other.
        tiling-motion = import ./nix/tests/tiling-motion.nix { inherit pkgs; module = vmCheckModule; half = 1; };
        tiling-motion-2 = import ./nix/tests/tiling-motion.nix { inherit pkgs; module = vmCheckModule; half = 2; };
        # Omasnap's, Omawrite's and Folio's own headless suites, which machines skip when they build them.
        omasnap = (pkgs.callPackage ./nix/packages/omasnap.nix {}).tests.smoke;
        omawrite = (pkgs.callPackage ./nix/packages/omawrite.nix {}).tests.suite;
        folio = (pkgs.callPackage ./nix/packages/folio.nix {}).tests.suite;
        # Voxtype's test suite, with Cybex OS's dictation patch, which machines
        # skip when they build it too.
        voxtype = machine.config.cybexos.dictationPackage.overrideAttrs { doCheck = true; };
        # Installing apps leaves the shell and the assistant running; their own changes still reach them.
        session-restarts = import ./nix/tests/session-restarts.nix { inherit pkgs; module = vmCheckModule; };
        desktop-sessions = import ./nix/tests/desktop-sessions.nix { inherit pkgs; module = vmCheckModule; };
        # Settings -> Security -> Sudo without password: Polkit, the helper and real sudo.
        passwordless-sudo = import ./nix/tests/passwordless-sudo.nix { inherit pkgs; module = vmCheckModule; };
        # Update history, build logs and the update steps that install nothing
        # without a password in the administrator's session.
        update-records = import ./nix/tests/update-records.nix { inherit pkgs; module = vmCheckModule; };
        dictation = import ./nix/tests/dictation.nix { inherit pkgs; module = vmCheckModule; };
        installer-power = import ./nix/tests/installer-power.nix { inherit pkgs; };
        # USB disks with one serial number, swapped while the installer prepares one.
        installer-disk = import ./nix/tests/installer-disk.nix { inherit pkgs; };
        lid-guard = import ./nix/tests/lid-guard.nix { inherit pkgs; };
        # Settings -> Appearance -> Pointer: a download, Hyprland and the next login.
        pointer = import ./nix/tests/pointer.nix { inherit pkgs; module = vmCheckModule; };
        # The disk unlock screen, the lock screen and fastfetch in kitty.
        plymouth-unlock = import ./nix/tests/plymouth-unlock.nix { inherit pkgs; inherit (self.packages.${system}) plymouth; };
        lock-terminal = import ./nix/tests/lock-terminal.nix { inherit pkgs; module = vmCheckModule; };
        # The login screen's theme in SDDM's own greeter, in every state it shows.
        login-screen = import ./nix/tests/login-screen.nix { inherit pkgs; theme = self.packages.${system}.sddm-theme; };
        # Every Settings page and preference, and Omarchy plugin packages, in the installed desktop.
        # Two halves of the pages, side by side: whole, it took eight minutes, twice as long as any other test.
        settings-audit = import ./nix/tests/settings-audit.nix { inherit pkgs; module = vmCheckModule; source = self; part = 1; };
        settings-audit-2 = import ./nix/tests/settings-audit.nix { inherit pkgs; module = vmCheckModule; source = self; part = 2; };
        # Spotify on a 2x display: the product wrapper selects native Wayland
        # without session hints; compare sharpness and pointer with explicit X11.
        wayland-scale = import ./nix/tests/wayland-scale.nix {
          module = vmCheckModule;
          pkgs = unfreePkgs;
        };
        # 1Password with Google Chrome (the proprietary application choice) and
        # Brave Origin (from Software); the vendor-updates workflow runs it for Brave.
        browser-1password = import ./nix/tests/browser-1password.nix {
          module = vmCheckModule;
          pkgs = unfreePkgs;
        };
        # Ardia (from Software) as the default browser, with the same 1Password.
        browser-ardia = import ./nix/tests/browser-ardia.nix {
          module = vmCheckModule;
          pkgs = unfreePkgs;
        };
      });
      devShells = each (system: let
        pkgs = nixpkgs.legacyPackages.${system};
        qmlImportPath = "${pkgs.qt6.qtdeclarative}/lib/qt-6/qml:${pkgs.qt6.qtmultimedia}/lib/qt-6/qml:${pkgs.qt6.qtwebsockets}/lib/qt-6/qml:${pkgs.qt6.qt5compat}/lib/qt-6/qml:${pkgs.quickshell}/lib/qt-6/qml";
        qtPluginPath = "${pkgs.qt6.qtsvg}/lib/qt-6/plugins:${pkgs.qt6.qtimageformats}/lib/qt-6/plugins";
      in {
        default = pkgs.mkShell {
          packages = with pkgs; [ openssl gnupg zstd nixfmt git nodejs quickshell matugen grim wtype wl-clipboard imagemagick ffmpeg qt6.qtdeclarative restic systemd
            qt6.qttools qt6.qtshadertools cmake ninja pkg-config qt6.qtbase sway qemu OVMF dbus util-linux lua5_5 luajit fish jq procps hyprland xorriso mtools squashfsTools xdg-terminal-exec desktop-file-utils hostapd dnsmasq iw
            ruff shellcheck actionlint deadnix
            # visudo parses the passwordless-sudo rule; ping checks the network
            # panel's pinger against the real tool (tests skip without them).
            # Only these two: Nix's sudo isn't setuid, so it must not shadow the host's.
            (pkgs.runCommand "cybexos-test-tools" { } ''
              mkdir -p $out/bin
              ln -s ${pkgs.sudo}/bin/visudo ${pkgs.iputils}/bin/ping $out/bin/
            '')
            # tests/nixos/test_boot.py checks grubenv and the boot menu with GRUB's own tools.
            grub2_efi
            (python3.withPackages (p: [ p.pexpect p.pillow p.pygobject3 p.dbus-python p.websockets p.pyside6 ])) ];
          CYBEXOS_OVMF = "${pkgs.OVMF.fd}/FV";
          CYBEXOS_QA_HOSTAPD = "${pkgs.hostapd}/bin/hostapd";
          CYBEXOS_QA_DNSMASQ = "${pkgs.dnsmasq}/bin/dnsmasq";
          CYBEXOS_QA_IW = "${pkgs.iw}/bin/iw";
          CYBEXOS_LIBCRYPT = "${pkgs.libxcrypt}/lib/libcrypt.so.2";
          # The installer's keyboards, on the screen and at disk unlock (test_installer_keyboards.py).
          CYBEXOS_TEST_KBD = "${pkgs.kbd}";
          CYBEXOS_TEST_XKB = "${pkgs.xkeyboard_config}";
          CYBEXOS_TEST_XKBCOMMON = "${pkgs.libxkbcommon}/lib/libxkbcommon.so.0";
          GI_TYPELIB_PATH = pkgs.lib.makeSearchPath "lib/girepository-1.0" [ pkgs.networkmanager pkgs.glib ];
          CYBEXOS_DBUS_SESSION_CONFIG = "${pkgs.dbus}/share/dbus-1/session.conf";
          CYBEXOS_SWAY_BINARY = "${pkgs.sway-unwrapped}/bin/sway";
          CYBEXOS_QML_IMPORT_PATH = qmlImportPath;
          CYBEXOS_QT_PLUGIN_PATH = qtPluginPath;
          # GNOME Online Accounts' provider marks for tests/settings-pages.py,
          # in the hicolor theme as an installed system has it (its index too).
          CYBEXOS_GOA_ICONS = "${pkgs.symlinkJoin { name = "cybexos-goa-icons";
            paths = [ "${pkgs.hicolor-icon-theme}/share/icons" "${pkgs.gnome-online-accounts}/share/icons" ]; }}";
          QT_QPA_PLATFORM = "offscreen";
          QT_QUICK_BACKEND = "software";
        };
        lint = pkgs.mkShellNoCC {
          packages = with pkgs; [ ruff shellcheck actionlint deadnix git python3 ];
        };
        qml-lint = pkgs.mkShell {
          packages = with pkgs; [
            qt6.qtdeclarative qt6.qttools qt6.qtshadertools qt6.qtbase quickshell
            cmake ninja pkg-config python3 git
          ];
          CYBEXOS_QML_IMPORT_PATH = qmlImportPath;
          CYBEXOS_QT_PLUGIN_PATH = qtPluginPath;
          QT_QPA_PLATFORM = "offscreen";
        };
      });
      templates.default = { path = ./templates/machine; description = "Machine-owned Cybex OS configuration"; };
    };
}
