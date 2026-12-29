# Cybex OS identity

Write **Cybex OS** in interface text and documentation. Repository and machine
identifiers use `CybexOS` / `cybexos`, environment variables use `CYBEXOS_`, and
the user command is `cybex`.

Use `logo/svg/cybexos-logo-on-dark.svg` for the installer, welcome, lock and
about screens. Use the light variant on white backgrounds. Preserve the
wordmark's aspect ratio. For small menubar, assistant and application icons,
use the X from `symbol/svg/` rather than squeezing the whole wordmark.

| Role | Colour |
| --- | --- |
| Logo accent, matching the supplied SVG | Red `#DC1E37` |
| Primary accent, selected items, focus and progress | Off-white `#F3F2EC`; near black `#161618` on light backgrounds |
| Backgrounds | Near black `#0B0B0D`; paper `#F7F6F2` |
| Text on filled controls | Near black `#0B0B0D`; white on near black |
| Needs you | Amber `#F2C14E` |

Since 2026-12-29 the interface is black and white like the installer (owner's
decision, docs/branding.md); blue was the primary accent before. The attached
master and coloured deployment copies retain the original red logo accent,
independent of the interface accent. Do not distort the paths or replace the
outlined lettering with a typed approximation. Desktop wallpaper palettes and
semantic warning, error and success colours remain independently configurable.
