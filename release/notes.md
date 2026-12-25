# Cybex OS 1.0.90

New system packages now reach your computer every day instead of only with a Cybex OS release: the Linux kernel, drivers and most apps. Each set is first tested with the Cybex OS you run. Your computer prepares it in the background, and you choose when to install it. Prefer less? Settings → Bar & Control Center → Updates → Update system packages also has Every week and With Cybex OS releases.

You can still go back to the previous version after every update. When a new set changes the desktop itself, your computer tries it for one start and returns to the previous version by itself if something doesn't work. A set that turns out to be bad can be withdrawn before you install it.

Computers with an NVIDIA card wait a little longer now and then, because NVIDIA's driver often needs some weeks for a new Linux kernel.

Claude Code and Codex now keep themselves current for each account, without a password or a restart. Every download is checked against its maker's signature first. You can turn it off under Updates in Settings.

New versions of Google Chrome and 1Password no longer wait for a Cybex OS release. With Install app updates automatically, they install by themselves when nothing else changes and no restart is needed. It is off until you turn it on.

Signing in to Claude Code or Codex in the welcome guide now opens in the browser you chose there. While that browser is still being installed, the guide says what it waits for: the download, your confirmation, or a restart on Arch Linux. In a hurry, you can still sign in with the browser you already have.

Ardia comes in Stable and Nightly. Choose one in the welcome guide, or in Software's browser picker. Nightly gets new features and fixes first, with less testing. Both use the same profile, and going back to Stable works once Stable has caught up with your Nightly.

The 1Password app now works with its extension in Ardia, so the extension unlocks with the app. Add the extension yourself with Add to browser….

Ardia keeps saved passwords in the system keyring, and asks for your password or fingerprint before it shows one. On NixOS, new Ardia versions reach your computer without waiting for a Cybex OS release.

The installer has clearer screens, and checks again and again that it erases the disk you chose. If a disk was swapped or changed since you looked at it, the installer stops and leaves it alone. Installing over an earlier system no longer stops now and then because its partitions were still being read. This comes with the next ISO.

This is a source update with no new ISO for download. Installation, boot, physical hardware and staged-updater qualification are separate from source tests and package builds.
