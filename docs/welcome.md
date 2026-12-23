# Welcome to Cybex OS

The welcome guide opens on your focused display after your first desktop
login. It continues the installer: black, off-white and the brand's red, one
very large line per step, and no boxes around plain content. Amber is only for
what needs you, and there is no blue.
Like the installer, it scales its 1280×800 design to the display, so it looks
the same on every screen size.

The installer's line runs across the whole screen, lit up to the step you are
on with a short red tip: Apps · Connect · Wallpaper · Style · Shortcuts. Choose
a step you have done to go back to it; **Back** is at the end of the line. The
light travels to the next step, or is simply there with **Reduce motion** on.
**Continue** is always at the bottom right, just above the line.

**Hello** shows the installer's X and lists what the installer already set:
language, keyboard layout, time zone and network. Nothing is asked twice:
choose a value to change it. The language, keyboard and time zone open a sheet
from the right, as in the installer; the network opens Settings. A value the
guide could not read says **Not available**; the time follows the clock's
12/24-hour setting. With the assistant on the system, the last line says that
Ask Cybex ([assistant](assistant.md)) opens afterwards with its key as your
keybindings have it (Super + I by default). Your account, the computer's name
and the version stand at the end of the line. The top bar shows the keyboard
layout and language, from the next step on the network too (on Hello only when
you are offline), and a button that closes the guide. All text keeps 4.5:1.

**Apps** lets you choose a browser and a password manager for your account.
The two rows of apps wait in the dark; a beam of light stands on the current
choices, as on the installer's Apps screen. An installed app takes over immediately.
For other apps, choose one or both and press **Install and use**. You can
continue while they download. **Review installation in Software…** opens the
progress and any request to confirm a system change. Arch system apps take
over after a restart. Your old apps stay installed.

