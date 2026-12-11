pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import "../Common"

// His menu's Move to workspace (AssistantWindow.qml): his display's
// workspaces as the bar's strip numbers them, the one he is on marked. A
// choice moves him there and the person stays where they are. It opens
// where his menu was, in his own surface, so it needs no window of its own.
//
// Keyboard as in his menu (DrawerMenu): the first other workspace takes
// focus as it opens, Left and Right move (wrapping), Home and End jump,
// Return, Enter or Space choose, and Escape closes it.
Controls.Popup {
    id: root

    // [{ id, label, here }] (AssistantHelpers.workspaceChoices)
    property var choices: []
    signal chosen(int id)

    function choose(id) {
        close();
        chosen(id);
    }

    function focusChoice(index) {
        const count = choices.length;
        if (count === 0)
            return;
        const item = chipRepeater.itemAt(((index % count) + count) % count);
        if (item)
            item.forceActiveFocus();
    }

    padding: Theme.scaled(8)
    modal: false
    focus: true
    closePolicy: Controls.Popup.CloseOnEscape | Controls.Popup.CloseOnPressOutsideParent

    onOpened: Qt.callLater(() => {
        if (root.opened)
            root.focusChoice(Math.max(0, root.choices.findIndex(choice => !choice.here)));
    })

    background: Rectangle {
        radius: 10
        color: Theme.menuBg
        border.width: 1
        border.color: Theme.hairline
    }

    contentItem: Column {
        spacing: Theme.scaled(7)
        Accessible.role: Accessible.PopupMenu
        Accessible.name: I18n.tr("Move Whiz to")

        Text {
            leftPadding: Theme.scaled(2)
            text: I18n.tr("Move Whiz to")
            color: Theme.textLow
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            Accessible.ignored: true
        }

        Row {
            spacing: Theme.scaled(6)

            Repeater {
                id: chipRepeater
                model: root.choices

                delegate: Rectangle {
                    id: chip

                    required property var modelData
                    required property int index

                    width: Math.max(Theme.scaled(28), chipLabel.implicitWidth + Theme.scaled(14))
                    height: Theme.scaled(28)
                    radius: Theme.scaled(8)
                    color: modelData.here ? Theme.accent : Theme.chip
                    border.width: Theme.focusWidth(activeFocus)
                    border.color: Theme.focusRing
                    activeFocusOnTab: true
                    Accessible.role: Accessible.MenuItem
                    Accessible.name: I18n.format("Workspace %1", [modelData.label])
                    Accessible.description: modelData.here ? I18n.tr("Whiz is here") : ""
                    Accessible.onPressAction: root.choose(chip.modelData.id)

                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Right) root.focusChoice(index + 1);
                        else if (event.key === Qt.Key_Left) root.focusChoice(index - 1);
                        else if (event.key === Qt.Key_Home) root.focusChoice(0);
                        else if (event.key === Qt.Key_End) root.focusChoice(root.choices.length - 1);
                        else if (event.key === Qt.Key_Escape) root.close();
                        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                                || event.key === Qt.Key_Space) root.choose(chip.modelData.id);
                        else return;
                        event.accepted = true;
                    }

                    StateLayer {
                        anchors.fill: parent
                        radius: parent.radius
                        hovered: chipMouse.containsMouse
                        pressed: chipMouse.pressed
                        tint: chip.modelData.here ? Theme.accentFg : Theme.textHi
                        pressPoint: Qt.point(chipMouse.mouseX, chipMouse.mouseY)
                    }

                    Text {
                        id: chipLabel
                        anchors.centerIn: parent
                        text: chip.modelData.label
                        color: chip.modelData.here ? Theme.accentFg : Theme.textHi
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.control
                        font.weight: Theme.weightMedium
                        Accessible.ignored: true
                    }

                    MouseArea {
                        id: chipMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.choose(chip.modelData.id)
                    }
                }
            }
        }
    }
}
