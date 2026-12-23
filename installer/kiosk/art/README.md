# The installer's pictures

The installer draws without a GPU, so its X is not drawn while it runs: these scenes make the pictures ahead of
time, and `../src/art.rs` plays them. The results are in `../assets/art`, `../assets/beam.png` and
`../assets/fonts/CybexCount-Bold.ttf`.

| File | What it makes |
|---|---|
| `x.py` | the X, designed by Astra 6.3 for John's redesign of December 2026: fifty rows of curved glass in a titanium frame, one red arm (Blender 5, Cycles). Each row is two percent of an installation |
| `shots.py` | the X from every step's viewpoint, and the camera's moves between them, from one table of poses |
| `base.py` | NixOS's and Arch Linux's logos on the same stage. Their front faces keep the official outline and colours |
| `rows.py` | `rows.png`: between which rows each pixel turns from dark to lit |
| `beam.py` | the light behind a chosen group of apps |
| `digits.py` | Space Grotesk's own evenly spaced figures as a font of their own, for the package count |
| `render-all.sh`, `render.sh`, `convert.sh` | render everything on The Beast, and make the final files |

`mark.svg` is the X of the Cybex logo. The NixOS logo is by the NixOS project (CC BY 4.0); the Arch Linux name and
logo are trademarks of Levente Polyak, used here to name the base system people choose. Space Grotesk's licence is in
`../assets/fonts/OFL-SpaceGrotesk.txt`.
