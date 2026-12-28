pragma ComponentBehavior: Bound
import QtQuick
import "Common"
import "Dialogs"

// The dialog that changes your password (Dialogs/PasswordPage.qml). It keeps
// the keyboard and stays when something else is clicked, so what is typed
// here can't end up in another window. Closing it destroys the page, and with
// it all that was typed.
DialogWindow {
    id: root

    readonly property PasswordPage form: page.item as PasswordPage

    layerName: "qs-password"
    name: I18n.tr("Change your password")
    screen: PasswordChange.screen ?? Screens.focused
    open: PasswordChange.open
    firm: true
    cardWidth: Theme.scaled(371)
    contentHeight: form ? form.implicitHeight : Theme.scaled(180)
    onDismissed: PasswordChange.close()

    Loader {
        id: page
        width: parent.width
        focus: true
        active: root.present
        sourceComponent: PasswordPage {
            Component.onCompleted: Qt.callLater(takeFocus)
            onClosed: PasswordChange.close()
        }
    }
}
