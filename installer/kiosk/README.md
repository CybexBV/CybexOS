# cybexos-installer

The installation ISO's screen on tty1: one Rust binary that draws with Slint's
software renderer straight to KMS/DRM and reads keyboard, mouse and touch
through libinput, in a logind seat session as the unprivileged
`cybexos-installer` user. It needs no compositor, browser, Qt or GPU userspace.
It owns no installation logic: `../cybexos-installerd` keeps the draft and drives
the one disk-writing worker, `../cybexos-install`. See
[docs/installation.md](../../docs/installation.md) for the behaviour.

The approach follows the Tiaris installer kiosk: native Slint over KMS, a
stateless renderer of bounded status documents, display zoom from the DRM mode,
a text fallback, headless preview renders, and embedded fonts. Unlike that kiosk, this screen takes input, so it uses Slint's
libseat backend through logind rather than direct device access as root.

## Layout

| Path | Role |
|---|---|
| `ui/app.slint` | window, 1280×800 canvas, top bar, screen and sheet routing |
| `ui/screens.slint`, `ui/screens/` | start, base, disk, you, apps, review, installing, done, stop and failure screens |
| `ui/sheets.slint`, `ui/details.slint` | Wi-Fi, keyboard, language, menu, log and USB save, single apps, NVIDIA driver, time zone picker; system check, disks, computer name and every choice |
| `ui/store.slint` | the `Store` global: every property the screens show and every request they make |
| `ui/widgets.slint`, `ui/theme.slint` | controls and brand tokens; `KeyFocus` and `PressArea` keep focus rings to keyboard use |
| `ui/screens/shared.slint` | pieces several screens share: Continue, Back, the words under the line |
| `src/art.rs`, `assets/art/` | the pictures behind the screens and the camera's moves between them; [art/](art/README.md) makes them |
| `src/lang.rs`, `lang/` | the Dutch catalogue for `@tr`, `t` and `tf`; `lang/texts.py` finds what is missing |
| `ui/icons.slint` | generated Tabler icon paths, and `Icons.tabler(name)` for names that arrive as data; the names are in `assets/tabler/icons.json` |
| `src/ui/` | daemon snapshots → `Store`, time zone picker, callbacks, requests → daemon |
| `src/names.rs` | the username and computer-name filter (`[a-z][a-z0-9-]{0,30}`) |
| `src/software.rs` | the Apps step's wording: the beams, what they download, the review |
| `src/zones.rs` | time zone search, live local time and the next clock change from TZif data |
| `src/map.rs` | the dot-matrix world map with day and night shading |
| `src/protocol.rs`, `src/client.rs` | `cybexos.installer-state.v1` messages and the socket client |
| `src/zoom.rs`, `src/main.rs` | display zoom, KMS start-up, restarts and the text fallback |
| `src/motion.rs` | reduced motion: the menu's switch, `QS_REDUCED_MOTION`, and keeping the choice across restarts |
| `src/preview.rs` | `installer-preview`: headless PNG renders of every screen |

## Develop

The pinned Nixpkgs builds this crate (`rust-version` 1.95). Slint needs
Fontconfig, libinput, libxkbcommon, udev and libseat development files:

```sh
nix-shell -p cargo rustc pkg-config fontconfig libinput libxkbcommon udev seatd
cargo test
../cybexos-installerd --dump-static > /tmp/static.json   # PYTHONPATH=../../lifecycle
cargo run --features preview --bin installer-preview -- /tmp/static.json /tmp/renders
cargo run --features preview --bin installer-preview -- /tmp/static.json /tmp/klein 1024x600 0.75 locale=nl_NL.UTF-8 --reduce-motion
```

Dump the static message from a full checkout: the daemon reads the Apps
step's groups from `desktop/software/catalogue.json` (or
`CYBEXOS_INSTALLER_SOFTWARE`). Without it the preview refuses to draw the
Apps renders rather than show an empty step.

