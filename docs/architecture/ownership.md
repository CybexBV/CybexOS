# Ownership and installation contract

Cybex OS supports fresh installations on NixOS only. The live ISO and its
`cybexos-install` worker use the same installation contract. They do not
convert existing systems.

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
