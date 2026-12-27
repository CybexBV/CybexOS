# Settings and Appearance, 27 December 2026

These are captures of Cybex OS Settings in a private Sway session. Each pair
uses the same window size, desktop fonts and Alpine preset. The crops remove
Sway’s title bar and frame and keep the original pixel scale. The earlier
build is `02991a8f`. The updated desktop is `8541a040`. The captures use
the private shell session and test data set up by
[`tests/settings-pages.py`](../../../tests/settings-pages.py).

| Window and preset | Before | After |
| --- | --- | --- |
| 1120 × 816, Aurora | [![Original dark window](dark-before.png)](dark-before.png) | [![Live preview, Mode, Accent colour and the two groups of options](dark-after.png)](dark-after.png) |
| 960 × 700, Lake | [![Original icon sidebar](light-before.png)](light-before.png) | [![Sidebar with page names and colour icons](light-after.png)](light-after.png) |
| 640 × 620, Lake | [![Original narrow window](compact-before.png)](compact-before.png) | [![Search, All settings, desktop tabs and compact preview](compact-after.png)](compact-after.png) |

The desktop preview follows the wallpaper and bar settings. Network and
audio use the test session’s state. Brightness appears only when a display
reports it. The captures use software rendering and do not assess compositor
blur or physical devices.
