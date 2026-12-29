import QtQuick

// A small labelled notification button (Expand group, Dismiss group, the
// snooze choices). The chip keeps its compact height; its hit area reaches
// past it to at least a 32 px target, as SettingsAction's does.
Rectangle {
    id: root
    property string text: ""
    // Over a toast stack the button floats on windows and the wallpaper, so it
    // takes the cards' own surface and edge, as the overflow chip does;
    // elsewhere it sits on a card and keeps the quiet hover fill.
    property bool floating: false
    readonly property real ringWidth: Theme.focusWidth(activeFocus)
    signal triggered()
    readonly property real hitInsetX: Math.min(0, (width - Theme.inlineActionHeight) / 2)
    readonly property real hitInsetY: Math.min(0, (height - Theme.inlineActionHeight) / 2)
    implicitWidth: label.implicitWidth + Theme.controlSpacing * 2
    implicitHeight: Math.max(Theme.chipHeight, label.implicitHeight + 10)
    radius: Theme.chipRadius
    color: floating ? (hover.hovered || activeFocus ? Theme.surfaceMenu : Theme.panelSurface)
        : hover.hovered || activeFocus ? Theme.hoverFillStrong : Theme.hoverFill
    border.width: ringWidth > 0 ? ringWidth : floating ? Math.max(1, Theme.surfaceBorderWidth) : 0
    border.color: ringWidth > 0 ? Theme.focusRing
        : Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.stroke
    activeFocusOnTab: visible && enabled
    Accessible.role: Accessible.Button
    Accessible.name: text
    Accessible.onPressAction: if (root.enabled) root.triggered()
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.triggered();
            event.accepted = true;
        }
    }
    HoverHandler { id: hover }
    Text {
        id: label
        anchors.centerIn: parent
        text: root.text
        textFormat: Text.PlainText
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.metadata
        color: Theme.textMid
    }
    MouseArea {
        anchors.fill: parent
        anchors.leftMargin: root.hitInsetX
        anchors.rightMargin: root.hitInsetX
        anchors.topMargin: root.hitInsetY
        anchors.bottomMargin: root.hitInsetY
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            root.forceActiveFocus();
            root.triggered();
        }
    }
}
