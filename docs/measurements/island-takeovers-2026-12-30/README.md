# One action at a time in the Dynamic Island

| Before | After |
| --- | --- |
| ![Update ready beside the clock](ready-before.webp) | ![The update icon beside the clock](ready-after.webp) |
| ![Status icons flank the meter](volume-before.webp) | ![Volume and percentage only](volume-after.webp) |
| ![The device shares a row with other status icons](device-before.webp) | ![Headphones and their battery level](device-after.webp) |
| ![The clock and status row above a message](notice-before.webp) | ![The message fills the island](notice-after.webp) |
| ![Volume and a message at once](overlap-before.webp) | ![The meter borrows the island while the message waits](overlap-after.webp) |
| ![The clock and message at the bottom edge](bottom-before.webp) | ![The message alone at the bottom edge](bottom-after.webp) |

The message returns after the last volume key press. Its timer pauses while
the meter is visible. An inline reply keeps the keyboard and the draft.

These are native-size crops from private 1440 × 900 Sway sessions using the
[Control Center test](../../../tests/control-center.py) and the Aurora wallpaper.
The update, low battery, device and message are fixtures. The comparisons use
`d69cdeb8` and `b37bee78`.
