# The installer's disk commands against real USB disks and a real kernel. Two
# disks have the same serial number, model and size, as behind many USB
# bridges. One takes the place of the other after it was looked at, after the
# last check and between two commands; a drive bay swaps what is behind it
# without a word; a card is swapped in its reader. The installer must never
# prepare the second one.
{ pkgs }:
let
  fixture = pkgs.writeText "installer-disk-fixture.py" ''
    import argparse, importlib.machinery, importlib.util, json, os, subprocess, sys, tempfile, threading, time, traceback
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
                        'known_timezone': True, 'vendor_nixpkgs': {}, 'arch_same_state': {},
                        'resolve_source': ('path:/source', 'revision', 'nar', 'stable', 'TEST'),
                        'layout': {'minimumDiskGiB': 2, 'espGiB': 1}, 'arch_target_conf': ''', 'arch_software': ([], []),
                        'arch_package_mirror': 'https://mirror.test'}.items():
        setattr(installer, name, MagicMock(return_value=value))
    for name in ('arch_hardware_check', 'arch_manifest', 'arch_channel_binding', 'arch_version', 'arch_machine', 'software_catalogue',
                 'software_directory', 'arch_system_packages', 'arch_packages', 'arch_check_repo_access'):
        setattr(installer, name, MagicMock())
    bootstrap = Path(tempfile.mkdtemp())
    (bootstrap / 'etc/pacman.d').mkdir(parents=True)
    installer.arch_prepare = MagicMock(return_value=bootstrap)

    TARGET = os.environ.get('TARGET', '/dev/sda')

    def disk():
        return next(disk for disk in installer.disks() if disk['path'] == TARGET)

    refuse = installer.HeldDisk.refuse
    def explained(held):
        """Say what the installer saw, for when it stops where nothing was swapped."""
        traceback.print_stack(limit=4)
        traceback.print_exc()
        print('held', held.path, held.number, held.sequence)
        print(subprocess.run(['lsblk', '-o', 'PATH,MAJ:MIN,SIZE,TYPE,DISK-SEQ', held.path], capture_output=True, text=True).stdout)
        refuse(held)
    installer.HeldDisk.refuse = explained

    def swap(point, wanted):
        """The test puts the other disk in the place of this one now, once."""
        if point == wanted and not Path('/run/swapped').exists():
            Path('/run/swapped').touch()
            Path('/run/swap').write_text(point)
            while Path('/run/swap').exists():
                time.sleep(0.05)

    # Where the disk is swapped: what ran on it by then, and what stops the rest.
    REMOVED, CHANGED = 'The disk was removed or replaced', 'changed since it was shown'
    POINTS = {'download': ([], CHANGED), 'silent': ([], CHANGED), 'last-check': ([], REMOVED), 'first-command': (['sgdisk'], REMOVED),
              'udevadm': (['sgdisk', 'sgdisk', 'blockdev', 'udevadm'], REMOVED)}

    def install(base, point=""):
        """An automated installation, by the installer's own way in."""
        real, ran = installer.Runner(installer.INSTALL_LOG), []
        def run(*command, **options):
            command = tuple(map(str, command))
            if command[0] == 'openssl':
                print(subprocess.check_output(['lsblk', '-o', 'NAME,FSTYPE,LABEL,MOUNTPOINTS', TARGET], text=True))
                raise Stop()
            if command[0] == 'blockdev' and 'BUSY' in os.environ and 'blockdev' not in ran:
                # As udev does, longer: it looks into the new partitions for what the system before left there.
                threading.Timer(2, os.close, [os.open(TARGET + ('p1' if TARGET[-1].isdigit() else '1'), os.O_RDONLY)]).start()
            if not ran:
                swap('first-command', point)  # After the check, before the command opens the disk itself.
            ran.append(command[0])
            output = real(*command, **options)
            swap(command[0], point)
            return output
        installer.ensure_network = lambda *_rest, **_named: swap('download', point) or swap('silent', point)
        begin = installer.begin_writing
        installer.begin_writing = lambda plan: begin(plan) or swap('last-check', point)
        plan = {'disk': TARGET, 'serial': installer.disk_identity(disk()), 'hostname': 'machine', 'username': 'tester',
                'timezone': 'UTC', 'locale': 'en_US.UTF-8', 'keyboard': 'us', 'encrypted': True, 'autoLogin': True, 'nvidiaOpen': True}
        Path('/run/plan.json').write_text(json.dumps(plan))
        read, write = os.pipe()
        os.write(write, b'{"password": "private-password-123"}')
        os.close(write)
        try:
            installer.run_installation(argparse.Namespace(plan_file=Path('/run/plan.json'), secrets_fd=read, base=base, serial_console=False), run)
        except Stop:
            assert not point, f'the installation went on after the disk was replaced at {point}'
        except installer.Failure as error:
            expected, reason = POINTS[point] if point else (None, 'nothing')
            print('refused after', ran, error)
            assert reason in str(error) and error.code == 'disk', repr(error)
            assert ran == expected, ran

    def look():
        """The list once, and how often it had to be read for that."""
        real, reads = installer.disks, []
        installer.disks = lambda: reads.append(1) or real()
        try:
            installer.look_at_disks()
        finally:
            installer.disks = real
        assert installer.PROBED['/dev/sda'] is not None, 'the disk could not be read'
        return len(reads)

    scenario, *rest = sys.argv[1:]
    if scenario == 'install':
        install(*rest)
    elif scenario == 'formats':
        # What the installer reads from a disk is what udev noted of it, whatever is on it. If the two spoke of the
        # same disk differently, every list would be read twice, and that is all that happens: compare the readings.
        def tool(*command, **options):
            subprocess.run(command, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, **options)
        makers = {'vfat': ('mkfs.vfat', '-n', 'EFI'), 'ext4': ('mkfs.ext4', '-F', '-L', 'Big data'), 'btrfs': ('mkfs.btrfs', '-f'),
                  'xfs': ('mkfs.xfs', '-f'), 'ntfs': ('mkfs.ntfs', '-Q', '-L', 'Windows ü'), 'exfat': ('mkfs.exfat',),
                  'swap': ('mkswap',), 'LVM2_member': ('pvcreate', '-ffy'),
                  'crypto_LUKS': ('cryptsetup', 'luksFormat', '--batch-mode', '--pbkdf', 'pbkdf2', '--pbkdf-force-iterations', '1000', '--key-file', '-')}
        def filled(table):
            for number, (kind, command) in enumerate(makers.items(), 1):
                tool(*command, f'/dev/sda{number}', input=b'secret' if kind == 'crypto_LUKS' else None)
        def gpt():
            tool('sgdisk', '--zap-all', '/dev/sda')
            tool('sgdisk', *(part for number in range(1, len(makers) + 1) for part in ('-n', f'{number}:0:+400M')), '/dev/sda')
            tool('udevadm', 'settle')
            filled('gpt')
        def mbr():
            tool('sgdisk', '--zap-all', '/dev/sda')
            tool('sfdisk', '--wipe', 'always', '/dev/sda', input=b'label: dos\n,1G,7\n,1G,83\n,,5\n,500M,83\n')
            tool('udevadm', 'settle')
            tool(*makers['ntfs'], '/dev/sda1')
            tool(*makers['ext4'], '/dev/sda5')
        def whole():
            tool('sgdisk', '--zap-all', '/dev/sda')
            tool('wipefs', '--all', '/dev/sda')
            tool(*makers['ext4'], '/dev/sda')
        def blank():
            tool('wipefs', '--all', '/dev/sda')
        for prepare in (gpt, mbr, whole, blank):
            prepare()
            tool('udevadm', 'settle')
            reads = look()
            kinds = [node.get('fstype') for node in (disk(), *disk().get('children', []))]
            print(prepare.__name__, 'read', reads, 'times:', kinds)
            assert reads == 1, 'the disk and udev do not agree: ' + repr((installer.SHOWN, installer.PROBED))
            assert prepare is not gpt or set(makers) <= set(kinds), kinds
            descriptor = os.open('/dev/sda', os.O_RDONLY)
            assert installer.probe_disk(descriptor, disk()) == installer.PROBED['/dev/sda'], 'two readings differ'
            os.close(descriptor)
    elif scenario == 'outdated':  # Swapped without a word before the list: it still tells what is there now.
        before = disk()
        swap('silent', 'silent')
        assert disk()['ptuuid'] == before['ptuuid'], 'udev noticed by itself: this proves nothing'
        assert look() == 2
        after = disk()
        print(before['ptuuid'], after['ptuuid'])
        assert after['ptuuid'] != before['ptuuid'] and after['children'][0]['label'] == 'second', after
    else:  # Replaced after the list was shown: everything a person sees of it is the same.
        look()
        shown = disk()
        swap('list', 'list')
        now = disk()
        for key in ('path', 'serial', 'model', 'size'):
            assert shown[key] == now[key], (key, shown[key], now[key])
        plan = {'disk': '/dev/sda', 'serial': installer.disk_identity(now)}
        assert installer.disk_identity(shown) == installer.disk_identity(now) != "", now
        assert installer.disk_device(shown) != installer.disk_device(now), now
        try:
            installer.HeldDisk(plan)
        except installer.Failure as error:
            assert CHANGED in str(error), error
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
    environment.systemPackages = with pkgs; [
      python3 gptfdisk dosfstools cryptsetup e2fsprogs btrfs-progs util-linux xfsprogs ntfs3g exfatprogs lvm2
    ];
    environment.variables.PYTHONPATH = "${../../lifecycle}";
    boot.supportedFilesystems = [ "btrfs" "vfat" ];
    systemd.tmpfiles.rules = [ "L+ /usr/share/cybexos/hardware/profiles.json - - - - ${../../arch/hardware/profiles.json}" ];
    virtualisation = { memorySize = 2048; cores = 2; qemu.options = [
      "-no-user-config" "-device qemu-xhci,id=usb"
      # Built-in storage of many small laptops; the test makes the file before the machine starts. QEMU's card
      # gets stuck on large writes from a controller of version 3.
      "-drive if=none,id=emmc,format=raw,file=emmc.img" "-device sdhci-pci,sd-spec-version=2" "-device emmc,drive=emmc"
    ]; };
    system.stateVersion = "26.05";
  };
  testScript = ''
    from pathlib import Path

    images: dict[str, Path] = {}
    count = 0

    def image(name=None):
        """A blank disk's contents."""
        global count
        count += 1
        name = name or f"disk{count}"
        images[name] = Path(machine.state_dir) / f"{name}.img"
        with images[name].open("wb") as file:
            file.truncate(4 * 1024**3)
        return name

    def copy_contents(source, target):
        """Both partition tables and the one small partition: the rest of the disk is empty."""
        with images[source].open("rb") as old, images[target].open("r+b") as new:
            for start, size in ((0, 110 * 1024**2), (4 * 1024**3 - 1024**2, 1024**2)):
                old.seek(start)
                new.seek(start)
                new.write(old.read(size))

    def attach(name=None, removable="off"):
        """A USB disk. Every one says that it is the same."""
        name = name or image()
        machine.log(machine.send_monitor_command(f"drive_add 0 if=none,id={name},format=raw,file={images[name]}"))
        machine.log(machine.send_monitor_command(
            f"device_add usb-storage,id=usb-{name},drive={name},serial=SAME-SERIAL,removable={removable},bus=usb.0"))
        machine.wait_until_succeeds("udevadm settle; lsblk -dno SERIAL /dev/sd? | grep -q SAME-SERIAL")
        return name

    def detach(name):
        machine.log(machine.send_monitor_command(f"device_del usb-{name}"))
        machine.wait_until_fails("test -e /dev/sda")

    def written(name):
        return images[name].stat().st_blocks > 0

    def start(arguments, target="/dev/sda", busy=False):
        machine.succeed("rm -f /run/result /run/swap /run/swapped; "
                        "systemd-run --unit=fixture --collect --setenv=PYTHONPATH=$PYTHONPATH --setenv=PATH=$PATH "
                        f"--setenv=TARGET={target} {'--setenv=BUSY=1' if busy else ""} "
                        f"sh -c 'python3 -B ${fixture} {arguments} > /run/output 2>&1; echo $? > /run/result'")

    def finish():
        machine.wait_for_file("/run/result")
        output = machine.succeed("cat /run/output")
        machine.log(output)
        assert machine.succeed("cat /run/result").strip() == "0", output
        machine.wait_until_fails("systemctl is-active fixture")
        return output

    def two_contents():
        """One disk with a filesystem on it, and what it holds after a bay swapped it for another."""
        name = attach()
        for label in ("second", "first"):
            machine.succeed("sgdisk --zap-all /dev/sda; sgdisk -n 1:0:+100M /dev/sda; udevadm settle; "
                            f"mkfs.ext4 -F -q -L {label} /dev/sda1; sync; udevadm settle")
            if label == "second":
                copy_contents(name, image(f"{name}-second"))
        return name

    def swap_contents(name):
        """The same drive, another disk behind it: no event, only other bytes."""
        copy_contents(f"{name}-second", name)

    image("emmc")
    machine.wait_for_unit("multi-user.target")

    for base, busy in (("nixos", False), ("arch", True), ("nixos", True)):
        with subtest(f"{base} on eMMC storage, " + ("while the system before it is still looked at" if busy else "blank")):
            machine.wait_for_file("/dev/mmcblk0")
            start(f"install {base}", "/dev/mmcblk0", busy)
            finish()
            machine.succeed("! ls /dev/mapper/cybexos-install-root && ! grep /dev/mmcblk0 /proc/mounts")

    with subtest("what is read from a disk itself is what udev says of it"):
        disk = attach()
        start("formats")
        finish()
        detach(disk)

    for base, layout in (("nixos", ("vfat", "crypto_LUKS", "ext4")), ("arch", ("vfat", "crypto_LUKS", "btrfs"))):
        with subtest(f"every command of {base} runs on the disk it holds"):
            disk = attach()
            start(f"install {base}")
            output = finish()
            assert written(disk)
            for filesystem in layout:
                assert filesystem in output, output
            # Everything the installer opened on the disk is closed again.
            machine.succeed("! ls /dev/mapper/cybexos-install-root && ! grep /dev/sda /proc/mounts")
            detach(disk)

    with subtest("another disk with the same serial number, model, size and path is not the one that was shown"):
        first = attach()
        start("list")
        machine.wait_for_file("/run/swap")
        detach(first)
        second = attach()
        machine.succeed("test -b /dev/sda && rm /run/swap")
        finish()
        assert not written(second)
        detach(second)

    for base in ("nixos", "arch"):
        for point in ("download", "last-check", "udevadm"):
            with subtest(f"{base}: a disk replaced at '{point}' gets no further command, and neither does the other"):
                first = attach()
                start(f"install {base} {point}")
                machine.wait_for_file("/run/swap")
                detach(first)
                second = attach()
                machine.log(machine.succeed("lsblk -o PATH,SERIAL,SIZE,DISK-SEQ; rm /run/swap"))
                finish()
                assert not written(second), "the installer wrote to a disk nobody chose"
                detach(second)
                machine.wait_until_fails("ls /dev/sd?")

    with subtest("a bay that swaps its disk without a word: after the list nothing is erased, before it the list is right"):
        disk = two_contents()
        start("install nixos silent")
        machine.wait_for_file("/run/swap")
        swap_contents(disk)
        machine.succeed("rm /run/swap")
        finish()
        detach(disk)
        disk = two_contents()
        start("outdated")
        machine.wait_for_file("/run/swap")
        swap_contents(disk)
        machine.succeed("rm /run/swap")
        finish()
        detach(disk)

    for point in ("last-check", "first-command"):
        with subtest(f"a card swapped in its reader at '{point}' is never formatted"):
            reader = attach(removable="on")
            machine.succeed("test $(cat /sys/block/sda/removable) = 1")
            card = image()
            start(f"install nixos {point}")
            machine.wait_for_file("/run/swap")
            # By force: the kernel locks the medium of a disk that is open, which a hand at a card reader doesn't notice.
            answer = machine.send_monitor_command(f"change {reader} -f {images[card]} raw")
            assert "Error" not in answer and "rror:" not in answer, answer
            assert str(images[card]) in machine.send_monitor_command("info block"), "the card was not swapped"
            machine.succeed("rm /run/swap")
            finish()
            assert point == "first-command" or not written(card), "the installer wrote to a card nobody chose"
            detach(reader)
  '';
}
