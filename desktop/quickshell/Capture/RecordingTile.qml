pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Popovers"
import "../Popovers/Drawer"

// A recording that runs: for how long, how much moves in it, and Stop.
Rectangle {
    id: root

    // The colour of recording, as a tint of the panel.
    readonly property color live: "#e5484d"
    property alias stopButton: stop
    readonly property real side: Theme.scaled(11)

    implicitHeight: Theme.scaled(45)
    height: implicitHeight
    radius: Theme.controlTileRadius
    color: Qt.alpha(live, 0.26)
    border.width: Settings.highContrast ? 1 : Theme.cardEdgeWidth
    border.color: Settings.highContrast ? Theme.redText : Theme.cardEdge
    Accessible.role: Accessible.Grouping
    Accessible.name: I18n.format("Recording · %1", [Recorder.elapsedLabel])

    Rectangle {
        id: dot
        x: root.side
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.scaled(10)
        height: width
        radius: width / 2
        color: "#ff5a5f"

        SequentialAnimation {
            running: root.visible && !Theme.reducedMotion
            loops: Animation.Infinite
            onRunningChanged: if (!running) dot.opacity = 1

            OpacityAnimator { target: dot; from: 1; to: 0.35; duration: Theme.turn; easing.type: Easing.InOutSine }
            OpacityAnimator { target: dot; from: 0.35; to: 1; duration: Theme.turn; easing.type: Easing.InOutSine }
        }
    }

    Text {
        id: time
        objectName: "captureTime"
        anchors.left: dot.right
        anchors.leftMargin: root.side
        anchors.verticalCenter: parent.verticalCenter
        text: Recorder.elapsedLabel
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.heading
        font.weight: Theme.weightSemibold
        font.features: Theme.tabularNumberFeatures
        color: Theme.textHi
        Accessible.ignored: true
    }

    PictureLevel {
        id: moving
        recorder: Recorder.recorderPid
        watching: root.visible && Recorder.active
        kept: bars.model
    }

    Row {
        id: wave
        readonly property real room: stop.x - time.x - time.width - root.side * 2
        anchors.left: time.right
        anchors.leftMargin: root.side
        anchors.verticalCenter: parent.verticalCenter
        height: Theme.scaled(23.5)
        spacing: Theme.scaled(2.7)

        Repeater {
            id: bars
            model: Math.max(0, Math.min(44, Math.floor((wave.room + wave.spacing) / (Theme.scaled(3.6) + wave.spacing))))

            Rectangle {
                required property int index
                readonly property real level: moving.levels[index - bars.model + moving.levels.length] || 0
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.scaled(3.6)
                height: Math.round(wave.height * (0.2 + 0.8 * level))
                radius: width / 2
                color: Theme.textMid
                opacity: 0.7
            }
        }

        HoverHandler {
            id: hover
        }

        ControlTip {
            text: I18n.tr("How much moves in the picture")
            wanted: hover.hovered
        }
    }

    PanelButton {
        id: stop
        objectName: "captureStop"
        anchors.right: parent.right
        anchors.rightMargin: root.side
        anchors.verticalCenter: parent.verticalCenter
        height: Theme.scaled(27)
        primary: true
        enabled: !CaptureStudio.stopping
        glyph: "stop"
        label: CaptureStudio.stopping ? I18n.tr("Stopping…") : I18n.tr("Stop")
        Accessible.name: I18n.tr("Stop recording")
        onTriggered: CaptureStudio.stopRecording()
    }
}
