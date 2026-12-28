pragma Singleton
import QtQuick
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io
import "OsdHelpers.js" as OsdHelpers

// The light behind the keys, where a keyboard has one (/sys/class/leds). The
// keys for it go through brightness-control, or through the laptop itself:
// the kernel then writes brightness_hw_changed, which is watched, so nothing
// asks for the level in between.
Singleton {
    id: root

    readonly property string path: leds.count > 0 ? "/sys/class/leds/" + leds.get(0, "fileName") : ""
    readonly property bool present: path !== ""
    // From 0 to 1; -1 while unknown.
    readonly property real level: OsdHelpers.lampLevel(now, most)
    property int now: -1
    property int most: 0
    // The laptop changed it by itself.
    signal changedByKeys()

    function refresh() {
        if (present)
            current.reload();
    }

    function step(direction) {
        Quickshell.execDetached(["brightness-control", "keyboard", direction > 0 ? "up" : "down"]);
    }

    // A drag asks for a level at every move of the pointer; the lamp only has
    // a few.
    function set(level) {
        const next = Math.round(Math.max(0, Math.min(1, level)) * most);
        if (next === now)
            return;
        now = next;
        write.restart();
    }

    Timer {
        id: write
        interval: 60
        onTriggered: Quickshell.execDetached(["brightness-control", "keyboard", "set",
            String(Math.round(root.level * 100))])
    }

    FolderListModel {
        id: leds
        folder: "file:///sys/class/leds"
        nameFilters: ["*kbd_backlight*"]
        showDirs: true
        showFiles: false
    }

    FileView {
        path: root.present ? root.path + "/max_brightness" : ""
        printErrors: false
        onLoaded: root.most = parseInt(text(), 10) || 0
    }

    FileView {
        id: current
        path: root.present ? root.path + "/brightness" : ""
        printErrors: false
        onLoaded: root.now = parseInt(text(), 10)
    }

    FileView {
        path: root.present ? root.path + "/brightness_hw_changed" : ""
        printErrors: false
        preload: false
        watchChanges: true
        onFileChanged: {
            root.refresh();
            root.changedByKeys();
        }
    }
}
