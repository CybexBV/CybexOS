# Fresh installation

## Writing the installation medium

Write the ISO to a USB stick of 8 GB or more as a raw disk image, with
balenaEtcher, Fedora Media Writer, GNOME Disks' *Restore Disk Image*, `dd`
(`sudo dd if=cybexos-1.0.0.iso of=/dev/sdX bs=4M conv=fsync status=progress`)
or Rufus in **DD Image** mode. Tools that copy the ISO's files onto a
FAT-formatted stick, such as Rufus's *ISO Image* mode, cannot work: the image
holds `nix-store.squashfs`, a file larger than FAT32's 4 GB limit. A Ventoy
stick can also start the ISO file, in its normal or GRUB2 mode: Ventoy's GRUB
renames the kernel's `init=` parameter to `vtit=`, and the medium's stage 1
restores it (`cybexos-ventoy-init` in `nix/modules/installer.nix`; checked with
Ventoy 1.1.18 in a UEFI VM). Other boot managers' GRUB `loopback` entries are
not supported: stage 1 does not search disks for the ISO file. A DVD needs a
dual-layer disc.

Plug the stick into the computer itself rather than a hub, dock or monitor.
If the installer cannot find its medium within two minutes, it stops and
explains the likely causes instead of waiting on the splash.

**Turn Secure Boot off** in the firmware settings before starting the stick.
The installation medium is not signed, so firmware with Secure Boot on refuses
to start it, and the installer stops before touching a disk while Secure Boot
is on. Cybex OS does not yet sign its installed system for Secure Boot either.

## Starting the installer

Boot a completed Cybex OS x86_64 ISO in UEFI mode. The ISO starts only the
installer: there is no live desktop, display manager, live account or sudo. The
boot menu (`nix/modules/iso-boot.nix`) starts the default after ten seconds and
offers:

- **Install Cybex OS**, the default.
- **Install with basic graphics**: `nomodeset`, so the screen draws on the
  firmware framebuffer (simpledrm) when a native display driver fails.
- **Start Cybex OS on this computer**, only when GRUB finds an installed Cybex OS
  boot loader on partition 1 of a disk: it chainloads that loader, for a USB
  stick left plugged in after installation. Firmware that connects only the
  boot drive (some fast-boot settings) leaves the entry out.
- **Troubleshooting ›**: **Show all boot messages** (the installer with kernel
  and systemd output), **Install in text mode** (the terminal installer on
  tty1), **Run from memory** (`copytoram`, 16 GB RAM or more, after which the USB
  drive can be removed), **Serial console** (ttyS0, 115200), **Rotate the
  screen ›** (the console and the graphical installer, through `fbcon=rotate`
  and `cybexos.rotate`) and **Memory test** (Memtest86+).
- **Firmware settings** and **Shut down**.

Every installer entry starts the same fresh installer; none starts a disk
operation by itself. NixOS's text-mode menu remains on `t`. A legacy BIOS start
shows how to start the drive in UEFI mode instead of an installer that would
refuse to install; it offers restart, shut down, or continuing without
installing.

The installed system's boot menu uses the same theme (see
[recovery](recovery.md)); the firmware lists it as **CybexOS**. Installed
systems boot quietly behind the Plymouth splash, whose logo stays where the
menu drew it. The medium's splash (the `cybexos-installer` variant) also shows
a progress bar from the start of stage one until the installer screen has
drawn. Stage one carries the native display drivers for AMD, Intel and virtual
GPUs (amdgpu, radeon, i915, xe, virtio-gpu), as installed systems do, so the
splash and the console use the native driver from the start. The splash is not
drawn on the firmware framebuffer first: on a Minisforum X1 Pro 370 (Radeon
890M) that framebuffer showed garbled text and no splash. Other GPUs, such as
NVIDIA until nouveau loads in stage two, get the firmware framebuffer after
Plymouth's eight-second device timeout; nouveau's firmware would make the
medium's initrd 1.4 GB instead of about 110 MB. Plymouth tries a new device
before the kernel has probed its outputs and finds none connected; a udev rule
in both stages reports a change on the DRM devices once the driver's
framebuffer console is added, and Plymouth then takes it over. The bar follows the medium's own milestones:
finding the medium, mounting its store, the started system, the network, the
installer service and the screen. Between milestones it eases on without
reaching the next. PXE uses the same ISO and shows the same menu. The medium
boots with systemd stage one like installed machines. iVentoy's NixOS hook was
written for the removed scripted initrd; the medium runs that hook itself when
iVentoy injected it (`cybexos-network-medium` in the initrd), with iVentoy's
DHCP client on its path. A successful virtual-CD boot does not establish a
successful iVentoy boot. The medium boots with `thunderbolt.host_reset=0`: the
Thunderbolt driver loads in stage 2 and would otherwise tear down the tunnels
the firmware made, disconnecting a USB stick or network adapter that the
medium boots through a dock or Thunderbolt display. Installed systems keep the
driver's reset.

