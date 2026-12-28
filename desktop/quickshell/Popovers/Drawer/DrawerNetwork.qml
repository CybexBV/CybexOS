pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/NetworkHelpers.js" as NetworkHelpers
import ".."

// The tray under Wi-Fi: the networks in range, the one in use first, and
// Tailscale or a VPN where there is one. The connection's readings, its DNS,
// Share and the speed test wait behind "Details"; the last two hand off to
// the network overlay, which owns those flows.
//
// With nothing to connect through it says why in the Control Center's one
// empty-state pattern (DrawerEmptyState): the network service is not
// running, there is no adapter or no cable, or Wi-Fi is blocked or off —
// with at most one way out. Rows for things that are not there (Tailscale
// when it is not installed, DNS without the network service, readings
// without a connection) stay out of sight.
Column {
    id: root

    // NetworkManager answered once WifiState probed the system bus.
    readonly property bool serviceDown: WifiState.serviceDown
    readonly property bool wifiPresent: WifiState.device !== null
    readonly property bool wifiBlocked: wifiPresent && !WifiState.hardwareEnabled
    readonly property bool wired: EthernetState.connected
    readonly property bool online: wired || WifiState.connected
    // "" while there is something to show; otherwise why there is not.
    readonly property string emptyKind: wired ? ""
        : serviceDown ? "service"
        : !wifiPresent ? (!EthernetState.known || EthernetState.devices.length > 0
            ? "cable" : "hardware")
        : wifiBlocked ? "blocked"
        : !WifiState.enabled ? "off" : ""
    readonly property bool cableMissing: emptyKind === "cable"

    readonly property var networks: NetworkDetails.groupedNetworks.all
    // Every network snapshot (on NetworkManager events, scan changes and a
    // 10 s safety poll) regroups the list into a fresh array. Handing that to
    // the Repeater rebuilt every row each time — wiping a half-typed password
    // and its focus — so the rows are keyed by SSID instead: a string property
    // only notifies when the five visible networks or their order really
    // change, and each row reads its live entry from `networks`.
    readonly property string networkKey: NetworkHelpers.networkListKey(networks, 5)
    readonly property var networkSsids: NetworkHelpers.networkListIds(networkKey)
    readonly property var activeNetwork: NetworkDetails.activeWifiNetwork
    readonly property var internetPing: NetworkDetails.internetPing
    // The SSID whose credential entry is unfolded, "" while none is.
    property string credentialSsid: ""
    property string credentialSecurity: ""
    property string credentialError: ""
    // What has been typed for credentialSsid. Held here rather than only in
    // the row's field, because a reorder still rebuilds rows.
    property string credentialPassword: ""
    property bool detailsOpen: false

    width: parent ? parent.width : 0
    spacing: Theme.scaled(2)

    Claim {
        active: root.visible
        onClaimed: {
            WifiState.ensure();
            NetworkDetails.acquire();
            EthernetState.acquire();
            Tailscale.acquireLive();
        }
        onReleased: {
            root.foldCredentials();
            NetworkDetails.release();
            EthernetState.release();
            Tailscale.releaseLive();
        }
    }

    function beginConnect(network) {
        credentialError = "";
        // A row outliving its scan entry has no security to act on.
        if (network.missing)
            return;
        const security = NetworkHelpers.classifySecurity(
            network.profileSecurity || network.security);
        if (!security.supported)
            return;
        const iface = NetworkDetails.snapshot && NetworkDetails.snapshot.wifi
            ? NetworkDetails.snapshot.wifi.interface : "";
        if (network.profileUuid) {
            NetworkDetails.runWifiAction({
                action: "connect", ssid: network.ssid, uuid: network.profileUuid,
                interface: iface,
                security: network.profileSecurity || network.security, saved: true
            });
            foldCredentials();
            return;
        }
        if (!security.password && !security.identity) {
            NetworkDetails.runWifiAction({
                action: "connect", ssid: network.ssid, interface: iface,
                security: network.security
            });
            foldCredentials();
            return;
        }
        credentialPassword = "";
        credentialSsid = network.ssid;
        credentialSecurity = network.security;
    }

    function foldCredentials() {
        credentialSsid = "";
        credentialPassword = "";
    }

    function submitPassword(password) {
        if (password === "") {
            credentialError = I18n.tr("Enter the network password.");
            return;
        }
        const iface = NetworkDetails.snapshot && NetworkDetails.snapshot.wifi
            ? NetworkDetails.snapshot.wifi.interface : "";
        const accepted = NetworkDetails.runWifiAction({
            action: "connect", ssid: credentialSsid, interface: iface,
            security: credentialSecurity, password: password
        });
        if (accepted) {
            foldCredentials();
            credentialError = "";
        }
    }

    readonly property string address: {
        const primary = NetworkDetails.primary;
        return primary && primary.ipv4 ? String(primary.ipv4).split("/")[0] : "";
    }
    // "5 GHz · very good": how well the network in use comes in.
    readonly property string quality: {
        const band = activeNetwork ? NetworkHelpers.bandForFrequency(activeNetwork.frequency) : "";
        const signal = WifiState.signal;
        return [band !== "" ? band + " GHz" : "",
            signal < 0 ? "" : signal >= 75 ? I18n.tr("very good") : signal >= 55 ? I18n.tr("good")
                : signal >= 35 ? I18n.tr("fair") : I18n.tr("weak")].filter(Boolean).join(" · ");
    }

    function metricValue(label) {
        const ping = internetPing;
        switch (label) {
        case "Ping":
            return ping && ping.latency >= 0 ? Math.round(ping.latency) + " ms" : "--";
        case "Loss":
            return ping ? ping.loss + "%" : "--";
        case "Down":
            return NetworkHelpers.formatRate(NetworkDetails.downloadRate);
        case "Up":
            return NetworkHelpers.formatRate(NetworkDetails.uploadRate);
        }
        return "--";
    }

    DrawerEmptyState {
        visible: root.emptyKind !== ""
        glyph: root.cableMissing ? "lan" : "wifi_off"
        title: root.emptyKind === "service" ? I18n.tr("Network service isn't running")
            : root.emptyKind === "hardware" ? I18n.tr("No network adapter found")
            : root.emptyKind === "cable" ? I18n.tr("No cable connected")
            : root.emptyKind === "blocked" ? I18n.tr("Wi-Fi is blocked")
            : I18n.tr("Wi-Fi is off")
        detail: root.emptyKind === "service"
            ? I18n.tr("Wi-Fi and wired connections can't be managed until it starts.")
            : root.emptyKind === "hardware"
            ? I18n.tr("This computer has no Wi-Fi or network port the system can use.")
            : root.emptyKind === "cable" ? I18n.tr("Plug in a network cable to go online.")
            : root.emptyKind === "blocked"
            ? I18n.tr("Turn off airplane mode or the wireless switch on this computer.")
            : I18n.tr("Turn it on to see networks nearby.")
        actionText: root.emptyKind === "off" ? I18n.tr("Turn on")
            : root.emptyKind === "service" || root.emptyKind === "cable"
            ? I18n.tr("Network settings") : ""
        onAction: {
            if (root.emptyKind === "off")
                WifiState.setEnabled(true);
            else
                Settings.showPanel("network", Popouts.hostScreenName);
        }
    }

    // ---- networks --------------------------------------------------------
    TrayRow {
        visible: root.wired && root.emptyKind === ""
        glyph: "lan"
        label: I18n.tr("Wired connection")
        detail: root.address
        selected: true
        pressable: false
    }

    Column {
        visible: WifiState.enabled && root.emptyKind === ""
        width: parent.width
        spacing: Theme.scaled(2)

        Repeater {
            model: root.networkSsids

            delegate: Column {
                id: netEntry

                // The SSID; everything else is read live from root.networks.
                required property string modelData
                readonly property var network:
                    NetworkHelpers.networkBySsid(root.networks, modelData)
                readonly property bool current: network.connected === true
                // This row's join is running (NetworkDetails runs one at a time).
                readonly property bool connecting: !current
                    && NetworkDetails.actionKind === "connect"
                    && NetworkDetails.actionKey === modelData

                function activate() {
                    if (current)
                        return;
                    if (unfolded)
                        root.foldCredentials();
                    else
                        root.beginConnect(network);
                }
                readonly property bool unfolded:
                    root.credentialSsid === modelData
                readonly property string failure:
                    NetworkDetails.wifiError(modelData)

                // A fresh field starts from what was already typed.
                onUnfoldedChanged: {
                    if (unfolded)
                        passwordInput.text = root.credentialPassword;
                }

                width: parent ? parent.width : 0
                spacing: 2

                TrayRow {
                    glyph: netEntry.network.signal >= 66 ? "wifi"
                        : netEntry.network.signal >= 33
                        ? "network_wifi_2_bar" : "network_wifi_1_bar"
                    spinning: netEntry.connecting
                    label: netEntry.network.ssid
                    // The lock says a password is needed; the security type
                    // ("WPA2") is not something to choose by.
                    detail: netEntry.current ? root.quality
                        : netEntry.connecting ? I18n.tr("Connecting…")
                        : netEntry.network.known ? I18n.tr("Saved") : ""
                    selected: netEntry.current
                    endGlyph: !netEntry.current && !netEntry.connecting && !netEntry.network.known
                        && (netEntry.network.security || "") !== ""
                        && (netEntry.network.security || "") !== "--" ? "lock" : ""
                    accessibleName: netEntry.current
                        ? I18n.format("Connected to %1", [netEntry.network.ssid])
                        : netEntry.connecting
                        ? I18n.format("Connecting to %1…", [netEntry.network.ssid])
                        : I18n.format("Connect to %1", [netEntry.network.ssid])
                    onPressed: netEntry.activate()
                }

                // Inline credential entry for a secured network the shell has
                // no profile for.
                Rectangle {
                    visible: netEntry.unfolded
                    width: parent.width
                    height: Theme.scaled(36)
                    radius: Theme.controlRowRadius
                    color: Theme.chip

                    TextInput {
                        id: passwordInput
                        anchors.left: parent.left
                        anchors.leftMargin: 12
                        anchors.right: connectLink.left
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.control
                        color: Theme.textHi
                        echoMode: TextInput.Password
                        clip: true
                        focus: netEntry.unfolded
                        onAccepted: root.submitPassword(text)
                        onTextChanged: {
                            if (netEntry.unfolded)
                                root.credentialPassword = text;
                        }
                        // A reorder while the entry is open recreates this
                        // row: carry the typed text and the keyboard across.
                        Component.onCompleted: {
                            if (!netEntry.unfolded)
                                return;
                            text = root.credentialPassword;
                            cursorPosition = text.length;
                            forceActiveFocus();
                        }

                        Text {
                            visible: passwordInput.text === ""
                            anchors.verticalCenter: parent.verticalCenter
                            text: I18n.tr("Password")
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.control
                            color: Theme.textFaint
                        }
                    }

                    LinkText {
                        id: connectLink
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: I18n.tr("Connect")
                        onClicked: root.submitPassword(passwordInput.text)
                    }
                }

                Text {
                    visible: (netEntry.failure !== "" && !netEntry.current)
                        || (netEntry.unfolded && root.credentialError !== "")
                    width: parent.width - 16
                    x: 8
                    text: netEntry.unfolded && root.credentialError !== ""
                        ? root.credentialError : netEntry.failure
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    color: Theme.redText
                    wrapMode: Text.WordWrap
                }
            }
        }
    }

    // ---- vpn and details ----------------------------------------------------
    Column {
        visible: root.emptyKind === ""
        width: parent.width
        spacing: Theme.scaled(2)

        // A VPN switch only for people who have a VPN profile: the one in
        // use, else the one used last. Every profile, and import, is in
        // Settings -> Network.
        Item {
            id: vpnRow

            readonly property var vpn: NetworkHelpers.preferredVpn(NetworkDetails.vpnProfiles)
            readonly property string uuid: vpn ? vpn.uuid : ""
            readonly property string pending: uuid !== "" && NetworkDetails.vpnBusyUuid === uuid
                ? NetworkDetails.vpnBusyAction : ""
            readonly property string failure: uuid !== "" ? NetworkDetails.vpnError(uuid) : ""

            visible: vpn !== null
            width: parent.width
            height: Theme.scaled(36)

            Sym {
                id: vpnMark
                anchors.left: parent.left
                anchors.leftMargin: Theme.scaled(9)
                anchors.verticalCenter: parent.verticalCenter
                name: "security"
                size: Theme.iconMedium
                color: NetworkHelpers.isVpnActive(vpnRow.vpn) ? Theme.accentText : Theme.textMid
            }

            Text {
                id: vpnName
                anchors.left: vpnMark.right
                anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, parent.width * 0.5)
                text: vpnRow.vpn ? vpnRow.vpn.name : ""
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.control
                font.weight: Theme.weightMedium
                color: Theme.textHi
                elide: Text.ElideRight
            }

            Text {
                anchors.left: vpnName.right
                anchors.leftMargin: 10
                anchors.right: vpnToggle.left
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                horizontalAlignment: Text.AlignRight
                text: NetworkHelpers.vpnStateText(vpnRow.vpn, vpnRow.pending)
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textFaint
                elide: Text.ElideRight
            }

            Toggle {
                id: vpnToggle
                anchors.right: parent.right
                anchors.rightMargin: Theme.scaled(6)
                anchors.verticalCenter: parent.verticalCenter
                metrics: Theme.switchCompact
                checked: vpnRow.pending !== "" ? vpnRow.pending === "connect"
                    : NetworkHelpers.isVpnActive(vpnRow.vpn)
                enabled: NetworkDetails.vpnBusyUuid === ""
                accessibleName: I18n.format("VPN %1", [vpnName.text])
                onToggled: value => NetworkDetails.runVpnAction({
                    action: value ? "connect" : "disconnect", uuid: vpnRow.uuid
                })
            }
        }

        Text {
            visible: vpnRow.visible && vpnRow.failure !== ""
            width: parent.width - 16
            x: 8
            text: vpnRow.failure
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            color: Theme.redText
            wrapMode: Text.WordWrap
        }
    }

    Column {
        visible: root.detailsOpen && root.emptyKind === "" && !root.serviceDown
        x: Theme.scaled(4)
        width: parent.width - 2 * x
        spacing: Theme.scaled(5)
        bottomPadding: Theme.scaled(3)

        // Readings of a connection, so only while there is one.
        Grid {
            id: metricsGrid
            visible: root.online
            width: parent.width
            columns: 2
            columnSpacing: Theme.scaled(5)
            rowSpacing: Theme.scaled(5)

            readonly property real cellWidth: (width - columnSpacing) / 2

            // A fixed model: an array literal of live values was a new model on
            // every sample, and rebuilt all four cells each time.
            Repeater {
                model: ["Ping", "Loss", "Down", "Up"]

                delegate: Rectangle {
                    id: metricCell

                    required property string modelData

                    width: metricsGrid.cellWidth
                    height: Theme.scaled(30)
                    radius: Theme.controlRowRadius
                    color: Theme.chip

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: I18n.tr(metricCell.modelData)
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                        color: Theme.textFaint
                    }

                    Text {
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.metricValue(metricCell.modelData)
                        font.family: Theme.fontNumeric
                        font.pixelSize: Theme.typography.secondary
                        font.weight: Theme.weightSemibold
                        font.features: Theme.tabularNumberFeatures
                        color: Theme.textHi
                    }
                }
            }
        }

        // DNS is NetworkManager's to change.
        Item {
            width: parent.width
            height: dnsChoice.height

            Text {
                anchors.left: parent.left
                anchors.leftMargin: Theme.scaled(6)
                anchors.verticalCenter: parent.verticalCenter
                text: I18n.tr("DNS")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightMedium
                color: Theme.textHi
            }

            SegmentedChoice {
                id: dnsChoice
                anchors.right: parent.right
                natural: true
                accessibleName: I18n.tr("DNS")
                opacity: NetworkDetails.dnsBusy ? 0.5 : 1
                current: NetworkDetails.dnsProvider
                model: [
                    { value: "Automatic", label: I18n.tr("Automatic") },
                    { value: "Cloudflare", label: "Cloudflare" },
                    { value: "Google", label: "Google" }
                ]
                onChosen: provider => NetworkDetails.setDns(provider, [])
            }
        }

        // Share hands out the Wi-Fi network in use; a speed test needs a
        // connection.
        Row {
            visible: root.online
            spacing: Theme.scaled(5)

            ActionButton {
                visible: WifiState.connected
                label: I18n.tr("Share this network")
                tint: Theme.textHi
                onTriggered: {
                    const iface = NetworkDetails.activeWifiInterface;
                    Popouts.close();
                    NetworkOverlayState.openQr(Screens.byName(Popouts.hostScreenName), iface);
                }
            }

            ActionButton {
                label: I18n.tr("Speed test")
                tint: Theme.textHi
                onTriggered: {
                    const iface = NetworkDetails.primaryInterface;
                    Popouts.close();
                    NetworkOverlayState.openSpeedTest(
                        Screens.byName(Popouts.hostScreenName), iface);
                }
            }
        }
    }

    LinkText {
        x: Theme.scaled(9)
        topPadding: Theme.scaled(5)
        visible: root.emptyKind === "" && !Tailscale.missing && !Tailscale.connected
        text: Tailscale.needsApproval ? I18n.tr("View approval status")
            : Tailscale.authPending ? I18n.tr("Continue sign-in")
            : Tailscale.needsLogin ? I18n.tr("Sign in to Tailscale") : I18n.tr("Tailscale connection details")
        onClicked: Tailscale.showSetup()
    }

    TrayFoot {
        visible: root.emptyKind === ""
        moreText: root.serviceDown ? "" : root.detailsOpen ? I18n.tr("Hide details") : I18n.tr("Details")
        linkText: I18n.tr("Network settings")
        onMoreClicked: root.detailsOpen = !root.detailsOpen
        onLinkClicked: Settings.showPanel("network", Popouts.hostScreenName)

        // Tailscale only where it is installed.
        Row {
            visible: !Tailscale.missing
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(8)

            BrandIcon {
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.iconMedium
                height: width
                name: "tailscale"
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: I18n.tr("Tailscale")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightMedium
                color: Theme.textHi
            }

            Toggle {
                anchors.verticalCenter: parent.verticalCenter
                metrics: Theme.switchCompact
                checked: Tailscale.running
                enabled: !Tailscale.busy
                accessibleName: I18n.tr("Tailscale")
                onToggled: value => Tailscale.setRunning(value)
            }
        }
    }
}
