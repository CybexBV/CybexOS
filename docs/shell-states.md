# Shell states, actions and formats

The 2026-11 UI review (a two-round design council over real-engine
screenshots) settled one vocabulary for how the shell shows where you are,
where the keyboard is, what is on, and what to do next. Every native surface
— the menubar, the Control Center, notifications, Settings, Software and
the welcome guide — uses it. Plugins keep their own API
(`Ui/`, `Style`) unchanged.

## Selected, hovered and focused

| State | Treatment | Token |
| --- | --- | --- |
| Hover | Neutral chip fill | `Theme.chip` / `chipHover` |
| Selected (rail, list) | Accent tint + 3 px accent edge on the inline-start side + accent icon + `textHi` label | `selectedFill`, `selectedMark`, `selectedEdgeWidth` |
| Selected (tile) | Accent tint + 2 px accent border | `selectedFill`, `selectedMark`, `selectedBorderWidth` |
| On (tile, round button, one of a few) | Solid accent fill, glyph and label in `accentFg`, as an on switch's track | `accent`, `accentFg` |
| Its panel is open (menubar icon) | Solid accent fill, glyph and reading in `barAccentFg` | `barAccent`, `barAccentFg` |
| Selected (theme card) | 2 px `textHi` border + accent check badge | `textHi`, `accent` |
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
  `textMid`, which carry the 3:1 boundary. An on switch has an accent track.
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
- Every floating surface (the menubar's panels, the launcher, toasts, bar
  tooltips) has a 1 px edge in both modes (`Theme.surfaceEdge`, drawn through
  `surfaceBorderWidth`/`surfaceBorderColor`) while no border is chosen: black
  over a black window needs one as much as paper over paper. Cards inside a
  window take `Theme.cardEdgeWidth` and `Theme.cardEdge`. The menubar slab
  stays borderless.
- A floating panel is half as much rounder as a window (`Theme.popRadius`, 24 at
  the standard 16), and is plain glass: no light along its rim.

## Action tiers

- **Primary:** accent fill. At most one per group: the next step.
- **Secondary:** chip fill and hairline.
- **Tertiary:** text with an icon, still with a 32 px hit box.

A status pill (dot and label) sits beside its action.

## Popovers

The bar's popovers follow one set of rules (2026-12 review, drawn first in the
Prompt theme, whose pale accent made every accent fill look like a button):

- **One header:** `Popovers/PopoverHeader.qml`, a glyph and a title,
  with an optional quiet detail ("Updated 10:42") and the panel's actions on
  the right.
- **Outside the island**, use `Theme.popWidth` for one column and `Theme.daySheetWidth` for
  two panes. Weather shares the calendar's width. Its header shows the selected
  hour over a landscape. The chart and week stack on narrow screens. The clock
  keeps the current reading when there is room, even while previewing another day.
  Click the place name to search for a different city.
- **The calendar's two panes move together:** choosing a date scrolls the
  schedule to it, and scrolling the schedule moves the ring in the month and the
  day named above it. In the month a dot is something that isn't there every day;
  what repeats daily or every working day gets none, and what lasts longer than a
  day is a bar. In the schedule, what has no time of its own that day is a row of
  chips. Something long is listed today, on its first and last day and on a day
  you choose. A line marks now, and the next event counts down. Links to known
  video call services get a **Join** button. With Google's holiday calendar of
  one country in two languages, each holiday shows once, in the shell's language
  ([pictures](measurements/island-calendar-2026-12-31/README.md)).
- **Two button styles:** `ActionButton { primary: true }` for the one action
  a panel exists for (accent fill, `textOnAccent`, 14 px either side, an
  optional glyph before the label), and the chip fill alone for everything
  else. Popovers draw no outline or pill-shaped buttons. A destructive action
  keeps its red tint.
- **Chosen is not pressable:** one option among several is a raised segment
  (`segmentSelected` on a `tile` track), never an accent fill. An on toggle,
  today in the calendar and the media play button keep their fills: they are
  states or the panel's main control.
