import QtQuick

// Sees to it that a window over the desktop gets the keyboard it asked for.
// Hyprland gives it as the window maps; when another window of the shell
// leaves in that same moment, it can go back to the app underneath instead,
// and typing and Escape with it. The window lets go for a moment then, and
// asks again: its `keyboardFocus` is None while `lettingGo`.
Item {
    id: root

    // It is shown and wants the keyboard.
    property bool wanted: false
    // It has it: `Window.active` of what is in it.
    property bool held: false
    property bool lettingGo: false
    property int asked: 0

    visible: false
    onWantedChanged: {
        lettingGo = false;
        asked = 0;
    }

    // Not for ever: the lock screen may have it, or a grab of an app.
    Timer {
        interval: 250
        repeat: true
        running: root.wanted && !root.held && !root.lettingGo && root.asked < 8
        onTriggered: {
            root.asked++;
            root.lettingGo = true;
        }
    }

    Timer {
        interval: 50
        running: root.lettingGo
        onTriggered: root.lettingGo = false
    }
}
