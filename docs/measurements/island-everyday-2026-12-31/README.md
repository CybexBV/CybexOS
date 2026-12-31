# Dynamic Island controls

These captures show the shell in an isolated 1440 × 900 desktop with sample
messages, calendar events, tasks and capture signals. They are cropped to the
Island. The inbox uses the same layout and display settings in both captures.

## Inbox before

![Original notifications page](before.webp)

## Inbox after

![Notifications with Mark all as read](after.webp)

## Countdown and progress

![The next meeting and a running backup](countdown.webp)

![Point at the event to see Join, Dismiss countdown and the task list](activities.webp)

## A message during screen sharing

![Private details hidden and the three capture controls still visible](sharing.webp)

## Keyboard actions

![Reply and dismiss shortcuts on a message](keyboard.webp)

Run the `screens` and `everyday` parts of `tests/control-center.py` with
`--screenshots` to reproduce the new views.

## Opening the Island with the keyboard

The two captures show the Island just before and after the keyboard action
in a private session with sample music. The Hyprland virtual machine test
sends Super+Shift+N through the keyboard, checks that the panel stays visible
and verifies that Escape returns input to the app.

![Before the shortcut the clock is folded](folded.webp)

![After the shortcut the player stays open](expanded.webp)

## Hovering over Music

With Music set to **When needed** and a song playing, point at the album
cover beside the clock to open the player. Move away to close it or click
to keep it open. Choose **Click only** to keep hover previews off.

![Before, pointing at Music shows its tooltip](music-hover-before.webp)

![After, the same hover opens the player](music-hover-after.webp)

## Opening the Island while music plays

In both captures, a song is playing and **Music** is set to **When open**,
so the cover is hidden until the Island expands. The pointer rests on
the date. Use the calendar button in the header to see your schedule
without pausing the song.

![Before, the date opens the calendar during playback](playing-date-before.webp)

![After, the date opens the player during playback](playing-date-after.webp)

Run the `beside` part of `tests/control-center.py` with `--screenshots` to
capture the closed clock and the player.

## Switching pages on hover

With the Island open, move between Music, Calendar and Weather to see
each page immediately. The delay applies only to opening the Island.
A preview closes when you leave. A pinned Island stays open. If you have
an event form or a city search in progress, moving across the header
leaves it in place.

![Before, hovering over Calendar leaves the player open](hover-calendar-before.webp)

![After, the same hover shows the calendar](hover-calendar-after.webp)

![Before, hovering over Weather leaves the player open](hover-weather-before.webp)

![After, the same hover shows the forecast](hover-weather-after.webp)

The `weather` part of `tests/control-center.py` captures the new views
with `--screenshots` using a sample forecast.
