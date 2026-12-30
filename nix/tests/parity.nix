# Evaluation parity is distinct from installation/boot qualification. The ISO
# runs only the installer; the product it installs is the payload system it
# carries. Compare that payload with an ordinary machine importing the public
# module, and check the medium's own shared release, update and network contract.
{ nixpkgs, pkgs, stockPkgs ? pkgs, unfreePkgs ? import nixpkgs { inherit system; config.allowUnfree = true; overlays = [ ]; }, module, installer, system, inputSources, inputNarHashes }:
let
  sharedStock = {
    nixpkgs.pkgs = stockPkgs;
    cybexos.updates.stockKernel = stockPkgs.linuxPackages_latest.kernel;
  };
  sharedUnfree = {
    nixpkgs.pkgs = unfreePkgs;
    cybexos.updates.stockKernel = stockPkgs.linuxPackages_latest.kernel;
  };
  lock = builtins.fromJSON (builtins.readFile ../../flake.lock);
  lockedNarHashes = map (node: node.locked.narHash)
    (builtins.attrValues (builtins.removeAttrs lock.nodes [ lock.root ]));
  payload = installer.cybexos.installer.payload.config;
  machine = nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [ sharedStock module ({ ... }: {
      cybexos = {
        enable = true;
        primaryUser = payload.cybexos.primaryUser;
        features = payload.cybexos.features;
      };
      fileSystems."/" = { device = "/dev/disk/by-label/cybexos-root"; fsType = "ext4"; };
      fileSystems."/boot" = { device = "/dev/disk/by-label/CYBEXOS_EFI"; fsType = "vfat"; };
      system.stateVersion = "26.11";
    }) ];
  };
  contract = c: {
    inherit (c.cybexos) features authentication hardware installation;
    kernel = toString c.boot.kernelPackages.kernel;
    runtime = toString c.environment.etc."cybexos/runtime".source;
    updates = builtins.fromJSON c.environment.etc."cybexos/update.json".text;
    maintenance = {
      policy = builtins.fromJSON c.environment.etc."cybexos/maintenance.json".text;
      timer = c.systemd.timers.cybexos-maintenance-auto.timerConfig;
      genericGC = c.nix.gc.automatic;
      optimise = c.nix.optimise.automatic;
      optimiseDates = c.nix.optimise.dates;
      autoOptimiseStore = c.nix.settings.auto-optimise-store;
    };
    tuning = {
      sysctl = {
        "vm.swappiness" = c.boot.kernel.sysctl."vm.swappiness";
        "vm.page-cluster" = c.boot.kernel.sysctl."vm.page-cluster";
        "vm.watermark_boost_factor" = c.boot.kernel.sysctl."vm.watermark_boost_factor";
        "vm.watermark_scale_factor" = c.boot.kernel.sysctl."vm.watermark_scale_factor";
        "vm.dirty_background_bytes" = c.boot.kernel.sysctl."vm.dirty_background_bytes";
        "vm.dirty_bytes" = c.boot.kernel.sysctl."vm.dirty_bytes";
        "net.core.default_qdisc" = c.boot.kernel.sysctl."net.core.default_qdisc";
        "net.ipv4.tcp_congestion_control" = c.boot.kernel.sysctl."net.ipv4.tcp_congestion_control";
      };
      kernelModules = c.boot.kernelModules;
      rootMountOptions = c.fileSystems."/".options;
    };
    titlebars = toString c.environment.etc."cybexos/titlebars.so".source;
    updater = toString c.cybexos.updaterPackage;
    updateWorker = c.systemd.services."cybexos-update@".serviceConfig;
    ssh = {
      inherit (c.services.openssh) enable openFirewall ports settings;
      condition = c.systemd.services.sshd.unitConfig.ConditionPathExists;
      pam = c.security.pam.services.sshd.text;
      ui = builtins.fromJSON c.environment.etc."cybexos/ssh-server.json".text;
    };
    sudo = {
      inherit (c.security.sudo) enable wheelNeedsPassword configFile;
      # It names the system's visudo, a store path fromJSON would reject.
      ui = builtins.fromJSON (builtins.unsafeDiscardStringContext c.environment.etc."cybexos/passwordless-sudo.json".text);
    };
    bootBrand = {
      inherit (c.boot.plymouth) enable theme;
      packages = map toString c.boot.plymouth.themePackages;
      logo = toString c.boot.plymouth.logo;
      label = c.system.nixos.label;
      menu = {
        inherit (c.boot.loader.grub) enable efiSupport device default gfxmodeEfi timeoutStyle extraPerEntryConfig;
        inherit (c.boot.loader) timeout;
        started = c.systemd.services.cybexos-boot-started.serviceConfig.ExecStart or null;
        theme = toString c.boot.loader.grub.theme;
        firmwareEntries = map (boot: boot.efiBootloaderId) c.boot.loader.grub.mirroredBoots;
        selection = builtins.fromJSON c.environment.etc."cybexos/boot.json".text;
      };
      quiet = { inherit (c.boot) consoleLogLevel; params = lib.take 6 c.boot.kernelParams; };
    };
    fonts = map toString c.fonts.packages;
    compositor = c.programs.hyprland.package.version;
    dictation = toString c.cybexos.dictationPackage;
    firewall = { inherit (c.networking.firewall) enable allowedTCPPorts allowedUDPPorts allowedUDPPortRanges; };
    pam = map (name: c.security.pam.services.${name}.text) [ "login" "sddm" "cybexos-lock" "polkit-1" ];
    managedShell = c.systemd.user.services.quickshell.serviceConfig;
    lidPolicy = {
      settings = c.services.logind.settings.Login;
      service = c.systemd.services.cybexos-lid-guard.serviceConfig;
    };
    personalInit = c.systemd.user.services.cybexos-personal-init.serviceConfig;
    backup = c.systemd.user.services.cybexos-backup.serviceConfig;
    printing = map toString c.services.printing.drivers;
    scanning = map toString c.hardware.sane.extraBackends;
    vpn = map toString c.networking.networkmanager.plugins;
    networking = {
      resolver = c.networking.networkmanager.dns;
      resolved = c.services.resolved.enable;
      resolvconf = c.networking.resolvconf.enable;
      resolvFile = c.environment.etc."resolv.conf".source;
      fallback = c.services.resolved.settings.Resolve.FallbackDNS;
      initialize = c.systemd.services.cybexos-network-defaults.script;
      before = c.systemd.services.cybexos-network-defaults.before;
    };
    inputMethods = map toString c.i18n.inputMethod.ibus.engines;
    accessibility = { inherit (c.services.gnome.at-spi2-core) enable; speech = c.services.speechd.enable; };
  };
  # The vendor channel default follows the release version. An administrator
  # choice, including the installer's persisted medium channel, always wins.
  channel = extra: (builtins.fromJSON (nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [ sharedStock module ./machine.nix extra ];
  }).config.environment.etc."cybexos/update.json".text).channel;
  prerelease = builtins.match "[0-9]+\\.[0-9]+\\.[0-9]+-.+" (nixpkgs.lib.trim (builtins.readFile ../../VERSION)) != null;
  live = contract payload;
  installed = contract machine.config;
  xps = (nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [ sharedStock module ./machine.nix {
      cybexos.hardware.xps = { enable = true; sku = "0DB9"; camera = true; };
    } ];
  }).config;
  # The LG OLED panel (EDID 30e4c607) on SKU 0DB9: PSR off, and LOBF with it.
  xpsPanel = (nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [ sharedStock module ./machine.nix {
      cybexos.hardware.xps = { enable = true; sku = "0DB9"; panel = "30e4c607"; };
    } ];
  }).config;
  laptop = hardware: (nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [
      (if hardware.nvidia or false then sharedUnfree else sharedStock)
      module ./machine.nix { cybexos.hardware = hardware; }
    ];
  }).config;
  # XPS 13 DX13260: Panther Lake (0E54) and Wildcat Lake (0E53).
  xps13 = laptop { xps = { enable = true; sku = "0E54"; panel = "30e4abcd"; }; };
  xps13Wcl = laptop { xps = { enable = true; sku = "0E53"; }; };
  zbook = laptop { zbookUltraG1a.enable = true; };
  zbookSmartPc = laptop { zbookUltraG1a = { enable = true; smartPc = true; }; };
  zbookProfile = laptop { profile = "hp-zbook-ultra-g1a"; };
  # What the initrd's module and firmware tree is built from.
  stage1Nouveau = c: lib.elem "nouveau" c.system.build.modulesClosure.rootModules;
  encrypted = (nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [ sharedStock module ./machine.nix {
      cybexos.encrypted = true;
      cybexos.autoLogin = true;
    } ];
  }).config;
  proprietary = nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [ sharedUnfree module ./machine.nix ({ lib, ... }: { cybexos.features.proprietary = lib.mkForce true; }) ];
  };
  chromeExtensions = overrides:
    let c = (proprietary.extendModules { modules = [ overrides ]; }).config;
    in (builtins.fromJSON c.environment.etc."opt/chrome/policies/managed/cybexos.json".text).ExtensionSettings;
  onePasswordId = "aeblfdkhhhdcdjpifhhbdiojplfjncoa";
  # A machine whose Omasnap an app update pinned past the release's own.
  omasnapPinned = (nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [ sharedStock module ./machine.nix ({ lib, ... }: {
      cybexos.apps.pins.omasnap = { version = "999.0.0"; url = "https://example.com/omasnap-999.0.0.tar.gz";
                                    hash = lib.fakeHash; };
      # Pins from before every account updated these two itself: they do
      # nothing, and a machine that still has them must keep evaluating.
      cybexos.apps.pins.codex = { version = "999.0.0"; url = "https://example.com/codex.tar.gz"; hash = lib.fakeHash; };
      cybexos.apps.pins.claude-code = { version = "999.0.0"; url = "https://example.com/claude.zst"; hash = lib.fakeHash;
                                        binarySha256 = lib.fakeSha256; };
    }) ];
  }).config;
  # Google Chrome pinned past Nixpkgs' own and 1Password behind it.
  vendorPinned = (proprietary.extendModules { modules = [ ({ lib, ... }: {
    cybexos.apps.pins.google-chrome = { version = "999.0.0.0"; url = "https://example.com/chrome.deb"; hash = lib.fakeHash; };
    cybexos.apps.pins."1password" = { version = "1.0.0"; url = "https://example.com/1password.deb"; hash = lib.fakeHash; };
  }) ]; }).config;
  # The same machine at a later release that changes the desktop and the
  # updater but not how the computer starts or logs in.
  nextRelease = (nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [ sharedStock module ./machine.nix ({ options, lib, ... }: {
      cybexos.encrypted = true;
      cybexos.autoLogin = true;
      cybexos.release.version = lib.mkForce "9.9.9";
      cybexos.desktopPackage = lib.mkForce (options.cybexos.desktopPackage.default.overrideAttrs (_: { version = "9.9.9"; __intentionallyOverridingVersion = true; }));
      cybexos.updaterPackage = lib.mkForce (options.cybexos.updaterPackage.default.overrideAttrs (_: { version = "9.9.9"; __intentionallyOverridingVersion = true; }));
    }) ];
  }).config;
  # What starting the computer and logging in use (lifecycle engine boot_path).
  bootPath = c: {
    initrd = c.system.build.initialRamdisk.drvPath;
    kernel = toString c.boot.kernelPackages.kernel;
    params = c.boot.kernelParams;
    pam = map (name: c.environment.etc."pam.d/${name}".text) [ "login" "sddm" "sddm-autologin" "sddm-greeter" ];
    loginScreen = toString c.environment.etc."sddm.conf.d/00-nixos.conf".source;
    displayManager = toString c.systemd.units."display-manager.service".unit;
    sessions = toString c.services.displayManager.sessionData.desktops;
    logins = map toString (builtins.filter (package: (package.name or "") == "cybexos-user-sessions") c.systemd.packages)
      ++ [ (toString c.systemd.units."multi-user.target".unit) ];
    splash = map (name: toString c.systemd.units.${name}.unit) [ "plymouth-quit.service"
      "cybexos-splash-quit.service" "cybexos-splash-quit.timer" "cybexos-splash-quit.socket" ];
  };
  health = c: builtins.fromJSON c.environment.etc."cybexos/health-services.json".text;
  lib = nixpkgs.lib;
  names = map lib.getName;
  generic = machine.config;
  # Exercise non-default fresh-install choices with the real module merger.
  # UTC/en_US fixtures alone cannot detect equal-priority default conflicts.
  regional = extra: (nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [ sharedStock module ./machine.nix ] ++ extra;
  }).config;
  dutchInstall = { lib, ... }: {
    time.timeZone = lib.mkDefault "Europe/Amsterdam";
    i18n.defaultLocale = lib.mkDefault "nl_NL.UTF-8";
  };
  dutch = regional [ dutchInstall ];
  englishInstall = { lib, ... }: {
    time.timeZone = lib.mkDefault "Europe/London";
    i18n.defaultLocale = lib.mkDefault "en_GB.UTF-8";
  };
  regionalSettings = { lib, ... }: {
    time.timeZone = lib.mkOverride 900 "Europe/Berlin";
    i18n.defaultLocale = lib.mkOverride 900 "de_DE.UTF-8";
  };
  personalRegion = {
    time.timeZone = "America/New_York";
    i18n.defaultLocale = "en_US.UTF-8";
  };
  regionValues = c: { timezone = c.time.timeZone; locale = c.i18n.defaultLocale; };
  lpmd = lib.findFirst (p: lib.getName p == "intel-lpmd") null xps.systemd.packages;
  relay = xps.services.v4l2-relayd.instances.ipu7;
  relayUnit = xps.systemd.services.v4l2-relayd-ipu7;
  cameraInit = xps.systemd.services.xps-ipu7-camera-init;
  cameraSleep = xps.systemd.services.xps-ipu7-camera-sleep;
  pam = machine.config.security.pam;
  passwordLogin = name: !pam.services.${name}.u2f.enable && !pam.services.${name}.fprintAuth;
  keyWithPassword = name:
    let auth = pam.services.${name}.rules.auth;
    in auth.u2f.enable && auth.u2f.control == "sufficient"
      && auth.u2f.order < auth.unix.order && auth.unix.enable
      && builtins.elem "origin=pam://cybexos" auth.u2f.args
      && builtins.elem "userpresence=1" auth.u2f.args
      && !(builtins.elem "nouserok" auth.u2f.args)
      && !(builtins.elem "nullok" auth.unix.args);
  medium = name: installer.environment.etc."cybexos/${name}".text;
  reserved = builtins.fromJSON (medium "installer-reserved-names.json");
  ui = installer.systemd.services.cybexos-installer-ui;
