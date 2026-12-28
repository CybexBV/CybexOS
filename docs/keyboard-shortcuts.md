# Keyboard shortcuts

Press `Super+K` to open the shortcut sheet. The Control Center can have a
**Shortcuts** tile for it (**Edit**, at its foot). It lists the keybindings Hyprland actually has, read with
`hyprctl binds -j` each time the sheet opens. There is no separate list to
fall out of date. The keyboard is in its search line as it opens: type what you
want to do ("film", "copy"), a group or keys ("super q") and only those
shortcuts stay. The arrows, Page Up and Page Down move the list meanwhile, and
Escape empties the line before it closes the sheet. A failed read says "Couldn't read your shortcuts right
now.", with the command's reason (such as `hyprctl exited with status 1`) in a
smaller line under it and **Try again** below.

A binding appears in the sheet when it has a description. Descriptions use
the form `Group: Label`, for example `Apps: Terminal`. Cybex OS's own groups
are Shell, Apps, Web apps, Development, Windows, Workspaces, Clipboard,
Capture and Dictation, in that order. The sheet and Settings call the first
**Cybex OS** and the clipboard's **Copy and paste**
(`KeybindHelpers.GROUP_FACES`, with each group's icon and colour); a
description keeps the short word. New groups follow them, and a
description without a group is listed under Other. Several bindings with the
same description show as alternatives, and numbered bindings such as
`Switch to workspace 1` to `10` are shown as one row.

`Super+I` (**Ask Cybex**) opens Ask Cybex, the Cybex OS Assistant: tap
it to type a question, or hold it, speak, and release to send. While a
question runs, a tap opens the panel with its progress and a field to ask
something else meanwhile. `Super+Shift+I` (**Ask about the
selected text**) opens the panel with the selected text attached. See
[Cybex OS Assistant](assistant.md).

`Alt+Space`, `F9` or `Super+Ctrl+X` (**Dictation: Start or stop**)
dictates into the focused window: an orb listens, and your words are typed when
you press it again or press `Escape`. `Alt+Shift+Space` (**Dictation: Type
the last one again**) types the last one into the window you are in now. See
[Dictation](dictation.md).

`Super+Tab` (**Windows: Overview**) opens the window overview: every
workspace's windows as live thumbnails, with arrow-key, filter and
drag-to-move controls. Press `Ctrl+S` in the overview to manage
[saved desktops](overview-and-dock.md#saved-desktops).

The volume, brightness and media keys are described as `Hardware keys` so
`hyprctl binds` still explains them, but the sheet leaves that group out: the
keys are labelled on the keyboard itself.

The sheet is a card with two columns, and three on a wide screen when two would
scroll for long, and keeps the groups in reading order: down the first column,
then the next. The split puts
whole groups in each column so the columns end at about the same height. A row
whose keys do not fit beside its label puts them on the lines below it.

The pencil at the top of the sheet closes it and opens **Settings →
Keyboard shortcuts**. A small filled dot after a label marks a shortcut you
changed in Settings or added there; a ring marks one that
`~/.config/cybexos/hypr/user.lua` sets or changes.

## Changing shortcuts in Settings

**Settings → Keyboard → Shortcuts**, the Keyboard page's second tab, lists every Cybex OS
shortcut in the sheet's group order. A compact toolbar sits above the list:
**List** or **Keyboard map** and **Add shortcut** on one line, then the
page's search field with the filters beside it. Search by name (in English or
the interface language) or by keys, such as `super+b` or `Super Enter`. The
filters narrow the list to **Changed** shortcuts, **Conflicts** (two shortcuts
on the same keys, or a key Hyprland dropped when it loaded your changes) or
**Hand-written** ones, which your `user.lua` binds. **Keyboard map** draws the
`Super`+letter and `Super`+digit keys with what each one does: a key in use is
lit and names its action, a free key is plain with a dashed outline, a lock
marks a protected key and an amber edge with a warning mark a key used twice.
The welcome guide's map uses the same meanings and legend. A name too long
for its key shows its group's icon; pointing at a key names it in full, and
the detail under the map names the chosen key (it follows the arrow keys).

Each row shows its keys and three actions:

- **Change** (the pencil, or `Enter` on a focused row) records new keys. Press
  the combination you want; it appears as you press it. `Escape` cancels and
  `Backspace` or `Delete` clears what you pressed. A row with keys offers
  **Replace current keys** or **Add as another key** (up to four). The
  recorder dims the whole Settings window and keeps its buttons in view
  below its scrolling body, even at the window's smallest size.
- **Reset** is the row's undo arrow, shown while you point at a changed row
  or move to it with `Tab`.
- **Disable** (or `Delete` on a focused row) removes all of the action's keys.

Pointing at the pencil or the minus, or moving to it with `Tab`, names it:
**Change shortcut** and **Disable shortcut** (**Edit shortcut** and **Remove
shortcut** on your own shortcuts).

While the recorder listens it asks Hyprland to pass every key through,
including ones that would normally lock the screen or switch workspaces. That
pause ends as soon as a combination is complete, when you cancel, and when the
window loses focus, in which case **Record again** continues.

The recorder refuses a key on its own (except `F1`–`F24` and the media and
hardware keys), because you could no longer type it; mouse buttons; power and
sleep keys; and `Ctrl+Alt+F1`–`F12`, `Ctrl+Alt+Delete`, `Ctrl+Alt+Backspace`
and `SysRq`, which stay with the system. It then checks what else uses the
keys:

- **Protected shortcuts** — lock screen, log out, Settings and the shortcut
  sheet — always keep their default keys, and nothing else can take them. You
  can give them more keys: their defaults show as dimmed keycaps with a lock
  in the list, in the recorder and on the keyboard map, and a note under the
  group says once what the lock means. **Replace added keys** replaces only
  the keys you added. They cannot be disabled. Keys you added to a protected
  shortcut are ordinary keys that another shortcut may take with **Use it
  instead**.
- A combination that `user.lua` binds cannot be taken here: `user.lua` loads
  after these settings and wins. Change it in that file.
- A hardware key (volume, brightness, media) that already uses the keys
  cannot be taken either; the recorder names it ("Used by a hardware key
  (Hardware keys: Mute audio). Choose another key.") and offers only
  **Record again**.
- Any other shortcut using the keys is named in a question that names both
  shortcuts ("Super + M is used by Slack. Use it for Browser instead? Slack
  will lose it."). **Use it instead** takes the keys from it. Because that
  changes another shortcut, it is never the default: focus starts on
  **Record again**, so `Enter` records again rather than taking the keys.
- When your keyboard layout cannot be read, a `Shift` combination is stored
  by its key code and the recorder cannot be sure which shortcuts share it.
  It then says the keys **may conflict** with the shortcuts it names. **Use
  anyway** keeps them all: nothing is taken from a shortcut that only might
  share the key.

Personal bindings that only `user.lua` defines, mouse drags and hardware keys
are read-only. A Cybex OS shortcut that `user.lua` changed can still be edited
here, and says that `user.lua` wins wherever both set the same keys.

**Add shortcut**, or a free (dashed) key on the keyboard map, adds your own
shortcut. Choose what it opens: **An app** from your installed applications,
**A website** (opened in your default browser), **A web app** (Slack,
WhatsApp, YouTube, Google Photos, X and any others you installed), or **A
command**, which runs as one line through Hyprland. Give it a name and group
for the sheet and record its keys. Your own shortcuts can be edited and
removed from their rows.

Changes collect until you choose **Apply** in the bar at the foot of the page,
or **Discard**. While the Add form is open the bar steps back, so the form's
own **Add shortcut** is the one main button; finish or cancel the form first.
Applying reloads Hyprland's configuration: your shortcuts change and open
windows stay as they are. If the reload fails the previous file is restored
and the error appears on the page. **Reset all…**, at the
foot of the page (under the banner while `keybindings.json` is unreadable), asks before
it returns every shortcut to its default and removes your own; that too waits
for Apply. Nothing in Settings writes `user.lua`. `Escape` closes an open Add
form or Reset question first; a second `Escape` closes Settings.

The welcome guide's **Shortcuts** step shows the same keyboard map and the
main shortcuts with **Edit**, with its own Apply bar, and links here.

### Files involved

| File | Owner | Purpose |
| --- | --- | --- |
| `desktop/hypr/bindings.lua` (vendor, read-only) | Cybex OS | The actions, their stable IDs and default keys |
| `~/.config/cybexos/keybindings.json` | Settings | Your changed keys and custom shortcuts |
| `$XDG_RUNTIME_DIR/cybexos/keybindings-state.json` | Hyprland's config load | The resolved keys, conflicts and displaced keys, read by the shell |
| `~/.config/cybexos/hypr/user.lua` | You | Personal Lua, loaded last; never written by Settings |

## Browser and password manager

Super+B opens your browser and Super+Shift+B opens a private window.
Super+Shift+/ opens the password manager you picked. Choose them in
Welcome or Settings → Applications. The password manager action keeps
its original ID `apps.1password` so your custom keys still work.

## Web apps

The Web apps group opens the web apps Cybex OS installs for every account:
`Super+M` Slack, `Super+W` WhatsApp, `Super+Y` YouTube, `Super+Shift+P` Google
Photos and `Super+Shift+X` X. Each binding runs `cybexos-webapp launch ID`,
which opens the site in your browser: in a window of its own in Google Chrome,
the default with proprietary applications, or another Chromium-family browser
you chose, such as Brave Origin, and as an ordinary page in Firefox or Ardia. Remove one with **Remove web app…** in the launcher
or `cybexos-webapp remove ID`; it is not added back by later updates, and its
shortcut then shows how to reinstall it. Add other sites with **Install web
app…** in the launcher or `cybexos-webapp install --url ADDRESS`. Installed web
apps appear in the launcher's Apps tab.

## Clipboard history

`Super+Ctrl+V` opens the launcher on its Clipboard tab. `Enter` pastes the
selected entry into the window you were using, `Shift+Enter` only copies it,
and `Ctrl+P` pins it so it stays at the top of the list after the history is
pruned or cleared. `Shift+Delete` removes an entry, and `Ctrl+Z` brings it back
for the next six seconds, or until the launcher closes.

A copy stays pasteable after the app it came from quits: when the clipboard
goes empty and that app is gone, the entry stored last is put back, once, as
the text or image it was. A clipboard emptied while the app still runs (a
password manager's timer, `wl-copy --clear`) stays empty. Nothing is put back
over a newer copy, nor a copy a password manager marked as secret (those
never reach the history) or made while a password manager's window had focus.

## Capture

| Keys | Action |
| --- | --- |
| `Print`, `` Super+` `` | Screenshot: drag out a region, click a window for just that window, or click outside every window for the whole screen |
| `Shift+Print` | Screenshot of the focused screen, saved and copied at once |
| `Alt+Print`, `` Super+Alt+` `` | Scrolling screenshot |
| `` Super+Shift+` `` | Start or stop a screen recording |
| `` Super+Ctrl+Shift+` `` | Start or stop a screen recording with the webcam |
| `Super+Shift+O` | Copy the text, or the QR code or barcode, in a region |
| `Super+Print`, `Super+Shift+C` | Pick a colour |
| `Super+Ctrl+Print` | Open **Capture**, with all of these in one window |

**Capture** (`CaptureStudioWindow.qml`, `Capture/`) shows each way to capture
with the keys it has now; a click or `Enter` starts it once the window is gone.
The arrows move between them. Under **Lately** are your five newest screenshots
and recordings: a click opens one in the editor or the player, and under the
pointer or the keyboard each can be copied, opened or moved to the bin
(`Delete`). The folder button opens `~/Pictures/Screenshots`.

While something is recorded, Capture says what, for how long, and that it has
no sound, and **Stop** ends it; the film then appears under Lately. The moving
bars show how much moves on the screen, measured from the recorder's own
processor time (`CaptureHelpers.pictureLevel`): a still screen is a row of
dots. Where filming falls to the processor, the two film tiles say so.

Screenshots are taken by [Omasnap](https://github.com/omacom/omasnap), the
screenshot tool Omarchy uses. It opens on the focused screen and captures it
before you choose, so nothing moves under the pointer. Pressing the shortcut
again closes it. Its controls follow the desktop's colours. While choosing:

| Key | Action |
| --- | --- |
| `Tab` | Cycle the region's shape: free, square, 3:4, 16:9 |
| `S` | Switch to a scrolling capture |
| `R` | Use the last region again |
| `Ctrl+A` | Select the whole screen |
| `Super+Arrow`, `Enter` | Move between windows, and capture the highlighted one |
| `E` | Open the editor after the capture |
| `Space` | Show or hide your recent captures at the right edge; click one to edit it again |
| `?` | Show or hide the list of keys |
| `Escape` | Cancel |

Each screenshot is saved in `~/Pictures/Screenshots` and copied to the
clipboard. A preview stays in the corner of the screen for a few seconds:
drag it into an app to attach the image, or hover it to copy it again, pin it
on top of your windows or edit it. `Shift+Print` shows a message with the
picture instead: **Edit** (or a click) opens the editor, **Show** its folder,
and the bin throws it away, with **Undo** to bring it back.

The editor keeps every arrow, shape, text and highlight movable after you
draw it. It also redacts, crops, cuts a band out of an image, reads text
(OCR) and adds a background. `Enter` copies and saves the result, `Ctrl+C`
only copies it and `Ctrl+S` only saves it. To annotate an image you already
have, run `omasnap FILE`, or `omasnap --clipboard` for the image on the
clipboard. Settings, such as the folder screenshots are saved in, go in
`~/.config/omasnap/omasnap.conf`; see Omasnap's README.

For a scrolling screenshot, drag out the area, then choose how it scrolls:
**Scroll** captures while you scroll the content yourself, and **Auto**
scrolls it for you until the page stops moving. Click **Done** or press
`Enter` to finish, and the frames are joined into one tall image.

A webcam recording shows a round camera preview in a corner of the recorded
area, and the recording includes it. Drag the preview to move it to another
corner. It closes when the recording stops. Without a camera the recording
goes ahead without it, and a message says so.

When a recording stops, a message shows a still of it, with **Play**, **Show**
and the bin. Recordings are kept in `~/Videos/Screen Recordings`.

Recordings use the graphics card's video encoder when its driver offers H.264
encoding: VA-API on Intel and AMD, and NVENC on NVIDIA with the proprietary
driver. Otherwise they are encoded in software, as is an attempt whose
hardware encoder fails to start. If you install `gpu-screen-recorder`
yourself, NVIDIA systems record with it instead. Run `screen-record --encoder`
to see what the next recording will use. Recordings have no sound.

The text shortcut decodes a QR code or barcode first and copies its content;
the message says whether it was a link or Wi-Fi details. Links are never
opened. Without a code, the text in the region is recognised and copied, and
the message shows its first line.

The colour picker copies the colour's hex value, such as `#1E1E2E`, and shows
it in a notification. `Escape` cancels.

## Changes saved by Settings

The shortcut backend stores Settings changes in
`$XDG_CONFIG_HOME/cybexos/keybindings.json` (normally
`~/.config/cybexos/keybindings.json`). A missing file means vendor defaults.
The data is sparse: only changed actions and your custom shortcuts are saved.
Action IDs stay stable even if a label changes. For example:

```json
{
  "v": 1,
  "actions": {
    "apps.browser": { "keys": ["SUPER + ALT + B"] },
    "webapps.slack": { "keys": [] }
  },
  "custom": [
    { "id": "custom.notes", "group": "Apps", "label": "Notes",
      "keys": ["SUPER + ALT + N"],
      "run": { "type": "command", "command": "kitty -e nvim ~/notes.md" } }
  ]
}
```

Each entry has at most four keys. An empty list disables an action; lock,
exit, Settings and the shortcut sheet must keep a key. Hardware and mouse-drag
bindings cannot be edited. Workspace scroll actions can be remapped to keys. Custom IDs start with `custom.` followed by 1–40
lowercase letters, digits or hyphens. Group and label are at most 64
characters; the group has no colon. Neither accepts control characters.

Keys use `SUPER`, `CTRL`, `ALT`, `SHIFT` in that order, followed by an xkb
keysym such as `B`, `Return` or `comma`. `code:N` uses a layout-independent
xkb keycode. On Wayland the recorder's Qt scan code already has the same
value Hyprland expects: evdev + 8. Shifted digits and punctuation may be
recorded this way to avoid guessing the base symbol on international layouts.
Synthetic key events without a known keysym or scan code cannot be recorded.
AltGr is a layout selector outside the four supported modifiers and cannot be
recorded. The recorder keeps ordinary unmodified typing, VT recovery, secure attention,
SysRq and power/sleep keys reserved. It never records a lone modifier.

Custom launch types are `app` with `desktopId` (the same desktop-entry launch
as the Apps tab), `webapp` with `id` (`cybexos-webapp launch ID`), `url` with
an HTTP/HTTPS `url` (default browser), or `command` with a single-line
`command` of at most 512 UTF-8 bytes. App/web-app/URL arguments are quoted;
commands intentionally run as shell commands. App IDs are ASCII filenames
ending in `.desktop`, without paths; web-app IDs contain lowercase letters,
digits and hyphens. Website URLs are limited to 2048 bytes.

Applying a draft checks that the saved file has not changed elsewhere,
writes it atomically, reloads Hyprland and checks the contained loader error.
If reload or validation fails, the backend restores the exact previous bytes
(or removes the newly created file) and reloads again. Preferences must be a
regular file, not a symlink, with no duplicate JSON keys and at most 64 KiB.
An invalid file leaves the compositor on vendor defaults and publishes its
error; repair it before applying more changes.

Explicit overrides claim keys before custom entries, in catalog order; custom
entries follow file order. The first claim wins and displaces a default on
the same combination. Protected default combinations cannot be claimed by
another action, even when remapped. A protected action also keeps its
default combinations in addition to any remap, so a mistyped key name cannot
leave the lock screen, exit, Settings or the shortcut sheet unbound. Conflicts and displaced keys appear in
`$XDG_RUNTIME_DIR/cybexos/keybindings-state.json`, written atomically at every
configuration load before `user.lua`. The shell reads that result and compares
it with live Hyprland bindings to mark changes made in `user.lua`. Settings
never writes that Lua file: your personal layer below still loads last.

The recorder stores a Shift combination the way the vendor shortcuts are
written, with the key's unshifted name for your current layout (for example
`SUPER + SHIFT + 1` on a US keyboard and `SUPER + SHIFT + ampersand` on
AZERTY). If the layout cannot be read it stores the key's code instead and
warns that it may overlap other Shift shortcuts.

If `keybindings.json` cannot be loaded, the vendor shortcuts stay active. The
page and the welcome guide's Shortcuts step say so in a banner (the parser's
own message, such as the byte position, follows in smaller type) and
change nothing, and **Reset all** is the way out.
Applying it replaces the file only after copying the old bytes to
`keybindings.json.invalid-<timestamp>` in the same directory; that copy is
never deleted.

## Your own shortcuts

Add personal bindings to `~/.config/cybexos/hypr/user.lua`. Cybex OS loads it
after its own configuration and never changes it. Give each binding a
`description` so it appears in the sheet:

```lua
local function bind(keys, dispatcher, description)
  -- Unbinding first replaces a Cybex OS binding on the same keys and keeps
  -- configuration reloads from stacking duplicates.
  hl.unbind(keys)
  return hl.bind(keys, dispatcher, { description = description })
end

bind("SUPER + ALT + G", hl.dsp.exec_cmd("gimp"), "Apps: GIMP")
bind("SUPER + ALT + N", hl.dsp.exec_cmd("kitty -e nvim ~/notes.md"), "Notes: Open notes")
```

Hyprland reloads its configuration when it notices the change; run
`hyprctl reload` if it does not. The next time the sheet opens it includes the
new rows, without restarting the shell. A binding without a description still
works; it is just not listed. Check for mistakes with `hyprctl configerrors`.

## Windows, zoom, game mode and gestures

These are in the sheet too; this is what they do.

- **Moving the focus.** `Super+←`/`→`/`↑`/`↓` goes to the next window that
  way, and to the next display after the last one. When there is nothing
  further, the window nudges and keeps the focus.
- **To another workspace.** `Super+Shift+1` to `0` takes the active window to
  that workspace and you go along: the window stays in view and glides to its
  new place while the workspaces change behind it. `Super+Shift+Alt+1` to `0`
  sends it there and you stay where you are. A window in a group takes the
  whole group with it.
- **Swap tiles.** `Super+Shift+←`/`→`/`↑`/`↓` trades places with the tile on
  that side: the one you would reach with `Super` and the same arrow. A group
  moves as one tile. Floating windows stay where they are.
- **Scratchpad.** `Super+-` shows or hides the scratchpad, a special
  workspace that opens over the current one. `Super+Shift+-` moves the active
  window there without showing it. The workspace strip in the menubar never
  shows the scratchpad as a numbered workspace.
- **Window groups.** `Super+G` makes the active window a group, shown as tabs
  in one tile, or turns a group back into separate windows. A window opened
  while a group has focus joins it. `Super+Ctrl+G` moves the active window out
  of its group, and `Super+Alt+←`/`→` switch between the windows in a group.
- **Zoom.** `Super+Z` magnifies the screen around the pointer to 2×, and
  pressing it again returns to 1× from any zoom. `Super+Ctrl+=` and
  `Super+Ctrl+-` change the zoom in 0.5× steps between 1× and 4×. A
  configuration reload also returns to 1×.
- **Game mode.** `Super+Shift+G` turns off animations, blur, shadows, rounded
  corners and gaps, and keeps the screen from locking or the computer from
  suspending when idle. The menubar shows a gamepad while it is on; click it,
  or press the keys again, to turn it off and get everything back as it was.
  It ends with the session. From a terminal: `game-mode on`, `game-mode off`,
  `game-mode toggle` or `game-mode status --json`.
- **Touchpad gestures.** Swipe three fingers left or right to switch
  workspace, up to open the overview and down to close it. Both go along with
  your fingers. In the Scrolling layout, four fingers left or right pull the
  row of windows along; let go and it glides on until whole windows are in
  view. Turn the workspace swipe off in
  **Settings → Touchpad → Swipe between workspaces**. A gesture of your own in
  `user.lua` on the same fingers and direction replaces the Cybex OS one:

  ```lua
  hl.gesture({ fingers = 3, direction = "horizontal", action = "move" })
  ```
