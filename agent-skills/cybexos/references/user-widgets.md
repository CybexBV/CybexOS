# Personal bar widgets

Create a widget for the installed user without changing the distro. The active
release's authoritative API reference is installed at
`/run/current-system/sw/share/cybexos/source/docs/architecture/user-widgets.md`;
read it before implementing behavior. In a checkout, read the same contract at
`docs/architecture/user-widgets.md`.

## Ownership and workflow

1. Inspect `cybex plugin list`. Use a unique lowercase ID such as
   `personal.focus`; preserve an existing package with that ID.
2. Create `~/.local/share/cybexos/plugins/<id>/manifest.json` and its QML
   entrypoint. Use an ordinary QtQuick Item and declare
   `required property var pluginApi`. Declare `apiVersion: 1` in the manifest.
3. Use `pluginApi.settings`, `pluginApi.theme`, and `pluginApi.setSetting()`.
   Keep helper code/assets in the package and persistent data under
   `pluginApi.dataPath`. Do not import private Common/Bar components or
   hardcode a release path. Widgets run as trusted code with the user's access.
4. Enable with `cybex plugin enable <id> --width 120 --order 0`.
   New packages are disabled until explicitly enabled. Enablement and settings
   refresh within two seconds. After editing an enabled widget's QML, run
   `cybex plugin reload`: the shell rescans the plugin folders at once and
   loads the revised snapshot in place, without a restart. (Without it the
   next rescan comes within five minutes, or two seconds while Settings shows
   the Bar or Plugins page.) `cybex plugin restart` restarts the whole shell;
   use it only when a reload did not pick the change up.
5. Set preferences with `cybex plugin set <id> <key> '<JSON value>'`.
   This merges one key under a lock. Never replace the whole registry or edit
   built-in `shell.json` module lists to register a plugin.
6. [Find the widget](#where-to-find-a-widget) on screen and run
   `cybex plugin list` again.
   API/manifest problems appear there; QML load errors appear on the widget's
   error tooltip. Use `cybex plugin disable <id>` to recover without
   deleting code, preferences, or data. An Omarchy package marked "needs
   newer API" uses upstream shell symbols Cybex OS lacks; its list line names
   them. Disable and remove do not stop programs a plugin started;
   `cybex plugin remove <id> --stop-processes` does.

## Where to find a widget

With the [Dynamic Island](quickshell-settings.md#dynamic-island), click the
clock and open **Control Center**: they are at its foot. Enabled widgets start at login on
each screen. They keep running, including their timers, when the panel closes
or the bar style changes. Check here before trying to reload a missing widget.

API 1 supports left, center and right plugin sections. Native widgets default
to the right section. Move them with `cybex plugin move-widget <id> left|center|right <index>`
or, on the full bar, drag them between sections. Width is 24–320 pixels.
Lower order comes first within a section, with IDs breaking ties. A count
and tooltip identify widgets that don't fit. Each screen gets its own widget
instance. Settings and state are shared. Run shared background services
separately so each screen doesn't start another daemon.

For a live check, source the installed
`/run/current-system/sw/share/cybexos/lib/quickshell-live` and run
`qs_live_begin` and `qs_live_end`. In a checkout use `tests/lib/quickshell-live`.
Test through `quickshell.service`; never leave a second source-tree shell
running.

## Minimal package

`manifest.json`:

```json
{
  "id": "personal.focus",
  "name": "Focus",
  "version": "1.0.0",
  "apiVersion": 1,
  "entrypoint": "Widget.qml"
}
```

`Widget.qml`:

```qml
import QtQuick

Rectangle {
    required property var pluginApi
    color: pluginApi.theme.background
    radius: 5
    Text {
        anchors.centerIn: parent
        text: parent.pluginApi.settings.label || "Focus"
        color: parent.pluginApi.theme.foreground
        font.family: parent.pluginApi.theme.fontFamily
        font.pixelSize: parent.pluginApi.theme.fontSize
    }
}
```

After creating the package:

```bash
cybex plugin set personal.focus label '"Deep work"'
cybex plugin enable personal.focus --width 120
```

An API mismatch preserves the package and its settings but does not execute
its QML. Do not lower a manifest's API version to bypass that check; adapt the
implementation to a supported API. External programs, services, and network
APIs remain the plugin author's dependencies; list them when handing off.