in
assert live == installed;
# Prebuilt packages only: NixOS's cached default builds, not module variants
# (Hyprland's NO_UWSM rebuild and its portal, a font-path Xwayland, a locale
# subset). UWSM stays off.
assert generic.programs.hyprland.package.drvPath == pkgs.hyprland.drvPath;
assert generic.programs.hyprland.portalPackage.drvPath == pkgs.xdg-desktop-portal-hyprland.drvPath;
assert generic.programs.xwayland.package.drvPath == pkgs.xwayland.drvPath;
assert generic.i18n.glibcLocales.drvPath == pkgs.glibcLocales.drvPath;
assert !generic.programs.uwsm.enable;
# Desktop requests run through `pkexec cybexos-request`; NixOS 26.11 made the
# setuid wrapper opt-in, and the payload installs without proprietary apps.
assert payload.security.wrappers.pkexec.enable && generic.security.wrappers.pkexec.enable;
# Chrome adds the extension only with the desktop app. Local restrictions take priority.
assert !(chromeExtensions { programs._1password-gui.enable = false; } ? ${onePasswordId});
assert (chromeExtensions {
  cybexos.browser.policies.ExtensionSettings.${onePasswordId}.installation_mode = "blocked";
}).${onePasswordId} == { installation_mode = "blocked"; };
assert !(chromeExtensions { cybexos.browser.policies.ExtensionSettings."*".installation_mode = "blocked"; } ? ${onePasswordId});
# Settings -> Security -> Sudo without password (docs/sudo.md): the switch's
# rule directory is sudoers' last line, so its NOPASSWD rule wins over wheel's.
assert lib.hasSuffix "@includedir /var/lib/cybexos/passwordless-sudo\n\n" generic.security.sudo.configFile;
assert installed.sudo.ui == { user = payload.cybexos.primaryUser; available = true; passwordRequired = true;
  visudo = "${generic.security.sudo.package}/bin/visudo"; };
