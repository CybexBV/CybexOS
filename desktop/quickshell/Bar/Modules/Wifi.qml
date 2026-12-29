import QtQuick
import ".."
import "../../Common"

// Combined Network status, kept under the persisted `wifi` module id. Wired
// wins the glyph while active; without it, the familiar Wi-Fi states remain.
BarModule {
    id: root

    moduleId: "wifi"

    // ModuleSlot only constructs this object for the enabled module on the
    // live bar. Its object lifetime is therefore the exact polling claim.
    Component.onCompleted: {
        EthernetState.acquire();
        Tailscale.acquire();
    }
    Component.onDestruction: {
        EthernetState.release();
        Tailscale.release();
    }

    readonly property string statusText: {
        const parts = [];
        for (const device of EthernetState.connectedDevices)
            parts.push(I18n.format("Ethernet %1", [device.connection || device.device]));
        if (WifiState.enabled && WifiState.connected)
            parts.push(I18n.format("Wi-Fi %1", [WifiState.name]));
        else if (WifiState.enabled)
            parts.push(I18n.tr("Wi-Fi off-network"));
        else
            parts.push(I18n.tr("Wi-Fi off"));
        if (Tailscale.connected) {
            // Tailscale is a name; its network, host and address are data.
            const identity = Tailscale.net || Tailscale.host;
            const detail = ["Tailscale", identity].filter(Boolean).join(" ");
            parts.push(Tailscale.ip !== "" ? detail + " (" + Tailscale.ip + ")" : detail);
            if (Tailscale.exitNode)
                parts.push(I18n.tr("exit node"));
        }
        return parts.join(" · ");
    }

    BarChip {
        id: chip

        host: root.host
        shape: root.inPill ? "inner" : "pill"
        panelName: "wifi"
        isle: root.isle
        anchorItem: root.groupAnchor ?? chip
        tooltip: root.statusText
        tooltipAlign: 1

        Sym {
            anchors.verticalCenter: parent.verticalCenter
            name: EthernetState.connected ? "lan"
                : !WifiState.enabled ? "wifi_off"
                : !WifiState.connected ? "wifi_find"
                : WifiState.signal >= 66 ? "wifi"
                : WifiState.signal >= 33 ? "network_wifi_2_bar"
                : "network_wifi_1_bar"
            size: Theme.barIconSize
            blend: true
            // Offline is dimmed, not faded away: the disabled ink stays
            // readable (about 3:1) where a 35 % fade fell below 2:1.
            color: chip.filled || EthernetState.connected || WifiState.connected
                ? chip.fg : Theme.barTextDisabled
        }
    }
}