Renders use fixture snapshots at a fixed moment (2026-10-23 19:00 UTC), after
every movement has ended; `locale=nl_NL.UTF-8` renders them in Dutch, `--reduce-motion` with the menu's switch on, and a
scenario's name (`11-review`, `15`) only those. Check a changed screen in both languages and at both sizes above: Dutch is
the longer one, and 1024×600 the smallest display the canvas is meant for. The time
zone tests read the host's TZif files (`TZDIR`).

## The look (John's decision, 2026-12-23)

Black, off-white and red. Amber means "this needs you"; the interface has no
blue. One very large line per screen, no boxes on a screen (sheets are the
exception), pill buttons and underlined links. The X stands on every screen
except Base, where the two systems' logos are, and Apps, where the beams are.
Slint has no line height, letter-spacing per line or rounded clipping in its
software renderer: `Heading` places its lines itself, and shapes get their
round corners from their own background.

The words are plain and say what is certain (John's decision, 2026-12-24:
[before and after](../../docs/measurements/installer-2026-12-24/README.md)):

- The large line names the step or its question: **Install Cybex OS.**, **Pick a disk.**, **Erase this disk?**,
  **Installation stopped.** The line above it says what it is about.
- Text a person needs is `Theme.fog` or brighter and at least 15 px on a screen; `Theme.faint` is for a placeholder and
  for words that repeat something.
- A disk is always shown with what tells it from another one: size, model, path and serial number.
- What was found is evidence, never proof: "Nothing on this disk was recognised", not "Empty".
- Only a certain "no" from the service lets a screen say that nothing was written (`disk_touched == Some(false)`).
- A control that can't do anything now is not there: no keyboard or power while something is written, no **Start over** when
  only a restart helps.
- While a request is on its way everything it depends on is locked, and **Back** is the way out.

The pictures are ready-made, because there is no GPU: a thread unpacks, scales
and blends them, so typing never waits. A camera move follows the clock and
drops pictures on a slow computer; under eight a second it changes pictures
without moving. The darkness under the words is part of the picture
(`art::shade`), as Slint's gradients leave a bright line at each stop. With
Reduce motion nothing moves. A question that waits for the person holds still:
nothing repaints until something changes.

Icons are Tabler outline paths, the release the desktop's icon font uses.
`Icon` draws them at Tabler's 1.5-unit line, scaled with the icon size and
never thinner than one physical pixel. To add or change an icon, edit
`assets/tabler/icons.json`, then run `scripts/update-installer-icons` from the
repository root (Python standard library only). It verifies the archive
checksum, rejects paths Slint could not parse (Slint draws nothing for them),
and rewrites `ui/icons.slint` and `assets/tabler/LICENSE`.

## Runtime contract

- Software: the static message carries the catalogue's profiles, their apps
  and what they include besides them (Docker, Steam), each with the absolute
  path of its 128 px icon in the installer package
  (`share/cybexos-installer/software`), or none. The screen loads those PNGs
  once and shows a two-letter monogram where there is no icon; the service
  decides what installs and summarizes it in each snapshot's `software`.
- Socket: `CYBEXOS_INSTALLER_SOCKET`, default `/run/cybexos-installer/control.sock`.
  On every connection the screen sends `{"action":"hello","client":"screen"}`;
  snapshots count the attached screens in `screens`, which automation waits for.
- Confirming: `{"action":"install","review":ID}` repeats the snapshot's `reviewId`, taken when the hold or the first of
  two presses began. `ui/mod.rs` owns both ways (`press_erase`, `confirm_by_presses`); a changed identifier, a sheet, a
  lost service or switching between them ends what was under way. The service refuses any other identifier.
- Passwords: the fields are emptied when the service's `passwordReset` goes up, when an installation starts or ends, and
  when the connection is lost.
- Zoom: `CYBEXOS_INSTALLER_ZOOM` (a number, or `auto`). `auto` fits the canvas
  to the output the screen opened, from 0.625 (800×600) to 3, never to another connected monitor;
  `CYBEXOS_INSTALLER_RESOLUTION` (`WIDTHxHEIGHT`) overrides that size for
  previews. `SLINT_SCALE_FACTOR` wins.
