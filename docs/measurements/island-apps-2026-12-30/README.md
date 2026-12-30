# Settings and Software in the Dynamic Island

| Before | After |
| --- | --- |
| ![Settings with the Alpine lake wallpaper](settings-before.webp) | ![Settings with the wallpaper link, mode choices, glass and motion switches](settings-after.webp) |
| ![Prepared system and Flathub updates](software-before.webp) | ![Updates with the Island tabs, actions and fixed footer](software-after.webp) |

## Following an update

The clock shows a download percentage when the updater knows the total.
While a build is running it names the current step. Closing Software
leaves the step in sight until the work ends. Turning off **Live information**
keeps the usual clock and date.

![Software and the Island showing the same download](progress.webp)

![The Island during compilation with Software closed](closed.webp)

## How to reproduce

These are private Sway desktops with test data. The Settings and progress
pictures include Sway's title bar. The software renderer gives the update
picture square corners. The last picture is cropped to the clock.

- Set `CYBEXOS_SETTINGS_SCREENSHOTS` and run [settings-pages.py](../../../tests/settings-pages.py).
  The picture is taken after applying the Alpine lake wallpaper alone.
- Run [software-app.py](../../../tests/software-app.py) with `--screenshots DIR`
  for the combined Updates tab in dark mode.
- Run [update-flow.py](../../../tests/update-flow.py) with `--screenshots DIR`
  for the progress and closed window pictures.

The before pictures use `79001c9b` with the same screenshot point added
to the Settings test.
