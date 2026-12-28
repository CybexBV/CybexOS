import QtQuick
import "../Common"
import "../Popovers"

// How fast the internet is here, down and then up, with the line of what is
// measured as it happens (Common/NetworkSpeed.qml). Leaving the page ends the
// test and its transfers.
DialogPage {
    id: root

    glyph: "speed"
    tint: "#16864b"
    title: I18n.tr("Internet speed")
    detail: root.device ? root.device.place : ""

    // As it was opened (WifiShare.qml).
    property var devices: []
    property string selectedInterface: ""
    readonly property bool offline: selectedInterface === ""
    readonly property var device: devices.find(entry => entry.interfaceName === selectedInterface) ?? null

    function choose(interfaceName) {
        selectedInterface = interfaceName;
        NetworkOverlayState.selectSpeedInterface(interfaceName);
        NetworkSpeed.start(interfaceName);
    }

    Component.onCompleted: {
        devices = NetworkOverlayState.speedDevices;
        selectedInterface = NetworkOverlayState.interfaceName;
        if (offline)
            NetworkSpeed.clear();
        else
            NetworkSpeed.start(selectedInterface);
    }
    Component.onDestruction: NetworkSpeed.stop()

    SpeedTile {
        objectName: "speedDownload"
        glyph: "download"
        label: I18n.tr("Download")
        value: NetworkSpeed.downloadMbps
        samples: NetworkSpeed.downloadSamples
        expected: NetworkSpeed.expected
    }

    SpeedTile {
        objectName: "speedUpload"
        glyph: "upload"
        label: I18n.tr("Upload")
        tint: "#30a46c"
        value: NetworkSpeed.uploadMbps
        samples: NetworkSpeed.uploadSamples
        expected: NetworkSpeed.expected
    }

    SegmentedChoice {
        visible: root.devices.length > 1
        color: Theme.controlWell
        segmentHeight: Theme.scaled(27)
        segmentName: "speed-"
        accessibleName: I18n.tr("What to test")
        model: root.devices.map(entry => ({ value: entry.interfaceName, label: entry.label }))
        current: root.selectedInterface
        onChosen: value => root.choose(value)
    }

    DialogText {
        objectName: "speedError"
        visible: root.offline || NetworkSpeed.phase === "error"
        text: root.offline ? I18n.tr("You are not online.") : I18n.tr("The speed couldn't be measured.")
        reason: root.offline ? "" : NetworkSpeed.error
    }

    DialogFoot {
        text: root.offline ? ""
            : NetworkSpeed.phase === "starting" ? I18n.tr("Looking for a server nearby…")
            : NetworkSpeed.phase === "switching" ? I18n.tr("Switching…")
            : NetworkSpeed.phase === "download" ? I18n.tr("First downwards…")
            : NetworkSpeed.phase === "upload" ? I18n.tr("Now upwards…")
            : NetworkSpeed.phase === "canceled" ? I18n.tr("Stopped")
            : NetworkSpeed.phase === "complete" && NetworkSpeed.answerMs >= 0
            ? I18n.format("Answers in %1 ms", [Math.max(1, Math.round(NetworkSpeed.answerMs))]) : ""

        DialogButton {
            objectName: "speedAgain"
            primary: !NetworkSpeed.testing
            enabled: !root.offline
            label: NetworkSpeed.testing ? I18n.tr("Stop") : I18n.tr("Test again")
            onTriggered: NetworkSpeed.testing ? NetworkSpeed.stop() : NetworkSpeed.start(root.selectedInterface)
        }
    }
}