- Pictures: `CYBEXOS_INSTALLER_ART`, the folder with `assets/art`; without it
  the screens work on plain black.
- Keyboard: `XKB_DEFAULT_LAYOUT` and `XKB_DEFAULT_VARIANT`, from `/run/cybexos-installer/keyboard.env`.
  Slint's KMS backend compiles the keymap once, so a layout change restarts the
  screen (exit 0; the unit restarts it).
- Exit 75: no usable display after four attempts; the daemon was asked to put
  the text installer on tty1, and the unit does not restart the screen.
- Any other failure restarts the screen. Three within a minute while tty1 is
  the active VT ask the daemon for the text installer instead (the unit's
  `ExecStopPost`, nix/modules/installer.nix); it refuses while installing.
- The pinned Slint dependencies have a small local patch, `slint-kms.patch`,
  applied to the Nix build's private vendor copy. It draws the software cursor
  in the same partial-rendering pass, damages its old and new bounds, and adds
  XKB-aware held-key repeat (350 ms delay, 33 ms interval), and forwards
  libinput wheel, finger and continuous scroll events. Legacy duplicate axis
  events are ignored. List scrollbars support track clicks and thumb dragging.
  Buttons ignore
  repeated activation keys. A dumb buffer's mapping is cut to its pitch ×
  height rows: drivers round the allocation up to whole pages (64 KiB on
  some), and a 2880×1800 or 1440×900 frame is not a whole number of pages.
  Losing the VT (the recovery shell) exits the screen cleanly instead of
  panicking; the unit restarts it, and it waits for tty1 before drawing the
  service's current state again.
  Touchpads enable tap-to-click and tap-drag as they appear in the kiosk's
  libinput context, including hotplug. Physical clicks keep their defaults;
  mice and touchscreens are unaffected. The installed desktop already enables
  tapping independently. This does not certify a laptop's kernel driver.
  Test the packaged KMS backend through Nix; plain Cargo uses the upstream
  dependencies without this patch.
- KMS software frames render in cached RAM instead of blending in uncached
  display memory. Only physical damage is copied to scanout, including the two
  preceding frames for triple buffering. New buffers or unknown ages receive a
  complete cached frame. This keeps native resolution and firmware graphics
  support. `SLINT_KMS_NO_SHADOW_BUFFER=1` restores direct rendering for controlled
  comparisons; it is not the default. `tests/presentation.rs` exercises the exact
  vendored damage-copy module, including padding, 16/32-bit formats and physical
  coordinates after rotation.
- Sheets disable background keyboard targets; Tab/Shift+Tab stay in the sheet
  and Escape closes it. Controls show focus rings after keyboard input only,
  like the desktop's `FocusModality`: a pointer press focuses a control without
  a ring, and the next key (Tab included) shows where focus is. Text fields
  always show theirs. Snapshot updates keep list models and delegates,
  including focused rows and Wi-Fi credentials; a changed network identity
  clears the Wi-Fi selection instead of transferring a secret.
- Screen-reader semantics: every control has an `accessible-role`, a name
  (`accessible-label`), its state (`accessible-checked`, `-item-selected`,
  `-expanded`, `-value`, `-description` where it helps) and an
  `accessible-action-default` that does what a click does. Disks are radio
  buttons, software profiles checkboxes, switches switches, sheet lists lists
  of selectable items, and the top bar's chips say what they open
  (`tests/interaction.rs` reads them from the item tree). Slint's KMS backend
  has no accessibility bridge (AT-SPI) yet, so on the medium they serve the
  tests and a future bridge; no screen reader hears this screen today.
