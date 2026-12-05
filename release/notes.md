# Cybex OS 1.0.52

Chrome now plays video on the graphics chip instead of the processor. YouTube, streaming sites and video calls use less power and run cooler, which matters most on a laptop. Intel PCs get the video driver this needs.

What you copy stays pasteable after you close the app you copied it from. On Wayland the app itself holds the clipboard, so quitting it used to leave nothing to paste. Your last copy now comes back once, after the app has quit. A copy a password manager marks as secret, or one made in a password manager, is never put back, and neither is a clipboard an app cleared on purpose while it was still running.

The desktop stays quick when memory runs short. Apps now start in their own memory group, so they are the ones moved to swap, while Hyprland and the menu bar stay in memory. Apps you open from the bar or the launcher also keep running when the desktop shell restarts. This changes how you log in behind the scenes, so the update asks for one restart to finish.

With Steam turned on, Windows games running through Proton can use the kernel's faster synchronisation (ntsync), and the shader caches grow to 4 GB, so games stutter less while they compile shaders.

This is a source update with no new ISO. Installation, boot, physical hardware and staged-updater qualification are separate from source tests and package builds.
