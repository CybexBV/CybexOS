import QtQuick
import "../../Common"

// The switch in a page's head that turns the whole of it on or off: Wi-Fi's or
// Bluetooth's. Out of sight for hardware that is not there.
Toggle {
    id: root

    property string page: ""

    visible: page === "network" ? WifiState.device !== null && !WifiState.serviceDown
        : page === "bluetooth" ? BluetoothState.adapter !== null : false
    metrics: Theme.switchCompact
    enabled: page !== "network" || WifiState.hardwareEnabled
    checked: page === "bluetooth" ? BluetoothState.enabled : WifiState.enabled
    accessibleName: page === "bluetooth" ? I18n.tr("Bluetooth") : I18n.tr("Wi-Fi")
    onToggled: value => {
        if (page === "bluetooth")
            BluetoothState.setEnabled(value);
        else
            WifiState.setEnabled(value);
    }
}
