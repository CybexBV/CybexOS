# Ownership and installation contract

Cybex OS has two base operating systems (owner's decision, 2026-12-19):
NixOS, the default, and Arch Linux. Both are chosen at a fresh installation
from the same live ISO and its `cybexos-install`. Neither converts an
installed machine to the other base, and neither provisions any other
operating system. The personal desktop, code and apps rows mean the same on
both bases; the system layers differ and are listed per base below.

## NixOS

`nix/modules` is authoritative for fresh NixOS installations. The ISO imports
these modules plus a live-only profile; both checkout entry points invoke that
ISO's `cybexos-install`.

| Layer | Locations | Update semantics |
|---|---|---|
| Vendor | Nix store; `/etc/cybexos/runtime`; system-profile binaries | Immutable, selected by authenticated Cybex OS input |
| Machine/personal declarations | `/etc/nixos/{flake.nix,flake.lock,machine.nix,local/}` | Root-owned working copy; staged separately; vendor defaults use Nix module priorities |
| Personal desktop | `~/.config/cybexos/{shell.json,plugins.json,displays.json,hypr/user.lua}` | Live preferences; never reconciled by vendor updates |
| Personal code | `~/.local/share/cybexos/{plugins,themes}` | API 1 native/Omarchy packages, retained across system generations |
| Personal apps | Flathub apps in `~/.local/share/flatpak` (data in `~/.var/app`); administrator Flatpaks in `/var/lib/flatpak` | Per account, outside system generations; installed, updated and removed in Software, never by vendor updates |
| Persistent state | Home; `/var/lib`; `/etc/NetworkManager/system-connections`; plugin-data | Independent of system generations; requires application-aware backup/migration |
| Secrets | `/var/lib/cybexos/secrets`; keyring; private runtime credentials | Root directory 0700/files 0600; no plaintext in store, source, argv or logs |
| Deployment records | `/var/lib/cybexos/transactions` | Private immutable source/lock snapshots, archive identities and GC roots |

The machine's flake has one supported stable `nixpkgs` input. Cybex OS follows it
and contributes configuration/assets, not a second host package universe.
Cybex OS has no inputs of its own besides Nixpkgs. Personal inputs
remain separately locked. Native camera source pins have a documented narrow
hardware reason and a removal/requalification policy.

A stage copies the complete personal configuration, updates only selected
inputs, verifies lock ownership and publisher identities, archives inputs,
builds the full system and checks the candidate desktop. Apply requires the
reviewed ID/token and rejects intervening personal edits. Boot/login health
confirms a deployment; an interrupted activation restores coherent configuration
and boot selection. Working edits present at rollback are retained privately.

Nix module list definitions merge; administrator normal definitions override
vendor `mkDefault` values. The primary user's shell uses priority 900 because
NixOS also supplies it with `mkDefault`; a normal administrator definition wins.
Use `mkForce` deliberately, not to hide conflicts.

Routine updates never change `system.stateVersion`. The one exception is
following a stable NixOS branch, and only when the system stays exactly the
same ([the 26.11 move](../nixos-26.11-move.md#systemstateversion)). Each Cybex OS release pins one
Nixpkgs revision in its `flake.lock`, and routine updates move the machine's
Nixpkgs only to that revision or to a snapshot tested with the release (never to
the untested channel head and never backwards; see [docs/updates.md](../updates.md#nixos-packages-on-their-own-schedule)).
When a release moves to the next stable NixOS branch, the updater rewrites the
machine flake's literal `nixpkgs.url` alongside its lock as part of that
qualified update.

## Arch Linux

Arch installations follow Arch's rolling repositories. There is no Nix store:
vendor files are ordinary pacman packages, and each update is a new Btrfs
root snapshot that boots once on trial before it counts. The full design is
in [docs/arch.md](../arch.md).

| Layer | Locations | Update semantics |
|---|---|---|
| Vendor | Packages under `/usr` and `/usr/lib` from Arch's `[core]`/`[extra]` and the `[cybexos]` repository | Owned by pacman; changed only by staging a new root, never edited in place |
| Machine declarations | `/etc/cybexos/machine.json`; the rest of `/etc` | Root-owned; applied by `cybexos-system-apply`; local `/etc` edits survive updates through a 3-way merge |
| Atomic root | `@roots/<id>` holding `/usr`, `/etc`, `/boot` and pacman's database in `/usr/lib/sysimage/pacman` | One snapshot per update; the database travels with the files it describes, so a rollback is coherent |
| Persistent system state | `@var` (with `/var/lib`), `@var_log`, `@var_cache_pacman` | Shared by every root; untouched by update and rollback |
| Home | `@home` | Never touched by updates or rollback |
| Boot | ESP at `/efi`: kernels and initramfs images in `/efi/cybexos/blobs` (named by content hash), GRUB in `/efi/EFI/CybexOS/` | Roots point at blobs by hash, so an old root still boots after a newer one adds files; unused blobs are removed only when no kept root names them |
| Personal desktop, code and apps | Same as NixOS above | Same as NixOS above |
| Secrets | `/var/lib/cybexos/secrets`; keyring; private runtime credentials | Same rules as NixOS: root 0700, files 0600, never in a package, argv or log |
| Deployment records | `/var/lib/cybexos/transactions` | Per-update record of the root ID, mirror snapshot, manifest and result |

`/etc` lives inside each root, so the updater reconciles it. When a root is
staged, it merges three versions of each file: the packaged default the
running root started from, the running root's file, and the new package's
default. Local edits are kept; a conflict stops the stage with the file named
instead of picking a side. Human accounts (`UID >= 1000`) in `passwd`,
`shadow`, `group` and `gshadow` are always copied from the running root, both
when staging and when rolling back, so a password changed after an update is
not lost by a rollback. System accounts follow the packages.

`machine.json` is the machine's own declaration (hostname, primary user,
hardware profile, chosen extras). `cybexos-system-apply` turns it into `/etc`
files and enabled services inside the staged root; it never edits the running
root.
