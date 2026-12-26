# NixOS installation, 26 December 2026

Each pair shows the earlier screen on the left and the new one on the right.
The old screens use the installer from `2275f839`.

- [English at 1280×800](before-after-en.webp)
- [Dutch at 1024×600](before-after-small-nl.webp)

The rows show what follows Start, the account form, an invalid hostname and
the final review. Start opens Disk directly. The account form lets you type
after **Hostname:**. Enter after password confirmation selects the suggestion.
A trailing hyphen keeps you on the form with an explanation beside the field.

The headless `installer-preview` used the installer's Slint screens, renderer,
controller and fixture data. The interaction tests exercised keyboard entry,
the hostname on returning from Review and confirmation of a revised plan.
These are screen tests. They do not install an ISO or qualify hardware.

The earlier screen shows a 3D rendering of the [NixOS snowflake](https://github.com/NixOS/nixos-artwork/blob/master/logo/nix-snowflake-colours.svg)
by Simon Frankau, Tim Cuthbertson and the NixOS community, licensed under
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The [Arch Linux logo](https://archlinux.org/art/)
belongs to the Arch Linux project and is subject to its [trademark policy](https://terms.archlinux.org/docs/trademark-policy/).
