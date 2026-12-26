# Saved desktops — 26 December 2026

The same 1440 × 900 private Sway session shows the original controls
from `a56ed0f0` and the new [saved desktops](../overview-and-dock.md#saved-desktops)
controls. The Settings check uses the real shell and saved file format.
It supplies three example windows and records requests to open them.
Sway has no Hyprland workspace controls, so those rows are disabled in
both shots. The shortcut from Overview was checked with keyboard input.

| View | Before | After |
| --- | --- | --- |
| Workspaces & dock | [Settings](saved-desktops-before.png) | [Development chosen at sign-in](saved-desktops-after.png) |
| Overview | [Empty workspace](saved-overview-before.png) | [Saved desktops button](saved-overview-after.png) |

The separate `desktop-sessions` NixOS test used Hyprland and Kitty. It
saved the terminal on workspace 3, moved it away, reopened the desktop
and verified that the same window returned. After a shutdown and boot
the selected desktop opened once. The test checked the workspace,
floating geometry, working folder and removal of the sign-in choice.
The Lua fixture covers a missing monitor. No physical monitors were tested.
