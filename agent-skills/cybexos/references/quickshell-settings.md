# Quickshell settings

This guide covers `~/.config/cybexos/shell.json` and how its settings
affect the desktop. Personal widget packages and their
separate preferences use [the user widget API](user-widgets.md).

## Inspect the active schema

Do not assume a schema version or copy defaults from another release. Read:

```text
/etc/cybexos/runtime/quickshell/Common/SettingsHelpers.js
/etc/cybexos/runtime/quickshell/Common/Settings.qml
```

`SettingsHelpers.js` is authoritative for `VERSION`, `defaults()`, accepted
enums and ranges, module IDs, composite normalization, and migrations.
`Settings.qml` identifies the persisted properties and the live watcher.
Read them with ordinary tools (`grep -n 'VERSION\|pollMins' …`). Node is on
`PATH` only with the developer tooling feature
(`/etc/cybexos/developer-enabled`); with it, `SettingsHelpers.js` can be
loaded through the shell's QML-JS loader, because it exports its pure helpers
(and imports `SettingsColorHelpers.js`, `SettingsDictationHelpers.js`, and
`SettingsDocumentHelpers.js` via QML `.import` directives):

```bash
command -v node && node -e 'const load=require("/etc/cybexos/runtime/quickshell/scripts/load-qml-js.cjs"); const s=load(process.argv[1]); console.log(JSON.stringify({version:s.VERSION,defaults:s.defaults(),modules:s.MODULE_IDS},null,2))' \
  /etc/cybexos/runtime/quickshell/Common/SettingsHelpers.js
```

The stable top-level setting families are:

- Wallpaper: `wall`, `wallDir`, and `shuffle`.
- Appearance: `themeMode`, `glassEnabled`, `highContrast`, `reducedMotion`,
  text and shell scale (`textScale`, `shellFontSize`, `shellScale`),
  `interfaceDensity`, bar color (`barColorMode`, `barCustom*`), `font`,
  `accent` and `paletteMode`. `theme` and `themePalette` record the named
  theme applied last; change them with `cybex theme apply ID`, which sets
  every value a theme owns together.
- Window and panel surfaces: `surfaceBorderMode`, `surfaceBorderColor`,
  `surfaceBorderWidth`, `surfaceBorderOpacity` and `surfaceCornerRadius`.
- Plugin widgets' look in the bar: `pluginScale`, `pluginBorderMode`,
  `pluginBorderColor`, `pluginBorderWidth`, `pluginBorderOpacity`,
  `pluginRadius` (`-1` follows the bar) and `pluginThemeOverrides`. A plugin's
  own preferences are not here: use `cybex plugin set`.
- Bar: `position`, `barStyle`, `gap`, `barHeight`, `barRadius`, `autoHide`, and
  `exclusive`; the optional dock's `dock`, `dockAutoHide`, and `dockPinned`
  (desktop entry ids, a complete ordered list).
- The Control Center button: `controlIcon` and `controlIconPrompt` (the same
  icon in the terminal prompt).
- System behavior: `clock24`, `unit` (temperature), `warmth` and `nightLight`,
  `osd` (its edge) and `scrollFactor` (touchpad).
- Idle and sleep: `idleLockMins`, `idleScreenOffMins`, `idleSuspendMins`,
  `idleSuspendBatteryOnly`, and the stay-awake state `idleInhibitMode` and
  `idleInhibitUntilMs`.
- Pointer: `pointerTheme`, `pointerSize`, `pointerLeftHanded`,
  `pointerHideTyping`, `pointerHideIdle` and `pointerShake`.
- Notifications: the `notif*` keys: do not disturb, quiet hours, duration,
  position, density, icons, progress, body-line limit, history and grouping.
- Composite layout: `islandItems`, `controlTiles`, `drawerOverview`, `drawerHover`,
  `drawerWidth`, `mods`, and `modOpts`. How often bar modules poll lives in
  their options: `modOpts.clock.pollMins`, `modOpts.weather.pollMins` and
  `modOpts.updates.pollMins`; there is no global polling cap.
- The assistant: the `assistant*` keys (agent, models, efforts, tool
  permissions, history, speech, notifications, context). They belong to the
  person: the assistant's own `settings_set` tool refuses every `assistant*`
  key by design, and it does not edit them in the file either. See
  [Ask Cybex](assistant.md).

The interface language is not a `shell.json` key: it follows the session's
locale (Settings → Region & language, or `cybex region set --locale`).

