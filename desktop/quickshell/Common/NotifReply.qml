import QtQuick
import "../Popovers"

// Answering a message where it is: a line to type in and a round button that
// takes the accent as soon as there is somebody typing.
WellField {
    id: root

    // Whose message it is, "" when the title doesn't say; `hint` is what the
    // sender calls it, which says more than "Reply" only when it is a phrase.
    property string name: ""
    property string hint: ""
    // Also true in a window that doesn't have the keyboard yet.
    readonly property bool typing: input.focus
    readonly property bool ready: text.trim() !== ""
    signal sent(string message)
    // Sent, or Escape: whoever holds it takes the focus back.
    signal escaped()

    function send() {
        if (!ready) {
            input.forceActiveFocus();
            return;
        }
        const message = text;
        text = "";
        root.sent(message);
        root.escaped();
    }

    implicitHeight: Theme.scaled(33)
    placeholder: /\S\s+\S/.test(hint) ? hint : name !== "" ? I18n.format("Reply to %1", [name]) : I18n.tr("Reply")
    onAccepted: send()
    Keys.onEscapePressed: root.escaped()

    Rectangle {
        id: button
        objectName: "send"
        width: Theme.scaled(27)
        height: width
        radius: height / 2
        color: root.typing || root.ready ? Theme.accent : Theme.controlTileHover
        border.width: Theme.focusWidth(activeFocus)
        border.color: root.ready ? Theme.textOnAccent : Theme.focusRing
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: I18n.tr("Send reply")
        Accessible.onPressAction: root.send()

        Behavior on color {
            ColorAnimation { duration: Theme.chipFadeDuration }
        }

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                root.send();
                event.accepted = true;
            }
        }

        Sym {
            anchors.centerIn: parent
            name: "arrow_upward"
            size: Theme.iconSmall
            color: root.typing || root.ready ? Theme.textOnAccent : Theme.textMid
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.send()
        }
    }
}
