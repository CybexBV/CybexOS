# Cybex OS 1.0.69

App updates no longer roll back because of pre-existing desktop log warnings. The post-update desktop check now looks only at entries logged during the check itself (or the full journal after a fresh shell restart), and media playback streams no longer trigger repeated binding-loop warnings as players start, stop or switch.

System updates that bring newer packages alongside a separately updated Omasnap no longer fall back to the release alone.

The Calendar agenda now opens with today cleanly at the top instead of leaving the previous day partly in view, or at the end of the list with today visible when no later events remain.

The Fish terminal prompt is now a single line with right-aligned Git details and a shared silver cursor across terminals, while Kitty keeps its accent borders.

This is a source update with no new ISO. Installation, boot, physical hardware and staged-updater qualification are separate from source tests and package builds.