# Software beyond NixOS packages (docs/software-and-defaults.md): downloaded
# programs through nix-ld, AppImages through binfmt, and Flathub in Software.
assert lib.all (c: c.programs.nix-ld.enable && c.programs.appimage.enable && c.programs.appimage.binfmt
  && c.services.flatpak.enable && c.cybexos.features.flathub && c.environment.etc ? "cybexos/flathub-enabled")
  [ payload generic ];
# The release names its pinned Nixpkgs; the branch a machine runs is its own lock's.
assert (builtins.fromJSON (medium "release.json")).nixpkgs.ref == lock.nodes.${lock.nodes.${lock.root}.inputs.nixpkgs}.original.ref;
assert !((builtins.fromJSON (medium "release.json")) ? nixos);
assert installed.updates == { schema = 1; channel = installed.updates.channel; };
# All default profiles, including the live medium, must boot the same latest
# kernel. The medium has ZFS exactly when its module supports that kernel.
assert lib.all (c: c.boot.kernelPackages.kernel == pkgs.linuxPackages_latest.kernel)
  [ installer payload generic xps encrypted ];
assert installer.boot.supportedFilesystems.zfs == !installer.boot.kernelPackages.zfs_2_4.meta.broken;
assert installer.boot.supportedFilesystems.zfs -> builtins.isString installer.boot.kernelPackages.zfs_2_4.drvPath;
# Both CPU vendors receive early updates on the live medium and installed OS.
assert lib.all (c: c.hardware.cpu.intel.updateMicrocode && c.hardware.cpu.amd.updateMicrocode
  && builtins.length c.boot.initrd.prepend >= 2) [ installer payload generic ];
assert installer.environment.etc."cybexos/hardware-drivers.json".source
  == payload.environment.etc."cybexos/hardware-drivers.json".source;
# PXE needs these drivers before the live system's full module tree is mounted.
assert lib.all (name: builtins.elem name installer.boot.initrd.availableKernelModules)
  [ "r8169" "r8152" "igc" "igb" "e1000e" "e1000" "ixgbe" "i40e" "ice"
    "tg3" "bnx2" "bnx2x" "atlantic" "mlx4_en" "mlx5_core"
    "asix" "ax88179_178a" "cdc_ether" "cdc_ncm" "rndis_host" ];
# A machine-owned kernel selection still wins over the vendor default.
assert (regional [ { boot.kernelPackages = pkgs.linuxPackages; } ]).boot.kernelPackages.kernel
  == pkgs.linuxPackages.kernel;
