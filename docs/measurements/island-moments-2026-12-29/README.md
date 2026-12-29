# Seven improvements to the island, 29 December 2026

The first version of what happens now is in
[island-live-2026-12-29](../island-live-2026-12-29/README.md). What each one
does is in [the island's own section](../../shell-states.md#island).

| The volume keys before | After |
| --- | --- |
| ![The volume in a panel under the clock](../island-live-2026-12-29/level.webp) | ![The volume in the clock's own line](level.webp) |

| With a message | With a page open |
| --- | --- |
| ![The volume above a message that stays](notice-level.webp) | ![The brightness between the open island's buttons](level-page.webp) |

| Headphones | Sound output | Charger |
| --- | --- | --- |
| ![WH-1000XM6, 74 %](headphones.webp) | ![Studio Display](output.webp) | ![Charging, 64 %](charger.webp) |

| A reminder in its last hour | When its time has come |
| --- | --- |
| ![A ring and 24 min beside the clock](reminder-ring.webp) | ![Call the garage, with Done and Snooze](reminder.webp) |

| Reply | Through what waits |
| --- | --- |
| ![An answer being written under a message](reply.webp) | ![The second of three messages](pile.webp) |

| A new screenshot |
| --- |
| ![Its picture with Copy text, Edit, Delete and a pin](screenshot.webp) |

## What was checked

[`tests/control-center.py`](../../../tests/control-center.py), parts
`moments`, `lines` and `cards`, drove the running shell with a virtual
pointer, its wheel and typed keys in a private 1440 × 900 Sway session. The
messages, the player, the battery and the sound outputs are test fixtures.
The reminder went through the real helper without its timers.
