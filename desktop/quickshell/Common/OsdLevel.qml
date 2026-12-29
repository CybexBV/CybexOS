import QtQuick
import "Format.js" as Format

// What the volume and brightness keys show (owner's design, 2026-12-29): a
// mark, twenty square blocks and the number. Muted, the blocks go quiet and
// the number says so. The wheel over it sets the level. The clock's island
// and, where that isn't in view, a window of its own draw it (OsdWindow).
Item {
    id: root

    property int block: Theme.px(14)

    readonly property var audio: Osd.sink && Osd.sink.audio ? Osd.sink.audio : null
    readonly property bool volumeKind: Osd.kind === "volume"
    readonly property bool playerKind: Osd.kind === "player"
    readonly property bool muted: (volumeKind && audio !== null && audio.muted)
        || (playerKind && Media.muted)
    readonly property real value: volumeKind
        ? (audio ? audio.volume : 0)
        : playerKind ? Media.volume
        : Math.max(0, SysInfo.brightness) / 100

    // At the end of the volume range it gives 3 px in the direction pushed
    // and settles, once per key press.
    property real give: 0

    implicitWidth: row.implicitWidth
    implicitHeight: row.implicitHeight

    SequentialAnimation {
        id: limitNudge
        property int direction: 1

        NumberAnimation { target: root; property: "give"; to: 3 * limitNudge.direction; duration: Theme.steady / 3; easing.type: Easing.OutCubic }
        NumberAnimation { target: root; property: "give"; to: -limitNudge.direction; duration: Theme.steady / 3; easing.type: Easing.InOutSine }
        NumberAnimation { target: root; property: "give"; to: 0; duration: Theme.steady / 3; easing.type: Easing.OutSine }
    }

    Connections {
        target: Osd

        function onAtLimit(direction) {
            if (Theme.reducedMotion || limitNudge.running)
                return;
            limitNudge.direction = direction;
            limitNudge.start();
        }
    }

    function turn(steps) {
        if (playerKind) {
            Media.stepVolume(steps * 0.05);
            Osd.showPlayer();
        } else if (volumeKind) {
            Osd.pushVolume(steps > 0 ? 1 : -1);
            if (audio)
                audio.volume = Format.clamp01(audio.volume + steps * 0.05);
        } else if (SysInfo.brightness < 0) {
            // Nothing has read the display yet (brightness is -1 until
            // something asks), and a step from there would land near zero.
            // Ask now; the next notch acts on it.
            SysInfo.refreshBrightness();
            Osd.show("brightness");
        } else {
            SysInfo.setBrightness(SysInfo.brightness + steps * 5);
            Osd.show("brightness");
        }
    }

    Row {
        id: row
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.px(16)

        Sym {
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.px(22)
            horizontalAlignment: Text.AlignHCenter
            name: root.playerKind ? (root.muted ? "volume_off" : "music_note")
                : root.volumeKind
                ? (root.muted || root.value === 0 ? "volume_off" : root.value < 0.5 ? "volume_down" : "volume_up")
                : "light_mode"
            size: Theme.type(22)
            color: Theme.textHi
            // From the volume to the brightness is another display,
            // not a change of this one.
            blend: root.volumeKind || root.playerKind
        }

        // Whose volume this is: the output's is unnamed, a player's is not.
        Text {
            visible: root.playerKind
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, Theme.px(140))
            text: Media.player ? Media.player.identity : ""
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightMedium
            color: Theme.textMid
        }

        LevelBlocks {
            objectName: "osdBlocks"
            anchors.verticalCenter: parent.verticalCenter
            block: root.block
            value: root.value
            dimmed: root.muted
        }

        Item {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(Theme.px(40), most.advanceWidth, muteLabel.implicitWidth)
            height: Math.max(number.implicitHeight, muteLabel.implicitHeight)

            // The widest number, so nothing moves on the way to it.
            TextMetrics {
                id: most
                font: number.font
                text: "100"
            }

            RollingText {
                id: number
                visible: !root.muted
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: root.volumeKind || root.playerKind
                    ? String(Math.round(root.value * 100))
                    : (SysInfo.brightness >= 0 ? String(SysInfo.brightness) : "–")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.type(20)
                font.weight: Theme.weightBold
                font.features: Theme.tabularNumberFeatures
                color: Theme.textHi
            }

            Text {
                id: muteLabel
                visible: root.muted
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: I18n.tr("Muted")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightMedium
                color: Theme.textMid
            }
        }
    }
}