[Ardia](https://ardia.dev/) comes in two channels, **Stable** and **Nightly**.
While it is your choice, both stand beside the row's name; see
[Ardia](software-and-defaults.md#ardia).

Super+B and Super+Shift+B follow your browser.
Super+Shift+/ opens your password manager. Choose 1Password, Bitwarden,
KeePassXC, Proton Pass or **None**. The shortcuts keep any keys you assigned
to them. See [Default apps](software-and-defaults.md#default-apps) to change
either choice later.

**Connect** offers up to three optional sign-ins side by side, each under a
rule that lights up once it is connected. Their buttons are secondary:
**Continue** is the step's one primary button, and **Recommended** marks the
assistant. Each opens windows, so the guide steps aside while you use them:

- **Your password manager** comes first once it is installed. Open it to
  sign in or unlock your database. For supported browsers, **Add to browser…**
  opens the official extension listing for you to approve; it is off until
  the browser you chose is installed. The guide comes
  back when you close the manager window it opened. **Resume** closes that
  window. Only 1Password shows a signed-in tick. The guide counts accounts
  in its database without reading their contents.
- **Google account** appears when Google Chrome is your default browser.
  **Sign in to Chrome** opens a new window at `chrome://settings/people`.
  Here you can sign in to Chrome itself to sync your bookmarks, passwords
  and history. Closing that window brings the guide
  back and **Resume** closes it. The account shows a tick, with the address,
  once Chrome reports a profile signed in to Google: the guide reads
  `profile.info_cache` in Chrome's `~/.config/google-chrome/Local State`
  (a profile with a `gaia_id` or `user_name`), and a missing or partial file
  reads as signed out. Chrome saves that file some seconds after the sign-in,
  so the tick can follow a moment later.
- **The AI assistant** (recommended) signs in to Claude Code or Codex with that
  agent's own sign-in, in your browser; no terminal opens. The step names
  only the agents this computer has (both when neither is installed, with a
  pointer to Software). The guide comes
  back by itself once the agent reports you are signed in, and
  **Cancel sign-in** stops a sign-in you abandoned. Your sign-in stays with
  the agent; Cybex OS never stores it. Its status line says where
  it stands: not signed in, signing in, signed in, or that the sign-in could
  not be checked, with **Try again**. The sign-in opens in your default
  browser. While the browser you chose on Apps is still on its way, the
  sign-in waits for it: the card says whether it is being installed, needs
  your confirmation (**Confirm installation…** opens Software, and the guide
  comes back once the browser is in use) or needs a restart (**Restart now**,
  on Arch Linux; the guide goes on here afterwards). **Sign in with Google
  Chrome instead**, or whichever browser you have now, does not wait.

When you leave the guide, it closes the windows these sign-ins opened, as
their close buttons would: a 1Password or Chrome window still open, and the
sign-in's browser window. A window you opened yourself stays,
and so does a sign-in you have not finished. Closing the guide from its pill
leaves everything open, since you are using it.

Without a network the step says so and links to the network settings, and
the sign-in buttons are off, each account saying **Signing in needs the
internet**; choosing an agent that is already signed in still works. This
follows NetworkManager's answer: while the shell cannot tell (no answer
yet), nothing is turned off. You can still open KeePassXC offline. If there is nothing to connect, the guide skips Connect.

**Wallpaper** opens on Wallhaven, with your own
pictures one click away. Choosing a tile applies it straight away. Beside the
pictures a miniature of your desktop shows it, with the colours Cybex OS reads
from it; with no wallpaper yet it says **Pick a wallpaper to take its colours**
instead. Wallhaven lists wallpapers automatically on a known unmetered
connection; on metered or unknown connections it asks first, with a
secondary **Load wallpapers** button. A fresh installation shows a plain
background until you pick an image.

**Style** chooses dark or light, where the accent comes from (your
wallpaper, a Cybex OS theme or one colour of your own; a fresh installation
starts on the Prompt theme), the text size and
glass. Each is a single choice with the installer's round mark; Dark and Light
are two large words, the chosen one lit. The empty marks and the glass switch
keep an edge of 3:1 against the page when off. A preview beside the choices is
drawn with your real settings. The guide itself keeps the installer's colours.

**Shortcuts** shows the Super keys as a keyboard. Lit keys do something
and name it; free keys are dark, with a dashed outline. A lock marks a
protected key and an amber edge with a warning mark a key used twice. The
legend under the map uses the same words as Settings' map (**In use**,
**Free**, **Protected**, **Used more than once**, **Italic: hand-written**),
and a name too long for its key shows its group's icon instead of a cut-off
word. Choose a key to see what it does, and **Change key** to record another. The essentials
are listed beside it. A change takes effect only once you apply it: when
you leave the step with **Continue**, **Back** or Close, the guide lists what
would change and asks you to **Apply** or **Discard** it first. Enter
applies; **Keep editing** or Escape returns to the step. Your bindings come
from the same data as Settings, including changes made there or in
`user.lua`; an action you disabled shows **Not bound**.

**Ready** lights the whole X, sums up your choices for Wallpaper, Style and
Shortcuts, and shows what the [system check](system-check.md)
found. It runs `cybex doctor` while you go through the guide: drivers,
services, sound, Secure Boot, firmware updates, storage, battery, the clock
and the desktop. Nothing leaves the computer for that. The check says
whether it is running, could not run, found nothing, or found something to
look at. Each finding is listed (two and a count when there are more than three)
with the place that fixes it, as on Settings' Home: **Software Update…** for
firmware updates, and **Disk space…**, **Power…**, **Sound…** or
**Region…** for storage, the battery, sound and the clock; the guide steps
aside. Drivers and the rest have no page of their own. With the assistant
signed in, **Ask Cybex** hands the whole check to it: the guide steps aside,
and the assistant explains what it found and proposes fixes, which change
nothing until you agree. Without it, **Connect the assistant** goes back to
Connect. **Start using Cybex OS** is the screen's one primary button.

Under the line, Ready also offers optional extras: web apps, fingerprint (when
a reader is available), security keys, backups and online accounts. Each opens its page in
Settings; a tick shows what is actually set up.

On Wallpaper and Style, hold Space to look at your desktop; release it to
return. Both say so by their preview. While you type in the Wallhaven
search field, Space types a space.

Focus rings show only while you use the keyboard: a click leaves none, and
the next Tab shows where focus is (`Common/FocusModality`, as in the rest of
the shell).

The guide covers the screen, so it steps aside when you open Settings, an
app or a shortcut, and leaves a **Resume** pill at the bottom of the screen,
which names the step you were on.
After the launcher or the overview it comes back by itself.

Super+I opens Ask Cybex over the guide like the launcher: the guide steps
aside and comes back when the panel closes, unless the assistant is still
working on a question you asked there. **Start using Cybex OS** closes the
guide; nothing is handed over and nothing flies to a corner.

Use Tab and Enter to operate controls, and Ctrl+PageUp / Ctrl+PageDown to move
between steps. Every step is optional. Escape, the close button and **Not
now** keep your progress and dismiss the guide. It will not reopen
automatically. **Start using Cybex OS** marks it complete. Open the launcher
and search for **Welcome** to return, or use **Settings → Home → Welcome
guide**. A completed guide starts again at Hello when opened manually.

Progress lives in `$XDG_STATE_HOME/cybexos/welcome.json`, normally
`~/.local/state/cybexos/welcome.json`. An unreadable or invalid document is
reported and kept unchanged; the guide can run without saving over it.
`CYBEXOS_WELCOME=0` suppresses automatic opening. Safe mode does not load it.

The shell exposes:

```sh
cybexos-runtime ipc welcome open ''         # resume, or Hello after completion
cybexos-runtime ipc welcome open wallpaper # open a particular step
cybexos-runtime ipc welcome status          # JSON: open/status/step/steps/checklist/connect (password/google/assistant)/doctor, coversAssistant/browserWait/signInWaits
cybexos-runtime ipc welcome close           # dismiss, preserving progress
cybexos-runtime ipc welcome reset           # delete only welcome.json
cybexos-runtime ipc welcome connect password # Connect's buttons: password, google, claude or codex ("waiting" while the browser is on its way)
```

For implementation and integration interfaces, see the
[shared contract](architecture/welcome-and-shortcuts.md). The design comp the
guide was built from was removed once it was built (2026-11-24); it is in Git
history as `desktop/welcome-ui-reference/index.html`.

## Validation

`tests/quickshell/welcome*.test.cjs` cover the pure state logic, every action
ID the guide uses against the ungated Lua catalog, the installer tokens and
zoom rule (`welcome-kiosk.test.cjs` compares them with
`installer/kiosk/ui/theme.slint` and `installer/kiosk/src/zoom.rs`), the two
pictures of the X and what decodes them, and that every Settings link steps
aside first.
`tests/welcome-guide.py --screenshots DIR` runs the real
shell under a private headless Sway from a private git copy of the checkout
with a test-only IPC target. Shortcut state is served by a fake `hyprctl`
(remapped launcher and assistant keys, disabled Close window). It runs through
`nix develop` and checks:

- Hello naming the remapped assistant key; Super+I opening Ask
  Cybex over the guide, the guide stepping aside and coming back when the
  panel closes; Connect's status line (signed out, signing in, signed in)
  and Ready's check for the fixture's findings; Finish closing the
  guide with no character drawn anywhere;
- the full-screen canvas at the installer's zoom, centred, on 1440×900,
  1280×800, 1920×1080 and 1024×600 outputs, with no binding-loop warning;
- the fresh-install default wallpaper behind the guide when it steps aside,
  against the plain background, and that the guide covers it otherwise;
- stepping aside while the launcher is open and resuming after it closes,
  with the shortcut claim released meanwhile;
- Wallhaven as the first source and automatic apply after keyboard
  selection, with a scripted offline listing/download boundary;
- real Matugen generation for the default and selected images, light/dark
  palettes, explicit fixed-colour preservation, and Style → Shortcuts navigation;
- switching from a named theme to One accent colour with the actual keyboard
  controls, returning to the default (Prompt) palette and applying each of the
  six accents;
- Space typing in Wallhaven search without a request;
- the Space peek, by comparing a frame taken while Space is held (past the
  key-repeat delay) with a desktop-only frame;
- a sheet over the guide, which Escape closes without dismissing the guide;
- Ctrl+PageUp / Ctrl+PageDown, Escape from the wallpaper grid, and the claim
  release;
- Apps and Connect: Hello continues to Apps, where Ardia Nightly and Bitwarden go into one change and the Claude sign-in waits for Ardia until Chrome is asked for instead, then selecting Firefox and None hides both sign-ins, then restoring Chrome and 1Password brings them back. On Connect, 1Password opens from its desktop entry, the
  guide steps aside and returns only when that window closes, and Resume
  closes 1Password's windows but not one the person opened; it gets
  its tick once an account appears in a database shaped like 1Password's,
  while the guide shows; Chrome opens from its desktop entry with
  `--new-window chrome://settings/people`, the guide steps aside and returns
  only when Chrome's window closes, the account stays as it is for a signed-out
  Local State and gets its tick, with the address, once a signed-in profile
  appears there, and Resume (opened again through `welcome connect google`)
  closes Chrome's window under XWayland's class too; the assistant's
  own login command runs in the background, with no terminal, its input and
  output on `/dev/null`, against the real `cybexos-assistant`
  service with a scripted Claude Code, and the guide returns by itself once
  the service reports the sign-in, not when the 1Password window left open
  closes meanwhile; Finish asks to close exactly the sign-in's windows,
  1Password's among them, and not one the person opened;
- Ready's system check from a fixture `cybex doctor` report, and
  **Ask Cybex** sending the system-check question to the service;
- a tour of every step, sheet (including the question about unapplied
  shortcut changes) and the resume pill in English and Dutch at
  1440×900 and 1024×600, saved as `tour-<language>-<size>-<name>.png`.

`tests/shortcut-editor.py` drives the Shortcuts step's recorder: the
keyboard-shortcut inhibitor, conflicts, and the guide's own keys working at
once after the recorder closes by Escape or by accepting a key. With a change
waiting, it checks that leaving the step asks first, lists the change and
focuses Apply; that Escape keeps the draft on the step; that Discard
restores the keys and goes on; and that Enter twice applies the change
through the real resolver and opens Ready.

It draws with the installed desktop's fonts (`tests/shell_fonts.py`), so the
screenshots match an installation rather than the host's font fallback.

With wtype 0.5, `-P KEY` presses and `-p KEY` releases a key, and an unknown
flag makes it exit before typing anything. Keep a press and its release in one
wtype process, and check its exit status. This is not Hyprland runtime,
installation or physical hardware qualification.
