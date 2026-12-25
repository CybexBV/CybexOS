# The installer's screens, 24 December 2026

John chose to stay on NixOS and to keep the installer screen that was improved for the Fedora trial. These sheets show it
in Cybex OS's own installer, with the steps the trial had left out: Base, Apps, the graphics driver and going online first.

`installer-preview` ([installer/kiosk](../../../installer/kiosk/README.md#develop)) drew them with the real controller,
screens and software renderer, from fixture snapshots. "Before" is `6da0bbbc`.

| Sheet | What it shows |
|---|---|
| [English, 1280×800](before-after-en.webp) | Before on the left, after on the right |
| [Dutch, 1024×600](before-after-small-nl.webp) | The same. The canvas used to be drawn at 0.8 and lost its edges on this display; it is 0.75 now |
| [Other moments, English](states-en.webp) | After only, from left to right |

The rows of the first two sheets: Start, Base, Disk, You, Apps, Review, installing, installed, and a download that kept
failing.

The third sheet:

1. Checking, no time zone found, the medium comes over the network
2. Graphics no driver supports, no usable disk, reading the disks
3. The chosen disk changed, every disk, two different passwords
4. The plan is being checked, on battery and over the network, without encryption
5. Every choice, the NVIDIA driver, the look before anything is erased
6. A named step after the packages, Secure Boot, stopped before writing
7. Failed and released, unknown result, another installation still running

## What the pictures don't show

They come from fixtures. No ISO was built for this change, and nothing here was installed: not on a disk, a display driver
or a real network start. What was tested is in `installer/kiosk/tests`, `tests/nixos/test_installer.py` and
`tests/nixos/test_installer_daemon.py`; `nix/tests/installer-disk.nix` runs the disk commands on virtual USB disks. The release check installs from a plan, without this screen. Installing through the
screen itself is `scripts/qualify-installations --interactive` on a built ISO, with its new places for the pointer.
