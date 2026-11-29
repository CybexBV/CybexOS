{
  description = "Cybex OS: a personal, independently updatable NixOS desktop";
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };
  outputs = inputs@{ self, nixpkgs, ... }:
    let
      systems = [ "x86_64-linux" ];
      each = nixpkgs.lib.genAttrs systems;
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
        modules = [ module ./nix/modules/installer-payload.nix ];
      };
      module = {
        imports = [ ./nix/modules ];
        cybexos.release = {
          version = nixpkgs.lib.mkDefault (nixpkgs.lib.trim (builtins.readFile ./VERSION));
          revision = nixpkgs.lib.mkDefault (self.rev or "uncommitted");
          narHash = nixpkgs.lib.mkDefault (self.narHash or "unavailable");
        };
      };
    in {
      nixosModules = { default = module; cybexos = module; installer = ./nix/modules/installer.nix; };
      packages = each (system: let pkgs = import nixpkgs { inherit system; config.allowUnfree = true; }; in rec {
        desktop = pkgs.callPackage ./nix/packages/desktop.nix { source = self; };
        updater = pkgs.callPackage ./nix/packages/updater.nix { source = self; };
        installer-ui = pkgs.callPackage ./nix/packages/installer.nix { source = self; };
        plymouth = pkgs.callPackage ./nix/packages/plymouth.nix { source = self; };
        symbols-font = pkgs.callPackage ./nix/packages/symbols-font.nix { source = self; };
        t3-code = pkgs.callPackage ./nix/packages/t3-code.nix {};
        # Built by the vendor-updates workflow before it releases a Brave update.
        brave-origin = pkgs.callPackage ./nix/packages/brave {};
        # The agent CLIs from the vendors' own builds, kept current the same way.
        codex = pkgs.callPackage ./nix/packages/codex {};
        claude-code = pkgs.callPackage ./nix/packages/claude-code {};
        titlebars = pkgs.callPackage ./nix/packages/titlebars.nix {};
        omasnap = pkgs.callPackage ./nix/packages/omasnap.nix {};
        omawrite = pkgs.callPackage ./nix/packages/omawrite.nix {};
        folio = pkgs.callPackage ./nix/packages/folio.nix {};
        # Curated set of Cybex OS's own free local builds for publishing to a
        # binary cache (docs/releasing.md). Asserts no item declares an unfree
        # or non-redistributable license and none appears in prebuilt.nix's
        # unfree vendor download set (full transitive audit still belongs to
        # cache publishing).
        cache-closure = let
          vendorDrvs = installerPayload.config.system.build.cybexosVendorBuilds;
          isFree = pkg:
            nixpkgs.lib.all (l: (l.free or true) && (l.redistributable or true))
              (nixpkgs.lib.toList (pkg.meta.license or [ ]))
            && !(nixpkgs.lib.elem (builtins.unsafeDiscardStringContext pkg.drvPath) vendorDrvs);
          items = [
            desktop desktop.images updater installer-ui installer-ui.passthru.screen
            plymouth symbols-font titlebars omasnap omawrite folio
            (pkgs.callPackage ./nix/packages/mdview.nix {})
            (pkgs.callPackage ./nix/packages/assistant.nix {})
            (pkgs.callPackage ./nix/packages/encryption-check.nix { source = self; })
            (pkgs.callPackage ./nix/packages/goa-account.nix { source = self; })
            (pkgs.callPackage ./nix/packages/lid-guard.nix {})
            (pkgs.callPackage ./nix/packages/networkmanager-libreswan.nix {})
            (pkgs.callPackage ./nix/packages/fonts.nix {})
            (pkgs.callPackage ./nix/packages/space-grotesk.nix {})
            installerPayload.config.cybexos.dictationPackage
            installerPayload.config.cybexos.bootTheme
          ];
        in assert nixpkgs.lib.all isFree items;
          pkgs.linkFarmFromDrvs "cybexos-cache-closure" items;
        iso = self.nixosConfigurations.installer.config.system.build.isoImage;
        default = desktop;
      });
      nixosConfigurations.installer = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ module ./nix/modules/installer.nix {
          cybexos.installer.payload = installerPayload;
          system.extraDependencies = inputSources;
          environment.etc."cybexos/installer-inputs.json".text = builtins.toJSON
            (map builtins.unsafeDiscardStringContext inputSources);
        } ];
      };
      checks = each (system: let
        pkgs = nixpkgs.legacyPackages.${system};
        # The default test machine, evaluated once for both checks that use it.
        machine = nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [ module ./nix/tests/machine.nix ];
        };
      in {
        parity = import ./nix/tests/parity.nix {
          inherit nixpkgs pkgs module system inputSources inputNarHashes;
          installer = self.nixosConfigurations.installer.config;
        };
        kernel-policy = import ./nix/tests/kernel-policy.nix {
          inherit nixpkgs pkgs module system;
          installer = self.nixosConfigurations.installer.config;
          approvedProfiles = map (profile: profile.id) (builtins.filter (profile: profile.approved)
            (builtins.fromJSON (builtins.readFile ./lifecycle/cybexos/hardware-profiles.json)).profiles);
        };
        hardware-profiles = import ./nix/tests/hardware-profiles.nix { inherit nixpkgs system; };
        # An all-AMD laptop's initrd: no NVIDIA firmware, about 100 MB.
        initrd-firmware = import ./nix/tests/initrd-firmware.nix { inherit nixpkgs pkgs module system; };
        xps-power-ordering = import ./nix/tests/xps-power-ordering.nix {
          inherit nixpkgs pkgs module system;
        };
        # Codex and Claude Code run, report their pins and offer what Whiz uses.
        agent-clis = import ./nix/tests/agent-clis.nix {
          inherit pkgs;
          inherit (self.packages.${system}) codex claude-code;
        };
        system = machine.config.system.build.toplevel;
        # Qualify the complete default application selection too. The small
        # VM/installer choices must not hide unsupported proprietary packages.
        product = (nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [ module ./nix/tests/machine.nix ({ lib, ... }: {
            cybexos.features = {
              proprietary = lib.mkForce true;
              steam = lib.mkForce true;
              docker = lib.mkForce true;
            };
          }) ];
        }).config.system.build.toplevel;
        nvidia-evaluation = pkgs.writeText "cybexos-nvidia-application-independence" (builtins.unsafeDiscardStringContext (
          (nixpkgs.lib.nixosSystem {
            inherit system;
            modules = [ module ./nix/tests/machine.nix {
              cybexos.hardware.nvidia = true;
            } ];
          }).config.system.build.toplevel.drvPath));
        # Compile both supported NVIDIA module families against the selected
        # kernel, with matching userspace. Evaluation alone misses build failures.
        nvidia-kernels = pkgs.linkFarmFromDrvs "cybexos-nvidia-kernels"
          (nixpkgs.lib.concatMap (open: let config = (nixpkgs.lib.nixosSystem {
            inherit system;
            modules = [ module ./nix/tests/machine.nix {
              cybexos.hardware = { nvidia = true; nvidiaOpen = open; };
            } ];
          }).config; in config.boot.extraModulePackages ++ [ config.hardware.nvidia.package ]) [ true false ]);
        # Build the supported stock configuration. The optional legacy camera
        # recipe remains available separately; processed capture is unsupported.
        # This remains a source/build check, never physical qualification.
        xps-system = (nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [ module ./nix/tests/machine.nix {
            cybexos.hardware.xps = { enable = true; sku = "0DB9"; camera = false; };
          } ];
        }).config.system.build.toplevel;
        vm = import ./nix/tests/lifecycle.nix {
          inherit pkgs nixpkgs module inputSources;
          candidate = self.checks.${system}.system;
        };
        boot = import ./nix/tests/boot.nix { inherit pkgs module; };
        firmware = import ./nix/tests/firmware.nix { inherit pkgs module; };
        hyprland-pointer = import ./nix/tests/hyprland-pointer.nix { inherit pkgs module; };
        # The boot splash's hand-over when SDDM asks for a password, and logins not waiting for the network.
        splash-handoff = import ./nix/tests/splash-handoff.nix { inherit pkgs module; };
        # Print, Shift+Print and Alt+Print through Omasnap in a real Hyprland session.
        screenshots = import ./nix/tests/screenshots.nix { inherit pkgs module; };
        # Omasnap's, Omawrite's and Folio's own headless suites, which machines skip when they build them.
        omasnap = (pkgs.callPackage ./nix/packages/omasnap.nix {}).tests.smoke;
        omawrite = (pkgs.callPackage ./nix/packages/omawrite.nix {}).tests.suite;
        folio = (pkgs.callPackage ./nix/packages/folio.nix {}).tests.suite;
        # Voxtype's test suite, with Cybex OS's dictation patch, which machines
        # skip when they build it too.
        voxtype = machine.config.cybexos.dictationPackage.overrideAttrs { doCheck = true; };
        # Installing apps leaves the shell and the assistant running; their own changes still reach them.
        session-restarts = import ./nix/tests/session-restarts.nix { inherit pkgs module; };
        # Settings -> Security -> Sudo without password: Polkit, the helper and real sudo.
        passwordless-sudo = import ./nix/tests/passwordless-sudo.nix { inherit pkgs module; };
        # Update history and build logs without a password in the administrator's session.
        update-records = import ./nix/tests/update-records.nix { inherit pkgs module; };
        dictation = import ./nix/tests/dictation.nix { inherit pkgs module; };
        installer-power = import ./nix/tests/installer-power.nix { inherit pkgs; };
        lid-guard = import ./nix/tests/lid-guard.nix { inherit pkgs; };
        # Settings -> Appearance -> Pointer: a download, Hyprland and the next login.
        pointer = import ./nix/tests/pointer.nix { inherit pkgs module; };
        # Whiz on the disk unlock screen, the lock screen and in kitty.
        plymouth-unlock = import ./nix/tests/plymouth-unlock.nix { inherit pkgs; inherit (self.packages.${system}) plymouth; };
        lock-terminal = import ./nix/tests/lock-terminal.nix { inherit pkgs module; };
        # Every Settings page and preference, and Omarchy plugin packages, in the installed desktop.
        settings-audit = import ./nix/tests/settings-audit.nix { inherit pkgs module; source = self; };
        # Spotify on a 2x display: the product wrapper selects native Wayland
        # without session hints; compare sharpness and pointer with explicit X11.
        wayland-scale = import ./nix/tests/wayland-scale.nix {
          inherit module;
          pkgs = import nixpkgs { inherit system; config.allowUnfree = true; };
        };
        # 1Password with Google Chrome (the proprietary application choice) and
        # Brave Origin (from Software); the vendor-updates workflow runs it for Brave.
        browser-1password = import ./nix/tests/browser-1password.nix {
          inherit module;
          pkgs = import nixpkgs { inherit system; config.allowUnfree = true; };
        };
      });
      devShells = each (system: let pkgs = nixpkgs.legacyPackages.${system}; in {
        default = pkgs.mkShell {
          packages = with pkgs; [ openssl nixfmt git nodejs quickshell matugen grim wtype imagemagick qt6.qtdeclarative restic systemd
            qt6.qttools cmake ninja pkg-config qt6.qtbase sway qemu OVMF dbus util-linux lua5_5 luajit fish jq procps hyprland xorriso mtools squashfsTools xdg-terminal-exec desktop-file-utils hostapd dnsmasq iw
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
          GI_TYPELIB_PATH = pkgs.lib.makeSearchPath "lib/girepository-1.0" [ pkgs.networkmanager pkgs.glib ];
          CYBEXOS_DBUS_SESSION_CONFIG = "${pkgs.dbus}/share/dbus-1/session.conf";
          CYBEXOS_SWAY_BINARY = "${pkgs.sway-unwrapped}/bin/sway";
          CYBEXOS_QML_IMPORT_PATH = "${pkgs.qt6.qtdeclarative}/lib/qt-6/qml:${pkgs.qt6.qtmultimedia}/lib/qt-6/qml:${pkgs.qt6.qtwebsockets}/lib/qt-6/qml:${pkgs.qt6.qt5compat}/lib/qt-6/qml:${pkgs.quickshell}/lib/qt-6/qml";
          CYBEXOS_QT_PLUGIN_PATH = "${pkgs.qt6.qtsvg}/lib/qt-6/plugins";
          # GNOME Online Accounts' provider marks for tests/settings-pages.py,
          # in the hicolor theme as an installed system has it (its index too).
          CYBEXOS_GOA_ICONS = "${pkgs.symlinkJoin { name = "cybexos-goa-icons";
            paths = [ "${pkgs.hicolor-icon-theme}/share/icons" "${pkgs.gnome-online-accounts}/share/icons" ]; }}";
          QT_QPA_PLATFORM = "offscreen";
          QT_QUICK_BACKEND = "software";
        };
      });
      templates.default = { path = ./templates/machine; description = "Machine-owned Cybex OS configuration"; };
    };
}
