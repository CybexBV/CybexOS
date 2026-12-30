# Boots the installed boot loader in OVMF. The disk is installed through
# installBootLoader inside nixos-enter, as nixos-install does, onto an ESP of
# the installer's size. Generations are real system profiles and the updater's
# own boot selection runs between real reboots. The screen shows the product's
# boot: the instrumentation's console level and serial console, which would
# switch Plymouth to its text view, are kept off it. This is VM qualification
# of the boot menu, quiet boot, trial selection and the unfinished-start
# notice, not of physical firmware.
{ pkgs, module }:
pkgs.testers.runNixOSTest {
  name = "cybexos-boot";
  # A hang fails here, not after the driver's hour (and its retry): about
  # three times this test's run in the full check, at least 10 minutes.
  globalTimeout = 900;
  # Reads the notice GRUB draws after a start that did not finish.
  enableOCR = true;
  nodes.machine = { config, lib, pkgs, modulesPath, ... }:
    let
      diskImage = import "${modulesPath}/../lib/make-disk-image.nix" {
        inherit config lib pkgs;
        format = "qcow2";
        partitionTableType = "efi";
        bootSize = "${toString config.cybexos.installation.espGiB}G";
        touchEFIVars = true;
        installBootLoader = true;
        copyChannel = false;
      };
    in {
      imports = [ module ];
      cybexos = {
        enable = true;
        primaryUser = "tester";
        features = { proprietary = false; steam = false; docker = false; };
        # Keep the full NVIDIA-capable ~1.46 GB initrd so GRUB's boot path is
        # tested under real hardware initrd size.
        hardware.earlyNouveau = true;
      };
      networking.hostName = "machine";
      users.users.tester.initialPassword = "qualification-only";
      boot.consoleLogLevel = lib.mkForce 0;
      boot.kernelParams = [ "plymouth.ignore-serial-consoles" ];
      environment.etc."cybexos-boot-test".text = lib.mkDefault "previous";
      # The candidate is a separate system; this generation's own menu entries
      # therefore form a nested submenu, as a personal specialisation would.
      specialisation.candidate.configuration.environment.etc."cybexos-boot-test".text = "candidate";
      system.build.diskImage = diskImage;
      virtualisation = {
        directBoot.enable = false;
        useEFIBoot = true;
        efi.variables = "${diskImage}/efi-vars.fd";
        useDefaultFilesystems = false;
        bootPartition = null;
        fileSystems = {
          "/" = { device = "/dev/vda2"; fsType = "ext4"; };
          "/boot" = { device = "/dev/vda1"; fsType = "vfat"; noCheck = true; };
        };
        # GRUB loads this NVIDIA-capable 1.46 GB initrd in a 4 GiB guest
        # (docs/measurements/installed-boot-menu-2026-10-25.md).
        memorySize = 4096;
        cores = 4;
        graphics = true;
        # Ignore host QEMU configuration, as the installation harness does.
        qemu.options = [ "-no-user-config" ];
      };
      system.stateVersion = "26.05";
    };
  testScript = { nodes, ... }:
    let
      node = nodes.machine;
      trial = "${node.cybexos.updaterPackage}/bin/cybexos-boot-trial";
      grub = pkgs.grub2_efi;
    in ''
      import os
      import subprocess
      import tempfile
      import time

      disk = tempfile.NamedTemporaryFile(suffix=".qcow2")
      subprocess.run(["${node.virtualisation.qemu.package}/bin/qemu-img", "create", "-f", "qcow2",
                      "-b", "${node.system.build.diskImage}/nixos.qcow2", "-F", "qcow2", disk.name], check=True)
      os.environ["NIX_DISK_IMAGE"] = disk.name
      previous = "${node.system.build.toplevel}"
      version = "${node.cybexos.release.version}"
      def boot(screenshots=0):
          machine.start()
          for index in range(screenshots):
              time.sleep(1)
              machine.screenshot(f"boot-menu-{index:02d}")
          machine.wait_for_unit("multi-user.target")
          # GRUB marked this start; the system clears the mark once it is up.
          machine.wait_for_unit("cybexos-boot-started.service")
          machine.succeed("journalctl -b -u cybexos-boot-started.service | grep -q 'cleared GRUB'")
          assert "cybexos_boot" not in environment(), environment()

      def reboot(screenshots=0):
          machine.shutdown()
          boot(screenshots)

      def booted():
          return machine.succeed("readlink -f /run/booted-system").strip()

      def environment():
          listed = machine.succeed("${grub}/bin/grub-editenv /boot/grub/grubenv list")
          return dict(line.split("=", 1) for line in listed.splitlines())

      def selection(system):
          return "cybexos-generations>cybexos-system-" + system[len("/nix/store/"):][:32]

      boot()
      assert booted() == previous
      candidate = machine.succeed(f"readlink -f {previous}/specialisation/candidate").strip()

      with subtest("menu has the installer theme and identifies exact systems"):
          machine.succeed("cmp /boot/theme/theme.txt ${node.cybexos.bootTheme}/theme.txt")
          machine.succeed("cmp /boot/theme/logo.png ${node.cybexos.bootTheme}/logo.png")
          machine.succeed("grep -q '^ *set theme=.*/theme/theme.txt$' /boot/grub/grub.cfg")
          machine.succeed("grep -q \"^submenu 'Earlier versions  ›' --class history --class submenu --id cybexos-generations {$\" /boot/grub/grub.cfg")
          machine.fail("grep -E '^ *(menuentry|submenu) .(NixOS|Cybex OS - )' /boot/grub/grub.cfg")
          # The newest system and its specialisations name the Cybex OS version.
          machine.succeed(f"grep -q \"^menuentry 'Cybex OS {version}' --class cybexos \" /boot/grub/grub.cfg")
          machine.succeed(f"grep -q \"^menuentry 'Cybex OS {version}  ·  candidate' --class cybexos \" /boot/grub/grub.cfg")
          machine.succeed(f"grep -qE \"^submenu 'Cybex OS {version}  ·  [0-9]+ [A-Z][a-z]{{2}}, [0-9]{{2}}:[0-9]{{2}}  ›' --class cybexos \" /boot/grub/grub.cfg")
          machine.succeed("grep -q \"^menuentry 'Shut down' --class power {$\" /boot/grub/grub.cfg")
          # Two systems (the newest and its candidate), the generations,
          # firmware settings and shut down; one generation of two systems.
          machine.succeed("grep -qx 'set theme=.*/theme/startup-5.txt' /boot/grub/grub.cfg")
          machine.succeed("grep -qx '  set theme=.*/theme/notice-5.txt' /boot/grub/grub.cfg")
          machine.succeed("grep -qx '  set theme=.*/theme/earlier-1.txt' /boot/grub/grub.cfg")
          machine.succeed("grep -qx '  set theme=.*/theme/earlier-2.txt' /boot/grub/grub.cfg")
          machine.succeed("test -s /boot/theme/notice-5.txt && test -s /boot/theme/icons/cybexos.png && test -s /boot/theme/entries.pf2")
          machine.succeed("grep -q '^ *set timeout_style=hidden$' /boot/grub/grub.cfg && grep -q '^ *set timeout=1$' /boot/grub/grub.cfg")
          machine.succeed("${grub}/bin/grub-script-check /boot/grub/grub.cfg")
          machine.succeed("cmp /boot/EFI/CybexOS/grubx64.efi /boot/EFI/BOOT/BOOTX64.EFI")
          # The firmware booted its own entry, named for Cybex OS, not NixOS.
          machine.succeed("efibootmgr | grep -q \"^Boot$(efibootmgr | sed -n 's/^BootCurrent: //p')\\* CybexOS\"")
          machine.fail("efibootmgr | grep -qi nixos")
          machine.succeed("test \"$(jq -r .loader /etc/cybexos/boot.json)\" = grub")

      with subtest("boot is quiet"):
          cmdline = machine.succeed("cat /proc/cmdline").split()
          assert "quiet" in cmdline and "udev.log_level=3" in cmdline, cmdline
          assert [p for p in cmdline if p.startswith("loglevel=")] == ["loglevel=0"], cmdline
          assert cmdline.index("quiet") < cmdline.index("loglevel=0"), cmdline
          assert {"systemd.show_status=false", "rd.systemd.show_status=false", "rd.udev.log_level=3"} <= set(cmdline), cmdline
          assert machine.succeed("cut -f1 /proc/sys/kernel/printk").strip() == "0"
          machine.succeed("grep -q \"background_color '${node.cybexos.bootTheme.background}'\" /boot/grub/grub.cfg")

      # A newer generation with the floating top-level entry, like profile().
      machine.succeed(f"nix-env -p /nix/var/nix/profiles/system --set {candidate}")
      machine.succeed(f"{candidate}/bin/switch-to-configuration boot")
      machine.succeed(f"grep -qF 'if [ \"''${{default}}\" = \"{selection(candidate)}\" ]; then' /boot/grub/grub.cfg")

      with subtest("a persistent selection outranks the newest generation"):
          machine.succeed(f"${trial} --restore {previous}")
          assert environment()["saved_entry"].startswith("cybexos-generations>cybexos-group-"), environment()
          reboot()
          assert booted() == previous

      with subtest("a trial boots once, then the previous default returns"):
          machine.succeed(f"${trial} {candidate} {previous}")
          armed = environment()
          assert armed["next_entry"] == selection(candidate), armed
          reboot()
          assert booted() == candidate
          machine.succeed("test \"$(cat /etc/cybexos-boot-test)\" = candidate")
          consumed = environment()
          assert consumed["next_entry"] == "" and consumed["saved_entry"] == armed["saved_entry"], (armed, consumed)
          reboot()
          assert booted() == previous

      with subtest("a start that did not finish opens the menu with a notice"):
          machine.succeed("${grub}/bin/grub-editenv /boot/grub/grubenv set cybexos_boot=pending")
          machine.shutdown()
          machine.start()
          # GRUB shows the menu a second or two after the firmware; OCR may
          # take longer than its 30 s countdown, after which it boots anyway.
          time.sleep(6)
          machine.screenshot("unfinished-start-notice")
          machine.wait_for_text("didn.t finish")
          # The pinned default lies inside Earlier versions, which is therefore
          # highlighted; Enter would open it. The countdown starts the default.
          machine.wait_for_unit("multi-user.target")
          assert booted() == previous
          machine.wait_for_unit("cybexos-boot-started.service")
          assert "cybexos_boot" not in environment(), environment()

      with subtest("commit makes the trial the default"):
          machine.succeed(f"${trial} --commit {candidate}")
          # The menu, kernel loading, splash and login screen.
          reboot(screenshots=30)
          assert booted() == candidate
          machine.succeed(f"${trial} {previous} {candidate}")
          machine.succeed("${trial} --disarm")
          assert environment() == {"saved_entry": selection(candidate)}, environment()

      machine.shutdown()
    '';
}
