pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "PluginSource.js" as PluginSource
import "../Common/CybexPlugins.js" as CybexPlugins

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
    readonly property string status: UserPlugins.busy ? "Working…"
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

    // One numbered step of the how-to: a small number in a chip on the row
    // labels' lane, its copy beside it.
    component Step: Item {
        id: step

        property int number: 1
        property string text: ""

        implicitHeight: Math.max(badge.height, copy.implicitHeight)

        Rectangle {
            id: badge
            x: Theme.settingsMarkInset
            y: Math.max(0, (copy.lineHeightPx - height) / 2)
            width: Theme.scaled(20, Theme.typeScale)
            height: width
            radius: width / 2
            color: Theme.chip

            Text {
                anchors.centerIn: parent
                text: step.number
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.caption
                font.weight: Theme.weightSemibold
                color: Theme.accentText
            }
        }

        Text {
            id: copy
            readonly property real lineHeightPx: lineCount > 0 ? implicitHeight / lineCount : implicitHeight
            x: badge.x + badge.width + Theme.controlSpacing + Theme.iconTextSpacing
            width: Math.max(0, step.width - x)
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
        Item {
            id: directory

            readonly property bool stacked: width < Theme.settingsNarrowWidth
            readonly property real copyX: Theme.settingsMarkInset + mark.width + Theme.controlSpacing * 2
            readonly property real copyWidth: Math.max(0, width - copyX
                - (stacked ? 0 : browse.width + Theme.controlSpacing * 2))

            width: parent.width
            implicitHeight: stacked
                ? Math.max(mark.height, intro.implicitHeight) + Theme.settingsContentSpacing * 1.5 + browse.height
                : Math.max(mark.height, intro.implicitHeight, browse.height)

            Rectangle {
                id: mark
                x: Theme.settingsMarkInset
                width: Theme.scaled(44, Theme.typeScale)
                height: width
                radius: Theme.cardRadius + 3
                color: Theme.chip

                Sym {
                    anchors.centerIn: parent
                    name: "extension"
                    size: Theme.iconLarge
                    color: Theme.accentText
                }
            }

            Column {
                id: intro
                x: directory.copyX
                y: directory.stacked ? 0 : Math.max(0, (directory.height - height) / 2)
                width: directory.copyWidth
                spacing: Theme.scaled(3)

                Text {
                    width: parent.width
                    text: I18n.tr("Community plugins for your desktop")
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.weight: Theme.weightSemibold
                    color: Theme.textHi
                    wrapMode: Text.Wrap
                }
                Text {
                    width: parent.width
                    text: I18n.tr("Bar widgets, panels, overlays, menus and services made for Omarchy. They run on Cybex OS unchanged.")
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textFaint
                    wrapMode: Text.Wrap
                }
            }

            SettingsAction {
                id: browse
                x: directory.stacked ? directory.copyX : directory.width - width
                y: directory.stacked
                    ? Math.max(mark.height, intro.implicitHeight) + Theme.settingsContentSpacing * 1.5
                    : (directory.height - height) / 2
                primary: true
                glyph: "open_in_new"
                text: I18n.tr("Browse plugins")
                Accessible.description: I18n.format("Opens %1 in your browser", [page.directoryUrl])
                onTriggered: Settings.openExternalUrl(page.directoryUrl)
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

                delegate: ActionRow {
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
                spacing: Theme.settingsContentSpacing
                bottomPadding: Theme.settingsContentSpacing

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
                    text: Settings.barStyle === "island"
                        ? I18n.tr("Switch it on under Installed. A widget then shows up in Control Center.")
                        : I18n.tr("Switch it on under Installed. A bar widget then waits in the Bar page's Add widgets tray.")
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
                : I18n.format("Installed · %1", [UserPlugins.plugins.length])

            // Empty state: what will appear here, in the row labels' lane.
            Item {
                width: parent.width
                visible: UserPlugins.plugins.length === 0
                implicitHeight: visible ? Math.max(emptyMark.height, emptyCopy.implicitHeight) : 0

                Sym {
                    id: emptyMark
                    x: Theme.settingsMarkInset
                    y: Math.max(0, (emptyTitle.implicitHeight - height) / 2)
                    name: "extension"
                    size: Theme.iconMedium
                    color: Theme.textFaint
                }
                Column {
                    id: emptyCopy
                    x: emptyMark.x + emptyMark.width + Theme.controlSpacing + Theme.iconTextSpacing
                    width: Math.max(0, parent.width - x)
                    spacing: Theme.scaled(2)

                    Text {
                        id: emptyTitle
                        width: parent.width
                        text: I18n.tr("No plugins yet")
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.control
                        color: Theme.textMid
                        wrapMode: Text.Wrap
                    }
                    Text {
                        width: parent.width
                        text: I18n.tr("Plugins you install appear here, switched off until you turn them on.")
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        color: Theme.textFaint
                        wrapMode: Text.Wrap
                    }
                }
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
