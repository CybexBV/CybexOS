# The Island music player

The cover grows from 112 to 184 pixels. Moving the volume slider beside
playback cuts the height of the open Island from 343 to 273 pixels on the
same screen.

| Before | After |
| --- | --- |
| ![Small cover above the timeline and a separate volume row](before.webp) | ![Larger cover beside the title, timeline and controls](after.webp) |

## Switching between two playing apps

Click the app name beside the artist and choose the other player. The arrow
beside the name opens the current app when its window is available.

![Spotify is selected and Google Chrome is playing a live stream](sources.webp)

These are crops from a private 1440 × 900 Sway session running
`tests/control-center.py --part island --screenshots DIR`. Both versions
use the same sample song with player volume enabled. The earlier panel
comes from `8b789727` with that volume capability enabled in the fixture.
The test apps use fallback icons. The test switches the controls between
two playing sources, checks their separate volume and mute levels, pauses
Chrome, removes it and seeks in Spotify.
