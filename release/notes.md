# Cybex OS 1.0.57

Creating or editing a calendar event now uses inline date and time pickers instead of raw text fields. Clicking a start or end date opens a compact month calendar with Today and Tomorrow shortcuts, clicking a time opens 15-minute slots with quick steppers and optional direct typing, and duration presets (15 min, 30 min, 45 min, 1 h, 2 h) set the end time in one click while keeping your chosen duration when you move the start date or time.

Opening the calendar popover is now much faster. The schedule and time picker only build visible rows, event details and the editor load on demand, reopening the calendar skips rebuilding the panel, and clicking days that already have events scrolls straight to them without rebuilding the list.

This is a source update with no new ISO. Installation, boot, physical hardware and staged-updater qualification are separate from source tests and package builds.
