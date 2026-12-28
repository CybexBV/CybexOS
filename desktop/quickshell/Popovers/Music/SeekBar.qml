import QtQuick
import "../../Common"
import "../../Common/Format.js" as Format

// How far the track is, on its cover. It is thicker under the pointer, with
// the time the pointer is over. A drag previews and seeks once, on release.
Item {
    id: root

    property real length: 0
    property real position: 0
    property bool seekable: false
    // A stream has no far end: its line is full.
    property bool live: false
    signal sought(real seconds)

    property real preview: -1
    readonly property real shown: preview >= 0 ? preview : position
    readonly property real ratio: live ? 1 : length > 0 ? Format.clamp01(shown / length) : 0
    readonly property bool held: seekable && (mouse.containsMouse || mouse.pressed)

    function timeAt(x) {
        return Format.clamp01(x / width) * length;
    }

    implicitHeight: Theme.scaled(16)
    activeFocusOnTab: seekable
    Accessible.role: Accessible.Slider
    Accessible.name: I18n.tr("Seek")
    Accessible.description: Format.mmss(position)
    Accessible.onIncreaseAction: root.sought(position + 10)
    Accessible.onDecreaseAction: root.sought(position - 10)

    Rectangle {
        id: track
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: Theme.scaled(root.held ? 7 : 5)
        radius: height / 2
        color: Qt.rgba(1, 1, 1, 0.28)

        Behavior on height {
            NumberAnimation { duration: Theme.chipFadeDuration }
        }

        Rectangle {
            width: parent.width * root.ratio
            height: parent.height
            radius: parent.radius
            color: "#ffffff"
            opacity: root.live ? 0.5 : 1
        }
    }

    Rectangle {
        visible: root.seekable
        x: parent.width * root.ratio - width / 2
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.scaled(13)
        height: width
        radius: width / 2
        color: "#ffffff"
        scale: root.held ? 1 : 0

        Behavior on scale {
            NumberAnimation { duration: Theme.chipFadeDuration }
        }
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: -Theme.scaled(4)
        radius: Theme.controlRowRadius
        color: "transparent"
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: "#ffffff"
    }

    Rectangle {
        objectName: "musicSeekTime"
        visible: root.held
        x: Math.max(0, Math.min(root.width - width, mouse.mouseX - width / 2))
        y: -height - Theme.scaled(2)
        width: under.implicitWidth + Theme.scaled(12)
        height: under.implicitHeight + Theme.scaled(6)
        radius: Theme.chipRadius
        color: Theme.popBg
        border.width: 1
        border.color: Theme.stroke

        Text {
            id: under
            anchors.centerIn: parent
            text: Format.mmss(root.timeAt(mouse.mouseX))
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            font.weight: Theme.weightSemibold
            font.features: Theme.tabularNumberFeatures
            color: Theme.textHi
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        enabled: root.seekable
        preventStealing: true
        cursorShape: Qt.PointingHandCursor
        onPressed: mouse => {
            root.forceActiveFocus();
            root.preview = root.timeAt(mouse.x);
        }
        onPositionChanged: mouse => {
            if (pressed)
                root.preview = root.timeAt(mouse.x);
        }
        onReleased: mouse => {
            root.sought(root.timeAt(mouse.x));
            root.preview = -1;
        }
        onCanceled: root.preview = -1
    }
}
