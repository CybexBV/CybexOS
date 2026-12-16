# Cybex OS 1.0.68

You can now let Claude Code and Codex update in the background. In Software Update, turn on automatic preparation and “Update Claude Code and Codex automatically”. Only verified upgrades to these tools can install on their own. If anything else changes or a restart is needed, you still get to review the update.

App updates skip a second firmware scan. Background preparation reuses recent version checks, and Claude Code’s two signed manifests are checked in parallel.

An expired Chrome notification icon no longer causes Software Update to roll back a working desktop. If an app update does roll back, Software Update pauses that same combination of versions until something changes. The build log now includes details from the failed desktop check.

App updates no longer roll back because of pre-existing desktop log warnings. The post-update desktop check now inspects only warnings logged during the check itself (or from a freshly restarted shell), and media playback streams no longer trigger repeated binding-loop warnings when players start, stop or switch.

This is a source update with no new ISO. Installation, boot, physical hardware and staged-updater qualification are separate from source tests and package builds.