assert regionValues (regional [ ]) == { timezone = "UTC"; locale = "en_US.UTF-8"; };
assert regionValues dutch == { timezone = "Europe/Amsterdam"; locale = "nl_NL.UTF-8"; };
assert regionValues (regional [ englishInstall ]) == { timezone = "Europe/London"; locale = "en_GB.UTF-8"; };
assert regionValues (regional [ dutchInstall regionalSettings ]) == { timezone = "Europe/Berlin"; locale = "de_DE.UTF-8"; };
assert regionValues (regional [ dutchInstall regionalSettings personalRegion ]) == { timezone = "America/New_York"; locale = "en_US.UTF-8"; };
# Force the complete locale-dependent system evaluation, not just the scalars.
assert builtins.isString dutch.system.build.toplevel.drvPath;
# The medium runs only the installer: no desktop, live account, sudo or SSH.
assert installer.cybexos.installationMedium && !installer.cybexos.enable;
assert !installer.programs.hyprland.enable && !installer.services.displayManager.sddm.enable;
assert !installer.users.users.nixos.enable && !installer.security.sudo.enable && !installer.services.openssh.enable;
assert installer.specialisation == { };
assert ui.serviceConfig.User == "cybexos-installer" && ui.serviceConfig.TTYPath == "/dev/tty1";
assert ui.serviceConfig.PAMName == "cybexos-installer";
# The splash stays until the screen's first frame (Type=notify).
assert ui.serviceConfig.Type == "notify" && builtins.elem "cybexos-installer-splash.service" ui.after;
assert builtins.elem "cybexos-installer-ui.service" installer.systemd.services.plymouth-quit.after;
assert installer.systemd.services.cybexos-installerd.serviceConfig.KillMode == "process";
assert installer.systemd.services.cybexos-installerd.serviceConfig.OOMPolicy == "continue";
# It installs with the same release and update policy.
assert medium "release.json" == payload.environment.etc."cybexos/release.json".text;
assert medium "update.json" == payload.environment.etc."cybexos/update.json".text;
assert installer.services.resolved.enable && installer.systemd.services ? cybexos-network-defaults;
assert builtins.elem payload.system.path installer.isoImage.storeContents;
assert installer.isoImage.squashfsCompression == "zstd -Xcompression-level 6";
assert builtins.all (name: builtins.elem name reserved) [ "root" "messagebus" "nobody" "wheel" ];
assert !(builtins.elem payload.cybexos.primaryUser reserved);
assert builtins.fromJSON installer.environment.etc."cybexos/installer-layout.json".text == installed.installation;
assert installed.networking.resolved && !installed.networking.resolvconf;
assert installed.networking.resolver == "systemd-resolved";
assert installed.networking.resolvFile == "/run/systemd/resolve/stub-resolv.conf";
assert installed.networking.fallback == [ "8.8.8.8" "8.8.4.4" "2001:4860:4860::8888" "2001:4860:4860::8844" ];
assert builtins.elem "NetworkManager.service" installed.networking.before;
assert pam.services.passwd.rules.password.unix.control == "required";
assert pam.services.passwd.rules.password.gnome_keyring.enable;
assert pam.services.passwd.rules.password.gnome_keyring.control == "required";
assert pam.services.passwd.rules.password.unix.order < pam.services.passwd.rules.password.gnome_keyring.order;
assert installed.maintenance.policy == { automatic = true; keepConfirmed = 5; keepDays = 30; };
assert installed.maintenance.timer.OnCalendar == "weekly";
assert !installed.maintenance.genericGC;
assert installed.maintenance.optimise && installed.maintenance.optimiseDates == [ "weekly" ];
assert !installed.maintenance.autoOptimiseStore;
assert !installer.nix.settings.auto-optimise-store;
assert installed.tuning.sysctl == {
  "vm.swappiness" = 180;
  "vm.page-cluster" = 0;
  "vm.watermark_boost_factor" = 0;
  "vm.watermark_scale_factor" = 125;
  "vm.dirty_background_bytes" = 67108864;
  "vm.dirty_bytes" = 268435456;
  "net.core.default_qdisc" = "fq";
  "net.ipv4.tcp_congestion_control" = "bbr";
};
assert lib.all (name: builtins.elem name installed.tuning.kernelModules) [ "tcp_bbr" "sch_fq" ];
# NixOS may add options of its own, in any order.
assert lib.elem "noatime" installed.tuning.rootMountOptions && !(lib.elem "relatime" installed.tuning.rootMountOptions);
assert builtins.elem nixpkgs.outPath inputSources;
assert builtins.sort builtins.lessThan inputNarHashes == builtins.sort builtins.lessThan lockedNarHashes;
assert builtins.length inputSources == builtins.length (nixpkgs.lib.unique inputSources);
assert builtins.all (path: builtins.elem path installer.system.extraDependencies) inputSources;
assert builtins.fromJSON installer.environment.etc."cybexos/installer-inputs.json".text == inputSources;
# The medium's splash is the installed theme's variant that shows its boot
# progress. It waits for the native display driver, which stage 1 carries on
# the medium and installed systems alike; nouveau's firmware stays off the
# medium's initrd. Plymouth picks up the new device in either stage.
assert installer.boot.plymouth.theme == "cybexos-installer";
assert map toString installer.boot.plymouth.themePackages == installed.bootBrand.packages;
assert !(lib.elem "plymouth.use-simpledrm" installer.boot.kernelParams);
assert lib.all (c: lib.all (name: builtins.elem name c.boot.initrd.availableKernelModules)
  [ "amdgpu" "radeon" "i915" "xe" "virtio_gpu" ]) [ installer payload generic ];
assert !(builtins.elem "nouveau" installer.boot.initrd.availableKernelModules);
# Installed machines carry nouveau, with about 1.3 GB of NVIDIA firmware, only
# when an NVIDIA GPU may be present. Unknown graphics keep it. An all-AMD or
# all-Intel model (a selected profile, or one named by the existing xps/zbook
# options) and the installer's detected vendors drop it. earlyNouveau
# overrides both ways; the NVIDIA driver never has it.
assert generic.cybexos.hardware.gpuVendors == null && payload.cybexos.hardware.gpuVendors == null;
assert lib.all stage1Nouveau [ payload generic (laptop { gpuVendors = [ "amd" "nvidia" ]; }) ];
assert zbookProfile.cybexos.hardware.gpuVendors == [ "amd" ] && zbook.cybexos.hardware.gpuVendors == [ "amd" ];
assert xps13.cybexos.hardware.gpuVendors == [ "intel" ];
assert !lib.any stage1Nouveau [ zbookProfile zbook xps13 (laptop { gpuVendors = [ "amd" ]; }) (laptop { nvidia = true; }) ];
assert stage1Nouveau (laptop { profile = "hp-zbook-ultra-g1a"; gpuVendors = [ "amd" "nvidia" ]; });
assert stage1Nouveau (laptop { profile = "hp-zbook-ultra-g1a"; earlyNouveau = true; });
assert !stage1Nouveau (laptop { earlyNouveau = false; });
assert lib.all (rules: lib.hasInfix "trigger --action=change --subsystem-match=drm" rules)
  [ installer.services.udev.extraRules installer.boot.initrd.services.udev.rules ];
# The installed menu has the medium's own theme and is selected by exact system.
assert installed.bootBrand.menu.theme == toString installer.isoImage.grubTheme;
assert installed.bootBrand.menu.enable && installed.bootBrand.menu.efiSupport;
assert installed.bootBrand.menu.firmwareEntries == [ "CybexOS" ];
assert installed.bootBrand.menu.selection == { loader = "grub"; menu = "/boot/grub/grub.cfg"; environment = "/boot/grub/grubenv"; };
assert installed.bootBrand.quiet == { consoleLogLevel = 0; params = [
  "quiet" "udev.log_level=3" "rd.udev.log_level=3"
  "systemd.show_status=false" "rd.systemd.show_status=false" "vt.global_cursor_default=0"
]; };
assert installer.boot.consoleLogLevel == 0;
assert lib.all (param: lib.elem param installer.boot.kernelParams) installed.bootBrand.quiet.params;
assert lib.elem "plymouth.ignore-serial-consoles" installer.boot.kernelParams;
# Only the medium keeps the firmware's Thunderbolt tunnels, so a dock or display
# it boots through stays connected when the driver loads (installer.nix).
assert lib.elem "thunderbolt.host_reset=0" installer.boot.kernelParams;
assert lib.all (c: !(lib.elem "thunderbolt.host_reset=0" c.boot.kernelParams)) [ payload generic ];
# A medium that never appears is explained before the emergency shell.
assert lib.elem "emergency.target" installer.boot.initrd.systemd.services.cybexos-medium-missing.wantedBy;
assert installer.boot.initrd.systemd.settings.Manager.DefaultDeviceTimeoutSec == "2min";
# Ventoy renames init= to vtit=; stage 1 restores it before finding the system.
assert lib.elem "initrd-find-nixos-closure.service" installer.boot.initrd.systemd.services.cybexos-ventoy-init.requiredBy;
assert installer.boot.initrd.systemd.services.cybexos-ventoy-init.unitConfig.ConditionKernelCommandLine
  == [ "rdinit=/vtoy/vtoy" "vtit" "!init" ];
