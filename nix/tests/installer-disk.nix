# The installer's disk commands against real USB disks and a real kernel. Two
# disks have the same serial number, model and size, as behind many USB
# bridges. One replaces the other after it was shown, after the last check and
# between two commands: the installer must never write to the second.
{ pkgs }:
let
  fixture = pkgs.writeText "installer-disk-fixture.py" ''
    import contextlib, importlib.machinery, importlib.util, subprocess, sys, tempfile, time
    from pathlib import Path
    from unittest.mock import MagicMock
    loader = importlib.machinery.SourceFileLoader('installer', '${../../installer/cybexos-install}')
    spec = importlib.util.spec_from_loader(loader.name, loader)
    installer = importlib.util.module_from_spec(spec)
    loader.exec_module(installer)

    class Stop(Exception):
        """The disk is ready; the rest of the installation needs a real medium."""

    # Only what an installation asks of the medium, the firmware and the network is made up.
    for name, value in {'check_platform': None, 'detect': {'camera': False}, 'validate_hardware': None, 'support_lines': [],
                        'known_timezone': True, 'ensure_network': None, 'vendor_nixpkgs': {}, 'arch_same_state': {},
                        'layout': {'minimumDiskGiB': 2, 'espGiB': 1}, 'arch_target_conf': ''', 'arch_software': ([], []),
                        'arch_package_mirror': 'https://mirror.test'}.items():
        setattr(installer, name, MagicMock(return_value=value))
    for name in ('arch_hardware_check', 'arch_manifest', 'arch_channel_binding', 'arch_version', 'arch_machine', 'software_catalogue',
                 'software_directory', 'arch_system_packages', 'arch_packages', 'arch_check_repo_access'):
        setattr(installer, name, MagicMock())

    def disk():
        return next(disk for disk in installer.disks() if disk['path'] == '/dev/sda')

    def plan(base):
        return {'disk': '/dev/sda', 'serial': installer.disk_identity(disk()), 'hostname': 'machine', 'username': 'tester',
                'timezone': 'UTC', 'locale': 'en_US.UTF-8', 'keyboard': 'us', 'encrypted': True, 'autoLogin': True,
                'nvidiaOpen': True, **({'base': 'arch'} if base == 'arch' else {})}

    def swap(point):
        """The test puts the other disk in the place of this one now."""
        Path('/run/swap').write_text(point)
        while Path('/run/swap').exists():
            time.sleep(0.1)

    def install(base, swap_at=""):
        real = installer.Runner(installer.INSTALL_LOG)
        ran = []
        def run(*command, **options):
            command = tuple(map(str, command))
            if command[0] == 'openssl':
                print(subprocess.check_output(['lsblk', '-o', 'NAME,FSTYPE,LABEL,MOUNTPOINTS', '/dev/sda'], text=True))
                raise Stop()
            ran.append(command[0])
            output = real(*command, **options)
            if swap_at == command[0]:
                swap(swap_at)
            return output
        if swap_at == 'last-check':
            installer.begin_writing = lambda _plan: swap(swap_at)
        try:
            if base == 'arch':
                bootstrap = Path(tempfile.mkdtemp())
                (bootstrap / 'etc/pacman.d').mkdir(parents=True)
                installer.arch_prepare = MagicMock(return_value=bootstrap)
                installer.install_arch(plan(base), {'password': 'private-password-123'}, run, channel='stable',
                                       workspace=Path(tempfile.mkdtemp()) / 'workspace')
            else:
                installer.install(plan(base), {'password': 'private-password-123'}, 'path:/source', 'revision', 'nar', run, channel='stable')
        except Stop:
            assert not swap_at, 'the installation went on after the disk was replaced'
        except installer.Failure as error:
            assert swap_at and 'removed or replaced' in str(error) and error.code == 'disk', repr(error)
            print('refused after', ran, error)
            assert ran == {'last-check': [], 'udevadm': ['sgdisk', 'sgdisk', 'blockdev', 'udevadm']}[swap_at], ran

    scenario, *rest = sys.argv[1:]
    if scenario == 'install':
        install(*rest)
    else:  # Replaced after the list was shown: everything a person sees of it is the same.
        shown = disk()
        installer.SHOWN['/dev/sda'] = installer.disk_contents(shown)
        installer.HeldDisk(plan('nixos')).__exit__()
        swap('list')
        now = disk()
        for key in ('path', 'serial', 'model', 'size'):
            assert shown[key] == now[key], (key, shown[key], now[key])
        assert installer.disk_identity(shown) == installer.disk_identity(now) != "", now
        assert installer.disk_device(shown) != installer.disk_device(now), now
        try:
            installer.HeldDisk(plan('nixos'))
        except installer.Failure as error:
            assert 'changed since it was shown' in str(error), error
            print('refused:', error)
        else:
            raise SystemExit('another disk passed as the one that was shown')
  '';
in pkgs.testers.runNixOSTest {
  name = "cybexos-installer-disk";
  # A hang fails here, not after the driver's hour (and its retry): about
  # three times this test's run in the full check, at least 10 minutes.
  globalTimeout = 600;
  nodes.machine = {
    environment.systemPackages = with pkgs; [ python3 gptfdisk dosfstools cryptsetup e2fsprogs btrfs-progs util-linux ];
    environment.variables.PYTHONPATH = "${../../lifecycle}";
    boot.supportedFilesystems = [ "btrfs" "vfat" ];
    systemd.tmpfiles.rules = [ "L+ /usr/share/cybexos/hardware/profiles.json - - - - ${../../arch/hardware/profiles.json}" ];
    virtualisation = { memorySize = 2048; cores = 2; qemu.options = [ "-no-user-config" "-device qemu-xhci,id=usb" ]; };
    system.stateVersion = "26.05";
  };
  testScript = ''
    from pathlib import Path

    images: dict[str, Path] = {}
    count = 0

    def attach():
        """A blank USB disk. Every one says that it is the same."""
        global count
        count += 1
        name = f"disk{count}"
        images[name] = Path(machine.state_dir) / f"{name}.img"
        with images[name].open("wb") as image:
            image.truncate(4 * 1024**3)
        machine.log(machine.send_monitor_command(f"drive_add 0 if=none,id={name},format=raw,file={images[name]}"))
        machine.log(machine.send_monitor_command(f"device_add usb-storage,id=usb-{name},drive={name},serial=SAME-SERIAL,bus=usb.0"))
        return name

    def detach(name):
        machine.log(machine.send_monitor_command(f"device_del usb-{name}"))

    def shown():
        machine.wait_until_succeeds("udevadm settle; lsblk -dno SERIAL /dev/sd? | grep -q SAME-SERIAL")

    def written(name):
        return images[name].stat().st_blocks > 0

    def start(arguments):
        machine.succeed(f"rm -f /run/result; systemd-run --unit=fixture --collect --setenv=PYTHONPATH=$PYTHONPATH --setenv=PATH=$PATH "
                        f"sh -c 'python3 -B ${fixture} {arguments} > /run/output 2>&1; echo $? > /run/result'")

    def finish():
        machine.wait_for_file("/run/result")
        output = machine.succeed("cat /run/output")
        machine.log(output)
        assert machine.succeed("cat /run/result").strip() == "0", output
        machine.wait_until_fails("systemctl is-active fixture")

    machine.wait_for_unit("multi-user.target")

    for base, layout in (("nixos", ("vfat", "crypto_LUKS", "ext4")), ("arch", ("vfat", "crypto_LUKS", "btrfs"))):
        with subtest(f"every command of {base} runs on the disk it holds"):
            disk = attach()
            shown()
            start(f"install {base}")
            finish()
            assert written(disk)
            output = machine.succeed("cat /run/output")
            for filesystem in layout:
                assert filesystem in output, output
            # Everything the installer opened on the disk is closed again.
            machine.succeed("! ls /dev/mapper/cybexos-install-root && ! grep /dev/sda /proc/mounts")
            detach(disk)
            machine.wait_until_fails("test -e /dev/sda")

    with subtest("another disk with the same serial number, model, size and path is not the one that was shown"):
        first = attach()
        shown()
        start("list")
        machine.wait_for_file("/run/swap")
        detach(first)
        machine.wait_until_fails("test -e /dev/sda")
        second = attach()
        shown()
        machine.succeed("test -b /dev/sda && rm /run/swap")
        finish()
        assert not written(second)
        detach(second)
        machine.wait_until_fails("test -e /dev/sda")

    for base in ("nixos", "arch"):
        for point in ("last-check", "udevadm"):
            with subtest(f"{base}: a disk replaced at '{point}' gets no further command, and neither does the other"):
                first = attach()
                shown()
                start(f"install {base} {point}")
                machine.wait_for_file("/run/swap")
                detach(first)
                machine.wait_until_fails("test -e /dev/sda")
                second = attach()
                shown()
                machine.log(machine.succeed("lsblk -o PATH,SERIAL,SIZE,DISK-SEQ; rm /run/swap"))
                finish()
                assert not written(second), "the installer wrote to a disk nobody chose"
                detach(second)
                machine.wait_until_fails("ls /dev/sd?")
  '';
}
