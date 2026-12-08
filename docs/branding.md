# Cybex OS branding

The NerdOS rename is reverted. Interface text says **Cybex OS**. Repository,
NixOS module/input, Python package, service, path and protocol identifiers use
`cybexos`; the environment prefix is `CYBEXOS_` and the user command is `cybex`.
The upstream repository and release identity are `CybexBV/CybexOS` (`REPO` in
`lifecycle/cybexos/trust.py`); its GitHub releases are the update channels.
Development moved to `CybexHQ/CybexOS` from `DigitalPals/CybexOS` on
2026-10-29 (the earlier history stays there) and to the `CybexBV`
organization in November 2026. GitHub redirects the old name; machines
installed from it keep `CybexHQ/CybexOS` in their flake until their next
Cybex OS update writes the new name (`FORMER_REPOS`). Updaters before 1.0.32
look for releases under the old name, so the CybexHQ account stays, with no
repository called CybexOS, until no machine runs one of them.

The owner-supplied `cybex_white.svg` is preserved byte-for-byte under
`assets/brand/source/`. Deployment variants use its outlined wordmark with
the original red `#DC1E37`; small icons use the two X paths from that same
drawing. The installer, desktop, assistant, fastfetch,
application icons and favicons share these assets. `scripts/export-brand.py`
regenerates them and their SHA-256 manifest using Pillow and librsvg from the
locked Nixpkgs.

Plymouth is packaged and selected by the shared NixOS installation module for
the ISO and installed system. Its wordmark is 189×44 (378×88 at double
density), approximately 66% of the 286-pixel password field width and retaining
the source aspect ratio. Password masking, callback, display recentering and boot
progress behavior are preserved. Selected items in menus and controls are blue;
the boot splash's progress bar is a 220×4 hairline on a dark `#1E2025` track,
filled in warm white `#F3F2EC` with a brand-red `#DC1E37` leading tip that
echoes the wordmark's X.
Installed systems show the progress bar only after a disk unlock. The
installation medium's variant, `cybexos-installer`, is the same script and
pictures with one line prepended (`nix/packages/plymouth.nix`). It shows the bar
from its first frame, where the passphrase field would be
([installation](installation.md)).

While a system boots, the splash's logo—and its loading bar whenever shown—glitch
in sync now and then, like a corrupted video signal: slices tear sideways, red
and blue ghosts split apart, scanlines show and a few blocks flash, for under
half a second. The first burst comes a second or two in, the next ones 4 to 6
seconds apart, sometimes with a single-frame flicker between them. The six logo
frames (`desktop/plymouth/glitch-*.png`, 239×44, about 55 KB together) and the
bar's matching 268×12 track/block frames and split fill slices
(`desktop/plymouth/bar-glitch*.png`, `progress_bar_*.png`, `progress_tip*.png`,
about 4 KB together) are drawn by `scripts/export-brand.py` in the brand red
and the interface blue, with a method adapted from DanielTallon/nix-packages'
NixOS "chase" splash (MIT, `desktop/plymouth/THIRD_PARTY_LICENSES.md`; its
NixOS logo and its chasing light are not used). The logo frames are exactly as
tall as the logo, and the bar never draws while the passphrase field is shown,
so nothing is ever drawn between the logo and the passphrase field. Shutdown
and restart keep the splash still, and both logo and bar settle to plain
pictures for good when the desktop or the installer takes the screen over, so
the frame Plymouth leaves on screen then is never a glitch. Together the
glitching bands remain well under the 341×256 area (on a 1024×768 screen) that
WCAG 2.3.1 lets flash freely.

The boot menus share that wordmark and keep its centre 38% from the top, where
Plymouth draws it too, so the logo does not move from menu to splash. Both
use a black background, as firmware logo screens do: GRUB's plain terminal,
shown while a hidden menu loads the system, cannot use any other colour.
`desktop/boot/theme.py` builds the GRUB theme at Nix build time for both the ISO
and installed systems: a card of Space Grotesk entries (GRUB's 1-bit PF2 fonts,
one fixed size) with Tabler 3.48.0 icons (`desktop/boot/icons.json`, refreshed
by `scripts/update-installer-icons`) and a tinted blue selection. Headings, key
hints and notices are static, so they are pre-rendered with anti-aliasing in
Space Grotesk and JetBrains Mono. GRUB sizes a list from its theme, so each
list comes in row variants that the menus choose. The ISOLINUX screen for a
legacy BIOS start is the same build's 800×600 notice.