# A screen that keeps failing asks for the text installer instead of looping.
assert lib.hasInfix "cybexos-installer-screen-failed"
  installer.systemd.services.cybexos-installer-ui.serviceConfig.ExecStopPost;
# The Rust/Slint installer screen receives the release version over IPC from
# cybexos-installerd, so its derivation carries its crate version rather than
# the top-level VERSION (avoiding an LTO rebuild on release version bumps).
assert let
  uiPkg = installer.environment.etc."cybexos/installer-ui".source;
  releaseVersion = lib.trim (builtins.readFile ../../VERSION);
  kioskVersion = (builtins.fromTOML (builtins.readFile ../../installer/kiosk/Cargo.toml)).package.version;
in uiPkg.version == releaseVersion
  && uiPkg.screen.version == kioskVersion
  && !(lib.hasInfix "-${releaseVersion}" (toString uiPkg.screen));
# The menu stays hidden for a second; GRUB marks each start, the system clears
# the mark, and a start that did not finish opens the menu (boot.py).
assert installed.bootBrand.menu.timeoutStyle == "hidden" && installed.bootBrand.menu.timeout == 1;
assert lib.hasInfix "save_env cybexos_boot" installed.bootBrand.menu.extraPerEntryConfig;
assert installed.bootBrand.menu.started == "${installed.updater}/bin/cybexos-boot-started";
assert installer.system.nixos.distroId == "nixos";
assert live.updates.channel == (if prerelease then "beta" else "stable");
assert channel { cybexos.release.version = "1.0.0-beta.1"; } == "beta";
assert channel { cybexos.release.version = "1.0.0-rc.2"; } == "beta";
assert channel { cybexos.release.version = "1.0.0"; } == "stable";
assert channel { cybexos.release.version = "1.0.0-beta.1"; cybexos.updates.channel = "stable"; } == "stable";
assert channel { cybexos.release.version = "1.0.0"; cybexos.updates.channel = "beta"; } == "beta";
assert builtins.all passwordLogin [ "login" "sddm" ];
assert pam.services.login.rules.auth.unix.enable;
assert !(builtins.elem "nullok" pam.services.login.rules.auth.unix.args);
assert pam.services.sddm.rules.auth.login.enable;
assert pam.services.sddm.rules.auth.login.modulePath == "login";
assert pam.services.sddm.rules.auth.login.control == "substack";
assert builtins.all keyWithPassword [ "sudo" "polkit-1" "cybexos-lock" ];
assert pam.u2f.settings.nouserok == false;
assert machine.config.security.sudo.wheelNeedsPassword;
assert machine.config.networking.firewall.enable;
assert machine.config.services.logind.settings.Login.HandleLidSwitch == "suspend";
assert machine.config.services.logind.settings.Login.HandleLidSwitchExternalPower == "suspend";
assert machine.config.services.logind.settings.Login.HandleLidSwitchDocked == "suspend";
assert builtins.elem "cybexos-lid-guard.service" (health machine.config).units;
assert builtins.elem (builtins.unsafeDiscardStringContext machine.config.cybexos.dictationPackage.drvPath)
  machine.config.system.build.cybexosExpectedBuilds;
assert builtins.elem "display-manager.service" machine.config.systemd.services.cybexos-lid-guard.before;
assert installer.services.logind.settings.Login.HandleLidSwitch == "ignore";
assert !(installer.systemd.services ? cybexos-lid-guard);
assert machine.config.security.apparmor.enable;
# The desktop's user units reach the machine's packages through the profile
# link, never the system-path store path: adding an app must not change them,
# or activation restarts the shell and ends the assistant's answer.
assert builtins.all (name: let unit = machine.config.systemd.user.services.${name}; in
  builtins.elem "/run/current-system/sw" unit.path && !(builtins.elem machine.config.system.path unit.path))
  [ "quickshell" "cybexos-assistant" ];
assert !machine.config.systemd.user.services.cybexos-assistant.restartIfChanged;
assert machine.config.systemd.user.services.cybexos-assistant.serviceConfig.RestartForceExitStatus == 75;
assert machine.config.systemd.user.services.quickshell.restartIfChanged;
assert machine.config.systemd.user.services.quickshell.serviceConfig.ExecStopPost ==
  "${machine.config.cybexos.desktopPackage}/bin/cybexos-runtime shell record-stop";
# Force the complete encrypted/autologin option set: merely inspecting the
# enable flag missed an invalid SDDM option exposed by a real encrypted install.
assert builtins.isString encrypted.system.build.toplevel.drvPath;
assert encrypted.services.displayManager.autoLogin.enable;
assert !encrypted.services.displayManager.sddm.autoLogin.relogin;
# The boot splash stays until the desktop that signs in by itself has the
# screen, and a timer lets it go if none does (nix/modules/desktop.nix). A
# machine that asks for a password at SDDM keeps NixOS's own hand-over.
assert lib.any (lib.hasInfix "cybexos-splash-stop") encrypted.systemd.services.plymouth-quit.serviceConfig.ExecStart;
assert !encrypted.systemd.services.plymouth-quit.restartIfChanged;
assert lib.hasInfix "cybexos-splash-quit" encrypted.systemd.services.cybexos-splash-quit.serviceConfig.ExecStart;
# The fallback comes with the hand-over itself, not with SDDM's start, and
# fires on time (a timer's default accuracy is a minute).
assert encrypted.systemd.timers.cybexos-splash-quit.wantedBy == [ "plymouth-quit.service" ]
  && encrypted.systemd.timers.cybexos-splash-quit.timerConfig.AccuracySec == "1s";
# Only the account that signs in by itself can say the desktop has drawn,
# and saying it can start nothing but the splash's quit; no polkit rule.
assert encrypted.systemd.sockets.cybexos-splash-quit.socketConfig.SocketUser == encrypted.services.displayManager.autoLogin.user
  && encrypted.systemd.sockets.cybexos-splash-quit.socketConfig.SocketMode == "0200";
assert !(lib.hasInfix "cybexos-splash-quit" encrypted.security.polkit.extraConfig);
assert !(generic.systemd.services ? cybexos-splash-quit) && !(generic.systemd.timers ? cybexos-splash-quit)
  && !(generic.systemd.sockets ? cybexos-splash-quit);
# Logins do not wait for network.target; upstream's unit is replaced, and
# still started with multi-user.target. NixOS's settings for the unit, and
# personal ones, stay with it as its drop-in.
assert builtins.elem "systemd-user-sessions.service" generic.systemd.suppressedSystemUnits;
assert builtins.elem "systemd-user-sessions.service" generic.systemd.targets.multi-user.wants;
assert lib.any (package: lib.hasInfix "X-RestartIfChanged=false" (package.overrides or "")
    && lib.hasInfix "CYBEXOS_PERSONAL=kept" (package.overrides or ""))
  (regional [ { systemd.services.systemd-user-sessions.environment.CYBEXOS_PERSONAL = "kept"; } ]).systemd.packages;
