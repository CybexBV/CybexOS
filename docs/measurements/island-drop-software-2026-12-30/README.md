# Software out of the Dynamic Island

Software opening and closing on its Updates tab, beside another app. Read each
picture row by row, from left to right. [Settings](../island-drop-2026-12-30/README.md)
did this first.

| | Before | After |
| --- | --- | --- |
| **Open** | ![The window slides in from the side](open-before.webp) | ![The other app makes room, a drop falls out of the island and grows into the window](open-after.webp) |
| **Close** | ![The window slides out to the side](close-before.webp) | ![The shape closes over the window and goes back into the island, while the other app takes the room](close-after.webp) |

The before pictures use `33d9936a`. Both were filmed at 60 frames a second in a
private 2560 × 1440 Hyprland 0.57.2 session with its own home folder, opened
and closed through `updates open` and `updates close`.

The same session checked, each ending as asked:

- Software alone, beside one and two other apps, on a floating and a scrolling
  workspace, over a maximized and a full-screen app;
- a bar at the bottom, light and dark, glass on and off;
- opening and closing again after 20 to 350 ms, and both ways round;
- Settings and Software opened, closed and swapped 20 to 300 ms apart;
- closing with the shortcut for the window in use, and leaving the workspace
  while the drop falls;
- the keyboard: Software has it once open, and the app from before gets it
  back.

On a laptop with a 5120 × 2880 screen at 120 Hz, three rounds in the running
desktop, below another app, drew every frame in about 8 ms once the first ones
were out. The first frame came 41 to 47 ms after the shell asked for it, and
188 ms the very first time. Going back it came after 16 to 21 ms.

[`tests/quickshell/island-drop.test.cjs`](../../../tests/quickshell/island-drop.test.cjs)
checks the path into a tile, one window at a time and what Hyprland says and
leaves out. None of this has run on another computer or on two screens at once.