The login screen carries on from the splash. It is an SDDM theme for its
Qt 6 greeter (`desktop/sddm`, packaged by `nix/packages/sddm-theme.nix` and
chosen in `nix/modules/desktop.nix`): black, the brand's wordmark
(`logo/svg/cybexos-logo-on-dark.svg`) at the splash's size with its centre
38% from the top, and 40 pixels under it a password field like the lock
screen's, 286 pixels wide. Its outline turns blue while SDDM checks the
password and red when it is refused, with "Wrong password. Try again." below.
Under the field is the name of the account that logs in, the last one used;
with more than one account, clicking it (or Tab and Enter) opens a list to
choose another. A Caps Lock warning and PAM's own messages (a locked account)
show there too. The time is bottom left; Restart and Shut down, when SDDM
allows them, bottom right, with Tabler icons. Text is Space Grotesk and
JetBrains Mono, and Dutch when the system language is (the shell's rule,
[shell translations](shell-translations.md)). Every login starts the Cybex OS
session, so there is no session picker. Weston, the compositor SDDM draws
in, doesn't scale high-density screens, so the theme scales itself by
Plymouth's rule and the logo keeps its size from splash to login screen.
SDDM's Wayland greeter never reports Caps Lock, so the theme also tells it
from the letters typed: a capital without Shift. The theme changes nothing
about logging in: automatic login after a disk unlock never shows it.
`checks.x86_64-linux.login-screen` loads it in SDDM's own greeter, in each
state it shows, and `checks.x86_64-linux.splash-handoff` logs in through it
in a VM.

### From the splash to the desktop

On a boot that signs in by itself, the splash's last frame stays on screen
until Hyprland takes the screen over (`nix/modules/desktop.nix`; the session's
first command, `cybexos-session-start`, then lets the splash go). The shell
needs seconds more to load: 2.3 s on a normal boot and 4.6 s on the first boot
after an update, measured on a laptop with 1.0.45, when the screen used to stay
black all that time. Now, as Hyprland draws its first frame, `autostart.lua`
starts the early wallpaper (`desktop/hypr/early_wallpaper.lua`): `swaybg`,
from Nixpkgs, showing on every output the wallpaper the system theme last
exported (`~/.local/state/cybexos/theme/tokens.json`, `wallpaper`), scaled to
fill it as the shell does, over the theme's base colour. Its picture fades in
within a fraction of a second; until then the screen is black, like the
splash's own background. Hyprland's zoom of each new display from twice its
size is off, so the wallpaper never shrinks into place. When there is no
picture the shell would draw (no tokens yet on a new account, a missing file,
a video or another kind of file) it shows the base colour alone, which is also
what the shell's wallpaper falls back to.

The shell's wallpaper windows draw nothing over the early wallpaper until
their own picture is ready, so no flat frame flashes over the same picture.
Once every output's window has a frame with its picture on screen, the shell
stops the early wallpaper (`Common/EarlyWallpaper.qml`). The menubar then fades
in with the desktop, settling the last few pixels from its screen edge; under
Reduce motion it is a short fade alone. A shell restarted later in the session
finds no early wallpaper and starts as it always did, with the menubar there
at once; a configuration reload never starts a second one. In safe mode the
shell never stops it, so the wallpaper stays behind the recovery bar. A lock
screen that comes up at login covers it like any other wallpaper; the shell
stops it once its own wallpaper can draw. Without `swaybg`, or a runtime
directory to say it runs in, nothing changes from before: black until the
shell's wallpaper.

<a id="wiz-in-the-terminal-not-on-the-password-screens"></a>

### Whiz in the terminal, not on the password screens

