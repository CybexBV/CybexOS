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
