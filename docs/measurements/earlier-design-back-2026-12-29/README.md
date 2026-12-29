# The design of 1.0.95 is back (2026-12-29)

The owner took back the look that 1.0.96 brought: the Control Center with
trays, Today, Notes and Music, Ask Cybex as a glass panel, the indicators,
notifications and dialogs, and Settings, Software, Software Update and the
launcher. `after.webp` shows the Control Center, its Network page, a tray
icon's menu and Software Update as they are again. The other look is in the
pictures of commit 54594afc, under `docs/measurements/*-2026-12-28/`.

**Kept from it**, as each mends something that was broken before:

- what lies under a glass panel's rim answers the pointer;
- a tray icon's menu opens, drawn as the older popovers are;
- the menubar no longer shows and hides the app's name while it records;
- a computer without a backlight has no brightness slider;
- Capture and Ask Cybex wait for their window to be compiled.

**What 1.0.96 saved stays readable.** Notes with a colour or a pin open and
keep both in their file, unseen. The Control Center's tiles and Night light's
"sunset" stay in `shell.json` unused, so Night light that was on follows no
sun. "Stay awake for 2 hours" is off.

**To bring a part back**, revert its "Take back" commit. Merging the old
branch again does nothing: its commits are in `main`'s history.
