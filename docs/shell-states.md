# Shell states, actions and formats

The 2026-11 UI review (a two-round design council over real-engine
screenshots) settled one vocabulary for how the shell shows where you are,
where the keyboard is, what is on, and what to do next. Every native surface
— the menubar, the Control Center, notifications, Settings, Software,
Software Update and the welcome guide — uses it. Plugins keep their own API
(`Ui/`, `Style`) unchanged.

## Selected, hovered and focused

| State | Treatment | Token |
| --- | --- | --- |
| Hover | Neutral chip fill | `Theme.chip` / `chipHover` |
| Selected (rail, list) | The raised tile, no accent; in a list to choose from, a tick and a mark in the page's colour; a 2 px line in high contrast | `controlTileHover`, `chosenEdge` |
| Selected (tile) | The raised tile + 2 px accent border | `controlTileHover`, `selectedMark`, `selectedBorderWidth` |
| On (quick toggle) | Solid accent fill, glyph and label in `accentFg`, as an on switch's track | `accent`, `accentFg` |
| Selected (theme or pointer card) | 2 px accent border, a line of the surface inside it + accent check badge | `selectedMark`, `accent` |
| Selected (segmented control) | The neutral raised segment, no accent | `segmentSelected` |
| Keyboard focus | 2 px ring, never a fill | `focusRing`, `Theme.focusWidth(activeFocus)` |

Hover and selection used to share `chip`, which is why a hovered or focused
row could look selected. `selectedFill` is an accent tint instead.

`selectedMark` and `focusRing` are the accent lifted to 3:1 over
`copyReferenceBg`, the least favourable backdrop copy sits on
(`SettingsHelpers.stateTokens`). `tests/quickshell/state-tokens.test.cjs`
checks them in the default palette in both modes and in every bundled theme
pack.

### Focus rings and keyboard modality

A focus ring promises where the next key will act, so it shows only while the
person drives the shell from the keyboard. `Common/FocusModality` holds that
state. Each window ends with a `FocusModalityObserver`:

- It sees every pointer press and declines it, so the press still reaches the
  control underneath, and it hides rings.
- Focus that moves without a press just before it reveals rings.
- A window that opens or regains activation starts without a ring, so the
  first Tab always shows where focus went.

Rings are `Rectangle` borders, which Qt Quick paints inside the item. A
clipping parent therefore cannot cut them off, and they land on whole pixels
at fractional scales. Write `border.width: Theme.focusWidth(activeFocus)` with
`border.color: Theme.focusRing`. Text fields keep showing focus after a click,
because the caret is not enough on its own. `StateLayer` raises its focus
layer only for keyboard modality.

### Switches and disabled controls

- An off switch has a quiet track (`switchOffTrack`), and a border and knob in
  `textMid`, which carry the 3:1 boundary. An on switch has an accent track
  and a white knob, or one in the accent's own ink where the accent is too
  pale for white (`switchOnKnob`).
- Every switch track is at least 24 px tall at about 1.7:1 proportions
  (`Theme.switchPopover`, `switchRow`, `switchCompact`; plugins'
  `Ui/ToggleSwitch`), and its pointer target reaches at least 32 px both ways
  (`Theme.switchHitMin`), invisibly where the row is shorter.
- Disabled content uses one token, `Theme.textDisabled` (`barTextDisabled` on
  the menubar): dimmed, but about 3:1 over `copyReferenceBg`, so it reads as
  unavailable without becoming illegible. A disabled switch draws its track,
  border and knob in it instead of fading. The reason a control is disabled
  stays at full contrast and any recovery action stays enabled.

## Copy contrast and light-mode edges

- Every step of the copy ladder below `textHi` (`textMid`, `textLow`,
  `textDim`, `textFaint`, `icon`) clears 4.5:1 on every window and card
  surface, in the default palette in both modes and in every theme pack. In
  dark mode the reference (`copyReferenceBg`) is a resting card
  (`Theme.tile`, `darkCardAlpha`) on the raised panel surface, the lightest
  thing copy sits on; in light mode it is a hovered chip on the base.
  `tests/quickshell/state-tokens.test.cjs` and `typography.test.cjs` check it.
