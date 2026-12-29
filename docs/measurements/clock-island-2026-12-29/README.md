# Clock island, 29 December 2026

The same desktop is playing a song in both screenshots. Island replaces
Hug as the default. A saved style stays in use. Choose **Hug** in
**Settings → Bar & Control Center → Layout → Style** to see the full bar
with your existing widgets. Reset **Style** to return to Island.

### Before, with Hug

![Full menubar while music plays](before.webp)

### After, with Island

![Clock and date while music plays](clock.webp)

| Playing | Paused or stopped |
| --- | --- |
| ![Compact music player with a seek bar](player.webp) | ![The selected day's agenda and month grid](calendar.webp) |

| Update, Stay awake and Focus | Switching to workspace 2 |
| --- | --- |
| ![Three active icons around the clock](active.webp) | ![Workspace number and dots in the date position](workspace.webp) |

| Control Center | Workspaces and tools |
| --- | --- |
| ![Pinned Control Center](controls.webp) | ![Workspace strip and available tools](tools.webp) |

## What was checked

[`tests/control-center.py --part island`](../../../tests/control-center.py)
drove the running shell with a virtual pointer and keyboard in a private
1440 × 900 Sway session. These are native-size crops with the desktop's
fonts and Aurora wallpaper. The player, calendar events, update, radios,
battery and workspace data are test fixtures. System readings reflect the
test environment.

The shell started with no saved style. The test switched to Hug for the
before screenshot and reset Style for the after screenshot. It recorded
16 intermediate frames on opening the player. The layer kept its
dimensions across the frames and panel switches. With reduced
motion, only the end states appeared. This checks animation behaviour
without measuring frame pacing on a physical display. Sway cannot exercise
Hyprland's outside-click focus grab or compositor blur.

In a separate Hyprland VM, the clock and the bar both appeared before the
network came online. On a screen without a dock, Hyprland received the
centre of the clock as the destination for a minimized window.