Always consult the active `merge()` and option validators for exact accepted
values. Arrays such as `mods` and `controlTiles` are complete ordered structures,
not partial patches. Do not set or lower the `v` field manually.

## Dynamic Island

Check `barStyle` under **Settings → Bar & island → Layout → Style**.
**Island** (`island`) is the default. A `hug`, `floating` or `attached` style
saved with `v` 37 or newer keeps the full bar; an older file's style is ignored,
so the update moves everyone to the Island once. Switching styles preserves the widget layout.
In Island, find [personal widgets](user-widgets.md) and tray apps at the foot of
Control Center.

Hover over the clock to see the player while music is playing or the full
calendar otherwise. Click to keep it open. The header shows up to five
workspaces and opens music, calendar, the shelf, notifications and Control
Center, which also sets how a workspace arranges its windows. Press Escape or
click outside to close. Scroll over the clock to switch workspaces,
middle-click to play or pause, or right-click for Settings.

**Settings → Bar & island** shows the Island's own groups only with this style.
**Beside the clock** is `islandItems`: a complete ordered array of
`{ "id": …, "show": … }`, from left to right. Items before `clock` are left of
it, and `date` always follows `clock`. Keep every other item when you change one.

| `show` | Meaning |
| --- | --- |
| `always` | Stays beside the clock. |
| `needed` | Comes up by itself while there is something to tell. |
| `open` | Only in the open Island or Control Center. |

| Items | Choices |
| --- | --- |
| `media`, `assistant`, `notifications`, `vol`, `wifi`, `bt`, `batt` | `always`, `needed`, `open` |
| `reminders`, `shelf`, `updates`, `modes` | `needed`, `open` |
| `clock`, `date`, `weather` | `always`, `open` |

The weather also needs a location (`modOpts.weather`). With the clock and date
off a small mark stays. A recording, dictation, the camera and the microphone
always show. The full bar has its own layout (`mods`): neither changes the other.

**Island shortcuts and privacy** controls these settings.

| Key | Choices |
| --- | --- |
| `islandPrivacy` | Hide private details while sharing or recording (`auto`, default), `always` or `never`. |
| `islandEventMinutes` | Countdown in minutes, 15 by default, 0 to turn off, up to 60. Requires clock events. |
| `islandHoverMs` | Delay in milliseconds, 215 by default, 0 for click only, up to 1500. |
| `islandJobs` | Show manual task progress, on by default. |

Press Super+Shift+N (`shell.island`) to open the Island or act on a message.
Ctrl+Tab changes pages. Click the microphone to mute or unmute and right-click
to see apps using it.

**For a moment** has five switches, on by default. Change only the requested one.

| Key | What it shows |
| --- | --- |
| `islandNotices` | Notifications in the Island. Turn it off for corner banners. |
| `islandLevels` | Volume and brightness meters. Turn it off for a separate panel. |
| `islandTracks` | The title and artist when Spotify changes tracks. |
| `islandEvents` | Headphones connecting, sound output changes and a charger being plugged in. |
| `islandShots` | A preview of each new screenshot and today's last six on the shelf. |

### When something seems missing

- The closed Island shows one action at a time in place of the clock and
  icons. Changing volume or switching workspaces pauses a message. It
  returns with its remaining time. An inline reply or drag keeps the card
  in place. Critical alerts and reminders wait for a response.
- Ordinary notifications leave an open page in place. Check notification
  history, Focus and quiet hours if a banner never appeared. Turning off
  `islandNotices` changes where banners appear and leaves notifications enabled.
