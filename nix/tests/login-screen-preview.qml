// The login screen (desktop/sddm/Main.qml) in the states the greeter's test
// mode can't reach without SDDM's daemon: a refused password with Caps Lock
// on and a word from PAM, the power buttons, three accounts with their list
// open, and Dutch text. nix/tests/login-screen.nix loads it in the real
// greeter beside the theme; it never ships.
import QtQuick

Main {
    language: "nl"
    canReboot: true
    canPowerOff: true
    failed: true
    capsLock: true
    message: "Account locked for 10 minutes"
    lastUserIndex: 1
    users: ListModel {
        ListElement { name: "alex"; realName: "Alex de Vries" }
        ListElement { name: "sam"; realName: "Sam Jansen" }
        ListElement { name: "robin"; realName: "" }
    }
    Component.onCompleted: Qt.callLater(() => pickerOpen = true)
}
