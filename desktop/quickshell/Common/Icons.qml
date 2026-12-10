pragma Singleton
import QtQuick
import Quickshell

// Icon theme lookups, backed by CybexOS.Images's asynchronous native index
// when available, and falling back to memoized Quickshell.iconPath(name, true)
// in source-only previews. On NixOS the system hicolor folder intentionally
// has no icon-theme.cache so newly installed apps appear without a restart;
// scanning once off the UI thread keeps lookups O(1) without blocking the
// shell's first frame.
Singleton {
    id: root

    // Name -> image URL ("" when the theme has no such icon), and how many
    // names it holds. No prototype, so a name such as "__proto__" is just
    // another name. Lookups only add to it, which notifies nothing: bindings
    // that look an icon up read this property, and only replacing it
    // updates them (including when the native index publishes a new revision).
    property var memo: ({ names: Object.create(null), count: 0 })

    readonly property var nativeIndex: nativeLoader.status === Loader.Ready ? nativeLoader.item : null
    readonly property bool indexed: nativeIndex !== null
    readonly property int nativeRevision: nativeIndex ? nativeIndex.revision : 0

    onNativeRevisionChanged: {
        if (nativeRevision > 0)
            root.memo = { names: Object.create(null), count: 0 };
    }

    Loader {
        id: nativeLoader
        active: true
        asynchronous: false
        source: "NativeIconIndex.qml"
    }

    // Like Quickshell.iconPath(name, true): the icon's URL, or "". Names may
    // be missing (undefined), so the parameter has no type to coerce it.
    function path(name) {
        const key = String(name || "");
        if (key === "")
            return "";
        const memo = root.memo;
        const native = root.nativeIndex;
        if (native)
            return native.path(key);
        if (key in memo.names)
            return memo.names[key];
        const url = Quickshell.iconPath(key, true);
        // Notifications bring names of their own: start afresh rather than
        // grow without end. Answers already shown stay correct.
        if (memo.count >= 2000) {
            memo.names = Object.create(null);
            memo.count = 0;
        }
        memo.names[key] = url;
        memo.count++;
        return url;
    }

    // Everything is asked again (a plugin's refreshIcons()).
    function forget(): void {
        if (root.nativeIndex)
            root.nativeIndex.refresh();
        root.memo = { names: Object.create(null), count: 0 };
    }

    // Names that had no icon and that an application's entry uses are asked
    // again: a new application brings its own. When the native index is loaded,
    // rescan asynchronously in the background; otherwise fall back to rechecking
    // missing entries through Qt.
    function recheck(): void {
        if (root.nativeIndex) {
            root.nativeIndex.refresh();
            return;
        }
        const wanted = Object.create(null);
        for (const entry of DesktopEntries.applications.values)
            wanted[String(entry.icon || "")] = true;
        const old = root.memo.names;
        const names = Object.create(null);
        let count = 0;
        let found = false;
        for (const key in old) {
            let url = old[key];
            if (url === "" && key in wanted) {
                url = Quickshell.iconPath(key, true);
                found = found || url !== "";
            }
            names[key] = url;
            count++;
        }
        if (found)
            root.memo = { names: names, count: count };
    }

    // A newly installed application can bring an icon a name lacked before.
    // Entries arrive one at a time, so wait until they stop changing. Until
    // the first frame has passed, they are the ones the shell starts with,
    // which the answers so far already saw. (Qt keeps its own last hundred
    // or so answers, misses too, and nothing here can clear them: a name it
    // missed lately can stay missing until newer names push it out.)
    Connections {
        target: DesktopEntries.applications
        function onValuesChanged() { if (FirstFrame.passed) settle.restart(); }
    }

    Timer {
        id: settle
        interval: 2000
        onTriggered: root.recheck()
    }
}