# power-profiles-daemon ships without upstream's After=multi-user.target
# display-manager.target and starts in graphical.target, while still keeping
# personal unit overrides and letting personal modules disable PPD cleanly.
assert generic.services.power-profiles-daemon.package.name == "cybexos-power-profiles-daemon";
assert builtins.elem "graphical.target" generic.systemd.services.power-profiles-daemon.wantedBy;
assert builtins.elem (builtins.unsafeDiscardStringContext generic.services.power-profiles-daemon.package.drvPath)
  generic.system.build.cybexosExpectedBuilds;
assert !(builtins.elem (builtins.unsafeDiscardStringContext generic.services.power-profiles-daemon.package.drvPath)
  generic.system.build.cybexosDeclaredBuilds);
assert !(regional [ { services.power-profiles-daemon.enable = lib.mkForce false; } ]).systemd.units ? "power-profiles-daemon.service";
assert lib.hasInfix "CYBEXOS_PERSONAL=kept"
  (regional [ { systemd.services.power-profiles-daemon.environment.CYBEXOS_PERSONAL = "kept"; } ]).systemd.units."power-profiles-daemon.service".text;
# The system's icon folders have no cache, which the shell would read once
# and never again, and the desktop's own never stands in for the hicolor one.
assert !generic.gtk.iconCache.enable;
assert lib.hasInfix (builtins.unsafeDiscardStringContext
  "${generic.cybexos.desktopPackage}/share/icons/hicolor/icon-theme.cache") generic.environment.extraSetup;
assert encrypted.security.pam.services.sddm-autologin.rules.auth.cybexos-encryption.control == "requisite";
assert builtins.any (lib.hasSuffix "-cybexos-encryption-check-1/bin/cybexos-verify-encryption")
  encrypted.security.pam.services.sddm-autologin.rules.auth.cybexos-encryption.args;
# Only PAM reaches the check, so the updater learns it is a local build from
# the expected list alone; without it a Nixpkgs update waits for NixOS forever.
assert builtins.any (lib.hasSuffix "-cybexos-encryption-check-1.drv")
  encrypted.system.build.cybexosExpectedBuilds;
# Cybex OS's own builds never cover what they need.
assert !(builtins.any (lib.hasSuffix "-cybexos-encryption-check-1.drv")
  encrypted.system.build.cybexosDeclaredBuilds);
# Unfree downloads build locally, but the Nixpkgs packages they need must be
# cached: ChatGPT is a vendor build, Cybex OS's own packages are not. Parts a
# package builds separately are expected too, and only what
# cybexos.updates.expectedBuilds declares (no vendor download) covers its inputs.
assert let drv = package: builtins.unsafeDiscardStringContext package.drvPath;
    builds = proprietary.config.system.build; in
  builtins.elem (drv proprietary.pkgs.chatgpt) builds.cybexosVendorBuilds
  && builtins.elem (drv proprietary.config.cybexos.desktopPackage) builds.cybexosExpectedBuilds
  && !(builtins.elem (drv proprietary.config.cybexos.desktopPackage) builds.cybexosVendorBuilds)
  && builtins.elem (drv proprietary.config.cybexos.desktopPackage.images) builds.cybexosExpectedBuilds
  && builtins.elem (drv proprietary.pkgs.spotify) builds.cybexosVendorBuilds
  && !(builtins.elem (drv proprietary.pkgs.chatgpt) builds.cybexosDeclaredBuilds)
  && !(builtins.elem (drv proprietary.config.cybexos.desktopPackage) builds.cybexosDeclaredBuilds)
  && builtins.all (path: builtins.elem path builds.cybexosExpectedBuilds)
    (builds.cybexosVendorBuilds ++ builds.cybexosDeclaredBuilds);
# What a personal module takes from another source than Nixpkgs, NixOS never
# prebuilds, and the updater says so. Its own choice of a Nixpkgs package waits
# for NixOS like any other.
assert let personal = nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [ sharedStock module ./machine.nix ({ pkgs, ... }: { environment.systemPackages = [ (own pkgs) pkgs.hello ]; }) ];
  };
  own = pkgs: pkgs.stdenv.mkDerivation { pname = "personal-app"; version = "1"; src = ./machine.nix; }; in
  personal.config.system.build.cybexosPersonalBuilds == [ (builtins.unsafeDiscardStringContext (own personal.pkgs).drvPath) ]
  && generic.system.build.cybexosPersonalBuilds == [ ];
# The desktop builds its own Omasnap at the release's pin. On a machine whose
# app pin moved past it, the system's Omasnap is another build, so the
# desktop's must be expected by name: otherwise every Nixpkgs update waits
# for NixOS to build a package NixOS doesn't have (2026-12-14).
assert let drv = package: builtins.unsafeDiscardStringContext package.drvPath;
    expected = omasnapPinned.system.build.cybexosExpectedBuilds; in
  drv omasnapPinned.cybexos.desktopPackage.omasnap != drv (lib.findFirst
    (package: (package.pname or "") == "omasnap") null omasnapPinned.environment.systemPackages)
  && builtins.elem (drv omasnapPinned.cybexos.desktopPackage.omasnap) expected
  && builtins.any (lib.hasSuffix "-omasnap-999.0.0.drv") expected;
# Retired pins change nothing; a newer pin moves Nixpkgs' own package and keeps
# Cybex OS's flags around it, an older one does not, and software.json marks
# the copies a pin reaches.
assert let packaged = c: name: lib.findFirst (package: (package.pname or "") == name) null c.environment.systemPackages;
    software = c: builtins.fromJSON (builtins.unsafeDiscardStringContext c.environment.etc."cybexos/software.json".text);
    row = c: name: lib.findFirst (package: package.name == name) null (software c).packages;
    chrome = packaged vendorPinned "google-chrome"; in
  (packaged omasnapPinned "codex").drvPath == (packaged proprietary.config "codex").drvPath
  && chrome.version == "999.0.0.0" && chrome.src.url == "https://example.com/chrome.deb"
  && lib.hasInfix "gnome-libsecret" chrome.installPhase
  && (packaged vendorPinned "1password").drvPath == (packaged proprietary.config "1password").drvPath
  && (row vendorPinned "google-chrome").pin == "google-chrome" && (row proprietary.config "1password").pin == "1password"
  && !((row vendorPinned "codex") ? pin)
  && builtins.attrNames (builtins.fromJSON proprietary.config.environment.etc."cybexos/tools.json".text).tools == [ "claude-code" "codex" ];
