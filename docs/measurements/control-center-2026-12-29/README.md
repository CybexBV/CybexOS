# The Control Center, the menubar's panels and the blocked bar on 29 December 2026

The real shell in a private 1440 × 900 Sway session, with stand-ins for the
battery, the radios, the sound and the player
([`tests/control-center.py`](../../../tests/control-center.py)). The song, the
networks and the messages are made up; the processor's readings are the test
computer's.

- Before: the Control Center in
  [`earlier-design-back-2026-12-29/after.webp`](../earlier-design-back-2026-12-29/after.webp).
- [After](after.webp): the Control Center in the dark and in daylight, its Sound
  page, the Wi-Fi icon's panel, the battery's panel, the page for ending the
  session, the panel under the bell and a computer without a battery with
  nothing playing. At the foot the bar that answers the keys: volume, muted and
  brightness.

The owner approved an interactive mockup first. What differs from it:

- **Details** on the Wi-Fi page holds the readings and DNS, which the mockup
  left out.
- **Log out** and **Restart** ask before they act; the mockup only drew the held
  button for shutting down.
- The tiles keep their full names, "Stay awake" and "Game mode".
- The battery's line is fainter where the laptop was asleep, and names the time
  the screen was on.
- The bell's rows keep the anatomy toasts have; toasts are a later part.

At 150 % the squares were measured too: every one the same whole number of the
screen's pixels. That run also found a crash that 1.0.97 has: on a screen that
draws at 125 or 150 %, the shell could end while it started when a song and a
battery shared a full menubar. `Common/MediaArt.qml` says why, and the
`fraction` part of the test holds it.

Not seen here: blur over a wallpaper, covers from real players, joining a
network and pairing a device, scaling on a real display, and a screen reader.
