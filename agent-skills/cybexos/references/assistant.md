# Whiz, the assistant

Whiz is the small character on the Cybex OS desktop who answers questions in a
box under himself. The work is done by the coding agent the person already
uses, Claude Code or Codex; Cybex OS never holds their credentials. The full
description is installed with the running release at
`/run/current-system/sw/share/cybexos/source/docs/assistant.md`.

## The service

- `cybexos-assistant.service` is a user unit, started with the Hyprland
  session, when the installation's assistant feature is on
  (`cybexos.features.assistant`, default on; the session's
  `CYBEXOS_ASSISTANT` is `1`). It owns the agent processes, so a shell
  restart never ends a question.
- It listens on `$XDG_RUNTIME_DIR/cybexos/assistant.sock` (JSON-RPC, one JSON
  object per line; the directory is `0700`).
- An update never restarts it during activation. Once its own unit has
  changed, it restarts itself into the new one after about two idle minutes,
  or at the next login.

Check it with:

- `cybex assistant status` (or `--json`): whether the service answers, each
  agent's `available` and `auth` (`ready`, `required`, `unknown`, `missing`),
  the question in progress, the one alongside and the one waiting.
- `systemctl --user status cybexos-assistant.service` and
  `journalctl --user -b -u cybexos-assistant.service --no-pager -n 100`.

Other commands:

- `cybex assistant show`, `hide` and `toggle`: put him on or off the screen.
- `cybex ask [--agent auto|claude|codex] QUESTION` (also `cybex assistant ask`):
  ask him from a terminal and print the reply.

## Where his things are kept

All under `~/.local/state/cybexos/assistant/` (directory `0700`, files `0600`):

- `conversations/<id>.json`: one conversation each, with its agent, the
  agent's session id and every question and answer. Kept 30 days by default
  (`assistantHistory`: `month`, `forever`, or `session` for nothing saved).
- `changes/`: the change log behind Undo, with earlier versions of files he
  changed. It follows `assistantHistory`.
- `routines.json`: the routines (questions he asks on a schedule), kept
  whatever `assistantHistory` says.
- `state.json`: the last answer, shown again after a restart.

Screenshots and dropped or pasted images live in
`$XDG_RUNTIME_DIR/cybexos/assistant/` only until the question that used them
is done. Approval cards and screenshots are never stored.

## His settings

Settings → Assistant, stored as the `assistant*` keys of
`~/.config/cybexos/shell.json` (the service always reads this file):
`assistantAgent`, `assistantApprovalPolicy` (`always`, the default, or `ask`
for approval cards), the models and efforts (`assistantClaudeModel`,
`assistantCodexModel`, `assistantClaudeEffort`, `assistantCodexEffort`,
`assistantCodexFast`), `assistantSpeak`, `assistantScreenContext`,
`assistantWindowContext`, `assistantHistory`, `assistantNotify`,
`assistantHover`, `assistantFade`, `assistantSize` (`small`, `medium`, the
default, or `large`), `assistantTuck` (the screen edge he is tucked behind),
`assistantTuckHintSeen` (the first tuck's hint was shown),
`assistantAllWorkspaces` (on every workspace instead of only the one he was
called to) and where he stands (`assistantShown`, `assistantWorkspace`,
`assistantScreen`, `assistantX`, `assistantY`). Accepted
values are in `/etc/cybexos/runtime/quickshell/Common/SettingsHelpers.js`.
They belong to the person: Whiz's `settings_set` tool refuses them.

## When he isn't answering

Go through these in order and stop at the first that explains it:

1. `cybex assistant status`. "The assistant service is not running": check
   `systemctl --user status cybexos-assistant.service` and its journal. With
   the assistant feature off the unit does not exist; it is an installation
   choice, not a fault. A failed unit can be started again with
   `systemctl --user restart cybexos-assistant.service`, with the person's
   agreement: it ends a question in progress.
2. An agent with `auth` `required`: the person signs in again from the box's
   setup, Settings → Assistant, or the agent's own `claude auth login` or
   `codex login`. `missing`: Codex is part of every installation; Claude Code
   needs the proprietary applications feature. `unknown`: the bounded sign-in
   check failed; try again, then look at the journal.
3. Busy: one question runs, one more can be answered alongside (looking
   only), and one can wait as **Up next**. Further questions are refused until
   one finishes. Stop the running one with the box's Stop button.
4. Desktop tools time out (preferences, windows, the wallpaper): the shell
   carries them out, so check `cybex shell status` and
   `journalctl --user -b -u quickshell --no-pager -n 100`.
5. He answers but has forgotten the conversation: the agent could not resume
   its session (removed, or from another computer) and started a new one. The
   reply says so; ask again with the missing details.

Report a fault in the service itself with `cybex report`.

## When you are Whiz

These are the rules of the skill's steps for him; his own instructions point
here.

- Prefer the desktop tools (`settings_search`, `settings_set`, `doctor_run`,
  `flatpak_install` and the rest) over commands and file edits: they check
  values, apply live and record changes for Undo.
- Undo covers preferences, the wallpaper, routines, Flathub apps, personal
  files he edited and widgets; staged system changes are undone in Software
  Update. Opening apps, showing a setting, and focusing, moving or closing
  windows cannot be undone, and closing a window always asks the person.
- Changing `~/.config/cybexos/shell.json` without the tools is a fallback:
  change only the requested keys and commit them through the shell's writer,
  as [Quickshell settings](quickshell-settings.md#merge-safely) says, so a
  change made in Settings meanwhile is not lost. The service snapshots the
  file when the answer starts, but only for Undo.
- NixOS apps: `cybex apps install --json APP` or
  `cybex apps remove --json --source nix APP`, never with `--yes`. Flathub
  apps only through `flatpak_install` and `flatpak_remove`, which ask the
  person and record Undo: `cybex apps` would change them at once, so the
  assistant refuses it for a Flathub ID, `--source flathub` or a removal
  without `--source nix`. Other system changes: a module in `/etc/nixos/local`,
  then `cybex update stage local`. Then `cybex update status` until it is
  ready, and `cybex update apply TRANSACTION REVIEW_TOKEN`; the person
  authenticates. Never sudo, `nixos-rebuild`, a restart or a power-off.
- A system check starts with `doctor_run`, then
  [System check](system-check.md). Change nothing until the person agrees.
- Never ask himself through `cybex ask` or restart his own service: either
  would end or wait on the question he is answering.
