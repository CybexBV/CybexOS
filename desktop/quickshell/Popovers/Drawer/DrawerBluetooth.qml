pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Bluetooth
import ".."
import "../../Common"
import "../../Common/BluetoothHelpers.js" as BluetoothHelpers

// The Bluetooth page, on the Control Center and in the menubar icon's own
// panel: the devices this computer knows, connected ones first, each with its
// battery. A press on one connects or disconnects it. "Pair something new"
// looks for new ones and lists them here while it looks. Without a usable adapter it says
// why in the shared empty-state pattern (DrawerEmptyState): no
// adapter, the Bluetooth service not running, a blocking switch, or Bluetooth
// turned off — the last with "Turn on".
Column {
    id: root

    width: parent ? parent.width : 0

    readonly property var adapter: BluetoothState.adapter
    readonly property bool powered: BluetoothState.enabled
    readonly property bool blocked: adapter !== null && adapter.state === BluetoothAdapterState.Blocked
    readonly property bool powerBusy: adapter !== null && (adapter.state === BluetoothAdapterState.Enabling
        || adapter.state === BluetoothAdapterState.Disabling)
    readonly property var devices: powered && adapter ? adapter.devices.values : []
    readonly property var deviceGroups: BluetoothHelpers.groupDevices(devices)
    readonly property var connectedDevices: deviceGroups.connected
    readonly property var pairedDevices: deviceGroups.paired
    readonly property var nearbyDevices: deviceGroups.nearby
    property bool ready: false
    property bool scanning: false
    property bool scanBusy: false
    property bool showNearby: false
    property string busyDevice: ""
    property string busyName: ""
    property string action: ""
    property string error: ""
    property string announcement: ""
    property var prompt: null
    readonly property bool inputPrompt: prompt !== null
        && (prompt.kind === "RequestPinCode" || prompt.kind === "RequestPasskey")
    readonly property bool displayPrompt: prompt !== null
        && (prompt.kind === "DisplayPinCode" || prompt.kind === "DisplayPasskey")

    // Whether the kernel sees a Bluetooth controller, asked only while the
    // tab is open without an adapter: with one, BlueZ is what is missing.
    // -1 until known.
    property int controllerPresent: -1
    // "" while there are controls to show; otherwise why there are not.
    readonly property string emptyKind: adapter === null
        ? (controllerPresent === 1 ? "service" : "hardware")
        : blocked ? "blocked"
        : !powered && !powerBusy ? "off" : ""

    function probeController() {
        if (visible && adapter === null) {
            BluetoothState.ensure();
            if (!controllerProbe.running)
                controllerProbe.running = true;
        }
    }

    onVisibleChanged: probeController()
    Component.onCompleted: probeController()

    Process {
        id: controllerProbe
        command: ["sh", "-c", "for f in /sys/class/bluetooth/hci*; do [ -e \"$f\" ] && exit 0; done; exit 1"]
        onExited: code => root.controllerPresent = code === 0 ? 1 : 0
    }

    function startBackend() {
        ready = false;
        error = "";
        backend.command = ["python3", Quickshell.shellDir + "/scripts/bluetooth-tool.py", adapter.dbusPath];
        backend.running = true;
    }

    // A replacement default adapter needs a new application-scoped session.
    onAdapterChanged: {
        if (backend.running && adapter && backend.command[2] !== adapter.dbusPath)
            backend.running = false;
        probeController();
    }

    function send(message) {
        if (!ready)
            return;
        error = "";
        backend.write(JSON.stringify(message) + "\n");
    }

    function activate(device) {
        if (!ready || busyDevice !== "")
            return;
        busyDevice = device.dbusPath;
        busyName = BluetoothHelpers.deviceLabel(device) || device.address;
        action = device.connected ? "disconnect" : device.paired ? "connect" : "pair";
        announcement = action === "pair" ? I18n.format("Pairing with %1…", [busyName])
            : action === "connect" ? I18n.format("Connecting to %1…", [busyName])
            : I18n.format("Disconnecting %1…", [busyName]);
        send({ action: action, device: busyDevice });
    }

    function look(on) {
        showNearby = true;
        scanBusy = true;
        send({ action: "scan", enabled: on });
    }

    function reply(accept) {
        send({ action: "reply", accept: accept, value: pin.text });
    }

    function receive(data) {
        let event;
        try { event = JSON.parse(data); } catch (_) { return; }
        if (event.ready !== undefined) {
            ready = event.ready;
            // With nothing paired there is nothing else to come here for.
            if (ready && visible && powered && connectedDevices.length === 0 && pairedDevices.length === 0)
                look(true);
        }
        if (event.scanning !== undefined) scanning = event.scanning;
        if (event.scanBusy !== undefined) scanBusy = event.scanBusy;
        if (event.busy !== undefined) {
            busyDevice = event.busy;
            if (busyDevice === "") announcement = event.error || I18n.tr("Bluetooth action completed");
        }
        if (event.error !== undefined) error = event.error;
        if (event.prompt !== undefined) {
            prompt = event.prompt;
            pin.text = "";
            if (prompt !== null) {
                announcement = promptText.text;
                Qt.callLater(() => {
                    if (root.inputPrompt) pin.forceActiveFocus();
                    else if (!root.displayPrompt) acceptLink.forceActiveFocus();
                    else cancelLink.forceActiveFocus();
                });
            }
        }
    }

    Claim {
        active: root.visible && root.powered && root.adapter !== null
        onClaimed: root.startBackend()
        onReleased: {
            backend.running = false;
            root.ready = false;
            root.scanning = false;
            root.scanBusy = false;
            root.showNearby = false;
            root.busyDevice = "";
            root.prompt = null;
        }
    }

    Process {
        id: backend
        stdinEnabled: true
        stdout: SplitParser { onRead: data => root.receive(data) }
        stderr: StdioCollector {}
        onExited: (code, status) => {
            root.ready = false;
            root.scanning = false;
            root.scanBusy = false;
            root.busyDevice = "";
            root.prompt = null;
            if (root.visible && root.powered && root.adapter && backend.command[2] !== root.adapter.dbusPath) {
                Qt.callLater(() => {
                    if (root.visible && root.powered && root.adapter && !backend.running)
                        root.startBackend();
                });
                return;
            }
            if (root.visible && root.powered && root.error === "")
                root.error = I18n.tr("Bluetooth controls stopped. Reopen this tab to retry.");
        }
    }

    DrawerEmptyState {
        visible: root.emptyKind !== ""
        glyph: "bluetooth_disabled"
        title: root.emptyKind === "service" ? I18n.tr("Bluetooth service isn't running")
            : root.emptyKind === "hardware" ? I18n.tr("No Bluetooth adapter found")
            : root.emptyKind === "blocked" ? I18n.tr("Bluetooth is blocked")
            : I18n.tr("Bluetooth is off")
        detail: root.emptyKind === "service"
            ? I18n.tr("Bluetooth devices can't connect until it starts.")
            : root.emptyKind === "hardware"
            ? I18n.tr("This computer has no Bluetooth, or it is turned off in the firmware settings.")
            : root.emptyKind === "blocked"
            ? I18n.tr("Turn off airplane mode or the wireless switch on this computer.")
            : I18n.tr("Turn it on to use wireless headphones, mice and keyboards.")
        actionText: root.emptyKind === "off" ? I18n.tr("Turn on") : ""
        onAction: BluetoothState.setEnabled(true)
    }

    IslandPanes {
        id: panes
        split: Island.active && root.width >= Theme.px(620) && root.emptyKind === "" && root.powered
        fraction: 0.47
        spacing: 0
        leading: DeviceHeading {
            visible: panes.split
            glyph: "bluetooth"
            title: I18n.format("%1 connected", [root.connectedDevices.length])
            detail: root.connectedDevices.map(device => device.deviceName).join(" · ")
        }
        trailing: PanelCaption {
            visible: panes.split && root.connectedDevices.length + root.pairedDevices.length > 0
            text: I18n.tr("Paired devices")
        }
    }

    Column {
        parent: panes.secondColumn
        width: parent.width
        spacing: 0
        // Fixed sections, and rows diffed by device identity. An array literal of
        // the live lists was a new model on every BlueZ add, rename or expiry —
        // continuous while it looks for new ones — and rebuilt every row, which
        // dropped keyboard focus and any click that straddled the rebuild. Now a
        // section only gains or loses the rows that changed.
        Repeater {
            model: ["connected", "paired", "nearby"]
            delegate: Column {
                id: section
                required property string modelData
                readonly property var devices: modelData === "connected" ? root.connectedDevices
                    : modelData === "paired" ? root.pairedDevices : root.nearbyDevices
                width: parent ? parent.width : 0
                visible: root.powered
                    && (modelData === "nearby" ? root.showNearby : devices.length > 0)
                PanelCaption {
                    visible: section.modelData === "nearby"
                    text: I18n.tr("Nearby")
                }
                Repeater {
                    model: ScriptModel {
                        values: section.devices
                    }
                    delegate: PanelRow {
                        id: deviceRow
                        required property var modelData
                        readonly property bool busy: root.busyDevice === modelData.dbusPath
                            || modelData.pairing || modelData.state === BluetoothDeviceState.Connecting
                            || modelData.state === BluetoothDeviceState.Disconnecting
                        readonly property string actionLabel: busy ? I18n.tr("Working…")
                            : modelData.connected ? I18n.tr("Disconnect") : modelData.paired ? I18n.tr("Connect") : I18n.tr("Pair")
                        readonly property bool lit: deviceHover.hovered || (activeFocus && Theme.focusVisible)
                        readonly property string deviceName: BluetoothHelpers.deviceLabel(modelData) || modelData.address
                        glyph: {
                            const icon = modelData.icon || "";
                            if (/headset|headphone|audio/.test(icon)) return "headphones";
                            if (icon.includes("gaming")) return "sports_esports";
                            if (icon.includes("mouse")) return "mouse";
                            if (icon.includes("keyboard")) return "keyboard";
                            if (icon.includes("phone")) return "devices";
                            return "bluetooth";
                        }
                        label: deviceName
                        note: modelData.connected && modelData.batteryAvailable
                            ? I18n.format("%1% battery", [Math.round(modelData.battery * 100)]) : ""
                        // What a press does, said while it is pointed at; the whole row is
                        // its target.
                        detail: busy ? I18n.tr("Working…")
                            : lit || !modelData.paired ? actionLabel : ""
                        selected: modelData.connected
                        ticked: modelData.connected && !lit && !busy
                        spinning: busy
                        // The whole action as one sentence, so a translation can order it.
                        accessibleName: busy ? I18n.format("Working on %1…", [deviceName])
                            : modelData.connected ? I18n.format("Disconnect %1", [deviceName])
                            : modelData.paired ? I18n.format("Connect %1", [deviceName])
                            : I18n.format("Pair %1", [deviceName])
                        enabled: root.ready && root.busyDevice === "" && !busy
                        onPressed: root.activate(modelData)

                        HoverHandler { id: deviceHover }
                    }
                }
                Text {
                    visible: section.devices.length === 0
                    topPadding: Theme.px(4)
                    bottomPadding: Theme.px(4)
                    width: parent.width
                    text: root.scanning ? I18n.tr("Searching… Put your device in pairing mode.")
                        : I18n.tr("No nearby devices found. Try scanning again.")
                    wrapMode: Text.WordWrap
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    color: Theme.textMid
                }
            }
        }

        Text {
            visible: root.emptyKind === "" && root.powered && root.connectedDevices.length === 0
                && root.pairedDevices.length === 0 && !root.showNearby
            topPadding: Theme.px(4)
            width: parent.width
            text: I18n.tr("Preparing Bluetooth controls…")
            wrapMode: Text.WordWrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textFaint
        }

        Rectangle {
            visible: root.prompt !== null || (root.busyDevice !== "" && root.action === "pair")
            width: parent.width
            height: pairingContent.implicitHeight + 24
            radius: Theme.px(12)
            color: Theme.chip
            Column {
                id: pairingContent
                x: 12
                y: 12
                width: parent.width - 24
                spacing: 10
                Text {
                    id: promptText
                    width: parent.width
                    text: {
                        const p = root.prompt;
                        const name = root.busyName;
                        if (!p) return I18n.format("Pairing with %1…", [name]);
                        if (p.kind === "RequestConfirmation")
                            return I18n.format("Confirm that %1 shows this code: %2", [name, p.code]);
                        if (p.kind === "DisplayPasskey")
                            return I18n.format("Enter %1 on %2, then press Enter. (%3 digits entered)", [p.code, name, p.entered]);
                        if (p.kind === "DisplayPinCode")
                            return I18n.format("Enter %1 on %2, then press Enter.", [p.code, name]);
                        if (root.inputPrompt)
                            return p.kind === "RequestPinCode" ? I18n.format("Enter the PIN for %1.", [name])
                                : I18n.format("Enter the passkey for %1.", [name]);
                        if (p.kind === "AuthorizeService")
                            return I18n.format("Allow %1 to use service %2?", [name, p.service]);
                        return I18n.format("Allow pairing with %1?", [name]);
                    }
                    wrapMode: Text.WordWrap
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textHi
                }
                Rectangle {
                    visible: root.inputPrompt
                    width: parent.width
                    height: 36
                    radius: Theme.rowRadius
                    color: Theme.chipHover
                    border.width: Theme.focusWidth(pin.activeFocus)
                    border.color: Theme.focusRing
                    TextInput {
                        id: pin
                        anchors.fill: parent
                        anchors.margins: 8
                        clip: true
                        maximumLength: root.prompt && root.prompt.kind === "RequestPasskey" ? 6 : 16
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.control
                        color: Theme.textHi
                        selectByMouse: true
                        activeFocusOnTab: true
                        Accessible.role: Accessible.EditableText
                        Accessible.name: I18n.tr("Bluetooth PIN or passkey")
                        onAccepted: root.reply(true)
                    }
                }
                Row {
                    spacing: 16
                    PanelLink {
                        id: acceptLink
                        visible: root.prompt !== null && !root.displayPrompt
                        text: root.inputPrompt ? I18n.tr("Submit") : I18n.tr("Confirm")
                        onClicked: root.reply(true)
                    }
                    PanelLink {
                        id: cancelLink
                        text: I18n.tr("Cancel")
                        onClicked: root.send({ action: "cancel" })
                    }
                }
            }
        }
    }

    Column {
        parent: panes.split ? panes.firstColumn : root
        width: parent.width
        spacing: 0
        Text {
            visible: root.error !== ""
            topPadding: Theme.px(8)
            width: parent.width
            text: root.error
            wrapMode: Text.WordWrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.redText
            Accessible.role: Accessible.AlertMessage
            Accessible.name: text
        }

        PanelRule { visible: root.emptyKind === "" && root.powered }

        PanelLink {
            objectName: "bluetoothPair"
            visible: root.emptyKind === "" && root.powered && root.ready && !root.scanBusy
            text: root.scanning ? I18n.tr("Stop looking") : I18n.tr("Pair something new")
            onClicked: root.look(!root.scanning)
        }
    }

    Item {
        width: 1
        height: 1
        opacity: 0
        Accessible.role: Accessible.AlertMessage
        Accessible.name: root.announcement
    }
}
