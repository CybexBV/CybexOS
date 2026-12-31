import QtQuick
import "../../Common"

// One of the two levels the keys set, as a row: its mark, the blocked bar and
// the number, with the way to the rest behind it. The mark of the sound mutes
// it. The blocks shrink to whole pixels where the row is narrow.
Item {
    id: root

    property string glyph: ""
    // What pressing the mark does; without it the mark is only a mark.
    property string glyphAction: ""
    property real value: 0
    property real least: 0
    property bool off: false
    property string offText: ""
    property string accessibleName: ""
    // Where the arrow at the end leads; none without it.
    property string moreName: ""
    property string caption: ""
    property color ink: Island.ink
    readonly property bool continuous: Island.active && caption !== ""
    property int block: Theme.px(10)
    signal moved(real value)
    signal glyphPressed()
    signal morePressed()

    readonly property int markWidth: Theme.px(22)
    readonly property int numberWidth: Theme.px(continuous ? 47 : 34)
    readonly property int moreWidth: moreName !== "" ? Theme.px(28) : 0
    readonly property real room: width - markWidth - numberWidth - moreWidth - row.spacing * (moreName !== "" ? 3 : 2)
    readonly property int gap: Theme.px(3)

    width: parent ? parent.width : 0
    height: continuous ? Theme.px(58) : Theme.px(44)

    LineSlider {
        objectName: root.objectName + "Slider"
        visible: root.continuous
        y: Theme.px(27)
        width: parent.width
        value: root.value
        ink: root.off ? Theme.textLow : root.ink
        accessibleName: root.accessibleName
        onMoved: value => root.moved(Math.max(root.least, value))
    }

    Row {
        id: row
        anchors.verticalCenter: root.continuous ? undefined : parent.verticalCenter
        spacing: Theme.px(root.continuous ? 7 : 14)

        Item {
            id: mark
            objectName: root.accessibleName === "" ? "" : "levelMark"
            anchors.verticalCenter: parent.verticalCenter
            width: root.markWidth
            height: Theme.px(28)
            activeFocusOnTab: root.glyphAction !== ""
            Accessible.ignored: root.glyphAction === ""
            Accessible.role: Accessible.Button
            Accessible.name: root.glyphAction
            Accessible.onPressAction: root.glyphPressed()

            Keys.onPressed: event => {
                if (root.glyphAction !== "" && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                        || event.key === Qt.Key_Space)) {
                    root.glyphPressed();
                    event.accepted = true;
                }
            }

            Sym {
                anchors.centerIn: parent
                name: root.glyph
                size: Theme.type(20)
                color: root.continuous ? root.ink : Theme.textHi
                blend: true
            }

            Rectangle {
                anchors.fill: parent
                anchors.margins: -Theme.px(3)
                radius: Theme.px(8)
                color: "transparent"
                border.width: Theme.focusWidth(mark.activeFocus)
                border.color: Theme.focusRing
            }

            MouseArea {
                anchors.fill: parent
                anchors.margins: -Theme.px(6)
                enabled: root.glyphAction !== ""
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: {
                    mark.forceActiveFocus();
                    root.glyphPressed();
                }
            }
        }

        // As wide as the room it has: what the blocks leave stays behind them.
        Item {
            anchors.verticalCenter: parent.verticalCenter
            width: root.room
            height: root.continuous ? Theme.px(26) : blocks.height

            Text {
                anchors.fill: parent
                visible: root.continuous
                text: root.caption
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightMedium
                color: Theme.textHi
            }

            LevelBlocks {
                id: blocks
                visible: !root.continuous
                objectName: "levelBlocks"
                block: Math.max(Theme.px(4), Math.min(root.block, Math.floor((root.room - 19 * root.gap) / 20)))
                gap: root.gap
                value: root.value
                least: root.least
                dimmed: root.off
                interactive: true
                accessibleName: root.accessibleName
                onMoved: value => root.moved(value)
            }
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: root.numberWidth
            horizontalAlignment: Text.AlignRight
            text: root.off ? root.offText : String(Math.round(root.value * 100)) + (root.continuous ? "%" : "")
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: root.off ? Theme.typography.secondary : root.continuous ? Theme.typography.primary : Theme.type(16)
            font.weight: root.off ? Theme.weightMedium : Theme.weightBold
            font.features: Theme.tabularNumberFeatures
            color: root.off ? Theme.textMid : Theme.textHi
            Accessible.ignored: true
        }

        Item {
            id: more
            objectName: root.moreName === "" ? "" : root.objectName === "levelBrightness" ? "displayMore" : "levelMore"
            visible: root.moreName !== ""
            anchors.verticalCenter: parent.verticalCenter
            width: root.moreWidth
            height: Theme.px(32)
            activeFocusOnTab: visible
            Accessible.role: Accessible.Button
            Accessible.name: root.moreName
            Accessible.onPressAction: root.morePressed()

            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                    root.morePressed();
                    event.accepted = true;
                }
            }

            Rectangle {
                anchors.fill: parent
                radius: Theme.px(8)
                color: "transparent"
                border.width: Theme.focusWidth(more.activeFocus)
                border.color: Theme.focusRing
            }

            Sym {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                name: "chevron_right"
                size: Theme.type(18)
                color: moreMouse.containsMouse ? Theme.textHi : Theme.textFaint
            }

            MouseArea {
                id: moreMouse
                anchors.fill: parent
                anchors.margins: -Theme.px(4)
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    more.forceActiveFocus();
                    root.morePressed();
                }
            }
        }
    }
}
