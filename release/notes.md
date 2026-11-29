# Cybex OS 1.0.42

The desktop assistant is now called Whiz. His settings, history and shortcuts carry over as they were.

Clicking Whiz right after moving the pointer onto him now opens his box every time. He steps aside only once the pointer has passed him, comes back as soon as it returns, and a press on him never reaches the window underneath. Notifications keep clear of him, his right-click menu opens beside him, and a double click no longer closes the box it just opened.

Each conversation keeps its own unsent words, files and screenshot, so switching between conversations, asking something alongside or dropping a file while Whiz works no longer mixes them up. Try again asks with the same model and settings as the first time, Stop gives the question back without replacing anything typed since, and the steps Whiz took open from a button beside the answer. Settings → Assistant has a new size choice for Whiz.

With approvals left on Always allow, Whiz no longer installs or removes a Flathub app through `cybex apps` on his own: he uses his Flathub tools instead, which ask first and offer Undo. Administrator commands stay refused, also when they are hidden after a comment, a line break or inside another command. Claude Code and Codex also get Cybex OS's up-to-date guide each time you log in, so their advice matches this release.

The Cybex logo on the boot screen glitches more often while the computer starts: every 4 to 6 seconds instead of every 7 to 12.

This is a source update with no new ISO. Installation, boot, physical hardware and staged-updater qualification are separate from source tests and package builds.