- Light mode gives every floating surface (popovers, the drawer, the
  launcher, toasts, bar tooltips) a 1 px ink edge (`Theme.surfaceEdge`, drawn
  through `surfaceBorderWidth`/`surfaceBorderColor`) while no border is
  chosen. Cards inside a window take `Theme.cardEdgeWidth` and
  `Theme.cardEdge`. Dark mode draws neither, and the menubar slab stays
  borderless.

## Action tiers

- **Primary:** accent fill. At most one per group: the next step.
- **Secondary:** chip fill and hairline.
- **Tertiary:** text with an icon, still with a 32 px hit box.

A status pill (dot and label) sits beside its action.

## Popovers

The Control Center, Today, Notes and Music are one family (owner's design,
2026-12-28), described one by one below; Music has a page of its own
([media-player.md](media-player.md)). What they share:

- **Tiles on one surface:** the panel takes `Theme.controlPanelRadius`, every
  tile `controlTileRadius` and `controlTile`, and what is cut into the panel
  (a field, a tray, the empty part of a fader) `controlWell`. The gap between
  them is `controlGap`.
- **The first line** says something, not only a name ("Free until 11:30",
  "4 kept on this computer"), with the panel's own buttons at its end
  (`Drawer/HeadButton`).
- **Nothing is a page away:** detail opens in place, in a tray under its row
  (`Drawer/ControlTray`). Escape takes back the last step, then closes the
  panel.
- **Two widths:** the Control Center's (`Theme.drawerWidth`), and
  `Theme.todayWidth` for Today's two columns. A panel keeps its width whatever
  is open in it.
- **Three small buttons** (`PanelButton`): the accent for the one thing to do,
  red text for one that takes something away, and a tile for the rest.
- **Typing** happens in a `WellField`, which wears the accent's edge while it
  has the keyboard.
- **Chosen is not pressable:** one option among several is a raised segment
  (`SegmentedChoice`), never an accent fill. An on switch, today in the month
  and what a typed line becomes keep theirs: they are states.
- **Errors:** plain words first; a technical reason follows, quieter.

**What opens over the desktop** is the same family (owner's design,
2026-12-28): Capture, Dictations and the dictation offer, a Wi-Fi's code, the
speed test, Tailscale, the shortcuts, changing the password and "More
widgets". Each is one glass card whose first line is a `PanelHead` (a mark in
the subject's colour, its name, a line that says something, closing it last).
The desktop behind it is not dimmed. Escape takes back a step first, such as a
search, then closes it. A key is a `KeyCap`, progress a `ProgressLine`.
Messages, Alt+Tab, the overview and the dock with its menu are drawn from the
same tiles and tokens; a message's corner is `Theme.controlCardRadius`.

