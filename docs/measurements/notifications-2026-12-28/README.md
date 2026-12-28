# Messages on the desktop on 28 December 2026

The real shell in a private 1440 × 900 Sway session, with real `notify-send`
messages ([`tests/notifications.py`](../../../tests/notifications.py)) and a
stand-in battery. The messages are made up. A blurred wallpaper takes the place
of the compositor's blur.

- [Before](before.webp), at `c351fe24`: in the dark, and a few in daylight.
- [After](after.webp): a reply, a code and the battery; a screenshot, progress
  and an open stack; under the pointer and with critical messages; Cybex OS's
  own; and in daylight.

The owner approved an interactive mockup first. What differs from it:

- **The battery** says that the computer turns off, not that it goes to sleep:
  that is what happens without swap on a disk
  ([power](../../power.md#the-battery-is-nearly-empty)).
- **⋯** stands beside × under the pointer. It holds the whole text, the further
  actions and the snoozes, which the mockup left out and which have no other
  place.
- **A critical message** from an app with an icon keeps that icon, with a small
  red warning on it.
- **An older message** in an open stack has its own × and, when its app offers
  something, ⋯.
- In daylight the accent is the shell's own, which is lighter.

Not seen here: the compositor's blur, a real battery running empty, a real
recording's still, and a screen reader. That a reply takes the keyboard in
Hyprland, and a click elsewhere gives it back, is checked in a VM
([`nix/tests/screenshots.nix`](../../../nix/tests/screenshots.nix)).
