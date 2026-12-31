# Music player in the menubar

The menubar's media chip shows what an MPRIS player is playing. Its panel
controls the player. The chip hides itself when no player has a track. The
code is `desktop/quickshell/Bar/Modules/Media.qml` (the chip),
`Popovers/MediaPopover.qml` (the panel) and `Common/Media.qml` (which player,
its position and its volume).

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
| Wheel | This player's volume, ±5 %, with the volume OSD naming the player |

The media module's settings (**Settings → Bar**) keep its title order (title · artist, artist ·
title, or title only) and its maximum width. The chip is as wide as that
maximum allows and the bar has room for: in a side column it ends 12 px short
of the centre group, the title shortening first (`BarGeometry.fitMenubar`).
Below about eight characters the title goes and the chip keeps only the cover
and the button; with less room still, the chip moves to the bar's **More**
menu before the clock, the workspaces or the right cluster give anything up.

## The panel

In the Island, hover over the clock while music plays. Click to keep the
player open. The cover sits beside the title, artist and app. The timeline
and playback controls move below the cover on a narrow screen. On the full
bar, click the media chip to open a floating panel with the app in its header.

### Change the player

When more than one app has media, click the app name beside the artist to
show **Other players**. Choose a row to control that app. Switching leaves
both apps playing. The small play or pause button on a row controls just
that app. The floating panel always lists the other players at the bottom.

For example, if Spotify and Chrome are both playing, click **Spotify** and
choose **Google Chrome**. Adjusting the volume now changes Chrome. To return
to Spotify, click **Google Chrome** and choose **Spotify**. The arrow beside
the app name brings its window forward.

[See the player and source picker](measurements/island-player-2026-12-31/README.md).

### Playback

- Point at the timeline to preview a time. Drag to seek when you let go.
  The coloured part shows progress. The wave shape is decorative. Players
  report time and length over MPRIS, without the track's audio samples.
  Click the end time to toggle the remaining time. Streams without a
  length or seeking show **Live**.
- Shuffle and repeat show a dot while on. Repeat-one has its own mark.
  Players that lack these controls omit them.
- Point at the Island volume slider for the percentage. Click the speaker
  to mute or unmute the selected app.

**Space** plays or pauses, **←/→** seek 10 seconds, **Shift+←/→** skip,
**↑/↓** change volume and **Tab** moves between controls. A focused slider
takes the arrows. On a player row, **Enter** selects it and **Space** plays
or pauses it. **Esc** closes the picker first, then the panel.

## Which player

The chip, the panel, the Control Center's picture and the Omarchy media
service all show `Media.player`:

1. A player picked in the panel stays until another player *starts*
   playing or the selected app closes. Apps already playing keep their place.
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

## Showing the player's window

Hyprland does not focus a window for an MPRIS `Raise` by default. The arrow
button therefore activates the player's window from the dock's window list
first, and calls `Raise` only when it finds none. A YouTube web app only
matches its own window, never just any window of its browser. The button is
hidden when neither works.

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

The test has no PipeWire, so it exercises the MPRIS volume path. The stream
path is covered by `streamsForPlayer` in `tests/quickshell/audio-output.test.cjs`.
