# Music player in the menubar

The menubar's media chip shows what an MPRIS player is playing. Its panel
controls the player. The chip hides itself when no player has a track. The
code is `desktop/quickshell/Bar/Modules/Media.qml` (the chip),
`Popovers/MediaPopover.qml` with `Popovers/Music/` (the panel) and
`Common/Media.qml` (which player, its position and its volume).

## The chip

The chip shows the cover, the title and artist, and a play/pause button. It
keeps one width while you use it: nothing unfolds under the pointer, so the
modules beside it never move.

- The ring around the button shows how far the track has played. It is grey
  while paused and absent when the player reports no length.
- While paused, the title dims and the cover loses most of its colour.
- When a second player has something to show, its cover sits behind the
  first.
- A player with no cover shows its brand, its desktop-entry icon or a
  media-type glyph.
- A title too long for the chip ends in an ellipsis. Under the pointer it
  slowly drifts back and forth through its full length (not with reduced
  motion).
- A new track slides into place.

| Input | Action |
| --- | --- |
| Click the chip | Open or close the panel |
| Click the button | Play or pause |
| Middle-click | Next track |
| Wheel | This player's volume, ±5 %, with the on-screen indicator naming the player |

The media keys (`playerctl`) show the song they came to, on an indicator at the
screen's edge ([On-screen indicators](shell-states.md#on-screen-indicators)).

The media module's settings (**Settings → Bar**) keep its title order (title · artist, artist ·
title, or title only) and its maximum width. The chip is as wide as that
maximum allows and the bar has room for: in a side column it ends 12 px short
of the centre group, the title shortening first (`BarGeometry.fitWithLabel`).
Below about eight characters the title goes and the chip keeps only the cover
and the button; with less room still, the chip moves to the bar's **More**
menu before the clock, the workspaces or the right cluster give anything up.

## The panel

The owner's design of 2026-12-28, made of the Control Center's pieces
([shell-states.md](shell-states.md#control-center)) and as wide as it. From top
to bottom:

- **The stage:** the cover fills the large tile, dark at its foot for what is
  written on it and grey while paused. A player without a cover shows its own
  mark in the dusk. On it:
  - the app's icon and name; a click shows the player's window and closes the
    panel. A YouTube tab is called YouTube, with its browser's icon;
  - the title (two lines), and the artist and album;
  - the seek bar. It thickens under the pointer and shows the time there. A
    drag seeks once, on release;
  - previous, play/pause, next, shuffle and repeat. The last two take the
    cover's colour while on (high contrast adds a dot), and repeat-one has its
    own mark. They are hidden for players that do not support them;
  - the time and the length. Click it to show the time remaining instead (for
    the session). Where both do not fit, it shows the one that was asked for.
    A player with no length that cannot seek shows **Live**.
- **The volume** beside it is this player's own, in the cover's colour, with
  its icon at the foot. Press or drag anywhere in it, or use the wheel; the
  speaker mutes. The lighter band is the player's own sound as it is heard.
  Without a volume to set, the cover takes the whole width.
- **Where it plays:** the output, and its charge when it is a Bluetooth device
  that reports one. It opens a tray with the outputs to choose from: the same
  list as the Control Center's sound tray (`Drawer/OutputList.qml`), network
  outputs folded. Without a sound service the row is hidden.
- **Other players:** every other player with a track, playing ones first.
  Click a row to bring that player to the top. Its button plays or pauses it
  where it is.

While the player plays, its cover's colour lights the panel around it
(`Drawer/CoverLight.qml`, part of Optical effects). When the last player quits
while the panel is open, the stage says "Nothing playing". On a screen too
short for everything the stage stays and the rows under it scroll.

Keys: **Space** plays or pauses, **←/→** seek 10 s, **Shift+←/→** skip,
**↑/↓** change the volume, **Tab** moves between controls, and **Esc** closes
the outputs first, then the panel. A focused control keeps its own keys: the
volume takes the arrows, and Space on a row plays that row's player.

## Which player

The chip, the panel, the drawer's Now Playing card and the Omarchy media
service all show `Media.player`:

1. A player picked in the panel stays until another player *starts*
   playing. Players that were already playing do not take over.
2. Otherwise, the player already shown stays while it plays. Starting a
   second one from the list does not swap them.
3. Otherwise, the first playing player, then the first paused one, then the
   first known one.

playerctld re-publishes another player, so it is never listed.

## Volume

The volume belongs to the player's PipeWire playback streams. A stream belongs
to the player when its `application.process.id` matches the process ID in the
player's bus name (`….instance<pid>`, as Chromium, VLC and mpv use).
Otherwise the stream belongs to the player when the audio panel would give it
that player's name. A player without a matching stream falls back to its MPRIS
`Volume`, if it has one. Browsers do not report an MPRIS volume, but their
streams are always there.

The band inside the volume is a peak monitor on the player's first stream
(`Drawer/SoundLevel.qml`). It holds a capture stream open, so it runs only
while the panel is open and the player plays, and not with reduced motion.

## Showing the player's window

Hyprland does not focus a window for an MPRIS `Raise` by default. The app's
name therefore activates the player's window from the dock's window list
first, and calls `Raise` only when it finds none. A YouTube web app only
matches its own window, never just any window of its browser. When neither
works the name is only a name.

## Testing

`tests/media-player.py` runs the real shell under a private headless Sway and
D-Bus session, with three fake MPRIS players:

- a music app that plays, with covers;
- a browser YouTube web app on a live stream;
- a video player with no cover.

Real pointer input (wlr-virtual-pointer) and the keyboard drive the chip and
the panel, and every action is checked against what the fake player received.
It renders with OpenGL on llvmpipe, because the software backend draws no
MultiEffect. Set `CYBEXOS_MEDIA_SCREENSHOTS=DIR` to keep the screenshots and
`CYBEXOS_MEDIA_THEME=light` for the light theme.

```bash
nix develop -c python3 -B tests/media-player.py
```

The test has no PipeWire. The players' volume goes over MPRIS, and stand-ins
hold the outputs and the headphones' charge. Which stream belongs to a player
is covered by `streamsForPlayer` in `tests/quickshell/audio-output.test.cjs`;
the level inside the volume was checked by hand with PipeWire and WirePlumber
on 2026-12-28.
