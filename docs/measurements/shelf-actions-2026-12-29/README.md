# File actions on the island shelf

| Before | With a picture selected |
| --- | --- |
| ![The shelf with two screenshots](before.webp) | ![A selected JPG with compression, metadata, conversion and ZIP actions](actions.webp) |

After **To WebP**, the new picture is first on the shelf. The original
JPG and the ZIP made earlier are still there.

![The WebP copy and the button to open Downloads](saved.webp)

## What was checked

[The Control Center test](../../../tests/control-center.py) ran Quickshell
in a private 1440 × 900 Sway session with the desktop fonts and Aurora
wallpaper. These are native-size crops. The first picture comes from
`--part moments` before the change. The others come from `--part shelf`.

The test supplied local file addresses to the shelf's drop handler. A
virtual pointer created a ZIP and converted a JPG to WebP. The test read
the ZIP, checked the WebP preview and cleared the shelf without losing the
files. It also tried an unreadable image and cancelled an audio extraction
after closing and reopening the shelf. A stand-in held the encoder open
for cancellation. [The file tests](../../../tests/nixos/test_shelf_actions.py)
use the real encoders.

## First screenshot on a new account

| Before | With the folder ready at sign-in |
| --- | --- |
| ![The clock stays closed](first-before.webp) | ![The first picture appears below the clock](first-after.webp) |

Both private Sway sessions started with no Screenshots folder. After the
clock appeared, the test created the folder if needed and copied the same
JPG into it. These crops show the result about three seconds later.
The [Hyprland VM test](../../../nix/tests/screenshots.nix) uses Print and
Omasnap to check the first capture on the default Island and then switches
to Hug to check its separate preview and editor.