- Volume and brightness use the clock's space on an open page. During
  [dictation](assistant.md#the-dynamic-island-and-dictation), an inline reply
  or a fullscreen app covering the Island, expect a separate meter.
- Settings and Software, with its Updates tab, open out of the Island and close
  back into it. They simply appear with reduced motion, Power saver or Game
  mode on, with another bar style and while the Island is out of sight.
- Open the `+N` count for more indicators. The update indicator stays an
  icon even when ready to install. Hover for status or click for **Software → Updates**.

## When you are the assistant

Use the typed desktop tools instead of editing the file: `settings_search`
finds the row and its key, `settings_get` reads values, and `settings_set`
checks a value exactly as the Settings window does, applies it live and
records it for Undo. Without the tools, still commit through the shell's
writer: follow steps 2 to 5 of [Merge safely](#merge-safely) (step 1's live
check is for developers), so a change the person makes in Settings meanwhile
is not lost. The assistant snapshots the file when the answer starts; that
snapshot is only for Undo and does not protect a concurrent change.

## Merge safely

The shell writes `shell.json` itself whenever a setting changes in Settings,
through its own writer, `/etc/cybexos/runtime/quickshell/scripts/settings-store`.
That writer takes a lock, merges three ways (what you read, what you want,
what is on disk now) and refuses an edit that conflicts with a change made in
the meantime instead of overwriting it. A plain read, edit and `mv` cannot see
such a change and would silently undo it, so commit through the same writer:

1. If a live shell will be checked, source the installed
   `/run/current-system/sw/share/cybexos/lib/quickshell-live` and call
   `qs_live_begin`. In a checkout use `tests/lib/quickshell-live`. Arrange cleanup
   so `qs_live_end` runs even after failure or interruption.
2. Read the current file. If it exists, require a regular, valid JSON object;
   stop on a symlink, non-regular file, malformed JSON, or read failure. Its
   `v` must equal the running shell's `VERSION`; if it does not, let the shell
   migrate the file first (open Settings once) instead of editing it.
3. Put only the requested keys in a JSON object patch. Preserve arrays in full.
   Check each value against the active defaults and validators.
4. Build the candidate with `jq -s '.[0] * .[1]'` from the text you read (left)
   and the patch (right). This recursively merges objects, replaces requested
   arrays, and preserves every existing key, including keys unknown to the
   active schema.
5. Hand both texts to the writer and require `"ok": true`:

   ```bash
   file="$HOME/.config/cybexos/shell.json"
   store=/etc/cybexos/runtime/quickshell/scripts/settings-store
   baseline=$(cat -- "$file")
   candidate=$(jq -s '.[0] * .[1]' <(printf '%s' "$baseline") patch.json)
   version=$(grep -m1 -oE 'VERSION = [0-9]+' /etc/cybexos/runtime/quickshell/Common/SettingsHelpers.js | grep -oE '[0-9]+')
   jq -cn --arg baseline "$baseline" --arg candidate "$candidate" --argjson version "$version" \
     '{baseline: $baseline, candidate: $candidate, version: $version}' \
     | python3 -B "$store" "$file"
   ```

   It prints `{"ok": true, "text": …}` once the file is replaced atomically,
   or `{"ok": false, "error": …}`. On a conflict the error names a sidecar
   file holding your candidate; read the file again and redo the edit rather
   than forcing it. It never downgrades a file saved by a newer shell.

With Node available (above), you can also check that the shell keeps every
requested value as given. A recursive containment assertion keeps unknown
pre-existing keys out of the decision while rejecting unsupported requested
keys:

```javascript
const fs = require("fs");
const load = require("/etc/cybexos/runtime/quickshell/scripts/load-qml-js.cjs");
const schema = load(process.argv[2]);
const candidate = JSON.parse(fs.readFileSync(process.argv[3], "utf8"));
const requested = JSON.parse(fs.readFileSync(process.argv[4], "utf8"));
function contains(actual, expected) {
  if (expected && typeof expected === "object" && !Array.isArray(expected))
    return Object.keys(expected).every(key => key in actual && contains(actual[key], expected[key]));
  return JSON.stringify(actual) === JSON.stringify(expected);
}
if (!contains(schema.merge(candidate), requested)) process.exit(1);
```

Run it with `node - <schema> <candidate> <patch>` before committing; in that
form the first path is `process.argv[2]`. Reject values that the schema
clamps, replaces, or drops instead of silently accepting a different result.

## Verify live application

The file watcher normally applies a valid external edit without restarting the
service. Verify the requested effect through an observable appropriate to the
setting, then confirm settings IPC responds with
`qs_live_wait_ipc "$QS_LIVE_TIMEOUT" settings close`. Finish with
`qs_live_end`; it requires `quickshell.service` to be active, its `MainPID` to
be the sole `qs` PID, and the current service invocation to be free of QML
errors.

Do not claim that a file comparison alone proves live application. If there is
no machine-readable observable, ask the user to confirm the visible result. If
the live check fails, undo the edit through the same writer: hand it the
`text` it returned as `baseline` and the text you first read as `candidate`,
so a change made in Settings meanwhile still stays. Then restart only
`quickshell.service`, and repeat `qs_live_begin` and `qs_live_end`. Never use
`pkill qs`.
