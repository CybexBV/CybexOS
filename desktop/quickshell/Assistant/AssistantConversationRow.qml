pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers

// One conversation, under a new question or in the list: its first question,
// the latest answer (`showPreview`) and when. One that runs or waits for the
// person says so instead of a time, and a routine's wears the calendar.
// Delete stands in the time's place while the pointer or the keyboard is on
// it.
Rectangle {
    id: root

    required property var row
    property bool showPreview: true
    property bool deletable: false
    readonly property string status: AssistantHelpers.liveStatus(root.row, Assistant.turn)
    readonly property bool hovered: mouse.containsMouse || deleteMouse.containsMouse
    readonly property bool pointed: hovered || activeFocus && FocusModality.keyboard

    signal opened()
    signal deleteRequested()

    implicitHeight: Math.max(Theme.scaled(34), content.implicitHeight + Theme.scaled(14))
    height: implicitHeight
    radius: Theme.controlRowRadius
    // Focus shows only while the keyboard drives the panel: a clicked row
    // does not stay lit.
    color: root.hovered || root.activeFocus && FocusModality.keyboard ? Theme.controlTileHover : "transparent"
    activeFocusOnTab: true
    border.width: Theme.focusWidth(activeFocus)
    border.color: Theme.focusRing
    Accessible.role: Accessible.Button
    Accessible.name: root.row.title || ""
    Accessible.description: root.status === "waiting" ? I18n.tr("Your move") : root.timeLabel()
    Accessible.onPressAction: root.opened()

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.opened();
            event.accepted = true;
        } else if (root.deletable && event.key === Qt.Key_Delete) {
            root.deleteRequested();
            event.accepted = true;
        } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
            const next = root.nextItemInFocusChain(event.key === Qt.Key_Down);
            if (next)
                next.forceActiveFocus();
            event.accepted = true;
        }
    }

    function timeLabel() {
        const at = root.row.updatedAt || 0;
        const time = AssistantHelpers.historyTime(at, Assistant.now);
        const locale = Qt.locale(I18n.language);
        switch (time.kind) {
        case "now": return I18n.tr("now");
        case "minutes": return I18n.format("%1 min", [time.value]);
        case "time": return Qt.formatTime(new Date(at), Settings.timeFormat);
        case "yesterday": return I18n.tr("Yesterday");
        case "weekday": return locale.toString(new Date(at), "ddd");
        default: return locale.toString(new Date(at), "d MMM");
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.opened()
    }

    Sym {
        id: mark
        visible: !!root.row.routine
        x: Theme.scaled(9)
        anchors.verticalCenter: parent.verticalCenter
        name: "event"
        size: Theme.iconMedium
        color: Theme.accentText
    }

    Column {
        id: content
        anchors.left: parent.left
        anchors.leftMargin: mark.visible ? Theme.scaled(9) + mark.width + Theme.scaled(8) : Theme.scaled(9)
        anchors.right: trailing.left
        anchors.rightMargin: Theme.scaled(9)
        anchors.verticalCenter: parent.verticalCenter

        Text {
            width: parent.width
            text: root.row.title || ""
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Theme.textHi
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.control
            font.weight: Theme.weightMedium
        }

        Text {
            width: parent.width
            visible: root.showPreview && text !== ""
            text: root.status === "running" || root.status === "waiting"
                ? (Assistant.turn && Assistant.turn.conversation === root.row.id
                    ? I18n.tr(Assistant.turn.step || "") : root.row.preview || "")
                : root.row.preview || ""
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Theme.textMid
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
        }
    }

    Item {
        id: trailing
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(8)
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(when.visible ? when.implicitWidth : 0, chip.visible ? chip.width : 0,
            remove.visible ? remove.width : 0)
        height: Theme.scaled(24)

        Text {
            id: when
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            visible: !chip.visible && !remove.visible
            text: root.timeLabel()
            color: Theme.textDim
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.features: Theme.tabularNumberFeatures
        }

        // Working, or the amber "Your move".
        Rectangle {
            id: chip
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            visible: (root.status === "running" || root.status === "waiting") && !remove.visible
            width: chipText.implicitWidth + Theme.scaled(16)
            height: Theme.scaled(21)
            radius: Theme.assistantRowRadius
            color: root.status === "waiting" ? Theme.amberBg : Theme.accentAlpha(0.2)

            Text {
                id: chipText
                anchors.centerIn: parent
                text: root.status === "waiting" ? I18n.tr("Your move") : I18n.tr("Working")
                color: Theme.textHi
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                font.weight: Theme.weightSemibold
            }
        }

        Rectangle {
            id: remove
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            visible: root.deletable && root.pointed
            width: Theme.scaled(24)
            height: width
            radius: Theme.assistantRowRadius
            color: deleteMouse.containsMouse ? Theme.controlTile : "transparent"
            Accessible.role: Accessible.Button
            Accessible.name: I18n.format("Delete “%1”", [root.row.title || ""])
            Accessible.onPressAction: root.deleteRequested()

            Sym {
                anchors.centerIn: parent
                name: "delete"
                size: Theme.iconMedium
                color: deleteMouse.containsMouse ? Theme.redText : Theme.textMid
            }

            MouseArea {
                id: deleteMouse
                anchors.fill: parent
                anchors.margins: -Theme.scaled(4)
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.deleteRequested()
            }
        }
    }
}
