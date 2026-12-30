# Settings out of the Dynamic Island

Settings opening and closing on the same desktop. Read each picture row by row,
from left to right.

| | Before | After |
| --- | --- | --- |
| **Open** | ![The window fades in at its place](open-before.webp) | ![A drop falls out of the island, its neck snaps and the window shows through](open-after.webp) |
| **Close** | ![The window fades out](close-before.webp) | ![The shape closes over the window and goes back into the island](close-after.webp) |

The before pictures use `09c7241d`. Both were filmed at 60 frames a second in a
private 2560 × 1440 Hyprland 0.57.2 session with its own home folder, opened
and closed through `settings open` and `settings close`.

The same session checked:

- a bar at the bottom, light and dark, glass on and off, scales 1, 1.25 and 2,
  and a 1280 × 800 screen;
- 47 opens and closes in a row at random moments, each ending as asked;
- opening from the calendar and from Control Center, whose card then becomes
  the window;
- a window that was moved, one on another workspace and one in full screen
  (the last two close plainly);
- reduced motion and Hyprland without animations (both open plainly), and a
  shell killed halfway: Hyprland gives the window its border and shadow back
  after four seconds;
- the keyboard: Settings has it once open, and the app from before gets it
  back while the island still draws the shape in.

On a laptop with a 5120 × 2880 screen at 120 Hz, three rounds in the running
desktop drew every frame in about 8 ms once the first ones were out. The first
frame came 5 to 17 ms after the shell asked for it, and 54 ms the very first
time.

[`tests/quickshell/island-drop.test.cjs`](../../../tests/quickshell/island-drop.test.cjs)
checks the path of the drop and what Hyprland leaves out meanwhile. None of
this has run on another computer or on two screens at once.
