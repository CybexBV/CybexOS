# Cybex OS 1.0.40

The desktop appears much sooner after you type your disk password: in our virtual-machine tests, the bar and wallpaper now show about 12 seconds after Enter instead of about 21. Most of the wait was the desktop looking up the same app icons on disk again and again. It now remembers them, the desktop's own icon folders have an index, and the launcher fills its list just after the desktop has drawn. Restarting the desktop's shell also takes about 2 seconds instead of 10 to 15.

The boot splash now stays on screen, its bar full, until the desktop takes over the screen; a short black pause remains before the bar draws. It used to close before the login screen started, which left text or a black screen for several seconds. If the computer asks for your password at the login screen instead of signing you in by itself, the login screen takes over from the splash.

Signing in no longer waits for the network to start. The network still comes up as usual.

Hyprland no longer opens its own "what's new" window after it updates, or its donation window twice a year. Cybex OS brings Hyprland's changes with its own release notes.

This is a source update with no new ISO. Installation, boot, physical hardware and staged-updater qualification are separate from source tests and package builds.
