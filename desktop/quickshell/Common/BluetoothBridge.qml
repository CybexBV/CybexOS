import QtQml
import Quickshell.Bluetooth

// Loaded lazily by BluetoothState after the bar's first frame once BlueZ owns
// org.bluez on the system bus. Quickshell 0.3 attaches to BlueZ once at
// construction and never retries, so probing first avoids losing Bluetooth for
// the session when logins outrun bluetooth.service.
QtObject {
    readonly property var defaultAdapter: Bluetooth.defaultAdapter
    readonly property var devicesModel: Bluetooth.devices
}
