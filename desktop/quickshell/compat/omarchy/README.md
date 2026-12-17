# Omarchy compatibility sources

All 35 original `Ui/*.qml` files, `Commons/{Border.qml,BorderGeometry.js,Util.qml,Style.qml}`,
and `bin/{omarchy-notification-send,omarchy-shell}` derive from omacom/omarchy,
commit 60663faf8764253646f1d6166e864b608d4a0fa1 (MIT). Later symbols, compared
with commit 29239a5bd91041f408aa17ce07e92cb4f918c2bb (`quattro`, 2026-12-16,
MIT), also come from upstream: the additions to Style, Util, Color,
KeyboardPanel, PopupCard, BarWidget, BarIndicator, TextField,
PanelActionButton, PanelKeyCatcher and PluginBarApi;
`Commons/{I18n.qml,Translations.qml,WatchedFile.qml,IpcRegistry.qml,ShellIpc.qml,Plural.js,Numbers.js}`;
`Ui/{BarIconContent,EdgeMist,FilterInput,HeroButton,IconContentBounds,PopupMenuRow,SizedImage,WheelScroll}.qml`;
and `default/i18n/{locales.json,en/shell.json}` here, unmodified. The
accompanying LICENSE preserves the upstream notice. `Commons/Color.qml` bridges upstream color roles
and helpers to Cybex OS's palette; it does not watch Omarchy theme files.
The pinned upstream `loadColors`, `parseShell` and `applyShellValues` functions
are retained for explicit session theme updates through IPC.

Style retains upstream tokens/functions with shared shell typography, density,
persistent plugin overrides, accessibility scaling, and panel radius values, and
omits Omarchy config watchers and Hyprland polling. UI changes qualify delegate
references and use bound component contexts for strict linting. Dynamic host
properties use `var` for standalone Qt linting. Popup anchors access the
existing grouped property instead of declaring an invalid grouped-property ID.
Controls have accessibility labels/roles; dismissal surfaces declare their
arrow cursor. BorderGeometry omits its state-free library pragma for the
repository's JavaScript syntax gate. The notification helper quotes its D-Bus
signature for ShellCheck. The IPC helper resolves the bundled Cybex OS runtime
and queries that existing shell rather than `$OMARCHY_PATH/shell`.

Later changes are adapted the same way. `Style.reduceMotion` follows Cybex OS's
Reduce motion setting instead of Hyprland's `animations:enabled`; I18n falls
back to this directory when `OMARCHY_PATH` is unset; `Util.notify` uses the
bundled notification helper instead of upstream's in-process service; the
plugin bar's later members return the native bar's idle values. Array checks
also accept Qt 6.12 sequences, and pixel literals give way to defaults.
`scripts/omarchy_api.py` lists which later upstream symbols exist here and
which do not (see docs/omarchy-plugin-compatibility.md).

The local `Common/Omarchy*.qml` adapter implements all six plugin kinds with
explicit limits described in docs/omarchy-plugin-compatibility.md. It does not
implement the full Omarchy distribution. Byte-for-byte plugin fixtures in
tests/omarchy-plugins have separate provenance and notices.
