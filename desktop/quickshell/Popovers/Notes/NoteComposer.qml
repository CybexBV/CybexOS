pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/NotesHelpers.js" as NotesHelpers
import ".."

// The write box, first in the panel and ready to type in. What is in it stays
// in Notes until it is kept, so closing the panel loses nothing.
Rectangle {
    id: root

    signal kept(string id)
    // Down from the last line, on to the cards.
    signal leftDown()

    radius: Theme.controlTileRadius
    color: Theme.controlWell
    border.width: field.active ? Theme.focusRingWidth : 0
    border.color: Theme.focusRing
    implicitHeight: field.y + field.implicitHeight + Theme.scaled(8.5)

    function restore() {
        field.set(Notes.draft);
    }

    function prepareFocus() {
        field.prepareFocus();
    }

    function takeFocus() {
        field.takeFocus();
    }

    function keep() {
        const id = NotesHelpers.isBlank(field.text) ? "" : Notes.keep(field.text);
        if (id !== "") {
            field.set("");
            Notes.draft = "";
            Notes.flush();
            kept(id);
        }
        field.takeFocus();
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.IBeamCursor
        onClicked: field.takeFocus()
    }

    NoteText {
        id: field
        objectName: "noteWrite"
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(14)
        anchors.right: keepButton.left
        anchors.rightMargin: Theme.controlGap
        y: Theme.scaled(12.5)
        height: implicitHeight
        enabled: Notes.ready
        least: Theme.scaled(30)
        most: lineHeight * 6
        placeholder: I18n.tr("Write something down…")
        accessibleName: I18n.tr("Write a note")
        onTyped: Notes.draft = text
        onKeyed: event => {
            const enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter;
            if (enter && !(event.modifiers & Qt.ShiftModifier)) {
                root.keep();
                event.accepted = true;
            } else if (event.key === Qt.Key_Down && event.modifiers === Qt.NoModifier && onLastLine) {
                root.leftDown();
                event.accepted = true;
            }
        }
    }

    PanelButton {
        id: keepButton
        objectName: "noteKeep"
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(7)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.scaled(7)
        primary: true
        enabled: Notes.ready
        label: I18n.tr("Keep")
        onTriggered: root.keep()
    }
}
