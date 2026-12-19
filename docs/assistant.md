# Cybex OS Assistant

The assistant is Whiz, a small character who floats above every window. Ask
him about Cybex OS by typing or by holding a key and talking; he answers in a
small box under himself. It can change desktop preferences, create personal widgets,
prepare system changes for review, write small programs and answer general
questions. The work is done by the coding agent the person already uses:
Claude Code or Codex. Cybex OS never stores their credentials.

The assistant is summoned, never proactive. It does not watch the screen,
listen or speak unless asked to for one question. Its notifications, its
situational suggestion and its routines all follow something the person did
or set up themselves.

He was called Wiz before. Only the name people see changed: his files
(`Assistant/Wiz.qml`, `assets/wiz/`), the Settings keys and tab id, the IPC
target and the `cybex ask` command keep theirs, and searching Settings for
"wiz" still finds him. He sends his notifications as "Whiz" and counts the
ones saved as "Wiz" as his own too (`OWN_APP_NAMES` in
`Common/AssistantHelpers.js`). A personal dictation correction that turns
"whiz" into "Wiz" (Settings → Dictation → Corrections) should be removed.

## Using it

- **Connect an account first.** The welcome guide's Connect step offers it
  right after Hello (docs/welcome.md). When the selected agent is not signed in,
  opening the assistant shows setup with **Sign in to Claude Code** and
  **Sign in to Codex**. Each button opens that agent's own sign-in in your
  chosen terminal and browser. The box checks for completion automatically;
  **Check sign-in** also works after signing in elsewhere. Your draft stays
  in the box until you send it. Missing agents link to Software.
  Settings → Assistant also shows sign-in status. Automatic selection prefers
  an installed, signed-in agent.
- **Show or hide** the character from its menubar button (the sparkles beside
  the notifications) or with `cybex assistant toggle`. The button is only the
  icon, lit while he is on screen; what he is doing shows in the clock's live
  activity and the button's tooltip. Shown, he appears at his place in a puff
  of smoke, and hiding him makes him vanish the same way — poof. With reduced
  motion he appears and goes at once. Drag the character anywhere, including to
  another display. It stays where it was left, across sessions, and keeps out
  of the way while game mode is on.
- **One workspace.** He stays on the workspace where you called him
  (`assistantWorkspace`); switch to another and he fades out, switch back and
  he fades in. The menubar button, `Super+I` or a question asked from
  anywhere brings him to the workspace you are on, and dragging him to another
  display takes him to the workspace it shows. His menu's **Move to
  workspace** sends him to another of his display's workspaces while you stay
  where you are. **Show on all workspaces** (his menu, or Settings →
  Assistant, `assistantAllWorkspaces`) keeps him on every one, as before;
  turned off, he stays on the one you are on. A full-screen window (not a
  maximized one) covers him too, until you call him over it. A reply that
  finishes while he is away waits for him, with a notification, and opens
  when you come back. The welcome guide's own Whiz stands in for
  him while the guide covers the screen, and finishing the guide brings him
  out to his corner (docs/welcome.md).
- **First questions.** A new box suggests what Whiz does on this desktop:
  **Show me where to change the wallpaper**, **Explain the latest
  notification** (only when one that is not his own arrived in the last hour;
  it goes with the question as a chip), **Check this computer**, **Find an app
  for editing photos**, and with screen context on, **Explain what is on my
  screen**. None of them changes anything until you say so. A suggestion that
  fits the moment (below) comes first, followed by three of these.
- **Check this computer.** One of the box's suggestions, Settings → Assistant,
  the welcome guide's Ready step and `cybexos-runtime ipc assistant check` all
  ask the same question. It tells the service this is a system check, so the
  agent starts from the read-only [`cybex doctor`](system-check.md), explains
  what it found and proposes fixes. Nothing changes until you agree; system
  changes are staged for review as below. The report goes to your AI provider
  as part of the question, like anything else the agent reads.
- **Ask** by clicking the character or tapping `Super+I`, then type and press
  Enter. Resting the pointer on him for half a second shows a one-line status
  under him: a reply ready, what he is working on, a question waiting for
  you, a routine's finding, or "Ask me anything". The line stays while the
  pointer moves onto it, and a click on it opens the box. A pointer that
  only passes over him shows nothing (but see **Keeping out of the way**).
  Settings → Assistant → **When the pointer rests on Whiz** chooses Show
  status (default), Open the box (the box opens without taking the keyboard,
  as before) or Nothing.
- **Clicking him.** He takes the pointer wherever he is drawn, his hat and
  star included, and tucked, the strip that shows is at least 40 pixels
  wide. A press that moves less than the system's drag distance is a click,
  and so is a short press that ends near where it began, so a shaky hand
  does not drag him. A second click right after the one that opened his box
  (a double click) leaves the box open. A right click opens his menu: New
  question, History, Tuck away (or Bring out), Move to workspace, Show on all
  workspaces (or Show on this workspace only), Assistant settings and Hide
  Whiz. Move to workspace lists his display's workspaces as the bar's strip
  numbers them; it is left out while he is on all of them or his display has
  only one. Screen readers press him as a click does.
