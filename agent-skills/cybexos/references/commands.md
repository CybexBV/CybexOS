# Commands and recovery

Human-readable output is the default across `cybex`; add `--json` for
machine-readable JSON (and structured `{"error": ...}` errors on stderr).

Commands marked *(admin)* ask for administrator authentication through the
system dialog; the rest run as the person. `cybex --help` lists the public
commands; any other subcommand is the desktop apps' hidden plumbing, not for
people or agents.

The commands are the same on Arch Linux. What differs there (one combined
update source, `--source arch` for apps, `/etc/cybexos/machine.json` for
`local`, a restart to finish an update) is in [Arch Linux](arch.md).

## Overview and this computer

- `cybex status [--json]`: quick read-only overview of Cybex OS, updates,
  storage, backup, desktop shell and region.
- `cybex version [--json]` (or `cybex -V`): the installed Cybex OS version.
- `cybex hardware [--json]`: read-only hardware inventory and the matched
  hardware profile and its support status. Detection is not qualification.
- `cybex doctor [--json]`: the read-only system check
  ([System check](system-check.md)).
- `cybex report [--output PATH] [--json] [--no-browser]`: collect a redacted
  diagnostic archive for a bug report. It never uploads anything; the person
  reviews the archive and attaches it.

## Updates

- `cybex update [--scope SCOPE] [-y] [--no-apply]`: guided check, prepare,
  review and apply.
- `cybex update check [--cached] [--json]`: Cybex OS release status and the
  NixOS packages (Nixpkgs revision) that release was checked with.
  `--cached` reuses GitHub answers from the last 3 hours.
- `cybex update tools [--check | --rollback claude-code|codex] [--json]`: update
  Claude Code and Codex for this account, without a password, a system update
  or a restart. Never with sudo. `--rollback` goes back one version and never
  takes that one again. A timer does this every two hours; new sessions use
  the new version. Not on Arch Linux, where both come with the system update.
- `cybex update stage SCOPE [--no-wait] [--json]` *(admin)*: build and validate
  a staged complete configuration, preserving the working configuration.
  Scopes:
  - `both`: the newer Cybex OS release together with the Nixpkgs revision it
    pins (the normal update). If it fails, it falls back to the release alone.
  - `cybexos`: the release alone, on the NixOS packages the machine has now.
  - `upstream`: NixOS packages alone, moved to the newest snapshot tested with
    the installed release, or to that release's pinned revision. Refused when
    only a newer release brings newer packages: prepare it with `both`.
  - `local`: the personal configuration in `/etc/nixos/local`, with no input
    moved.
  - `firmware`: device firmware updates from fwupd's signed metadata. Firmware
    writes happen outside Nix generations and are not undone by a rollback.
  Nixpkgs never moves to the channel head or backwards; it moves only to a
  revision tested with the installed release. Never run `nix flake update` on the
  machine flake.
- `cybex update status [--json]`: durable progress, actual closure changes, the
  readable `highlights` summary, errors, restart needs, transaction ID, review
  token and the `automatic` policy. A non-empty `desktopRestart` says that
  applying restarts the desktop shell or, later, the assistant; tell the
  person before applying. Adding or removing apps restarts neither.
- `cybex update apply [ID TOKEN] [-y] [--json]` *(admin)*: supervised
  activation of the reviewed build.
- `cybex update log [ID]`: the build log of a deployment (default: the
  current one), as plain text. No password in the administrator's own
  session.
- `cybex update history [--json]`: retained deployment identities and recovery
  state.
- `cybex update confirm [--json]` *(admin)*: after an explicit reboot and
  authenticated desktop login, check boot/services/Hyprland/Quickshell and
  retain the known-good system. The signed-in desktop normally requests this
  itself.
- `cybex update automatic [prepare|apps|tools|confirm on|off] [--json]`: configure
  background preparation and trial-boot confirmation (both on by default).
  The optional `apps` policy installs verified updates of apps such as Google
  Chrome and 1Password when nothing else changes, no restart is needed and
  preparation is on. These require authorization. `tools` is this account's
  own choice for Claude Code and Codex (on by default) and requires none.
- `cybex update channel [stable|beta] [--json]`: show or choose the Cybex OS release
  channel (machine policy; changing it asks for authorization). Beta gets new
  Cybex OS releases first. A
  `cybexos` source in state `ahead` runs a newer version than its channel's
  newest release and waits for the next one; it is not an error.
- `cybex update packages [daily|weekly|release] [--json]`: show or choose how
  often NixOS packages update (NixOS only; machine policy, changing it asks for
  authorization). `daily` is the default: the newest packages that passed Cybex
  OS's own tests. `weekly` waits a week longer; `release` takes them only with a
  Cybex OS release.
- `cybex update discard [ID] [--json]` *(admin)*: discard an unapplied preview or dismiss a
  finished failure, keeping its files and logs.
