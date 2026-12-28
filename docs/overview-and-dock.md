# Window overview, dock and top processes

Four ways to find and manage what is running. The overview, the window switcher
and the process list ship on; floating workspaces show the dock automatically.

## Window overview

`Super+Tab` opens the overview on the focused screen. A three-finger swipe up
on the touchpad, and `cybexos-runtime ipc overview toggle` (also `open` and
`close`), open the same overview.

On the touchpad it goes along with your fingers: the windows move towards
their previews as far as you swipe, and three fingers down bring them back.
Let go and the overview finishes what you began, or goes back after a small
movement. It takes no key or click until then. Hyprland tells the shell what
the fingers do (`desktop/hypr/input.lua`), and `Common/Overview.qml` decides
the rest. **Reduce motion** opens and closes it once you have let go.

Behind it is your wallpaper, out of focus and darker, or lighter in light
mode. A strip across the top shows the workspaces, each with its windows where
they are and the icons of minimized ones. Select a workspace to see its windows
at a larger size, in screen order. Click the selected workspace again to go
there. **New**, at the end, makes a workspace (`Ctrl+N`). Scratchpads and
special workspaces stay out of the strip.

- Click a window or press `Enter` to focus it. Middle-click closes it.
- The chosen window has buttons to minimize (`Ctrl+M`), maximize or restore
  (`Ctrl+Enter`) and close it (`Ctrl+W`).
- Point at a workspace to see its layout. Click that, or press `Ctrl+L`, for
  the next one.
- Arrow keys and `Tab` move between previews. Up from the top row reaches the
  strip. Use Left and Right there, then Down to return to the previews.
  `Page Up` and `Page Down` switch the workspace being previewed.
- Type to search every workspace by title or application. Each result shows its
  workspace. Escape clears the search first, then closes the overview.
- Drag a preview to another workspace to move it. Dropped on an edge of the
  workspace it takes that half; dropped on **New** it goes to a new workspace.
- On an empty desktop, **Open an app** opens the launcher.

Only the large previews follow their windows; the strip shows them as they were
when the overview opened. The wallpaper is blurred once, not for every frame.
Choosing a window hands input back immediately as its preview glides into
place. **Reduce motion** keeps a short fade and removes the glide.

## Window switcher

`Alt+Tab` goes to the window you used before. Keep holding `Alt` to see all of
them, the last used first: `Tab` and `Shift+Tab` walk on, the arrow keys go any
way, and letting go of `Alt` takes you there. Each card shows the window as it
is now, its title and its workspace. Click one to go to it, or middle-click to
close it. `Escape` goes nowhere.

Up to six windows stand three across. With more there are more columns, then
smaller cards, and only when those would get too small do the rows scroll.

## Saved desktops

Choose **Saved** in the overview or press `Ctrl+S` there. You can
also open **Settings → Workspaces & dock**. Enter a name such as Development
and press **Save**. Choose **Open** to return to it, or select it under
**Open at sign-in** to reopen it each time you sign in. Choose **None** to
stop. Replacing a desktop updates its saved arrangement. Removing one leaves
its windows open and clears its sign-in choice.

Opening a desktop reuses matching windows and starts missing apps, beginning
with the focused app and the visible workspaces. Windows move into place as
they open, even when another app is slow or missing. Cybex OS restores
numbered workspaces, their layout modes and the positions and sizes
of floating windows. Those positions scale to the available space. If a
screen is missing, the desktop uses a connected screen. Your per-screen
workspace assignments take priority. Hyprland arranges the tiles, so exact
splits can differ. Other apps stay open.

Save documents separately. Apps decide which files and tabs to reopen.
Terminals such as Kitty can reopen in the saved folder when the helper can
identify one shell per window and that folder still exists. The default Kitty
windows share a process and keep their own folders. A window with several
tabs can have more than one folder, so the desktop leaves it up to the
terminal. Cybex OS never replays commands.
Grouped, pinned and hidden windows, special workspaces and apps without a
matching launcher are left out. A desktop can hold up to 100 windows.

