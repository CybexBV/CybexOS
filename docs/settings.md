# Settings

Open **Cybex OS Settings** from the launcher or press **Super+,**.
The window brings together desktop preferences and system settings.
The pages live in `desktop/quickshell/Settings/` and the page list in
`Common/Settings.qml`.

## Layout

The sidebar starts with search and **Home**. Each page has a label and a
coloured icon, also used in search results. The three groups are

- **Personalize** — Appearance, Wallpaper, Bar & Control Center, Workspaces &
  dock, Notifications and Plugins.
- **Devices** — Displays, Sound, Network, Touchpad, Keyboard and Power.
- **System** — Security, Online accounts, Assistant, Applications, Region &
  language and Backup & storage.

The window follows the design of the Control Center's family (owner's design,
2026-12-28; [shell states](shell-states.md#popovers)): rows on tiles, each
with its explanation under its name, and flat buttons. The selected page is
the raised one in the sidebar. A separate
[focus ring](shell-states.md#settings) shows where the keyboard is. A dot
marks pages with changes waiting. The sidebar scrolls to keep the selection in
sight, including after a jump from search or Home.

The first line has the page's icon and name, and under it how things stand
("Headphones, 46"; `SettingsPage.summary`), or what the page is for while
there is nothing to say. It also shows **Undo**, save errors and **Retry**
when available. While changes wait for review, the **Changes** button replaces
the brief saving status. On Home, **To look at** lists those changes with
their own review actions.

Below 740 scaled pixels the search field moves to the top, with **All
settings** beside it for the full list of pages. The field shows the **/**
shortcut on first use. Four tabs keep **Style**, **Wallpaper**, **Menu bar**
and **Dock & workspaces** within reach while customising a small desktop.
They open the same pages as the sidebar. Use the arrow keys to move between
tabs.

One step deeper (an Appearance section, a widget's options) the first line
starts with **Back**. **Alt+Left** does the same, and then walks through
visited pages; in a narrow window, without the sidebar, **Back** does that
too. Closing Settings clears this history.

Tabs under the first line switch views within Keyboard, Assistant and Backup &
storage. They look like a choice in a row, such as **Mode**, but stand alone.

A changed setting has a small mark before its name. Pointing at the row shows
a button beside the name that takes the change back.

## Appearance

The preview shows your wallpaper, bar layout, local time, colours and a
small Control Center. It uses the current connection and volume, shows
brightness when available and draws the dock when enabled for the workspace.
It draws a miniature desktop without capturing open windows. In a narrow
window a smaller wallpaper and window sample sits next to **Mode**.

- Pick **Light**, **Dark** or **Auto**. Auto follows the system colour scheme
  reported by Qt and uses dark colours when there is no preference. The
  saved choice stays Auto. A theme saved from Auto records the light or
  dark colours currently on screen. Changing mode leaves the wallpaper alone.
- Pick an **Accent**, or choose the picture icon to **Match wallpaper**.
  To choose a custom hue, open **More colours** and select **Fixed**. The
  arrow keys move between swatches.
- Toggle **Glass** to change panel transparency. High contrast keeps panels
  solid.

These choices apply immediately. **Undo** in the header is available for
eight seconds. Picking a fixed accent while matching the wallpaper changes
the colour and its source together, so one Undo restores both.

Tiles open **Wallpaper**, **Text and size**, **Colour themes**, **Pointer**,
**More colours**, **Alpine desktop**, **Easier to see** (high contrast and
less movement) and **Motion & effects**, each with what it is set to. The last one
also contains panel borders, corners and plugin appearance. **Escape** or
**Back** returns to the overview. Search and Ask Cybex can open a control
inside a section directly. **Reset Appearance to defaults** is at the foot
of the overview when a value has changed.

See the [before and after screenshots](measurements/settings-2026-12-28/README.md).

## Sound

The volume and the microphone are the on-screen indicators' slider
(`Indicators/IndicatorFader`), with the device's name and the level in it. The
icon in it mutes. What is heard shows as a lighter part of the microphone's.
Under the volume stand the outputs to choose from, network ones folded; under
the microphone the inputs, when there is more than one. **Playing now** has a
line for each app that plays or records: its level, mute, and where it goes
when there is more than one place. **Balance, ports and profiles** folds open.

## Home

Its first line says whether everything works and how much there is to look at,
once the system check has run. It never says "works" while a problem is known.
From top to bottom Home shows:

1. Four tiles: storage, the battery (memory on a desktop), backups and the
   network. Storage and backups open Backup & storage, network opens Network
   and the battery opens Power. Memory has no page, so it is plain text, not a
   button. Storage is in decimal units ("412 GB free", "of 1 TB on this
   computer") and memory in whole GiB ("18 GiB in use").
2. **To look at**, when there is something:
   - unapplied changes;
   - a system change being prepared, ready to review, or waiting for a restart;
   - backups that are not set up;
   - the [system check](system-check.md)'s problems and suggestions.

   Each has a mark in the colour of how pressing it is (red for a problem,
   amber for something to do or a suggestion, blue for a next step) and one
   button.
3. **This computer**: the Cybex OS version with where updates stand, the
   hardware, the system check with **Check again**, shell health, the Welcome
   guide and the settings file. The version's **Software Update** button hides
   while something above already opens it.
4. **Changed lately**: the settings changed in this window, each with Show and
   Undo.
5. **Reset all**, on a tile of its own.

Actions follow the three tiers in [shell states](shell-states.md): primary,
secondary and tertiary. Every tier has at least a 32 px target. A disabled
action keeps its shape but not its call to action, and every tier's copy and
icon take `Theme.textDisabled`, dimmed but still about 3:1, rather than a fade.
Tiles stand two by two, and under each other in a very narrow window. The theme and pointer galleries mark the chosen tile with a 2 px
`textHi` frame and an accent check. Saving the current look as a theme is the
theme gallery's last tile, **Save current…**; the Theme row below holds no
second save button. In a narrow column the theme previews drop to 72 px, and
Appearance keeps its order.

Other choice tiles (the Control Center button's icon, the wallpaper grid) use
the shared selected tile: an accent tint where the tile has a surface, and a
2 px accent border. Keyboard focus is only the shared ring, drawn inside a
chosen tile's border with a concentric corner (`Theme.concentricRadius`). In
the wallpaper grid the border marks the picture being previewed and an accent
check the one in use; the preview's button then reads **In use** and rests.

A row's explanation is one plain sentence. A tool's own message (a failed
pointer download's Nix error, a keybindings parser error) waits behind a
**Details** disclosure under it, in the mono face.

The Bar page's **Hug** style joins the bar to the screen edge with two
inverted corners in the bar's colour. The two corners on the opposite edge
are rounded too, in black and at the same size (`Bar/ScreenCorners.qml`), so
the desktop reads as one rounded screen. They hide while the bar auto-hides,
and sit on the bar's layer, so a fullscreen window covers both.

The Bar page holds the built-in widgets. Model Usage, GitHub, T3 Code,
Hermes Agent, Fusebox and Remote Server left it on 2026-11-24: they are Cybex
OS plugins now, listed under **Plugins → Cybex OS plugins** with an Install
button each, which runs `cybex plugin add <url>` and `cybex plugin enable <id>`
([Omarchy plugins](omarchy-plugin-compatibility.md#cybex-os-plugins)), and
then `cybex plugin merge <id>` with the options the built-in widget had
saved, which `shell.json` keeps for that. The widget
presets are Focused and Everything.

A widget's options are a page of their own under the bar's picture, so every
change shows there. The window's head names the widget and leads back, as do
Escape and `Alt+Left`; the keyboard then returns to the widget it came from.
The option pages are embedded (`SettingsPage.embedded`), so they add no scroll,
clip or fade of their own. The line under **Show on bar** keeps only what the
switch does not already say ("Needs a location", not "On your bar"), and the
widget's description when there is nothing else to say.

**Changed lately** keeps at most eight entries in
`~/.local/state/cybexos/shell/settings-recent.json`. It records only settings
that the search index can name, and only while the window is open; Control
Center toggles are not recorded. Undo restores the value the entry started
from. An entry whose setting has moved on since then is not shown.

## Searching

Typing in the search field, "/", Ctrl+K or Ctrl+F searches. What is found takes
the page's place until something is chosen or Escape is pressed. It finds:

- pages;
- settings, each with its current value;
- actions, such as opening Software Update, running the system check, changing
  the password, adding a fingerprint or a shortcut, backing up now, or opening
  the settings file.

The index is `Common/SettingsSearchData.js`: `ROWS`, with hidden `terms` such as
"dnd" or "vrr", and `ACTIONS`. Enter goes to the row and highlights it.
Ctrl+Enter switches a setting on or off in place.

## Changes

Most settings apply as they change. These drafts wait for Apply instead:

- touchpad, keyboard layouts and shortcuts, which apply to the session;
- the system timezone and language, and recovery-point cleanup, which build a
  system change.

They are kept for the session in `InputDrafts`, `Keybindings`, `RegionDrafts`
and `RetentionDraft`, so leaving a page keeps them. The rail marks each page
that has a draft. The header's chip counts the drafts, and **Review changes**
lists every one with its old value. Nothing in the sheet has happened yet, so
it groups the drafts by what Apply will do: **Takes effect when you apply**
(session drafts) and **Takes effect after a restart** (a system change, with
the **Administrator** tag). It lies over the whole window, rail included,
and its foot holds the one Apply: a page's own Apply bar steps back while
the sheet is open (`SettingsChanges.reviewOpen`), and a keep-or-revert trial
keeps its countdown in view.

Apply settles each session draft one at a time. It then prepares at most one
system change, because the updater keeps one deployment at a time. A
timezone and a language chosen together are one request (`cybex config region`
with two triples), so one generation and one restart. Recovery-point cleanup is
a separate maintenance preview, prepared after the regional change is applied.

Settings that build a system change say so on their group heading with
**Administrator · restart**. Sudo and SSH Server say **Administrator**, because
they need authorization but no restart ([sudo](sudo.md), [SSH Server](ssh.md)).
Once a system change is prepared, the chip follows it through preparing,
review in Software Update, and restarting to finish.

Displays and Network edits stay on their own page and do not join Changes.
Applying either starts a keep-or-revert trial. Leaving the page reverts a
running trial and drops edits that were not applied.

## Alpine desktop

Open **Appearance → Alpine desktop** and choose **Lake · Light** or **Aurora · Dark**. **Full look**
pairs the picture with its colours, a full-width glass bar and system icons. It leaves your dock, widgets, custom shortcuts, fonts,
rotation schedule and accessibility preferences alone. High contrast keeps panels
solid. **Undo** restores the whole change for eight seconds.

Choose **Wallpaper only** first to keep the current layout and colours.
For the colours alone, choose **Alpine Lake** or **Alpine Aurora** under
**Colour themes**. Switching light or dark mode later leaves the picture alone.

## Control Center

The button at the end of the menubar opens it (Super+A). Open **Bar & Control Center** and
choose the **Control Center** widget for what is on it: which **Tiles**, which **Contents**
(the music, the sliders, notifications and so on), its width and whether pointing at a
menubar icon opens that icon's part. **Edit**, at the foot of the Control Center itself,
puts the tiles in order.

**Night light** can follow the sun: choose **Sunset to sunrise** behind the chevron on its
tile, or under **Displays → Night light** (`nightLightSchedule`). The times are worked out on
the computer from the weather's place, or from the city your time zone is named after
(`Common/SunHelpers.js`); nothing is asked of the network. It is **Always** until you choose.

## Optical effects

**Appearance → Motion & effects → Optical effects** (`opticalEffects`, on by default) adds optional GPU-accelerated glass rims, wallpaper transitions, moving weather skies, the moving light in the dictation and Ask Cybex orbs, biometric touch halos, overview depth and a gliding launcher lens (`desktop/quickshell/Shaders/`, baked with `scripts/build-shaders`). It turns off automatically under **Reduce motion**, **High contrast**, **Power saver**, an idle session or software rendering.

Switching between dark and light also belongs to it: the whole screen melts from one look to the other, apps included (`Common/ScreenCover.qml`). A still picture of the screen covers it while the shell, the windows' borders and the apps change behind it, for 0.8 seconds at most, and then fades in 0.3 seconds. When no picture comes in that time, the change simply happens. **Game mode** turns it off too.

It also has two short lights:

- **A new window.** A light runs once round its edge and a soft glow swells outside it, about a second in all. The titlebars plugin draws both in Hyprland and repaints only the window's edge while they play (`desktop/hypr/window_light.lua`). A window that asks for attention while you work in another breathes twice in amber on its edge, at most once every four seconds. **Game mode** turns both off too.
- **The charger.** One sweep of light crosses the battery chip when you plug it in.

Small movements that say something happened stay on without Optical effects and stop with **Reduce motion**: the dock icon of an app that is starting, the bell and its dot for a new notification, the frame in Alt+Tab, a nudge of the volume level at its limit, and:

- **Where a window went.** The number (or dot) of the workspace you send a window to pops once. A minimized window shrinks into its dock icon, which gives a little as it catches it, and grows out of it again. Without a dock it goes into the number of its workspace on the bar, which keeps a dot for it.
- **Where a window comes from.** A window you start from an icon in the dock or the launcher grows out of that icon.
- **A window in your hand.** A window you drag rises 3 pixels over a deeper shadow, and settles when you let go.
- **Icons.** Wi-Fi strength, the volume, the battery and the bell blend into their next form, and play and pause turn into each other.
- **Things that come and go.** The dock makes room for a new app's icon and closes up when an app leaves. A dismissed notification in Control Center slides off before the others close up, and **Clear all** sends them off one after another.
- **Trays.** What a row of the Control Center opens grows out from under it while the rest moves down.
- **Pages.** A calendar month and a Settings page slide in a few pixels from the side you are heading for. Settings prepares a page while your pointer rests on its name, so it is there when you click.
- **Numbers.** In the clock, the volume, the battery and the temperature only the digits that change roll over.
- **Notifications.** One whose time is up shrinks into the bell, where you find it later. One you dismiss slides aside.

The Tiled and Scrolling layouts have some of their own, drawn in Hyprland by the titlebars plugin (`desktop/hypr/tile_marks.lua` and `tile_moves.lua`):

- **The focus.** With `Super` and an arrow a frame in the accent colour runs to the next tile and fades within a second. At the last tile that way it nudges and stays, instead of jumping to one somewhere else.
- **A tile in your hand.** An outline shows where it will land when you let go. Over a window group it surrounds the group: the window becomes a tab in it.
- **Tiles that push.** A new tile comes in from the side and pushes its neighbour along; a tile that closes is pushed out the same way.
- **Trading places.** Two tiles you swap pass each other, yours on top.
- **Along to another workspace.** A window you take along stays in view while the workspaces slide by behind it.
- **The gap.** Point at the gap between two tiles and a small handle appears. Drag it, and one tile grows as the other shrinks.
- **Groups.** The mark in the tabs of a window group glides to the next one, and its window slides in over the old one.
- **Four fingers.** In the Scrolling layout they pull the row of windows along. Let go and it glides on at their speed until whole windows are in view; past its ends it gives way softly and comes back.

**Reduce motion**, Power saver and Game mode leave the movement out; the keys, the handle and the four fingers work the same.

None of them repeats once it has said so, and none runs at rest.

Windows and workspaces move on springs (`desktop/hypr/looknfeel.lua`). Press again while one still moves and it goes on from where it is, at the pace it has, also when you turn back halfway. Everything else in Hyprland takes one of the six lengths the shell uses: 90, 140, 210, 320, 480 or 720 milliseconds.

Two more cover the whole screen for a moment. Log out, restart and shut down fade to black before the apps close; Reduce motion, Power saver and Game mode leave that out. And the screen dims over the last ten seconds before it locks by itself ([power.md](power.md#the-screen-dims-before-it-locks)).

## Pointer

**Appearance → Pointer** chooses the pointer's style, size and hand, and when
Hyprland hides it. Like the rest of Appearance, a change applies at once,
without Apply, and the next login starts with it.

- **The gallery.** It shows each theme's arrow, link hand, text beam and busy
  pointer from the theme's own files. Hovering a tile plays its busy animation.
  The gallery has two parts:
  - **On this computer:**
    - the twelve Bibata variants and Adwaita, which every installation has;
    - downloads;
    - any other XCursor theme on `XCURSOR_PATH`. One under the home folder is
      marked **Yours**.
  - **Download:** the rest of `desktop/quickshell/assets/pointers/catalogue.json`.
- **Downloads.** The machine records each downloadable package's exact store
  path at its own Nixpkgs in `/etc/cybexos/pointers.json`, without making it
  part of the system. Choosing such a theme substitutes that path from the
  configured binary cache:
  - The command is `nix-store --realise PATH --add-root ~/.local/state/cybexos/pointer/roots/PACKAGE`.
  - Nix checks the signature, and nothing is compiled.
  - The theme is then linked into `~/.local/share/icons`. A name already taken
    there is the person's own and is left alone.
  - Hovering a downloaded theme that is not in use offers **Remove download**,
    which drops the links and the root. Nix frees the space at its next
    collection.
  - `scripts/check-prebuilt` fails a release whose recorded paths
    cache.nixos.org does not hold.
  - A download that cannot reach the cache says "Couldn't download *name*.
    Check your connection and try again." under Pointer style, and leaves
    the pointer as it was. Nix's own message is under **Details**.
  - The previews ship with the shell. `scripts/render-pointer-previews` redraws
    them from the catalogue's packages after a catalogue or Nixpkgs change.
- **Applying.** `Common/Pointer.qml` resolves the choice:
  - A picked theme that is no longer installed falls back to the
    installation's own, from `XCURSOR_THEME`.
  - **Left-handed** uses a theme's mirrored variant (Bibata `-Right`, Phinger
    `-left`). It is unavailable for a theme without one.
  - **Size** is 24, 32, 48 or 64 px before each display's scale.

  `scripts/pointer.py apply` then runs `hyprctl setcursor`, sets Hyprland's
  own `XCURSOR_THEME` and `XCURSOR_SIZE` (`hl.env`, for what key bindings
  start), sets GTK's `cursor-theme` and `cursor-size` keys and updates the
  systemd/D-Bus activation environment. A choice that differs from the
  installation's own is recorded in `~/.local/state/cybexos/pointer/session.env`.
  `cybexos-session` exports it before Hyprland starts, so the next login draws
  it from the first frame.
- **X11 applications.** Under XWayland an application draws its own pointer.
  Chromium-based ones such as Spotify take the theme from GTK, which on X11
  reads XSETTINGS, never `XCURSOR_THEME`. `cybexos-xsettings.service`
  (xsettingsd, through `cybexos-runtime exec xsettings`) serves the pointer
  from `~/.local/state/cybexos/pointer/xsettings.conf`. `apply` rewrites that
  file and reloads the service. It also merges `Xcursor.theme` and
  `Xcursor.size` into the X resources, which plain Xlib applications read and
  whose change makes Chromium reload its pointers, and gives the X root window
  the new arrow (`xsetroot`).
- **Wayland first.** Spotify, 1Password, ChatGPT and T3 Code, and Brave Origin
  when you install it from Software, explicitly select `--ozone-platform=wayland`
  in their executable launchers, so desktop entries, shortcuts, URL handlers and
  terminal launches use the same backend. Software uses the same Spotify,
  1Password and ChatGPT wrappers. The machine's original packages remain intact.
  `NIXOS_OZONE_WL=1` also asks Nixpkgs wrappers for other Chromium/Electron apps
  (Google Chrome, the default browser, VS Code, Discord, Obsidian) to prefer
  Wayland; it is not a guarantee for every downloaded or third-party app.
  Firefox and Qt use the session's native Wayland settings; GTK apps select
  Wayland in the Wayland session. XWayland remains available for X11-only
  applications, including Steam and games that require it. Hyprland then draws
  their pointer (cursor-shape-v1), and they render at each display's scale
  instead of being drawn at 1× and doubled.
- **Launching.** The launcher, the dock, Software and the assistant start
  applications with `Pointer.launch()`: the desktop entry's command, as
  `DesktopEntry.execute()` runs it, with the pointer last applied. The shell's
  own environment is still the one from login.
- **Hiding.** Hide while typing and Hide when idle (3, 10 or 20 seconds;
  Hyprland's limit is 20) are Hyprland's `cursor:hide_on_key_press` and
  `cursor:inactive_timeout`. `looknfeel.lua` reads them from `shell.json` as the
  compositor starts. Settings applies a change through `hyprctl eval`.
- **Shake to find the pointer** (`pointerShake`, on by default). Shake the
  mouse sideways, up and down or diagonally, and the pointer grows to 3.6 times
  its size, then shrinks back. The titlebars plugin watches for it
  (`cybexosShake.cpp` in `desktop/hypr/titlebars-native-057.patch`); at rest it
  runs no timer and draws nothing. `desktop/hypr/pointer_shake.lua` holds the
  numbers: what counts as a shake, the size and the times. It keeps still while
  a button is held, for touch and pens, while an app holds or hides the pointer,
  on the lock screen, and with Reduce motion, Power saver or Game mode on. The
  large pointer is the theme's largest picture (96 pixels for most), so on a
  display at 200% it is a little softer. An app that draws a pointer of its own
  gets the theme's arrow while it is large.
- **Limits.**
  - Applications that let Hyprland draw their pointer change at once. One
    exception: Hyprland keeps the image already on screen until a surface sets
    the pointer again (`setcursor` only reloads the theme), so the new style
    shows as soon as the pointer moves onto something else.
  - Some applications draw their own pointer and read the theme when they
    start, among them Xlib and Java ones under XWayland. They change when
    reopened.
  - A terminal, or another application, already open passes the pointer from
    when it started to what it starts, until the next login.
  - The login screen keeps Adwaita.
- **Scripting.** `cybexos-runtime ipc pointer` provides:
  - `status`;
  - `use THEME`, which downloads the theme first when it is not on this
    computer;
  - `remove THEME`;
  - `refresh`.

## Online accounts

GNOME Online Accounts (GOA) keeps the accounts and signs them in; Settings is
the place you see and choose them (2026-11, after a council review):

- **Add account** opens a sheet in Settings (`AccountPicker.qml`) listing the
  account kinds this computer's GOA offers. Google, Microsoft 365 and Nextcloud
  lead; Email (IMAP and SMTP), Calendar and contacts (WebDAV), Microsoft
  Exchange and Enterprise login (Kerberos) follow under Other accounts. Apart
  from those kinds' own names, the wording promises calendars only: nothing
  else in Cybex OS reads mail, contacts or files from these accounts yet.
- **Signing in** stays GOA's own code. Choosing a kind, or Reconnect on an
  account that needs attention, runs `cybexos-goa-account`
  (`desktop/goa-account`, packaged by `nix/packages/goa-account.nix`). It
  opens GOA's dialog for that one provider or account, without GNOME's account
  list, so the browser handoff, Copy Link, Nextcloud's login flow, certificate
  questions and the keyring write are exactly GNOME's. It prints one JSON
  result line; no credentials pass through it to Settings.
- **Settings steps aside** while that dialog is open: it floats above tiled
  windows and would hide the browser page the sign-in opens. GOA's dialog
  floats in the top-right corner (`desktop/hypr/looknfeel.lua`), clear of the
  sign-in page. Settings comes back with the result: added, connected again,
  cancelled, or the reason it failed; reopened meanwhile, it offers Cancel.
  An added or reconnected account counts once goa-daemon can hand out its
  credentials; otherwise Settings says so. GOA's own error text never
  reaches Settings, since it can quote the browser's answer: the helper
  names the kind of failure (refused, certificate, network, an unusable
  browser answer, …) and Settings words it. The notice stays while the page
  is open.
- **Cancel** closes GOA's dialog window rather than cancelling GOA's task:
  with no parent window, GOA 3.58 deadlocks when its task is cancelled. A
  helper still running 10 seconds after Cancel is killed, and Settings reports
  the sign-in as cancelled; a provider list that takes over 15 seconds is
  killed too.
- **Calendars** of Google, Microsoft 365, Nextcloud, Exchange and WebDAV
  accounts reach the calendar popup through Evolution Data Server. Microsoft
  365 and Exchange need evolution-ews's backends, which Cybex OS adds to the
  calendar service (`nix/modules/applications.nix`). With no such account,
  the popup's Add account opens this picker.
- **Logos** are the marks GOA installs in the icon theme (`AccountLogo.qml`,
  see `desktop/quickshell/assets/README.md`); generic kinds get a glyph.
- GOA's per-account switches for mail, contacts and files are not offered:
  GNOME's accounts window, which had them, is no longer installed. Each
  account keeps its **Use calendars** switch.

## Page ids

IPC (`cybexos-runtime ipc settings open ID`), the launcher and other views open
pages by id. Ids from before the redesign still work:

- `about` opens `home`;
- `shortcuts` opens `keyboard` on Shortcuts;
- `storage` opens `backup` on Disk space;
- `modules`, `widgets` and `drawer` open `bar`;
- `system` opens `power`.

`Settings.showPanel(page, screen, key)` chooses the tab a legacy id or a moved
row names (`legacyTabs`, `keyTabs`). Otherwise it opens a tabbed page on its
first view.

## Tests

- `tests/settings-pages.py` runs the real shell under a private headless Sway.
  It opens every page and tab and follows the legacy ids. It also drives Back,
  compact navigation, Appearance details, the live preview, Auto mode,
  accent and glass changes with Undo, the search tip and searching (Enter and
  Ctrl+Enter), Recently changed with Undo, and two
  drafts reviewed and applied from the Changes sheet. A recording `cybex`
  checks that the sheet sends one combined `cybex config region` call. Its
  Pointer section lists stand-in themes and one of the person's own. It
  applies a size and hand through recording fakes and shows a download that
  cannot reach the cache. Run it through `nix develop` with grim and wtype.
- `checks.x86_64-linux.pointer` (`nix/tests/pointer.nix`) is the end-to-end
  check, in a real Hyprland session. It runs these steps:
  1. Download Hackneyed through the shell from a local binary cache holding its
     real NAR.
  2. Check the root and the link.
  3. Check what Hyprland draws, in a screen copy.
  4. Check GTK, the activation environment, XSETTINGS and the X resources,
     and the pointer of an application the launcher or Hyprland starts.
  5. Apply edited settings when the shell starts.
  6. Sign out and in again, and check that Hyprland starts with the pointer.
  7. Remove the download, after which Nix may collect it.
- `checks.x86_64-linux.wayland-scale` (`nix/tests/wayland-scale.nix`) runs
  Spotify on a 2× display, through XWayland and natively. It measures how
  sharp each draws in a screen copy and checks that both show the chosen
  pointer over Spotify's window.
- `tests/nixos/test_pointer.py` covers the XCursor reader, `scripts/pointer.py`
  and `cybexos-session`'s record. `tests/quickshell/pointer.test.cjs` covers the
  resolution, the schema, the catalogue and its previews, and `looknfeel.lua`.
- `tests/quickshell/settings-*.test.cjs` hold the page model, search, palette,
  Changes and Recently changed contracts. `settings-states.test.cjs` covers the
  state system, the action tiers and Home's narrow-column reflow.
- `tests/settings-runtime.py` is the installed-VM audit of every page and tab;
  see [the settings audit](measurements/settings-audit-2026-10-27.md).
  `checks.x86_64-linux.settings-audit` runs its preferences suite, and
  `tests/omarchy-runtime.py` after it, in a disposable desktop VM on every full
  check; the extended cases (network, VPN, hotspot and display trials, backups)
  stay manual.
