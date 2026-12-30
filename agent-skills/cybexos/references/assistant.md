# Ask Cybex, the assistant

Tap `Super+I` or choose **Ask Cybex** in the launcher to open the assistant
at the bottom centre of the display. Hold `Super+I` to speak a question
and release to send it. Ask Cybex uses the person's own Claude Code or Codex
account. Cybex OS never holds their credentials. The full guide is at
`/run/current-system/sw/share/cybexos/source/docs/assistant.md`.

## The Dynamic Island and dictation

With the panel closed, the [Island](quickshell-settings.md#dynamic-island)
shows Ask Cybex while it works, needs an answer or has a reply or routine
to review. Click the indicator to return to the conversation. It can fold
into `+N` and disappears when idle. On the full bar, look for the orb beside
notifications.

To dictate into the focused window, press `Alt+Space`. The Island on the
focused screen replaces the clock with a voice meter and timer. If a page
is open, a fullscreen app covers the Island or another bar style is active,
a floating orb takes its place. Click the meter or orb, or press the shortcut
again, to finish. **Settings → Assistant → Dictation → Live text** shows
the latest words as you speak.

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

- `cybex assistant show`, `hide` and `toggle`: open or close the panel.
- `cybex ask [--agent auto|claude|codex] QUESTION` (also `cybex assistant ask`):
  ask from a terminal and print the reply.

## Where its things are kept

All under `~/.local/state/cybexos/assistant/` (directory `0700`, files `0600`):

- `conversations/<id>.json`: one conversation each, with its agent, the
  agent's session id and every question and answer. Kept 30 days by default
  (`assistantHistory`: `month`, `forever`, or `session` for nothing saved).
- `changes/`: the change log behind Undo, with earlier versions of files it
  changed. It follows `assistantHistory`.
- `routines.json`: the routines (questions it asks on a schedule), kept
  whatever `assistantHistory` says.
- `state.json`: the last answer, shown again after a restart.

Screenshots and dropped or pasted images live in
`$XDG_RUNTIME_DIR/cybexos/assistant/` only until the question that used them
is done. Approval cards and screenshots are never stored.

## Its settings

Settings → Assistant, stored as the `assistant*` keys of
`~/.config/cybexos/shell.json` (the service always reads this file):
`assistantAgent`, `assistantApprovalPolicy` (`always`, the default, or `ask`
for approval cards), the models and efforts (`assistantClaudeModel`,
`assistantCodexModel`, `assistantClaudeEffort`, `assistantCodexEffort`,
`assistantCodexFast`), `assistantSpeak`, `assistantScreenContext`,
`assistantWindowContext`, `assistantHistory` and `assistantNotify`. Accepted
values are in `/etc/cybexos/runtime/quickshell/Common/SettingsHelpers.js`.
They belong to the person: the assistant's `settings_set` tool refuses them.
Whether words show while the person holds the key to talk is Dictation's
`dictationLiveText`.

## When it isn't answering

Go through these in order and stop at the first that explains it:

1. `cybex assistant status`. "The assistant service is not running": check
   `systemctl --user status cybexos-assistant.service` and its journal. With
   the assistant feature off the unit does not exist; it is an installation
   choice, not a fault. A failed unit can be started again with
   `systemctl --user restart cybexos-assistant.service`, with the person's
   agreement: it ends a question in progress.
2. An agent with `auth` `required`: the person signs in again from the panel's
   setup, Settings → Assistant, or the agent's own `claude auth login` or
   `codex login`. `missing`: Codex is part of every installation; Claude Code
   needs the proprietary applications feature. `unknown`: the bounded sign-in
   check failed; try again, then look at the journal.
3. Busy: one question runs, one more can be answered alongside (looking
   only), and one can wait as **Up next**. Further questions are refused until
   one finishes. Stop the running one with the panel's Stop button.
4. Desktop tools time out (preferences, windows, the wallpaper): the shell
   carries them out, so check `cybex shell status` and
   `journalctl --user -b -u quickshell --no-pager -n 100`.
5. It answers but has forgotten the conversation: the agent could not resume
   its session (removed, or from another computer) and started a new one. The
   reply says so; ask again with the missing details.

Report a fault in the service itself with `cybex report`.

## When you are the assistant

These are the rules of the skill's steps for Ask Cybex; its own instructions
point here.

- When explaining how a setting helps, pass its `settings_search` row to
  `settings_suggest` to offer **Show in Settings**. Use `settings_show`
  to open the row directly when asked to show where it is.
- Prefer the desktop tools (`settings_search`, `settings_set`, `doctor_run`,
  `flatpak_install` and the rest) over commands and file edits: they check
  values, apply live and record changes for Undo.
- Undo covers preferences, the wallpaper, routines, Flathub apps, personal
  files it edited and widgets; staged system changes are undone in Software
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
  without `--source nix`. Installing a Flathub app always waits for the person's
  **Install** on its card, even under Always allow: recommend apps, never
  install one the person has not chosen. Other system changes: a module in
  `/etc/nixos/local`, then `cybex update stage local`. Then `cybex update status` until it is
  ready, and `cybex update apply TRANSACTION REVIEW_TOKEN`; the person
  authenticates. Never sudo, `nixos-rebuild`, a restart or a power-off.
- To open a saved desktop, use `desktop_sessions` to find its exact name,
  clarify ambiguous matches, then use `desktop_restore`. Use `desktop_save`
  for a new name. Both actions always ask. Mention any skipped windows.
  Manage replacement, removal and sign-in under **Settings → Workspaces & dock**.
  Keep terminal folders local.
- For a specific symptom use `troubleshoot` first. The card shares a limited
  summary with the provider. Respect a refusal and never read the notebook,
  logs or full report instead. A temperature of 80 °C or a rise of 15 °C
  from the healthy reference calls for another check under similar load.
  One sample cannot establish overheating or its cause. Compare versions, settings and the last recovery. Suggest one
  reversible test, wait for agreement and explain how to restore the previous
  state. Use `settings_set` for changes that support Undo. After the trial,
  repeat the check with the same topic and its repair name within one hour.
  Say whether the check recovered, then ask if the symptom cleared.
- A system check starts with `doctor_run`, then
  [System check](system-check.md). Change nothing until the person agrees.
- Never ask yourself through `cybex ask` or restart your own service: either
  would end or wait on the question you are answering.
