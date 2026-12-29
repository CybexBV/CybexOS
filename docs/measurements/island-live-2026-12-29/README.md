# What happens now in the island, 29 December 2026

The same desktop in every picture: a song plays. What is new has a switch
of its own under **Settings → Bar & Control Center → Island**.

| A message | The volume keys |
| --- | --- |
| ![A message under the clock](notice.webp) | ![The volume in the same place](level.webp) |

| Unread, and a low battery | The shelf |
| --- | --- |
| ![A bell with a count and a battery at 12 %](busy.webp) | ![Two screenshots on the shelf](shelf.webp) |

## The open island's edge and calendar

| Before, in 1.0.99 | After |
| --- | --- |
| ![A pin under the clock, and names cut short](calendar-before.webp) | ![No pin, and the names start at the edge](calendar-after.webp) |
| ![A line up through the round shoulder](shoulder-before.webp) | ![A shoulder without a line](shoulder-after.webp) |

Music shows nothing beside the clock. Resting on the clock or clicking it
opens the full player while something plays, in place of a smaller one.

| Before, in 1.0.99 | After |
| --- | --- |
| ![A small player](../clock-island-2026-12-29/player.webp) | ![The full player](player.webp) |

The calendar's icon goes straight to the full schedule. It opened the short
view first, which the clock still does.

| The calendar's icon |
| --- |
| ![The month beside today's schedule](schedule.webp) |

The shoulders are of the closed island at 1.5x, enlarged and lightened.
The body and its two shoulders were separate pieces whose edges met
halfway a pixel; they are one shape now. No line shows at 1x, 1.25x,
1.5x or 2x, solid or glass.

## What was checked

[`tests/control-center.py --part moments`](../../../tests/control-center.py)
drove the running shell with a virtual pointer in a private 1440 × 900 Sway
session. The message, player and battery are test fixtures.

Dragging files in and out needs the desktop portal, which this test does
not start; it was driven by a virtual pointer in the same private session
with the portal running.
