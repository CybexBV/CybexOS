# Cybex OS on Arch Linux (retired)

Historical reference for older systems. Only NixOS is supported.

When `/etc/cybexos/release.json` has `"base": "arch"`, this computer runs
Cybex OS on Arch Linux. The desktop, apps, preferences and plugins are the
same as on NixOS; the system is installed, updated and rolled back
differently. The ownership rules still hold, with these paths and commands in
place of the NixOS ones.

## Who owns what

- Vendor, read-only: `/usr/lib` (packages, and Cybex OS's lifecycle in
  `/usr/lib/cybexos`), `/usr/share/cybexos` (the desktop runtime, this skill
  and `lib/quickshell-live`), `/etc/cybexos` apart from `machine.json`, and
  the boot partition `/efi` (the standalone GRUB and the kernel blobs).
- The machine's declaration: `/etc/cybexos/machine.json` (hostname, primary
  user, hardware profile, encryption, chosen extras and update cadence). It is
  root-owned and replaces `/etc/nixos`. Prepare a change to it with
  `cybex update stage local`; it is staged and reviewed like an update.
- Desktop preferences, plugins and secrets: as on NixOS
  (`~/.config/cybexos`, `~/.local/share/cybexos/plugins`,
  `/var/lib/cybexos/secrets`).

## Packages and apps

- Arch's repositories come first. Cybex OS's own `[cybexos]` repository sits
  below `[core]` and `[extra]` and holds only Cybex OS and a few free
  packages. There is no AUR. Proprietary apps come from Flathub or from the
  vendor's download, which the machine checks against a published hash.
- `cybex apps search QUERY` and `cybex apps info APP` read Arch's repositories
  and Flathub. `cybex apps install --json --source arch APP` and
  `cybex apps remove --json --source arch APP` stage a checked system update
  *(admin)*. A Flathub app (`--source flathub`) changes this account at once.
- Never change packages with pacman (`-S`, `-Syu`, `-R`, `-U`), `makepkg` or
  an AUR helper such as yay or paru. They would change the running system
  behind the updater's back, where a rollback can't undo them. Looking is
  fine: `pacman -Qi PACKAGE`, `pacman -Ql PACKAGE`, `pacman -Qo FILE`,
  `pacman -Si PACKAGE`.

## Updates

- Arch Linux and Cybex OS update together, from one pinned mirror snapshot:
  `cybex update stage both`. `local` and `firmware` work as on NixOS.
- Staging builds a new Btrfs root snapshot beside the running one. The running
  system never changes. `cybex update apply TRANSACTION REVIEW_TOKEN` makes the
  new root start at the next restart, as a trial: if it doesn't reach a healthy
  login, the computer goes back to the previous root by itself. Tell the
  person a restart finishes the install; never restart for them.
- Two waits are not errors. A `rebuildHold` means a `[cybexos]` package is
  being rebuilt for newer Arch libraries. A `hold` means the daily check of
  today's Arch packages failed. Updates continue by themselves; don't work
  around either one.
- Out-of-tree kernel modules (NVIDIA, the optional XPS camera) build inside
  the staged root. If one fails, staging stops and the running system stays as
  it is. The kernel is always Arch's unmodified `linux` package.
- Background updates run weekly by default (`cybex update automatic`).

## Disk space, region and boot

- `cybex cleanup preview` and `cybex cleanup run` *(admin)* remove old system
  snapshots and the kernels only they use. `cybex cleanup policy` applies at
  once, with no restart. Never delete a root snapshot with `btrfs subvolume
  delete`.
- `cybex region set` applies a timezone at once and a language at the next
  sign-in.
- Never run `grub-install` or `grub-mkconfig`, and never edit `/efi`: the
  updater writes the boot entries.

## Recovery

`cybex update history` lists the kept roots: the running one, the previous
one, and at most one staged. `cybex update rollback` *(admin)* makes the
previous root the default at the next restart; it is the person's decision.
Human-account passwords carry over, so a newer password survives it. `/home`
and `/var` are kept apart from the roots, so a rollback never undoes
application data.