**Settings, Software, Software Update and the launcher** are the same family
too (owner's design, 2026-12-28). The three windows are the panels' glass,
nearly solid (`Theme.appSurface`), and as round as a panel
(`Theme.appWindowRadius`, which `desktop/hypr/looknfeel.lua` repeats). Their
pieces are in `Panes/`: rows on a tile (`PaneGroup`, `PaneRow`), a quiet name
over them (`PaneCaption`, never in capitals), a tile for one fact or one page
further in (`PaneTile`), and the window's own answer (`PaneButton`). Software
Update is only as large as what it says ([updates.md](updates.md#software-update)).
Buttons
and switches are flat: no glow around them and no sheen over them. A level is
the on-screen indicators' fader (`Indicators/IndicatorFader`), or a thin one
with its number in it (`Common/HSlider`).

What lies on a tile in Settings has one type each, in `Settings/`:

- **A choice among a few pictures or words** (`SettingsCard`): cut into the
  tile, and raised with a ring in the accent once it is chosen. A picture
  (a theme, a pointer, a wallpaper, a display) wears the same ring. In a list
  the chosen row is only the raised tile, without a ring or a tint.
- **A sheet over the window** (`SettingsSheet`): one card with the panels'
  corner, a `PanelHead`, what scrolls, and its answers under that, always in
  sight. The window behind it is dimmed.
- **A menu** (`SettingsMenu`, `SettingsMenuItem`): the list of a dropdown. What
  takes something away stands last, in red. Lists, menus and tips inside a
  window are opaque (`Theme.menuBg`): nothing blurs the page under them.
- **A key** is a `KeyCap`; one that always stays is cut in, with a lock.

A page says how things stand on the window's first line
(`SettingsPage.summary`): one short true line, and nothing while it is not
known.

Text on the accent is the theme's own background where that reads at 4.5:1
(`Theme.accentFg`): the Prompt theme's charcoal on its pale grey.

## Formats

- **Storage:** decimal units everywhere: `SysInfoHelpers.formatStorageBytes`
  ("412 GB free of 1 TB").
- **Memory:** binary units, labelled as such: `SysInfoHelpers.formatIecBytes`
  ("31 GiB").
- **Percentages and times:** follow the locale and the clock's 12/24-hour
  setting.

## Menubar

- **Pointer targets:** every bar target takes the bar's full height and at
  least 32 px of width (`Bar/BarIcon.qml`, `Bar/BarChip.qml`). The hover fill
  keeps its inset; the target reaches half the gap towards each neighbour, so
  a narrow icon is laid out a little wider rather than overlapping the one
  beside it, and hover lights wherever a click would land (`PointerCheck`'s
  `region`). Workspace cells meet side by side, each 32 px wide
  (`WorkspaceMotion.CELL_WIDTH`), and the layout button beside them is one
  cell. Every icon-only target names itself in a tooltip.
- **Running out of room:** the right cluster outranks the clock, the clock
  the workspaces, and the workspaces the media chip. The name of the app in
  use goes first (`BarGeometry.fitWithLabel`). Then the media title
  shortens so the chip ends 12 px short of the centre group, then goes, then
  the chip moves to **More** before the clock or the right cluster lose
  anything (`BarGeometry.fitMenubar` over `LayoutHelpers.fitBar`). Bar height,
  the Control Center icon and the media module's maximum width and title
  format stay the user's.
- **Workspaces:** every place is an 8 px pip. An occupied place is a filled
  dot (`barWsOccupied`), an empty one a dimmer 1.5 px ring (`barWsEmpty`), so
  the two differ in shape as well as tone. In the dots style the current
  workspace is a 20 × 8 px accent pill (`barWsCurrent`); the numbers style
  keeps its accent chip around the number and shows empty places as rings.
- **The Control Center button:** a chip (the status group's `barChip` fill)
  so the mark at the far right reads as a button that opens something, not a
  close button; while the drawer is open it lights (`barChipHover`) with a
  1 px `barAccent` edge. Its tooltip is "Control Center". The icon stays the
  owner's choice (`controlIcon`). The Cybex X is also two-tone at rest (the
  short stroke at 55 % of `barIcon`) and turns brand red on hover or while
  Control Center is open; every other bar mark keeps the shared ink.
- **Unavailable marks:** an offline network or an unconnected Bluetooth mark
  is drawn in `barTextDisabled` (about 3:1), not faded.
- **Something happened:** a mark may move once to say so, then rests. The bell
  swings and its dot pops for a new notification that isn't silenced
  (`BarIcon.swing`), a workspace's pip breathes twice when a window there
  needs you, and one sweep of light crosses the battery chip when the charger
  goes in (`BarChip.sweep`, part of Optical effects). The mark of a workspace
  a window was sent to pops once, unless it is the one on screen. Nothing
  repeats after that, and Reduce motion shows only the result.
- **A changed state blends:** a mark that shows a level or a state sets
  `Sym.blend`, so it fades into its next form instead of jumping.
  Two levels of one meter (Wi-Fi, volume, battery) keep their shared lines
  still. It is off by default: a list that reuses its rows gives them new
  names all the time.

## Movement

- **One rhythm:** every movement lasts one of six lengths in `Theme.qml`:
  `quick` 90, `brief` 140, `steady` 210, `calm` 320, `slow` 480 and `grand`
  720 ms, each half as long again as the one before. Most take a name that
  says what they do (`pressDuration`, `pageEnterDuration`). A spinner or a
  breath takes a `turn`, a bar with no known end a `sweep`, and a slow drift
  says its `seconds()`. `motion-lengths.test.cjs` refuses a number typed by
  hand. Hyprland's own fades and layers keep to the same six
  (`desktop/hypr/looknfeel.lua`).
- **Springs:** a mark that can be sent on before it has arrived is on a
  `Spring`: the workspace mark, a panel moving along the bar, the drawer's
  tabs, Alt+Tab's frame, the launcher's lens, the webcam bubble. It keeps its
  speed when its place changes, so going on quickly or turning back never
  jolts. Windows and workspaces hang on one in Hyprland. Don't use Qt's
  `SpringAnimation`: it moves at most 62 times a second.
- **On the render thread:** a surface comes in and goes away with
  `SurfaceMotion`, and a page with `PageEnter` and `PageLeave`. They stay
  smooth while the content is still being put together. What they move holds
  its new value only once the movement has ended, so bind nothing to it.
- **Nothing waits:** Settings puts a page together out of sight while the
  pointer rests on its name (`SettingsView.prepare`), and keeps the page on
  show until the next one is ready.
- **Numbers roll:** a reading that changes now and then is a `RollingText`:
  only the digits that change move, the last one first. Not for one that
  changes every second or follows a held key.
- **Where it went:** a toast whose time is up flies into the bell, whose dot
  answers, because that is where it stays. A dismissed one goes aside, the
  way it was pushed. A window grows out of the icon it was started from and
  is minimized into its icon in the dock, or into the number of its workspace
  on the bar where there is no dock (`WindowFlights`): whatever starts an app
  from an icon hands `Pointer.launch()` that icon.
- **Between tiles:** what one tile does shows in the next. They push, trade
  places and share a gap, on one spring, so what lies between them stays as
  wide as it is all the way. A mark (the frame of the focus, the spot under a
  carried tile, the handle in a gap) comes with a key or the pointer and goes
  by itself.

## The password box

`PolkitPrompt.qml` in `PolkitWindow.qml`, whenever something needs an
administrator (before and after:
[before](measurements/password-box-before-2026-12-27.png),
[after](measurements/password-box-after-2026-12-27.png)).

- **The title says what happens and the button does it:** "Install the
  update", **Install**. The words come from polkit's name for the request
  (`Common/PolkitHelpers.js`), never from what the asking program says.
  `cybexos-request` has one polkit action per job
  (`nix/modules/request-jobs.nix`, `nix/modules/lifecycle.nix`); a new job
  needs an entry in both, which `tests/quickshell/polkit.test.cjs` checks.
- **A program nobody described** (pkexec's own action) is named by its file,
  in amber, with "Only continue if you just opened it yourself." Any other
  request we have no words for is "An app needs your permission" with the
  app's own sentence under it.
- **Details** holds that sentence, polkit's name for the request and the
  account. Nothing technical stands outside it.
- **One field:** no name while there is one administrator to answer. With
  more, **Approve as** chooses; someone else's password is named. A question
  from PAM that is not the password (a code) keeps its own words above it.
- **Touch first:** a fingerprint reader or security key takes the field's
  place until it hands over to the password.
- **What went wrong** is said under the field: a wrong password (the box also
  shakes, not under Reduce motion), or Caps Lock, read from the letters typed.
- It has the panels' corners (`controlPanelRadius`), a mark in the colour of
  what is asked (`PolkitHelpers.TINTS`, amber for a program nobody described)
  and a field cut into the card, white in daylight. Its buttons are `flat`.

## Changing your password

`Dialogs/PasswordPage.qml` in `PasswordWindow.qml`, from **Settings →
Security** or `cybexos-password` in a terminal. It asks for the password you
have now and the new one, which has to be 8 characters or more, and changes the
one you sign in with and the one that opens the disk together.

- **The work is a worker's:** `cybexos-password-worker` (`lifecycle/cybexos/password.py`),
  started through pkexec, so polkit asks for permission first. Both passwords go
  to its stdin as one JSON object, once, and the lines are emptied as they are
  sent. They are never in an argument, the environment, a log or a file, and
  the shell's IPC can only open the dialog.
- **It keeps the keyboard** and stays when something else is clicked, and it can't be
  closed while the worker is busy. It makes way for the password box and comes
  back after it.
- **Every answer has plain words** (`Common/PasswordHelpers.js`). A new message
  in the worker needs an entry there; `password-change.test.cjs` compares the
  two.

## Control Center

The owner's design of 2026-12-28 ([before and after](measurements/control-center-2026-12-28/README.md)):
one surface with everything on it, `Popovers/Drawer/DrawerPopover.qml`.
`tests/control-center.py` drives it with real clicks and keys.

- **No pages:** the detail of a row opens in a tray right under it
  (`ControlTray`), one at a time, and the rest moves down. A tray is cut into
  the panel (`Theme.controlWell`), where tiles lie on it. A menubar glyph
  opens the Control Center with its own tray out. Escape closes the tray
  first, then the Control Center.
- **One shape:** every tile takes `Theme.controlTileRadius`, the panel
  `controlPanelRadius`, both rounder than the other popovers'. Tiles are the
  chip in the dark and white cards in daylight (`Theme.controlTile`). The row
  in use inside a tray rests on the tile fill with a tick, without the accent
  edge other lists have.
- **Order:** how the computer is doing, with Lock, Settings and the session
  beside it; the one thing that needs you, if anything does; what plays,
  brightness and volume; Wi-Fi and Bluetooth; the switches; notifications;
  the computer's readings and **Edit**. The first and last rows stay put, and
  what is between them scrolls when the screen is too short.
- **The first line** is how long the battery lasts, amber or red when it is
  low. Without a battery it is "Everything is fine", or the one thing that
  needs doing (a full disk, full memory, heat).
- **Faders:** brightness and volume are upright and are their whole tile
  (`ControlFader`): press or drag anywhere, or use the wheel or the arrow keys
  in steps of 5%. The volume takes its colour from the cover beside it
  (`CoverColour`) and its lighter band is the sound being played. Brightness
  turns warm with Night light. A muted volume keeps its level without colour.
- **Colour means on.** Each switch has its own (`Common/ControlTiles.js`), in
  the family of the Settings sidebar's marks, and its tile says its state in
  words too. Wi-Fi's and Bluetooth's mark is their switch; the rest of the tile
  opens its tray. A chevron on a switch opens its choices: how long Focus or
  Stay awake lasts, when Night light is on and how warm.
- **What is in effect:** a switch shows what is so, not what was asked for:
  Night light and Stay awake are on only while their process runs (or, for
  Night light, while it waits for sunset). While a change runs the mark is the
  spinner, still under Reduce motion. A change that fails says "Failed" for
  four seconds, then the actual state; pressing it again retries.
- **Edit** puts the switches in order (drag, or the arrow keys), takes them
  off (−, or Delete) and offers the ones that are not on it.
- **Ending the session:** Sleep acts at once. Log out, Restart and Shut down
  are held for 0.9 seconds while they fill; letting go early changes nothing.
  A screen reader's press has no length, so it asks, with Cancel focused.
- **The one thing that needs you** (`ControlNotice`): a low battery that Saver
  is not helping yet, else an update by the updater's own rule. A failed check
  appears only once it is real: the updater has answered this session, a check
  ran and failed, and none is running.
- **Segmented choices** (`Popovers/SegmentedChoice.qml`) are radio groups. Tab
  reaches the chosen one, the arrows, Home and End move and choose, and Enter
  or Space chooses, as `Settings/PillRow`.
- **Lists:** every row takes Tab, Enter or Space, and Up and Down. A network
  being joined shows the spinner and "Connecting…"; one that needs a password
  its lock, not its security type.
- **Processes:** three rows, named as people know them (".firefox-wrapped"
  reads "firefox"). The end button appears on hover or keyboard focus and asks
  first (name and PID, then Force quit if ignored).
- **Nothing there:** Sound, Network, Bluetooth and Power share one empty state
  (`DrawerEmptyState`): a quiet glyph, the cause in one plain line, a
  sentence on what it means, and at most one action. Missing hardware ("No
  Bluetooth adapter found"), something turned off ("Wi-Fi is off", with
  **Turn on**) and a service that is not running ("Sound service isn't
  running") read differently. Features that are not installed (Tailscale) stay
  out of sight.

## Today

The owner's design of 2026-12-28 ([before and after](measurements/menubar-panels-2026-12-28/README.md)):
the calendar, the weather and the reminders are all about the day, so they are
one panel, `Popovers/Today/TodayPopover.qml`, in the Control Center's shapes.
`tests/today-panel.py` drives it with real clicks and keys.

- **Three names, one panel:** the clock opens it on the day, the weather
  widget with the forecast out, and the reminders with the line to add one
  ready (`calendar`, `weather`, `reminders`). It always opens on today.
- **The first line** says what today comes down to: the event that runs and
  until when, how long it is free, "Nothing more today", or "The day is
  yours". Under it are the date and what is still to come.
- **The day** is drawn on its hours: events in their calendar's colour, side by
  side where they overlap, reminders where they ring, and a red line at what
  time it is. What has passed is faded. What lasts all day stands beside the
  day's name. A press on a free hour starts an event there.
- **One line adds anything** (`Common/QuickEntry.js`): "bread in 15 min" is a
  reminder, "lunch with Eva tomorrow at 1" an event, and a line without a time
  a note. It reads English and Dutch in either language, and says what the
  line becomes before Enter; three buttons make it one of the others, and
  **More…** opens the whole form. Typing anywhere on the panel starts it. A
  bare hour means the likely half of the day (1 to 6 the afternoon), a time
  that has passed means tomorrow, a day without a time the whole day, and a
  reminder without one takes the length set for the reminder widget.
- **Details open below:** an event, the form and the forecast each open in the
  tray under both columns. On a short screen the hours and the sky give up
  height first; after that the panel scrolls. Deleting an event asks in the
  same place, because guests may be told; removing a reminder can be undone.
- **The form** has no pickers of its own: a day is chosen in the month above it
  (the month says so), and a time is typed or taken up and down by a quarter.
  Moving the start moves the end.
- **The sky** (`SkyTile`) is the weather now and what the next hours change.
  Its colours are dark enough for white text in either mode. Without a place
  it is a plain tile that asks for one, and the search opens in the tray.
- **Escape** takes back the last step: the question, the day being chosen, the
  form, the tray, the typed line, then the panel.

## Notes

The owner's design of 2026-12-28: a box to write in, ready for the keyboard,
and everything kept under it (`Popovers/NotesPopover.qml`, `Popovers/Notes/`).
`tests/notes-panel.py` drives it with real clicks and keys. It has the Control
Center's width, corners and tiles.

- **Writing:** Enter keeps the note, Shift+Enter starts a new line, and the box
  grows to six lines. Of several lines the first becomes the title when it fits
  and is not the start of a list. One line is the text, and its card shows only
  that. What is not kept yet stays in the box when the panel closes.
- **Cards** lie in two columns, each in the one that is shorter when its turn
  comes: pinned first, then the last changed. A card shows about five lines
  without their Markdown signs. A `- [ ]` line is a real checkbox; ticking it
  changes the note but not the card's place until the panel opens again. The pin
  appears under the pointer or with the keyboard's focus.
- **Changing one:** the card opens in the place of the write box, on its own
  colour, and the others stay below. It is saved while it is typed. Done,
  Escape and Ctrl+Enter close it, and so does opening another. Deleting offers
  Undo for five seconds.
- **Search** takes the place of the panel's name and looks for every word in
  titles and texts. Escape closes one thing at a time: the search or the open
  note, whichever has the keyboard, then the other, then the panel.
- **Keys:** Down goes from the box to the cards, the arrows between them, Enter
  opens and Delete deletes. Ctrl+F searches.
- **Colours:** five. A note has one from its id until somebody chooses another.
  The ink on a card is lifted where its colour would take it under 4.5:1
  (`NoteTones`).
- **Many notes:** the head and what is being written stay put and the cards
  scroll. Cards are made a few at a time as they come within reach.
- **The file:** `~/.local/state/cybexos/shell/notes.json` is version 2 while no
  note has a chosen colour or a pin, so the release before this design can read
  it after a rollback. The first of either makes it version 3, with an optional
  `color` and `pinned: true` per note; without them it is version 2 again. Any
  other key or value blocks the file instead of being dropped
  (`Common/NotesHelpers.js`).

## On-screen indicators

What a key just did, for a moment, at the middle of the screen's edge
(`OsdWindow.qml`, `Indicators/`, `Common/Osd.qml`; owner's design, 2026-12-28).
There is one at a time, and the next key's takes its place where it is. The
compositor keeps it clear of the menubar and the dock.

- **A level is a fader lying down**, with its name and its number written in
  it: the volume (named after the output) in the colour of the cover that is
  playing and in the accent otherwise, brightness in cream and, with Night
  light on, as warm as that makes the screen, one app's own volume with the
  app's icon, and the light behind the keys. Muted keeps the level without
  its colour, as the Control Center does. It can be dragged and scrolled, and
  stays while it is held. Pushed past its end it gives 3 px.
- **Everything else is said in words:** the microphone, and who can hear it
  ("Google Chrome can hear you", "Nobody can hear you"); Caps Lock, for
  whoever wants that back (it is the Compose key here); the song a media key
  came to. The keyboard's layouts stand beside each other,
  with the one in use raised. These take no clicks.
- **Only news is shown.** A layout Hyprland repeats after reading its
  configuration, a device PipeWire has just bound and anything the open
  Control Center or Music panel shows itself stay silent.
- **Where it comes from:** PipeWire for sound, brightness-control over IPC,
  the kernel's `brightness_hw_changed` for a lamp the laptop itself switches,
  and Hyprland's socket for the keys (`cybexos-…` events from
  `desktop/hypr/bindings.lua`) and the layout. Nothing polls.

## Menus of tray icons

A right-click on a tray icon, or a click on one that only has a menu, opens
the app's menu as a panel under it (`Popovers/TrayMenuPopover.qml`,
`TrayMenuList.qml`): the app's name, its entries with their ticks and icons,
and a submenu in place, under the row that opens it. The arrows move, Right
and Left open and close a submenu, Enter chooses. Quickshell's own
`QsMenuAnchor` draws Qt widgets, which the shell does not load.

## Notifications

- **Card** (`Common/NotifCard.qml`, owner's design, 2026-12-28): the same one
  in toasts and the Control Center's full list:
  - the app's icon by itself, one of Cybex OS's own marks
    (`Common/NotifOwn.js`), or a monogram when there is neither;
  - the title, what it says (two lines when the card has buttons), and the
    app's name, small;
  - up to two buttons (`PanelButton`). Only a code's Copy and the next step of
    one of Cybex OS's own messages take the accent.
  - At the top right the time, or how far something is. Under the pointer or
    on focus it gives its place to **⋯** and **×**. **⋯** shows the whole text,
    the further actions and the snoozes. A card never changes size because the
    pointer is on it.

  Clicking the body runs the default action and dismisses the card; a message
  without one unfolds a text that was cut off.
- **What a message is about** comes first:
  - a verification code is the content itself, in large figures;
  - a picture lies across the top of a toast, when it is a file of the person's
    own (under their home and in no hidden folder; a face or a cover an app
    keeps is not). **Show** and the bin come with it, **Undo** after the bin
    (`scripts/file-bin.py`). A film names its file in the hint
    `x-cybexos-file` and sends a still as its picture;
  - a message whose app takes replies has a field to answer in. Toasts never
    take keyboard focus by themselves: only a click in that field does, and
    Escape, sending, or a click elsewhere gives the keyboard back. For the rest
    the keyboard path is the Control Center.
- **Critical:** only its mark is red, or carries a small red warning. It stays
  until it is dismissed.
- **Several from one app** are one toast: the newest, or the one that waits to
  be dismissed, with the edges of the others behind it. **Show all 3** puts the
  others in a tile inside it, each with its own × and ⋯; **Clear** and the × of
  a closed stack dismiss them all. The pointer on it only holds the time.
- **Cybex OS's own messages** say once what happened ("Text copied" /
  "Oosterdoksstraat 80") and are translated by the shell, whoever sends them.
  `Notifs.send` also takes `offers`, buttons that run in the shell, and
  `through`, for the one message that nothing may hold back
  ([the battery's](power.md#the-battery-is-nearly-empty)).
- **On the Control Center** the two newest show at a glance, one line each
  (`ControlNotes`); the bell, Super+N or "2 more" shows them all.
- **The full list:** repeated notifications from one app fold into one row:
  the newest card with the count. Clicking it, or Enter, shows them all under
  a header with **Show less**; its × clears the whole group. A critical
  notification never folds. Folding is presentation only, so unread counts,
  the arrival strip and the critical banner are unchanged
  (`NotifPolicy.historyFold`). ⋯ and × answer to 32 px targets.
- **Collision rule:** when the Control Center is open on the output and side
  where toasts appear, and it shows notifications, a new arrival does not
  toast (`NotifPolicy.drawerRoute`). It lands at the top of its list. While a
  tray covers the list:
  - A one-line strip appears under the first row for 5 s.
  - A critical arrival instead pins a banner until it is handled.

  Focus, quiet hours, snoozes and placement are applied first, and nothing
  replays when the Control Center closes.
- **Welcome guide:** while the full-screen guide covers an output, an
  ordinary toast there goes quietly to the notification centre: it stays in
  history
  (`NotifPolicy.guideRoute`). A critical one still shows, below the guide's
  top bar or above its footer (`NotifPolicy.guideInset`). The drawer rule is
  unchanged.
- **Ask Cybex:** the assistant's panel opens at the bottom centre, away
  from the corners where toasts appear; where it gets as wide as a toast's
  corner, the toasts step aside for the room it ends up with
  (`NotifPolicy.assistantClearance`), once and not while it grows. It is in
  the Control Center's family of shapes ([assistant](assistant.md#the-panel)).
- **Toast edge:** a toast floats over any window, so it always draws an
  edge: the panel border when one is set, otherwise a 1 px hairline, and a
  shadow while glass is off. In daylight the cards are white rather than the
  shell's grey. "+2 more", for what does not fit, is a pill of the same glass.
- **Focus:** one name everywhere for silencing pop-ups ("Do Not Disturb"
  before 2026-11): the Overview tile, the Notifications tab's switch,
  Settings, the bar and the launcher.

## Settings

- The **sidebar** keeps each page's icon colour. The selected page is the
  raised tile, hover a quieter one, and keyboard focus adds a ring. In high
  contrast, the icon tiles use the foreground and background colours.
- **Narrow windows** use the full width for the page below 740 scaled pixels.
  Search moves above the title. **All settings** lists the pages by name.
  The four desktop tabs scroll to keep the selected tab visible.
- **Narrow content:** controls go under their names, and explanations under
  the whole row.
- **Rows:** Settings turns off `StateLayer`'s focus tint on rows, tiles and
  switches: a ring, never a fill.
