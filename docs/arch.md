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

`arch-canary.yml` runs daily (owner's decision, 2026-12-19). It stages an
update from the newest daily snapshot of Arch's archive
(`https://archive.archlinux.org/repos/YYYY/MM/DD/`) in a disposable VM,
trial-boots it and checks the desktop. Arch publishes a day's folder around
12:45 UTC; a run before that tests the day before. It publishes its verdict as a second,
separate record, `channels/<channel>-hold.json`, signed with the canary's own
key (`arch-canary-1`). That key can only sign hold records: it can never sign
a channel manifest, and the release key never signs a hold record.

- **Pass:** the record is open (`hold: false`) and names the snapshot it
  tested (`testedSnapshotUrl`). Machines then stage from exactly that day of
  the archive, not from a live mirror, so they get what the canary booted.
- **Failure:** the record holds (`hold: true`, with a reason). Machines skip
  staging until the next pass, and the updater says why. The offline manifest
  can hold a channel too; a canary pass never lifts that.
- **Order only moves forward.** The hold record has its own growing serial,
  and its tested snapshot date may not go back. Each machine records the
  newest of both it has seen (`holdChannels`, `testedSnapshotDates` in
  `arch-manifest-state.json`) and refuses anything older.
- **Fail closed.** While a canary key is active (built in, or provided for a
  test), the hold record must be there and verify. Without an active canary
  key the updater and installer refuse the channel outright, unless a test
  medium sets `CYBEXOS_ALLOW_UNPROVISIONED_CANARY=1`.
- **Calm pause when it goes quiet.** A hold record is valid for 48 hours from
  when it was issued; the daily canary renews it. A missing (HTTP 404) or
  expired record pauses updates the same way a hold does: Software Update
  shows a calm "Updates paused while today's Arch snapshot is checked", not an
  error, and staging resumes once a fresh record arrives.
- It publishes no release and pushes nothing to `main`. NixOS release checks
  stay manual (dispatched `nixos.yml`, see [releasing.md](releasing.md)).

### Daily upload credentials

The GitHub Actions environment `arch-canary` allows only the `main` branch.
Use a dedicated Cloudflare R2 token with Object Read & Write access only to
`cybexos-downloads`. Store the bucket's default S3 endpoint and the token's
two S3 credentials as environment secrets `CYBEXOS_R2_ENDPOINT`,
`CYBEXOS_R2_ACCESS_KEY_ID` and `CYBEXOS_R2_SECRET_ACCESS_KEY`. Keep the shared
host credentials off GitHub. The signing secret `CYBEXOS_CANARY_SIGNING_KEY`
must match `lifecycle/cybexos/arch-canary-1.pub`.

After rotation, run **Arch canary** on `main` with uploads enabled. Check
that each channel's signed safety record advances and names the tested
repository and snapshot. A passing VM with missing credentials fails the
job. For a test with no writes, dispatch with `apply_hold=false`.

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

The shared live ISO installs both bases. Once it is online, the installer's
service asks in the background whether Arch Linux can be installed today, from
the same signed records the review uses (`cybexos-install --arch-availability`):
at the start, every 30 minutes and when the person picks Arch. Its answer is
`ok`, `hold` (a hold, or a canary record that is missing or expired) or
`unreachable` (the records could not be fetched or checked). It informs the
screen only; the review below decides.

When the person picks Arch Linux:

1. **Review.** The installer fetches and verifies the channel manifest and
   the canary's hold record, and refuses a held channel. The review binds the
   generation it showed: the manifest serial, the repository, the mirror, the
   hold record's serial and the tested snapshot. The confirmation token
   carries that binding.
2. **Downloads, nothing erased yet.** It downloads Arch's
   `archlinux-bootstrap` tarball from an ordinary Arch mirror and verifies it
   against Arch's release signing key before unpacking it. The ISO doesn't
   carry an Arch system, so it never installs a stale one. It then downloads
   the `[cybexos]` database (and its signature) and checks both against the
   manifest's hashes. The checked copy stays in the bootstrap, at
   `/var/lib/cybexos-install/repo`, for pacstrap to read. pacman reads it as
   its unprivileged download user (`alpm`), so every directory down to it is
   `0755` and each file `0644`, whatever the installer's own private umask.
   With proprietary applications enabled (the default), the installer also
   downloads native 1Password directly from its maker and checks its hash
   against the recipe in the verified `cybexos-system` package before erasing.
3. **Recheck before erasing.** Both signed records are fetched again: none
   may be older than before, the manifest serial must be the reviewed one
   (a mirrored `[cybexos]` has one address for every generation), and a new
   hold stops the installation. The installer also checks that pacman's
   download user can read the verified database. Any failure stops here with
   "Nothing has been erased".
4. **Disk.** It partitions and formats the disk (ESP, optional LUKS, Btrfs
   with the subvolumes above).
5. **Packages.** Inside the bootstrap, pacstrap installs the base system, the
   `linux` kernel and Cybex OS into `@roots/<first-id>`. Arch's packages come
   from the canary's tested snapshot; `[cybexos]`'s database comes only from
   the verified copy, and its packages are checked against it. The installed
   machine's own `/etc/pacman.d/mirrorlist` names the ordinary mirror; later
   updates pin each stage to the snapshot of the day.
   With proprietary applications enabled, the installer checks that Welcome
   can find the native 1Password launcher and that the browser helper has the
   required permissions. Software offers the same native package because the
   Flatpak cannot connect to Chrome.
   Existing Flatpaks remain available to update or remove.
   The screen counts pacman's packages as they arrive in the new root
   ([the package count](installation.md#the-package-count)).
6. **Settings.** The same steps as an update follow: `machine.json`, DKMS,
   `/etc`. The chosen locale is enabled in `/etc/locale.gen`, `locale.conf`
   names it, and `locale-gen` builds it in the new root; the installation
   stops if `locale -a` does not then list it. The Orca screen reader is
   installed and off by default. To turn it on at login and start it now,
   run `systemctl --user enable --now orca.service`.
   `machine.json` holds the keyboard: the console keymap (`keyboard`), the XKB
   layout (`desktopKeyboard`) and its variant (`desktopKeyboardVariant`, left out
   without one). The login screen uses the XKB one through
   `/etc/cybexos/weston.ini`, when this root's XKB data has it. The Wi-Fi network
   of the installation is kept
   ([network](installation.md#network)).
7. **Boot.** The installer selects the Cybex OS Plymouth theme before building
   the initramfs, including the disk unlock screen on encrypted installations.
   It writes the standalone GRUB and the blob store to `/efi` and
   marks the first root confirmed.

Installer settings for testing and special set-ups:

- `CYBEXOS_EXTRA_KERNEL_PARAMS` (whitespace-separated), `--serial-console`
  and a plan's `extraKernelParams` add kernel parameters to every boot entry,
  for example a serial console in VM qualification. They are saved in
  `machine.json`, so later roots keep them. They are checked by
  `machine.json`'s own validator, so the installer and the updater accept the
  same ones: at most 16, and never one that sets what Cybex OS decides itself
  (the root, `init`, disk unlock, security modules, lockdown, mitigations, or
  a rescue or emergency target).
- `CYBEXOS_ARCH_MIRROR` chooses the Arch mirror; it then also serves
  pacstrap instead of the tested snapshot.
- `CYBEXOS_ARCH_REPO_URL` downloads `[cybexos]` from a mirror. Its database
  must still match the signed manifest, and the machine keeps the signed
  address.
- `CYBEXOS_TEST_CA_FILE` names a PEM certificate authority that only the
  bootstrap trusts, for a VM test's local HTTPS mirror. It is installed
  right before pacman's first download; the new root never gets it.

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