- **One height per row:** controls side by side share
  `Theme.inlineActionHeight` and `Theme.chipRadius`.
- **Mono for numbers:** times, temperatures and counts use `fontNumeric`;
  choices and labels use the sans with units spelled out ("5 min").
- **Errors:** plain words first; a technical reason follows, quieter.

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

### Island

Island is the default. An update from settings version 36 or older also puts
desktops with another style on the island, once (owner's decision,
2026-12-30); a style you choose after that stays. The clock and date
stay at the centre of each screen. Change or reset the style under
**Settings → Bar & island → Layout → Style**. Switching styles keeps
your widget layout.

What stays beside the clock is [your own choice](settings.md), one item at a
time: always, when needed or only in the open island
([pictures](measurements/island-items-2026-12-30/README.md)).

While the island is closed, [one action at a time](measurements/island-takeovers-2026-12-30/README.md)
replaces the clock and its icons. The island fits the action and stays
centred, even when one side of the clock was wider than the other.

- **Dictation** shows the microphone level, elapsed time and a stop button
  on the focused screen. With **Live text** on, the latest words appear below.
  Click the meter to finish. The [orb](dictation.md#the-orb) takes over
  when a page is open or the island is covered.
- **Changing workspaces** shows five places for about a second and a half.
  The outline marks where you started. The fill moves to where you landed.
  Click another number or keep scrolling to move again. A jump across
  more than five places keeps both ends in view.
- **Spotify** shows the cover, title and artist for about two and a half
  seconds when the track changes. Click to open the player. A second skip
  replaces the first song immediately. A pause, a seek and starting the
  desktop while music is playing leave the clock alone. To turn this off,
  clear **Show Spotify tracks in the island** under
  **Settings → Bar & island → For a moment**.

When the clock returns, its usual controls are available again.

- Point at the time or date to [open the player while music plays](measurements/island-everyday-2026-12-31/README.md#opening-the-island-while-music-plays),
  even with the [music icon](measurements/island-everyday-2026-12-31/README.md#hovering-over-music)
  hidden. Otherwise the calendar opens. Point at the weather for the forecast
  once you have chosen a city. The default delay is 215 ms. Change it or
  choose **Click only** under **Settings → Bar & island**.
- Press **Super+Shift+N** to open the Island. Use **Ctrl+Tab** and
  **Ctrl+Shift+Tab** to change pages, or Left and Right on the clock.
  Tab to a control and press Enter. On a message card the same shortcut
  holds the card. Press **R** to reply when offered, **D** to dismiss,
  Enter for the inbox or Escape to go back.
- Click the clock to keep the panel open. Click again, press Escape or
  click outside it to close. A hover alone releases after 290 ms away.
  Middle-click the clock to play or pause, scroll to switch workspaces and
  right-click for Settings.
- The header starts with your workspaces, five at most: the ones in use and
  then the first empty ones. Click one to go there, or scroll for the rest.
  Next to them are Music and Calendar. Weather stays beside the clock.
  [Point at any of the three](measurements/island-everyday-2026-12-31/README.md#switching-pages-on-hover)
  to switch pages immediately. A pinned Island stays open. **Click only**
  turns off hover switching. Click the cloud to [enter your city](measurements/island-weather-2026-12-31/README.md#choosing-a-city).
  Choose a result to save the city and see the forecast, or press Escape to
  leave it unset. Click the city name to change it. If space is tight, the
  icon stays and the temperature folds away. Farther right are the shelf and
  notifications, then Stay awake, Focus and recording, then Control Center
  ([pictures](measurements/island-control-center-2026-12-30/README.md)).
  Active indicators stay beside the clock. Click the update icon to open
  Software. Unless **Updates** is set to **When open**, the date gives way to
  the current step while an update runs, even after you close Software. Only a download
  with a known total or firmware reporting its progress shows a percentage.
  The clock tells you when you need to restart or shut down.
- The original bar still reserves the same space. A centred layer hosts
  both the clock and the panel, and its input region covers only the
  current target. The shell moves the outline and clips the content on
  each display frame. The layer keeps its size and the page keeps its
  layout during the animation. Reduced motion skips the springs.

Settings and Software, with its Updates tab, drip out of the island when they
open, and the island draws them back in when they close, wherever the window is
by then (pictures of [Settings](measurements/island-drop-2026-12-30/README.md)
and [Software](measurements/island-drop-software-2026-12-30/README.md)). From an
open page, the page itself becomes the window. Opening and closing can turn
round halfway.

[Both windows](measurements/island-apps-2026-12-30/README.md) use the island's
blue for selections and actions unless you picked a different accent, a
wallpaper palette or high contrast. In **Settings → Appearance**, click the
wallpaper name in the preview to change it. In **Software → Updates**, the
last check and **Check again** stay in reach as you scroll.

- The shell draws the drop (`Common/IslandDrop.qml`, `IslandDropWindow.qml`
  and `Shaders/island_drop.frag`); `Common/IslandDropHelpers.js` decides where
  it is. The real window lies under it in its place from the start, with a clear
  border and without a shadow or blur (`desktop/hypr/island_drop.lua`), and
  shows through.
- Settings and Software [float in the middle](measurements/software-float-2026-12-30/README.md)
  of the focused screen. Opening either leaves the tiled windows in place.
  Drag an empty part of the header to move the window. It returns to the
  island from wherever you leave it.
- One window drops at a time. A window that closes makes way for one that
  opens; while one opens, another opens as other windows do.
- A window that drops has `fromIsland` (`AppWindow.qml`), its contents in an
  `IslandSheet`, and its title in `island_drop.lua`.
- The drop and the window are two surfaces that can be a frame apart. The
  window shows only where the drop on the screen has room for it, and the drop
  turns clear only where the window on the screen is.
- One clear pixel of the drop's layer stays after its first use. When a layer
  goes, Hyprland gives the keyboard to the window under the pointer.
- They open and close as other windows do with **Reduce motion**, Power
  saver or **Game mode** on, without an island in sight (another bar style, a
  hidden bar, a full-screen app, a password prompt), and when Hyprland's
  animations are off. Closing one on a workspace out of sight is plain too.

What happens now shows in the island too. Each part has its own choice
under **Settings → Bar & island**
([pictures](measurements/island-live-2026-12-29/README.md)).

- [Upcoming events and tasks](measurements/island-everyday-2026-12-31/README.md)
  stay in view when you close their pages. The next timed event appears
  15 minutes ahead. Open its details to dismiss this countdown or join
  from five minutes before the start. The countdown goes away five minutes
  after the start or when the event ends, whichever comes first.
  A ring follows manual backups, software changes and Shelf conversions
  or archives. Click for details. Success clears after a few seconds.
  Dismiss a failure after you have seen it.
- Screen sharing, camera, microphone and recording indicators keep their
  own space during other actions. Click the microphone to mute or unmute.
  Right-click to see which apps are listening. By default, sharing or
  recording hides message contents, screenshot previews and private pages.
  Change this under **Island shortcuts and privacy**.
- **Beside the clock** sits what you keep there and what comes up when
  needed: an update, a reminder in its last hour with a ring that empties,
  Ask Cybex, a low battery, unread notifications, and who uses the camera or
  microphone. What you set to **Always** keeps its words and its place. Of
  the rest two have words at most, and a full side folds the least important
  ones into "+2", which opens a list of all of them (`IslandHelpers.rest`,
  `Common/IslandItems.qml`). A countdown keeps its width while it counts.
- **Notifications** fill the island, one at a time and each for two
  seconds at least (`IslandHelpers.nextNotice`). The pointer holds one, and a
  critical one stays until it is handled. The wheel goes through the others
  that wait. Swipe aside to dismiss and choose **Undo** within eight seconds
  to bring it back. Swipe towards the screen edge to put the card away.
  The bell counts unread messages after their banners close.
  **Reply** writes an answer right there, when the sender
  takes one. A page that is open never gives way to an ordinary one.
- **Reminders** stay until **Done** or a **Snooze**, also through Focus, quiet
  hours and a restart: the helper keeps the record until then
  (`quickshell-reminder`, `Common/Reminders.qml`).
- **Volume and brightness** show a continuous bar and a percentage
  (`Bar/IslandLine.qml`). Scroll over the meter to adjust it. An open page
  keeps its controls and shows the meter in the clock's space. During
  dictation or an inline reply the level appears in its own display.
- **Devices** take the same line for 2.6 seconds: headphones that connect, a
  different sound output and a charger that goes in
  (`Common/IslandEvents.qml`). What was there at login is no news.
- **A new screenshot** shows its picture with **Copy text**, **Edit**,
  **Delete** and a pin for seven seconds, in place of Omasnap's preview in
  the corner. The picture can be dragged into a window. Then it goes to the
  shelf.
- **The shelf** opens when files are dragged onto the island. It remembers
  their locations and lets you drag them out again. The last six screenshots
  of the day are there as well. You can also [make a copy in another format
  or put files in a ZIP](#file-actions-on-the-shelf).

The [expanded Island](measurements/island-screens-2026-12-31/README.md)
keeps its width between pages when space allows. On a narrow display the
controls stack. In the calendar the banner follows the date you select.
It gives way to event details and the editor, and stays hidden at high contrast.

- In **Notes**, search looks through titles and text. Click a note to edit it.
  Pin a note to keep it at the top without changing its edit time.
- In **Reminders**, the dial shows the next reminder. **+5 min** moves the
  due time five minutes forward on the clock. **Done** takes it off the list.
- In **Notifications**, select a message to use its actions or reply.
  **Mark as read** takes it out of the Unread filter for this session.
  **Mark all as read** clears the count. Switching messages keeps each draft
  in memory until you send it, cancel it or its sender replaces the message.

Changing the volume or switching workspaces pauses a message. The message
returns with time left to read it. An inline reply or drag keeps the card
in place. `MOMENTS` in `Common/IslandHelpers.js` sets the order within each
group of actions. You can preview one without a device or sender.

```bash
cybexos-runtime ipc island play headphones
```

It takes `volume`, `brightness`, `headphones`, `output`, `charger`, `message`,
`question`, `messages`, `critical`, `reminder` and `screenshot`.

### File actions on the shelf

Drop a file onto the island to see its actions. For a file already there,
click the dots on its tile, right-click it or press Space when it has focus.
A check marks the selection. In the wide layout, click a file to preview it,
then double-click or use the open button. In the compact layout, click to open.
Enter opens the file in either layout.

- **Pictures** can be converted to JPG, PNG or WebP. **Remove metadata**
  writes a fresh JPG, PNG or WebP without the original tags, including
  location data. The picture keeps its orientation. JPG is re-encoded and
  transparent areas turn white. These actions work on still images.
- **Videos** can be converted to MP4. **Extract audio** saves the first
  audio track as an MP3. You can also convert audio files to MP3.
- **Compress** makes a smaller WebP picture or MP4 video. If the result
  would be as large or larger, the shelf tells you and discards the copy.
- **Create ZIP** works on files and folders. Drop several items together,
  or use Ctrl-click or Ctrl+Space to change the selection. The shelf holds
  up to 40 items. A folder counts as one. A link or special file inside
  stops the ZIP so you can check what to include.

The original stays where it is. The [new copy](measurements/shelf-actions-2026-12-29/README.md)
appears first on the shelf, ready to drag, and stays in Downloads even after
you clear the shelf. If its name is taken it gets a number. The folder
button opens Downloads. You can close the shelf while a copy is being
made and reopen it to cancel.

### Standard layouts

- **Pointer targets:** every bar target takes the bar's full height and at
  least 32 px of width (`Bar/BarIcon.qml`, `Bar/BarChip.qml`). The hover fill
  keeps its inset; the target reaches half the gap towards each neighbour, so
  a narrow icon is laid out a little wider rather than overlapping the one
  beside it, and hover lights wherever a click would land (`PointerCheck`'s
  `region`). Workspace cells meet side by side, each 32 px wide
  (`WorkspaceMotion.CELL_WIDTH`). Every icon-only target names itself in a tooltip.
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
  close button; like every menubar icon it is filled while its panel is open.
  Its tooltip is "Control Center". The icon stays the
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
  `Spring`: the workspace mark, a panel moving along the bar,
  Alt+Tab's frame, the launcher's lens, the webcam bubble. It keeps its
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

Desktop requests for permission use `PolkitPrompt.qml` in `PolkitWindow.qml`.
With the Island bar, the [request takes the clock's place](measurements/island-authentication-2026-12-30/README.md)
on the focused screen, at the top or bottom. It stays there even over a
fullscreen app or a hidden bar. A notification waits its turn. Other bar
styles keep the [centred dialog](measurements/password-box-after-2026-12-27.png).

Polkit's own window keeps the keyboard until the request ends. Escape or
**Cancel** stops it. Clicking outside leaves it open. On success, the
island briefly says **Approved** after returning the keyboard and pointer
to the app. A new request takes its place immediately. The bar never sees
the password. Login, the lock screen and terminal `sudo` keep their own prompts.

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
- **One field:** the island shows the account beside the lock. With more
  than one account, **Approve as** lets you choose. A question
  from PAM that is not the password (a code) keeps its own words above it.
- **Touch first:** a fingerprint reader or security key takes the field's
  place until it hands over to the password.
- **What went wrong** is said under the field: a wrong password (the box also
  shakes, not under Reduce motion), or Caps Lock, read from the letters typed.
- Its corners are the assistant's rounder family (`assistantBlockRadius`)
  and its buttons are `flat`, as in the approved mockup.

## The blocked bar

How loud the sound and how bright the screen is, and nothing else
(`Common/LevelBlocks.qml`; owner's design, 2026-12-29). `level-blocks.test.cjs`
holds it to these:

- **Twenty exact squares with sharp corners**, one for each press of the keys
  (5 %). Any level above nothing lights at least one.
- **Whole pixels:** a square and the space beside it are a whole number of the
  screen's own pixels, so they are equal and clean at 125 and 150 % too. The
  ratio is the window's (`QsWindow.window.devicePixelRatio`), not the rounded
  one the screen reports.
- **The shell's ink:** lit in `textHi`, unlit in `hairline`. Never the accent,
  and nothing red at its end. Muted, the lit ones go to `textFaint` and a word
  takes the number's place.
- It is as large as its place: 14 px in the bar that answers the keys, 10 on the
  Control Center, 9 in the sound's own panel. A narrow row makes the squares
  smaller, never fewer.

The [island](measurements/island-polish-2026-12-30/README.md) shows a
continuous bar with a percentage.
Other sliders use a thin line with a round knob that stands clear of it
(`LineSlider`, and `HSlider` in Settings). The bar that answers the keys
(`OsdWindow.qml`) sits 32 px clear of the screen's edge, the menubar or the
dock, whichever is there, and stays away while a panel on screen carries the
same level (`Popouts.levelsInView`).

## The menubar's panels

- **One icon, one panel** (owner's decision, 2026-12-29): sound, Wi-Fi,
  Bluetooth, the battery and the bell each open a small panel of their own,
  under their own icon (`Popovers/Drawer/StatusPopover.qml`). Only the Control
  Center's button opens the Control Center. The panel names (`audio`, `wifi`,
  `bluetooth`, `battery`, `notifications`) are what IPC, the shortcuts and
  hover-crossing use (`PanelRegistryData.statusPage`).
- **The same pages** are in the Control Center, one step deeper and behind an
  arrow back, so neither has what the other lacks.
- **Plain rows, no cards** (`PanelRow`): a mark, a name, a quieter line under it
  and, for the one in use, a tick on a thin tint. Every row takes Tab, Enter or
  Space, and Up and Down. What belongs together stands under a quiet caption
  (`PanelCaption`), what leads elsewhere under a hairline as a link
  (`PanelLink`).
- **Sizes** in these files are the design's own, at the standard 14 px text:
  `Theme.px` for a length, `Theme.type` for a text size.
- **Wi-Fi:** the network in use says how well it comes in. One being joined
  shows the spinner and "Connecting…"; one that needs a password shows its lock,
  not its security type. **Details** holds the readings and DNS.
- **Bluetooth:** a press on a device connects or disconnects it, which the row
  says while it is pointed at. A named device near by offers **Pair**.
- **Missing hardware:** every page shares one empty state (`DrawerEmptyState`):
  a quiet glyph, the cause in one plain line, a sentence on what it means, and
  at most one action. Missing hardware ("No Bluetooth adapter found"), something
  turned off ("Wi-Fi is off", with **Turn on**) and a service that is not
  running ("Sound service isn't running") read differently. Switches stay out of
  sight for hardware that is not there, and so do features that are not
  installed (Tailscale).

## Control Center

`Popovers/Drawer/DrawerPopover.qml`; what a person can do with it is driven for
real by `tests/control-center.py`.

- **Order:** what is playing on its own cover, one notice when something needs
  you, Wi-Fi and Bluetooth, volume and brightness, how the windows are arranged,
  the tiles, how the computer is doing, and at the foot the battery, Lock,
  Settings and power. With nothing playing there is no picture. Settings can
  hide each part but the windows and the foot.
- **Windows on this workspace** (`LayoutRow.qml`): Tiled, Scrolling or Floating.
  `Super+Ctrl+L` steps through the same three. The default for new workspaces is
  under Settings → Workspaces & dock.
- **In the island** it also has what the full bar shows by itself: Search,
  Overview, Ask Cybex, Notes, Reminders and Weather under the tiles
  (`ToolGrid.qml`), and the apps in the tray and personal widgets above the foot.
  On a wide screen the battery sits beside the connections, volume and
  brightness sit beside the tiles, and the current track plays or pauses
  from the foot. The brightness arrow opens Display. The readings open
  Activity with short histories beside the busiest apps. History samples
  are collected only while the readings are visible.
- **Fit:** the picture gives up height before anything scrolls
  (`ControlHelpers.coverHeight`). The head and the foot stay put.
- **Going deeper:** the arrow of a row opens its page in the same panel. Escape
  answers a question first, then goes back, then closes. Every opening starts at
  the front.
- **Connections:** the round button switches one; its name and arrow open its
  page.
- **Tiles** (`TileGrid.qml`, `Common/ControlTiles.js`): Settings → Bar & Control
  Center → Control Center says which are on it and in what order; eight to
  begin with. One that is on is filled. A name that does not fit wraps onto a
  second line, and every tile grows with it.
  A tile shows what is in effect, not what was asked for: Night light and Stay
  awake are on only while their process runs. While a change runs, the glyph
  becomes the spinner (it holds still under reduced motion), and assistive
  technology hears "Turning on…" or "Turning off…". A change that fails while
  the Control Center is open shows a red alert glyph and "Failed" in the name's
  place for four seconds, then the actual state; pressing it again retries.
- **Readings:** processor, memory, free disk and heat as four numbers, amber or
  red when one needs attention. In the compact layout a press opens the three busiest apps under them,
  which holds for the session (`DrawerViewState`); closed, nothing samples them.
  They are named as people know them (".firefox-wrapped" reads "firefox"). The
  end button appears on hover or keyboard focus and opens a confirmation (name
  and PID, then Force quit if ignored).
- **Notice** (`ControlNotice.qml`): an almost empty battery, or an update by the
  updater's own rule, except that a failed check appears only once it is real:
  the updater has answered this session, a check ran and failed, and none is
  running. One line and one action.
- **Power** (`SessionPage.qml`): Sleep acts at once. Log out and Restart ask
  first, with Cancel focused. Shut down is held for 0.9 s while its button fills
  with the brand's red; letting go early changes nothing, and a screen reader's
  press, which has no length, is asked instead.
- **Segmented choices:** the power profiles and the DNS providers are radio
  groups (`PanelSegments`). Tab reaches the chosen one, the arrows, Home and End
  move and choose, and Enter or Space chooses (`DrawerFormat.segmentTarget`, as
  `Settings/PillRow`).

## Notifications

- **Card:** the same card in toasts and in the list under the bell:
  - an app icon, or a monogram when there is none;
  - the app name and time on one line, then the title on its own line;
  - the body, two lines when the card has buttons;
  - up to two action buttons, the rest under **More**.

  Clicking the body runs the default action and dismisses the card. Toasts
  never take keyboard focus; the keyboard path is the panel under the bell.
- **The list under the bell:** plain rows with a hairline between them.
  Repeated notifications from one app fold into one row:
  the newest card with the count. Clicking it, or Enter, shows them all under
  a header with **Show less**; its × clears the whole group. A critical
  notification never folds. Folding is presentation only, so unread counts,
  the arrival strip and the critical banner are unchanged
  (`NotifPolicy.historyFold`). Older ones stand under "Earlier"; with nothing
  kept it says "You're all caught up." The × buttons are drawn at 24 px and answer to 32 px.
- **Collision rule:** while the Control Center or a status icon's panel is open
  on the output and side where toasts appear, a new arrival does not toast
  (`NotifPolicy.drawerRoute`):
  - Under the bell it lands at the top of the list.
  - In any other panel a one-line strip appears at its top for 5 s.
  - A critical arrival instead pins a banner until it is handled.

  Focus, quiet hours, snoozes and placement are applied first, and nothing
  replays when the panel closes.
- **Welcome guide:** while the full-screen guide covers an output, an
  ordinary toast there goes quietly to the notification centre: it stays in
  history and counts as unread under the bell
  (`NotifPolicy.guideRoute`). A critical one still shows, below the guide's
  top bar or above its footer (`NotifPolicy.guideInset`). The collision rule is
  unchanged.
- **Ask Cybex:** the assistant's panel opens at the bottom centre, away
  from the corners where toasts appear, so toasts never move for it and
  never cover it.
- **Toast edge:** a toast floats over any window, so it always draws an
  edge: the panel border when one is set, otherwise a 1 px hairline, and a
  shadow while glass is off. Its × and the group buttons answer to a 32 px
  target around the drawn control. The group buttons above a stack (Expand
  group, Dismiss group) float on windows and the wallpaper too, so they take
  the cards' surface and edge, as the overflow chip does.
- **Focus:** one name everywhere for silencing pop-ups ("Do Not Disturb"
  before 2026-11): the Control Center's tile, the switch under the bell,
  Settings, the bar and the launcher.

## Settings

- The **sidebar** keeps each page's icon colour. A tint, leading edge and
  accented label mark the selection. Keyboard focus adds a ring. In high
  contrast, the icon tiles use the foreground and background colours.
- **Narrow windows** use the full width for the page below 740 scaled pixels.
  Search moves above the title. **All settings** lists the pages by name.
  The four desktop tabs scroll to keep the selected tab visible.
- **Narrow content:** below about 560 px of content, Home's summary becomes
  2×2, values wrap instead of eliding, and status-plus-action rows stack.
- **Rows:** Settings turns off `StateLayer`'s focus tint on rows, tiles and
  switches: a ring, never a fill.
