# Workspaces in the island, their tools in Control Center

| | Before | After |
| --- | --- | --- |
| **Hover** | ![Icons only beside the clock](hover-before.webp) | ![Five workspaces at the far left, the shelf and the bell right of the clock](hover-after.webp) |
| **Control Center** | ![Eight tiles and a More tools row](control-before.webp) | ![Tiled, Scrolling and Floating side by side, seven tiles and six shortcuts](control-after.webp) |
| **Workspaces and tools** | ![A page of its own, with the workspaces, a layout icon and eleven tools](tools-before.webp) | Gone: everything on it is in one of the two above |

The before pictures use `b7b742cb`. Both come from
[`tests/control-center.py`](../../../tests/control-center.py)'s private desktop,
1440 × 900 at a scale of 1.5, with made-up music, network and readings.

Where each part went:

| Was in Workspaces and tools | Is now |
| --- | --- |
| Workspaces | At the far left of the header: at most five, those in use first |
| The icon that stepped through the layouts | **Windows on workspace N** in Control Center, with all three to choose from. It left the full bar too |
| Search, Window overview, Ask Cybex, Notes, Reminders, Weather | Under Control Center's tiles |
| Copy text, Screenshot, Game mode, Night light | Control Center's tiles |
| Updates | The update icon in the header and the notice in Control Center, when there is one |
| Tray apps and personal widgets | A line above Control Center's foot, when there are any |

Focus, Stay awake and Record are in the header, so Control Center no longer
repeats them. Tiles you chose yourself in Settings stay as they are.

`tests/control-center.py --part spaces` clicks through all of it, `--part narrow`
does the same on a screen of 620 pixels, where the header takes two rows. It also
found three older problems, fixed here:

- Control Center stayed 21 pixels off centre after you had opened Weather or
  Reminders from it.
- With the island, tray apps that started before the page was first opened found
  no tray.
- A workspace above the fifth lost its number while all its windows were
  minimized.
