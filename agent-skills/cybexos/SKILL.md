---
name: cybexos
description: Customize or maintain a Cybex OS Hyprland/Quickshell desktop on NixOS or Arch Linux, including personal packages, services, VPNs, widgets, settings, staged updates and recovery. Use on supported Cybex OS installations; not for unrelated NixOS or Arch Linux hosts.
---

# Cybex OS

Read `/etc/os-release` and `/etc/cybexos/release.json` before making changes.
When its `base` is `arch`, this computer runs Cybex OS on Arch Linux: read
[Arch Linux](references/arch.md) first. Its paths and commands replace the
NixOS ones below, and pacman, makepkg and AUR helpers never change packages.
On NixOS (no `base`, or `nixos`), the supported machine configuration is
`/etc/nixos/flake.nix` and its `flake.lock`; `/etc/nixos` is the machine-owned
working-configuration symlink.
Read its modules and applicable repository instructions. A checkout is vendor
source, not the personal configuration of the running desktop.

Choose the owner before editing:

- Vendor: `/nix/store`, `/etc/cybexos/runtime` and
  `/run/current-system/sw/share/cybexos`. Inspect read-only. Personal changes
  never require editing these files or forking Cybex OS.
- Machine/personal declarations: `/etc/nixos/local/*.nix`, imported by
  `local/default.nix`. Add packages, services and VPN definitions here.
  Normal Nix definitions override vendor `mkDefault` values. Preserve unrelated
  declarations and inputs; do not replace entire files with a small example.
- Desktop preferences: `~/.config/cybexos/shell.json`, `displays.json` and
  `hypr/user.lua`. Preferences apply without rebuilding the operating system.
  Read [Quickshell settings](references/quickshell-settings.md) before edits.
- Plugins: personal code, preferences, placement and data are separate from
  the vendor runtime. Read [User widgets](references/user-widgets.md), use the
  API 1 contract and `cybex plugin` for native or Omarchy plugins. Personal QML
  must not import private shell types. Plugins are trusted code, not sandboxed.
- Secrets/state: `/var/lib/cybexos/secrets` (root `0700`, files `0600`),
  persistent service directories, and the person's home. Use `privateKeyFile`,
  `LoadCredential` or the service's documented runtime secret API. Never put
  secret values or `builtins.readFile` of a secret in a flake, Nix string,
  source archive, command argument, log, or public repository.

For packages, services or a VPN, read
[Personal declarations](references/managed-configuration.md). NetworkManager
profiles and credentials may instead use its persistent system D-Bus APIs;
do not copy a credential into a Nix declaration.

Apps go through `cybex apps`: `cybex apps search QUERY` and `cybex apps info
APP` read NixOS and Flathub, and `cybex apps install APP` or `cybex apps remove
APP` stage a NixOS app as a reviewed change (add `--json` to return as soon as
preparation starts; `--yes` would apply without the review). With the
default `--source auto`, an install takes a Flathub ID such as `org.gimp.GIMP`
from Flathub and a removal may match an installed Flathub app; pass
`--source nix` to be sure the change is a staged NixOS one. A desktop app
NixOS has not prebuilt may come from Flathub instead: sandboxed, for the
signed-in account only, outside system generations and rollback.
`cybex apps search QUERY --source flathub` and `cybex apps info ID --source
flathub` read Flathub; `cybex apps install --source flathub ID` and `cybex apps
remove --source flathub ID` need no administrator and take effect right away,
so name the app and its source to the person first. Plain downloaded Linux
programs and AppImages run through nix-ld and binfmt; anything that installs
services or kernel modules still needs a Nix declaration.

Preview a requested system change through `cybex update stage local`. This
builds the complete configuration and checks the candidate desktop. Inspect
`cybex update status`, including actual package changes and errors. Apply only
the reviewed `transaction` and `reviewToken` using
`cybex update apply TRANSACTION REVIEW_TOKEN`. An authorized request to make
and apply a customization covers this workflow; a diagnostic request does not.
Never substitute a direct `nixos-rebuild switch` or manual lock refresh for the
supported lifecycle. Explain required administrator authentication.

When asked to check this computer, or about a hardware, driver, sound,
storage, service or desktop problem, run the read-only `cybex doctor --json`
first and read [System check](references/system-check.md). Propose fixes;
change nothing until the person agrees.

This skill is a link to the installed release's copy, so it
follows updates. A personal copy put in its place does not update; `cybex
doctor` flags one that is older than the installed skill.

For updates, select a scope explicitly. NixOS packages (Nixpkgs) update on
their own schedule, daily by default (`cybex update packages`): the machine
moves only to a revision tested with the Cybex OS release it runs, never to the
untested channel head and never backwards. `both` installs the newer release
with the newest packages tested with it; `cybexos` installs the release alone on the packages the
machine already has; `upstream` moves only the NixOS packages, and is refused
when only a newer release brings newer ones (prepare that release with `both` instead); `firmware` prepares device
firmware from fwupd. Personal inputs are updated only on a separate explicit
request. When a combined update fails, for example on a package NixOS hasn't
built yet, it falls back to the release alone (`stage cybexos`); never remove
modules or widgets to make a build pass. Keep `system.stateVersion` unchanged.
Read [Commands and recovery](references/commands.md) when applying or recovering.

The desktop assistant is Ask Cybex. When you are answering in Ask Cybex, or
the person asks about it (it isn't answering, where its history is kept, its
settings), read [Ask Cybex, the assistant](references/assistant.md).

All live Quickshell tests must source the installed
`/run/current-system/sw/share/cybexos/lib/quickshell-live` and run `qs_live_begin`
and `qs_live_end`. In a checkout use `tests/lib/quickshell-live`. The managed
service's MainPID must be the sole `qs` PID and its current journal must be
clean. Never use `pkill qs` or launch a second menubar. Preview personal plugin
code in an isolated test environment, or use the managed service under these
guards when the user has authorized a live test.

Report what changed, the preview/build and health results, persistent data
impact, and any required user-selected restart. Never reboot without an
explicit preference or instruction. Generation rollback restores system code
and configuration; it does not roll back credentials or application databases.
