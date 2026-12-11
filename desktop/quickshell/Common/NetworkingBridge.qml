import QtQml
import Quickshell.Networking

// Loaded lazily by WifiState after the bar's first frame once NetworkManager
// owns org.freedesktop.NetworkManager on the system bus. Quickshell 0.3 checks
// NetworkManager once at construction and never retries, so probing first also
// prevents a permanent None backend when logins start ahead of NetworkManager.
QtObject {
    readonly property var device:
        Networking.devices.values.find(d => d.type === DeviceType.Wifi) ?? null
    readonly property bool wifiEnabled: Networking.wifiEnabled
    readonly property bool wifiHardwareEnabled: Networking.wifiHardwareEnabled
    readonly property bool backendAvailable: Networking.backend !== NetworkBackendType.None

    function setWifiEnabled(value: bool): void {
        Networking.wifiEnabled = value;
    }
}
