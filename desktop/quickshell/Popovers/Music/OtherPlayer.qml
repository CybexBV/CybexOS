import QtQuick
import "../../Common"

// Another player with something to show. The row brings it to the top; its
// button, or Space, plays or pauses it where it is.
MusicRow {
    id: root

    required property var modelData
    readonly property bool playing: modelData !== null && modelData.isPlaying
    readonly property string name: Media.nameFor(modelData)

    function toggle() {
        if (modelData !== null && modelData.canTogglePlaying)
            modelData.togglePlaying();
    }

    title: modelData ? modelData.trackTitle : ""
    detail: playing ? I18n.format("%1 · playing", [name]) : I18n.format("%1 · paused", [name])
    markSize: Theme.scaled(24)
    accessibleName: I18n.format("Show %1", [name])
    accessibleDetail: title
    onPressed: Media.pin(modelData)

    Keys.onSpacePressed: root.toggle()

    mark: MediaArt {
        anchors.fill: parent
        markSize: width
        player: root.modelData
        markOnly: true
        appIcon: true
        tile: false
        markColor: Theme.textMid
    }

    Rectangle {
        id: button
        objectName: root.objectName + "-play"
        width: Theme.scaled(31)
        height: width
        radius: width / 2
        enabled: root.modelData !== null && root.modelData.canTogglePlaying
        opacity: enabled ? 1 : 0.4
        color: mouse.containsMouse ? Qt.tint(Theme.controlTileHover, Theme.chipHover) : Theme.controlTileHover
        scale: mouse.pressed && !Theme.reducedMotion ? 0.94 : 1
        activeFocusOnTab: enabled
        border.width: Theme.focusWidth(activeFocus)
        border.color: Theme.focusRing
        Accessible.role: Accessible.Button
        Accessible.name: root.playing ? I18n.format("Pause %1", [root.name]) : I18n.format("Play %1", [root.name])
        Accessible.onPressAction: root.toggle()

        Behavior on scale {
            NumberAnimation { duration: Theme.pressDuration; easing.type: Easing.OutCubic }
        }

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                root.toggle();
                event.accepted = true;
            }
        }

        Sym {
            anchors.centerIn: parent
            name: root.playing ? "pause" : "play_arrow"
            blend: true
            size: Theme.iconMedium
            color: Theme.textHi
        }

        MouseArea {
            id: mouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                button.forceActiveFocus();
                root.toggle();
            }
        }
    }
}