# A release that changes the desktop and the updater, but not the boot splash,
# the encryption check or the session script, starts and logs in exactly as
# before, so the updater installs it without a test boot.
assert toString nextRelease.cybexos.desktopPackage != toString encrypted.cybexos.desktopPackage;
assert toString nextRelease.cybexos.updaterPackage != toString encrypted.cybexos.updaterPackage;
assert nextRelease.cybexos.release.version != encrypted.cybexos.release.version;
assert bootPath nextRelease == bootPath encrypted;
# The splash is in that early image; its package never carries the release version.
assert builtins.all (theme: !(lib.hasInfix "-${encrypted.cybexos.release.version}" (toString theme)))
  encrypted.boot.plymouth.themePackages;
# The login screen is Cybex OS's own theme (desktop/sddm), named by its store
# path in SDDM's configuration, so a release that changes it gets a test boot
# and one that doesn't keeps the file. The updater knows it as a local build,
# the greeter gets the Qt modules it needs, and a personal module may pick
# another theme.
assert lib.hasSuffix "-cybexos-sddm-theme-1/share/sddm/themes/cybexos" encrypted.services.displayManager.sddm.theme;
assert builtins.any (lib.hasSuffix "-cybexos-sddm-theme-1.drv") encrypted.system.build.cybexosExpectedBuilds;
assert builtins.any (package: lib.hasPrefix "cybexos-sddm-theme" (package.name or ""))
  encrypted.services.displayManager.sddm.extraPackages;
assert (regional [ { services.displayManager.sddm.theme = "breeze"; } ]).services.displayManager.sddm.theme == "breeze";
# The disk passphrase cached at unlock reaches GNOME Keyring, once per boot.
assert encrypted.systemd.services.display-manager.serviceConfig.KeyringMode == "shared";
assert (let auth = encrypted.security.pam.services.sddm-autologin.rules.auth; in
  auth.systemd-loadkey.enable && auth.gnome_keyring.enable && auth.systemd-loadkey.order < auth.gnome_keyring.order
  && auth.gnome_keyring.control == "optional"
  && auth.cybexos-once.control == "requisite" && builtins.elem "/run/cybexos-autologin-used" auth.cybexos-once.args
  && auth.sddm-autologin-user.order < auth.cybexos-once.order && auth.cybexos-once.order < auth.permit.order);
assert !(machine.config.systemd.services.display-manager.serviceConfig ? KeyringMode);
assert !(builtins.elem "v4l2-relayd-ipu7.service" (health machine.config).units);
assert (health machine.config).userUnits == [ "hypridle.service" ];
# Optional XPS devices are reported, never required: a camera or haptics
# failure must not hold back or roll back an update. Thermal protection is required.
assert builtins.all (unit: builtins.elem unit (health xps).reportedUnits && !(builtins.elem unit (health xps).units))
  [ "xps-ipu7-abi.service" "v4l2-relayd-ipu7.service" "xps-ipu7-camera-init.service" "xps-haptic-touchpad.service" "intel_lpmd.service" ];
assert builtins.elem "thermald.service" (health xps).units;
assert (health machine.config).reportedUnits == [ ] && (health machine.config).reportedUserUnits == [ ];
# The ISO carries only the runtime-matched haptic helper, not the XPS camera,
# audio or power profile. A generic installed machine has no such service.
assert installer.systemd.services ? xps-haptic-touchpad;
assert !(generic.systemd.services ? xps-haptic-touchpad);
assert builtins.length installer.systemd.services.xps-haptic-touchpad.serviceConfig.ExecCondition == 1;
assert xps.systemd.services.xps-haptic-touchpad.serviceConfig.ExecCondition == [];
assert installer.environment.etc."cybexos/xps-haptic.conf".text == "INTENSITY=100\n";
assert xps.environment.etc."cybexos/xps-haptic.conf".text == "INTENSITY=100\n";
assert (health xps).userUnits == [ "hypridle.service" ];
assert (health xps).reportedUserUnits == [ "xps-speaker-tuning.service" ];
# Only the matched panel loses PSR, and with it LOBF before the login screen starts.
assert builtins.elem "xe.enable_psr=0" xpsPanel.boot.kernelParams && !(builtins.elem "xe.enable_psr=0" xps.boot.kernelParams);
assert xpsPanel.systemd.services ? xps-panel-link && !(xps.systemd.services ? xps-panel-link);
assert builtins.elem "display-manager.service" xpsPanel.systemd.services.xps-panel-link.before;
assert xps.systemd.services.xps-ipu7-abi.serviceConfig.Type == "oneshot";
assert xps.systemd.services.xps-ipu7-abi.serviceConfig.RemainAfterExit;
assert builtins.elem "xps-ipu7-abi.service" xps.systemd.services.v4l2-relayd-ipu7.requires;
assert builtins.elem "xps-ipu7-abi.service" xps.systemd.services.v4l2-relayd-ipu7.after;
# Free printing/scanning drivers, the SSH VPN plugin, typing booster and the
# screen-reader stack are generic; HP's unfree plugin and vpnc never are.
assert builtins.all (name: builtins.elem name (names generic.services.printing.drivers)) [ "gutenprint" "hplip" ];
assert builtins.elem "hplip" (names generic.hardware.sane.extraBackends);
assert builtins.all (p: !(p.meta.unfree or false)) (generic.services.printing.drivers ++ generic.hardware.sane.extraBackends);
assert builtins.elem "NetworkManager-ssh" (names generic.networking.networkmanager.plugins);
assert !(builtins.any (lib.hasInfix "vpnc") (names generic.networking.networkmanager.plugins));
assert builtins.elem "ibus-typing-booster" (names generic.i18n.inputMethod.ibus.engines);
assert generic.services.gnome.at-spi2-core.enable && generic.services.speechd.enable;
assert builtins.elem "orca" (names generic.environment.systemPackages);
# Thermal and active-idle daemons are exact-XPS hardware support only.
assert !generic.services.thermald.enable;
assert !(generic.systemd.services ? intel_lpmd);
assert !(builtins.elem "thermald.service" (health generic).units);
assert builtins.elem "thermald.service" (health xps).units;
assert builtins.all (unit: builtins.elem unit (health xps).reportedUnits)
  [ "intel_lpmd.service" "xps-ipu7-camera-init.service" ];
# Adaptive thermald (DPTF tables), PPD for profiles, and no rival profile manager.
assert xps.services.thermald.enable && xps.services.thermald.configFile == null;
assert xps.services.power-profiles-daemon.enable;
assert !xps.services.tlp.enable && !xps.services.auto-cpufreq.enable && !(xps.services.tuned.enable or false);
# LPMd uses Nixpkgs' prebuilt package and upstream unit. Its policies are Intel's
# except for Panther Lake's low-power mode (compared file by file in
# xps-power-ordering); a policy change restarts it. Nothing local tunes HFI or
# EPP. The D-Bus alias serves upstream's activation file.
assert lpmd != null && lpmd.drvPath == pkgs.intel-lpmd.drvPath;
assert lib.all (c: let policies = c.environment.etc."intel_lpmd".source; in
  policies.name == "cybexos-intel-lpmd-policies"
  && map (trigger: trigger.drvPath) c.systemd.services.intel_lpmd.restartTriggers == [ policies.drvPath ]) [ xps xps13 ];
