import QtQuick
import "../../Common"

// Wi-Fi or Bluetooth on the Control Center: a round switch, its name and what
// it is connected to, and the arrow to its page. The words and the arrow are
// one button; the switch is another.
Item {
    id: root

    property string glyph: ""
    property string title: ""
    property string detail: ""
    property string suffix: ""
    property bool on: false
    property color ink: Island.ink
    property bool actionOnly: false
    property bool switchable: true
    property real inset: Theme.px(20)
    signal toggled()
    signal opened()

    implicitHeight: Math.max(knob.height, words.implicitHeight) + Theme.px(32)

    RoundButton {
        id: knob
        objectName: root.objectName + "Switch"
        x: root.inset
        anchors.verticalCenter: parent.verticalCenter
        glyph: root.glyph
        on: root.on
        checkable: !root.actionOnly
        glyphSize: Theme.type(Island.active ? 23 : 18)
        rest: Island.styled && on ? Qt.alpha(root.ink, 0.15) : on ? Theme.accent : Theme.chip
        lit: Island.styled && on ? Qt.alpha(root.ink, 0.25) : on ? Theme.accent : Theme.chipHover
        ink: !enabled ? Theme.textDisabled : Island.styled && on ? root.ink : on ? Theme.textOnAccent : Theme.textHi
        enabled: root.switchable
        accessibleName: root.title
        onClicked: root.actionOnly ? root.opened() : root.toggled()
    }

    Rectangle {
        id: page
        objectName: root.objectName + "Page"
        anchors.left: knob.right
        anchors.leftMargin: Theme.px(6)
        anchors.right: parent.right
        anchors.rightMargin: Theme.px(6)
        anchors.verticalCenter: parent.verticalCenter
        height: words.implicitHeight + Theme.px(12)
        radius: Theme.px(10)
        color: "transparent"
        border.width: Theme.focusWidth(activeFocus)
        border.color: Theme.focusRing
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: root.title
        Accessible.description: [root.detail, root.suffix].filter(Boolean).join(", ")
        Accessible.onPressAction: root.opened()

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                root.opened();
                event.accepted = true;
            }
        }

        Column {
            id: words
            x: Theme.px(6)
            width: arrow.x - x - Theme.px(4)
            anchors.verticalCenter: parent.verticalCenter

            Text {
                width: parent.width
                text: root.title
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Island.active ? Theme.typography.secondary : Theme.typography.primary
                font.weight: Theme.weightMedium
                color: Island.active ? Theme.textMid : Theme.textHi
                Accessible.ignored: true
            }

            Item {
                width: parent.width
                visible: root.detail !== ""
                height: primary.implicitHeight
                Text {
                    id: primary
                    width: Math.min(implicitWidth, parent.width)
                    text: root.detail
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Island.active ? Theme.type(root.width > Theme.px(220) ? 19 : 15) : Theme.typography.primary
                    font.weight: Island.active ? Theme.weightBold : Theme.weightRegular
                    color: Island.active ? Theme.textHi : Theme.textMid
                    Accessible.ignored: true
                }
                Text {
                    x: primary.width + Theme.px(8)
                    width: Math.max(0, parent.width - x)
                    anchors.baseline: primary.baseline
                    text: root.suffix
                    textFormat: Text.PlainText
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    elide: Text.ElideRight
                    color: Theme.textMid
                    Accessible.ignored: true
                }
            }
        }

        Sym {
            id: arrow
            anchors.right: parent.right
            anchors.rightMargin: Theme.px(4)
            anchors.verticalCenter: parent.verticalCenter
            name: "chevron_right"
            size: Theme.type(18)
            color: pageMouse.containsMouse ? Theme.textHi : Theme.textFaint
        }

        MouseArea {
            id: pageMouse
            anchors.fill: parent
            anchors.topMargin: -Theme.px(8)
            anchors.bottomMargin: -Theme.px(8)
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                page.forceActiveFocus();
                root.opened();
            }
        }
    }
}
