pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import Quickshell.Hyprland
import "../Common"
import "../Popovers/Drawer"

// What a right click on an app in the dock opens: its name, its windows, of
// which a click goes to one, and what else can be done with it.
FocusScope {
    id: root

    // The app (Dock.appByKey) and what its menu offers (Dock.menuActions).
    required property var app
    required property var actions
    readonly property var windows: app ? app.windows : []
    // Rows are made again only when a window comes or goes.
    readonly property string windowsKey: JSON.stringify(windows)
    readonly property int count: windows.length
    signal finished()
    // Closes too, and goes to that window.
    signal chosen(string address)

    readonly property int padding: Theme.scaled(6)
    readonly property int most: 6

    implicitWidth: Theme.scaled(227)
    implicitHeight: content.implicitHeight + padding * 2
    Accessible.role: Accessible.PopupMenu
    Accessible.name: title.text

    function run(action) {
        const key = app.key;
        finished();
        Dock.runAction(key, action);
    }

    function describe(action) {
        if (action === "launch")
            return { glyph: "add", label: I18n.tr("New window") };
        if (action === "close")
            return { glyph: "close", label: count === 1 ? I18n.tr("Close window") : count === 2 ? I18n.tr("Close both windows")
                : I18n.format("Close all %1 windows", [count]) };
        return { glyph: "pin", label: action === "pin" ? I18n.tr("Keep in the dock") : I18n.tr("Remove from the dock") };
    }

    // From row to row, past the buttons on them.
    function walk(forward) {
        let next = Window.activeFocusItem;
        for (let tries = 0; next && tries < 64; tries++) {
            next = next.nextItemInFocusChain(forward);
            if (next instanceof DockMenuRow) {
                next.forceActiveFocus();
                return;
            }
        }
    }

    function start() {
        if (count > 0)
            rows.itemAt(0).forceActiveFocus();
        else if (others.count > 0)
            others.itemAt(0).forceActiveFocus();
        else
            forceActiveFocus();
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Escape)
            root.finished();
        else if (event.key === Qt.Key_Down || event.key === Qt.Key_Up)
            walk(event.key === Qt.Key_Down);
        else
            return;
        event.accepted = true;
    }

    Column {
        id: content
        x: root.padding
        y: root.padding
        width: parent.width - root.padding * 2

        Text {
            id: title
            objectName: "dockMenuTitle"
            x: Theme.scaled(9)
            width: parent.width - x * 2
            topPadding: Theme.scaled(6)
            bottomPadding: Theme.scaled(6)
            text: root.app ? Dock.titleFor(root.app) : ""
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }

        Rectangle {
            visible: root.count > 0
            width: parent.width
            height: view.height + view.y * 2
            radius: Theme.controlTileRadius
            color: Theme.controlTile
            border.width: Theme.dark ? 0 : Theme.cardEdgeWidth
            border.color: Theme.cardEdge

            Flickable {
                id: view

                x: Theme.scaled(3)
                y: x
                width: parent.width - x * 2
                height: Math.min(list.height, list.height / Math.max(1, root.count) * root.most)
                contentHeight: list.height
                boundsBehavior: Flickable.StopAtBounds
                interactive: contentHeight > height
                clip: interactive

                function reveal(row) {
                    contentY = Math.max(row.y + row.height - height, Math.min(contentY, row.y));
                }

                Column {
                    id: list
                    width: view.width

                    Repeater {
                        id: rows
                        model: JSON.parse(root.windowsKey)

                        delegate: DockMenuRow {
                            id: row

                            required property string modelData
                            readonly property var toplevel: Hyprland.toplevels.values.find(other => other.address === modelData) ?? null
                            readonly property bool minimized: DesktopWorkspaces.isMinimized(modelData)

                            objectName: "dockWindow-" + modelData
                            label: toplevel && toplevel.title ? toplevel.title : title.text
                            Accessible.name: minimized ? label + ", " + I18n.tr("Minimized") : label
                            lead: picture.width
                            tail: away.shown ? away.width : note.visible ? note.width : 0
                            onTriggered: root.chosen(modelData)
                            onActiveFocusChanged: if (activeFocus) view.reveal(row)
                            Keys.onRightPressed: if (away.visible) away.forceActiveFocus()

                            WindowPicture {
                                id: picture
                                x: Theme.scaled(8)
                                anchors.verticalCenter: parent.verticalCenter
                                width: Theme.scaled(31)
                                height: Theme.scaled(20)
                                radius: Theme.concentricRadius(row.radius, x)
                                fills: true
                                ground: row.minimized ? "transparent" : Theme.controlTile
                                toplevel: row.minimized ? null : row.toplevel
                                icon: root.app ? Dock.iconFor(root.app) : ""
                                iconSize: height
                            }

                            Text {
                                id: note
                                anchors.right: parent.right
                                anchors.rightMargin: Theme.scaled(8)
                                anchors.verticalCenter: parent.verticalCenter
                                visible: row.minimized
                                text: I18n.tr("Minimized")
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.metadata
                                color: Theme.textDim
                            }

                            // Puts it away without leaving where you are.
                            DrawerIconButton {
                                id: away
                                objectName: "dockMinimize-" + row.modelData
                                anchors.right: parent.right
                                anchors.rightMargin: Theme.scaled(3)
                                anchors.verticalCenter: parent.verticalCenter
                                width: Theme.scaled(25)
                                height: width
                                radius: Theme.controlRowRadius
                                visible: !row.minimized && DesktopWorkspaces.canMinimize(row.modelData)
                                readonly property bool shown: visible && (row.pointed || hover.hovered
                                    || row.activeFocus && FocusModality.keyboard || activeFocus)
                                opacity: shown ? 1 : 0
                                glyph: "remove"
                                accessibleName: I18n.tr("Minimize")
                                onClicked: {
                                    root.finished();
                                    Dock.minimize(row.modelData);
                                }
                                Keys.onLeftPressed: row.forceActiveFocus()

                                HoverHandler { id: hover }
                            }
                        }
                    }
                }
            }

            ScrollChrome {
                anchors.fill: view
                target: view
            }
        }

        Item {
            visible: root.count > 0 && others.count > 0
            width: 1
            height: Theme.scaled(5)
        }

        Repeater {
            id: others
            model: root.actions

            delegate: DockMenuRow {
                required property string modelData
                readonly property var words: root.describe(modelData)

                objectName: "dockAction-" + modelData
                glyph: words.glyph
                label: words.label
                danger: modelData === "close"
                onTriggered: root.run(modelData)
            }
        }
    }
}