assert builtins.elem lpmd xps.services.dbus.packages && xps.users.groups ? power;
assert lib.all (c: c.systemd.services.intel_lpmd.wantedBy == [ "graphical.target" ]) [ xps xps13 ];
assert xps.systemd.services.intel_lpmd.aliases == [ "org.freedesktop.intel_lpmd.service" ];
assert xps.systemd.services.intel_lpmd.serviceConfig == { };
# XPS 14/16: CVS must not autoload, or it takes the speaker amplifiers'
# speaker-ID line; the camera initializer loads it once they have all bound.
assert builtins.elem "intel_cvs" xps.boot.blacklistedKernelModules;
assert lib.hasInfix "amplifiers_bound" cameraInit.script && cameraInit.serviceConfig.TimeoutStartSec == 120;
# The XPS 13 has its own display quirks, the codec speaker path until Linux 7.4,
# no speaker voicing, no CVS blacklist and, on Wildcat Lake, no LPMd policy.
assert lib.all (p: builtins.elem p xps13.boot.kernelParams) [ "xe.enable_psr=1" "xe.enable_panel_replay=0" ];
assert !(builtins.elem "xe.enable_dpcd_backlight=1" xps13.boot.kernelParams);
assert lib.hasInfix "options snd_soc_sof_sdw quirk=1" xps13.boot.extraModprobeConfig
  == lib.versionOlder xps13.boot.kernelPackages.kernel.version "7.4";
assert builtins.elem "xe.enable_panel_replay=0" xps13Wcl.boot.kernelParams;
assert !(lib.any (lib.hasPrefix "xe.enable_psr") xps13Wcl.boot.kernelParams);
assert !(lib.hasInfix "snd_soc_sof_sdw" xps13Wcl.boot.extraModprobeConfig);
assert lib.all (c: !(c.environment.sessionVariables ? CYBEXOS_XPS_2026) && !(c.systemd.user.services ? xps-speaker-tuning)
  && !(builtins.elem "intel_cvs" c.boot.blacklistedKernelModules) && !(c.systemd.services ? xps-ipu7-camera-init)
  && c.services.thermald.enable) [ xps13 xps13Wcl ];
assert xps13.systemd.services ? intel_lpmd && !(xps13Wcl.systemd.services ? intel_lpmd);
assert lib.all (c: c.systemd.services.xps-haptic-touchpad.unitConfig.ConditionPathExistsGlob
  == "/sys/bus/i2c/devices/i2c-VEN_06CB:*") [ xps xps13 installer ];
# The ZBook Ultra G1a runs on stock drivers; only PMF Smart PC is off by default.
assert lib.hasInfix "options amd_pmf smart_pc_support=0" zbook.boot.extraModprobeConfig;
assert !(lib.hasInfix "amd_pmf" zbookSmartPc.boot.extraModprobeConfig);
assert !(lib.hasInfix "amd_pmf" generic.boot.extraModprobeConfig);
assert !(zbook.systemd.services ? xps-haptic-touchpad) && !zbook.services.thermald.enable;
# Translated DMA for the XPS's DRAM-less SSD host memory buffer; XPS only.
assert lib.all (c: builtins.elem "intel_iommu=on" c.boot.kernelParams) [ xps xps13 xps13Wcl ];
assert lib.all (c: !(builtins.elem "intel_iommu=on" c.boot.kernelParams)) [ generic zbook installer ];
# The XPS 13 reports neither the XPS 14/16 haptic touchpad nor their speaker voicing.
assert lib.all (c: !(builtins.elem "xps-haptic-touchpad.service" (health c).reportedUnits)
  && (health c).reportedUserUnits == [ ]) [ xps13 xps13Wcl zbook ];
# The configured laptop profile, for cybex doctor.
assert lib.all ({ c, value }: builtins.fromJSON c.environment.etc."cybexos/hardware-profile.json".text == value) [
  { c = generic; value = { schema = 1; xps = null; zbookUltraG1a = false; }; }
  { c = xps13; value = { schema = 1; xps = "0E54"; zbookUltraG1a = false; }; }
  { c = zbook; value = { schema = 1; xps = null; zbookUltraG1a = true; }; }
];
# Microphone-mute lights follow the default microphone wherever a laptop has one.
assert generic.systemd.user.services.micmute-led.unitConfig.ConditionPathExistsGlob == "/sys/class/leds/*::micmute";
assert builtins.elem "hyprland-session.target" generic.systemd.user.services.micmute-led.wantedBy;
assert lib.hasSuffix "/bin/cybexos-micmute-led" generic.systemd.user.services.micmute-led.serviceConfig.ExecStart;
assert !(installer.systemd.user.services ? micmute-led);
# Every installed machine gets the regulatory database (6 GHz, full 5 GHz).
assert lib.all (c: c.hardware.wirelessRegulatoryDatabase) [ generic xps zbook ];
# The processed camera keeps the previous exact sensor, orientation and format.
assert relay.input.pipeline == "icamerasrc device-name=ov08x40-uf sharpness=80 ev=-1 saturation=10 ! videoflip method=rotate-180";
assert relay.input.format == "NV12" && relay.output.format == "NV12";
assert relay.input.width == 1920 && relay.input.height == 1080 && relay.input.framerate == 30;
assert lib.hasInfix "enable-last-sample=false" relayUnit.script;
# CVS owns the sensor power path first; only alias autoload is blocked.
assert builtins.elem "ov08x40" xps.boot.blacklistedKernelModules;
assert lib.hasInfix "softdep ov08x40 pre: intel_cvs" xps.boot.extraModprobeConfig;
assert builtins.all (unit: builtins.elem unit relayUnit.requires && builtins.elem unit relayUnit.after)
  [ "xps-ipu7-abi.service" "xps-ipu7-camera-init.service" ];
assert relayUnit.partOf == [ "xps-ipu7-camera-init.service" ];
assert builtins.elem "xps-ipu7-abi.service" cameraInit.requires && builtins.elem "v4l2-relayd-ipu7.service" cameraInit.before;
assert cameraInit.serviceConfig.Type == "oneshot" && cameraInit.serviceConfig.RemainAfterExit;
# Sleep stops only userspace, then a delayed restore re-runs CVS-first init.
assert cameraSleep.wantedBy == [ "sleep.target" ] && cameraSleep.before == [ "sleep.target" ];
assert cameraSleep.unitConfig.StopWhenUnneeded && cameraSleep.serviceConfig.RemainAfterExit;
assert lib.hasInfix "stop xps-ipu7-camera-resume.service v4l2-relayd-ipu7.service" cameraSleep.serviceConfig.ExecStart;
assert lib.hasInfix "restart xps-ipu7-camera-init.service" xps.systemd.services.xps-ipu7-camera-resume.script;
# 71-* must precede systemd's 73-seat-late uaccess; 99-local.rules is too late.
assert builtins.elem "xps-ipu7-udev-rules" (names xps.services.udev.packages);
assert !(lib.hasInfix "IPU7 ISYS" xps.services.udev.extraRules);
pkgs.writeText "cybexos-shared-installation-contract.json" (builtins.toJSON live)
