import QtQuick
import Quickshell
import Quickshell.Io
import "../Common"
import "../Common/NetworkHelpers.js" as NetworkHelpers

// The network you are on, or this computer's hotspot, as a code to scan, with
// its password for a device that can't. Both live only as long as this page.
DialogPage {
    id: root

    glyph: "wifi"
    tint: "#1178ce"
    title: root.info.ssid || I18n.tr("Wi-Fi")
    detail: !root.shareable ? I18n.tr("Can't be shared with a code")
        : root.hotspot ? I18n.tr("Your hotspot. Scan it to join")
        : root.info.hidden ? I18n.tr("A hidden network. Scan it to join") : I18n.tr("Scan it to join")

    readonly property string helper: Quickshell.shellDir + "/scripts/network-tool.py"
    // As it was opened: closing the dialog empties the state while this is
    // still fading away.
    property var info: ({})
    readonly property bool hotspot: info.hotspot === true
    readonly property var security: NetworkHelpers.classifySecurity(info.security)
    readonly property bool shareable: Boolean(info.ssid) && security.supported && security.shareable
    property var matrix: []
    property string password: ""
    // What went wrong, in plain words, and the technical reason after it.
    property string error: ""
    property string reason: ""
    property var pendingRequest: ({})

    function start() {
        if (qrProc.running)
            return;
        error = "";
        reason = "";
        pendingRequest = {
            uuid: info.uuid,
            ssid: info.ssid,
            security: info.security,
            hidden: Boolean(info.hidden),
            reveal: security.password
        };
        qrProc.running = true;
    }

    function fail(why) {
        error = I18n.tr("The code couldn't be made.");
        reason = why || "";
    }

    Component.onCompleted: {
        info = NetworkOverlayState.qrInfo;
        if (!info.ssid)
            error = I18n.tr("You are not on Wi-Fi any more.");
        else if (!shareable)
            error = I18n.tr("Everyone signs in to this network with their own account, so a code can't let someone else in.");
        else
            start();
    }

    Component.onDestruction: {
        if (qrProc.running)
            qrProc.signal(15);
        matrix = [];
        password = "";
        pendingRequest = {};
    }

    QrCode {
        objectName: "qrCode"
        visible: root.shareable && root.error === ""
        matrix: root.matrix
        Accessible.role: Accessible.Graphic
        Accessible.name: I18n.format("A code to join %1", [root.info.ssid || ""])

        Sym {
            anchors.centerIn: parent
            visible: qrProc.running && !parent.ready
            name: "progress_activity"
            size: Theme.iconHero
            color: "#627389"

            RotationAnimator on rotation {
                running: qrProc.running && !Theme.reducedMotion
                from: 0
                to: 360
                duration: Theme.turn
                loops: Animation.Infinite
            }
        }
    }

    SecretTile {
        visible: root.password !== ""
        label: I18n.tr("Password")
        secret: root.password
    }

    DialogText {
        visible: root.shareable && !root.security.password && root.matrix.length > 0
        text: I18n.tr("This network has no password: anyone nearby can join.")
    }

    DialogText {
        objectName: "qrError"
        visible: root.error !== ""
        text: root.error
        reason: root.reason
    }

    DialogFoot {
        visible: root.error !== ""

        DialogButton {
            visible: root.shareable
            label: I18n.tr("Try again")
            onTriggered: root.start()
        }
        DialogButton {
            objectName: "networkSettings"
            visible: !root.shareable
            label: I18n.tr("Network settings")
            onTriggered: {
                Settings.showPanel("network");
                root.closed();
            }
        }
    }

    Process {
        id: qrProc
        property string body: ""
        property bool exitSeen: false
        property int lastExit: -1

        command: ["python3", root.helper, "qr"]
        stdinEnabled: true
        stdout: StdioCollector { onStreamFinished: qrProc.body = text }
        stderr: StdioCollector {}
        onStarted: {
            write(JSON.stringify(root.pendingRequest) + "\n");
            root.pendingRequest = {};
        }
        onExited: exitCode => {
            exitSeen = true;
            lastExit = exitCode;
        }
        onRunningChanged: {
            if (running) {
                body = "";
                exitSeen = false;
                lastExit = -1;
                return;
            }
            const result = NetworkHelpers.helperResult(body);
            body = "";
            if (!exitSeen || lastExit !== 0 || !result.success) {
                root.fail(result.error);
                return;
            }
            root.matrix = Array.from(result.matrix || []);
            root.password = root.security.password && typeof result.password === "string" ? result.password : "";
            if (root.matrix.length === 0)
                root.fail("");
        }
    }
}
