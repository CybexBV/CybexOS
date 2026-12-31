# Island screens

These screenshots show Quickshell in a private 1440 × 900 Sway session.
The left column uses commit `84ed6ed3`. Both versions use sample files,
events, notes and devices. The live clock and system readings vary between
runs. The new message in the right column accepts a reply.

| Screen | Before | After |
| --- | --- | --- |
| Control Center | ![Control Center before](control-before.webp) | ![Control Center after](control-after.webp) |
| Calendar | ![Calendar before](calendar-before.webp) | ![Calendar after](calendar-after.webp) |
| Notifications | ![Notifications before](notifications-before.webp) | ![Notifications after](notifications-after.webp) |
| Shelf | ![Shelf before](shelf-before.webp) | ![Shelf after](shelf-after.webp) |
| Notes | ![Notes before](notes-before.webp) | ![Notes after](notes-after.webp) |
| Reminders | ![Reminders before](reminders-before.webp) | ![Reminders after](reminders-after.webp) |
| Wi-Fi | ![Wi-Fi before](wifi-before.webp) | ![Wi-Fi after](wifi-after.webp) |
| Bluetooth | ![Bluetooth before](bluetooth-before.webp) | ![Bluetooth after](bluetooth-after.webp) |
| Sound | ![Sound before](sound-before.webp) | ![Sound after](sound-after.webp) |
| Battery | ![Battery before](battery-before.webp) | ![Battery after](battery-after.webp) |
| Power | ![Power before](power-before.webp) | ![Power after](power-after.webp) |

## Display and Activity

The brightness arrow opens Display. The readings open Activity, which
pairs short histories with the busiest apps. Both pages have a back arrow.

| Display | Activity |
| --- | --- |
| ![Brightness, night light and warmth](display.webp) | ![System readings and the busiest processes](activity.webp) |

The desktop tests in `tests/control-center.py` exercise the wide and narrow
layouts. Use `--part details`, `--part screens`, `--part spaces`, `--part narrow`,
`--part calendar` or `--part shelf` with `--screenshots DIR` to capture a page.
