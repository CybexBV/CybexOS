import QtQuick
import "Common"
import "Dialogs"

// The one dialog about a network that is open: a Wi-Fi or the hotspot to
// share, the speed test, or Tailscale (Dialogs/). Closing it destroys the
// page, and with it every object that held a password and every transfer.
DialogWindow {
    id: root

    readonly property var pages: ({ qr: "WifiShare.qml", speed: "SpeedTest.qml", tailscale: "TailscaleSetup.qml" })

    layerName: "qs-network-overlay"
    screen: NetworkOverlayState.screen ?? Screens.focused
    open: NetworkOverlayState.open
    readonly property DialogPage shownPage: page.item as DialogPage
    contentHeight: shownPage ? shownPage.implicitHeight : Theme.scaled(180)
    takeBack: () => shownPage !== null && shownPage.takeBack()
    onDismissed: NetworkOverlayState.close()

    function load() {
        if (NetworkOverlayState.open)
            page.source = Qt.resolvedUrl("Dialogs/" + pages[NetworkOverlayState.page]);
        else if (!present)
            page.source = "";
    }

    onOpenChanged: load()
    // Kept while it fades away.
    onPresentChanged: load()
    Component.onCompleted: load()

    Connections {
        target: NetworkOverlayState
        function onPageChanged() { root.load(); }
    }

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
