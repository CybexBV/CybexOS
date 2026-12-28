# Cybex OS Assistant

The assistant is **Ask Cybex**: a glass panel at the bottom centre of the
display. Ask it about Cybex OS by typing, or by holding a key and talking. It
can change desktop preferences, create personal widgets, prepare system
changes for review, write small programs and answer general questions. The
work is done by the coding agent the person already uses: Claude Code or
Codex. Cybex OS never stores their credentials.

The assistant is summoned, never proactive. It does not watch the screen,
listen or speak unless asked to for one question. Its notifications, its
suggestions and its routines all follow something the person did or set up
themselves. Nothing floats over the desktop while it is closed: the panel
opens when asked and goes again when closed.

## The panel

John's design of 2026-12-28, in the Control Center's family
([shell states](shell-states.md)). It has three parts, and only the middle one
changes:

- **The head** says what is going on in words, beside one living orb: still,
  following your voice, gathered while it works, green for a moment when an
  answer is there, red when there is none. The orb lights the panel in the
  same colours, amber while something waits for you. The buttons that are
  always possible there (Conversations, New question, Close) are in it.
- **The line** at the foot is always in the same place on the screen. You ask
  in it, answer in it, ask something else in it while the assistant works,
  and search your conversations in it. What it holds follows what it is used
  for, and each use keeps its own words.
- **In between** is whatever the moment asks for: ideas, what you say, the
  work so far, the answer, a decision, your conversations, or the accounts to
  choose from. A tray over the line holds who answers and the steps behind an
  answer; it takes its room from a long answer, never from the panel.

Closed or minimised, the panel flies up into the menubar's clock, and comes
back from there. With reduced motion it only fades. The orb comes to rest
after about twelve seconds in which nothing happens, and at rest the panel
draws no frames.

## Using it

- **Connect an account first.** The welcome guide's Connect step offers it
  right after Hello ([welcome](welcome.md)). When the selected agent is not
  signed in, the panel asks **Who should answer?**, with **Sign in to Claude
  Code** and **Sign in to Codex** as two large choices. Each opens that agent's own sign-in in the browser.
  The panel checks for completion automatically; **Check sign-in** also works
  after signing in elsewhere. Your draft stays in the field until you send
  it. A missing agent links to Software. Settings → Assistant also shows
  sign-in status. Automatic selection prefers an installed, signed-in agent.
- **Open it** with `Super+I` (a tap), the glass orb beside notifications
  in the menubar, or **Ask Cybex** in the launcher.
  The panel opens at the bottom centre of the display you are using, above
  windows, with the field ready for typing. `Esc`, the close button, the
  menubar button or a click outside closes it. `cybex assistant show`,
  `hide` and `toggle` do the same from a terminal.
- **Talk.** Hold `Super+I` and speak. Release it to send. When you see
  **Listening**, the orb travels to the middle of the panel, grows and lights
  up with your voice, just as it does in dictation. With
  Settings → Dictation → **Live text** on, your words appear below it, large,
  as you speak. Otherwise they appear once you release. Voxtype transcribes
  the words locally with dictation's speech model and languages
  ([dictation](dictation.md)). No audio leaves the computer. To read what was
  heard before it goes, click the line (**Change the words before they go**): the final words come into it for editing.
  Started with the microphone button instead of the key, Enter or the send button asks them directly. `Esc` or the
  close button discards a recording.