- Reduced motion: the menu's Reduce motion switch, for this session. It starts
  on when `QS_REDUCED_MOTION` is 1, true, yes or on (the desktop's override);
  `systemd.setenv=QS_REDUCED_MOTION=1` on the kernel command line sets it for
  the unit. The choice is kept in `$XDG_RUNTIME_DIR`, which the seat session
  keeps while a keyboard change restarts the screen; without it, it lasts as
  long as the process.
- Socket writes run on a background writer and cannot stall the UI. Queued
  requests belong to one connection and are discarded after reconnecting.
  Losing the connection clears the typed passwords: nobody knows whether the
  last request arrived.
- A review request, and a choice changed on Review, carries a number the
  service repeats in `reviewRequest`. Until then snapshots neither unlock the
  fields nor show the review; the worker's single-use token never leaves the
  service.
- Diagnostics and USB discovery run independently of draft edits; duplicate
  diagnostics are coalesced and disconnected clients cancel their queries.
- Log scrolling works with arrows, Page Up/Down, Home and End. Updates follow
  new output only while the reader is at the end; scrolling up preserves the
  reading position across automatic refreshes.
- Slint's KMS backend quits on Ctrl+Alt+Backspace/Delete and panics when its
  seat is deactivated (a VT switch); the unit restarts it and the screen resumes
  from the daemon's next snapshot.

## Asset provenance

| Asset | Source | Licence |
|---|---|---|
| `assets/fonts/SpaceGrotesk-{Regular,Medium,Bold}.ttf` | [floriankarsten/space-grotesk](https://github.com/floriankarsten/space-grotesk) `fonts/ttf/static/`, master on 2026-10-23 | SIL OFL 1.1, `assets/fonts/OFL-SpaceGrotesk.txt` |
| `assets/fonts/JetBrainsMono-{Regular,Medium,Bold}.ttf` | [JetBrains/JetBrainsMono](https://github.com/JetBrains/JetBrainsMono) tag v2.304, `fonts/ttf/` | SIL OFL 1.1, `assets/fonts/OFL-JetBrainsMono.txt` |
| `assets/landmask.txt` | Derived from [Natural Earth](https://www.naturalearthdata.com/) 1:110m land (`ne_110m_land.geojson`), sampled at 2° cell centres | Public domain |
| `ui/icons.slint` | Generated from [`@tabler/icons` 3.48.0](https://www.npmjs.com/package/@tabler/icons/v/3.48.0) `tabler-nodes-outline.json`; archive SHA-256 `28447dcf6f0bb2b8d92c59a1b3d30900a180de2e97d7db4d267e6320dc68f449` | MIT, `assets/tabler/LICENSE` |
| `assets/logo.svg`, `assets/symbol.svg` | Copies of `assets/brand/logo/svg/cybexos-logo-on-dark.svg` and `assets/brand/symbol/svg/cybexos-symbol-on-dark.svg` | Repository MIT licence |
| App icons (runtime) | `desktop/software/icons`, from Flathub (see `desktop/software/README.md`) | Their projects' trademarks |

Font SHA-256 at import: SpaceGrotesk-Regular
`5ede28c4425f3fe4830c8f4754b39e9a87a93d0c3baa5e0a9924532aaa8a98bd`, Medium
`3183b7eb0b4241476360e2cd8e527868616cc16d3ce332c4376505989b772b44`, Bold
`7209bbb75fc0f5c546a5f5773b0db74ffc6abf04c2148c1105cace5765a96bdb`;
JetBrainsMono-Regular `a0bf60ef0f83c5ed4d7a75d45838548b1f6873372dfac88f71804491898d138f`,
Medium `31c92d01a8a08528b718a43addf0ad3df0af2ca4b7b3290a452f70f358e14d3d`, Bold
`5590990c82e097397517f275f430af4546e1c45cff408bde4255dad142479dcb`.

## Operating system logos

The installer embeds both logos for offline use. The marks identify the
base systems on the System cards and in the Review picker.

- [NixOS snowflake](https://github.com/NixOS/nixos-artwork/blob/master/logo/nix-snowflake-colours.svg)
  by Simon Frankau, Tim Cuthbertson and the NixOS community, under
  [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
  The SVG omits editor metadata and unused styling.
- [Arch Linux](https://archlinux.org/art/) by the Arch Linux project.
  The blue symbol is extracted from the official SVG without the wordmark.
  The [Arch Linux trademark policy](https://terms.archlinux.org/docs/trademark-policy/) applies.