- `cybex update rollback [ID] [--json]` *(admin)*: restore the pending or
  selected deployment's previous system and configuration. No automatic reboot
  or application-data rollback is implied. The person's decision.
- `cybexos-software-update`: open the Software Update app, which also prepares
  and installs device firmware.

## Apps

- `cybex apps list [--all] [--source all|nix|flathub] [--json]`: installed apps.
- `cybex apps search [QUERY] [--source all|nix|flathub] [--json]`: search
  NixOS packages and Flathub.
- `cybex apps info APP [--source auto|nix|flathub] [--json]`: details,
  including whether a NixOS app is prebuilt.
- `cybex apps install APP… [--source auto|nix|flathub] [-y] [--json]`: a NixOS
  app is staged as a reviewed change *(admin)* and applied after the review
  (`-y` skips the question; `--json` returns as soon as preparation started,
  then follow `cybex update status`). A Flathub app (an ID such as
  `org.gimp.GIMP`, or `--source flathub`) installs for this account at once.
- `cybex apps remove APP… [--source auto|nix|flathub] [-y] [--json]`: the
  same for removing.
- `cybex apps updates [--json]`, `cybex apps update [APP_ID…] [--json]`:
  check for and install Flathub app updates.

## Disk space and backups

- `cybex cleanup status [--json]`: disk space and the cleanup policy
  (read-only).
- `cybex cleanup preview [--json]` *(admin)*: how much space old system
  versions would free.
- `cybex cleanup run [-y] [--json]` *(admin)*: preview, then remove old
  generations. Never run `nix-collect-garbage` instead.
- `cybex cleanup pin DEPLOYMENT [on|off]`, `cybex cleanup policy [--automatic
  on|off] [--keep-confirmed N] [--keep-days N] [-y]`, `cybex cleanup resume`
  *(admin; `policy` without options only shows it)*: keep a recovery
  deployment, change retention (staged and reviewed like an app install),
  resume an interrupted cleanup.
- `cybex backup status [--json]`, `cybex backup snapshots [--json]`: the last
  and next backup, and the list of backups.
- `cybex backup setup local|sftp TARGET [PATH] [--existing] [--json]`: choose
  where encrypted backups of the home folder go; `cybex backup confirm-key`
  and `cybex backup recovery-key [--json]` record or replace the recovery key.
- `cybex backup now`, `cybex backup automatic on|off`, `cybex backup excludes`:
  back up now, turn daily backups on or off, list what is left out.
- `cybex backup restore [SNAPSHOT] [--path PATH] [--open]`: restore into a new
  folder in `~/Restored`; it never overwrites files in place.

## Region

- `cybex region [status|timezones|locales] [--json]`: view timezone, locale
  and the choices.
- `cybex region set [--timezone ZONE] [--locale LOCALE] [-y] [--json]`
  *(admin)*: stage a timezone or locale change as a reviewed change, like an
  app install (`cybex region set --timezone Europe/Amsterdam`).

## The desktop, agents and the assistant

- `cybex shell status|safe|recover [--json]`: desktop shell health and
  crash-loop safe mode.
- `cybex plugin list|enable|disable|set|add|update|clone|remove|move-widget|reload|restart …`:
  personal widgets and plugins ([User widgets](user-widgets.md)).
  `cybex plugin reload` rescans plugin folders at once.
- `cybex theme …`: list and apply named themes (`cybex theme apply ID`).
- `cybex agent [--window] [--pick]`: launch the person's coding agent in a
  terminal: Codex, Claude Code (with the proprietary applications feature)
  or an OpenCode the person installed, which Cybex OS no longer bundles; `cybex agent
  get|set [opencode|claude|codex]|unset|list` shows or chooses the default,
  and `cybex agent prompt TEXT` starts it with a prompt.
- `cybex ask [--agent auto|claude|codex] QUESTION`: ask Ask Cybex from the
  terminal and print its reply (the same as `cybex assistant ask`).
- `cybex assistant status [--json]`, `cybex assistant show|hide|toggle`:
  the assistant service's state, and opening or closing the Ask Cybex panel
  ([Ask Cybex, the assistant](assistant.md)).

Read the error and transaction status before retrying. Interrupted staging
retains the working system. Interrupted activation is recovered at boot. A trial
boot leaves the previous generation as the persistent boot default until fresh
boot and login health pass. If a trial fails before userspace, reboot and choose
the previous generation; automatic reboots are disabled. Boot the installation
ISO for offline recovery if the firmware cannot find a retained generation.

Persistent credentials, NetworkManager profiles, databases and widget data
remain in place through rollback. Back up and test explicit data migrations
before a future service/schema change; rolling system code back does not undo
data writes. Do not downgrade a database or rewrite an unknown newer schema.

Use the user's normal desktop commands for screenshots (`screenshot region`, or
`omasnap FILE` to annotate an existing image), recording (`screen-record`), OCR
(`screen-ocr`) and file sharing (`localsend-share`).
Do not capture or transmit private material without an authorized task.
