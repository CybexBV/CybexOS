# Arch Linux base

Cybex OS runs on two base operating systems (owner's decision, 2026-12-19):
NixOS, the default, and Arch Linux. This page describes the Arch Linux base.
The desktop, apps and personal files are the same on both; what differs is how
the system is installed, updated and rolled back. Who owns which files is in
[architecture/ownership.md](architecture/ownership.md#arch-linux).

In short: Arch is a rolling release. Each update is built into a fresh copy of
the system root on the side, boots once as a trial, and becomes the default
only after it starts cleanly. If it doesn't, the machine goes back to the
previous root on its own.

## Disk layout

One ESP and one Btrfs filesystem (inside LUKS when the disk is encrypted):

| Mount | Holds | Kept across updates and rollback |
|---|---|---|
| `/efi` (ESP, FAT32) | `EFI/CybexOS/` (standalone GRUB and `grubenv`), `cybexos/blobs/` (kernels and initramfs images, named by content hash) | Yes |
| `/` = `@roots/<id>` | `/usr`, `/etc`, `/boot`, and pacman's database in `/usr/lib/sysimage/pacman` | No: one snapshot per update |
| `/var` = `@var` | `/var/lib`, service state, `/var/lib/cybexos` | Yes |
| `/var/log` = `@var_log` | Logs | Yes |
| `/var/cache/pacman` = `@var_cache_pacman` | Downloaded packages | Yes |
| `/home` = `@home` | People's files | Yes |

pacman's database normally lives in `/var/lib/pacman`. Cybex OS sets
`DBPath=/usr/lib/sysimage/pacman` so the database is part of the root
snapshot. A rollback then brings back files and database together, and pacman
never believes a package is installed when its files are gone.

Kernels are not kept in `/boot` on the ESP. Each root's `/boot` names the
blobs it needs by hash; GRUB loads them from `/efi/cybexos/blobs`. A newer root
adds blobs without replacing an older root's, so every kept root still boots.
A blob is removed only when no kept root names it.

The updater keeps the running root, the previous one and at most one staged
root.

## How an update runs

1. **Snapshot.** Make `@roots/<new-id>` as a writable Btrfs snapshot of the
   running root, and mark it `staging`.
2. **Private namespace.** Mount the new root in a private mount namespace,
   with `@var_cache_pacman` for downloads. Nothing it does is visible to the
   running system, and the running root is never written.
3. **One pinned mirror.** All packages for this update come from one mirror
   at one snapshot, recorded in the transaction. A stage never mixes two
   mirror states, so a half-synced mirror can't produce a broken upgrade.
4. **Keyring first.** Upgrade `archlinux-keyring` in the new root before
   anything else, so packages signed by new keys verify.
5. **Upgrade.** `pacman -Syu` against the pinned mirror, with Arch's
   `[core]` and `[extra]` first and `[cybexos]` after them.
6. **Kernel modules.** DKMS builds every out-of-tree module (NVIDIA, the
   optional XPS IPU7 camera) for the new root's `linux` kernel. If one fails,
   the stage fails closed: the new root is deleted and the machine stays as it
   is. The kernel itself is always Arch's unmodified `linux` package.
7. **Window titlebars check.** The Hyprland titlebars plugin must match the
   exact Hyprland build in the new root. The updater compares the plugin's
   recorded Hyprland ELF Build-ID with the installed Hyprland's; a mismatch
   fails the stage rather than leave a desktop that won't load the plugin.
8. **Reconcile `/etc`.** For each file, merge three versions: the packaged
   default the running root started from, the running root's file, and the
   new package's default. Local edits are kept. A real conflict stops the
   stage and names the file.
9. **Accounts.** Copy human accounts (`UID >= 1000`) in `passwd`, `shadow`,
   `group` and `gshadow` from the running root. System accounts follow the
   packages.
10. **Apply machine settings.** Run `cybexos-system-apply` inside the new
    root (see below).
11. **Boot entry.** Copy the new kernel and initramfs to the blob store,
    write the root's boot entry and mark the root `awaiting-boot`.

While a root is `awaiting-boot`, `cybexos-password` refuses password changes
until the machine restarts so LUKS2 and `/etc/shadow` cannot fall out of sync.
Human-account entries (`UID >= 1000`) are reconciled at apply and on rollback
so newer passwords survive both.

### Trial boot and rollback

GRUB is a standalone EFI binary (`grub-mkstandalone`) in `/efi/EFI/CybexOS/`
with its configuration built in. It reads `grubenv` next to it.

- The updater sets the new root as a one-shot trial in `grubenv`.
- On the next boot GRUB clears the trial flag first, then boots the new root.
- When the system reaches a healthy desktop login, `cybexos` confirms the
  root, makes it the default and drops the oldest root.
- If the trial boot fails or is reset before it is confirmed, the flag is
  already gone, so the next boot starts the previous root. The updater records
  the failed root and does not try it again.

A manual rollback works the same way: the previous root becomes the default,
and human-account credentials are carried over from the root being left, so
newer passwords survive it.

### When updates run

Updates stage in the background once a week by default. A setting makes them
daily, or manual only. Staging never interrupts the session; the new root
takes effect at the next reboot, which the person chooses.

## The `[cybexos]` repository

```
[core]
[extra]
[cybexos]
```

- It sits **below** `[core]` and `[extra]`. When Arch has a package of the
  same name, Arch's wins.
- It holds only free, redistributable packages: Cybex OS itself and the few
  packages Arch lacks or that need a fix to work with Cybex OS.
- No proprietary binaries in it or on the public R2 downloads. Proprietary
  apps come from Flathub, or from the vendor's own download that the machine
  fetches and checks against a published hash itself.
- Cybex OS follows Arch's own Hyprland and Qt. It does not fork them and does
  not pin an exact `qt6-base` version; a pin like that would block every Arch
  Qt update until Cybex OS caught up.
- QML caches (`.qmlc`) are not shipped. A pacman hook compiles them on the
  machine after install or upgrade, against the Qt actually installed.

### Manifest anchoring

Each `[cybexos]` publication is listed in a manifest signed offline with the
project's Ed25519 key. The manifest names the repository database's hash and
the package files' hashes. The updater refuses `[cybexos]` data the manifest
does not vouch for, in addition to pacman's own package signatures.

### Canary and hold

`arch-canary.yml` runs daily (owner's decision, 2026-12-19). It stages an
update from that day's mirror snapshot in a disposable VM, trial-boots it and
checks the desktop.

- On failure it sets the `hold` flag in the signed manifest for that snapshot.
  Machines that see `hold` skip staging until the flag clears, and the
  updater says why.
- On a pass it clears the flag.
- It publishes no release and pushes nothing to `main`. NixOS release checks
  stay manual (dispatched `nixos.yml`, see [releasing.md](releasing.md)).

## Machine settings

`/etc/cybexos/machine.json` is the machine's own declaration: hostname,
primary user, hardware profile, encryption, chosen extras and update cadence.
It is root-owned and is the Arch counterpart of `/etc/nixos/machine.nix`.

`cybexos-system-apply` reconciles a root with `machine.json`: it writes the
`/etc` files Cybex OS manages, enables and disables services, and installs or
removes the packages the chosen extras need. It runs inside a staged root
during an update, and on its own when a setting changes (that change is staged
like an update too). It never edits the running root in place, and it never
touches files Cybex OS does not manage.

## Installation

The shared live ISO installs both bases. When the person picks Arch Linux:

1. The installer partitions and formats the disk (ESP, optional LUKS, Btrfs
   with the subvolumes above).
2. It downloads the `archlinux-bootstrap` tarball from an Arch mirror and
   verifies it against Arch's release signing key before unpacking it. The
   ISO doesn't carry an Arch system, so it never installs a stale one.
3. Inside the bootstrap environment, pacman installs the base system, the
   `linux` kernel and Cybex OS from the pinned mirror into `@roots/<first-id>`,
   with the same steps as an update (keyring first, DKMS, `/etc` and
   `machine.json`).
4. It writes the standalone GRUB and the blob store to `/efi` and marks the
   first root confirmed.

Secure Boot stays unsupported on Arch as on NixOS: people turn it off
themselves before installing.

## What "qualified" means on Arch

Arch has no fixed release to qualify once. A qualification records:

- the mirror snapshot (date and mirror) and the signed manifest it used,
- the Cybex OS version and the exact package list of the root,
- the hardware, firmware, and features exercised and excluded.

It holds for that snapshot only. The daily canary shows that later snapshots
still stage and boot in a VM; it is not physical hardware qualification. A
profile, a build or a passing canary never counts as hardware qualification.