- **Context besides the screenshot.** What goes with a question shows as
  removable chips above the field, and goes with that one question only:
  - the focused window's app and title, added when a new box opens
    (Settings → **Include the focused window**, on by default);
  - selected text: `Super+Shift+I` opens the box with the primary
    selection attached;
  - files and images dropped on Whiz (a ring shows where, and he is curious,
    hands out to catch it, while one is held over him) or on the box, and
    images pasted with `Super+V` or `Ctrl+V`, such as a screenshot just
    taken. Images go to the agent as images; other files as text, up to
    256 KB, and the service refuses anything that is neither. Dropped and
    pasted images are copied to the scratch folder and deleted with the
    answer, like screenshots.

  The new box and a reply's own field show the same chips
  (`AssistantAttachments`): what is attached in one is there in the other
  until it is sent. They stay while you hold the key to talk, since
  push-to-talk sends at once and they go with what you say. A dropped image
  says **Attaching…** until its copy is there, and **Could not be attached**
  in red when the copy failed; neither is sent. Send waits for the one and
  asks you to remove the other. Each image tells the agent whether it is a
  desktop screenshot Whiz took or a picture of your own (`screenshot` under
  [Protocol](#protocol)).
- **Agent, model and effort.** The logo at the end of the field (in a new
  box and in a reply's own field) shows who answers; resting on it names the
  agent, model and effort. A click opens a small picker that floats over the
  box, its tail on the logo: above a reply's field, below a new box's. It
  holds the agent (Claude Code or Codex), a ticked list of its models
  (Default leaves it to the agent's own setting), its effort (Default, then Low
  to Max, Extra high shown short as XHigh; Codex also has None) and, for Codex signed in with ChatGPT,
  **Fast**, which answers sooner and uses the plan's limits faster. A bolt on
  the logo says Fast is on. The answer and the field stay where they are
  under it. The choice is for this conversation only; Settings → Assistant
  keeps the defaults. A continued conversation keeps its agent (the other is
  greyed: "Started with …"), so only its model, effort and Fast can change.
  An agent that is not signed in offers sign-in. In a short box the picker
  may cover the header, its closing note gives way and only the model list
  scrolls, so effort stays in reach. Esc closes the picker before the box.
  The models and efforts come from one list, `Common/AgentModels.js`, which
  the picker, Settings → Assistant and the Notes widget all read, so a
  vendor's rename is made once. A saved model the list does not have (a
  vendor renamed it, or the setting was written by hand) is kept and shown
  as itself, marked **Not in the list**, instead of quietly falling back to
  Default; anything the service would refuse falls back.
- **A suggestion that fits the moment.** The new box's first suggestion can
  follow what just happened: an update that failed ("Why did the update
  fail?", with what Software Update knows attached), a Cybex OS update that
  was kept ("What's new in 1.0.10?"), or a warning repeated three times in an
  hour in the notifications ("Why does "Wi-Fi disconnected" keep
  happening?"). A grey line says why it is there. It lasts an hour, until it
  is used, or until Whiz is asked something else; there is never more than
  one.
- **Each box is a conversation.** Clicking the character, tapping `Super+I`,
  Ask Whiz in the launcher and `cybex assistant ask` start a new conversation
  once the box has closed (a click elsewhere, `Esc`, the close button or the
  menubar button). The exception keeps an answer from getting lost: while a
  question is still running or waiting for your answer, or its answer has not
  been seen, Whiz opens that one instead. Hovering opens the box as it was
  left. **Reply** under an answer, or a conversation picked from History,
  continues it.
- **History.** The new box lists your three most recent conversations under
  the suggestions (fewer when the screen has no room); **History** opens them
  all in the box, grouped by day and searchable across questions and
  answers. A list longer than the box has room for scrolls, its cut edge
  fading into the box. A conversation still running says **Working**, one waiting for
  you **Your move**. Picking one shows its questions and answers above the
  field, laid out like a reply: each question in a bubble on the right, each
  answer under it with its headline, its **N steps** and a quiet line under
  the answer with Speak, Copy, Terminal and who answered in how long. An
  answer given without the earlier messages says so, as in a reply. A failed
  answer shows as the reply's red block; only the latest offers its fix, and
  a failed or stopped latest answer offers **Try again** and **Edit**. What you type
  continues it with the agent it started with, even if Settings now prefers
  the other. Its **⋯** button opens a small menu over the conversation:
  **Continue in a terminal**, **Copy conversation**, **New conversation** and
  **Delete conversation**. History can be read while Whiz works on another question
  (the clock button on the working pill); a new question waits until he is
  free.
- **Corners and focus.** The box keeps its mockup's round corners rather
  than the rest of the shell's concentric ones (John's choice, 2026-11-27).
  All follow the panels' corner (Settings → Appearance → Panel corners; the
  sizes here are for its default, 16): the box 16, the picker and question
  bubbles 14 (4 at the corner towards you), a field, card or the red block
  across the box 12, the picker's segment bars 10, rows and buttons 8, and
  small chips (suggestions, attachments, Working) are pills. Square panels
  square all of it (`Theme.assistant*Radius`). Focus rings show only while
  you use the keyboard (`Common/FocusModality`): a click leaves none.
- **Deleting and clearing.** Hovering a row in History shows its delete
  button; the conversation goes at once and **Undo** brings it back until the
  box closes or another is deleted. **Clear history…** asks once, inside the
  box, and removes every conversation, stopping one still running (a change
  it already staged stays in Software Update). Only Whiz's history is
  cleared: Claude Code's and Codex's own session files stay, so their own
  `--resume` lists are untouched. Settings → Assistant → Conversations shows
  the count and opens or clears the history too.
- **Ask Whiz from the launcher.** When what you type in the launcher
  (`Super+Space`) matches no app or action, its one row is **Ask Whiz**, with
  your words quoted under him. Enter or a click closes the launcher and asks
  them, as typing them into the box would; the character comes out if it was
  hidden. Without a signed-in agent the question waits in the box behind the
  sign-in buttons. The row appears only for a plain query on the Apps list (a
  prefix such as `:` or `=` keeps its own results), and only while the
  assistant can answer: its service running, no other question in progress,
  and game mode off. Nothing about the screen is sent; if the box already
  holds a screenshot, the question waits there with it for you to send or
  detach.
- **Ask Whiz where things go wrong.** A failure notification (critical, or one
  that reads as an error) carries an **Ask Whiz** action, and Software
  Update's problem page an **Ask Whiz about this** button. Either opens a new
  conversation with what that place knows attached as a chip and the question
  typed; nothing is sent until Enter. A question you were still typing
  elsewhere is kept, and while Whiz works on something else the question
  appears in the working box's own field. They show only while Whiz can answer.
- **Ask where a setting is.** "Where do I change the wallpaper?" or "where
  do I turn on the glass effect?" opens Settings on that page, scrolled to
  the row (a folded **Advanced** group unfolds), and a small Whiz stands
  beside the row and points at it while the row stays lit. The answer says
  where it is in Settings' own words ("Appearance › Glass effect"). He
  leaves when you change that setting, go to another page, close Settings,
  or after 30 seconds. Asking him to change it changes it, as before. Any
  row Settings' own search finds can be shown this way; for one he cannot
  point at (a Network or Sound row, say), Settings opens on its
  page and the answer says where on it to look.
- **Talk** by holding `Super+I` (or the microphone button) and releasing it to
  send. The words are transcribed locally by Voxtype, with dictation's
  speech model and languages ([dictation.md](dictation.md)); no audio leaves
  the computer. `Esc` or the cancel button discards a recording.
- **While it works** the box stays closed, so it does not cover what you
  are doing: the character shows what kind of work the current step is, and
  the clock's live activity says it too. Clicking him, `Super+I` or the
  live activity opens the working box with a short line about it: he thinks, reads a book,
  searches an orb, writes on a scroll, casts a spell for a command or a
  change, brews an install, or hands work to a helper (see
  [The character](#the-character)). The star on his hat twinkles while he
  works. Under the step, the answer's latest lines show as they stream in:
  plain text without Markdown's marks (`AssistantTurnViews.streamTail`),
  the newest line at the foot and older ones fading out at the top. It
  grows a line at a time to two to five lines, as the box's room allows, so
  the box never jumps far. A second click, `Esc` in its **Ask something
  else…** field or the live activity closes it again. The box opens by itself
  when he needs your answer and when the answer is ready.
- **How it ended.** A finished question gets a nod and a sparkle, a
  thumbs-up when it ran for a minute or more, and a shrug when the ownership
  rules refused something it asked for (see the table below). A failed one
  makes him sorry, with a red star. While the reply offers something to act
  on, **Add to bar** or **Review change…**, he points his wand at it.
- **Quiet.** After ten minutes in which nobody used the assistant (no
  hover, click, question, box or drag) he gets drowsy, eyelids half down.
  Anything of that kind wakes him. He never dozes while a question runs or
  waits, a reply is unseen or a routine found something.
- **A second question meanwhile** is answered alongside, in its own
  conversation, with permission only to look: read, search, the web, and
  read-only commands and desktop tools. If it needs to change something, it
  says what it would change and waits as **Up next**; Whiz asks it again,
  with changes allowed, as soon as the current question is done. **Run now**
  stops the current question first (after asking); × removes the waiting
  one. At most one question runs alongside and one waits; a question that
  continues the running conversation waits too. While either is there, a
  small wisp works beside Whiz; it also shows while a routine runs.
- **A notification** says when a question that took longer than 20 seconds
  has finished, or when a question needs your answer, while the box was not
  in view on the screen you are using (hidden, tucked, another display, game
  mode). Its buttons are the reply's own (Add to bar, Review change…, Open);
  Open brings Whiz out with that conversation. Settings → **Notify when Whiz
  finishes**: When the box is closed (default), Always, Never. Focus and
  game mode keep it in the notification centre, as any notification.
- **Replies** stay beside the character until closed. The box points at him
  with a small tail, and a faint light at the tail takes his mood: the accent
  normally, amber while he waits for you, red after a failure (every box has
  the tail, the light and the same raised look). The header says **Whiz**,
  who answered and how long it took; your question sits in a bubble on the
  right, up to three lines. The answer leads with its first sentence as a
  headline (`AssistantMarkdown`'s `lead`), and is laid out block by block: a
  short line ending in ":" right before a list becomes the list's small
  name; a bullet list whose items all start with a bold title becomes a
  tile with one titled row per item; other lists get small accent dots and a
  compact indent; `code` sits on a faint chip; paragraphs keep their space.
  Tables still use Qt's own Markdown, and raw HTML shows as written.
  A long answer scrolls inside the box, with its bottom edge fading and a
  **More** chip; what the answer left behind (a failure in a soft red tile
  that says whose answer failed, the agent's message and its fix, a staged
  change, routines, what changed, widgets) scrolls with it.
  Under it, quiet buttons: Speak, Copy, and Terminal (Continue in a terminal:
  opens the same Claude Code or Codex session in Kitty, for longer coding
  work). At the bottom is the reply's own field: type and press Enter to
  continue the conversation right there (Shift+Enter adds a line, Esc closes
  the reply); the microphone opens the box for that conversation and
  listens. A button drawn with only a glyph shows its name on hover or
  keyboard focus, and every button takes the pointer over at least 32 px.
  Each code block has its own **Copy** button. The reply's field carries
  attachments as the new box does: its screen button (with screen context
  on), `Super+V` or `Ctrl+V` for an image, and a file dropped on the open
  reply, which joins that conversation's next question, all shown as chips
  above it.
- **What he did.** Under an answer, a quiet **N steps** toggle opens the
  numbered list of the tools he used (the service keeps at most 60), each
  with its file, command or place in grey (`AssistantSteps`). It starts
  folded for every answer. The reply and History's conversations show it.
- **Try again and Edit.** A failed or stopped answer offers **Try again**,
  which asks the same question again in the same conversation with its
  agent, model and effort, and **Edit**, which puts the question back in the
  field to change before sending. In a conversation from History only the
  latest answer offers them. Try again does not send the question's images
  again (the service deleted them once used).
- **Lost context.** When the agent could not pick the conversation's
  session up again (deleted, or made on another computer) and answered in a
  new one, the answer says "I lost track of our earlier messages, so I
  answered this one on its own." The earlier questions still show; the agent
  just did not know them (`contextLost` under [Protocol](#protocol)).
- **A draft per conversation.** Words typed and not sent stay with their
  conversation: closing the box, opening another conversation or starting a
  new one keeps them, and going back brings them back. A new conversation
  has its own. Sending empties only the field the words came from; Try again
  and a question asked alongside leave it alone. The 30 most recently left
  drafts are kept, in the shell's memory until it restarts.
  Attachments, the screenshot and images still being attached belong to the
  conversation they were added in too: another conversation shows its own,
  and a question the service refuses brings them back to its own draft. A
  question asked alongside while Whiz works carries none.
  A question asked from elsewhere (Ask Whiz in the launcher, `cybex
  assistant ask`, Check this computer) starts a new conversation on its own
  and never takes the chips or screenshot waiting in the new question's
  draft. A file dropped on Whiz while he works waits in the draft of the
  conversation he is working in.
- **What changed** is listed under the answer, one row each with its own
  Undo: a preference named as Settings names it, where it lives
  ("Appearance · Theme") and its old and new value ("Glass effect Off → On";
  a value the preferences file did not hold yet reads as the default it stood
  at, never "default"), a file, a widget, an app installed for this account,
  a routine. `settings_set` returns the same label and page, and the agent is
  asked to call the setting by that name in its answer.
  **Undo all** undoes every row that still can. A row that cannot be undone
  any more says why: it was changed again by a later answer (undo that one
  first), or changed since by something else, which is left as it is.
- **Keeping out of the way.** Dragged near a corner or the middle of a side,
  he lands there (the spots show while dragging); anywhere else he stays
  exactly where he is dropped. Pushed past the left or right edge, he tucks
  away with only his hat brim and one eye showing. His star still shows
  (behind the right edge he faces left, so it does), resting on him shows
  his status, and a click or `Super+I` brings him out; picked up, he turns
  back.
  The first time he is tucked, a note beside him says where he went and
  that a click on his hat brings him back; it shows once
  (`assistantTuckHintSeen`), not again after he is hidden and shown.
  Notification toasts on his display keep clear of him: they end above him,
  or start below him when he sits near their corner
  (`NotifPolicy.assistantClearance`).
  A pointer that passes right across him, in and out quickly over a good
  part of him without slowing, makes him fade to a ghost and lets its clicks
  through to the window underneath. This is decided as the pointer leaves
  him, and he fades only once it has gone on out of his surroundings (48
  pixels), so a pointer that comes to rest on him, or overshoots him a
  little and comes straight back to click him, never fades him. Faded, he comes back once the pointer rests on him for a quarter
  second, a few seconds after it has gone elsewhere (so a return trip can
  still click what is under him), when fading is switched off, or at once
  if the pointer's position cannot be read (Settings → **Fade while working
  under Whiz**, on by default). Back under a still pointer, he asks Hyprland
  to move the pointer a pixel towards his middle and back
  (`hl.dsp.cursor.move`), only while it is still where it rested: Hyprland
  only sends a surface the pointer once it moves, so without that the next
  click would still reach the window underneath.
  Hyprland checks that the pointer is still there as it moves it. Until
  the pointer is his again (0.4 s at most) he keeps his faded look, so he
  never looks back while a click would still miss him. The rules and their
  numbers are in `Common/AssistantHelpers.js` (`passedThrough`, `passConfirm`,
  `fadeStep`, `fadePollMs`, `refocusStep`, `refocusLua`).
- **From a terminal**, `cybex assistant ask "…"` asks the same assistant and
  prints the reply. With **Ask first** selected, approval cards appear on screen.
  `cybex assistant status` says whether the service runs, whether each
  agent is installed and signed in (installed alone is not ready), and what
  the question at work is doing; `--json` prints the service's own `hello`
  answer.
- **Screen context**, when enabled in Settings → Assistant, adds a screen
  button to the box. It attaches one screenshot of the display the character is
  on, taken with the character hidden, to that one question. The image is
  deleted when the reply finishes.

## What it may do without asking

Tool permissions default to **Always allow** for both Claude Code and Codex.
Commands, file edits and other tool requests proceed without permission cards,
including across conversations and service restarts. Settings → Assistant →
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
| `desktop_status`, `settings_search`, `settings_get`, `wallpaper_search`, `software_search`, `doctor_run`, `routine_list` | Look: windows, workspaces, displays, theme; Settings' rows, with the values of those `settings_set` may change; Wallhaven; Flathub; the system check; routines | Yes, also alongside and in routines |
| `settings_set`, `wallpaper_set` | Change a preference (checked exactly as the Settings window checks it; the assistant's own settings are refused) or the wallpaper (a Wallhaven image is downloaded into the wallpaper folder) | Yes; listed under Changed |
| `routine_create`, `routine_delete` | Create or remove a routine | Yes; listed under Changed |
| `app_open`, `window_focus`, `window_move`, `workspace_switch` | Open an app, focus or move a window, show a workspace | Yes |
| `settings_show` | Open Settings at one row, where a small Whiz points at it, or on its page (see below) | Yes, but not alongside or in routines: opening a window is not looking. Nothing to undo |
| `window_close` | Close a window | **Always asks**, even under Always allow: the app may have unsaved work |
| `flatpak_install`, `flatpak_remove` | Install or remove a Flathub app for this account (`cybex software flathub`), waiting until it is done | Asks under Ask first; listed under Changed, and Undo removes or reinstalls it |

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

`settings_show` ("Show me where") takes one `row`. The agent is told to use
it when the person asks where a setting is or how to find it, and to change
a setting with `settings_set` when asked to change it. For a row with a key
or an anchor, Settings opens at the row (its own tab, a widget's dialog, an
unfolded **Advanced** group), and the tool answers once Whiz stands there,
with where it is in the words the window shows: `{"row", "label", "page",
"tab", "group", "widget", "where": "Appearance › Glass effect", "shown":
true}`. A row with neither cannot be found on its page: Settings opens that
page and tab (or the widget's dialog) without Whiz, ends a guide that was
running, and answers at once with `"shown": false` and a `note` that says
where on the page to look, which the agent passes on. An unknown row, a
setting no row shows, and a row this computer does not show (Settings looks
for four seconds) fail with a sentence for the agent. Its step reads
"Showing a setting" and its `stepKind` is `change`: like `app_open` it acts
on the desktop, so the corner Whiz casts while the window opens.

In Settings (`Settings/SettingsGuide.qml`), a 48 px Whiz in the `pointing`
pose stands beside the row, facing it, and points with his wand; the row
keeps its search wash and gets a 2 px accent ring for as long as he points.
Where he stands is plain geometry (`Common/SettingsGuide.js`): the first of
these spots whose box covers neither the row's label as drawn nor any of
its controls (nor its changed mark and reset chip), and lies in the page's
visible area and margin, wins: before the label in the page's margin,
pointing right; between the label and its control, pointing at the
control; after the row, pointing left; over the row pointing down; under it
pointing up. He arrives with a short drop and a landing, flicks his wand to cast a
brief glowing arc and border sweep across the row, glides when a second
call moves him (casting again once settled), and holds still once settled
(about three seconds): no animation and no frame drawn for him while he
points. With reduced motion he is simply there. He waits unseen while the row is scrolled out of
view. The guide ends, and he leaves, when the person changes that setting,
leaves the page or tab, closes Settings, another jump lands (search, a Home
link), the row goes away (a dialog closed, a group folded) or after 30
seconds. One guide at a time. Nothing of him exists between guides; the
corner Whiz is not involved.

## Changes and Undo

Everything Whiz changes is recorded in a change log
(`desktop/assistant/cybexos_assistant/changes.py`). A preference changed
in `shell.json` becomes one entry per key, by its value rather than its
bytes, so the shell rewriting the file does not stop Undo; a widget is one
entry for its folder; other files one entry each, with the earlier version
kept on disk (0600) so Undo survives a restart of the service. Apps, routines
and staged system changes (which Software Update owns and undoes) are entries
too. Settings → Assistant → **Changes Whiz made** lists them by day, links each
to its conversation, and offers Undo, Remove or Delete while it can still be
undone. The log follows **Keep conversations**: 30 days, forever, or nothing
saved; clearing the history clears it too.

## Routines

A routine is a question Whiz asks on a schedule: every day, every week on a
day, every month on a day (1–28) at a time, or after each kept Cybex OS
update. Create one by asking ("every Monday morning, check this computer"),
which the agent does with `routine_create` and the reply shows as a
**Routine created** card, or in Settings → Assistant → **Routines**, where
each can also be run now, paused, edited or removed.

A routine runs only while the person is logged in, when Whiz is free; one
missed while the computer was off runs once at the next chance. It only
looks: its question may not change anything, and fixes wait for the person
in its conversation, which History marks with a calendar. Its reply starts
with a verdict line the service reads and removes. With a finding, or always
when the routine says so, a notification follows and Whiz's star stays amber
until the conversation is opened; with nothing to report, only History has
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
| `assistantApprovalPolicy` | `always` (Always allow), `ask` (Ask first) | `always` |
| `assistantClaudeModel` | `default`, `fable`, `sonnet`, `opus` (`Common/AgentModels.js`), or another name the agent accepts, kept as written | `default` |
| `assistantCodexModel` | `default`, `gpt-5.6-luna`, `gpt-5.6-terra`, `gpt-5.6-sol`, or another name, as above | `default` |
| `assistantClaudeEffort` | `default`, `low`, `medium`, `high`, `xhigh`, `max` | `default` |
| `assistantCodexEffort` | `default`, `none`, `low`, `medium`, `high`, `xhigh`, `max` | `default` |
| `assistantCodexFast` | Codex's Fast tier (only with a ChatGPT sign-in) | `false` |
| `assistantSpeak` | spoken replies | `false` |
| `assistantScreenContext` | offer the screen button | `false` |
| `assistantHistory` | keep conversations and the change log: `month` (30 days), `forever`, `session` (until you log out; nothing saved) | `month` |
| `assistantNotify` | notify when a question finishes or waits: `closed` (while the box is not in view), `always`, `never` | `closed` |
| `assistantHover` | resting the pointer on Whiz: `status`, `open` (the box), `nothing` | `status` |
| `assistantFade` | fade and let clicks through after a pointer passes right across him | `true` |
| `assistantWindowContext` | a new question carries the focused window's app and title | `true` |
| `assistantTuck` | the screen edge he is tucked behind: `""`, `left`, `right` | `""` |
| `assistantSize` | Whiz's size: `small`, `medium`, `large` | `medium` |
| `assistantTuckHintSeen` | the first tuck's hint was shown | `false` |
| `assistantAllWorkspaces` | show him on every workspace instead of the one he was called to | `false` |
| `assistantShown` | the character is on screen | `false` |
| `assistantWorkspace` | the Hyprland workspace he is on (`0` until he is first placed) | `0` |
| `assistantScreen`, `assistantX`, `assistantY` | where it was left | primary display, top right |

### The character

Whiz is a small figure in a charcoal cloak and cape under an oversized,
slightly crooked hat with the red Cybex band. His face stays in shadow; two
glowing ice-white eyes, with eyelids, carry the expression. He has pale
mittens on sleeves that stretch, a wand, boots, and a star that hangs from the
tip of his hat. His hands show at rest.

`pose` on `Assistant/Wiz.qml` is one of these:

| Pose | What he does | When the assistant shows it |
| --- | --- | --- |
| Idle | stands, blinks and glances around | nothing else below applies |
| Drowsy | eyelids half down, hands tucked in | ten minutes (`DROWSY_AFTER_MS`) without a hover, click, question, box or drag, while nothing runs or waits for you (no question at work, alongside or Up next, no unseen reply, no routine's finding) |
| Listening | leans in with a hand at his ear; the hat rises with your voice | you are talking, or the box or History is open |
| Thinking | looks up, a finger tapping his chin; runes circle the hat | the step is `think` or there is none yet, and while your words are transcribed |
| Working | the same as casting | the step is `tool`, any other tool; also any tool step from a service that sends no `stepKind` |
| Reading | holds an open book; his eyes run along the lines | the step is `read`: a file, a page, an image or a look-only desktop tool |
| Searching | his hands round a glowing orb | the step is `search`: the web, files or the desktop's search tools |
| Writing | writes line after line on a scroll with a quill | the step is `write`: editing a file |
| Casting | waves his wand; a spell glows at its tip | the step is `run` (a command) or `change` (a desktop tool that changes or acts) |
| Brewing | stirs a cauldron; bubbles rise | the step is `install`: adding, removing or updating an app, or staging or applying a system change |
| Delegating | an open hand towards the wisp beside him | the step is `delegate`: a helper agent |
| Needs input | peeks from under the brim with a hand raised | a question waits for your answer, or a routine found something |
| Pointing | points his wand at the box: down, or up when it opens above him | the reply in view offers **Add to bar** for a widget that is not on the bar yet, however it would have got there (the shell's own list, `UserPlugins.enabledWidgets`), or **Review change…** (built and checked), once the celebration is over |
| Finished | happy eyes, a nod and a short sparkle | for 2.4 s after a question completed in under a minute |
| Proud | a thumbs-up and a sparkle | for 2.4 s after a question completed that ran a minute or more (`PROUD_AFTER_MS`) |
| Happy | happy eyes | speaking a reply |
| Greeting | tips his hat and waves | not by the assistant: the welcome guide's hello |
| Shrug | open hands, one eyelid down | for 2.4 s after a question completed in which the ownership rules refused something it asked for (`turn.refused`), however long it ran |
| Sorry | hat tipped down, worried eyes, wringing his hands | the reply in view failed |
| Curious | leans in, one eye wide, hands out | a file or image is held over him, about to be dropped |
| Asleep | hat down, eyes closed, three still z's | the assistant service is not running |
| Carried | see below | you are dragging him |

`AssistantHelpers.characterPose` picks the assistant's pose, the most urgent
first: carried, asleep, curious, listening to your voice, needs input, the
work pose (thinking while your words are transcribed), a routine's finding,
the celebration (shrug, proud or finished), happy, drowsy, sorry, listening
to the box, pointing, idle. Greeting is there for the welcome guide; other
surfaces use the rest as [Whiz elsewhere](#whiz-elsewhere) says.

The star on his hat is his one status light. It replaces the amber and the
blue pip he used to carry:

| Star | It says |
| --- | --- |
| Dim | nothing to report |
| Accent, twinkling | he is at work |
| Accent, steady | a reply you have not seen (`unread`), or he is attentive: listening, pointing, a finished turn |
| Amber, pulsing | your move |
| Red | it failed |
| Dark | asleep |

A ring round the star fills as a job reports how far it is (`progress`, 0 to
1; below 0 there is no ring). The star swings on its thread when he changes
pose. Only Software Update's status page sets `progress`, from the same
measured fraction as its progress bar: a download whose size is known, or
the firmware's percent. A turn reports only steps, never how far it is, so
the assistant's Whiz has no ring.
`helper` puts the wisp beside him in any pose but asleep: the assistant sets
it while a second question is answered alongside, one waits Up next, or a
routine runs (`Assistant.helper`), and only then, as the wisp keeps him
drawing. Without the service nothing runs or waits, whatever it last said
about its questions: no wisp, no working box, and asleep he draws nothing.
`facing: -1` mirrors him, so he can point the other way and his star shows
when he is tucked behind the right screen edge (`Assistant.facing`; picked
up, he faces right again); what is written ("?!", the z's) still reads the
right way round.

His magic takes the theme's accent: the runes, the spell, the lit star and
its ring, the orb, the cauldron's brew, the wisp, the lines he writes, his
wand arcs and the light they cast on him. His eyes stay ice-white, and
amber and red stay amber and red. Still pictures of him (the terminal,
notifications, the installer) are in Cybex blue.

Between Whiz and his box, a GPU-accelerated luminous arc
(`Assistant/AssistantMagicArc.qml`, `Shaders/magic_arc.frag`,
`Common/WandArcHelpers.js`) connects his wand or hat star to the card on
five moments:

- **Reply ready:** Whiz flicks his wand as the reply blooms open, sending a
  comet and tiny star glints into the box's tail with a ripple ring, border
  glow and soft light sweep across the card (completed replies only, never
  failed or stopped ones).
- **Working box open:** while the working box is open during an active turn,
  a quiet stream flows from his wand (while casting or working) or his
  twinkling hat star (in other work poses) into the box's tail, swelling
  gently as streamed words arrive. Closing the box unloads it at once.
- **Approval needed:** when a turn waits for your decision, he flicks an
  amber cast into the card's tail with an amber ripple and border sweep.
- **Sending a question:** a brief reverse spark shoots from the box's tail
  up to his hat star and sets it swinging.
- **Settings guide:** when "Show me where" lands beside a row, he flicks a
  short arc into the highlighted row edge with a border glow and sweep.
- **Software Update:** when a busy stage starts (checking, preparing,
  installing, finishing), he flicks his wand once, curving an arc around the
  heading to light up the progress bar briefly; other update pages stay calm.
- **Welcome guide:** a greeting spark into his speech bubble on Hello, a
  wake-up arc onto the checkmark when Connect sign-in succeeds, an amber arc
  onto **Ask Whiz** on Ready only when the system check has findings (no blue
  animation while checking or when clean), and a stardust comet trail along
  his corner hop with a touchdown ripple when he lands on the desktop.
- **Launcher, Notes and desktop:** a single spark across the Launcher's
  **Ask Whiz** row when a search misses (plus an inward receive spark when
  Enter hands the question to him), a downward wand glint onto **Write a
  note** when the empty Notes popover opens, an inward catch spark on file
  drops, and a landing ripple when **Bring Whiz here** moves him across
  screens or workspaces.

The wand arcs are on by default whenever motion is allowed
(`!Theme.reducedMotion && !Activity.idle`), skip the shader on software
rendering, and unload their `Loader` completely at rest (0 fps, no input
region).

His hands do something in most poses. While he works they keep moving: he
taps his chin, circles the orb, writes, waves the wand, stirs. A pose that
is not work moves once as it arrives and then holds still: three waves of
hello, a thumbs-up, a shrug, wringing hands, two jabs of the wand. His eyes
follow the pointer while it rests on him.

Dragging him is a small panic. Picked up, he jumps, his hat pops off, "?!"
flashes, sweat flies, his hands go up and his feet come out from under the
cloak, kicking. While you move him he swings from where you hold him, his
bottom trailing, his hands flailing, and follows the pointer's speed and
direction: pulled sideways, his hat and its tip blow back, the star streams
out behind, his hands and feet trail and his eyes look ahead; lifted, the hat
is shoved down over his eyes; dropping, it floats off above him while he
stares up at it. A diagonal drag combines both and stretches him along it.
Held still, he trembles and sweats. A few quick back-and-forths make him
dizzy: spiral eyes, his hat askew and stars circling it, for about two seconds
after he is put down. Dropped, he lands with a thud, eyes squeezed shut and a
puff of dust, harder the faster he was moving; his hat lands a beat later,
crooked, and he shakes it straight.

Whiz is cheap to keep on screen. He is drawn from still layers
(`desktop/quickshell/assets/wiz/`), each rendered once at its final size and
then only moved: no canvas, and no per-frame script except while he is being
dragged. A sleeve is one picture, turned and stretched from the shoulder.
Only what every pose shows is always there: his body, face, hat, hands and
star. What a pose or a moment adds (the runes, whatever he works with, the
wisp, the z's, the sparkles, the progress ring, his legs and all that a drag
throws about) is made as it fades in and let go once it has faded out, which
takes the main thread about half a millisecond. A Whiz that never works, like
the one in the empty notification centre, holds none of it.

The overlay covers the whole display, so every frame he draws is a frame of
the display. Idle, he holds still between blinks, glances and a rare wobble of
the hat: a few frames a second, against sixty for a canvas redrawn every frame.
Continuous motion is reserved for a running turn, recording, a helper's wisp
and a drag; after a drop he is still again within about three seconds. A
waiting question pulses the star and waves his raised hand three times, then
once every eight seconds. Asleep, he draws nothing: his z's stand still. Only
the welcome guide's Connect step sets `snoring`, which makes them rise beside
his hat and fade in a loop, the cue there that he sleeps until an account is
connected. With reduced motion, the power saver profile or an idle session he
holds each pose still: every loop and gesture stops at once, a fade already
on its way runs out within half a second, and nothing runs while he is hidden.

Three things Qt's Animators do when they stop shape `Wiz.qml` (measured in
Quickshell on Qt 6.12). One that is stopped leaves its item where it was; in
a sequence only the last step does, an earlier one falls back to where the
item stood. `complete()` does not end one: it runs on to its end. And
stopping one emits `finished`. So every loop puts back what it moved as it
stops, whatever plays once is stopped and put back when he may no longer
move, the star turns a quarter at a time instead of in a loop that runs to
its end, and the animation that settles him between poses is never started
again while it runs. `tests/quickshell/wiz.test.cjs` reads every item an
Animator moves from the file and fails for one that is not put back.

The accent costs nothing per frame either. The layers that carry magic are
drawn again from the rig once per accent (a few milliseconds) and shared by
every Whiz on screen (`Common/WizArt.qml`); a change of theme redraws them
once. The ring's arc is drawn again only when `progress` moves a sixtieth.
Qt loads a picture in the accent off the main thread, so the first time a pose
needs one it shows a frame or two into the pose's fade. `WizArt` also holds
the one copy of the rig: a script imported by `Wiz.qml` itself would be loaded
again for every Whiz and every part he is built of.

Measured against the Whiz he replaced (2026-11-26), each pair at the same
moment, in a private headless Sway with Quickshell drawing on Mesa's llvmpipe,
where the processor does the graphics card's work too: idle and a waiting
question draw the same few frames a second as before (about 10 and 14,
averaged over 80 s) for the same processor time, and every kind of work draws
the display's 60 frames a second, as the old working pose did, for up to a
tenth more time on the main and render threads together.

He holds less memory than that Whiz did. Counted as the difference between nine
of him on screen and one (the shell's private memory, three runs each, all
within 0.1 MB), a resting Whiz holds 0.9 MB, where the old one held 4.4 MB,
2.7 MB of it his own copy of the rig's script. After every pose and a drag he
holds 2.0 MB (5.7 MB before): what has run once keeps that much, and further
turns add nothing. The first Whiz on screen also brings the rig and the
pictures, 5.3 MB in all (11.6 MB before), and each further size he is shown
at brings its own pictures, about 0.5 MB. The shell's total says little about
him: its allocator hands freed memory back late, so the total moves by tens of
megabytes between identical runs.

His artwork, poses and timing live in `Common/WizRig.js`. After changing it,
run `scripts/export-wiz` to rebuild the layers, the still poses in
`assets/wiz/` and the installer's pictures; the tests fail while they are out
of date.

<a id="wiz-elsewhere"></a>

### Whiz elsewhere

The same character shows the state of the system's other long or uncertain
moments, and each pose means the same thing everywhere: thinking is checking,
working is changing something (casting a command or a setting, brewing an
install), the amber star is your move, listening is a question to you, sorry
(with the red star) is a failure and asleep is nothing available. He speaks
only once, in the welcome guide's hello; everywhere else he only shows.

| Where | What he shows |
| --- | --- |
| Installer ([installation](installation.md)) | the system check (thinking, then happy, or the amber star), the Software step (the amber star), the installation (brewing), done (finished), stopped (the amber star) or failed (sorry) |
| Welcome guide ([welcome](welcome.md)) | a greeting on Hello, asleep on Connect until an agent is signed in, the system check on Ready, then the hop to his corner |
| Software Update ([updates](updates.md)) | every status page: thinking while checking, brewing while preparing, installing or restoring, with the ring round his star when a download or the firmware reports how far it is; a thumbs-up for a kept Cybex OS version and its What's New |
| Launcher | **Ask Whiz** when nothing matches: curious, hands out for your words |
| Notifications | the empty notification centre; asleep under Focus |
| Notes | the empty notes popover, pointing at **Write a note** |
| Settings | only when asked where a setting is: beside its row, pointing at it ([Desktop tools](#desktop-tools)) |
| The assistant's own notifications | a still picture of the news: finished, needs input or sorry |
| Kitty's fastfetch ([branding](branding.md)) | a still picture: idle, the star dim |

He stays out of permission prompts, the installer's disk choice and erase
review, Settings pages (he appears there only when asked to show a
setting), the update review, the menubar, other notification toasts, the
boot menu, the boot splash and its disk unlock, the lock screen and the
recovery desktop. While the welcome guide fills the
screen, its Whiz is the only one: the corner Whiz waits and takes over when the
guide closes.

The menubar, boot splash and documents use the corresponding logo assets
from [the brand directory](../assets/brand/README.md).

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
    routine). His name, Whiz, is one constant (`NAME` in `__init__.py`)
    used there and in the desktop tools' descriptions. The instructions stay
    short and point at the installed `cybexos` skill
    (`/run/current-system/sw/share/cybexos/skill/SKILL.md`) for the details;
    its `references/assistant.md` holds the rules for him. A test
    (`PromptSkillAgreementTest` in `tests/nixos/test_assistant_wiz.py`) keeps
    the two in agreement: every `cybex` command the prompt names must parse
    as a public command of the real CLI and be documented in the skill.
  - `changes.py` — the change log behind Undo.
  - `routines.py` — routines and their schedules.
  - `desktop.py` — the desktop tools: schemas, kinds and step labels.
  - `mcp.py` — the tools as an MCP server, which forwards each call to the
    service as `desktop.call`.
- `desktop/quickshell/Common/Assistant.qml` — the shell's client: connection,
  turn state, voice, screen capture, attachments, notifications and
  placement. `Common/AssistantTools.qml` carries out the desktop tools only
  the shell can.
- `desktop/quickshell/AssistantWindow.qml` and `Assistant/` — the overlay
  surface, the character, the composer, the working pill and the reply card.
- `desktop/quickshell/Bar/Modules/Assistant.qml` — the menubar button.

State lives in `~/.local/state/cybexos/assistant/`: `state.json` keeps the
last answer for the box (only while its conversation exists and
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
| `turn.start` | `{text, agent, model?, effort?, fast?, conversation?, screenshot?, attachments?, context?}` | `{turn}` (its `lane` says whether it runs in the main lane or alongside), or `{queued}` when it waits. `attachments` is a list of `{kind, label, path?, text?}` (`kind` is `window`, `selection`, `text`, `file` or `image`), and an image also carries `screenshot`: `true` for a desktop screenshot Whiz took, `false` for the person's own picture (below); error `-32001` once one question already waits, `-32002` for a conversation no longer in the history. Without `conversation` the question starts a new one; with it, it continues that conversation with its own agent. `effort` is one of the agent's levels (`""` or `default` leaves it to the agent; a level only the other agent has is dropped); Claude Code gets `--effort`, and a new model or effort restarts its process on the same session. `fast` is for Codex only: `true` sends the `priority` service tier, `false` the `default` tier (standard speed even when `config.toml` asks for Fast), absent sends none; with a sign-in other than ChatGPT the service turns it off |
| `turn.stop` | `{lane?}` | `{stopped}`; `lane` is `main` (default) or `side` |
| `queue.remove`, `queue.run` | `{}` | `{ok}` — drop the waiting question, or stop the main one so it starts now |
| `change.list` | `{}` | `{changes: [entry]}`, newest first, each with `status` (`applied`, `undone`, `blocked` with `blockedBy`, `changed`, `system`) and `undoable` |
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
- `notice {text}` — something the box should say (a waiting question that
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
