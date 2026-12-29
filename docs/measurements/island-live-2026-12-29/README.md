# What happens now in the island, 29 December 2026

The same desktop in every picture: a song plays. What is new has a switch
of its own under **Settings → Bar & Control Center → Island**.

| Before, in 1.0.99 | After |
| --- | --- |
| ![Clock and date](../clock-island-2026-12-29/clock.webp) | ![The cover and the time left beside the clock](music.webp) |

| A message | The volume keys |
| --- | --- |
| ![A message under the clock](notice.webp) | ![The volume in the same place](level.webp) |

| Unread, and a low battery | A question from Claude Code |
| --- | --- |
| ![A bell with a count and a battery at 12 %](busy.webp) | ![A command with Allow and Don't allow](ask.webp) |

| A choice | Everything that goes on |
| --- | --- |
| ![Two databases to choose from](question.webp) | ![Codex and Claude Code sessions, and the music](activity.webp) |

| The shelf |
| --- |
| ![Two screenshots on the shelf](shelf.webp) |

## The open island's edge and calendar

| Before, in 1.0.99 | After |
| --- | --- |
| ![A pin under the clock, and names cut short](calendar-before.webp) | ![No pin, and the names start at the edge](calendar-after.webp) |
| ![A line up through the round shoulder](shoulder-before.webp) | ![A shoulder without a line](shoulder-after.webp) |

The shoulders are of the closed island at 1.5x, enlarged and lightened.
The body and its two shoulders were separate pieces whose edges met
halfway a pixel; they are one shape now. No line shows at 1x, 1.25x,
1.5x or 2x, solid or glass.

## What was checked

[`tests/control-center.py --part moments`](../../../tests/control-center.py)
drove the running shell with a virtual pointer in a private 1440 × 900 Sway
session. The questions came through the real program that Claude Code and
Codex start, and the clicks came back to it as their answers. The message,
player and battery are test fixtures.

Sway has neither Hyprland's rules for a workspace nor its window list, so
the room beside the island was checked on a real desktop: a 5120 × 2880
screen at 2x with Hyprland 0.57.2. There, Chrome's full tab strip kept its
room, and so did a terminal. Dragging files in and out needs the desktop
portal, which this test does not start; it was driven by a virtual pointer
in the same private session with the portal running.
