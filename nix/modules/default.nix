{ config, options, lib, pkgs, ... }:
let
  inherit (lib) mkOption mkEnableOption types mkIf mkDefault;
  cfg = config.cybexos;
  source = ../..;
  # GRUB's installation paths for the ESP mounted at /boot. The firmware boot
  # entry and its EFI directory carry this name.
  esp = config.boot.loader.efi.efiSysMountPoint;
  grubDirectory = "/boot/grub";
  # install-grub copies the theme here; its row variants are chosen per menu.
  themeDirectory = "/boot/theme";
  efiArch = pkgs.stdenv.hostPlatform.efiArch;
  bootloaderId = "CybexOS";
  grubLoader = "${esp}/EFI/${bootloaderId}/grub${efiArch}.efi";
  # The same closing entries as the installation medium's menu.
  closingEntries = source + /desktop/boot/closing.cfg;
  bootMenu = pkgs.writeShellScript "cybexos-boot-menu-install" ''
    set -eu
    PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.diffutils ]}
    # Brand the generated menu and identify each exact system for the updater.
    ${cfg.updaterPackage}/bin/cybexos-boot-menu --distro ${lib.escapeShellArg config.system.nixos.distroName} \
      --append ${closingEntries} --theme ${themeDirectory} \
      --check ${pkgs.grub2_efi}/bin/grub-script-check ${grubDirectory}/grub.cfg
    # Firmware that loses its boot entry still finds the removable fallback
    # path, as with systemd-boot's installation.
    fallback=${esp}/EFI/BOOT/BOOT${lib.toUpper efiArch}.EFI
    if ! cmp -s ${grubLoader} "$fallback"; then
      mkdir -p ${esp}/EFI/BOOT
      cp ${grubLoader} "$fallback.tmp"
      sync "$fallback.tmp"
      mv -f "$fallback.tmp" "$fallback"
      sync ${esp}/EFI/BOOT
    fi
  '';