Whiz, the assistant's character (docs/assistant.md), appears in the terminal
as a still picture of a pose: `scripts/export-wiz` writes each pose at rest to
`assets/wiz/<pose>.svg`, and the desktop package renders the ones it needs
with librsvg at build time: idle for the terminal, and finished, needs-input
and sorry for the assistant's notifications (thinking is rendered too, though
no notification uses it today). He never speaks, and the
boot logo stays the Cybex mark. The stills keep his glows (blurred eyes, the
star and its halo, gradients), and librsvg 2.63 draws them as Chromium does
(compared for every pose on 2026-11-26) but for one thing: it cuts off the
glow of a turned shape, at 45 degrees all but a strip. So `WizRig.stillSVG`
draws every glowing shape unturned, its turn carried into its points
(`tests/quickshell/wiz-stills.test.cjs`).

- **Terminal.** Typing a plain `fastfetch` at fish's prompt in kitty shows Whiz
  (`idle`, his hands at rest and the star on his hat dim, 9 rows high) through
  kitty's graphics protocol. The default
  fastfetch config's logo is `$CYBEXOS_FASTFETCH_LOGO`, else the braille
  logo; fish's `fastfetch` function sets it only when the config names it,
  the shell runs in kitty itself, fastfetch writes to the terminal, there are
  no arguments and `NO_COLOR` is unset. Where fastfetch cannot draw a picture
  it would print the file as text, so other terminals, tmux, ssh, pipes and
  `command fastfetch` keep the braille logo.
- **Disk unlock and lock screen.** Neither shows Whiz (removed in November
  2026). Plymouth's passphrase field sits 40 pixels under the logo, and
  hyprlock shows the clock, the date and the centred password field.
  hyprlock takes every size as the display's own pixels and never applies
  Hyprland's scale, so `cybexos-runtime` scales the layout when the session
  locks (`scripts/hyprlock-scale.py`): at scale 2 the field is 600 pixels
  wide, as the rest of the desktop is doubled. With displays at different
  scales, each display gets its own copy of the clock, date and field; one
  plugged in while the lock is up shows only the background until the next
  lock. A person's own `~/.config/cybexos/hypr/hyprlock.conf` is not scaled.

`checks.x86_64-linux.plymouth-unlock` unlocks a LUKS volume in a real
systemd initrd through the packaged theme with a wrong and then the right
passphrase, and shows it at double scale, checking that nothing is drawn
between the logo and the field; `checks.x86_64-linux.lock-terminal` locks a
signed-in desktop with both lock screens, checks that no picture is beside
the field, locks once more at scale 2 and measures the field, and runs
fastfetch in kitty. Both take screenshots for review;
they are VM qualification, not of physical displays.

### The Control Center button and the prompt icon

The Control Center button ends the bar's right column by default; moved to
the left section, its drawer opens on that side instead. Settings ->
Bar & Control Center -> Control Center -> Button icon chooses its icon: the
Cybex OS mark (the default), the operating system's logo (NixOS), or any
Nerd Font icon, searched by name in `desktop/quickshell/assets/nerd-icons`
(regenerate with `scripts/update-nerd-icons` when Nixpkgs moves to a new
Nerd Fonts release). On the bar the Cybex X is two-tone, so it does not read
as a window's close button: at rest its short stroke takes 55 % of the bar's
icon ink, and on hover or while Control Center is open it turns the brand red
`#DC1E37` (`Bar/BarBrandIcon.qml`). Every other mark on the bar keeps the
shared monochrome ink. The fish prompt shows the same icon: the shell writes it
to `~/.local/state/cybexos/prompt-icon`, which fish reads with builtins before
each prompt. The Cybex OS mark reaches terminals through Cybex OS Symbols, a
one-glyph font built from the brand's monochrome symbol at U+1000CB
(`scripts/build-symbols-font.py`, `nix/packages/symbols-font.nix`). Choosing
the operating system, or turning off "Use in terminal prompt", leaves the
prompt its own per-distribution icon, so a Distrobox shows its distribution.

The graphical and terminal installers, timezone map, password dialog and
brand controls use blue with charcoal text. New desktop preferences, the
Cybex OS theme, terminal fallback, window borders and lock screen default to
blue. Existing personal preferences and selectable wallpaper palettes remain
user owned; this source update never rewrites them.

