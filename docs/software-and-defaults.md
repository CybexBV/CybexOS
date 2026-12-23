# Software and application defaults

Open **Software** from the application launcher, **Settings → Applications**
or `cybexos-software`. Its home starts with [your default apps](#default-apps),
the apps doing each everyday job, which you can switch in a click. It has two
sources. NixOS packages come first: they are
part of the system, staged and rolled back with it. [Flathub](#flathub) is the
second: sandboxed apps installed for your account right away, outside system
generations. [Programs from outside both](#programs-from-outside-nixos-and-flathub)
also run.

## Prebuilt only

Cybex OS installs prebuilt packages. Free apps come from NixOS's binary cache
(cache.nixos.org) and are labelled **Open source**; nothing compiles on your
computer. Unfree vendor apps (Spotify, Discord, Slack, Zoom, Obsidian,
VS Code, Chrome and others) are never in the NixOS cache: Nix unpacks the
vendor's own download, so they are labelled **From the maker**. They are
unavailable while proprietary apps are turned off for the machine. Brave
Origin is Cybex OS's own package of Brave's download (`brave-origin`, from
`nix/packages/optional.nix`): it is built the same way and labelled the same.
Everyday
surfaces say this in plain words ("ready to use") rather than "prebuilt" or
"nothing to compile"; an app page explains its source in one line under its
heading, and a Flathub app's page does the same for Flathub.

Before anything is staged, `cybex software check ATTR…` dry-runs the machine's
own packages (`path:/etc/nixos#nixosConfigurations.cybexos.pkgs.ATTR`, the same
package universe search uses; Cybex OS's own optional packages under
`…cybexos.config.cybexos.software.optionalPackages.ATTR`) against its store
and configured caches. Nothing is built. A free package NixOS has not built yet (a new release still in
NixOS's build queue, or a personal override) would compile, so Software blocks
it calmly: "NixOS hasn't finished building this yet. Try again after the next
update." Anything needed only to unpack an unfree vendor download, or Brave
Origin's, is expected.
The check reports the exact download; the catalogue's figure (the compressed
download beyond the default installation) is an estimate until then.

## Explore, categories and app pages

**Explore** leads with the featured apps. [Your default apps](#default-apps)
follow as one row of cards, with **Show all** opening every job; then eight
categories, collections built from the installer's profiles (**Add all to
queue** adds a collection's missing apps), and the most popular apps by
Flathub's install counts. The featured slide's main action is the shell's
accent primary, as on an app's page (one primary style everywhere, 2026-11-24
review), with a hairline in the slide's ink so its edge holds on a brand
colour close to the accent; the slide draws the app's icon once. While the
install queue's bar shows, its **Install** is the screen's one primary and
the page's or slide's action steps back to secondary. An app without
an icon shows a monogram tile: its first letter on a colour derived from its
name (`Common/Monogram.js`, shared with other surfaces). A category page has subcategory
filters, an Editor's choice and every app in it by popularity. An app page
shows how it arrives, its licence, the download, its version in this system,
its Nixpkgs attribute, a description and similar apps. The description is
prose: at most 72 characters a line, at `Theme.proseLineHeight`. In a window
under 800 px tall the screenshots stay within 220 px, so the description is in
reach.

The app catalogue (`desktop/software/catalogue.json` and its icons, see
`desktop/software/README.md`) ships with Cybex OS in
`/run/current-system/sw/share/cybexos/software`. Icons ship too. Screenshots
are not shipped: Software loads them from Flathub's media server only when you
open an app's page, and says so on that page. Once a page has loaded a
screenshot, the featured carousel and Editor's choice may show it for the rest
of the session; otherwise they use the app's icon and brand colour.
`cybex software catalogue` merges the shipped catalogue with the machine: what
is installed and by whom, each app's version in the machine's own locked
Nixpkgs (evaluated offline and cached per configuration identity), and whether
an app is unavailable here.

**Search** matches catalogue apps by name, summary, developer and category,
then lists **More packages** from the machine's full Nixpkgs, including
personal overlays. The first full search indexes package metadata locally and
takes a while; later searches use a cache that is invalidated when the machine
configuration changes. Discovery neither refreshes inputs nor creates a second
package universe. A package from that list is checked before Install is
offered.

The header ends with Refresh and Close, the same small Close Settings draws
in its header; closing never interrupts a change in flight. In a narrow
window, where the search field's minimum width no longer fits
beside **Explore**, **Installed** and **Updates**, the field folds to a
search button. The button, typing, / or Ctrl+F opens it over the tabs;
Escape, a click elsewhere or moving focus away folds it again, and the query
and its results stay.

## The install queue

One rule for the words: **Install** always starts installing now (the queue's
**Install N apps**, a Flathub app, **Install and use** for a default app, and
an app's own page while nothing else is queued), and **Add to queue** only
ever adds. On an app's page with the queue empty and no change in flight,
**Install** adds the app and starts the queue's install at once, the same
call as **Install 1 app**, so one app is one step (2026-11-24 review). With
other apps queued the page says **Add to queue**, and cards, lists, the
featured slide and collections always do. **Add to queue** puts an app in the
queue at the bottom of the window (**In queue**, with a tick; press again to
take it out); you can keep browsing. **Install N apps** checks the whole queue, then stages one
change: the supervised worker builds the complete system from prebuilt
packages, showing download progress. When it is ready, **Install now** asks
for authorization and applies it, the same serialized, checked deployment,
trial boot, confirmation and rollback path as system updates. Your current
system stays as a fallback. Afterwards **Open** starts the app through its
desktop entry; restart when convenient to finish, as for any system change.
Removing apps uses the same queue.

Closing Software does not cancel a change. Cancelled authorization, a worker
failure, or a change started elsewhere (a system update being prepared or
awaiting review, or a restart still pending) is explained in the list, and
nothing is changed. A failure is said in plain words with the apps' own
names ("Couldn't download Krita", then what to do); the worker's own message
stays behind **Details**, in Software Update. A change adopted after a shell restart continues where it
was.

## Who installed what

**Installed** groups apps by owner, from `/etc/cybexos/software.json`. Each
inventory package lists its `origins`: `software` (Software's selections),
`cybexos` (Cybex OS's own modules), `nixos` (NixOS modules those enable) or
`personal` (any other definition file: the machine's `/etc/nixos` modules and
the inputs it imports).

- **Added by you**: Software's own selections. Remove or open them here.
- **Included with Cybex OS**: open only; they update with the system.
- **From your configuration**: personal modules; read-only here. Change them in
  `/etc/nixos`.

Apps (catalogue entries and packages with a desktop entry) come first; other
packages are folded under **Other packages**. The fresh machine template
imports `local/software.nix` and stores selections in
`/etc/nixos/local/software.json`. Software edits only that declaration in a
staged copy. Removing a Software selection never removes another module's
package declaration. Personal Nix profiles retain their own tools. No migration
or alternate installation/update path is provided.

## Updates

Apps update together with the system in **Software Update**, all prebuilt. The
**Updates** tab only reads: when an update has been prepared it lists the
installed apps whose versions change (with a count on the tab) and opens
Software Update to install it; otherwise it says your apps are up to date and
can check for updates.

## Flathub

Search lists **From Flathub** between the catalogue's apps and **More
packages**: apps from [flathub.org](https://flathub.org) that the catalogue
does not already show, with a tick for a developer Flathub verified. An app's
page loads its details, screenshots and download size from Flathub when it
opens, and lists the sandbox access the app asks for (all your files, your
home folder, devices, commands outside the sandbox, the older X11 display
system, the network). **Install** starts at once, for your account only
(`flatpak --user`): no authorization, no system change and no restart.
**Open** starts it; **Remove** asks for a second press, then removes it and
any runtime nothing else uses. The app's data in `~/.var/app` stays.

A catalogue app NixOS cannot install yet (it would compile, or NixOS marks it
unavailable) offers **Get it from Flathub** on its page, beside the disabled
action and under it the reason and the scope ("Flathub's version installs
now, for your account only"); the page makes no "ready to use" promise
meanwhile. One already installed from Flathub opens from the catalogue as
well. NixOS remains the first
source: an installable catalogue app is never sent elsewhere.

**Installed** groups Flathub apps under **From Flathub**; ones installed for
everyone on the computer (`flatpak --system`, an administrator's choice) are
listed there read-only. **Updates** checks this account's Flathub apps when it
opens, at most every ten minutes, or with **Check**; **Update all** updates
them right away. Flathub apps are not part of Software Update's review, its
trial boot or a system rollback.

Proprietary Flathub apps follow the computer's proprietary choice, as NixOS
vendor apps do. Each account gets the `flathub` remote once, at its first
sign-in, from the copy of Flathub's repository file that ships with Cybex OS
(`lifecycle/cybexos/flathub.flatpakrepo`, signing key
`6E5C 05D9 79C7 6DAF 93C0 8135 4184 DD4D 907A 7CAE`); Software adds it again
only for an explicit install. A remote you remove or change stays as you left
it. Installs, updates and removals run in a transient user service
(`cybexos-flathub-ID.service`), so closing Software or restarting the shell
does not interrupt them; Software follows the change from its record in
`~/.local/state/cybexos/software/`, and Flatpak's own output stays in the
private `flathub.log` there. `cybex software flathub status`, `search QUERY`,
`app ID`, `updates`, `install ID…`, `remove ID…` and `update [ID…]` expose the
same workflow.

Turn Flathub off in Software for a computer with
`cybexos.features.flathub = false;` in `/etc/nixos/local/`. Flatpak itself
(`services.flatpak.enable`) stays available for the command line; already
installed Flathub apps can still be removed.

## Programs from outside NixOS and Flathub

Programs downloaded as plain Linux binaries (vendor tarballs, language
toolchains, Python wheels, editor extensions) expect the standard dynamic
loader and common libraries. [nix-ld](https://github.com/nix-community/nix-ld)
provides both, with the libraries NixOS's own AppImage runtime uses
(`programs.nix-ld`). AppImages start directly: binfmt hands them to
`appimage-run` (`programs.appimage`). Both are NixOS defaults that a personal
module can turn off. Software that installs system services or kernel modules,
or writes into `/usr`, still needs a Nix package; Distrobox (with Podman)
offers another distribution's user space for the rest.

## Default apps

Cybex OS picks the app for each everyday job, and **Software's home** shows
them first, under **Your default apps**, above everything to discover. Ten
cards cover the web browser, password manager, terminal, text editor, files,
email, music, videos, documents (PDF) and images. Each card names the app doing the job and
who chose it: **Cybex pick** (what the machine's configuration declares) or
**Your choice**. Nothing handles email links until you choose, so that card
says **Choose an app**. These choices are per account and apply at once.

A card opens the job's picker. It says what the job controls (Super+B and
private windows for the browser, Super+Return and Cybex OS's own terminal
windows for the terminal, Super+E for files) and lists a short set of apps
Cybex OS has checked work for it. For each one it shows what keeps working
with Cybex OS and what doesn't, such as password manager integration, web apps in
their own windows, or following the Cybex theme. It also shows how the app
would arrive: already **Installed**, **Open source** with its download,
**From the maker**, or **From Flathub**. Installed apps that can do the job
but are not on the list follow under **Also on this computer**, and **Find
another … in Software** searches for more. The footer says what choosing
will do before you press anything.

- **An installed app** takes over at once.
- **A NixOS app** goes in the install queue, which starts preparing the change
  right away. You confirm with your password, as for any app. The app takes
  over once it is installed, with no restart.
- **A Flathub app** (one NixOS has no prebuilt package for, such as
  Thunderbird, Amberol or Zen Browser) installs for your account with no
  password, then takes over.
- **Gmail** and **Outlook** in your browser handle email links with nothing
  to install. Cybex OS ships the two hidden handlers
  (`cybexos-mail-gmail.desktop`, `cybexos-mail-outlook.desktop`). They open a
  new message, with the link's recipients, subject and body, in the selected
  browser.

A choice that waits for its app is kept by `cybexos-apps`, so closing Software
or restarting the shell loses nothing. It applies the next time the app is
there, within a week (on Arch Linux, after a restart). Software drops it when the install fails or the app is
taken out of the install queue. Each switch shows a note with **Undo**, which
puts back what was there before. **Reset to Cybex picks** appears once any
job differs from Cybex OS's pick: it forgets this account's choices and
leaves installed apps installed. The app that did a job before stays
installed. An app's own page offers the same switch: "Use Firefox as your web
browser?".

The curated lists live in `desktop/software/sources.json` (see
`desktop/software/README.md`). The catalogue generator keeps an option only
while NixOS has it prebuilt, it is an unfree vendor download or Cybex OS's own
package, or Flathub has it.

### Browsers and password managers

**Welcome → Apps** and **Software** share the same choices. Google Chrome
and 1Password are the initial pair with proprietary apps enabled. Otherwise
you start with Firefox and no password manager. Choose **None** to keep the
password manager shortcut from opening an app. This leaves your vaults and
other applications alone.

### Ardia

**Ardia** comes from [its official Linux release](https://ardia.dev/downloads/),
the same checked download on both bases. Super+Shift+B opens a private window.
Web apps open as ordinary pages in Ardia.

Choose **Stable** or **Nightly** in Welcome or in Software's browser picker.
Nightly brings new features and fixes first, with less testing, and takes the
stable releases in between too. A computer has one of them, and both use the
same profile. You can go from Stable to Nightly at any time. Going back works
once Stable is as new as your Nightly: an older browser
[can't open a profile a newer one has used](https://ardia.dev/docs/install).
The packages are `ardia` and `ardia-nightly`.

Updates come through Cybex OS, not Ardia's own updater. On NixOS, the computer
finds new versions on your channel itself, as it does for Brave Origin
([app updates](updates.md)). On Arch Linux, both channels move with Cybex OS's
own packages, so a Nightly there can be some days old. Ardia may announce a
version before it reaches you, and then says to update it where it was
installed: that is Cybex OS's Software Update. Don't add Ardia's own pacman
repository or flake beside it.

What Cybex OS sets up for Ardia, following
[Ardia's Linux guide](https://ardia.dev/docs/linux):

- **1Password.** 1Password links only to browsers it knows, and Ardia is not
  one of them. Its name is in `/etc/1password/custom_allowed_browsers`, so the
  extension unlocks with the 1Password app. On NixOS, a personal module can add
  lines to that file; on Arch Linux, lines you add yourself stay.
- **Saved passwords** are kept in the GNOME keyring
  (`--password-store=gnome-libsecret`), as in Chrome. Before Ardia shows one,
  Polkit asks for your password or fingerprint.
- **The sandbox** gets its AppArmor profile.
- **Policies and extension hosts** are read from `/etc/chromium`, and hosts
  also from Chrome's folders, so Claude in Chrome and ChatGPT arrive as in
  the other Chromium browsers.

### Browser integration

With proprietary applications, **Google Chrome** is the Cybex pick for the
browser: Google account sign-in and sync work in it, and the Claude and
ChatGPT extensions support it. Without them, Firefox is. Chrome is Nixpkgs'
`google-chrome`, started with `--password-store=gnome-libsecret` so saved
passwords stay in the GNOME keyring on Hyprland; its wrapper follows the
session's `NIXOS_OZONE_WL` to run on Wayland.

Choose a password manager for your account in Welcome or Settings. For a
supported browser, open its extension page and approve the installation in
that browser profile. Chrome, Brave Origin, Ardia, Vivaldi and Chromium use
the Chrome Web Store. Firefox, LibreWolf and Zen use Mozilla Add-ons. **None**
opens no extension page. Changing managers leaves extensions you installed
yourself in place. Disable an old extension in the browser if both offer to
fill passwords. If the browser removes an earlier policy-installed 1Password
extension after an update, you can add it again from the store.

1Password, Bitwarden and Proton Pass let you sign in within the extension.
Desktop unlock depends on the browser and manager. For **KeePassXC**, open
**Settings → Browser Integration** in KeePassXC, enable your browser and
unlock your database. For Ardia, select Chromium. If Brave Origin cannot
connect, use KeePassXC’s custom Chromium browser option with the folder
`~/.config/BraveSoftware/Brave-Origin/NativeMessagingHosts`.
Click **Connect** in KeePassXC-Browser and approve the connection in
KeePassXC. The extension
needs a local connection to KeePassXC, so the picker skips it for sandboxed
browsers such as Zen.

Chrome, Chromium and Brave Origin read the same enterprise policy file,
`cybexos.json`, from their own folders (`/etc/opt/chrome`, `/etc/chromium` and
`/etc/brave`, each under `policies/managed`). It installs Claude in Chrome
and ChatGPT so their agents can use the browser. Both arrive on their own
(`ExtensionSettings`, `normal_installed`) and can be turned off like any other
extension. It also restores the last session on start, sets the spelling
language, and turns off `DefaultBrowserSettingEnabled`: Software and Settings
choose the default browser, so no browser makes itself the default when it
starts or offers to. Administrators change it with
`cybexos.browser.policies`; Cybex OS's values are defaults, so a personal
module's own value wins. 1Password's native messaging host is declared in
`/etc/opt/chrome/native-messaging-hosts` and
`/etc/chromium/native-messaging-hosts` (which Brave Origin and Ardia read),
pointing at the NixOS setgid helper.

**Brave Origin** is offered in the browser picker as an install, downloaded
from Brave like a vendor app and kept current by Cybex OS. Installing it
removes nothing: Chrome stays, and Brave's profile in
`~/.config/BraveSoftware` is used again if Brave comes back.

### Terminals and the Cybex theme

Kitty, Ghostty, Alacritty and foot all follow the shell's appearance: its
colours, its sixteen terminal colours and its text size. Each account gets a
small configuration for them at sign-in, only where it has none of its own.
Those files include Cybex OS's defaults (`desktop/defaults/`) and the
generated theme in `~/.local/state/cybexos/theme/`:

- `~/.config/kitty/kitty.conf`;
- `~/.config/ghostty/config`, which loads the defaults, then the theme, then
  your own `~/.config/ghostty/personal.conf`;
- `~/.config/alacritty/alacritty.toml`;
- `~/.config/foot/foot.ini`.

Kitty and Ghostty windows change with the appearance at once (SIGUSR1 and
SIGUSR2). Alacritty reloads the file itself. foot uses it for each new window.

### Apps and the Cybex theme

GTK 3, GTK 4 (libadwaita) and Qt apps take the shell's accent, surfaces and
dark or light mode too, theme packs included. The shell writes them into
`~/.local/state/cybexos/theme/` (`desktop/quickshell/scripts/theme_gtk.py`
and `theme_qt.py`):

- `gtk-3.0.css` and `gtk-4.0.css`, the colours adw-gtk3 and libadwaita draw
  with. `~/.config/gtk-3.0/gtk.css` and `gtk-4.0/gtk.css` import them.
- `qt/colors.conf`, a colour scheme, and the settings for qt5ct (Qt 5) and
  qt6ct (Qt 6) in `~/.config/qt5ct/qt5ct.conf` and `qt6ct/qt6ct.conf`: Fusion
  in those colours, the shell's interface and monospace fonts at its text
  size, Adwaita icons, and Open and Save dialogs through the portal (Folio).
  The session sets `QT_QPA_PLATFORMTHEME=qt5ct`, which both read.

Those four files in `~/.config` are Cybex OS's only while their first line
says so. The shell writes one only where you have none, and never replaces
one of your own or a link. To make one yours, delete that line, or save in
qt5ct or qt6ct; Cybex OS then leaves it alone. Your rules after the import in
`gtk.css` win over the shell's colours.

Qt apps restyle a few seconds after the appearance changes. GTK apps take new
colours when they next start; a libadwaita app left open across a switch
between dark and light shows libadwaita's own colours for the new mode until
then. Apps started from the shell (launcher, dock, Settings, files and links)
get the session's Qt theme, not the shell's own.

GTK's interface face, Adwaita Sans, is installed, and it is also what
"sans-serif" means to every app (`fonts.fontconfig.defaultFonts`). Monospace
text, GTK's included, uses the terminals' JetBrains Mono, and emoji Noto
Color Emoji. These are defaults: a personal module's own lists, or your own
GTK font setting, win.

xdg-terminal-exec passes Cybex OS's window options (title, app ID, working
directory, keeping the window open after a command) only to terminals whose
desktop entries declare how. Alacritty's and foot's don't, so `cybexos-apps
terminal` gives those two their own `--title`, `--class`/`--app-id`,
`--working-directory` and `--hold` options. Update and maintenance windows
therefore stay open in every listed terminal.

### How defaults apply

**Settings → Applications** chooses among the apps already installed for the
same ten jobs. **Choose in Software…** opens the picker above to install
another. Both use GIO's standard MIME associations (`inode/directory` for
files, `x-scheme-handler/mailto` for email, the common audio types for music)
and `xdg-terminal-exec`'s terminal preference list. System defaults are
fallbacks; unrelated personal associations remain intact. A missing saved
choice is retained and shown as unavailable, while an available application
handles launches. An explicit association changed outside Settings takes
precedence.

Cybex OS's browser, terminal and Files shortcuts, agent windows, maintenance
and firmware terminals, web apps and dock suggestions use the same defaults.
Super+E opens the selected file manager (`cybexos-apps files`). Chromium-based
browsers (Chrome, Brave Origin, Chromium, Vivaldi) open web apps in app mode;
other browsers open their URL normally. Private browsing uses the selected browser's
advertised desktop action; unsupported private actions produce a notification.
Explicit `VISUAL`/`EDITOR` values and personal shortcuts retain their
precedence. Arguments are passed as argv, including filenames and URLs
containing spaces; they are not shell code.

### Files and Open and Save dialogs

Cybex OS's file manager is Folio, listed as **Files**: Omarchy's file manager,
built from its pinned release (`nix/packages/folio.nix`). It follows the
shell's colours (`desktop/quickshell/scripts/theme_folio.py`), language and
text size, and answers "Show in folder" (`org.freedesktop.FileManager1`).
Space previews a file; `?` lists its other keys.

It is also every app's **Open and Save dialog**: xdg-desktop-portal's file
chooser is Folio (`folio chooser`), floating and centred over the desktop.
GTK 4, Chromium-based browsers, Electron apps and Flatpak apps ask the portal
on their own; Qt apps do through qt5ct and qt6ct's `standard_dialogs`
setting (the shell itself keeps Qt's own theme); Firefox through its
`widget.use-xdg-desktop-portal.file-picker` policy. GTK 3 apps keep GTK's own
dialog: `GTK_USE_PORTAL` would also send every link and file they open through
the portal's app chooser. The dialog opens as a window of its own, not
attached to the app that asked, and leaves out the extra choices some apps
add to their dialogs (an encoding, say). The portal's **Open With** app
chooser is GTK's, not Folio's.

The `cybexos-apps` helper offers:

- `status`;
- `set ROLE DESKTOP_ID [--when-installed]`;
- `reset ROLE` (back to Cybex OS's pick) and `cancel ROLE` (forget a waiting
  choice);
- `browser` and `browser --private`;
- `webapp URL`;
- `terminal [OPTIONS] [-- COMMAND ARGS…]`;
- `files [PATH…]`;
- `edit FILE…`;
- `mailto gmail|outlook [ADDRESS]`.

`cybex software catalogue`, `list`, `search QUERY`, `check ATTR…`,
`stage JSON` and `request ID` expose the native package workflow for
scripting.
