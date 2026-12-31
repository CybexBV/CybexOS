# Weather in the Island

The same winter morning in Erica, with a fixed Open-Meteo response in a
private 1440 × 900 Sway session. Each image shows the top centre of the screen.

| Before | After |
| --- | --- |
| ![Current conditions and six tiles beside the forecast](before.webp) | ![The rain chance falls below 30% by noon](after.webp) |

Hover over an hour to preview it. Click to keep it selected. Choose a day to
see it in three-hour steps. Choose **Today** or press Escape to return to now.

![Monday at noon shows −2°. The clock still shows 6° in Erica.](monday.webp)

`tests/control-center.py --part weather` checks the displayed readings,
including the minus and degree signs, with the real Island and forecast page.
The images show the fixture data for comparison.

## Hovering over the clock

The top strip shows the calendar and the bottom strip shows the player.
Clicking the weather icon in either preview opens the forecast and keeps
it open when the pointer leaves.

| Before | After |
| --- | --- |
| ![Weather disappears in both previews](hover-before.webp) | ![The rain icon and 6° stay next to the clock](hover-after.webp) |

## Choosing a city

The [previous prompt](city-before.webp) sent you to Settings. In the Island,
click the cloud and start typing. The field has focus as soon as it opens.

![Weather opens with an empty city field](city-setup.png)

Click a result or use the arrow keys and Enter. Only a choice saves the
location. Escape leaves it unset. These captures use the headless shell
and two test results for Erica.

![Erica in Drenthe and Erica in Victoria shown with their countries](city-results.png)
