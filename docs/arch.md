# Retired Arch Linux base

Cybex OS supports only NixOS as of 26 December 2026. See [Fresh installation](installation.md).
The ISO no longer installs Arch Linux. The Arch qualification and daily update
jobs have been retired. There is no in-place conversion to NixOS.

The notes below describe the older Arch layout and update process for reference.

## Disk layout

One ESP and one Btrfs filesystem (inside LUKS when the disk is encrypted):

| Mount | Holds | Kept across updates and rollback |
|---|---|---|
| `/efi` (ESP, FAT32) | `EFI/CybexOS/` (standalone GRUB and `grubenv`), `cybexos/blobs/` (kernels and initramfs images, named by content hash) | Yes |
| `/` = `@roots/<id>` | `/usr`, `/etc`, `/boot`, and pacman's database in `/usr/lib/sysimage/pacman` | No: one snapshot per update |
| `/var` = `@var` | `/var/lib`, service state, `/var/lib/cybexos` | Yes |
| `/var/log` = `@var_log` | Logs | Yes |
| `/var/cache/pacman/pkg` = `@var_cache_pacman` | pacman's package cache (downloaded packages) | Yes |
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
   with `@var_cache_pacman` at `/var/cache/pacman/pkg` for downloads. Nothing
   it does is visible to the running system, and the running root is never
   written.
3. **One pinned mirror.** All of Arch's packages for this update come from
   the day of Arch's archive the canary tested (`testedSnapshotUrl`, see
   [Canary and hold](#canary-and-hold)), recorded in the transaction. A stage
   never mixes two mirror states, so a half-synced mirror can't produce a
   broken upgrade.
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
8. **Reconcile `/etc`.** When the stage starts, the updater also takes a
   read-only snapshot of the running root, `@roots/<id>-base`, beside the new
   root `@roots/<id>`. Both start from the same files, so what the person
   changed in `/etc` before staging is already in the new root (pacman leaves
   its own `.pacnew` beside a config file it would have replaced). When the
   staged root is applied, each `/etc` file is compared whole (its contents,
   mode, owner or link target) in three versions: that base snapshot, the
   running root now, and the new root. Nothing is merged line by line:
   - changed only by the update: the new root's version;
   - changed only on the running root since staging: the running root's;
   - files Cybex OS manages (under `/etc/cybexos/`, or marked "Managed by
     Cybex OS"): the new root's, with the running root's copy kept as
     `<file>.cybexos-backup`;
   - machine state (time zone, locale, keyboard, hostname, network
     connections, `machine.json`): always the running root's.

   Anything else changed on both sides, differently, is a conflict (see
   [`/etc` conflicts](#etc-conflicts)).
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

### `/etc` conflicts

A real conflict is a file changed on the running root after the update was
staged and also changed by the update, to something else. It stops the apply
and names the files. Nothing is guessed:

- `/var/lib/cybexos/etc-conflicts.json` lists each conflict, and the new
  package's proposed files wait under `/var/lib/cybexos/etc-conflicts/`.
- The staged root stays ready, with the same review token. The person
  chooses once for all conflicting files:
  - `cybex update apply <id> <token> --etc-conflict keep-mine` keeps the
    running root's files;
  - `cybex update apply <id> <token> --etc-conflict take-new` takes the new
    packages' files.
- `cybex update stage <scope> --etc-conflict keep-mine|take-new` stages again
  with that choice made in advance.

`--etc-conflict` exists only on Arch Linux. `cybex doctor` reports open
conflicts from the same file, and `cybex report` lists them.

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

`/var/lib/cybexos/pending.json` records an applied update until its trial
boot is settled. If it is damaged or can't be read, the updater fails closed:
the update shows `recovery-failed`, and password changes and new updates stay
locked, because it can't tell which root's `/etc/shadow` is current. The
updater keeps the damaged original as `/var/lib/cybexos/pending.json.corrupt*`
and never overwrites a copy it kept before. `pending.json` itself is now only
a lock it wrote. To recover by hand:

1. Check which root is running: `findmnt -n -o SOURCE /` ends in
   `[/@roots/<id>]`.
2. Check that GRUB starts that same root by default and has no trial boot
   waiting: `sudo grub-editenv /efi/EFI/CybexOS/grubenv list` shows
   `saved_entry=cybexos-generations>cybexos-arch-<id>`, with the `<id>` from
   step 1, and `next_entry` is empty or missing. If either differs, restart
   without choosing anything in the boot menu and start again from step 1. A
   waiting trial boots once and is cleared; after that GRUB starts
   `saved_entry`.
3. Look at the kept original, if there is one:
   `sudo ls -l /var/lib/cybexos/pending.json.corrupt*`. Keep it for a bug
   report. Then move the lock — and any leftover boot journal — aside under
   unique timestamped names:
   ```bash
   ts=$(date +%s)
   sudo mv -n /var/lib/cybexos/pending.json "/var/lib/cybexos/pending.json.lock-stub.$ts"
   if [ -e /var/lib/cybexos/arch-boot-journal.json ] || [ -L /var/lib/cybexos/arch-boot-journal.json ]; then
     sudo mv -n /var/lib/cybexos/arch-boot-journal.json "/var/lib/cybexos/arch-boot-journal.json.manual.$ts"
   fi
   ```
   Never move `pending.json` onto `pending.json.corrupt`: that would replace
   the original with the lock. Quarantining `arch-boot-journal.json` keeps the
   next boot from replaying an interrupted boot change after you have verified
   GRUB by hand.
4. Run `sudo cybexos-admin recover` to verify GRUB and clear `recovery-failed`,
   then confirm `cybex update status` shows `idle`. Password changes work again
   at once, and `cybex update stage both` prepares a fresh update.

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

Each `[cybexos]` publication is an immutable generation
(`arch/<channel>/gen/<n>/x86_64/`), listed in the channel manifest
`channels/<channel>.json`. That manifest is signed offline with the project's
Ed25519 release key (`cybexos-release-1`). It names:

- the generation's repository address and a serial that only grows,
- the SHA-256 of the repository database (`dbSha256`) and of its GPG
  signature (`dbSigSha256`),
- the SHA-256 of every package file.

The database signature is mandatory. `arch/repo/publish-repo` refuses to
publish a live generation without one (an unsigned database is allowed only
in a dry-run test bundle), and machines refuse a manifest without
`dbSigSha256`. pacman checks the signature too
(`SigLevel = Required DatabaseRequired` for `[cybexos]`), against the
`cybexos-keyring` package whose hash the manifest holds. The updater refuses
`[cybexos]` data the manifest does not vouch for, in addition to pacman's own
package signatures, and never accepts a serial older than one it has seen
(`/var/lib/cybexos/arch-manifest-state.json`).

### Canary and hold

The former daily canary tested each mirror snapshot in a disposable VM.
Installed Arch systems checked a separate signed hold record before using
the snapshot. No new snapshots are qualified by this repository.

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
