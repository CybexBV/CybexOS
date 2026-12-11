import QtQml
import Quickshell.Services.UPower

// Loaded lazily by Battery after the bar's first frame once
// org.freedesktop.UPower is live on the system bus.
QtObject {
    readonly property var displayDevice: UPower.displayDevice
    readonly property bool onBattery: UPower.onBattery
}
