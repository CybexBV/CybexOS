pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/Format.js" as Format

// The times sit either side of the Island's seek target and below the
// floating panel's line. Only a release commits a seek.
Item {
    id: seek

    required property bool inIsland
    required property color highlight
    required property string trackKey
    readonly property real len: Media.length
    readonly property bool seekable: Media.player !== null && Media.player.canSeek && len > 0
    readonly property bool live: Media.player !== null && len <= 0 && !Media.player.canSeek
    readonly property bool hovered: seekMouse.containsMouse || seekMouse.pressed
    property real preview: -1
    readonly property real shownPosition: preview >= 0 ? preview : Media.position
    readonly property real ratio: len > 0 ? Format.clamp01(shownPosition / len) : 0
    readonly property real start: inIsland ? elapsed.width + Theme.px(13) : 0
    readonly property real span: Math.max(1, width - start - (inIsland && len > 0 ? endTime.width + Theme.px(13) : 0))

    onTrackKeyChanged: preview = -1
    onVisibleChanged: preview = -1
    function timeAt(x) {
        return Format.clamp01(x / span) * len;
    }

    height: inIsland ? Theme.px(42) : 52
    Accessible.role: seekable ? Accessible.Slider : Accessible.StaticText
    Accessible.name: live ? I18n.tr("Live") : I18n.tr("Seek")
    Accessible.description: Format.mmss(Media.position)
    Accessible.onIncreaseAction: Media.seekBy(10)
    Accessible.onDecreaseAction: Media.seekBy(-10)

    // MPRIS gives us position and duration, but no audio samples. The
    // waveform is a fixed design. Only the playhead and the ink move.
    Item {
        id: wave
        x: seek.start
        width: seek.span
        height: parent.height
        visible: seek.inIsland
        readonly property int count: Math.max(1, Math.floor(width / Theme.px(4.5)))
        readonly property real step: width / count
        readonly property var peaks: [3, 5, 8, 4, 12, 7, 9, 15, 6, 8, 12, 11, 5, 18, 30, 21, 14, 19, 9, 11,
            7, 12, 17, 13, 23, 18, 29, 34, 24, 31, 12, 21, 15, 20, 15, 16, 11, 6, 10, 7, 9, 14, 7, 16,
            21, 11, 33, 23, 19, 26, 17, 24, 11, 17, 14, 19, 9, 16, 8, 5, 10, 12, 18, 13, 19, 24, 21,
            14, 30, 22, 16, 19, 11, 14, 16, 9, 11, 7, 9, 15, 18, 14, 11, 14, 7, 6, 9, 4, 3]

        Repeater {
            model: seek.inIsland ? wave.count : 0
            Rectangle {
                required property int index
                readonly property real part: (index + 0.5) / wave.count
                x: wave.step * (index + 0.5) - width / 2
                anchors.verticalCenter: parent.verticalCenter
                width: wave.step * 0.6
                height: Theme.px(wave.peaks[Math.floor(part * wave.peaks.length)])
                radius: width / 2
                color: seek.live || part < seek.ratio ? seek.highlight : Qt.alpha(Theme.textHi, 0.25)
            }
        }

        Rectangle {
            visible: seek.len > 0
            anchors.verticalCenter: parent.verticalCenter
            x: seek.ratio * (parent.width - width)
            height: parent.height - (seek.hovered ? 0 : Theme.px(4))
            width: Theme.px(3)
            radius: width / 2
            color: Theme.textHi
        }

        Rectangle {
            visible: seekMouse.containsMouse && seek.seekable
            x: Math.max(0, Math.min(parent.width - width, seekMouse.mouseX - width / 2))
            width: Theme.px(2)
            height: parent.height
            radius: width / 2
            color: Qt.alpha(Theme.textHi, 0.7)
        }
    }

    Rectangle {
        id: line
        visible: !seek.inIsland
        y: 24 - height / 2
        width: parent.width
        height: seek.hovered && seek.seekable ? 6 : 4
        radius: height / 2
        color: Qt.rgba(Theme.textHi.r, Theme.textHi.g, Theme.textHi.b, 0.14)

        Behavior on height {
            NumberAnimation { duration: Theme.reducedMotion ? 0 : Theme.quick }
        }

        Rectangle {
            width: seek.live ? parent.width : parent.width * seek.ratio
            height: parent.height
            radius: parent.radius
            color: seek.seekable ? seek.highlight : Theme.textFaint
        }

        Rectangle {
            visible: seek.seekable
            x: parent.width * seek.ratio - width / 2
            anchors.verticalCenter: parent.verticalCenter
            width: 12
            height: 12
            radius: 6
            color: Theme.textHi
            scale: seek.hovered ? 1 : 0

            Behavior on scale {
                NumberAnimation { duration: Theme.reducedMotion ? 0 : Theme.quick }
            }
        }
    }

    // The time under the pointer.
    Rectangle {
        visible: seekMouse.containsMouse && seek.seekable
        x: Math.max(0, Math.min(seek.width - width, seekMouse.x + seekMouse.mouseX - width / 2))
        y: seekMouse.y - height - 2
        width: hoverTime.implicitWidth + 12
        height: hoverTime.implicitHeight + 6
        radius: 5
        color: Theme.menuBg
        border.width: 1
        border.color: Theme.hairline

        Text {
            id: hoverTime
            anchors.centerIn: parent
            text: Format.mmss(seek.timeAt(seekMouse.mouseX))
            font.family: Theme.fontNumeric
            font.pixelSize: seek.inIsland ? Theme.type(13) : Theme.typography.metadata
            font.weight: Theme.weightSemibold
            font.features: Theme.tabularNumberFeatures
            color: Theme.textHi
        }
    }

    MouseArea {
        id: seekMouse
        x: seek.start
        y: (parent.height - height) / 2 + (seek.inIsland ? 0 : -2)
        width: seek.span
        height: seek.inIsland ? parent.height : line.height + 16
        hoverEnabled: true
        enabled: seek.seekable
        cursorShape: Qt.PointingHandCursor
        preventStealing: true
        onPressed: mouse => seek.preview = seek.timeAt(mouse.x)
        onPositionChanged: mouse => {
            if (pressed && seek.preview >= 0)
                seek.preview = seek.timeAt(mouse.x);
        }
        onReleased: mouse => {
            if (seek.preview >= 0)
                Media.seek(seek.timeAt(mouse.x));
            seek.preview = -1;
        }
        onCanceled: seek.preview = -1
    }

    Text {
        id: elapsed
        anchors.left: parent.left
        y: seek.inIsland ? (parent.height - height) / 2 : 34
        text: seek.live ? I18n.tr("Live") : Format.mmss(seek.shownPosition)
        font.family: Theme.fontNumeric
        font.pixelSize: seek.inIsland ? Theme.type(13) : Theme.typography.metadata
        font.weight: seek.live ? Theme.weightBold : Theme.weightMedium
        font.features: Theme.tabularNumberFeatures
        font.capitalization: seek.live ? Font.AllUppercase : Font.MixedCase
        color: seek.live ? Theme.redText : Theme.textMid
    }

    Text {
        id: endTime
        anchors.right: parent.right
        y: elapsed.y
        visible: seek.len > 0
        text: Media.showRemaining ? "-" + Format.mmss(seek.len - seek.shownPosition)
            : Format.mmss(seek.len)
        font.family: Theme.fontNumeric
        font.pixelSize: seek.inIsland ? Theme.type(13) : Theme.typography.metadata
        font.weight: Theme.weightMedium
        font.features: Theme.tabularNumberFeatures
        color: endMouse.containsMouse ? Theme.textHi : Theme.textDim
        Accessible.role: Accessible.Button
        Accessible.name: Media.showRemaining ? I18n.tr("Show track length") : I18n.tr("Show time remaining")
        Accessible.onPressAction: Media.showRemaining = !Media.showRemaining

        MouseArea {
            id: endMouse
            anchors.fill: parent
            anchors.margins: -6
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: Media.showRemaining = !Media.showRemaining
        }
    }
}
