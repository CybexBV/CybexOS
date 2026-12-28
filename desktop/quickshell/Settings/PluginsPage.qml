pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Panes"
import "PluginSource.js" as PluginSource
import "../Common/CybexPlugins.js" as CybexPlugins
import "../Common/PageColours.js" as PageColours

// Omarchy plugins: community bar widgets, panels, overlays, menus and
// services built for Omarchy's shell, which Cybex OS runs unchanged. The page
// leads with where to find them (plugins.omarchy.org), then the three steps
// from there to a running plugin — copy its install command, paste it into
// Source, switch it on — and ends with the installed list, each plugin with
// its switch. Cybex OS's own plugins (Common/CybexPlugins.js), the widgets
// that left the built-in bar, are listed first with an Install button each. Plugin widgets are added from the Bar page's tray like any
// other widget, so this page no longer links there.
//
// The helper runs one command at a time and reports the last one. Its
// output reads under whatever asked for it — the Source row for an install,
// the plugin's own row for an update, clone or removal — rather than at the
// top of a page that may be scrolled far from it.
SettingsPage {
    id: page

    readonly property string directoryUrl: "https://plugins.omarchy.org/"
    // "install", a plugin id, or "" for a failure nobody here asked for
    // (a registry that will not read, a scan that timed out).
    property string actionTarget: ""
    readonly property string status: UserPlugins.busy ? I18n.tr("Working…")
        : UserPlugins.error || UserPlugins.operationResult
    readonly property string statusTone: UserPlugins.error !== "" && !UserPlugins.busy ? "error" : "info"
    // A result for a plugin that is gone (removed, or replaced by its
    // clone) reads under the Source row instead of nowhere.
    readonly property bool targetListed: UserPlugins.plugins.some(plugin => plugin.id === actionTarget)
    // A Cybex OS plugin's install reads under its own list.
    readonly property bool cybexTarget: actionTarget.startsWith("cybex:")
    // What Install would install: the URL out of a pasted
    // "omarchy plugin add <url>" command, or the field as typed.
    readonly property string source: PluginSource.parse(sourceRow.text)

    function run(target, args) {
        actionTarget = target;
        UserPlugins.enqueue(["python3", UserPlugins.helper].concat(args));
    }

    function install() {
        if (page.source === "" || UserPlugins.busy)
            return;
        page.run("install", ["add", page.source]);
    }

    // `cybex plugin add <url>`, then `cybex plugin enable <id>`: these are
    // Cybex OS's own, so they start on, with the options the built-in widget
    // they replace had saved.
    function installCybex(plugin) {
        if (UserPlugins.busy)
            return;
        actionTarget = "cybex:" + plugin.id;
        UserPlugins.enqueue(CybexPlugins.installCommand(UserPlugins.helper, plugin,
            Settings.retiredWidgetOptions(plugin.widget)));
    }

    readonly property int enabledCount: UserPlugins.plugins.filter(plugin => plugin.enabled === true).length
    summary: UserPlugins.plugins.length === 0 ? "" : UserPlugins.plugins.length === 1
        ? (enabledCount === 1 ? I18n.tr("1 installed, and on") : I18n.tr("1 installed, and off"))
        : enabledCount === 0 ? I18n.format("%1 installed, none on", [UserPlugins.plugins.length])
        : I18n.format("%1 installed, %2 on", [UserPlugins.plugins.length, enabledCount])

    // One step of the how-to: its number in a small mark, its words beside it.
    component Step: Item {
        id: step

        property int number: 1
        property string text: ""

        implicitHeight: Math.max(badge.height, copy.implicitHeight) + Theme.scaled(10)

        Rectangle {
            id: badge
            x: Theme.settingsMarkInset
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.scaled(20, Theme.typeScale)
            height: width
            radius: Math.round(width * 0.31)
            color: Theme.controlTileHover

            Text {
                anchors.centerIn: parent
                text: step.number
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                font.weight: Theme.weightSemibold
                color: Theme.textHi
            }
        }

        Text {
            id: copy
            x: badge.x + badge.width + Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, step.width - x - Theme.settingsMarkInset)
            text: step.text
            textFormat: Text.StyledText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
            linkColor: Theme.accentText
            wrapMode: Text.Wrap
            onLinkActivated: link => Settings.openExternalUrl(link)

            HoverHandler {
                enabled: copy.hoveredLink !== ""
                cursorShape: Qt.PointingHandCursor
            }
        }
    }

    Column {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Theme.settingsGroupSpacing

        // Where Omarchy plugins come from, and the way there.
        PaneGroup {
            PaneRow {
                id: directory
                readonly property bool narrow: width < Theme.settingsNarrowWidth
                glyph: "extension"
                tint: PageColours.of("plugins")
                title: I18n.tr("Community plugins for your desktop")
                detail: I18n.tr("Bar widgets, panels, overlays, menus and services made for Omarchy. They run on Cybex OS unchanged.")

                SettingsAction {
                    primary: true
                    glyph: directory.narrow ? "" : "open_in_new"
                    text: directory.narrow ? I18n.tr("Browse") : I18n.tr("Browse plugins")
                    Accessible.name: I18n.tr("Browse plugins")
                    Accessible.description: I18n.format("Opens %1 in your browser", [page.directoryUrl])
                    onTriggered: Settings.openExternalUrl(page.directoryUrl)
                }
            }
        }

        SettingsGroup {
            width: parent.width
            title: I18n.tr("Cybex OS plugins")

            SettingsHint {
                width: parent.width
                text: I18n.tr("Widgets made for Cybex OS, each updated on its own. Install adds one and switches it on.")
            }

            Repeater {
                model: CybexPlugins.PLUGINS

                delegate: ValueRow {
                    id: cybexRow
                    required property var modelData
                    readonly property bool installed: CybexPlugins.installed(UserPlugins.plugins, modelData.id)
                    width: parent.width
                    label: modelData.name
                    hint: I18n.tr(modelData.description)

                    SettingsAction {
                        text: cybexRow.installed ? I18n.tr("Installed") : I18n.tr("Install")
                        glyph: cybexRow.installed ? "check" : "download"
                        enabled: !cybexRow.installed && !UserPlugins.busy
                        Accessible.description: cybexRow.installed
                            ? I18n.format("%1 is installed; switch it on or off under Installed", [cybexRow.modelData.name])
                            : I18n.format("Installs %1 from %2", [cybexRow.modelData.name, cybexRow.modelData.url])
                        onTriggered: page.installCybex(cybexRow.modelData)
                    }
                }
            }
            SettingsHint {
                width: parent.width
                text: page.cybexTarget ? page.status : ""
                tone: page.statusTone
                maximumLines: 6
            }
        }

        SettingsGroup {
            width: parent.width
            title: I18n.tr("Add a plugin")

            Column {
                width: parent.width
                topPadding: Theme.scaled(3)

                Step {
                    width: parent.width
                    number: 1
                    text: I18n.format("Pick a plugin on %1 and copy its install command.",
                        ["<a href=\"" + page.directoryUrl + "\">plugins.omarchy.org</a>"])
                }
                Step {
                    width: parent.width
                    number: 2
                    text: I18n.tr("Paste it into Source below and press Install. A Git URL or a local folder works too.")
                }
                Step {
                    width: parent.width
                    number: 3
                    text: I18n.tr("Switch it on under Installed. A bar widget then waits in the Bar page's Add widgets tray.")
                }
            }

            FieldRow {
                id: sourceRow
                width: parent.width
                label: I18n.tr("Source")
                placeholder: I18n.tr("omarchy plugin add https://github.com/…")
                hint: I18n.tr("Plugins run as your desktop user. Install only packages you trust. New packages start disabled.")
                onAccepted: page.install()

                SettingsAction {
                    text: I18n.tr("Install")
                    glyph: "download"
                    enabled: !UserPlugins.busy && page.source !== ""
                    onTriggered: page.install()
                }
            }
            SettingsHint {
                width: parent.width
                text: page.targetListed || page.cybexTarget ? "" : page.status
                tone: page.statusTone
                maximumLines: 6
            }
        }

        SettingsGroup {
            width: parent.width
            title: UserPlugins.plugins.length === 0 ? I18n.tr("Installed")
                : I18n.format("Installed, %1", [UserPlugins.plugins.length])

            PaneRow {
                visible: UserPlugins.plugins.length === 0
                title: I18n.tr("No plugins yet")
                detail: I18n.tr("Plugins you install appear here, switched off until you turn them on.")
            }

            Repeater {
                model: UserPlugins.plugins

                delegate: PluginRow {
                    required property var modelData
                    width: parent.width
                    plugin: modelData
                    status: page.targetListed && page.actionTarget === modelData.id ? page.status : ""
                    statusTone: page.statusTone
                    onRun: args => page.run(modelData.id, args)
                }
            }
        }
    }
}
