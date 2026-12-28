import QtQuick
import "Common"
import "Dialogs"

// The one dialog about a network that is open: a Wi-Fi or the hotspot to
// share, the speed test, or Tailscale (Dialogs/). Closing it destroys the
// page, and with it every object that held a password, and ends the transfers.
DialogWindow {
    id: root

    readonly property var pages: ({ qr: "WifiShare.qml", speed: "SpeedTest.qml", tailscale: "TailscaleSetup.qml" })

    layerName: "qs-network-overlay"
    name: shownPage ? shownPage.title : ""
    screen: NetworkOverlayState.screen ?? Screens.focused
    open: NetworkOverlayState.open
    readonly property DialogPage shownPage: page.item as DialogPage
    contentHeight: shownPage ? shownPage.implicitHeight : Theme.scaled(180)
    takeBack: () => shownPage !== null && shownPage.takeBack()
    onDismissed: NetworkOverlayState.close()

    // A page is made anew each time one is opened, also over another.
    function load() {
        if (NetworkOverlayState.open || !present)
            page.source = "";
        if (NetworkOverlayState.open)
            page.source = Qt.resolvedUrl("Dialogs/" + pages[NetworkOverlayState.page]);
    }

    onOpenChanged: load()
    // Kept while it fades away.
    onPresentChanged: if (!present) load()
    Component.onCompleted: load()

    Loader {
        id: page
        width: parent.width
        focus: true

        Connections {
            target: root.shownPage
            function onClosed() { NetworkOverlayState.close(); }
        }
    }
}
