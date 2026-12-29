pragma Singleton
import QtQuick
import Quickshell

// What the Control Center remembers for as long as the session lasts.
Singleton {
    // The busiest apps under its readings are open.
    property bool busiest: false
}