This targets fresh installations under the repository lifecycle contract.
There are no old-name aliases or in-place conversion scripts. The previous
rename report, screenshots and measurements remain explicitly historical;
upstream Nerd Font family/package names retain their original spelling.

## Verification

The initial rename was validated on thebeast on 2026-10-24 using the locked
Nix development environment. The later logo refinement is recorded separately.

- `nix flake check --no-build` passed, including evaluation of the retained
  NVIDIA and XPS hardware configurations. The installation-contract parity,
  lifecycle checks, Plymouth package, installer and VM driver built successfully.
- The Nix lifecycle check passed 551 Python tests (including six artwork
  integrity/geometry/contrast tests), the Hermes/agent/camera fixtures and
  21 system-settings tests. `tests/nixos-native` passed its real Nix/Git,
  authenticated HTTPS, exact-input preservation, private-store source-transfer
  and retention checks.
- The native installer passed 20 unit, six UI interaction and four presentation
  tests. Its actual Slint software renderer produced welcome, account, timezone
  and installation-progress fixtures for visual review. The longer hostname
  suffix is bounded to the existing 31-character limit in both UI and daemon.
- The booted NixOS lifecycle VM passed in 100 seconds under `agent-resource`.
  It exercised the renamed services/CLI, networking defaults, personal setup,
  desktop checker, real supervised software and maintenance staging, and
  unchanged personal files/locks. The packaged Plymouth script rendered the
  supplied wordmark and masked password entry, accepted its real password
  callback, and reported no theme load/parse errors. The host invocation used
  `QEMU_OPTS=-no-user-config`; all guest disks and processes were disposable.
- QML lint passed 376 files and four harnesses, with no errors and eight
  existing warnings. The Quickshell Node suite passed 1,360 tests with 17
  skipped; the affected theme checks were rerun after updating the blue
  fallback palettes (43 passed, six skipped). Theme-pack canonicalization,
  plugin transactions and Model Usage integration checks passed too.
- The browser demo passed lint, TypeScript, all 116 component tests, production
  build and two production Worker tests. Its existing `cybexos-web` development
  service was rebuilt/restarted and is healthy on port 5174.

Both managed VM leases closed with no remaining resources. Temporary renders,
VM disks, test logs and local web build/dependency outputs were removed after
review; the existing development service remains running.

The subsequent logo refinement restored the source SVG's red `#DC1E37` in
coloured logos, terminal art and hover variants while retaining blue interface
controls/progress. That pass matched the logo to its 286-pixel input width.
All six artwork checks and three brand-registry checks passed, as did the
30 native installer tests and the package/parity builds. The full lifecycle
VM was rerun successfully in 110 seconds, including the real Plymouth password
callback and staged software/maintenance updates. New native installer and
Plymouth VM screenshots were reviewed and embedded in the conversation.
The browser development service was rebuilt and its served logo colours
verified. The managed VM lease closed with no remaining resources; temporary
captures and logs were removed after review.

The final sizing pass reduced the Plymouth wordmark to 189×44 pixels,
approximately 66% of the previous 286×67 size (378×88 at double density).
Only the two Plymouth logo rasters changed among the deployed artwork.
All six artwork checks and the package/parity builds passed; the full lifecycle
VM passed again in 119 seconds, including password submission and staged
updates. Its new screenshot was embedded in the conversation. The managed
lease closed without remaining resources, and temporary captures/logs were
removed after review.

These checks do not establish fresh ISO installation, encrypted-disk boot or
physical hardware qualification for this revision. No new ISO, published
release or host OS activation was performed. `flake.lock` and the dependency
versions in the Cargo/npm locks were retained. Release qualification continues
to require the same committed revision/NAR for artifacts and tests.

Committed development media carries its Git revision in the live release
metadata. The development installer locks the exact bundled directory as a
path input; Nix retains its NAR hash but gives that flake no Git revision, so
the installed release reports `uncommitted`. Installation qualification checks
the ISO, installed release and installed input lock against the same NAR and
records both release identities. Git-backed inputs still require the exact
revision as well as the NAR. This does not authenticate an unpublished build.
