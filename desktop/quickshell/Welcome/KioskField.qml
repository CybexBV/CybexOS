import QtQuick

// The installer's text field. On a step (`plain`) it is only its text over a
// rule that lights up with focus; in a sheet it is a deep well whose edge and
// soft glow do. An icon, if any, sits on the left.
FocusScope {
    id: root
    property alias text: input.text
    property alias input: input
    property string placeholder: ""
    property string icon: ""
    property bool plain: false
    property real designHeight: 52
    property real fontSize: 18
    property int maximumLength: 200
    property string label: placeholder
    readonly property real inset: Kiosk.px(plain ? 0 : 16)
    signal accepted()
    implicitHeight: Kiosk.px(designHeight)
    implicitWidth: Kiosk.px(320)
    opacity: enabled ? 1 : 0.45
    activeFocusOnTab: enabled && visible
    Accessible.role: Accessible.EditableText
    Accessible.name: label
    Rectangle {
        anchors.fill: parent
        anchors.margins: -Kiosk.px(3)
        radius: well.radius + Kiosk.px(3)
        color: "transparent"
        border.width: Kiosk.px(3)
        border.color: Kiosk.accentGlow
        visible: !root.plain && input.activeFocus
    }
    Rectangle {
        id: well
        anchors.fill: parent
        visible: !root.plain
        radius: Kiosk.px(12)
        color: Kiosk.bgDeep
        border.width: Kiosk.hair
        border.color: input.activeFocus ? Kiosk.accent : Kiosk.line2
    }
    Rectangle {
        visible: root.plain
        anchors.bottom: parent.bottom
        width: parent.width
        height: Math.max(1, Kiosk.px(2))
        color: input.activeFocus ? Kiosk.ink : Kiosk.line2
    }
    KioskIcon {
        id: glyph
        visible: root.icon !== ""
        name: root.icon
        x: root.inset
        anchors.verticalCenter: parent.verticalCenter
        designSize: root.plain ? 22 : 18
        color: input.activeFocus ? Kiosk.ink : Kiosk.faint
    }
    TextInput {
        id: input
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: root.inset + (glyph.visible ? glyph.width + Kiosk.px(11) : 0)
        anchors.rightMargin: root.inset
        anchors.verticalCenter: parent.verticalCenter
        focus: true
        clip: true
        maximumLength: root.maximumLength
        color: Kiosk.ink
        selectionColor: Kiosk.accentLine
        selectedTextColor: Kiosk.ink
        font.family: Kiosk.sans
        font.pixelSize: Math.max(1, Math.round(Kiosk.px(root.fontSize)))
        Accessible.role: Accessible.EditableText
        Accessible.name: root.label
        onAccepted: root.accepted()
        KioskText {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            visible: input.text === "" && !input.preeditText
            text: root.placeholder
            size: root.fontSize
            tone: "faint"
            elide: Text.ElideRight
        }
    }
    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.IBeamCursor
        acceptedButtons: Qt.NoButton
    }
}
