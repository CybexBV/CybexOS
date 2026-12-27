# Omarchy plugin compatibility

Cybex OS supports all six Omarchy plugin kinds: **bar-widget, service, panel,
overlay, menu, and replacement bar**. Packages using the implemented host
contract can run unchanged. This includes the tested upstream Pomodoro widget,
Media service/widget, and Bar replacement. It is not a guarantee that every
Omarchy plugin or built-in desktop integration works.

The host contract (manifests, lifecycle, IPC, bars) targets Omarchy commit
[`60663faf8764253646f1d6166e864b608d4a0fa1`](https://github.com/omacom/omarchy/tree/60663faf8764253646f1d6166e864b608d4a0fa1),
inspected on 2026-09-19. The shared kit that plugins import (`qs.Commons`,
`qs.Ui`) also carries the later symbols listed under
[Later upstream API](#later-upstream-api), compared on 2026-12-17 with the
`quattro` branch at
[`29239a5bd91041f408aa17ce07e92cb4f918c2bb`](https://github.com/omacom/omarchy/tree/29239a5bd91041f408aa17ce07e92cb4f918c2bb)
(2026-12-16, about 2,850 commits later). Upstream's `schemaVersion: 1`
describes manifest structure; it does not freeze the host API across future
upstream releases.

## Compatibility assessment

The implemented contract targets the exact revisions above. Future Omarchy
changes require an explicit API comparison and runtime qualification; a moving
default branch is not the compatibility boundary.

| Capability | Assessment against that upstream revision |
| --- | --- |
| Six plugin kinds, defaults, service/UI lifecycle, repeated widgets, replacement bars | Implemented, with representative fixtures and the limits below; not universal package compatibility |
| Git package management | `add`, `update [--preview]`, and `remove`; candidate manifests/entrypoints are validated before installation or fast-forward. Dirty/diverged checkouts are rejected; settings and data survive removal |
| Built-in customization | `clone <id> <new-id> [--edit]`, with `--from <omarchy-checkout>` for built-in manifests and `clonePaths`. Installed originals are disabled and restored when the clone is removed. Native Cybex OS built-ins are not replaced by Omarchy clone IDs |
| Management menus | Settings → Plugins supports trusted Git installs, enable/disable, update preview/update, clone and confirmed removal; built-in imports from an Omarchy checkout use the CLI |
| Code reload | Two-second discovery refresh detects package edits and loads versioned snapshots, including relative QML/JS imports. `keepLoaded` services survive code reload; disable/re-enable or `plugin restart` recreates them |
| Shell IPC | Added configuration/theme refresh, placement and settings mutations, panel toggling, transparency and geometry methods. Mutations are queued, and Cybex OS schemas/validation differ; this is not exact signature/result parity |
| First-party integrations | Full bars receive narrow idle, nightlight, notification and media adapters backed by Cybex OS. Authentication, Omarchy commands and external backends are not supplied |
| Newer plugins | A package that uses a later upstream symbol Cybex OS lacks gets one diagnostic naming it, in `cybex plugin list`, at `add`/`update`, and in Settings → Plugins ([details](#later-upstream-api)) |
| Manifest acceptance | Stricter here, not identical. For example, Cybex OS requires an ID beginning with a letter, while upstream's package CLI also accepts a leading digit; Cybex OS also requires entrypoint keys to exactly match declared kinds |

The lack of a marketplace is a local limitation, but is **not established as
a parity gap** by this upstream revision. Its plugin catalogue enumerates local
packages and its management menu handles enable/disable/clone/remove.

Implemented commands and menus share the existing locked preference writer.
Package updates never run plugin installers or Git hooks. Git preview reports
changed files; validation covers manifests and entrypoint paths, not arbitrary
QML behavior or plugin dependencies. Runtime failures remain visible through
plugin diagnostics and replacement-bar fallback.

Comparison sources at the pinned revision:
[shell contract](https://github.com/omacom/omarchy/blob/60663faf8764253646f1d6166e864b608d4a0fa1/docs/omarchy-shell.md),
[package updater](https://github.com/omacom/omarchy/blob/60663faf8764253646f1d6166e864b608d4a0fa1/bin/omarchy-plugin-update),
[clone command](https://github.com/omacom/omarchy/blob/60663faf8764253646f1d6166e864b608d4a0fa1/bin/omarchy-plugin-clone),
[management menu](https://github.com/omacom/omarchy/blob/60663faf8764253646f1d6166e864b608d4a0fa1/bin/omarchy-menu-plugin),
and [service proxies](https://github.com/omacom/omarchy/blob/60663faf8764253646f1d6166e864b608d4a0fa1/shell/services/PluginFirstPartyServiceApi.qml).

Current NixOS validation and its limits are recorded in
[the validation record](validation.md). Historical source counts do not qualify
the current installed desktop.

## Install and configure

Install a trusted package with `cybex plugin add <git-url-or-local-repository>`,
then enable it, or put a complete plugin checkout in
`~/.local/share/cybexos/plugins/<manifest-id>/`. The directory must match
its manifest ID. Preserve the manifest, QML, relative imports, scripts, and
assets. No manifest conversion or Omarchy installation is required. Packages
are trusted executable QML running as the desktop user; they are not sandboxed.
Enabling a package does not run its installer or install its dependencies.

For the tested `markbus-ai/omarchy-pomodoro` package:

```bash
cybex plugin enable markbusking.pomodoro --section right --width 90
cybex plugin set markbusking.pomodoro workMinutes 25
cybex plugin set markbusking.pomodoro sound false
cybex plugin list
```

### Declared settings

Upstream schema 1 defines no settings format, so Cybex OS reads an optional
`barWidget.schema` array, the convention used by packages such as
`digitalpals.model-usage` (a [Cybex OS plugin](#cybex-os-plugins)). The widget's settings dialog (Settings → Bar & Control Center →
the widget) draws each entry as an ordinary settings row, with its `label`,
`description`, a changed-value mark, and a reset to its default:

| `type` | Extra keys | Control |
| --- | --- | --- |
| `boolean` | | Switch |
| `enum` | `options` | One-of-many picker |
| `multiselect` | `options`, optional `noSelectionText` | Toggle chips |
| `integer`, `number` | `min`, `max`, optional `step` | Slider when both bounds are set, otherwise a validated number field |
| `string` | | Text field |

Every entry needs a `key`; `label` falls back to the key. `options` are strings
or `{ "value", "label" }` objects. The default is the entry's `defaultValue`,
else `barWidget.defaults[key]`. An entry with an unknown type or no options,
or whose saved value its control cannot show exactly (wrong type, an undeclared
option, a number out of range), is not drawn as a row. That key, and any saved
key the schema does not mention, stays in the dialog's raw JSON editor, so no
saved value is hidden. The schema is presentation only: the CLI and IPC still
accept any JSON value. Cybex OS's own `apiVersion` manifests can declare the same
`barWidget.schema`; their defaults come only from each entry's `defaultValue`.

Preferences apply at once. Package code refreshes within two seconds while
Settings is open and within five minutes otherwise; `cybex plugin update`
reloads at once, and `cybex plugin reload` requests an immediate scan through
the running shell. `cybex plugin restart` explicitly restarts the managed
`quickshell.service`.
Disable with `cybex plugin disable <id>`; files and preferences remain.

Manage packages in **Settings → Plugins**, or from the CLI. The page
links the community directory at <https://plugins.omarchy.org/>; its Source
field takes a Git URL, a local path, or the whole `omarchy plugin add <url>`
command the directory hands out (the command words and flags such as
`--enable` are dropped, so the package still starts disabled).

```bash
cybex plugin update markbusking.pomodoro --preview
cybex plugin update markbusking.pomodoro
cybex plugin clone markbusking.pomodoro personal.pomodoro --edit
cybex plugin remove personal.pomodoro
# Import a built-in from a trusted checkout of the pinned upstream revision:
cybex plugin clone omarchy.spacer personal.spacer --from ~/Code/omarchy
```

`cybex plugin list` also lists removed packages whose settings it keeps, as
**removed (settings retained)**; reinstalling one restores them.

Disabling or removing a plugin ends its QML, its timers and any `Process` it
runs through the shell, but not programs it started that keep running on their
own (a browser engine, a daemon). `cybex plugin remove <id>` looks for this
user's processes whose command line names the plugin's package, data or
snapshot directory (also as a `file://` URL, and an earlier session's snapshot
folder that is gone already) and reports them, with their command lines; in a terminal it asks whether to
stop them, and `--stop-processes` stops them without asking (SIGTERM, then
SIGKILL after three seconds). It signals a PID only while its start time still
matches, so a process that ended in the meantime is never confused with a new
one. Anything naming those folders counts, an editor with a file from the
plugin's data folder open included, so read the list first. Settings → Plugins shows the same report after Remove.
Disable does not look; stop such programs yourself or remove the plugin.

Cloning copies settings, enables the new ID and disables an installed original.
Removing the clone restores the original's previous enablement and selected-bar
state. Removing any package preserves its preferences and persistent data.
Clones are editable copies without Git history; update their source explicitly.
Enabling a built-in import does not install its operating-system dependencies.

Hot reload uses snapshots under `$XDG_RUNTIME_DIR/cybex-plugin-code/`, keyed by
shell PID/start time and package fingerprint. Old snapshots remain for the
session so retained services can still read their original assets; later scans
remove dead sessions, and logout clears the runtime directory. Original package
paths and persistent data remain user-owned. Ordinary settings edits preserve
service/widget state. Package edits recreate UI and non-`keepLoaded` services;
plugins must persist state they need across those events. Editing a symlink's
external target is not watched; keep executable dependencies inside the package.

Placement supports `--section left|center|right`, `--width 24..320`, and
integer `--order`. Omarchy widgets default to their manifest's `defaultSection`
or center. Native API 1 widgets default to right. The native bar bounds each
section's plugin space and reports overflow instead of covering built-ins.

For a widget whose manifest declares `barWidget.allowMultiple: true`:

```bash
cybex plugin instance example.widget work --section left --width 100
cybex plugin instance example.widget personal --section right --width 100
cybex plugin set example.widget label '"Work"' --instance work
cybex plugin merge example.widget '{"label":"Personal"}' --instance personal
```

Named instances replace the implicit single instance and appear on each output.
They inherit plugin defaults/base preferences, with independent overrides.
Remove one with `cybex plugin instance example.widget personal --remove`.
Removing the last returns to the implicit single instance. These commands do
not enable a disabled plugin; enable it separately.

A plugin declaring a `bar` entrypoint can replace the native bar:

```bash
cybex plugin bar omarchy.bar --position top
cybex plugin bar omarchy.bar --position left
cybex plugin bar native
```

The selected replacement receives a catalogue and layout of enabled Omarchy
widgets. Native bars are retired while it is active. A construction failure
restores the native bar and exposes an error. Top, bottom, left and right are
supported by the tested upstream replacement; position is its configuration,
not a change to Cybex OS's native bar preference.

## Cybex OS plugins

Six widgets that used to be built into the bar are Cybex OS plugins now
(owner's decision, 2026-11-24): niche ones that suit a separate release
schedule better than Cybex OS's own. Each lives in its own repository, has its
own version, and installs like any other Omarchy schema-1 package.

| Plugin | ID | Repository |
| --- | --- | --- |
| Model Usage | `digitalpals.model-usage` | <https://github.com/DigitalPals/omarchy-modelusage> |
| GitHub | `digitalpals.github-inbox` | <https://github.com/DigitalPals/cybexos-github> |
| T3 Code | `digitalpals.t3code` | <https://github.com/DigitalPals/cybexos-t3code> |
| Hermes Agent | `digitalpals.hermes` | <https://github.com/DigitalPals/cybexos-hermes> |
| Fusebox | `digitalpals.fusebox` | <https://github.com/DigitalPals/cybexos-fusebox> |
| Remote Server | `digitalpals.remote-server` | <https://github.com/DigitalPals/cybexos-remote-server> |

Settings → Plugins lists them under **Cybex OS plugins** with an Install
button each (the list is `desktop/quickshell/Common/CybexPlugins.js`). Install
does what these commands do, then the widget waits in the Bar page's Add
widgets tray:

```bash
cybex plugin add https://github.com/DigitalPals/cybexos-hermes
cybex plugin enable digitalpals.hermes
```

Shell settings schema 36 drops these widgets' layout entries from
`~/.config/cybexos/shell.json` on its next save and keeps their options
there. Installing one from **Settings → Plugins** merges the options the
built-in widget had saved into the plugin's settings (`cybex plugin merge`),
so a Remote Server host, a Fusebox URL or a GitHub watch list carries over.
From the command line, run `cybex plugin merge <id> '<json>'` yourself. A
`shell.json` that still names them loads as before, without them. The T3 Code desktop app stays part of the developer tools.

## Host contract

| Area | Implemented behavior |
| --- | --- |
| Manifest | Schema 1, all six kinds and combinations; `entryPoints` must exactly match kinds (`bar-widget` maps to `barWidget`); every referenced QML file validated |
| Paths and identity | Directory matches ID; ASCII letters, digits, dots, underscores and hyphens; no `..`, absolute entrypoints, missing files or escaping entrypoint symlinks |
| Widget injection | `bar`, `moduleName`, `settings` supplied at creation; native API 1 remains unchanged |
| Other entrypoints | Optional `shell`, `manifest`, `pluginRegistry`, `barWidgetRegistry`, `omarchyPath`, `barConfig`, `settings`, `service` injected after construction, matching upstream |
| Services | One shared instance per enabled package; own-service lookup and clone alias; service retained across preference updates and shared across outputs; `keepLoaded` services also survive code reload |
| Panels, overlays, menus | Lazy creation, `open(payloadJson)`, `close()`, `summon`, `hide`, `toggle`, `isPluginOpen`, `call`; `keepLoaded` retains closed entries; otherwise hiding destroys them |
| Combined kinds | Service and widget can coexist with UI; lifecycle routing chooses panel, then overlay, then menu when several UI kinds are declared |
| Settings | Defaults plus persisted values; locked atomic merge writes; native-bar instances write their own overrides; unrelated fields preserved |
| Replacement bar | Component catalogue, metadata, layout, orientation, scoped UI controls and bar-config mutation; repeated widgets supported; omitted layout widgets hidden without stopping their services |
| Menus | Application listing, basic name/subtext search, icons and launch through Quickshell desktop entries; `appsChanged` notification |
| UI | All 35 QML components from the pinned upstream `Ui` directory, including forms, popups, sliders, media backgrounds and speed-test overlay, plus eight later ones (see [Later upstream API](#later-upstream-api)) |
| Theme | `qs.Commons` Style, Color, Util and Border APIs, with Cybex OS palette/font/rounding and upstream role names/helpers; later I18n, Translations, WatchedFile, IpcRegistry and ShellIpc |
| IPC | `shell` target: `ping`, `summon`, `hide`, `toggle`, `call`, `listPlugins`, `rescanPlugins`, `setPluginEnabled`, `enablePlugin`, `putBarWidget`, `moveBarWidget`, `setBarWidget`, `togglePanelAt`, `reloadConfig`, `applyTheme`, `toggleBarTransparency`, `listShellConfig`, `debugBarGeometry`; plugin-defined targets remain available |
| Helpers | Bundled `omarchy-shell` forwards IPC to the already-running matching runtime; `omarchy-notification-send` uses desktop notification D-Bus |

`OMARCHY_PATH` points to the bundled compatibility directory and its `bin`
directory is on the shell's PATH. It is not a complete Omarchy checkout.
The IPC helper supports `-q`, timeouts, and default `{}` payloads for summon
and toggle; it never starts another shell. `listPlugins` reports Cybex OS's
plugin descriptors and runtime errors, not an identical upstream JSON schema.

Ordinary plugins receive their own registry/service/settings access. A full
bar also receives the installed widget catalogue and can control enabled
plugin UI. It receives service-less facades for hosted widget entries, as in
upstream's third-party replacement-bar contract. Manifest-supplied internal
flags cannot make an installed package first-party or grant host capabilities.
These API boundaries do not sandbox trusted QML.

A preference change preserves running widget/service state. Changing
layout, enablement, or code can recreate objects; plugins must persist state
needed across those events. Native-bar Omarchy popups coordinate ownership
with Cybex OS popouts. Lifecycle failures are reported without intentionally
restarting the entire shell.

Preferences and package data stay in the existing user-owned roots described
in [the widget architecture](architecture/user-widgets.md), outside release
replacement and rollback. Bar configuration, instance names, sections, and
settings are saved in `plugins.json`; there is no second `shell.json` store.

## Plugin appearance

Native widget panels and shared Omarchy popup outer backgrounds inherit the
menubar's color and opacity, including glass mode. Inner cards, controls and
menus retain their own palette roles for contrast. Plugins drawing custom
windows still own their styling.

On the native Cybex OS bar, shared Omarchy `KeyboardPanel` and `PopupCard`
components share the native panels’ six-logical-pixel gap from the visible
menubar edge and screen sides. They remain centred on their widget (or the bar when `centerOnBar`
is set), including with a bottom bar. This applies to Model Usage without
editing its package. Replacement bars retain their existing popup spacing;
plugins that create their own windows control their own placement.


Native surfaces and Omarchy plugins share the font, logical-pixel sizing,
accessibility scale, spacing density, border and corner settings described in
[Shell typography](shell-typography.md). Appearance settings apply individually;
there are no appearance presets.

The defaults use Space Grotesk at 14px, standard spacing, no panel border
(light mode draws a 1px ink edge instead) and 16px panel corners. At the default accessibility scale,
Model Usage's `Style.space(420)`
is 490 logical pixels (980 image pixels on a 200% output). Qt applies monitor
scaling; the shell never multiplies geometry by monitor scale itself.

Settings → Appearance → Plugins provides an additional interface scale (75–200%). Border mode
**Shell** inherits the shared border; Accent/Subtle/Custom use the plugin width
and opacity overrides. Corner value -1 follows the shared panel corners; 0 is
square. Existing explicit plugin overrides are preserved until changed or reset. Scaling affects shared Omarchy UI, including bar widgets.

Advanced users can set `pluginThemeOverrides` in
`~/.config/cybexos/shell.json`, using flat Omarchy shell tokens:

```json
{
  "pluginThemeOverrides": {
    "popups.border": "#9ecbeb #a992e0 45deg",
    "popups.border-width": "2 1 2 1",
    "font.base-size": 14,
    "spacing.scale": 1.1
  }
}
```

Precedence: shared shell settings, plugin appearance overrides, explicit session
`applyTheme` imports, then persistent advanced tokens. Resetting Plugins clears
advanced tokens. An empty `applyTheme` palette/shell clears session imports and
restores live inheritance. `shell debugPluginTheme` reports effective native
and plugin sizing/borders. Omarchy theme files are not watched. Plugin-owned
hardcoded styles (such as Model Usage's inner usage-card borders) remain under
that plugin's control. Native critical-notification and keyboard-focus borders
retain their status indications.

## Later upstream API

Plugins in the community directory follow upstream's current shell, not the
pinned commit. Comparing upstream `shell/Commons` and `shell/Ui` at `quattro`
`29239a5b` with the vendored copies gives the following. Cybex OS ports what
only draws or computes; it does not port what needs Omarchy's own backends.

| Module | Ported | Not ported |
| --- | --- | --- |
| `Style` | `duration(ms)`, `easeOut`, `reduceMotion`, `touchpadScrollFactor`, `heroIconSlot`, `heroTitleInset(w)`, `bar.notchHeight`, `bar.iconSize`, the `bar.icon-*`/`status-slot` tokens | Hyprland polling (`refresh`, `applyBatchOptionsJson` and helpers), as before |
| `Util` | `itemContainsPoint`, `clampContentY`, `wheelScroll`, `mix`, `luminance`, `readingKey`, `notify` | `childEnvPrefix` and its use in `execDetached`/`execArgv` (Omarchy session variables); `barSections` and the six-section `normalizeLayout` (the native bar has three sections) |
| `Color` | `warning` (Cybex OS amber), `splashForeground`, `splashBackground`, `splashAccent` (the palette's own colors) | Upstream's `colors.toml` parsing changes; Cybex OS keeps its palette bridge |
| `I18n` | `t`, `tn`, `formatNumber`, `language`, `rightToLeft`, with upstream's English shell catalog and language registry. The language is `~/.config/omarchy/language` when present, otherwise the session's (Cybex OS's own shell language) | Other languages' shell catalogs: upstream's shell strings fall back to English |
| `Translations`, `WatchedFile` | Whole components: a plugin's own catalogs follow that language, for example its `nl.json` on a Dutch session | |
| `IpcRegistry`, `ShellIpc` | Whole components: a `ShellIpc` target answers `qs ipc` and the bundled `omarchy-shell`, first live copy only | Upstream's in-process socket answering; calls go through `qs ipc` |
| `AudioNodes`, `PulseAudio`, `UntypedInput` | | PipeWire node hints, `pactl subscribe` and `wpctl` input control |
| `InputDevices`, `InputMethodState` | | `inotifywait` device watching and the Fcitx profile reader |
| `Ui` (new) | `BarIconContent`, `EdgeMist`, `FilterInput`, `HeroButton`, `IconContentBounds`, `PopupMenuRow`, `SizedImage`, `WheelScroll` | `OverlayWindow` (places itself on Hyprland monitors) |
| `Ui` (changed) | `KeyboardPanel`'s lazy `content`, `contentRequested`, `loadedContent`, `loadedContentHeight` and `ensureContent()`, which every upstream panel plugin now uses; `KeyboardPanel`/`PopupCard.barThickness`; `BarWidget.fixedEdge`/`inTraySection`/`underFullscreen` (upstream defaults); `BarIndicator.revealWhenInactive`; `TextField.revealed`/`trailingPadding`; `PanelActionButton.iconSource`/`outlined`; `PanelKeyCatcher.reorderable`, `reorderableSideways`, `reorderRequested`, `reorderSidewaysRequested`, `shiftHeld`, the `modifiers` argument of `activateRequested`/`textKey`, mirrored sideways keys and Delete; `barSizeFor` on the plugin bar and on `api.bar`, `popoutAlignOf`, `notePopoutCard`, `popoutCardFor`, `barHidden`, `sessionLocked`, `traySectionDragActive`, `traySectionPopoutOpen` (idle values) | Rewrites of `BarIconButton`, `WidgetButton` and `OpticalGlyph` (optical icon metrics: `iconSize`, `labelText`, `paintedWidth` and others); `BackgroundMedia`'s decode options (Cybex OS keeps video); `MultiSelect`'s process refactor; `mirrored` on `PanelSlider` and `ToggleSwitch`; `KeyboardPanel`'s card morphing between panels (`morph`, `morphFrom`, `morphed()`, `morphFromLastCard()`), `cardTarget`/`publishCard()`, `sectionAlign`, `growOrigin`, `takingOver` and its card mirroring for right-to-left languages; `drawnHeight`, `heightLive` and `yielding` are accepted so a panel setting them loads, but the card keeps `contentHeight` and does not step aside |

`barThickness` is the distance from the screen edge to the bar's inner edge:
on the native bar its visible edge, floating margin included (the same edge
the native panels keep their gap from), and on a replacement bar its window's
depth. Plugins such as Solfa test `"barThickness" in panel` before drawing a
bridge between their bar pill and their card. On the native bar,
`barSizeFor(screenName)` on the plugin bar and on `api.bar` answers the same
edge; `barSize` stays the bar's own height, so on a floating bar the two differ
by its margin (upstream's differ only by a notch). On a replacement bar,
`barSizeFor` is that bar's own answer (or its `barSize`), which can differ from
the window depth panels place their card by.

`Style.reduceMotion` follows **Settings → Appearance → Accessibility → Reduce motion**
(also on in power saver mode, or with `QS_REDUCED_MOTION=1`), not Hyprland's
`animations:enabled` as upstream's does; Cybex OS has no `omarchy toggle
animations`. `Style.duration(ms)` is then 0.

`Util.notify` goes to a plugin's own `ShellIpc` target `notifications` when
one exists, and otherwise to the bundled `omarchy-notification-send`.

Upstream removed `BackgroundVideo` and `ScreenMoveRemap`; Cybex OS keeps both
for packages written against the pinned commit.

A plain `import qs.Commons` or `import qs.Ui` takes precedence over a
package's own file of the same name, so the new names would hide an older
package's own `I18n.qml` or `HeroButton.qml`. In the private runtime copy, a
QML file that uses such a name, in a directory that holds a file of it, gets
an `import "."` after those imports, which gives its own file back the precedence it had; the installed
package is unchanged. Two narrow cases stay as upstream has them: a later name
in a folder the file imports (`import "components"`) still loses to the
host's, and the added `import "."` also puts the file's own folder ahead of
imports before it, so a package `Button.qml` there now wins over `qs.Ui`'s.

### Diagnostics for newer plugins

`desktop/quickshell/scripts/omarchy_api.py` keeps two lists: later upstream
symbols that are provided, and those that are not, with the upstream commit
they were checked against. When the shell scans plugins, and on
`cybex plugin add`/`update`, the loader reads each Omarchy package's QML for
the missing ones (only in files that import `qs.Commons` or `qs.Ui`, ignoring
comments, strings, a `test`/`tests` folder, the package's own same-named
files in that folder or a folder it imports, and names it binds with
`import … as`). A package that
uses one gets a single diagnostic, for example "Targets a newer Omarchy shell
API than Cybex OS implements: AudioNodes". `cybex plugin list` marks it
**needs newer API** and prints the line; Settings → Plugins shows it under the
plugin; `--json` output carries `apiGaps` and `compatibility`. The QML errors
still reach the journal; the diagnostic says why. The result is cached per
package tree for the session, so the two-second rescans do not reread QML.

The scan sees only symbols it knows. A member a plugin sets on a changed
component (for example `iconSize` on `BarIconButton`) would need each
component block parsed, so it is listed above, not detected. When
porting more from upstream, move the symbol from the missing to the provided
list; `tests/plugin-packages.py` fails while either list disagrees with the
vendored QML.

## Remaining limits

- Qt 6.12, which nixos-unstable ships, adds a QtQuick `Color` type that takes
  precedence over the `Color` singleton from `qs.Commons`, even when that
  import comes later. The built-in components use a qualified import
  (`import qs.Commons as Commons`, then `Commons.Color`). For plugins, the
  private runtime copy the shell loads (`user-plugins.py`) adds
  `import qs.Commons as CybexOmarchyCommons` to each QML file that imports
  `qs.Commons` and rewrites its `Color.` references to use it; the installed
  package is unchanged. A plugin that reaches the palette some other way, for
  example through its own `Color` alias, still needs adapting. Qt 6.12 also
  passes arrays through a QML signal's `var` argument as sequences, for which
  `Array.isArray()` is false; accept them with
  `Array.isArray(x) || x instanceof Array`.
- Plugins written for upstream after `29239a5b`, or using the symbols that
  [Later upstream API](#later-upstream-api) lists as not ported, can fail in
  part. The diagnostic names known missing symbols; unknown later ones still
  show only as QML errors. Solfa 1.2.0 (`io.github.sirallap.solfa`) uses
  `Style.duration`, `Style.reduceMotion` and `barThickness`, all now provided;
  its YouTube Music engine (a Chromium-family browser it starts itself) has
  not been run here.
- Disabling a plugin does not stop programs it started; `remove` reports
  them and stops them only when asked.
- No automatic emulation of Arch packages, Omarchy's general command suite,
  Hyprland scripts, system paths, or external backends. Plugins depending on
  those still need their dependencies installed or a NixOS-specific adapter.
- Authentication, lock-screen/polkit services, and privileged first-party
  host capabilities are not supplied. Cross-plugin private service lookup is
  unavailable; full bars receive only the four narrow service adapters. The compatibility theme's lock/polkit colors do not implement
  those systems.
- A replacement bar cannot render native Cybex OS API 1 widgets. Hosted widget
  facades do not expose service objects: a widget relying on direct service
  access can work in the native bar yet need adaptation in a third-party
  replacement. This includes the tested Media widget, whose native-bar
  service access is verified; playback inside a replacement is not claimed.
- Replacement `updateEntryInline` writes plugin-level preferences. Independent
  named overrides are writable through the native bar, CLI, or full layout
  mutation; replacement facades are not keyed by instance. Full `shell.json`
  mutation is unavailable; only bar presentation/layout is persisted.
- No remote marketplace catalogue. Generated settings rows cover only the
  `barWidget.schema` types listed under Declared settings.
  `applyTheme` updates the Omarchy compatibility palette/style for the session,
  not Cybex OS's persisted theme. `reloadConfig` refreshes plugin preferences;
  Cybex OS shell settings retain their existing file watcher.
- IPC mutations return acceptance before the serialized helper writes finish;
  check plugin diagnostics for persistence errors. Layout validation is stricter
  than upstream (for example, out-of-range indices are rejected, not clamped).
  Native-bar transparency/geometry is not exposed through the Omarchy adapter.
- Built-in clones that have no installed source cannot restore an absent
  Omarchy package on removal. This host does not import Omarchy's whole built-in
  catalogue or replace native Cybex OS widgets by matching their names.
- The media adapter supports player selection and basic transport; it does not
  reproduce Omarchy's feedback overlays or player-launch policy.
- Application removal explicitly returns false. The menu application bridge
  does not reproduce Omarchy's launch feedback, icon-index refresh, hidden-app
  configuration or fuzzy ranking.
- Third-party fonts, audio files, commands and network daemons remain package
  dependencies. Pomodoro sound needs `pw-play` and its sound files; use
  `sound false` when absent. QtMultimedia is installed for the shared video UI.
- Mihoro's network backend and arbitrary marketplace packages have not been
  qualified. The fixture results must not be generalized to every plugin.

The [vendored source notes](../desktop/quickshell/compat/omarchy/README.md)
describe upstream provenance and modifications. MIT notices accompany the
runtime components and immutable test fixtures.

## Verification

`tests/user-plugins.py` uses disposable user roots and the actual Quickshell
engine under a private headless Sway compositor with **two outputs**. It checks:

- unchanged Pomodoro manifest/QML at commit
  `54dec957244d7090bc1c46be7244f8a60a7f4866`, popup mapping/focus and timer state;
- unchanged Omarchy Spacer QML, and unchanged Media/Bar packages at the pinned
  Omarchy commit (Media service loads; actual player/audio playback is untested);
- native API 1 behavior through runtime replacement and rollback;
- all six entrypoint kinds, shared service lifetime, own-service scope,
  manifest flag sanitization, payload delivery, lazy unload and keepLoaded;
- independent instance settings/writes, layout roundtrips, invalid mutation
  rejection, defaults and concurrent preference writes;
- the replacement bar's widget catalogue, vertical placement, restoration of
  native bars after replacement failure, and cleanup on disable;
- the bundled IPC helper against the running test shell, plus QML error checks;
- later upstream API in the running engine: `Style.duration`, `easeOut` and
  `reduceMotion` (started with `QS_REDUCED_MOTION=1`, so a 120 ms duration must
  read 0), `KeyboardPanel.barThickness` equal to the native bar's visible
  edge, lazy `KeyboardPanel.content` built by `ensureContent()`, the bar host defaults, `I18n.t` from the bundled English catalog and
  its fallback, a package's own `Translations` catalog, and the live
  "needs newer API" diagnostic of an installed, disabled package.

Sway is a test dependency, not a desktop runtime dependency. Tests defer
engine checks if another `qs` is active. Task-owned engines, compositors,
sockets and user roots are cleaned up. Static QML lint covers the whole shared
UI kit; not every form control, media backend or gesture has runtime coverage.

The current port's real-engine plugin suite passed in an isolated Nix build
container on a Debian host. No persistent user plugins or workstation desktop
were changed. Physical Hyprland, audio/notifications, and pointer/grab behavior
still need qualification under the repository's sole-PID and journal checks.
Headless validation does not establish universal or future version compatibility.

`tests/plugin-packages.py` separately checks Git installation, valid/invalid
updates, dirty-checkout protection, clone restoration, built-in imports,
removal retention and snapshot identity. It also checks the API diagnostics
(at `add`, in JSON and human listings, ignoring comments, commented-out
imports, strings, a `tests` folder and a package's own same-named type in
that folder or one it imports, or an `import … as` name, members included;
versioned imports and Windows line endings; and the per-tree cache noticing
an edit), the runtime copy's `import "."` for a
package's own file named like a later host type, that
every symbol in `omarchy_api.py` is provided or absent as listed, that
`cybex plugin list` shows removed packages as "removed (settings retained)",
and that `remove` reports leftover programs (one naming a `file://` URL, one
from a removed snapshot folder), leaves them running, and stops them (and not
a similarly named plugin's, or a longer path's) with `--stop-processes`. Solfa itself is
not a fixture: its APIs are covered by the contract fixture above. Current source and installation evidence
is tracked in [validation](validation.md).