- **Attachments.** What goes with a question shows as chips in the line,
  each with its own remove button, and goes with that one question only:
  - the focused window's app and title, added when the panel opens on a new
    question (Settings → **Include the focused window**, on by default);
  - selected text: `Super+Shift+I` opens the panel with the primary
    selection attached;
  - files and images dropped on the panel, and images pasted with `Super+V`
    or `Ctrl+V`, such as a screenshot just taken. Images go to the agent as
    images; other files as text, up to 256 KB, and the service refuses
    anything that is neither. Dropped and pasted images are copied to the
    scratch folder and deleted with the answer, like screenshots;
  - with Settings → Assistant → **Screen context** on, the screen button
    attaches one screenshot of the display the panel is on, taken with the
    panel hidden. It is deleted when the reply finishes.

  A window wears its app's icon and an image its own picture
  (`AssistantAttachments`). They stay while you hold the key to talk, and go with
  what you say. A dropped image says **Attaching…** until its copy is there,
  and **Could not be attached** in red when the copy failed; neither is
  sent. Send waits for the one and asks you to remove the other. Each image
  tells the agent whether it is a desktop screenshot or a picture of your own
  (`screenshot` under [Protocol](#protocol)).
- **Suggestions that fit.** A new question offers a few things to ask as
  tiles, and none of them changes anything until you say so: **Check this
  computer**, **Find an app**, **Change a setting** and, with screen context
  on, **Ask about this page** (or my screen), else **Show me where** to change
  the wallpaper. One more goes first, across both columns, when the moment
  asks for it: an update that failed ("Why did the update fail?", with what
  Software Update knows attached), a Cybex OS update that was kept ("What's
  new in 1.0.10?"), a warning repeated three times in an hour ("Why does
  "Wi-Fi disconnected" keep happening?"), or the latest notification of the
  last hour that is not the assistant's own. It says why it is there, and
  lasts an hour, until it is used, or until something else is asked.
- **Check this computer.** A suggestion, Settings → Assistant, the welcome
  guide's Ready step and `cybexos-runtime ipc assistant check` all ask the
  same question. It tells the service this is a system check, so the agent
  starts from the read-only [`cybex doctor`](system-check.md), explains what
  it found and proposes fixes. Nothing changes until you agree; system
  changes are staged for review as below. The report goes to your AI
  provider as part of the question, like anything else the agent reads.
- **Agent, model and effort.** The logo at the end of the line shows who
  answers; resting on it names the agent, model and effort. A click opens the
  tray over the line: the agent (Claude Code or Codex), its models (Default
  leaves it to the agent's own setting), its effort (Default, then Low to Max,
  Extra high shown short as XHigh; Codex also has None) and, for Codex signed
  in with ChatGPT, its speed: **Fast** answers sooner and uses the plan's
  limits faster. A bolt on the logo says Fast is on. The choice is for this
  conversation only; **Change the default** opens Settings → Assistant.
  A continued conversation keeps its agent (the other is
  greyed: "Started with …"), so only its model, effort and speed can change.
  An agent that is not signed in offers sign-in. Esc closes the tray
  before the panel. The models and efforts come from one list,
  `Common/AgentModels.js`, which the picker, Settings → Assistant and the
  Notes widget all read, so a vendor's rename is made once. A saved model
  the list does not have is kept and shown as itself, marked **Not in the
  list**, instead of quietly falling back to Default; anything the service
  would refuse falls back.
- **Each opening is a conversation.** `Super+I`, the menubar button, Ask
  Cybex in the launcher and `cybex assistant ask` start a new conversation
  once the panel has closed. The exception keeps an answer from getting
  lost: while a question is still running or waiting for your answer, or its
  answer has not been seen, the panel opens on that one instead. What you
  type under an answer, or in a conversation picked from the list, continues
  it.
- **While it works** the head names the step at hand ("Reading shell.json",
  "Installing GIMP") and how long it takes, and the panel lists what was done
  so far, the last five steps with their file, command or place, and the
  current one turning. The menubar orb always stays still. Under the steps the
  latest lines of the answer appear as plain text
  (`AssistantTurnViews.streamTail`), up to five, so the panel never jumps far.
  The line asks a second question meanwhile (below), and its round button
  stops the first.
- **Minimise into the clock.** The panel's minimise button, or closing it
  while a question runs, folds the work into the clock's live activity in
  the menubar, which says what it is doing. A click on the live activity
  brings the panel back where it was. A minimised question stays in the clock when it needs a decision or
  has an answer. Click it to continue.
- **How it ended.** A finished answer shows in the panel. A failed one says
  **That didn't work** on a red card, whose answer failed (Claude Code or
  Codex) and the agent's own message, and offers what helps: **Sign in** when
  the agent's sign-in expired, **Assistant settings** when the agent is
  missing, else **Try again**, and **Change the question**.
- **Replies.** The head names the conversation, who answered and how long it
  took; your question sits in a bubble on the right, up to three lines. The
  answer leads with its first sentence as a headline (`AssistantMarkdown`'s
  `lead`), and is laid out block by block: a short line ending in ":" right before a list
  becomes the list's small name; a bullet list whose items all start with a
  bold title becomes a tile with one titled row per item; other lists get
  small accent dots and a compact indent; `code` sits on a faint chip;
  paragraphs keep their space. Tables still use Qt's own Markdown, and raw
  HTML shows as written. A long answer scrolls inside the panel, with a
  **More** button at its cut edge; what the answer left behind (a staged
  change, routines, what changed, widgets) scrolls with it. What changed shows
  one line each, a setting in its Settings page's own colour with the old
  value struck out and the new one after it, and its own **Undo**. Under it,
  quiet buttons read it out loud, copy it and continue it in a terminal (the
  same Claude Code or Codex session in Kitty, for longer coding work). Type in
  the line and press Enter to continue the conversation right there
  (Shift+Enter adds a line, Esc closes the panel). A button drawn with only a
  glyph shows its name on hover or keyboard focus. Words typed while a button
  has the keyboard go to the line.
  Each code block has its own **Copy** button.
- **Actions that fit the answer.** The buttons under an answer follow what
  it did: **Add to bar** for a widget it made that is not on the bar yet,
  **Review change…** for a staged system change that is built and checked,
  **Open** for an app it opened or a file it wrote, **Show in Settings** for
  a setting it named, and **Undo** for what it changed.
- **Installing a recommended app.** When the agent proposes a Flathub app through its install tool,
  the panel shows a card with the app’s name, why it is suggested, its maker, licence, download, everything it may
  reach outside its sandbox and **Install**. Nothing is installed until you press it,
  whatever Tool permissions says; the agent's own install request shows the
  same card. A Flathub app is installed for your account and can be undone;
  a NixOS or Arch app follows the system update path. It is staged first.
  Applying it requires administrator authentication. With **Ask first**,
  the panel also shows the package changes for review before applying.
- **What it did.** Under an answer, a quiet **3 steps** opens the list of the
  tools it used in the tray over the line (the service keeps at most 60), each
  with its file, command or place in grey (`AssistantSteps`). Answers in the
  list's conversations have it too.
- **Try again.** A failed or stopped answer offers **Try again**,
  which asks the same question again in the same conversation with its
  agent, model and effort, and **Change the question**, which puts the question back in the
  field to change before sending. In an earlier conversation only the
  latest answer offers them. Try again does not send the question's images
  again (the service deleted them once used).
- **Lost context.** When the agent could not pick the conversation's
  session up again (deleted, or made on another computer) and answered in a
  new one, the answer says "I lost track of our earlier messages, so I
  answered this one on its own." The earlier questions still show; the agent
  just did not know them (`contextLost` under [Protocol](#protocol)).
- **A second question meanwhile** is answered alongside, in its own
  conversation, with permission only to look: read, search, the web, and
  read-only commands and desktop tools. If it needs to change something, it
  says what it would change and waits as **Up next**; the assistant asks it
  again, with changes allowed, as soon as the current question is done.
  **Run now** stops the current question first (after asking); **Remove**
  drops the waiting one. At most one question runs alongside and one waits; a
  question that continues the running conversation waits too.
- **A draft per conversation.** Words typed and not sent stay with their
  conversation: closing the panel, opening another conversation or starting
  a new one keeps them, and going back brings them back. A new conversation
  has its own. Sending empties only the field the words came from; Try again
  and a question asked alongside leave it alone. The 30 most recently left
  drafts are kept, in the shell's memory until it restarts. Attachments, the
  screenshot and images still being attached belong to the conversation they
  were added in too, and a question the service refuses brings them back to
  its own draft. A question asked from elsewhere (Ask Cybex in the launcher,
  `cybex assistant ask`, Check this computer) starts a new conversation on
  its own and never takes the chips waiting in the new question's draft.
- **Conversations.** A new question lists your three most recent ones under
  **Go on with**; the clock button in the head opens them all in the panel, a
  tile per day, and the line then searches their questions and answers (Enter
  opens the first one found, the down arrow goes into the list). A
  conversation still running says **Working**, one waiting for you **Your
  move**. Picking one shows its questions and answers laid out like a reply;
  what you type continues it with the agent it started with, even if Settings
  now prefers the other. They can be read while another question runs; a new
  question waits until the assistant is free.
- **Deleting and clearing.** Hovering a row in the list shows its delete
  button (the Delete key does the same); the conversation goes at once and **Undo** brings it back until the
  panel closes or another is deleted. The bin in the head asks once, inside
  the panel, and removes every conversation, stopping one still running (a
  change it already staged stays in Software Update). Only the assistant's
  history is cleared: Claude Code's and Codex's own session files stay, so
  their own `--resume` lists are untouched. Settings → Assistant →
  Conversations shows the count and opens or clears the history too.
- **Empty states say what to do.** With no conversations yet, the list says
  "No conversations yet"; with no agent signed in, the panel shows only the
  two accounts to choose from; a search that finds nothing says so with the
  words searched for.
- **Ask Cybex from the launcher.** When what you type in the launcher
  (`Super+Space`) matches no app, setting or action, the first row is **Ask
  Cybex**, with your words quoted. Enter or a click closes the launcher and asks
  them, as typing them into the panel would. Without a signed-in agent the
  question waits in the panel behind the sign-in buttons. The row appears
  only for a plain query on the Apps tab (a prefix such as `:` or `=` keeps
  its own results; a misspelt app name or a sum offers it last), and only while the assistant can answer: its service
  running, no other question in progress, and game mode off. Nothing about
  the screen is sent.
- **Ask Cybex where things go wrong.** A failure notification (critical, or
  one that reads as an error) carries an **Ask Cybex** action, and Software
  Update's problem page an **Ask about this** button. Either opens a
  new conversation with what that place knows attached as a chip and the
  question typed; nothing is sent until Enter. A question you were still
  typing elsewhere is kept, and while the assistant works on something else
  the question appears in the panel's line. They
  show only while the assistant can answer.
- **Ask where a setting is.** "Where do I change the wallpaper?" or "where
  do I turn on the glass effect?" opens Settings on that page, scrolled to
  the row (a folded **Advanced** group unfolds), and highlights the real row
  with an accent ring while it stays lit. The answer says where it is in
  Settings' own words ("Appearance › Glass effect"). The highlight goes when
  you change that setting, go to another page, close Settings, or after 30
  seconds. Asking it to change the setting changes it, as before. Any row
  Settings' own search finds can be shown this way; for one Settings cannot
  scroll to (a Network or Sound row, say), Settings opens on its page and
  the answer says where on it to look.
- **A notification** says when a question that took longer than 20 seconds
  has finished, or when a question needs your answer, while the panel was
  closed or minimised. Its buttons are the reply's own (Add to bar, Review
  change…, Open); Open brings the panel back with that conversation.
  Settings → **Notify when an answer is ready**: When Ask Cybex is closed
  (default), Always, Never. Focus and game mode keep it in the
  notification centre, as any notification.
- **Corners and focus.** The panel is in the Control Center's family
  (`Theme.control*`): its corners follow Settings → Appearance → Motion &
  effects → Panels → Corners, tiles and the line are a step tighter, rows and
  buttons tighter again, and a question's bubble has one small corner towards
  you. Square panels square all of it. Focus rings show only while you use
  the keyboard (`Common/FocusModality`): a click leaves none.
- **From a terminal**, `cybex ask "…"` (or `cybex assistant ask "…"`) asks
  the same assistant and prints the reply. With **Ask first** selected,
  approval cards appear on screen. `cybex assistant status` says whether the
  service runs, whether each agent is installed and signed in (installed
  alone is not ready), and what the question at work is doing; `--json`
  prints the service's own `hello` answer.

## What it may do without asking

Tool permissions default to **Always allow** for both Claude Code and Codex.
Commands, file edits and other tool requests proceed without permission cards,
including across conversations and service restarts. Two things always
ask, whatever this setting says: installing or removing a Flathub app (its own card)
and closing a window. Settings → Assistant →
Tool permissions can select **Ask first** instead; the next question uses the
new choice without restarting the service.

The assistant still checks tool requests against its system ownership rules
(`desktop/assistant/cybexos_assistant/policy.py`). Administrator authentication
for staged system changes remains with polkit. The table below shows **Ask
first** behavior; **Always allow** automatically accepts its approval cards,
while refusals and Undo remain in effect:

| Action | Decision |
| --- | --- |
| Reading files, searching, web search and fetch | Allowed |
| Read-only commands (`ls`, `cat`, `rg`, `jq`, `hyprctl -j …`, `cybex update status`, `cybex plugin list`, `cybex shell status`, `systemctl --user status`, …) | Allowed |
| The system check (`cybex doctor`, `cybex doctor --json`; see [System check](system-check.md)) | Allowed |
| Update history and build logs (`cybex update history`, `cybex update log ID`) | Allowed, without a password in the administrator's own session ([Updates](updates.md)) |
| Editing desktop preferences (`~/.config/cybexos/…`) and personal plugins (`~/.local/share/cybexos/plugins/…`) | Allowed; the reply offers **Undo** |
| Staging a system change (`cybex update stage local` or another scope, `firmware` included; `cybex apps install --json …` with NixOS or Arch apps and `cybex apps remove --json --source nix|arch …`; the desktop's own `cybex software stage …`) | Allowed; administrator authentication is still requested by polkit, except for an update prepared from its trusted sources (`upstream`, `cybexos`, `both`, `firmware`), which the administrator at the computer prepares without a password ([Updates](updates.md)). With `--yes` (applies without the review) or without `--json` (waits to confirm), `cybex apps` is an ordinary command |
| `cybex apps install` or `remove` that may change a Flathub app (a Flathub ID such as `org.gimp.GIMP`, `--source flathub`, a removal without `--source nix` or `--source arch`, which may match a Flathub app by ID or display name, or a word a shell expansion makes) | Refused, with a pointer to the `flatpak_install` and `flatpak_remove` tools: `cybex apps` would change the account at once, without the approval card or Undo those tools give. The policy reads the line the way the shell does (`desktop/assistant/cybexos_assistant/shell.py`) and the words the way the CLI's argparse does (options anywhere, `--source=…` and unique abbreviations, `--`, quoted names with spaces) and checks every command of a pipeline, `&&`/`;` chain, subshell, substitution and `sh -c` script, like the other refusals |
| `cybex software flathub install`, `remove` or `update`; `flatpak install`, `uninstall` or `remove` | Refused, with a pointer to the `flatpak_install` and `flatpak_remove` tools |
| Applying a staged change (`cybex update apply …`) | A review card with the actual package changes; **Apply…** then asks for the administrator password |
| Vendor files (`/nix/store`, `/etc/cybexos`, `/run/current-system` on NixOS; `/usr/lib`, `/usr/share/cybexos`, `/etc/cybexos`, `/efi` on Arch, except `/etc/cybexos/machine.json` which asks first) | Refused |
| `nixos-rebuild`, mutating Arch package/boot commands (`pacman -S`/`-Syu`/`-R`/`-U`, `makepkg`, `yay`, `paru`, `grub-install`, `btrfs subvolume delete`/`set-default`; read-only `pacman -Q`/`-Si`/`-Ss` stay allowed), `sudo`, rebooting or powering off, also behind `env`, `command`, `exec`, `nohup`, `nice`, `timeout`, `xargs`, `setsid`, `flock`, `watch`, `systemd-run`, `busybox`, `eval`, `sh -c` or fish's `-c`, `--command` and `-C`/`--init-command`, and `systemctl start` of a power target; a command line nested too deeply to check | Refused |
| A shell that reads its script from its input (fed by a pipe, `<`, a here-document or here-string: `echo reboot \| bash`, `bash -s < x`, `bash <<< …`, also inside a fed group or loop) or from `/dev/stdin`, a `/dev/fd` path or a process substitution (`bash <(curl …)`, `source <(…)`) | Refused: the script can't be checked first. A script file (`cmd \| bash script.sh`) and `bash -c` are handled like any other command |
| Any other command or file edit | An approval card: Allow once, Allow for this conversation, or Deny |

The person's own agent settings still apply on top: a rule in
`~/.claude/settings.json` that already allows a tool is honored by Claude
Code. Codex runs with a read-only sandbox and routes write and escalation
requests through the assistant. The assistant answers each Codex request
for that request alone (permissions for the turn), never for Codex's whole
session, so Codex asks again every time and ownership checks, snapshots for
Undo and the refusals still run on later requests. **Allow for this
conversation** is the assistant's own memory: the same command or the same
files are allowed again in that conversation without a card. **Always allow**
answers each request automatically.

New widgets are created disabled. When a reply created one, **Add to bar**
enables it with `cybex plugin enable`.

## Desktop tools

Both agents get Cybex OS's own tool server, `cybexos`
(`desktop/assistant/cybexos_assistant/mcp.py`, started by the agent as
`cybexos-assistant mcp` for the assistant's own processes only). Its tools
apply live and check values. Changes to preferences, the wallpaper, routines
and Flathub apps are recorded for Undo; opening an app, showing a setting and
acting on windows and workspaces are not, and closing a window always asks:

| Tool | What it does | Without asking |
| --- | --- | --- |
| `troubleshoot` | Compare a symptom with earlier checks and verify a trial | Always asks before sharing, main question only |
| `desktop_sessions` | List [saved desktops](overview-and-dock.md#saved-desktops) by name and window and workspace counts | Yes |
| `desktop_save`, `desktop_restore` | Save a new desktop or reopen one by name. Terminal folders stay local | Always asks, main question only |
| `desktop_status`, `settings_search`, `settings_get`, `settings_suggest`, `wallpaper_search`, `software_search`, `doctor_run`, `routine_list` | Look: windows, workspaces, displays, theme; Settings' rows, with the values of those `settings_set` may change; Wallhaven; Flathub; the system check; routines | Yes, also alongside and in routines |
| `settings_set`, `wallpaper_set` | Change a preference (checked exactly as the Settings window checks it; the assistant's own settings are refused) or the wallpaper (a Wallhaven image is downloaded into the wallpaper folder) | Yes; listed under Changed |
| `routine_create`, `routine_delete` | Create or remove a routine | Yes; listed under Changed |
| `app_open`, `window_focus`, `window_move`, `workspace_switch` | Open an app, focus or move a window, show a workspace | Yes |
| `settings_show` | Open Settings at one row and highlight it, or on its page (see below) | Yes, but not alongside or in routines: opening a window is not looking. Nothing to undo |
| `window_close` | Close a window | **Always asks**, even under Always allow: the app may have unsaved work |
| `flatpak_install` | Install a Flathub app for this account (`cybex software flathub`), waiting until it is done | **Always asks**, even under Always allow: the person presses **Install** on the app's card. Listed under Changed, and Undo removes it |
| `flatpak_remove` | Remove a Flathub app for this account, waiting until it is done | Always asks. Undo reinstalls it from the change log. |

The service decides on every call itself (`server.desktop_call`); the
agents' own permission prompt for these tools is always answered yes. Tools
that only the desktop can carry out (preferences, the wallpaper, windows,
apps) go to the shell as `desktop.request` and are answered by
`Common/AssistantTools.qml`. The shell and terminal stay available for
everything else, under the policy table above.

`settings_search` searches every row of Settings' search index
(`Common/SettingsSearchData.js`), best first, at most 12. Each result has
`row`, the one string `settings_show` takes for it, its `label`, `page` and
`group`, its `key` (`""` for a row without one) and `changeable`. Only a
row with a settings key that is not the assistant's own is changeable; it
also has `current`, `default` and `type`, and `settings_set` takes its
`key`. Every other row (the assistant's own settings, default apps,
shortcuts, displays, sound, network and the like) can only be shown, and
`settings_set` still refuses its key. A row's `row` is its settings key,
else its search anchor, else its page and label (`keyboard:keyboard-layouts`;
`Common/SettingsGuide.js`).

`settings_suggest` offers one row from the local Settings index in the reply.
It opens nothing and changes nothing. Choose **Show in Settings** to jump to
the row. Night light also has a switch here, with the same effect as the
switch in Control Center.

`settings_show` ("Show me where") takes one `row`. The agent is told to use
it when the person asks where a setting is or how to find it, and to change
a setting with `settings_set` when asked to change it. For a row with a key
or an anchor, Settings opens at the row (its own tab, a widget's dialog, an
unfolded **Advanced** group), and the tool answers once the row is
highlighted, with where it is in the words the window shows: `{"row", "label", "page",
"tab", "group", "widget", "where": "Appearance › Glass effect", "shown":
true}`. A row with neither cannot be found on its page: Settings opens that
page and tab (or the widget's dialog) without a highlight, ends one that
was showing, and answers at once with `"shown": false` and a `note` that says
where on the page to look, which the agent passes on. An unknown row, a
setting no row shows, and a row this computer does not show (Settings looks
for four seconds) fail with a sentence for the agent. Its step reads
"Showing a setting" and its `stepKind` is `change`: like `app_open` it acts
on the desktop.

In Settings (`Settings/SettingsGuide.qml`), the row itself is highlighted:
it keeps its search wash and gets a 2 px accent ring, and the page scrolls
so the whole row is in view (`Common/SettingsGuide.js`). With motion
allowed the ring fades in once; with reduced motion it is simply there.
Nothing else is drawn over the page. The highlight ends when the person
changes that setting, leaves the page or tab, closes Settings, another jump
lands (search, a Home link), the row goes away (a dialog closed, a group
folded) or after 30 seconds. One highlight at a time.

## Changes and Undo

Everything the assistant changes is recorded in a change log
(`desktop/assistant/cybexos_assistant/changes.py`). A preference changed
in `shell.json` becomes one entry per key, by its value rather than its
bytes, so the shell rewriting the file does not stop Undo; a widget is one
entry for its folder; other files one entry each, with the earlier version
kept on disk (0600) so Undo survives a restart of the service. Apps, routines
and staged system changes (which Software Update owns and undoes) are entries
too. Settings → Assistant → **Changes Ask Cybex made** lists them by day, links each
to its conversation, and offers Undo, Remove or Delete while it can still be
undone. The log follows **Keep conversations**: 30 days, forever, or nothing
saved; clearing the history clears it too.

## Routines

A routine is a question the assistant asks on a schedule: every day, every week on a
day, every month on a day (1–28) at a time, or after each kept Cybex OS
update. Create one by asking ("every Monday morning, check this computer"),
which the agent does with `routine_create` and the reply shows as a
**Routine created** card, or in Settings → Assistant → **Routines**, where
each can also be run now, paused, edited or removed.

A routine runs only while the person is logged in, when the assistant is free; one
missed while the computer was off runs once at the next chance. It only
looks: its question may not change anything, and fixes wait for the person
in its conversation, which History marks with a calendar. Its reply starts
with a verdict line the service reads and removes. With a finding, or always
when the routine says so, a notification follows and History marks the
conversation until it is opened; with nothing to report, only History has
the run. Routines are kept in `routines.json` beside the conversations, whatever
**Keep conversations** says.

## Settings

Settings → Assistant, stored in `~/.config/cybexos/shell.json`. The service
reads exactly the file the shell writes (`Common/Settings.qml`), under
`$HOME`, whatever `XDG_CONFIG_HOME` says, so an approval or history choice is
never missed:

| Key | Values | Default |
| --- | --- | --- |
| `assistantAgent` | `auto`, `claude`, `codex` | `auto` (the `cybex agent` default when it is Claude Code or Codex, else whichever is installed) |
| `assistantApprovalPolicy` | `always` (Always allow), `ask` (Ask first); Flathub changes and closing a window always ask | `always` |
| `assistantClaudeModel` | `default`, `fable`, `sonnet`, `opus` (`Common/AgentModels.js`), or another name the agent accepts, kept as written | `default` |
| `assistantCodexModel` | `default`, `gpt-5.6-luna`, `gpt-5.6-terra`, `gpt-5.6-sol`, or another name, as above | `default` |
| `assistantClaudeEffort` | `default`, `low`, `medium`, `high`, `xhigh`, `max` | `default` |
| `assistantCodexEffort` | `default`, `none`, `low`, `medium`, `high`, `xhigh`, `max` | `default` |
| `assistantCodexFast` | Codex's Fast tier (only with a ChatGPT sign-in) | `false` |
| `assistantSpeak` | spoken replies | `false` |
| `assistantScreenContext` | offer the screen button | `false` |
| `assistantHistory` | keep conversations and the change log: `month` (30 days), `forever`, `session` (until you log out; nothing saved) | `month` |
| `assistantNotify` | notify when a question finishes or waits: `closed` (while the panel is closed or minimised), `always`, `never` | `closed` |
| `assistantWindowContext` | a new question carries the focused window's app and title | `true` |

Whether words appear while you hold the key to talk is Dictation's
`dictationLiveText` ([dictation](dictation.md)); the assistant has no setting
of its own for it.

## Installation

`cybexos.features.assistant` (default on) installs the service. Codex is part
of every installation, and Claude Code of every installation with proprietary
applications, whatever the assistant and developer tooling choices. Voxtype,
Pipewire and speech-dispatcher are part of every installation too. Turning the feature off removes the menubar button,
the shortcut and the service; nothing in `shell.json` is lost.

## Architecture

- `desktop/assistant/cybexos_assistant/` — the `cybexos-assistant` service, a
  user unit (`cybexos-assistant.service`). It owns the agent processes so a
  Quickshell restart, including one caused by the assistant's own changes,
  does not end a turn. Activation never restarts the service itself: after
  an update changed its unit it restarts into the new one once idle, or at
  the next login when conversations are kept only for the session
  ([Updates](updates.md#desktop-services-during-activation)). Only the
  standard library is used.
  - `server.py` — the socket, session state and turn lifecycle.
  - `transport.py` — client framing, lanes and attachment/screenshot checks.
  - `conversations.py` — conversation history, undoable change log, speech and routine RPC handlers.
  - `desktop_tools.py` — desktop tool execution (settings, wallpapers, windows, Flathub apps, doctor, routines).
  - `auth.py` — bounded `claude auth status` and `codex login status`
    checks. Their output is discarded, except the sign-in kind Codex names
    ("Logged in using ChatGPT"), which decides whether Fast is offered. No
    prompt or model request checks sign-in.
    Login runs `claude auth login` or `codex login` in the background, with
    no terminal: each opens the browser and waits for it on localhost. The
    shell discards their output, which can name the account, and offers
    **Cancel sign-in** while one waits. Credentials remain with the provider
    CLI, outside the assistant and store.
  - `claude.py` — Claude Code over `--input-format stream-json` with
    `--permission-prompt-tool stdio`: every permission prompt arrives as a
    `can_use_tool` control request and is answered automatically by default,
    or through a card with **Ask first** selected.
  - `codex.py` — `codex app-server` (JSON-RPC over stdio): threads, turns,
    and `item/*/requestApproval` server requests.
  - `policy.py` — the table above, and the file snapshots behind Undo.
  - `speech.py` — speech-dispatcher's SSIP socket, one sentence per message
    so the reply can follow along.
  - `prompt.py` — the instructions appended to the agent's own system
    prompt, and the per-question notes (attachments, looking only, a
    routine). Its name, Ask Cybex, is one constant (`NAME` in `__init__.py`)
    used there and in the desktop tools' descriptions. The instructions stay
    short and point at the installed `cybexos` skill
    (`/run/current-system/sw/share/cybexos/skill/SKILL.md`) for the details;
    its `references/assistant.md` holds the rules for the assistant. A test
    (`PromptSkillAgreementTest` in `tests/nixos/test_assistant_features.py`) keeps
    the two in agreement: every `cybex` command the prompt names must parse
    as a public command of the real CLI and be documented in the skill.
  - `changes.py` — the change log behind Undo.
  - `routines.py` — routines and their schedules.
  - `desktop.py` — the desktop tools: schemas, kinds and step labels.
  - `mcp.py` — the tools as an MCP server, which forwards each call to the
    service as `desktop.call`.
- `desktop/quickshell/Common/Assistant.qml` — the shell's client: connection,
  turn state, voice, screen capture, attachments and notifications. `Common/AssistantTools.qml` carries out the desktop tools only
  the shell can.
- `desktop/quickshell/AssistantWindow.qml` — the panel's layer surface: which
  view shows, the keyboard, and coming and going. It is as wide as the panel
  and at most as high as it gets, because the compositor blurs all of a layer
  behind glass.
- `desktop/quickshell/Assistant/` — the panel (`AssistantPanel.qml`): its head
  (`AssistantHead`), its one line (`AssistantLine`), its orb
  (`AssistantLight`, dictation's `Common/VoiceOrb.qml`; the menubar's still one
  is `Common/AssistantOrb.qml`), its trays (`AssistantModelPicker`,
  `AssistantSteps`) and one file per view: `AssistantStart`, `AssistantTalk`,
  `AssistantWorking`, `AssistantReply`, `AssistantThread`, `AssistantHistory`
  and `AssistantSetup`. A question with its answer is one
  `AssistantExchange` everywhere, with what it left behind in
  `AssistantExtras`.
- `desktop/quickshell/Bar/Modules/Assistant.qml` — the menubar button; the
  clock's live activity shows a minimised question.

State lives in `~/.local/state/cybexos/assistant/`: `state.json` keeps the
last answer for the panel (only while its conversation exists and
conversations are saved), `conversations/<id>.json` (directory `0700`,
files `0600`, `history.py`) holds one conversation each: its agent, the
agent's session id, its title (the first question, or the routine's), the
routine that started it, and every question with its answer, status, times
and steps. `changes/` holds the change log and the earlier versions of files
it can restore, and `routines.json` the routines. Screenshots and approval cards are never
stored; screenshots live in `$XDG_RUNTIME_DIR/cybexos/assistant/` only for
the question that used them. The service applies `assistantHistory` when it
starts and whenever it lists conversations: with `month` it forgets
conversations untouched for 30 days, with `session` it removes the stored
files and keeps conversations in memory only. At most 500 are kept, the
oldest going first. Clearing removes the files and the kept answer.

### Protocol

`$XDG_RUNTIME_DIR/cybexos/assistant.sock` (directory `0700`) carries JSON-RPC 2.0,
one UTF-8 JSON object per line. Every connected client receives every
notification. Lines are limited to 4 MiB.

Requests:

| Method | Params | Result |
| --- | --- | --- |
| `hello` | `{client, protocol: 1}` | `{protocol, agents, turn, conversations, speech}` |
| `auth.status` | `{}` | `{agents}` — refresh installation/sign-in status; Codex's entry carries `fast: true` for a ChatGPT sign-in, `fast: false` for any other, nothing when unknown |
| `auth.login` | `{agent: "claude" \| "codex"}` | `{argv, cwd}` — the agent's own login command, which the shell runs in the background |
| `turn.start` | `{text, agent, model?, effort?, fast?, conversation?, screenshot?, attachments?, context?}` | `{turn}` (its `lane` says whether it runs in the main lane or alongside), or `{queued}` when it waits. `attachments` is a list of `{kind, label, path?, text?}` (`kind` is `window`, `selection`, `text`, `file` or `image`), and an image also carries `screenshot`: `true` for a desktop screenshot the screen button took, `false` for the person's own picture (below); error `-32001` once one question already waits, `-32002` for a conversation no longer in the history. Without `conversation` the question starts a new one; with it, it continues that conversation with its own agent. `effort` is one of the agent's levels (`""` or `default` leaves it to the agent; a level only the other agent has is dropped); Claude Code gets `--effort`, and a new model or effort restarts its process on the same session. `fast` is for Codex only: `true` sends the `priority` service tier, `false` the `default` tier (standard speed even when `config.toml` asks for Fast), absent sends none; with a sign-in other than ChatGPT the service turns it off |
| `turn.stop` | `{lane?}` | `{stopped}`; `lane` is `main` (default) or `side` |
| `queue.remove`, `queue.run` | `{}` | `{ok}` — drop the waiting question, or stop the main one so it starts now |
| `change.list` | `{}` | `{changes: [entry]}`, newest first, each with `status` (`applied`, `undone`, `blocked` with `blockedBy`, `changed`, `system`) and `undoable` |
| `app.retry` | `{turn, id}` | Retry a failed install of the same approved app while its card is available |
| `change.undo` | `{id}` or `{ids}` | `{restored: [id], skipped: [{id, reason}]}` |
| `routine.list`, `routine.create`, `routine.update`, `routine.delete`, `routine.run` | a routine's `{question, title?, schedule, notify?, enabled?}` or `{id}` | `{routines}`, `{routine}`, `{ok}`, or `{started, waiting}` |
| `desktop.call` | `{tool, arguments, lane}` | `{isError, text}` — from mcp.py |
| `desktop.respond` | `{id, ok, result?, error?}` | `{ok}` — the shell's answer to `desktop.request` |
| `approval.respond` | `{id, decision: "allow" \| "always" \| "deny"}` | `{ok}` |
| `turn.undo` | `{id}` | `{restored: [path], skipped: [path]}` — every change of that answer that can still be undone |
| `conversation.list` | `{query?}` | `{conversations: [summary]}`, newest first; `query` matches titles, questions and answers without case |
| `conversation.open` | `{id}` | `{conversation}`: the summary with `turns` (`id, prompt, text, status, error, errorKind, startedAt, finishedAt, steps, model, effort, fast`, and `contextLost: true` on a turn that started a new agent session) and `resumable`. `model`, `effort` and `fast` are what the question was asked with, always present and `null` for the agent's default (`fast` is `true`, `false`, or `null` for Codex's own setting), so Try again from History asks the same way |
| `conversation.delete` | `{id}` | `{ok}`; stops its running question first |
| `conversation.restore` | `{id}` | `{conversation: summary}` — the one deleted last only |
| `conversation.clear` | `{}` | `{ok}`; stops a running question, removes every conversation and the kept answer |
| `conversation.handoff` | `{id?}` | `{argv, cwd}` — the terminal command that resumes that conversation's session (default: the latest answer's) |
| `speech.say` | `{text, language?}` | `{id, sentences}` |
| `speech.stop` | `{}` | `{ok}` |

`agents` is `{claude: {available, label, auth}, codex: {available, label, auth}}`.
`auth` is `ready`, `required`, `unknown` (the bounded status check failed), or
`missing`. Status output and credentials are never exposed through this
protocol or saved in assistant state. `turn.start` returns `-32004` before
starting a model when the selected installed agent needs sign-in. A CLI that
rejects an existing credential also marks that agent as requiring sign-in.
`context` is `{output, speak, language, purpose?}`: the display the question
was asked on, whether the reply will be spoken (the agent then keeps it short
and avoids tables and code), and the shell's language. `purpose:
"system-check"` marks a question asking the assistant to check this computer:
the turn's note tells the agent to run the `doctor_run` tool (`cybex doctor
--json` without the desktop tools) first, follow the skill's system check
reference, and propose fixes without changing anything until the person
agrees. Any other `purpose` is ignored. The system prompt is the same for
every turn.

`screenshot` is the path of the screenshot button's capture of the desktop.
An `attachments` image (`{kind: "image", path, label, screenshot?}`) carries
`screenshot: true` only when it is a desktop screenshot too; without it (a
dropped or pasted image, or a shell that does not send the flag) it is an
image the person attached. The turn's note says which is which, and the
snapshot's `screenshot` is true only with a desktop screenshot.

A question answered alongside that needed a change is asked again in the main
lane with everything it was asked with: the model, effort and `fast`, the
`context`, the attachments and the images, which wait with it (and are
deleted when it runs or is removed).

Notifications:

- `turn.updated {turn, lane}` — a complete snapshot after any change except
  text; `null` after the history was cleared.
- `conversations.updated {conversations}` — the summaries after a question
  starts or finishes, or a conversation is deleted, restored, cleared or
  pruned.
- `agents.updated {agents}` — refreshed installation/sign-in status.
- `turn.delta {id, text, lane}` — reply text appended while streaming.
- `queue.updated {queue}`, `changes.updated {count}`, `routines.updated {routines}`.
- `routine.finished {routine, conversation, attention, notify, summary}`.
- `desktop.request {id, tool, arguments}` — to the shell only.
- `notice {text}` — something the panel should say (a waiting question that
  could not start).
- `speech.progress {id, index}`, `speech.done {id, status}`.

A turn snapshot:

```json
{
  "id": "t-3f2a…",
  "agent": "claude",
  "prompt": "Make the menubar transparent",
  "status": "running | waiting | completed | stopped | failed",
  "step": "Editing shell.json",
  "suggestedSetting": "nightLight",
  "installs": [{"id": "in-1", "state": "done", "app": {"name": "Audacity", "id": "org.audacityteam.Audacity"}}],
  "stepKind": "think | read | search | write | run | change | install | delegate | tool | ''",
  "refused": false,
  "text": "…",
  "error": "",
  "errorKind": "auth | missing | crashed | ''",
  "approvals": [{"id": "a-1", "kind": "command | edit | apply | other",
                  "title": "Run a command", "detail": "…", "command": "…",
                  "path": "…", "diff": "…", "transaction": "…", "changes": "…",
                  "ready": true}],
  "startedAt": 1761223000000,
  "finishedAt": 0,
  "undo": ["~/.config/cybexos/shell.json"],
  "changes": [{"id": "ch-…", "kind": "setting", "key": "barOpacity", "before": 1, "after": 0.8,
               "status": "applied", "undoable": true}],
  "steps": [{"label": "Changed a preference", "detail": "barOpacity", "tool": true}],
  "routines": [],
  "lane": "main",
  "lookOnly": false,
  "needsChange": false,
  "routine": null,
  "plugins": [{"id": "personal.cputemp", "name": "CPU temperature"}],
  "staged": "8f3a2c…",
  "screenshot": false,
  "resumable": true,
  "conversation": "c-5d1e…",
  "contextLost": false,
  "model": "opus",
  "effort": "high",
  "fast": false
}
```

`model`, `effort` and `fast` are what the question was asked with (`null`
when the agent's own default was used; for `fast`, `null` is Codex's own
setting and `false` standard speed), so the
shell's Try again can ask the same way. The history keeps them on each turn
(`turns[].model`, `turns[].effort`, `turns[].fast`, always stored, `null` for
the default), and after a restart the service restores them on the last
answer from its conversation's record, so Try again after a restart, or from
History, asks as the person first did.

`contextLost` is true when the agent could not continue the conversation's
session (Claude Code's `--resume` failed, or Codex's `thread/resume`) and the
question went on in a new one, which does not know the earlier questions
though the person still sees them. The turn keeps working; the flag is in
the turn's events and in its history record, where it is stored only when
true (missing means false).

A conversation summary:

```json
{
  "id": "c-5d1e…",
  "agent": "claude",
  "title": "Why is my Wi-Fi dropping after suspend?",
  "preview": "Power saving turns back on when the card resumes…",
  "status": "completed",
  "turns": 2,
  "createdAt": 1761223000000,
  "updatedAt": 1761223400000
}
```

`stepKind` says what kind of work `step` is, the same for Claude Code and
Codex: `think` (reasoning, planning), `read` (files, web pages, images and the
look-only desktop tools that read), `search` (the web, files and the desktop
search tools), `write` (editing files), `run` (a command), `change` (a desktop
tool that changes or acts), `install` (adding, removing or updating an app,
or staging or applying a system change, the guided `cybex update` among
them), `delegate` (a helper agent), `tool` (any other tool), or `""` when
there is no step. While a card waits, it keeps the kind of
the action waiting. `refused` turns true once the ownership rules refused a
tool request in this question (the Refused rows above, and the recovery
commands such as `cybex update rollback`) and stays true until it ends; the
person's own Deny is not a refusal. Neither is kept after a restart.

`ready` (apply cards only) is true when the lifecycle status shows that
transaction built and checked. Errors: `-32001` busy, `-32002` no such
pending approval, nothing to undo, or no such conversation, `-32003` nothing to resume, `-32602`
invalid params (including a screenshot outside
`$XDG_RUNTIME_DIR/cybexos/assistant/`, which the service creates `0700` and
empties when it starts), `-32601` unknown method.

The service never replays a request after a reconnect; the shell sends
`hello` and adopts the snapshot it returns.

Authentication commands follow the official [OpenAI authentication
documentation](https://developers.openai.com/codex/auth/) and [Claude Code CLI
reference](https://code.claude.com/docs/en/cli-reference).

## Troubleshooting

Ask “Why is my laptop suddenly running hot?” or “Why have my speakers
disappeared?” Ask Cybex offers a check for heat, sound, storage, desktop or
failed services. Each check asks before sending the selected provider a
summary. It includes the symptom readings, time, OS, kernel and package
versions, last completed update time when available, and earlier results
for this symptom. Heat and desktop checks can also include Glass effect
and reduced motion, including when Assistant changed them in the last
week if the change still holds. The tool keeps the full doctor report local.

The first healthy reading becomes a reference. Ask for another check when
things work well to refresh it. The heat check samples CPU use for one
second and takes the highest available CPU temperature. It compares the
power profile too, when available. A reading of 80 °C
or higher, or a rise of at least 15 °C from the last healthy reading, prompts
another look. Compare under a similar load. A change since a
healthy reading only gives a clue.

Ask Cybex suggests a reversible trial and waits for agreement. For example,
pause a busy task, check again, then resume it. Within an hour, a repeat
check with the trial name can show whether a flagged reading returned to
normal. This does not prove which change helped or that the symptom is gone.

The service keeps the latest reading, healthy reference and last recovery
with its trial name for each symptom in `troubleshooting.json` beside
Assistant history. It follows the same retention choice, stays in memory
in session mode and clears with Clear history. Nothing runs in the background.

<a id="whiz-elsewhere"></a>

## History

In December 2026 Ask Cybex replaced the floating desktop character. The
[measurement records](measurements/README.md) describe the earlier releases
as they were tested.
