# Your own choice of what stays in the island

| | Before | After |
| --- | --- | --- |
| **Island, with a weather location set** | ![Only the time and date](clock.webp) | ![The time, the date and the weather](weather.webp) |
| **Settings** | ![Bar & Control Center: lanes of widgets that did nothing in the island](page-before.webp) | ![Bar & island: the style first, then a list with a choice for each item](page-after.webp) |

The old page showed the full bar's lanes with every style. In the island they
changed nothing, so a weather widget placed there never showed. The page now
follows the style, and the island has its own list. Each item stays always,
comes up when needed or waits in the open island:

| Choice | Closed island |
| --- | --- |
| Everything on **Always** | ![The bell, the time, the date, the weather, the volume, Wi-Fi, Bluetooth and the battery](everything.webp) |
| The date on **When open** | ![The time and the weather](time.webp) |
| The clock too | ![The Cybex mark and the weather](mark.webp) |

- What is on **Always** keeps its words and never folds into "+2". Only a
  screen too narrow for all of it takes one away.
- An item moves past the clock to its other side, by dragging or with Space and
  the arrow keys.
- A recording, dictation, the camera and the microphone always show.
- **Live information** switched off, or the clock widget's **Date**, becomes the
  first list, so nothing comes back that was turned off.
- Control Center has [a page of its own](control-center.webp), with the widgets
  from plugins on it.

The pictures come from [`tests/control-center.py`](../../../tests/control-center.py)'s
private desktop with made-up weather, battery and network; before is
`b77bf6cf`. `--part beside` clicks through all of the choices, and
`tests/settings-pages.py` changes them on the page.
