pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.Notifications
import "../../Common"
import "../../Common/NotifPolicy.js" as NotifPolicy
import "ControlHelpers.js" as ControlHelpers
import ".."

// What happened, on the Control Center itself: the two newest notifications
// at a glance, or all of them (DrawerNotifications) once the bell or "more"
// asks for them. A tray that is out takes their room, and the line above them
// says how many there are.
Column {
    id: root

    // All of them.
    property bool full: false
    // Out of a tray's way.
    property bool folded: false
    signal fullRequested(bool full)

    readonly property int count: Notifs.count
    readonly property bool listed: !folded && count > 0
    property double nowMs: Date.now()
    readonly property var glance: ControlHelpers.glance(
        NotifPolicy.historyFold(Notifs.entries, {}, NotificationUrgency.Critical), 2)

    function age(arrived) {
        const minutes = Math.floor(Math.max(0, nowMs - arrived) / 60000);
        return minutes < 1 ? I18n.tr("now") : minutes < 60 ? I18n.format("%1 min", [minutes])
            : minutes < 1440 ? I18n.format("%1 h", [Math.floor(minutes / 60)])
            : I18n.format("%1 d", [Math.floor(minutes / 1440)]);
    }

    width: parent ? parent.width : 0

    Timer {
        interval: 30000
        running: root.visible
        repeat: true
        triggeredOnStart: true
        onTriggered: root.nowMs = Date.now()
    }

    Item {
        width: parent.width
        height: Math.max(Theme.scaled(30), heading.implicitHeight + Theme.scaled(8))

        Text {
            id: heading
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(5)
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.tr("Notifications")
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }

        Row {
            anchors.left: heading.right
            anchors.leftMargin: Theme.scaled(7)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(7)

            Text {
                objectName: "notesState"
                visible: text !== ""
                text: Notifs.dnd ? I18n.tr("silenced") : root.count === 0 ? I18n.tr("none")
                    : root.folded ? root.count : ""
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.features: Theme.tabularNumberFeatures
                color: Theme.textDim
            }

            LinkText {
                objectName: "notesMore"
                visible: root.listed && (root.full || root.glance.more > 0)
                text: root.full ? I18n.tr("Show less") : I18n.format("%1 more", [root.glance.more])
                font.weight: Theme.weightSemibold
                onClicked: root.fullRequested(!root.full)
            }
        }

        LinkText {
            objectName: "notesClear"
            visible: root.listed
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(6)
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.tr("Clear")
            accessibleName: I18n.tr("Clear all")
            font.weight: Theme.weightSemibold
            onClicked: Notifs.clearAll()
        }
    }

    // ---- at a glance ---------------------------------------------------------
    Column {
        visible: root.listed && !root.full
        width: parent.width
        spacing: Theme.scaled(5)
        opacity: Notifs.dnd ? 0.6 : 1

        Repeater {
            model: ScriptModel {
                values: root.glance.rows.map(row => row.entry)
            }

            delegate: Rectangle {
                id: note

                required property var modelData
                required property int index
                readonly property int members: root.glance.rows[index] ? root.glance.rows[index].count : 1
                readonly property bool urgent: modelData.urgency === NotificationUrgency.Critical
                readonly property string title: modelData.displaySummary || modelData.displayAppName || ""
                readonly property string body: String(modelData.displayBody || "").replace(/\s+/g, " ").trim()
                    || modelData.displayAppName || ""

                objectName: "note-" + index
                width: root.width
                height: Math.max(Theme.scaled(47), copy.implicitHeight + Theme.scaled(16))
                radius: Theme.controlTileRadius
                color: noteMouse.containsMouse || dismiss.hovered ? Theme.controlTileHover
                    : urgent ? Theme.redBgSoft : Theme.controlTile
                border.width: activeFocus && Theme.focusVisible ? Theme.focusRingWidth : Theme.cardEdgeWidth
                border.color: activeFocus && Theme.focusVisible ? Theme.focusRing
                    : urgent ? Theme.redBorder : Theme.cardEdge
                activeFocusOnTab: true
                Accessible.role: Accessible.Button
                Accessible.name: title
                Accessible.description: [body, root.age(modelData.arrived)].join(", ")
                Accessible.onPressAction: note.open()

                // One opens what it is about; several, or one with nothing to
                // open, show themselves in full.
                function open() {
                    if (members > 1 || !Notifs.defaultAction(modelData))
                        root.fullRequested(true);
                    else
                        Notifs.activate(modelData);
                }

                Behavior on color {
                    ColorAnimation { duration: Theme.chipFadeDuration }
                }

                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space)
                        note.open();
                    else if (event.key === Qt.Key_Delete)
                        Notifs.dismiss(note.modelData);
                    else
                        return;
                    event.accepted = true;
                }

                MouseArea {
                    id: noteMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        note.forceActiveFocus();
                        note.open();
                    }
                }

                NotifIcon {
                    id: mark
                    anchors.left: parent.left
                    anchors.leftMargin: Theme.scaled(10)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.scaled(27)
                    height: width
                    iconSize: Theme.scaled(25)
                    entry: note.modelData
                    urgent: note.urgent
                }

                Column {
                    id: copy
                    anchors.left: mark.right
                    anchors.leftMargin: Theme.scaled(10)
                    anchors.right: meta.left
                    anchors.rightMargin: Theme.controlSpacing
                    anchors.verticalCenter: parent.verticalCenter

                    Text {
                        width: parent.width
                        text: note.title
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                        font.weight: Theme.weightSemibold
                        color: Theme.textHi
                        Accessible.ignored: true
                    }

                    Text {
                        width: parent.width
                        visible: text !== "" && text !== note.title
                        text: note.body
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        color: Theme.textMid
                        Accessible.ignored: true
                    }
                }

                Item {
                    id: meta
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.scaled(10)
                    anchors.top: copy.top
                    anchors.bottom: copy.bottom
                    width: Math.max(when.implicitWidth, more.implicitWidth, Theme.scaled(18))

                    Text {
                        id: when
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.topMargin: Theme.scaled(1)
                        visible: !dismiss.shown
                        text: root.age(note.modelData.arrived)
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                        font.features: Theme.tabularNumberFeatures
                        color: Theme.textDim
                        Accessible.ignored: true
                    }

                    Text {
                        id: more
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        visible: note.members > 1 && !dismiss.shown
                        text: "+" + (note.members - 1)
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                        font.weight: Theme.weightSemibold
                        color: Theme.accentText
                        Accessible.ignored: true
                    }
                }

                // The time gives way to the × under the pointer.
                Item {
                    id: dismiss
                    readonly property bool hovered: dismissMouse.containsMouse
                    readonly property bool shown: noteMouse.containsMouse || hovered || note.activeFocus && Theme.focusVisible
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.scaled(4)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.scaled(30)
                    height: width
                    opacity: shown ? 1 : 0
                    Accessible.role: Accessible.Button
                    Accessible.name: I18n.format("Dismiss %1", [note.title])
                    Accessible.onPressAction: Notifs.dismiss(note.modelData)

                    Sym {
                        anchors.centerIn: parent
                        name: "close"
                        size: Theme.iconMedium
                        color: dismiss.hovered ? Theme.textHi : Theme.textMid
                    }

                    MouseArea {
                        id: dismissMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Notifs.dismiss(note.modelData)
                    }
                }
            }
        }
    }

    // ---- all of them -----------------------------------------------------------
    Loader {
        id: everything
        property bool visited: false
        width: parent.width
        active: visited || root.full
        visible: root.full && !root.folded
        onLoaded: Qt.callLater(() => { everything.visited = true; })
        sourceComponent: DrawerNotifications {}
    }
}
