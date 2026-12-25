# Cybex OS 1.0.91

If the system you're using is missing from the boot menu, Cybex OS adds it before installing an update so you can still go back.

If installation stops before the new version starts, you can try again. If your computer went back to the previous version, Software Update explains what happened and lets you choose Allow once more.

Software Update now names a package from your own NixOS configuration when it needs to be built on your computer. It also stops offering updates for copies of apps you manage yourself.

If new system packages can't be prepared, Software Update checks again so it doesn't keep offering the same update. It can still prepare app updates on their own.

This is a source update with no new ISO for download. Installation, boot, physical hardware and staged-updater qualification are separate from source tests and package builds.
