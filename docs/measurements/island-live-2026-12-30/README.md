# The island's calendar opens whole, 30 December 2026

Resting on the clock showed one day first, and the whole schedule took the
calendar icon or a second step. Every way into the island's calendar opens
the full month and schedule now; the one-day view is gone.

| Before, in 1.0.100 | After |
| --- | --- |
| ![One day and a Schedule row](before.webp) | ![The month beside today's schedule](after.webp) |

## What was checked

[`tests/control-center.py --part island`](../../../tests/control-center.py)
drove the running shell with a virtual pointer in a private 1440 × 900 Sway
session, on this change and on 1.0.100 for the before picture. The events
are test fixtures. The hover and the pinned panel now save the very same
picture. The change was also opened live on this desktop with real
calendars, through the development runtime.