## The installer screen

tty1 shows `cybexos-installer`, a Rust and Slint kiosk drawn by Slint's software
renderer straight to KMS/DRM, with keyboard, mouse and touch input through
libinput. It needs no compositor, browser, Qt or GPU userspace, so one image
draws through amdgpu, i915/xe, nouveau, virtio-gpu or the firmware framebuffer,
and the medium carries no separate NVIDIA kernel. The 1280×800 design canvas is
zoomed to the output the screen draws on (1920×1200 → 1.5, 2880×1800 → 2.25,
1024×600 → 0.75) and centred; a larger external monitor beside a laptop panel does not change
the zoom. It runs as the unprivileged `cybexos-installer` user in a logind session
on seat0, the same unit shape as NixOS's `services.cage`. If no display device
works after a few attempts, it switches tty1 to the text installer. A screen
that fails three times within a minute while tty1 is shown asks the installer
service for the text installer too, unless an installation is running.

The kiosk enables touchpad tapping and tap-drag for devices present at startup
or plugged in later. Desktop input preferences do not configure this separate
libinput session. On the exact supported 2026 Dell XPS platforms, the live
image also runs the installed system's controller-wake and haptic helper;
other machines skip it.

The boot splash hands over the display without a blank screen, as a display
manager does. `cybexos-installer-splash` waits for udev, completes the bar and
runs `plymouth deactivate`: Plymouth releases the display but its last frame
stays on it. The screen's unit is `Type=notify`; the screen reports ready once
its first frame is shown. Only then does `plymouth-quit` run `plymouth quit
--retain-splash`. Plymouth is driven from separate units because each command
of the screen's unit hangs up and resets tty1.

