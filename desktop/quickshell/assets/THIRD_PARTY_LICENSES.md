# Third-party icon licences

## Simple Icons

The Simple Icons vectors listed in `README.md` are distributed under
[CC0 1.0 Universal](https://github.com/simple-icons/simple-icons/blob/4a79bb55697c85b8bc9f3caa22be747e0277ad4f/LICENSE.md).
CC0 does not waive or license trademark rights in the depicted brands.

## Tabler Icons

MIT License

Copyright (c) 2020-2026 Paweł Kuna

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## Unicode emoji data

`emoji/emoji.tsv` is made from Unicode's emoji-test.txt and CLDR annotations,
under the Unicode License V3 (`emoji/LICENSE`).

## CLI Proxy API Management Center

MIT License

Copyright (c) 2026 Router-For.ME

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## Cybex OS marks

The Cybex OS marks are original project artwork supplied by the project owner
in `cybex_white.zip`. Deployment variants use the supplied X paths with their
original red accent and off-white or white lettering. See `assets/brand/USAGE.md`
and the byte-preserved SVG master.
This code license does not grant rights in other depicted brands.

## Pointer theme previews

`pointers/previews/` holds small PNG renders of six shapes from each pointer
theme in `pointers/catalogue.json`. `scripts/render-pointer-previews` draws them
from the themes' own XCursor files, as packaged in Nixpkgs. Each render keeps
its theme's licence and authors:

| Themes | Upstream | Licence |
| --- | --- | --- |
| Bibata Modern and Original (Classic, Ice, Amber) | [ful1e5/Bibata_Cursor](https://github.com/ful1e5/Bibata_Cursor) | GPL-3.0-only |
| Adwaita | [GNOME/adwaita-icon-theme](https://gitlab.gnome.org/GNOME/adwaita-icon-theme) | CC-BY-SA-3.0 |
| WhiteSur | [vinceliuice/WhiteSur-cursors](https://github.com/vinceliuice/WhiteSur-cursors) | GPL-3.0-only |
| Capitaine, Capitaine White | [keeferrourke/capitaine-cursors](https://github.com/keeferrourke/capitaine-cursors) | LGPL-3.0 |
| Phinger Dark, Phinger Light | [phisch/phinger-cursors](https://github.com/phisch/phinger-cursors) | CC-BY-SA-4.0 |
| Hackneyed | [Enthymeme/hackneyed-x11-cursors](https://gitlab.com/Enthymeme/hackneyed-x11-cursors) | MIT |
| Rosé Pine, Rosé Pine Dawn (BreezeX) | [rose-pine/cursor](https://rosepinetheme.com/) | GPL-3.0 |
| Catppuccin Mocha, Catppuccin Latte | [catppuccin/cursors](https://github.com/catppuccin/cursors) | GPL-2.0 |
| Google Dot Black, Google Dot White | [ful1e5/Google_Cursor](https://github.com/ful1e5/Google_Cursor) | GPL-3.0-or-later |

The themes themselves are not bundled except Bibata and Adwaita, which every
installation already has. The others are downloaded on demand from the NixOS
binary cache, under their own licences.