in {
  imports = [ ./desktop.nix ./power.nix ./security.nix ./sudo.nix ./ssh.nix ./hardware.nix ./hardware-profiles.nix ./networking.nix ./lifecycle.nix ./applications.nix ./agent-tools.nix ./software.nix ./maintenance.nix ./prebuilt.nix ];
  options.cybexos = {
    enable = mkEnableOption "the Cybex OS desktop";
    installationMedium = mkOption {
      type = types.bool;
      default = false;
      internal = true;
      description = ''
        The installation ISO's own runtime: the shared release, update,
        network and boot-branding contract, without the desktop. The medium
        carries the desktop as an offline payload but never runs it.
      '';
    };
    release = {
      version = mkOption { type = types.str; default = "0.0.0-dev"; internal = true; };
      revision = mkOption { type = types.str; default = "uncommitted"; internal = true; };
      narHash = mkOption { type = types.str; default = "unavailable"; internal = true; };
    };
    primaryUser = mkOption { type = types.str; default = "cybex"; };
    installation = mkOption {
      type = types.attrsOf types.ints.positive;
      internal = true;
      readOnly = true;
      # On NVIDIA machines early nouveau firmware makes an initrd about
      # 1.5 GB (others need about 100 MB; hardware.nix). Leave room for
      # ten retained boot generations plus one being installed, and the
      # complete standard desktop on the remaining root filesystem.
      default = { minimumDiskGiB = 64; espGiB = 16; };
    };
    encrypted = mkOption { type = types.bool; default = false; description = "Root and all persistent personal storage use LUKS; runtime verified before automatic login"; };
    autoLogin = mkOption { type = types.bool; default = false; };
    features = {
      developer = mkOption { type = types.bool; default = true; };
      proprietary = mkOption { type = types.bool; default = true; };
      steam = mkOption { type = types.bool; default = true; };
      docker = mkOption { type = types.bool; default = true; };
      podman = mkOption { type = types.bool; default = true; };
      tailscale = mkOption { type = types.bool; default = true; };
      # Calendar and online accounts: GNOME Calendar, GNOME Online Accounts and
      # Evolution Data Server, which give the clock its events and Settings ->
      # Online accounts its accounts. The name is historical: it also gated the
      # connected-service bar widgets, which became plugins on 2026-11-24.
      # Installed machines set it in /etc/nixos, so it keeps its name.
      connectedWidgets = mkOption { type = types.bool; default = true; description = "Calendar and online accounts (GNOME Calendar, Online Accounts, Evolution Data Server)"; };
      # The floating Cybex OS Assistant and its service. The agent CLIs it uses
      # are always installed (Claude Code with proprietary). Independent of developer.
      assistant = mkOption { type = types.bool; default = true; };
      localNetworkServices = mkOption { type = types.bool; default = true; };
      # Flathub as Software's second source: sandboxed apps installed for
      # each account, outside system generations (docs/software-and-defaults.md).
      flathub = mkOption { type = types.bool; default = true; };
    };
    bootTheme = mkOption {
      type = types.package;
      internal = true;
      readOnly = true;
      description = "GRUB menu theme shared by the installation ISO and installed systems";
      default = pkgs.callPackage ../packages/boot-theme.nix { inherit source; inherit (cfg.release) version; };
    };
    desktopPackage = mkOption { type = types.package; default = pkgs.callPackage ../packages/desktop.nix { inherit source; }; };
    updaterPackage = mkOption { type = types.package; default = pkgs.callPackage ../packages/updater.nix { inherit source; }; };
    # The patch lets the shell draw the words of a live dictation itself (a
    # `.live` file beside a `--file` transcript), publishes a streamed
    # transcript's completion like a batch one, reads `en,nl` as a language
    # list, keeps a slow machine's live dictation from losing audio, streams
    # the multilingual Parakeet models through the same sliding window as
    # Whisper, and keeps each dictation's recording beside its transcript
    # (docs/dictation.md). ONNX Runtime (from Nixpkgs) runs Parakeet.
    # whisper.cpp turns its vector instructions off in any build that sets
    # SOURCE_DATE_EPOCH, as every Nix build does; on the CPU that halves its
    # speed. They are turned back on here, so dictation needs an x86-64 CPU
    # with AVX2, FMA, F16C and BMI2 (Intel 2013, AMD 2015 and later); the
    # voxtype unit does not start on one without (nix/modules/desktop.nix).
    dictationPackage = mkOption { type = types.package; default = (pkgs.voxtype.override { vulkanSupport = true; onnxSupport = true; }).overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [
        ../patches/voxtype/01-comma-separated-languages.patch
        ../patches/voxtype/02-parakeet-sliding-window.patch
        ../patches/voxtype/03-sliding-window-backlog-and-whole-transcript.patch
        ../patches/voxtype/04-daemon-live-preview-and-recordings.patch
        ../patches/voxtype/05-long-dictations-without-seams.patch
      ];
      # Nixpkgs' Rust builds link native crates to system libraries instead of
      # bundled copies: this build's onig_sys (RUSTONIG_SYSTEM_LIBONIG) and
      # libsqlite3-sys (LIBSQLITE3_SYS_USE_PKG_CONFIG) need theirs.
      buildInputs = (old.buildInputs or [ ]) ++ [ pkgs.oniguruma pkgs.sqlite ];
      env = (old.env or { }) // { GGML_SSE42 = "ON"; GGML_AVX = "ON"; GGML_AVX2 = "ON"; GGML_FMA = "ON"; GGML_F16C = "ON"; GGML_BMI2 = "ON"; };
      # Its test suite runs once, in the full check (flake.nix checks.voxtype),
      # not in every machine's and every image's build: compiling the tests
      # takes about four minutes.
      doCheck = false;
    }); description = "Nixpkgs Voxtype with Vulkan acceleration, ONNX Runtime engines, an AVX2 CPU path and Cybex OS dictation fixes"; };
  };
  config = lib.mkMerge [ (mkIf (cfg.enable || cfg.installationMedium) {
    nix.settings = {
      experimental-features = [ "nix-command" "flakes" ];
      substituters = mkDefault [ "https://cache.nixos.org" ];
      # No GitHub Actions artifact is treated as a binary cache.
      # Deduplicate on the weekly schedule instead of synchronously on every
      # store add, keeping installs and update staging fast (maintenance.nix).
      auto-optimise-store = mkDefault false;
    };
    nix.channel.enable = mkDefault false;
    networking.networkmanager.enable = mkDefault true;
    networking.hostName = mkDefault "cybexos";
    # OS fallbacks must be weaker than the installer's mkDefault choices
    # (1000), Settings declarations (900) and personal declarations (100).
    time.timeZone = lib.mkOverride 1100 "UTC";
    i18n.defaultLocale = lib.mkOverride 1100 "en_US.UTF-8";
    console.keyMap = mkDefault "us";
    hardware.enableRedistributableFirmware = mkDefault true;
    # Installation needs the same early CPU errata fixes as the installed OS.
    hardware.cpu.intel.updateMicrocode = mkDefault true;
    hardware.cpu.amd.updateMicrocode = mkDefault true;
    # Native KMS must also work before root/media mounting and disk unlock, and
    # before the splash and console draw. Available modules are selected by
    # udev for the actual hardware, rather than forcing every GPU driver to
    # probe on every machine. Installed systems that may have an NVIDIA GPU
    # add nouveau (hardware.nix).
    boot.initrd.availableKernelModules = [ "amdgpu" "radeon" "i915" "xe" "virtio_gpu" ];
    environment.etc."cybexos/hardware-drivers.json".source = pkgs.callPackage ../packages/hardware-catalogue.nix {
      inherit (config.boot.kernelPackages) nvidiaPackages;
    };
    # The installer and every installed hardware profile share the current
    # kernel from the machine's Nixpkgs, including its module packages.
    boot.kernelPackages = mkDefault (import ../kernel-packages.nix { inherit pkgs; });
    boot.plymouth.enable = mkDefault true;
    boot.plymouth.theme = mkDefault "cybexos";
    boot.plymouth.themePackages = [ (pkgs.callPackage ../packages/plymouth.nix { inherit source; }) ];
    boot.plymouth.logo = mkDefault ../../desktop/plymouth/logo.png;
    # Shared by the ISO and installed machines. Keep console output behind
    # Plymouth; the journal retains diagnostics and disk unlock stays visible.
    # "quiet" precedes NixOS's loglevel= parameter, which then takes effect.
    # Both use systemd stage 1 (NixOS's only initrd), quieted by the rd.* ones.
    boot.kernelParams = lib.mkBefore [
      "quiet" "udev.log_level=3" "rd.udev.log_level=3"
      "systemd.show_status=false" "rd.systemd.show_status=false"
      "vt.global_cursor_default=0"
    ];
    boot.consoleLogLevel = mkDefault 0;
    # Label boot generations while keeping the upstream NixOS os-release ID.
    system.nixos.label = lib.mkOverride 900 "CybexOS-${cfg.release.version}-${config.system.nixos.release}";
    environment.etc."cybexos/release.json".text = let
      # The same declaration the updater reads from a release's source.
      compatibility = builtins.fromJSON (builtins.readFile ../../release/compatibility.json);
      # The Nixpkgs revision this release was checked with: its own
      # flake.lock, whatever the machine's lock holds today. Updates move a
      # machine's Nixpkgs only to this revision (docs/updates.md).
      lock = builtins.fromJSON (builtins.readFile ../../flake.lock);
      pinned = lock.nodes.${lock.nodes.${lock.root}.inputs.nixpkgs};
    in builtins.toJSON {
      inherit (cfg.release) version revision narHash;
      inherit (compatibility) configurationApi pluginApi;
      # No "nixos" branch: this module can't know the one the machine runs.
      # A flake input carries its revision, not its branch, and a release
      # prepared alone keeps the machine's older Nixpkgs, also across a
      # branch move. The updater reads the branch from the machine's own
      # flake.lock (Engine.installed_branch); "nixpkgs" is the release's.
      updaterApi = 1;
      architecture = pkgs.stdenv.hostPlatform.system;
      base = "nixos";
      capabilities = {
        immediateRegion = false;
        separateUpdateSources = true;
        rebootRequiredForUpdates = false;
        supportsRepoRebuildHold = false;
        supportsPrebuiltHold = true;
        immediateMaintenancePolicy = false;
        configModel = "nixos";
      };
      nixpkgs = { inherit (pinned.locked) rev narHash lastModified; inherit (pinned.original) ref; };
    };
  }) (mkIf cfg.enable {
    assertions = [
      { assertion = !cfg.autoLogin || cfg.encrypted; message = "Cybex OS automatic login requires verified LUKS encryption."; }
      { assertion = lib.versionAtLeast config.system.nixos.release "26.11"; message = "Cybex OS needs NixOS 26.11 or newer: the machine's nixpkgs input must follow nixos-unstable or a stable NixOS branch from nixos-26.11 on."; }
      { assertion = lib.versionAtLeast config.programs.hyprland.package.version "0.56.2"; message = "The Cybex OS Lua desktop needs Hyprland >=0.56.2 from the machine's Nixpkgs."; }
      { assertion = lib.versionAtLeast pkgs.hypridle.version "0.1.8"; message = "Cybex OS idle locking needs hypridle >=0.1.8 from the machine's Nixpkgs."; }
    ];
    nixpkgs.config = mkIf (cfg.features.proprietary && !options.nixpkgs.pkgs.isDefined && options.nixpkgs.config.type.name != "unique") { allowUnfree = mkDefault true; };
    # Every glibc locale: NixOS prebuilds only this archive (pkgs.glibcLocales,
    # about 220 MB); any selected subset compiles glibc's locales locally. A
    # language chosen at installation or in Settings then only rewrites /etc.
    # List definitions merge, so personal additions keep the prebuilt archive.
    i18n.supportedLocales = [ "all" ];
    services.dbus.enable = true;
    # Stable discovery paths follow the selected generation. NixOS does not
    # otherwise link arbitrary package share directories into the system profile.
    environment.pathsToLink = [ "/share/cybexos" ];
    services.fwupd.enable = mkDefault true;
    services.fstrim.enable = mkDefault true;
    services.udisks2.enable = mkDefault true;
    services.upower.enable = mkDefault true;
    services.gvfs.enable = mkDefault true;
    services.printing.enable = mkDefault true;
    services.avahi = {
      enable = mkDefault cfg.features.localNetworkServices;
      nssmdns4 = cfg.features.localNetworkServices;
      nssmdns6 = cfg.features.localNetworkServices;
      openFirewall = false; # The shared firewall below owns discovery ports.
      # Address records only: no user services, HINFO, workstation or domain.
      settings.publish = {
        disable-publishing = !cfg.features.localNetworkServices;
        publish-addresses = cfg.features.localNetworkServices;
      };
    };
    services.blueman.enable = mkDefault true;
    hardware.bluetooth.enable = mkDefault true;
    services.power-profiles-daemon.enable = mkDefault true;
    services.pipewire = { enable = mkDefault true; alsa.enable = true; pulse.enable = true; wireplumber.enable = true; };
    security.rtkit.enable = true;
    zramSwap.enable = mkDefault true;
    # Avoid access-time writes on the root filesystem while leaving personal
    # mount options free to override.
    fileSystems."/".options = lib.mkBefore [ "noatime" ];
    # zram-only swap has zero seek latency (no 8-page readahead), and raising
    # swappiness prefers compressing cold memory over evicting hot file cache.
    # Byte-capped writeback prevents multi-gigabyte flush stalls on high-RAM
    # laptops, and BBR with FQ pacing improves Wi-Fi and lossy-link throughput.
    boot.kernelModules = [ "tcp_bbr" "sch_fq" ];
    boot.kernel.sysctl = {
      "vm.swappiness" = mkDefault 180;
      "vm.page-cluster" = mkDefault 0;
      "vm.watermark_boost_factor" = mkDefault 0;
      "vm.watermark_scale_factor" = mkDefault 125;
      "vm.dirty_background_bytes" = mkDefault 67108864;
      "vm.dirty_bytes" = mkDefault 268435456;
      "net.core.default_qdisc" = mkDefault "fq";
      "net.ipv4.tcp_congestion_control" = mkDefault "bbr";
    };
    programs.fish.enable = true;
    users.users.${cfg.primaryUser} = {
      isNormalUser = true;
      shell = lib.mkOverride 900 pkgs.fish;
      extraGroups = mkDefault [ "wheel" "networkmanager" "video" ];
    };
    # The boot menu has the installation medium's GRUB theme. Updates pin exact
    # systems through GRUB's environment block (lifecycle/cybexos/boot.py), so
    # the menu's own default and last-booted memory stay unused. Secure Boot
    # is not supported (docs/hardware-security.md).
    # The menu stays hidden: Esc opens it during GRUB's one-second wait.
    # GRUB marks each start as
    # pending; cybexos-boot-started clears the mark, and a start that never got
    # there opens the menu with a notice on the next boot (boot.py).
    boot.loader.timeout = mkDefault 1;
    boot.loader.grub = {
      enable = mkDefault true;
      efiSupport = true;
      device = "nodev";
      # Replaces the entry NixOS derives from device, named after its distroName.
      mirroredBoots = lib.mkForce [ { path = "/boot"; devices = [ "nodev" ]; efiSysMountPoint = esp; efiBootloaderId = bootloaderId; } ];
      configurationLimit = mkDefault 10;
      theme = mkDefault cfg.bootTheme;
      splashImage = lib.mkOverride 900 null;
      # The medium's mode list; "auto" alone can choose the smallest mode.
      gfxmodeEfi = mkDefault "1920x1200,1920x1080,1366x768,1280x800,1280x720,1200x1920,1024x768,800x1280,800x600,auto";
      default = "\"\${saved_entry}\"";
      extraConfig = "background_color '${cfg.bootTheme.background}'";
      timeoutStyle = mkDefault "hidden";
      extraPerEntryConfig = ''
        set cybexos_boot=pending
        save_env cybexos_boot
      '';
      extraInstallCommands = "${bootMenu}\n";
    };
    systemd.services.cybexos-boot-started = mkIf config.boot.loader.grub.enable {
      description = "Record that this start of Cybex OS finished";
      wantedBy = [ "multi-user.target" ];
      after = [ "multi-user.target" ];
      unitConfig.RequiresMountsFor = esp;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${cfg.updaterPackage}/bin/cybexos-boot-started";
      };
    };
    boot.loader.efi.canTouchEfiVariables = mkDefault true;
    # Updates select exact systems through GRUB only (boot.py); without GRUB
    # they refuse to arm a trial boot.
    environment.etc."cybexos/boot.json".text = builtins.toJSON (
      if config.boot.loader.grub.enable
      then { loader = "grub"; menu = "${grubDirectory}/grub.cfg"; environment = "${grubDirectory}/grubenv"; }
      else { });
  }) ];
}
