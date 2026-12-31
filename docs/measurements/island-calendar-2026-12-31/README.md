# The calendar in the Island

The same made-up events on the morning of 31 December, in a private
1440 × 900 Sway session. Each image shows the top centre of the screen. The
clock in the menubar is the machine's own; the calendar's time is fixed at 08:29.

| Before | After |
| --- | --- |
| ![Three all-day events fill the schedule and every date has dots](before.webp) | ![All-day events are chips, today fits, and only special dates have a dot](after.webp) |

The **New event** button was missing before: the row it sits in showed only while
the button did, and the button only while the row did.

Turning the month starts on its first date. The ring and the name above the
schedule follow the day you read.

| January | Light |
| --- | --- |
| ![January with the first chosen](january.webp) | ![The same morning in the light theme](light.webp) |

`tests/control-center.py --part calendar` draws these and checks them with real
clicks and the wheel: the countdown, the line at now, scrolling to tomorrow and
back, opening something long, **New event** and **Join**.
