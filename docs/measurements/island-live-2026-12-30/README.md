# The island's calendar opens whole, 30 December 2026

Resting on the clock showed one day first, and the whole schedule took the
calendar icon or a second step. Every way into the island's calendar opens
the full month and schedule now; the one-day view is gone.

| Before, in 1.0.100 | After |
| --- | --- |
| ![One day and a Schedule row](before.webp) | ![The month beside today's schedule](after.webp) |

## The line under the header

The 1 px line between the header's icons and every page — the player, the
calendar and the rest — is gone; the page and the header read as one
surface. Enlarged to twice the size beside the player:

| Before | After |
| --- | --- |
| ![A line under the header](line-before.webp) | ![No line](line-after.webp) |

## What was checked

[`tests/control-center.py --part island`](../../../tests/control-center.py)
drove the running shell with a virtual pointer in a private 1440 × 900 Sway
session, on this change and on 1.0.100 for the before picture. The events
are test fixtures. The hover and the pinned panel now save the very same
picture. The change was also opened live on this desktop with real
calendars, through the development runtime.

For the line, the same session's player picture was compared pixel by
pixel on both sides of the change: one row differed, the line's own
(`srgb(42,44,49)` at the page's first row before, the page colour after).