The private file `~/.local/state/cybexos/sessions.json` holds the arrangements
for this account, including terminal folders. You can also ask
[Ask Cybex](assistant.md#desktop-tools) to “Open my Development workspace.”

## Launcher

`Super+Space` opens the launcher on **Apps**: the six you use most on top, and
all of them from A to Z below. Walk them with the arrow keys and press `Enter`,
click one, or press `Alt+1` to `Alt+6` for the top row. `Enter` on an app that
is open already goes to its window (a dot beside its icon says it is);
`Shift+Enter` opens a new one. An app with keys of its own shows them in the
foot while it is chosen.

It is drawn from the panels' pieces
([shell-states.md](shell-states.md#popovers);
[before and after](measurements/update-launcher-2026-12-28/README.md)). What is
chosen is a raised tile, with a line around it only in high contrast. A setting
wears its page's colour, an action its group's and a file the colour of its kind
(`LauncherProviders.markTint`).

Whatever you type there is looked for everywhere, and `Enter` takes the best
match:

- **Apps** by name, by their first letters (`vsc`) or by what they are
  (`browser`). A name one typing error away (`crome`) is found as well.
- **Settings** and **actions** by the words you would use: `wifi`, `dark mode`,
  `screenshot`, `lock`.
- **Sums**, without a `=`: `23*8.25`, `15% of 240`. `Enter` copies the answer.
- **Files** wait for you to choose *Search files*; your home folder is never
  searched unasked.
- When nothing matches, **[Ask Cybex](assistant.md)** offers to take the words
  as a question.

The other tabs, **Files**, **Actions**, **Clipboard** and **Emoji**, search only
their own. `Ctrl+Tab` or a click changes tab and keeps what you typed. In Files,
results appear as they arrive, and `Enter` while typing opens the first match
for the current text.

`Ctrl+K`, a right click or **More** shows what else you can do with a result:
open a new window or an app's own actions, keep an app in **Most used**
(`Ctrl+P`), show a file in its folder (`Ctrl+O`), copy its path, pin or remove a
clipboard entry.

**Emoji** shows the ones you used last, then every group; the buttons above the
grid jump to one. Search by name or by meaning, in English or Dutch: `love` and
`liefde` both find ❤️. An emoji with a skin shows its tones below the grid:
click one, or press `Ctrl+T`, and that is the tone from then on. The list is
bundled (`desktop/quickshell/assets/emoji`) and rebuilt with
`scripts/update-emoji`.

A first character still goes straight to a place: `/` files, `!` actions, `;`
clipboard, `:` emoji, `=` a sum, `>` a command, `$` open windows, `@` the web.

## Dock

The dock appears automatically on each screen whose current workspace uses
the Floating layout. Switching that screen to Tiled or Scrolling removes its
dock. **Settings → Workspaces & dock → Dock → Show in all layouts** also shows it in other
layouts; existing saved choices for that switch are retained. Auto-hide is
available in either case, and changing layout never changes your pins.

It sits centred at the bottom of the screen and shows pinned apps first,
then other running apps, with a line between them. A running app has a dot
under it; the focused app stands on a tile and has a wider accent mark. The icons lift towards the pointer
while the click targets stay still. Reduce motion, high contrast and power saver
turn off the lift.

An app you start breathes gently until its first window opens, for eight
seconds at most, and then its dot grows in. The icon of an app that isn't
pinned grows in while the others move aside, and shrinks away when its last
window closes. When you minimize a window, it shrinks into its app's icon, and
the icon dips as it arrives; bring it back and it grows out of the icon again,
to exactly where it was. A window you start from an icon grows out of that icon
too. Reduce motion, power saver and Game mode keep the icons still and leave
the flights out. The shell says where its icons are and
`desktop/hypr/window_flight.lua` passes that on to the titlebars plugin, which
draws the flight.

On a screen without a dock, as with Tiled and Scrolling, a minimized window
goes into the number of its workspace on the bar. The number gets a dot for
each window put away there, up to three; its tooltip counts them all. Click the
number of the workspace you are on and the window you put away last grows out of
it again, then the one before.

- Click an app to open it, switch to its last-used window, or cycle through
  its windows when one is already focused.
- Middle-click opens a new window.
- Right-click for its menu. It lists the app's windows, each with a small
  picture: click one to go there, also when it is minimized. The button at the
  end of a line minimizes that window. Below them are **New window**, **Keep in
  the dock** or **Remove from the dock**, and closing its windows. That asks
  each window to close, as its title bar does, so applications still ask about
  unsaved work.

Until you keep or remove something, the dock suggests your default browser
(Google Chrome with proprietary applications, Firefox without), file manager
and terminal. Pins are desktop entry ids stored in `dockPinned` in
`~/.config/cybexos/shell.json`. A pinned app that is not installed is not
shown, but it stays pinned.

Browser web-app windows, including Chrome's and Brave's URL-based app windows, match their
installed web-app launcher so the dock uses the app's name and saved icon and
can pin or relaunch it. Different app paths on the same host stay separate;
ambiguous matches keep the normal window fallback.

With **Auto-hide** on, the dock slides away when the pointer leaves it. Point
at the bottom edge where it was to bring it back. Without auto-hide, tiled
windows stay clear of it.

When the bar is at the bottom, the dock sits above the bar and never covers
it. In that layout the dock does not reserve space of its own: two reserved
zones on the same edge would be ordered by the compositor, and a hotplug
could put the dock under the bar.

## Top processes

The Control Center's Overview tab ends with the five busiest processes,
under the system summary and its CPU and memory meters. When the drawer is
short (a 1280×720 laptop) it lists three, decided from the drawer's height so
the list does not jump as other cards come and go. **CPU** and **Memory**
choose the ranking. CPU is each process's share of the whole machine since the
previous reading, on the same scale as the CPU meter. The list is read every
two seconds only while it is on screen, by one short-lived helper
(`desktop/quickshell/scripts/processes`) that uses shell builtins only. Hide it
under the Control Center widget's **Overview** settings (**Top processes**).

The × on a row ends one of your own processes after a confirmation. It shows
while the pointer is over the row, while it has keyboard focus (Tab reaches
it), and on the row a confirmation is about. The confirmation names the process
and its ID and warns that unsaved work may be lost; it acts on that process,
whatever the list shows by then. The shell sends SIGTERM so the application can
save and quit. If it is still running three seconds later, the list offers
**Force quit** (SIGKILL). Both signals check the process's start time, so a
process ID reused in the meantime is never signalled. Processes that belong to
other users have no end button, and neither do processes whose end would end
the session or the shell (Hyprland, systemd, Xwayland, the lock screen and the
shell itself).

**Open system monitor** opens `btop` in your terminal, as `Super+Shift+T` does.

## Verification

Node tests cover the pure rules: `overview-helpers`, `dock-helpers`,
`process-list-helpers` (including the helper script against the live `/proc`)
and `window-commands`. `desktop-navigation.test.cjs` covers the QML lifetimes
and wiring. The real-engine lifecycle harness builds the overview view on an
empty desktop and runs two samples of the process list. `tests/window-views.py`
drives the window switcher, the dock's menu and the overview with pointer and
keys over stand-in windows, and `nix/tests/screen-cover.nix` lets each of them
take a real Hyprland session to another window.
The shared NixOS module checks checks that both installation paths ship the
same files and defaults. Live behaviour still needs checking on a Hyprland
session: drag-to-move, multi-monitor tiles, dock auto-hide
over a bottom bar and the feel of the touchpad gesture on a real touchpad.

The 2026-10-21 development-session check verified automatic dock appearance
on an empty Floating workspace, removal on Tiled and Scrolling, and the
all-layout override. The running Brave WhatsApp window resolved to its
WhatsApp launcher, name and saved icon; a dock-only capture confirmed the
rendered icon. The test restored the temporary workspace override and focus,
left pins and auto-hide unchanged, and finished with one service-owned
Quickshell process and a clean current-invocation journal. This was a live
desktop check, not an ISO build or an end-to-end installation qualification.
