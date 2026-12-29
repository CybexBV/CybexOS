pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Hyprland
import "../Common"
import "../Common/SettingsHelpers.js" as SettingsHelpers
import "../Common/WorkspaceHelpers.js" as WorkspaceHelpers
import "../Common/IslandHelpers.js" as Helpers

// The old place stays outlined until the clock comes back. Keep the row
// still, even as the compositor drops the last window's empty workspace.
Item {
    id: root

    required property Bar host
    required property int current
    readonly property bool flashing: flash.running
    readonly property bool moving: lead.moving || tail.moving
    property int previous: 0
    property int origin: 0
    property int destination: 0
    property var places: []
    readonly property color ink: Settings.highContrast ? Theme.barWsCurrent : SettingsHelpers.ensureContrast(
        Theme.barLightForeground ? "#96ceff" : "#14568a", Theme.barBg.toString(), 4.5)
    readonly property color numberInk: SettingsHelpers.barPalette(ink.toString()).foreground
    readonly property real pitch: width / Math.max(1, places.length)
    readonly property real pill: Math.min(Theme.px(35), pitch * 0.68)
    readonly property real centre: (lead.value + tail.value) / 2
    readonly property real span: pill + Math.abs(lead.value - tail.value) * pitch * 0.8
    implicitWidth: Theme.px(52) * places.length

    Component.onCompleted: previous = current
    onCurrentChanged: {
        const from = previous;
        previous = current;
        if (from <= 0 || current <= 0 || current === from)
            return;
        const row = WorkspaceHelpers.journey(DesktopWorkspaces.snapshot, host.outputName,
            Hyprland.workspaces.values, from, current);
        if (!row.length) {
            flash.stop();
            return;
        }
        const start = row.findIndex(entry => entry.id === from);
        const end = row.findIndex(entry => entry.id === current);
        // Keep both velocities on a quick reversal within the same strip.
        const fresh = !flash.running || places.length !== row.length
            || !places.every((entry, i) => row[i].id === entry.id);
        places = row;
        origin = start;
        destination = end;
        if (fresh) {
            lead.release(start, 0);
            tail.release(start, 0);
        }
        flash.restart();
    }

    Timer { id: flash; interval: Helpers.lasts("workspace") }
    Spring { id: lead; to: root.destination; length: 460; near: 0.001 }
    Spring { id: tail; to: root.destination; length: 650; near: 0.001 }

    Rectangle {
        objectName: "islandDeparted"
        anchors.verticalCenter: parent.verticalCenter
        x: (root.origin + 0.5) * root.pitch - width / 2
        width: root.pill * 0.84
        height: Math.min(root.height - Theme.px(6), Theme.px(24))
        radius: height / 2
        color: Qt.alpha(root.ink, 0.07)
        border.width: 1
        border.color: Qt.alpha(root.ink, 0.7)
    }

    Repeater {
        model: Math.max(0, root.places.length - 1)
        delegate: Sym {
            required property int index
            anchors.verticalCenter: parent.verticalCenter
            x: (index + 1) * root.pitch - width / 2
            name: root.destination > root.origin ? "arrow_forward" : "arrow_back"
            color: root.ink
            size: Math.min(Theme.px(13), root.pitch * 0.26)
            visible: index >= Math.min(root.origin, root.destination)
                && index < Math.max(root.origin, root.destination)
            opacity: Math.min(1, Math.max(0, (root.destination > root.origin
                ? root.centre - index - 0.5 : index + 0.5 - root.centre) * 2))
        }
    }

    Rectangle {
        id: runner
        objectName: "islandArrived"
        anchors.verticalCenter: parent.verticalCenter
        x: (root.centre + 0.5) * root.pitch - width / 2
        width: root.span
        height: Math.min(root.height - Theme.px(6), Theme.px(24))
        radius: height / 2
        color: root.ink
    }

    Repeater {
        model: root.places
        delegate: Text {
            id: number
            required property int index
            required property var modelData
            readonly property bool lit: Math.abs(index - root.centre) * root.pitch < runner.width / 2
            objectName: "islandPlace" + index
            x: index * root.pitch
            width: root.pitch
            height: root.height
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: modelData.label
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.bar
            font.weight: lit ? Theme.weightBold : Theme.weightMedium
            color: lit ? root.numberInk : index === root.origin ? root.ink
                : pointer.over ? Theme.barTextHi : Theme.barTextMid
            Accessible.role: Accessible.Button
            Accessible.name: I18n.format("Workspace %1", [text])
            Accessible.checked: index === root.destination
            Accessible.onPressAction: DesktopWorkspaces.focus(modelData.id)
            PointerCheck {
                id: pointer
                host: root.host
                target: number
                hovered: mouse.containsMouse
            }
            MouseArea {
                id: mouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: DesktopWorkspaces.focus(number.modelData.id)
            }
        }
    }
}
