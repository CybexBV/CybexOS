# Validation status and release blockers

Cybex OS publishes beta and stable releases ([release operations](releasing.md)).
Every release needs a passing full check on its exact commit
([the full check](releasing.md#the-full-check)): fixture suites, NixOS VM
tests and installations of the commit's own ISO in disposable VMs. Physical
hardware and security qualification remain limited. The tables below record
development evidence from 2026-10-22 onwards; each result belongs to the
source snapshot it ran on and does not qualify later edits. Every dated
record is listed in [measurements](measurements/README.md).

The [2026-10-30–31 VM audit](measurements/release-vm-audit-2026-10-30.md)
records later fixes and exact-source ISO/runtime evidence for beta.31. The
historical development matrix below does not replace that image-specific record
or establish physical/security/publication qualification.

## Evidence boundaries

| Area | Actually exercised | Remaining work |
| --- | --- | --- |
| Source lifecycle and releases | Python command-boundary fixtures; keyless release discovery through the real Fetcher over isolated HTTPS (`tests/nixos-native`); input ownership, failed evaluation/build and durable recovery cases | Real release delivery and updater matrix on installed machines |
| Desktop source | JavaScript source suites, QML lint, ownership/theme/package tests and C++ notification-image tests passed on development snapshots | Repeat required checks on the final source identity |
| Settings and Appearance | `tests/settings-pages.py` drives Quickshell in headless Sway. It checks compact navigation, search, Back, the wallpaper preview, mode, accent, glass and Undo. [Before and after screenshots](measurements/settings-2026-12-27/README.md) cover three window sizes. | Compositor blur and brightness on a physical display |
| Public plugins | Actual Quickshell engine under isolated headless Sway: API 1 replacement, N/N+1/rollback and all six supported Omarchy kinds | Installed Hyprland session, real player/audio/input and third-party dependency coverage |
| System boot | Real isolated NixOS VM boot; installed password/sudo and SDDM login; Hyprland/titlebars and Quickshell rendering; sole managed shell/current journal health; API 1 personal widget using a machine-added executable; candidate namespace/compositor/QML validation | Repeat on the final source identity; suspend, peripherals and physical authentication |
| Dictation | `tests/nixos/test_dictation_helper.py` (both downloadable models' integrity, resume, cancellation and space checks; the Voxtype keys Settings writes, the Parakeet section before the engine; corrections, basic tidy-up, the Polish commands and their limits, code windows, delivery, the history's retention, edits, suggestions and recordings; typing and the clipboard fallback); `tests/quickshell/dictation.test.cjs`; Voxtype's own suite with the Cybex OS patch (1,237 tests, including the live preview, language list, audio backlog, whole-recording transcript and kept recording); a NixOS VM (`checks.x86_64-linux.dictation`): Alt+Space and F9 through Hyprland, the real daemon recording PipeWire (espeak-ng speech into a null sink), the orb (dragging and clicking it tried by hand), typing into a focused terminal that keeps its focus, the history entry and panel, a correction, Polish without an agent, a kept recording, the first-use offer, live text on, a second language, and the enhanced model and Parakeet recognising an English and a Dutch sentence; Polish tried by hand against real Claude Code and Codex accounts; QML lint | A physical microphone and Vulkan GPU, recognition on real voices, a processor without AVX2, the downloads from Hugging Face on a real network inside Cybex OS, the Settings page seen on screen, and the staged updater |
| Sudo without password | `tests/nixos/test_passwordless_sudo.py` (the helper and the Settings bridge; the generated rule through a real `visudo`); a NixOS VM (`checks.x86_64-linux.passwordless-sudo`): the shell's own Settings bridge through pkexec, with a test-only Polkit rule standing in for the administrator password, a non-administrator refused, real `sudo -n` asking before, passwordless after (SETENV kept, another account unaffected, `visudo -c`), across a restart, and asking again after turning it off; parity of the sudoers include and its facts; the Security page rendered in the real shell under headless Sway with a stand-in helper, off and on | The installed desktop's real Polkit prompt (added to `scripts/qualify-installations`, not yet run on an ISO); an ISO built from this source |
| Update records and update steps without a password | `tests/nixos/test_lifecycle.py` and `tests/nixos/test_cli.py` (the records helper reads only the history and one log, `cybexos-request` no longer does; the routine helper queues only prepare from trusted sources, confirm and discard; the CLI runs the resolved helpers and keeps apply, rollback, `stage local` and policy on `cybexos-request`); `tests/nixos/test_assistant.py` (the assistant's step label); a NixOS VM (`checks.x86_64-linux.update-records`): in a real autologin tty session of the administrator, `cybex update history` and `cybex update log` (full and short ID) through pkexec with no Polkit agent, `cybex update confirm` queued without a password, `cybex update apply` refused and queueing nothing, both actions naming exactly their helpers, a change action still asking, an account outside `wheel` refused, one Polkit action for each job of `cybexos-request`, and a real pkexec choosing the one for `apply` | The installed desktop's Polkit agent and Software Update's real prepare, install and keep in a Hyprland session; the assistant's real research commands; an ISO built from this source |
| Fresh ISO installation | Complete unencrypted and encrypted UEFI ISO installations, LUKS unlock, password login and encryption-gated automatic login in disposable QEMU on development snapshots; exact installed source identity checked | Both cases must pass on the final source identity; actual testing corrected filesystem-type, public mount-ancestor permission and Quickshell IPC path bugs |
| Updates and recovery | Actual local stage/build/apply/trial boot/confirmation; injected activation failure and coherent rollback; real initrd root failure and fallback to the previous EFI default; personal hashes preserved; managed-shell crash safe mode and explicit recovery, on development snapshots | Final same-source runs including upstream-only, Cybex OS-only, combined, unavailable/malicious delivery, failed evaluation/build, interrupted staging/application and explicit rollback |
| Cybex OS Assistant | Service suite against scripted Claude Code/Codex protocol fakes and a fake speech-dispatcher, including the change log and per-change Undo across a service restart, a question alongside that needs a change waiting as Up next and running next, attachments, the desktop tools through `desktop.call`, a fake shell's `desktop.request` and the MCP server, and routines (run, verdict line, waiting while busy); the real Codex 0.166 app-server started the `cybexos` tool server from the `-c mcp_servers` overrides (startup status ready); QML lint; system and product closures built; feature combinations evaluated. The [old wave](measurements/ask-cybex-orb-before-2026-12-27.png) and [new orb](measurements/ask-cybex-orb-after-2026-12-27.png) show the menubar and the panel while typing, listening and thinking. Both were captured in headless Sway with Quickshell, Mesa llvmpipe and scripted Voxtype and Claude Code. The new panel also passed the reduced motion and minimised frame checks (27 December 2026) | In a Hyprland session, check Super+I tap and hold with the voice orb and live text, the microphone button's review, removable attachments, the bar button and the launcher row, working progress, minimising into the clock and returning, the Install card, actionable errors, Undo, the highlighted Settings row and empty states; Super+Shift+I with a real primary selection, files dropped from a file manager, pasted images, notification actions through notify-send, Voxtype push-to-talk, speech-dispatcher replies, grim screen context, polkit apply; real Claude Code and Codex sessions calling the desktop tools, Wallhaven and Flathub through them, sign-in errors and resume |
| Installing 1Password in Chrome | [Online Web Store check, 26 December 2026](measurements/installer-2026-12-26/README.md#1password-in-chrome). Chrome 159 installed the extension in a new profile with the NixOS policy. The offline VM checks that only Chrome gets this default and all three extensions can be disabled. | Real account sign-in, unlock and autofill |
| Browser and 1Password (November 2026) | A NixOS VM with the proprietary application choice and Brave Origin installed through Software's selection (`checks.x86_64-linux.browser-1password`): Google Chrome is the default browser; Chrome, Chromium and Brave read the same policy file from `/etc/opt/chrome`, `/etc/chromium` and `/etc/brave` (no forced password extension, Claude in Chrome and ChatGPT `normal_installed` from the Web Store); the welcome guide finds the real 1Password 8.12.42 by its desktop entry `com.onepassword.OnePassword` and opens it; the system native messaging entries in `/etc/opt/chrome` and `/etc/chromium` match the ones this 1Password writes for its own browsers, Chrome's and Origin's profiles included; Brave Origin 1.99.55 starts a probe carrying 1Password's extension id, and 1Password's setgid helper verifies the Origin executable and connects to the running app; Google Chrome 156.0.8078.47, in a profile of its own (so only the system entry can answer), loads the same probe through its DevTools pipe (it ignores `--load-extension`), the helper verifies Chrome's executable and connects, and Chrome's own policy page lists the policy; the guide's 1Password card has no tick against this 1Password's real database with no account, and a tick once an account row is added to it (the row is not a real account); coming back to the guide closes the real 1Password's window it opened (its crash reporter after the check stopped it; Wayland app id `1password`); the guide's Connect sign-in with a scripted Claude Code runs in the background and starts Chrome, with its Wayland flags, through `xdg-open`, and no terminal. Cybex OS starts Chrome with `--no-first-run`: without it, Chrome's first start showed Google's Additional Terms of Service before any page, in a window without an app id, which the check still counts as Chrome's by its process. Leaving the guide closes what Connect opened and the VM's keyring prompt, while a window the person opened stays. The Claude Code native messaging entry is the same in `/etc/opt/chrome` and `/etc/chromium` and runs `claude --chrome-native-host`. With `DefaultBrowserSettingEnabled` off, starting Brave Origin or Chrome leaves Chrome the default browser. The whole check passed on 2026-11-10 on the PXE host (leased run, 478 s) | A signed-in account (the tick after a real sign-in), unlock and autofill; 1Password's main window, tray and quit-on-close behaviour (its main window does not draw in the VM), including whether closing it at the end of the guide quits it; a real Claude sign-in; start at login, since the session does not run XDG autostart entries; the Web Store installing the Claude and ChatGPT extensions (the VM has no network), a Google sign-in in Chrome, Claude Code's own browser link (`/chrome`), and 1Password with Chromium |
| Flathub and foreign programs | The Flathub backend against real Flatpak 1.18.4 and flathub.org in a throwaway home on the development host: the remote from the shipped repository file, search, an app's details, installing `org.vim.Vim` (and again), an app Flathub lacks, removal with its unused runtimes, and removing an app already gone; fixture suites for policy, validation, failures and dead workers; the real Software app in Quickshell under headless Sway with a scripted `cybex` (search, an app page with its sandbox, install → open, Installed with a confirmed removal, Flathub updates, the offer on a catalogue app NixOS cannot install yet); a NixOS VM session (`checks.x86_64-linux.hyprland-pointer`): the account's remote added once at sign-in and a removal kept, `cybex software flathub status`, a real transient worker, the shell's `XDG_DATA_DIRS` with Flatpak's exports, a distribution-style pigz (standard loader, no Nix library path) running through nix-ld, and AppImage binfmt registration; `scripts/check-prebuilt` (nothing compiles) and parity | A real Flathub install, launch and update inside an installed Cybex OS session (the VM has no network); Flatpak apps' fonts, icons, pointer theme, portals and file chooser under Hyprland; a real AppImage and downloaded vendor binaries; an ISO built from this source |
| Default apps | `cybexos-apps` against real GIO and xdg-terminal-exec in disposable XDG directories (the ten roles, a choice waiting for its app and applied once it appears, reset to the system default keeping other associations, the terminal list, the web mail handlers never becoming an implicit default, Alacritty-style terminal options, the Files command); the catalogue generator resolving every role option against cache.nixos.org and Flathub; the real Software app in Quickshell under headless Sway with a scripted `cybex` and `cybexos-apps` (Firefox at once with Undo, Ghostty through the install list then used, Thunderbird from Flathub, Reset to Cybex picks, the offer on Firefox's page); the terminal theme targets rendered and Ghostty's and foot's configurations checked by the programs themselves; a NixOS VM session (`checks.x86_64-linux.hyprland-pointer`): the roles with Cybex OS's picks, a web mail handler chosen and reset, `cybexos-apps files` opening Folio in real Hyprland, "Show in folder" starting Folio over D-Bus, Folio's floating dialog answering an Open dialog asked of the portal directly, by a GTK 4 app (zenity) and by a Qt app, Firefox's portal file-picker policy, and the seeded terminal and Folio themes | A real NixOS or Flathub install of an option in an installed session, then links, files and shortcuts opening it; Ghostty, Alacritty and foot running with the theme and Cybex OS's window options; email links through Gmail or Outlook in a real browser; an ISO built from this source |
| Hardware | Pinned Intel camera HAL/GStreamer and PSYS packages built; private-ABI parser self-test passed | Actual kernel/private ABI and processed camera frames, both XPS SKUs, NVIDIA, fingerprint/FIDO2, Secure Boot and peripheral/power matrix |
| Release delivery | `release/publish` and `release/promote` against a throwaway Git origin with a recording `gh` (beta first, promotion of the same tag, soak time, stable-updater compatibility, combined notes); channel selection, the runtime channel choice, `ahead` instead of a downgrade, a beta preview going stale on stable, exact-commit and source-declaration checks; the Software Update app under headless Sway choosing a channel through `Updates`, with no channel switch on its page and the `ahead` wording; since 2026-11-24 every full check installs the previous release's ISO and lets that release's own updater check, prepare, install and confirm the candidate through a stand-in release listing (the image job's upgrade, [release operations](releasing.md#the-upgrade)), and 1.0.25 → 1.0.32 passed the same way | A durable custom cache |
| Control Center | `tests/control-center.py` drives the real one in headless Sway with clicks, drags, the wheel and typed keys, with stand-ins for the battery, radios, sound and player: the faders, every tray, the switches and their choices, editing, notifications landing on it instead of over it, a restart held and let go, an update, a low battery, a computer without one, daylight and larger text; Node tests cover its rules and the sun's times ([before and after](measurements/control-center-2026-12-28/README.md)) | On a real machine: blur, the live level inside the volume, covers from real players, a network joined and a device paired from its trays, and Orca |
| Today, Notes and Music | `tests/today-panel.py`, `tests/notes-panel.py` and `tests/media-player.py` drive the real panels in headless Sway with clicks, the wheel and typed keys, and check what was kept: events in a calendar file, the shell's own reminder files, `notes.json`, and what three fake players received ([before and after](measurements/menubar-panels-2026-12-28/README.md)); Node tests cover the typed line in English and Dutch, a day's layout, the weather's one line and both versions of the notes file | A calendar on a server, a real headset's charge, covers from real players, blur over a wallpaper and a screen reader |
| Capture and Dictations | `tests/capture-dictation.py` drives the real windows in headless Sway with clicks and typed keys: the tiles and their tools, copying, opening and binning a capture, a film's still and length, a recording said and stopped, the history's search, changes, Undo, Clear and two thousand dictations, and the first-use card ([before and after](measurements/capture-dictations-2026-12-28/README.md)); `checks.x86_64-linux.dictation` opens the history from its shortcut in Hyprland; the moving level was measured on a real `wf-recorder` | Blur, a recording on a graphics card's encoder and its level, a camera in the film, and Orca |
| Dialogs over the desktop | `tests/dialogs.py` drives the Wi-Fi's code, the speed test, Tailscale, the shortcuts, the password change and More widgets in headless Sway with clicks and typed keys, against scripts in the place of NetworkManager, Fast.com, Hyprland and polkit; it checks what the password worker was given and that neither password is in an argument, the environment, a log or a file afterwards. `tests/nixos/test_password.py` covers the worker itself | In a Hyprland session: a click beside a dialog closes it, the real polkit prompt over the password change on an encrypted computer, a phone scanning the code, blur behind the cards |
| Messages on the desktop | `tests/notifications.py` drives the real ones in headless Sway with real `notify-send` messages, clicks and typed keys: a reply that reaches its app and gives the keyboard back, a code on the clipboard, a screenshot to the bin and back, a stack opened and cleared, the battery's two warnings through Focus, times that run out and one that waits; Node tests cover the plan of buttons, whose file a picture is, the own sentences and the battery's levels and words; the `screenshots` VM test types a reply in a real Hyprland session, where a pointer passing over it takes nothing and a click elsewhere gives the keyboard back ([before and after](measurements/notifications-2026-12-28/README.md)) | On a real machine: blur over a wallpaper, a real battery running empty, a real recording's still, a messaging app's own replies, and Orca |
| Launcher | `tests/launcher.py` drives the real launcher in headless Sway with typed keys and clicks: apps, search, a sum, the tabs, the menu, removing and undoing a clipboard entry, emoji and skin tones; Node tests cover ranking, settings results, sums and the emoji list ([before and after](measurements/launcher-2026-12-27/README.md)) | In a Hyprland session: Enter on an app that is open goes to its window and Shift+Enter opens another, a paste into the previous window, blur and speed with a full set of apps, an app's own actions, Show in Files, and Orca |
| Per-account Claude Code and Codex, app pins | `tests/nixos/test_tools.py` (every refusal: signature, size, checksum, redirect, unpacking, foreign files and links, root, downgrade, an interrupted download, two runs at once; the launcher; rollback) and `tests/nixos/test_app_pins.py` (signed package lists, replay, automatic app updates), `tests/nixos/test_sigstore.py` (OpenAI's real signature, and forgeries by a test authority) and `tests/nixos/test_closure.py` (two systems compared by content); `checks.x86_64-linux.agent-clis` and `checks.x86_64-linux.agent-tools` (the makers' unpatched programs through nix-ld from a user service, Codex's voice helper, root); a real run against the makers in a VM ([measurements](measurements/app-and-tool-updates-2026-12-24.md)) | An installed computer; a signed-in session across an update; an automatic app update through the staged updater |
| Agent CLIs and vendor updates | Codex 0.167.0 and Claude Code 2.1.322 built from the vendors' own downloads (`nix/packages/codex`, `nix/packages/claude-code`); `checks.x86_64-linux.agent-clis`: both versions, Codex's bundled ripgrep and bubblewrap, `codex app-server` answering the assistant's `initialize` offline, every option the assistant passes Claude Code and the self-update switch in its wrapper; `codex doctor` reporting the package layout, its bundled search and no update command; `scripts/vendor-pins update` against the live GitHub, OpenAI and Anthropic answers (GitHub's digest against OpenAI's checksum list, both Claude Code manifests' signatures against Anthropic's release key) reproducing the pinned files; `tests/nixos/test_vendor_updates.py`: stable Codex releases only, Claude Code's latest channel, disagreeing checksums and unsigned or inconsistent manifests refused, all-or-none updates, one beta release for several pins, rebasing onto a moved `main` | A vendor-updates run on GitHub; real sign-ins and assistant sessions with these builds; Codex's realtime voice (its helper is patched to start; its own ALSA was not tried with a microphone); the staged updater |

Fixtures simulate command boundaries. They are regression coverage and cannot
establish a successful installation, an applied update or recovery from a real
failed boot. A build proves that a derivation builds; it does not prove that the
resulting compositor, camera, authentication or desktop works.

Development diagnostics are not substitutes for the final qualification report.
The handoff records the exact source NAR identity, image checksum, completed
tests and failures; inspect that evidence before using a particular image.

## Implementation and operational blockers

- Signed installation media, safe Secure Boot enrollment and out-of-tree module
  signing remain unfinished. This includes enforcing kernel module trust and
  authenticating the external installation payload; signing a boot executable
  alone is insufficient. Secure Boot installation refuses before erasure;
  disabling firmware verification is not an accepted workaround.
- The reviewed desktop runtime series include Hyprland 0.56 and 0.57 with
  native titlebars. Beta.31 uses Nixpkgs' prebuilt 0.56.2; both its plain and
  encrypted VMs staged, booted and confirmed an upstream update to prebuilt
  0.57.0, then passed runtime checks and rollback. The titlebar package selects the
  implementation for that compositor without a compatibility overlay. Native
  configuration verification accepts the product configuration and rejects
  invalid declarations. See the image-specific audit for exact source identity,
  the read-only verifier fix and the complete plain/encrypted results.
- Mandatory access control coverage remains incomplete. AppArmor enablement
  and the exact Chromium namespace exception do not reproduce the prior
  enforcing policy. Qualify enforced native service/application confinement
  and negative access tests, alongside packet-level firewall tests.
- Releases have no publisher keys: the GitHub repository is the trust root
  ([releases](releasing.md)). Protect `v*` tags and maintainer accounts;
  never let a machine follow a moving branch.
- T3 Code's native wrapped AppImage builds but remains runtime-unqualified.
  Cisco IKEv1/IPsec uses the maintained Nixpkgs Libreswan plugin rather than the
  archived, vulnerable vpnc plugin. Real gateway authentication/routing/DNS and
  all declared product/hardware features still require qualification.
- GRUB boot selection pins exact systems through labelled menu identifiers and
  GRUB's environment block. `nix/tests/boot.nix` boots real GRUB in OVMF from a
  disk installed through `installBootLoader` with an installer-sized ESP. It
  exercises the theme, quiet boot, persistent selection, a one-shot trial, its
  fallback and commit. Physical firmware remains unqualified.
- No application-data migration engine ships. Reviewed transaction-root pruning
  and weekly cleanup enabled by default are implemented; real bootloader
  interruption and timer qualification remain outstanding (see the
  [development checks](measurements/software-defaults-cleanup-2026-10-23.md)).
  Persistent state requires backups; retained Nix generations do not
  roll back documents, VPN credentials, plugin data or service databases.
- No durable public Cybex OS binary cache is configured. Public cache hosting,
  explicit cache trust and redistribution review remain release work.
- PXE delivery uses the Beast (`10.10.0.7`), independently of the development
  host. A copied ISO is not advertised as PXE-ready until checksum verification,
  refresh, running service and image-list checks succeed there.

1Password CLI/Polkit integration, connected-account services, encrypted-backup timer,
external-monitor lid handling, Voxtype and the required offline dictation model
have native declarations. Their installed interactions still require testing.

ChatGPT is Nixpkgs' `chatgpt` package; its build runs the application's
version check. This does not qualify interactive sign-in, Chromium sandbox
startup, remote control or application use on NixOS. The official upstream distributions
do not include NixOS in their formal preview support list.

The desktop package also checks its actual wrapped Python and GI dependencies
under an empty environment: network/account/calendar/firmware libraries, schemas,
GIO TLS, Pillow, D-Bus and WebSockets. This caught and corrected plain-Python
shadowing and missing typelibs before installation qualification.

## Qualification procedure

Run `nix develop -c tests/run` and `nix develop -c tests/shell-checks` in
an isolated environment, then evaluate/build the relevant flake checks and
ISO. The first command includes Python discovery, the display and system
helpers, and the Node tests. The second includes QML lint, native tests and
the headless desktop sessions, including user plugins. These sessions share
only build outputs. Each has a private home, compositor and runtime directory.
Keep live desktop checks separate and obey
[the Quickshell safeguards](../AGENTS.md).

For comparable timings, use the elapsed times in the two runners' final
summaries with the same worker count. Include the shared native build and
report any retries and skips. The desktop tests still check the contents
of required frames. Use `--screenshots` with `tests/welcome-guide.py` or
`tests/software-app.py` and an output directory for the full layout review.

`scripts/qualify-installations` boots the built ISO and exercises the actual
fresh installer, installed boot/login and local staged updater in disposable
UEFI VMs. Its evidence is intentionally labelled
`isolated-installation-evidence`; it cannot satisfy complete release
qualification. Exercise both `--case plain` and `--case encrypted`, retain source
revision/NAR and image hash, and report a failure as a failure.

Extend real installed-system testing through all independent update scopes,
unavailable and malicious delivery, failed evaluation/build, interrupted
application, trial boot, explicit confirmation and coherent rollback. Keep
sentinels for personal packages, VPNs, services, widget code/placement/preferences,
plugin state and service data, and check them after updates and rollback.
Hardware/security checks require representative physical machines.

`release/publish` and `release/promote` refuse a commit without a passing full
check on exactly that commit ([release operations](releasing.md#the-full-check)).
That check is VM and fixture evidence, not physical hardware qualification;
the owner decides what more a release needs. Record what was
actually exercised on the exact released revision, and do not promote the
development evidence in this document to a production-readiness claim.
