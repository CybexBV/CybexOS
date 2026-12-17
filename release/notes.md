# Cybex OS 1.0.70

Omarchy plugins written for the newer Omarchy shell work in more cases. Cybex OS now offers its animation timing (which follows Settings → Appearance → Reduce motion), the bar thickness panels use to line up with the bar, lazily built panel contents, translations, and a set of newer interface pieces. Plugins such as Solfa that stopped with "duration is not a function" load again.

A plugin that still needs something Cybex OS does not have yet now says so in one line, in Settings → Plugins and in `cybex plugin list`, instead of failing quietly. `cybex plugin list` also shows removed plugins whose settings are kept, and `cybex plugin remove` lists programs the plugin started that are still running and can stop them.

Opening a special workspace, such as a scratchpad, no longer stops the workspace bar from updating.

This is a source update with no new ISO. Installation, boot, physical hardware and staged-updater qualification are separate from source tests and package builds.
