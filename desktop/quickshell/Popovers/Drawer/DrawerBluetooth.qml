pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Bluetooth
import "../../Common"
import "../../Common/BluetoothHelpers.js" as BluetoothHelpers
import ".."

// The drawer's Bluetooth tab: the adapter's switch, then connected, paired
// and nearby devices, discovered while the tab is open. Without a usable
// adapter it says why in the drawer's one empty-state pattern
// (DrawerEmptyState): no adapter, the Bluetooth service not running, a
// blocking switch, or Bluetooth turned off — the last with "Turn on".
Column {
    id: root

    width: parent ? parent.width : 0
    spacing: Theme.scaled(14)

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

    function reply(accept) {
        send({ action: "reply", accept: accept, value: pin.text });
    }

    function receive(data) {
        let event;
        try { event = JSON.parse(data); } catch (_) { return; }
        if (event.ready !== undefined) {
            ready = event.ready;
            // Each visible, powered session discovers immediately, including
            // returning to the tab or turning Bluetooth on while it is open.
            if (ready && visible && powered) {
                showNearby = true;
                scanBusy = true;
                send({ action: "scan", enabled: true });
            }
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

    Item {
        visible: root.emptyKind === ""
        width: parent.width
        height: 40
        Column {
            anchors.left: parent.left
            anchors.leftMargin: 4
            anchors.right: bluetoothToggle.left
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2
            Text {
                text: I18n.tr("Bluetooth")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.title
                font.weight: Theme.weightSemibold
                color: Theme.textHi
            }
            Text {
                width: parent.width
                // The states without controls are the empty state's to say.
                text: root.powerBusy ? I18n.tr("Changing power…")
                    : root.connectedDevices.length > 0
                    ? I18n.format("%1 connected", [root.connectedDevices.length])
                    : I18n.tr("Not connected")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textFaint
                elide: Text.ElideRight
            }
        }
        Toggle {
            id: bluetoothToggle
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            metrics: Theme.switchCompact
            checked: root.powered
            enabled: root.adapter !== null && !root.blocked && !root.powerBusy
            accessibleName: I18n.tr("Bluetooth")
            onToggled: value => BluetoothState.setEnabled(value)
        }
    }

    // Fixed sections, and rows diffed by device identity. An array literal of
    // the live lists was a new model on every BlueZ add, rename or expiry —
    // continuous during the automatic discovery — and rebuilt every row, which
    // dropped keyboard focus and any click that straddled the rebuild. Now a
    // section only gains or loses the rows that changed.
    Repeater {
        model: ["connected", "paired", "nearby"]
        delegate: Column {
            id: section
            required property string modelData
            readonly property var devices: modelData === "connected" ? root.connectedDevices
                : modelData === "paired" ? root.pairedDevices : root.nearbyDevices
            width: root.width
            spacing: 2
            visible: root.powered
                && (modelData === "nearby" ? root.showNearby : devices.length > 0)
            Text {
                x: 8
                text: section.modelData === "connected" ? "Connected devices"
                    : section.modelData === "paired" ? "Paired devices" : "Nearby devices"
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                color: Theme.textFaint
                bottomPadding: 4
            }
            Repeater {
                model: ScriptModel {
                    values: section.devices
                }
                delegate: Rectangle {
                    id: deviceRow
                    required property var modelData
                    readonly property bool busy: root.busyDevice === modelData.dbusPath
                        || modelData.pairing || modelData.state === BluetoothDeviceState.Connecting
                        || modelData.state === BluetoothDeviceState.Disconnecting
                    readonly property string actionLabel: busy ? I18n.tr("Working…")
                        : modelData.connected ? I18n.tr("Disconnect") : modelData.paired ? I18n.tr("Connect") : I18n.tr("Pair")
                    readonly property string deviceName: BluetoothHelpers.deviceLabel(modelData) || modelData.address
                    // The whole action as one sentence, so a translation can order it.
                    readonly property string actionName: busy ? I18n.format("Working on %1…", [deviceName])
                        : modelData.connected ? I18n.format("Disconnect %1", [deviceName])
                        : modelData.paired ? I18n.format("Connect %1", [deviceName])
                        : I18n.format("Pair %1", [deviceName])
                    width: section.width
                    height: Theme.scaled(44)
                    radius: Theme.rowRadius
                    // Connected: the selected list row; hover keeps the chip
                    // fill and focus is the ring alone.
                    color: modelData.connected ? Theme.selectedFill
                        : mouse.containsMouse ? Theme.chip : "transparent"
                    border.width: Theme.focusWidth(activeFocus)
                    border.color: Theme.focusRing
                    enabled: root.ready && root.busyDevice === "" && !busy
                    activeFocusOnTab: enabled
                    Accessible.role: Accessible.Button
                    Accessible.name: actionName
                    Accessible.description: modelData.connected ? I18n.tr("Connected")
                        : modelData.paired ? I18n.tr("Paired") : I18n.tr("Nearby device")
                    Accessible.onPressAction: root.activate(modelData)
                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                            root.activate(modelData);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
                            const next = nextItemInFocusChain(event.key === Qt.Key_Down);
                            if (next) next.forceActiveFocus();
                            event.accepted = true;
                        }
                    }
                    DrawerSelectedMark { shown: deviceRow.modelData.connected }
                    Sym {
                        id: deviceIcon
                        anchors.left: parent.left
                        anchors.leftMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        name: {
                            const icon = deviceRow.modelData.icon || "";
                            if (/headset|headphone|audio/.test(icon)) return "headphones";
                            if (icon.includes("gaming")) return "sports_esports";
                            if (icon.includes("mouse")) return "mouse";
                            if (icon.includes("keyboard")) return "keyboard";
                            if (icon.includes("phone")) return "devices";
                            return "bluetooth";
                        }
                        size: 16
                        color: deviceRow.modelData.connected ? Theme.accentText : Theme.textMid
                    }
                    Column {
                        anchors.left: deviceIcon.right
                        anchors.leftMargin: 12
                        anchors.right: deviceAction.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2
                        Text {
                            width: parent.width
                            text: BluetoothHelpers.deviceLabel(deviceRow.modelData) || I18n.tr("Unknown device")
                            elide: Text.ElideRight
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.primary
                            font.weight: deviceRow.modelData.connected ? Theme.weightSemibold : Theme.weightMedium
                            color: deviceRow.modelData.connected ? Theme.textHi : Theme.textMid
                        }
                        Text {
                            width: parent.width
                            // A named device says what it is ready for; the
                            // address is only for one that has no name.
                            text: (deviceRow.modelData.connected ? I18n.tr("Connected")
                                    : deviceRow.modelData.paired ? I18n.tr("Paired")
                                    : BluetoothHelpers.deviceLabel(deviceRow.modelData) ? I18n.tr("Ready to pair")
                                    : deviceRow.modelData.address)
                                + (deviceRow.modelData.batteryAvailable ? " · " + Math.round(deviceRow.modelData.battery * 100) + "%" : "")
                            elide: Text.ElideRight
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.metadata
                            color: Theme.textFaint
                        }
                    }
                    // What a press does, drawn as a secondary button (chip
                    // fill and hairline, docs/shell-states.md) so it reads as
                    // one; the whole row stays the target. While the action
                    // runs it says so in place.
                    Rectangle {
                        id: deviceAction
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.scaled(6)
                        anchors.verticalCenter: parent.verticalCenter
                        width: deviceActionLabel.implicitWidth + Theme.controlSpacing * 2
                        height: Theme.chipHeight
                        radius: Theme.chipRadius
                        color: deviceRow.busy ? "transparent"
                            : mouse.containsMouse ? Theme.chipHover : Theme.chip
                        border.width: deviceRow.busy ? 0 : 1
                        border.color: Theme.hairline
                        Text {
                            id: deviceActionLabel
                            anchors.centerIn: parent
                            text: deviceRow.actionLabel
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightMedium
                            color: deviceRow.busy ? Theme.textFaint : Theme.textHi
                        }
                    }
                    MouseArea {
                        id: mouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { deviceRow.forceActiveFocus(); root.activate(deviceRow.modelData); }
                    }
                }
            }
            Text {
                visible: section.devices.length === 0
                width: parent.width
                text: root.scanning ? I18n.tr("Searching… Put your device in pairing mode.")
                    : I18n.tr("No nearby devices found. Try scanning again.")
                wrapMode: Text.WordWrap
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textFaint
            }
        }
    }

    Text {
        visible: root.emptyKind === "" && root.powered && root.connectedDevices.length === 0
            && root.pairedDevices.length === 0 && !root.showNearby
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
        radius: Theme.rowRadius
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
                LinkText {
                    id: acceptLink
                    visible: root.prompt !== null && !root.displayPrompt
                    text: root.inputPrompt ? I18n.tr("Submit") : I18n.tr("Confirm")
                    onClicked: root.reply(true)
                }
                LinkText {
                    id: cancelLink
                    text: I18n.tr("Cancel")
                    onClicked: root.send({ action: "cancel" })
                }
            }
        }
    }

    Text {
        visible: root.error !== ""
        width: parent.width
        text: root.error
        wrapMode: Text.WordWrap
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        color: Theme.redText
        Accessible.role: Accessible.AlertMessage
        Accessible.name: text
    }

    DrawerFooter {
        visible: root.emptyKind === ""
        info: root.scanning ? I18n.tr("Searching for devices…") : ""
        actionText: !root.powered || !root.ready || root.scanBusy ? ""
            : root.scanning ? I18n.tr("Stop scan") : I18n.tr("Scan again")
        onActionClicked: {
            root.showNearby = true;
            root.send({ action: "scan", enabled: !root.scanning });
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