The screen owns no state. `cybexos-installerd` (root) keeps the non-secret draft,
Wi-Fi, time zone detection, the keyboard layout and diagnostics, and drives the
one disk-writing worker, `cybexos-install --json-ui`, over its private protocol.
The screen receives bounded JSON snapshots (`cybexos.installer-state.v1`) over
`/run/cybexos-installer/control.sock` (mode 0660, group `cybexos-installer`). A
screen restart, whether for a keyboard change, a crash or Ctrl+Alt+Backspace
(which Slint's KMS backend treats as quit), resumes on the same step. The service
unit uses `KillMode=process`, and the worker keeps installing if its output is
lost, so a restarted screen or service never interrupts an installation.

The flow is **Start → Base → Disk → You → Apps → Review → Installing → Done**. One line runs along the bottom of every
screen: it shows the steps, any finished one can be opened again, and it becomes the progress line of the installation.

- **Start** says **Install Cybex OS.** and sets the language, keyboard and time zone together. The time zone is detected
  from the internet connection; until somebody chooses or finds one it says **Choose time zone**, and the clock is UTC.
  The system check (firmware, Secure Boot, network, release, disks, graphics, hardware and memory) speaks in one line, and
  only names what asks for attention; **System check** shows all of it. Graphics that no packaged driver supports are said
  here, and **Start** stays off. Without a network the screen says **Get online first** and lists the Wi-Fi networks right
  there. That is a step, not an error: the medium itself was checked. Final media never ask about beta or test builds; an
  unreleased build says **Test build** above the heading.
- **Base** chooses the Linux under Cybex OS, by its logo. The desktop and apps are the same on both, and changing it
  later means installing again. **NixOS** is selected by default: most of it is on the medium, most apps change twice a
  year with a stable release, and browser, kernel and security fixes keep coming. **[Arch Linux](arch.md)** downloads
  the system during installation and brings new versions every week, each batch after it started in a test machine. When
  [that daily test](arch.md#canary-and-hold) has not passed, Arch Linux says **On hold today** here and can't be chosen.
- **Disk** shows the chosen disk large, with its model, path and serial number, what was found on it, and that Cybex OS
  erases all files and partitions. The only usable disk is preselected, unless it is an external one, which could be
  somebody's backup; an external disk says how it is connected. What was found is what the filesystems say. A disk on
  which nothing is recognised is never called empty. The service lists what is on each disk: up to twelve partitions with
  their label, filesystem and size, where a disk's main NTFS or BitLocker partition beside an EFI or Microsoft reserved one
  is called Windows. **Details and other disks** shows every disk, the ones that cannot be used with the reason, and the
  layout. **Search again** reads the disks again. A choice stands only for the very disk it was made for: a disk that was
  plugged in again or replaced, even by one with the same serial number, is chosen again. Encryption (LUKS2), **Lock it with my
  password**, is on by default; the layout (16 GiB ESP, 64 GiB minimum) is the shared module contract.
- **You** asks for a name, a username and the password twice, and says so when Caps Lock is on. The time zone and the
  computer name, which follows the username, are one line with **Change**. The password stays in the screen until the
  Apps step's **Review** asks for the review.
- **Apps** picks groups of apps by turning on their beam of light (see [Software profiles](#software-profiles)).
  Development starts on. **Pick single apps** turns single apps and system features on or off.
- **Review** asks **Erase this disk?** and says that all files and partitions will be lost. It shows the disk with its
  size, model, path and serial number and what was found on it, and then what comes instead. Every underlined part opens
  its own step, and that step's button goes straight back to Review; a changed plan is reviewed again automatically.
  **Everything** lists every choice, such as the graphics driver and the computer name. On battery it asks for the
  charger, and when the medium came over the network it asks to keep the cable connected. Erasing takes **holding the red
  button for a second**, by mouse, touch or space bar; a click or Enter never does, and a button let go too soon says so.
  **Confirm without holding** gives two separate presses instead. The hold is timed by the clock, starts from nothing at
  every press, and ends when the button is let go, covered or disabled. See [The review](#the-review) for what it checks.
- **Installing** shows a [real count of packages](#the-package-count), the one being handled and the elapsed time,
  without an estimate, and **Step n of 6**. The X behind it has fifty rows of light, two percent each; the last one lights only when
  everything is done. Before the first write it says that nothing is erased yet. Before and after the packages it names what
  runs: the worker's stage, or the step inside it, such as the boot loader, the boot image, an app from its maker or
  writing everything to the disk. The keyboard and the power buttons are gone until it ends; the network stays. When the
  connection drops it says **Paused** and goes on by itself. Whether the new system keeps the Wi-Fi network is chosen
  before Review; the network panel no longer asks. **Show details**
  opens the most recent 256 KiB of the private log `/run/cybexos-installer.log`,
  refreshed every two seconds; it can be saved to another USB stick (the medium
  itself is read-only). Arrow keys, Page Up/Down, Home and End scroll the log.
  Refresh keeps your reading position; End resumes following new output. The
  log belongs to this boot only.
- **Done** says **Cybex OS is installed**, how to sign in, and to remove the USB drive, or after a network start to choose
  this computer's own disk. It offers restart or power off; installation never reboots by itself.

Everything says its state in words, and no character or mascot appears in the installer. Amber means one thing: this
needs you. Red belongs to the logo and to erasing.

The installer speaks Dutch when Dutch is chosen, and English otherwise (`installer/kiosk/lang`). What it cannot
translate, such as a technical message in the log, stays English.

Before building the desktop, the installer explicitly copies already-built
dependencies from the medium into the fresh machine's Nix store. This also
reuses outputs such as shell completions that prohibit cache substitution and
would otherwise be rebuilt by `nixos-install`. The dependency graph comes from
the reviewed machine configuration, so a profile's apps are not copied just
because they are bundled on the medium. Nix verifies the transferred contents;
only this trusted local copy waives signatures, as with the installer’s existing
source transfer. Remote cache verification remains enabled. Hardware and account
configuration still build through the normal NixOS installer. The installation
record at `/var/lib/cybexos/installation.json` records the number of seeded paths
and transfer time, and the completion status retains the elapsed time.

The menu (⋯) has the installation log, a recovery shell on tty2 (Alt+F1 returns), the text installer, restart into firmware
settings, **Reduce motion** for this session (animations hold still; also on when the boot sets `QS_REDUCED_MOTION=1`),
restart and power off. While something is written it has only the log, the shell and Reduce motion.

#### The review

One confirmation belongs to one plan, on one disk, as it was shown:

- While the plan is checked every field, step and choice is locked, from the press itself. **Back** stops the check. The
  request has a number that the service repeats, so a snapshot from before it neither unlocks the fields nor brings back a
  review that was left.
- Every finished review has its own identifier (`reviewId`), and a confirmation names the one it was given to. The service
  installs no other, and uses each once. When the review changes, a hold or the first of two presses is over.
- The worker compares the disk with what the screen listed, at the review, at the confirmation and again right before the
  first write: serial number, WWN, model, size, the kernel's sequence number of the attached disk, and every partition with
  its table's, its own and its filesystem's identifiers. The text installer does the same with its own list, and an
  installation from a plan file with the disk that was there when the plan was accepted, before anything is downloaded.
  If anything differs nothing starts: the choice is dropped, the
  screen says **Check the disk** and asks to search again, and the only disk is not preselected this time. The very last
  look comes after the downloads that precede the first write; there it says **Setup stopped** instead.
- The list and the last look also read the disk itself: its partition table and the start of every partition. A drive bay
  or USB bridge can swap the disk behind it without a word, and udev and `lsblk` then go on about the one before.
  When the disk still holds something they don't name after both read it again, it can't be chosen.
- From that last look on the worker keeps the disk open, so the kernel gives its number to no other disk. Right before and
  right after every command that writes to it, or mounts or unlocks something on it, the worker checks that the path still
  leads to that disk, that it is still attached with the same medium, and that the partition or mapping lies on it. A disk
  that was pulled out or replaced ends the installation, and the other one is not touched.
- What remains: a memory card swapped in its reader, or a disk swapped silently in its bay, in the moment between a check
  and the command's own first look at it. For a card the check after that command stops everything before anything is
  formatted, but the new card can have lost its partition table by then. A bay that never reports a change is not noticed
  after the last look, and neither are two disks without any identifier, such as two blank ones. Leave cards and disks
  where they are until the installation ends.
- The red button works only while the reviewed plan's disk, base, account and encryption are the ones on the screen. The
  service compares the whole plan once more, uses the worker's token once, and hands over the password only then.
- When the chosen disk is lost while a step is changed, that step leads to **Disk**, not back to Review.
- A password submitted twice, a changed keyboard, a lost connection to the service or a handoff that fails drops the
  password, on the screen and in the service, and it is typed again. A screen that goes away during Review takes the
  review and the password along. An installation that has started goes on, but if it fails after that, **Try again** is not
  offered: whoever sits there now starts over with a password of their own.
- A screen whose service names no review can't confirm anything. It says **Restart from the installation medium.**

#### How it ends

The screen says only what the service knows (`diskTouched`, `restartRequired`):

| What is known | Screen | Ways on |
|---|---|---|
| Nothing was written | **Setup stopped**, with the cause and numbered steps: Secure Boot (with **Restart into firmware settings**; the installer never turns Secure Boot off), a legacy BIOS start or what else stopped it | Try again, Power off |
| A disk was changed and is free again | **Installation stopped**, what went wrong in plain words, and that files may be lost | Try again or Start over, Restart, Power off |
| A disk was changed and is still in use, or the worker ended without a word | The same, and to restart from the medium first | Restart, Power off |
| Another installation is running, such as one from before the service restarted | **Please wait**, and keep the computer on | None; the screen goes on by itself |

The worker writes `/run/cybexos-installer.written` just before the first write and once more when it ends, before it releases
the installer lock. Without that record it writes nothing. A restarted service reads it, so it never calls a disk untouched
that was erased earlier in the same session, and it shows the result of an installation that finished meanwhile. It reads
the record only while it holds that lock itself, and always before it starts another worker. Every record names its own
installation: one that this screen has not told about is told first, also when an earlier one wrote to a disk already.
Once the record is there, no message says any more that nothing was erased, whether it comes from the worker or from the
service.

A medium whose bundled source does not match it, or a missing network, is said on **Start**. A missing network is not an
error of the medium: the service says which of the two it is and checks again by itself once NetworkManager reports a
connection.

#### The package count

While packages are copied, downloaded or built, the service reports how many
are done, how many there are and which one is being handled. The numbers are
counted in the new system, about twice a second, without a process per package
(`lifecycle/cybexos/install_progress.py`), so a download that starts over
counts once:

- **NixOS:** the store paths of the chosen machine that are complete in the
  target's Nix store. The total is the paths copied from the medium plus what
  a dry run says is still to be downloaded or built. That answer comes a
  moment after the copy starts and raises the total once.
- **Arch Linux:** pacman's own number of packages, each counted when its file
  is downloaded and again when it is installed, so the total is twice the
  number of packages.

The count never goes down or past its total. If counting fails, the
installation goes on without it. The private log records the last count.

#### When it fails

A failed installation names what kind of problem it was: `network` (the
connection did not return), `download`, `build`, `disk`, `space`, `account`,
`arch-hold`, `interrupted` (the worker was stopped) or `unknown`, with the
stage and the time it took. The technical message and the log stay available.
A transfer that stalls is tried three times before that.

**Try again** starts a new worker, which checks the medium, the network and
the disk again, and returns to the review with the same choices. It must be the
same disk, attached since; nothing is erased until the person confirms
it there once more. It needs the password the service still holds in memory,
and is not offered against a hold on Arch Linux, a full disk or a disk that is
still in use.

If the installation target cannot be unmounted, the worker retains its workspace
and reports the target path in Installation details and on stderr. Unmount it
from the recovery shell before removing that workspace; its mounted files are
never recursively cleaned up.

Restart and power off show a pending message and prevent repeated requests.
If systemd refuses the request or it times out, the reason remains on screen
and the action can be retried. These explicit live-medium actions bypass
session shutdown inhibitors while retaining normal systemd shutdown and
filesystem unmounting. They are refused while installation is in progress.
This also applies after a service restart while the original worker still holds
the installer lock.

### Software profiles

The profiles come from `desktop/software/catalogue.json` (see
`desktop/software/README.md`): Software Development, Office & Productivity,
Graphics & Design, Audio & Video, Gaming, and Chat & Meetings. Each beam shows
the icons of up to five of its apps and what it brings besides them (such as
T3 Code, Docker, Podman or Steam), and whether it is on this USB stick or roughly
how much it downloads. Every app is prebuilt: by NixOS in cache.nixos.org, or by
its vendor. Nothing compiles on the computer.

The service turns the choice into the plan. Its `features` switch on what the
chosen profiles bring (Development: `developer`, `docker`, `podman`; Gaming:
`steam`) plus the system features from **Pick single apps**: Docker, Podman,
Tailscale, local network discovery, connected desktop widgets and proprietary
applications. Proprietary apps start enabled on both bases. Docker and Podman follow Development in and out; a switch flipped
afterwards is kept. The assistant is always included. Its `software.packages`
are the chosen profiles' app attributes, minus the apps turned off and, without
proprietary applications, minus the unfree apps and Steam. Claude Code, Google
Chrome and 1Password are then not installed either; Codex still is, and Firefox
is the default browser instead of Chrome. After first login, Welcome offers other browsers including Ardia and Brave Origin, and a choice of password manager. The worker
validates the packages like Software does (Nixpkgs attribute paths, at most 512,
distinct) and writes them to the machine's `local/software.json`. Software lists
them as added by you, and they can be removed there.

The medium carries the default profiles' free apps, so the recommended choice
needs no download. Installing still needs the internet, so without a network
the Apps step's **Review** and the review's red button wait for it, and
the screen says to connect. Choices are kept when the connection drops (owner's
decision, 2026-11-29): a chosen profile stays chosen and can be dropped, and a
profile not on the medium can't be added until the connection returns (it
shows **Needs internet**). The text installer asks the same profiles and the proprietary question,
and the system features on request.

### Names and passwords

The username field accepts only what the worker accepts, `[a-z][a-z0-9-]{0,30}`.
Uppercase becomes lowercase as you type and accents fold to their base letter;
any other character, and a leading digit or hyphen, is refused with a one-line
reason. A name typed under **Your name** suggests the username until you edit
it. Reserved names are refused before review: `root`, `nixos`, and every user and
group name of the installed product, recorded on the medium in
`/etc/cybexos/installer-reserved-names.json`. The worker validates again. The
optional name becomes the account's description; it may not contain colons,
commas, backslashes, double quotes, dollar signs, backticks or control
characters. The computer name follows `USERNAME-cybexos` until edited and has the
same character rules, and may not end with a hyphen.

One password of at least eight characters, without character-class rules, sets
both the login and the LUKS2 key, so it is typed twice. It may be 256 bytes long
(fewer characters with accents): `openssl passwd`, which hashes the login
password, drops the rest, and such a password would open the disk but never
sign in. It is held only in the
screen and service memory until the final click, then passed to the worker over
its private stdin; it never appears in a snapshot, the draft, a log or an
argument. The service keeps it until the installation completes, for **Try
again**; starting over, another keyboard, restart or power off, and stopping
the service drop it. On an encrypted disk, unlocking it at startup signs you in: SDDM
logs in automatically once per boot after verifying the encryption, and the
disk passphrase, cached for 2.5 minutes, unlocks GNOME Keyring. Logging out,
restarting the login manager or a failed check returns to password login.
Without encryption every desktop login asks for the password.

### Keyboards

Both installers offer the same keyboards (`LAYOUTS` in
`lifecycle/cybexos/install_features.py`): the common European layouts,
Brazilian, Canadian French, Turkish, Greek, Ukrainian, Japanese, Dvorak,
Colemak, and US with its International and AltGr accents variants. Each names
an XKB layout, with a variant after a colon (`us:intl`), and a console keymap.
The keyboard becomes the desktop's own first layout, the login screen's, and
the console's.

The password is typed with the XKB layout in the installer and with the
console keymap at disk unlock, so every keymap types the same letters and
digits on the same keys. A test compares each pair key by key, with the pinned
kbd and xkeyboard-config. Czech and Slovak therefore use kbd's `cz-us-qwertz`,
the only one of its maps with both right, and Lithuanian is the variant with
digits on the number row. A few symbols remain that kbd types elsewhere or not
at all, such as `~` on the German keyboard; the test lists them.

Greek and Ukrainian have no Latin letters. The desktop and the login screen get
US first and that layout second (Alt+Shift switches), and the installer and
the disk unlock use US.

Changing the keyboard writes `/run/cybexos-installer/keyboard.env`
(`XKB_DEFAULT_LAYOUT` and `XKB_DEFAULT_VARIANT`) and loads the
matching console keymap; the screen restarts with the new layout, because
Slint's KMS backend reads the XKB layout when it starts, and clears any typed
password so it is retyped with the layout that will unlock the disk.

### Time zones

The zone list comes from the medium's own `zone.tab`: one familiar entry per
country, so Amsterdam stays Amsterdam although tzdata merges its data with
Brussels. The medium and the installed system use the same tzdata, from the one
tested Nixpkgs revision. Search matches city, country, tzdata's notes ("most of
Ukraine"), retired names through backward links (Kiev → Kyiv, Calcutta →
Kolkata) and offsets (`utc+9`). Fixed offsets are opt-in and labelled with the
true sign: `Etc/GMT+5` is UTC−05:00. Each row shows the live local time, computed
from the medium's TZif files; the selected zone also shows its next clock change.
The world map shades day and night; clicking it selects the nearest zone. The
selection is always a zone ID, never a position in a filtered list.

The service suggests a zone from the public IP address through ipapi.co, with a
bounded timeout, once a network is available. A suggestion never replaces a zone
chosen by hand; **Detect again** asks once more.

### Network

The medium and fresh installed systems use the DNS servers the network
advertises (the network menu's **Automatic** choice), on the initial wired
profile and on the first Wi-Fi network alike, so company resolvers and
captive portals work. Google (`8.8.8.8`, `8.8.4.4` and their IPv6
equivalents) is systemd-resolved's fallback when no network names a resolver,
and one click away in the network menu; a later Wi-Fi network inherits the
provider chosen there. The worker
checks verified HTTPS access to the download service before setup and again
before erasing the disk. A failure stops before any disk change and offers a
retry; the private log records the resolver stub, upstream servers, routing
domains and the result. These checks never rewrite DNS or disconnect a PXE
interface. NetworkManager and Tailscale share systemd-resolved on installed
systems; signing in to Tailscale can add MagicDNS. See Tailscale's
[Linux DNS guidance](https://tailscale.com/kb/1188/linux-dns).

The network sheet's **Refresh** requests a new Wi-Fi scan. Joining a secured
network creates a profile and supplies its password privately over stdin.
NetworkManager retains that profile for this live boot and reconnects when the
access point returns. Ethernet reconnects automatically when its cable returns.

The installed system gets the Wi-Fi network the installation used (`keepNetwork`,
on by default), so its desktop starts online. The worker copies
NetworkManager's own profile to the new system's
`/etc/NetworkManager/system-connections`, readable by root only, and leaves out
what was true of this boot alone, such as the adapter's name. NixOS does not
manage that folder, and Arch updates carry it along. The password goes from
file to file: never into a log, a command, the Nix store or the machine's
configuration. A company network is kept when it needs only a user name and
password; one with a certificate or key file is not. A network that cannot be
kept is joined again on the desktop and never stops the installation.

If a download fails after disk preparation, the installer keeps the mounted
target and waits up to 15 minutes for verified connectivity to return. Open
the network chip to join Wi-Fi, or reconnect Ethernet. It then repeats only the
failed Nix lock, desktop installation or source archive operation, preserving
completed downloads; it never repeats partitioning or formatting. Transfer
failures get at most three attempts. Ordinary build errors still stop and open
the installation details. A failure before disk preparation reports that no
disk was erased; a later failure reports that the selected disk was changed.

### Recovery and other interfaces

The serial console and tty2 are root shells on the physical medium; there is no
SSH, live account or sudo. `nmtui` configures the network. `cybexos-install
--terminal` is the same installer as text, with the same keyboards (it takes any
other console keymap by name too) and the same Wi-Fi choice; the text-mode boot entry runs it on
tty1, and the screen's menu switches tty1 to it after cancelling the idle
graphical worker. `cybex install`, `./install` and `./bootstrap` enter the same
fresh installer and refuse outside the installation medium. Only one installer
can run at a time.

### Offline payload

The medium carries the free part of the default desktop as a store payload:
the system profile, `/etc`, kernel modules, firmware, systemd and the boot loader
installer of a representative installation, including the free apps of the
default software profiles. `nixos-install` copies those paths
from the medium instead of downloading them. The machine-specific initrd and
configuration are built during installation; the other profiles, unfree apps
(proprietary applications, Steam) and NVIDIA drivers still download.

### Previews

`installer-preview` renders every screen with the real UI, pictures and software renderer; look at those renders when
changing a screen. The pictures themselves are made ahead of time ([installer/kiosk/art](../installer/kiosk/art/README.md)).

```sh
installer/cybexos-installerd --dump-static > static.json   # with lifecycle/ on PYTHONPATH
cd installer/kiosk && cargo run --features preview --bin installer-preview -- ../../static.json /tmp/renders
```

Model Usage, Hermes Agent, Remote Server, T3 Code, GitHub and Fusebox are
not part of the menubar any more: they are Cybex OS plugins, installed from
Settings -> Plugins -> Cybex OS plugins or with `cybex plugin add <url>`
([Omarchy plugins](omarchy-plugin-compatibility.md#cybex-os-plugins)). The
installer's **Calendar and online accounts** choice (the
`cybexos.features.connectedWidgets` option) installs GNOME Calendar, GNOME
Online Accounts and Evolution Data Server, which give the clock its events. LAN
discovery is enabled by default: Avahi browses and publishes local addresses,
`.local` resolution is available, and the firewall admits the discovery and
selected application ports. Adwaita is the default pointer across
the installed desktop, GTK/Qt/XWayland and SDDM. A person's own choice in
Settings → Appearance → Pointer ([Settings](settings.md#pointer)) applies to their
desktop from the next login on. The login screen keeps Adwaita.

The ISO retains its tested flake input sources. A fresh machine's first lock
starts with that exact Nixpkgs revision and content hash, and its flake
follows the branch that lock names (nixos-unstable, or a stable NixOS branch
from 26.11 on). Installation never resolves a newer branch head implicitly.
Later updates move this machine-owned input only to a revision tested with the
Cybex OS version it runs ([updates](updates.md#nixos-packages-on-their-own-schedule)).
This does not make installation fully offline:
packages not bundled on the medium require internet.

Use a backed-up target disk of at least 64 GiB. Installation erases only the
explicitly selected whole disk after its graphical confirmation. Its serial is
checked automatically; it is never a typing exercise. Mounted or read-only disks,
active swap, open encryption/LVM/RAID mappings and changed identities are
rejected. Passwords use private input,
not arguments or configuration source. The installer creates a 16 GiB ESP and
an ext4 root, optionally under LUKS2, with zram rather than persistent plaintext
swap. Root stays locked; the chosen wheel user authorizes administration.
The EFI partition accommodates the full early graphics firmware and ten retained
boot generations, including room to copy the next generation before cleanup.
Its layout and minimum disk size come from the shared Nix module contract.

`nixos-generate-config` records actual hardware and filesystems. DMI/PCI/ACPI/
EDID detection selects narrowly scoped XPS/NVIDIA declarations and records the
graphics vendors, which decide whether the initrd carries nouveau
([early graphics drivers](hardware-support.md#early-graphics-drivers)). The machine
flake follows the medium's NixOS branch and pins the medium's exact Cybex OS
revision/NAR identity. The complete target is built and installed through the
shared modules. First login installs missing vendor-skill discovery symlinks
and never overwrites a pre-existing personal skill.

### Release identity

Media install only their own exact tested source, bundled on the medium. Before
asking for choices, the installer checks that the bundled source's NAR equals
the medium's committed `/etc/cybexos/release.json` identity; a mismatch stops
before disk erasure and vendor evaluation. It does not contact GitHub, so a
release published later never changes what a tested ISO installs; the installed
machine follows its channel's [releases](releasing.md) from then on. The medium's channel is written to `machine.nix`
as an explicit `cybexos.updates.channel`, so a later stable vendor release does
not move a beta machine; the vendor default is `beta` for prerelease versions and
`stable` otherwise, and the administrator may change it. The boot menu and
installer screens show the version without its prerelease suffix (`1.0.0` for
`1.0.0-beta.25`) and no channel; the ISO name, release metadata and installed
system keep the full version.

Final media (a version without a prerelease suffix) install without a
development consent step. A prerelease medium is a development build: its
graphical welcome explains this and offers the bundled test build, requiring
explicit consent (default: no) before disk selection. After consent, the
welcome's release row and the review keep it marked as a test build in amber;
it never reads as a verified release. Automated use requires
`cybexos-install --development-source /path/to/source`, which explicitly selects
an unreleased content-addressed test source. Such a result is not a release
qualification.

Secure Boot is not supported, and it is never disabled for you: the installer
refuses to install while it is on, before anything is erased, and its stop
screen offers **Restart into firmware settings** so you can turn it off. See
[hardware blockers](hardware-security.md).

Automated isolated installation accepts a non-secret JSON plan with `disk`,
`serial`, `hostname`, `username`, `timezone`, `locale`, `keyboard`, `encrypted`,
`autoLogin`, `nvidiaOpen`, optionally `fullName`, `features`,
`software` (`{"packages": [...]}`, Nixpkgs attributes for `local/software.json`),
`desktopKeyboard` (an XKB layout) with `desktopKeyboardVariant`, and `keepNetwork`
(off unless the plan says `true`), plus `{"password":"…"}` JSON through `--secrets-fd`. Stop
`cybexos-installer-ui.service` and `cybexos-installerd.service` first; stopping the
service cancels its idle worker and releases the installer lock. The same
validation and disk-erasure guard run in every mode. No installer reboots
automatically.

For direct ISO testing without network boot, run the qualification tool in an
isolated KVM environment with QEMU, OVMF, Python pexpect and Pillow available:

```sh
scripts/qualify-installations /path/to/completed.iso --interactive \
  --applications standard --case both --scenario lifecycle \
  --work-dir /path/to/task/vms --screenshots /path/to/task/screenshots \
  --output /path/to/task/installations.json
```

This boots the ISO as a virtual optical disk and installs into disposable disks.
`--display WIDTHxHEIGHT` sets the virtual display (default 1280x800). Run one
case at a size whose frame is not a whole number of memory pages, such as
`1440x900`: drivers then pad the screen's display buffers.
`--interactive` installs through the real tty1 screen with QMP keyboard and
pointer input: Enter for development consent and navigation, a pointer click on
the encryption switch (plain case), typing a name and `CybexQA` (the service must
receive `cybexqa`), both passwords, and a pointer click on **Erase … & install**.
The serial console only observes the service's snapshots; QA-only choices (the
installed serial console, the smaller application set) go through the same
service. It checks plain and encrypted installed password login, then exercises
the staged updater and rollback. On the installed Hyprland session it also checks
the welcome guide at first login (its Hello summary of the installer's
choices loads, its full-screen layer is mapped, a window opened over it makes
it step aside to its resume pill and Resume brings it back, and the dismissed
guide leaves Hyprland's layer list) and the keyboard shortcuts
(`keyboardShortcutsRuntime`): valid `hyprctl binds -j` holding every resolved
key, a complete error-free `keybindings-state.json`, the xkbcli keymap, a remap
and website shortcut applied and reset through the shipped Settings
`keybindings` service with `user.lua` unchanged, Settings opened on
**Keyboard shortcuts**, and no onboarding QML errors in the shell's journal.
Proprietary applications are on by default (`proprietaryApplications`): the
reviewed plan keeps them, 1Password is installed, the open guide's Connect
step offers it, and `cybex software check` rates every unfree catalogue app
as a vendor download that compiles nothing. `--applications minimal`
explicitly selects fewer optional groups, without proprietary applications,
and checks the reverse; it does not qualify the standard application selection. VM files are
removed when the tool exits. Screenshots and JSON evidence are retained only
when requested. `--serial-console` is an installer option for this isolated test;
normal interactive installations do not enable a serial console.

The separate network test uses the actual ISO's installer daemon, network helper
and NetworkManager with simulated Wi-Fi radios, WPA2, DHCP and internet routing:

```sh
scripts/qualify-installer-network /path/to/completed.iso \
  --work-dir /path/to/task/vms --output /path/to/task/network.json
```

Run it in `nix develop` and inside the host's managed disposable-resource
workflow. It checks Ethernet unplug/replug, scanning, wrong-password rejection,
HTTPS using Wi-Fi as the sole route, and automatic reconnection after access
point loss and NetworkManager restart. It does not qualify physical adapters or
firmware. The [2026-10-24 installer audit](measurements/installer-network-partitioning-2026-10-24.md)
records additional real GUI, WPA3, partitioning and completed-installation tests.
