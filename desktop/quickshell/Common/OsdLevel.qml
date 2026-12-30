import QtQuick
import "Format.js" as Format

// Both level displays share the reading and wheel handling. The island
// shows a continuous rail and percentage. The standalone OSD uses blocks.
Item {
    id: root

    property int block: Theme.px(14)
    property int blockGap: Theme.px(3)
    property bool small: false
    property real railWidth: 0
    // False: there is no room for the blocks.
    property bool blocks: true
    // False: there is no room for a word either. Quiet blocks still say it.
    property bool words: true

    readonly property var audio: Osd.sink && Osd.sink.audio ? Osd.sink.audio : null
    readonly property bool volumeKind: Osd.kind === "volume"
    readonly property bool playerKind: Osd.kind === "player"
    readonly property bool muted: (volumeKind && audio !== null && audio.muted)
        || (playerKind && Media.muted)
    readonly property real value: volumeKind
        ? (audio ? audio.volume : 0)
        : playerKind ? Media.volume
        : Math.max(0, SysInfo.brightness) / 100

    readonly property color ink: small ? Theme.barTextHi : Theme.textHi
    readonly property color quiet: small ? Theme.barTextMid : Theme.textMid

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
        spacing: root.small ? Theme.px(root.blocks ? 8 : 3) : Theme.px(16)

        Sym {
            anchors.verticalCenter: parent.verticalCenter
            width: root.small ? Theme.px(18) : Theme.px(22)
            horizontalAlignment: Text.AlignHCenter
            name: root.playerKind ? (root.muted ? "volume_off" : "music_note")
                : root.volumeKind
                ? (root.muted || root.value === 0 ? "volume_off" : root.value < 0.5 ? "volume_down" : "volume_up")
                : "light_mode"
            size: root.small ? Theme.type(17) : Theme.type(22)
            color: root.ink
            // From the volume to the brightness is another display,
            // not a change of this one.
            blend: root.volumeKind || root.playerKind
        }

        // Whose volume this is: the output's is unnamed, a player's is not.
        Text {
            visible: root.playerKind && !root.small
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

        Rectangle {
            objectName: "islandRail"
            visible: root.small && root.blocks
            anchors.verticalCenter: parent.verticalCenter
            width: root.railWidth
            height: Theme.px(5)
            radius: height / 2
            color: Theme.barChipHover
            Rectangle {
                height: parent.height
                width: parent.width * Format.clamp01(root.value)
                radius: parent.radius
                color: root.muted ? Theme.barTextDim : Island.barInk
                Behavior on width {
                    enabled: !Theme.reducedMotion
                    NumberAnimation { duration: Theme.brief; easing.type: Easing.OutCubic }
                }
            }
        }

        LevelBlocks {
            objectName: "osdBlocks"
            visible: !root.small && root.blocks
            anchors.verticalCenter: parent.verticalCenter
            block: root.block
            gap: root.blockGap
            ink: root.ink
            rest: root.small ? Theme.barTextDim : Theme.textFaint
            track: root.small ? Theme.barChipHover : Theme.hairline
            value: root.value
            dimmed: root.muted
        }

        Item {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(root.small ? 0 : Theme.px(40), most.advanceWidth,
                root.words && (root.muted || !root.small) ? muteLabel.implicitWidth : 0)
            height: Math.max(number.implicitHeight, muteLabel.implicitHeight)

            // The widest number, so nothing moves on the way to it.
            TextMetrics {
                id: most
                font: number.font
                text: root.small ? "100%" : "100"
            }

            RollingText {
                id: number
                visible: !muteLabel.visible
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                objectName: "levelReading"
                text: !root.volumeKind && !root.playerKind && SysInfo.brightness < 0
                    ? "–" : String(Math.round(root.value * 100)) + (root.small ? "%" : "")
                font.family: Theme.fontMenu
                font.pixelSize: root.small ? Theme.typography.secondary : Theme.type(20)
                font.weight: root.small ? Theme.weightSemibold : Theme.weightBold
                font.features: Theme.tabularNumberFeatures
                color: root.muted ? root.quiet : root.ink
            }

            Text {
                id: muteLabel
                visible: root.muted && root.words
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: I18n.tr("Muted")
                font.family: Theme.fontMenu
                font.pixelSize: root.small ? Theme.typography.secondary : Theme.typography.primary
                font.weight: Theme.weightMedium
                color: root.quiet
            }
        }
    }
}
