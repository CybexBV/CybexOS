# Dictation, workspaces and music in the Island

The clock and its icons give way to a single row. The time comes back
when the activity ends. Dictation takes priority over workspace and
music changes.

| Before | After |
| --- | --- |
| ![Dictation orb and live text below the clock](before-voice.webp) | ![Voice meter, timer, stop button and live text in the Island](voice.webp) |
| ![The workspace number and dots beside the clock](../clock-island-2026-12-29/workspace.webp) | ![A move from workspace 2 to 4, with all five places visible](workspace.webp) |
| ![Clock and date after a track change](before-track.webp) | ![Cover, title, artist and equalizer after a Spotify skip](track.webp) |

## What was checked

[`tests/control-center.py --part takeovers`](../../../tests/control-center.py)
ran the shell in a private Sway session. These are native-size crops on
the Aurora wallpaper. The old workspace view comes from the
[original Island check](../clock-island-2026-12-29/README.md).

The test supplied workspace numbers, Spotify metadata, microphone levels
and live words. It checked the outline and moving marker at their final
positions, rapid skips, the return of the clock, the meter with Live text
off and on, and a click to stop recording without taking keyboard focus.

The [dictation VM test](../../../nix/tests/dictation.nix) also ran Voxtype
in Hyprland with synthetic English and Dutch speech through PipeWire.
It checked live text, stopping after silence and typing into the focused
window. These checks used no physical microphone or Spotify account.
